--!strict
-- Host-side transcript facts. host.luau runs one bounded reader process per
-- changed omp session file; this module builds the reader's argv, keeps the
-- complete lines of its answer, and folds the decoded entries into `TurnFacts`
-- (lib/contracts.luau): progress (lib/progress.luau), the last tool call, a
-- message (`tern run|send <pane>` in a bash tool call), the "[NAME session]"
-- prompt prefix, an open omp `ask` dialog, and the turn id a reason keys on.
-- Pure except `Transcript.read_file`, which reads an ask file with
-- `tern.fs.read`: no other `tern` call at load time or anywhere else, so the
-- plain `luau` CLI runs its tests once they replace `read_file`.
--
-- omp's session file (packages/coding-agent/src/session): one JSON object per
-- line. A message line is
--   { type = "message", id, parentId, timestamp = "<ISO>", message = {...} }
-- where `message.role` is:
--   user        content: string | { { type = "text", text } }; `synthetic` and
--               `attribution = "agent"` mark messages omp or another agent
--               injected; a prompt typed by the user or sent by `tern run` has
--               neither.
--   assistant   content: { { type = "text", text } | { type = "toolCall", id,
--               name, arguments } | thinking ... }; `stopReason` is "stop",
--               "length", "toolUse", "error" or "aborted".
--   toolResult  toolCallId, toolName, details (for `todo`: { op, phases }).
--   developer   omp's own reminders ("You stopped with 2 incomplete todo
--               item(s)", "Continue.").
--   custom      a hidden message with a `customType`.
-- A `custom_message` line ({ type = "custom_message", customType, content })
-- is a hidden message an extension or omp added (`ttsr-injection` for a rule
-- check, `advisor`, `async-result` for a background job's result); after a
-- complete reply it says what made omp go on (Contracts.AFTER). One kind is no
-- hidden message: `collab-prompt`, a `/collab` guest's prompt (`details.from`
-- names the guest). It starts a turn, as yours does.
-- The `ask` tool's arguments are `{ questions = { { question, options = {
-- { label } } } } }`; the question is open until its toolResult arrives.

local C = require("./contracts")
local Progress = require("./progress")
local Subagents = require("./subagents")
local Feed = require("./feed")
local Failure = require("./failure")
local Reasons = require("./reasons")
local Steps = require("./steps")
local Kv = require("./kv")
local trim = require("./trim")
local OmpWords = require("./omp_words")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Transcript = {}

-- Where the reader stopped in one file. `offset` is the byte just past the last
-- complete line read (-1: unknown, read the end of the file); `id` is the
-- file's identity as `stat` reports it ("device:inode"; nil before the first
-- read); `size` is the size the reader last reported. A shrink or a new id
-- restarts from the last Contracts.TIME.progress_first_bytes. The reader never
-- moves `offset` past a newline, so a partial last line is read again with the
-- next bytes; the state holds no partial line.
export type ReadState = { path: string, offset: number, id: string?, size: number }

-- The reader. Positional arguments: path, offset, the identity last seen ("-"
-- when none), the bytes to read on first sight, the line cap and the output cap.
-- It prints one header line, then candidate lines:
--   @@ <size> <id> <next offset> <restart> <gap>
--   @@ gone                           (the file cannot be read)
-- `restart` is 1 when the read began again (first sight, a shrink or a new
-- identity); `gap` is 1 when bytes of the file or candidate lines were left
-- out; `next offset` is -1 when no line boundary was seen in a read that began
-- mid-file. Candidates are the lines the facts need: todo and ask results,
-- assistant entries (tool calls and final text), user and guest prompts, hidden
-- messages as stubs of their kind, and the start of an ask or of an `eval`
-- cell as a stub (`tool_start`: omp's restore runs a pending ask again, and
-- /retry a cell that asked). A candidate longer
-- than the line cap is cut to cap + 1 bytes (`advance` stubs it); an
-- assistant entry that holds an ask call (`ask_cap`) may take the output cap,
-- so the card can show the form even if it shares a large entry with
-- thinking text. Before the cut, the reader sets the provider's data on a
-- long assistant entry to null (`slim`), which no card shows. A stub leaves
-- only the clipped fields omp shows. When
-- the candidates exceed the output cap, the reader drops the oldest but
-- keeps the last todo result if it read one.
local READER = [==[
PATH=/usr/bin:/bin
LC_ALL=C
export LC_ALL
path=$1; offset=$2; seen=$3; first=$4; line_cap=$5; out_cap=$6
if [ "$(uname)" = Darwin ]; then
  st=$(stat -f '%z %d:%i' -- "$path" 2>/dev/null)
else
  st=$(stat -c '%s %d:%i' -- "$path" 2>/dev/null)
fi
if [ -z "$st" ]; then printf '@@ gone\n'; exit 0; fi
size=${st%% *}
id=${st#* }
dir=$(mktemp -d "${TMPDIR:-/tmp}/simul-reader.XXXXXX") || exit 1
trap 'rm -rf "$dir"' EXIT
trap 'exit 1' HUP INT TERM
restart=0; gap=0; skip=0
start=$offset
if [ "$id" != "$seen" ] || [ "$offset" -lt 0 ] || [ "$offset" -gt "$size" ]; then
  restart=1
  start=$((size - first))
  if [ "$start" -lt 0 ]; then start=0; fi
  if [ "$start" -gt 0 ]; then skip=1; gap=1; fi
elif [ $((size - start)) -gt "$first" ]; then
  start=$((size - first)); skip=1; gap=1
fi
from=$start
if [ "$skip" = 1 ]; then from=$((start - 1)); fi
# `head` over 4 MiB was most of a read's time (2026-11-26: 70-130 ms for
# `head -c` on a pipe, 40-120 ms for `head -n | wc -c`; `tail -c` alone,
# 9 ms). The window comes straight from `tail`. Its complete lines' bytes
# are its size less the text after its last newline (`tail` reads that from
# the end). Only a file that grew after the stat goes through `head`, in
# pipes, to keep to the stat's size. (`awk`'s `length` counts characters,
# not bytes, even under LC_ALL=C: it cannot count them.)
tail -c +$((from + 1)) -- "$path" 2>/dev/null > "$dir/raw"
budget=$((size - from))
if [ "$(wc -c < "$dir/raw" | tr -d ' ')" -gt "$budget" ]; then
  n=$(head -c "$budget" "$dir/raw" | wc -l | tr -d ' ')
  took=$(head -c "$budget" "$dir/raw" | head -n "$n" | wc -c | tr -d ' ')
else
  n=$(wc -l < "$dir/raw" | tr -d ' ')
  part=0
  if [ -n "$(tail -c 1 "$dir/raw")" ]; then part=$(tail -n 1 "$dir/raw" | wc -c | tr -d ' '); fi
  took=$(( $(wc -c < "$dir/raw" | tr -d ' ') - part ))
fi
if [ "$n" -gt 0 ]; then
  next=$((from + took))
elif [ "$skip" = 1 ]; then
  next=-1
else
  next=$from
fi
first_line=1
if [ "$skip" = 1 ]; then first_line=2; fi
awk -v cap="$line_cap" -v ask_cap="$out_cap" -v first_line="$first_line" -v last_line="$n" '
NR > last_line { exit }
NR < first_line { next }
index($0, "{\"type\":\"custom\",\"customType\":\"tool_execution_start\"") == 1 && match($0, /"toolName":"(ask|eval)"/) {
  tool = substr($0, RSTART, RLENGTH)
  if (match($0, /"toolCallId":"[^"]*"/)) print "{\"type\":\"tool_start\"," tool "," substr($0, RSTART, RLENGTH) "}"
  next
}
# The opening id comes from details, not from the id of the entry.
# Keep at most 64 escaped Unicode code points (12 JSON bytes each).
function irc_id(line, tail, i) {
  if (!match(line, /,"details":\{/)) return ""
  tail = substr(line, RSTART + RLENGTH)
  for (i = 0; i < 8 && match(tail, /^"([^"\\]|\\.)*":("([^"\\]|\\.)*"|true|false|null|[-+0-9.eE]+)[,}]/); i++) {
    if (index(tail, "\"id\":\"") == 1) {
      if (RLENGTH <= 776) return substr(tail, 1, RLENGTH - 1)
      return ""
    }
    if (substr(tail, RLENGTH, 1) == "}") return ""
    tail = substr(tail, RLENGTH + 1)
  }
  return ""
}
index($0, "{\"type\":\"custom_message\"") == 1 {
  kind = match($0, /"customType":"[^"]*"/) ? substr($0, RSTART, RLENGTH) "," : ""
  if (kind == "\"customType\":\"collab-prompt\",") {
    if (length($0) > cap) print substr($0, 1, cap + 1); else print $0
    next
  }
  if (kind == "\"customType\":\"irc:incoming\",") {
    opening = irc_id($0)
    if (opening != "") {
      stub = "{" kind "\"type\":\"custom_message\",\"details\":{" opening "}}"
      if (length(stub) <= cap) { print stub; next }
    }
  }
  if (kind == "\"customType\":\"background-tan-dispatch\"," &&
      match($0, /,"details":\{("(jobId|work)":"([^"\\]|\\.)*",)*"sessionFile":/)) {
    tail = substr($0, RSTART + RLENGTH)
    if (match(tail, /^"([^"\\]|\\.)*"/)) {
      stub = "{" kind "\"type\":\"custom_message\",\"details\":{\"sessionFile\":" substr(tail, 1, RLENGTH) "}}"
      if (length(stub) <= cap) { print stub; next }
    }
  }
  # How a background job ended: its id and status, which follow the result
  # text (escaped, so it holds no plain quote).
  if (kind == "\"customType\":\"async-result\",") {
    jobs = ""
    tail = $0
    while (match(tail, /"jobId":"[^"\\]*",("type":"[^"\\]*",)?"status":"[a-z]+"/)) {
      job = substr(tail, RSTART, RLENGTH)
      tail = substr(tail, RSTART + RLENGTH)
      jobs = jobs (jobs == "" ? "" : ",") "{" job "}"
    }
    if (jobs != "") {
      ts = last_of($0, "\"timestamp\":\"[^\"]*\"")
      if (ts != "") ts = ts ","
      print "{" kind ts "\"type\":\"custom_message\",\"details\":{\"jobs\":[" jobs "]}}"
      next
    }
  }
  print "{" kind "\"type\":\"custom_message\"}"
  next
}
# The last match of a pattern in a line: the outer keys of an entry come
# after its data, which can hold the same keys (a tool call argument).
function last_of(line, pattern, found) {
  found = ""
  while (match(line, pattern)) {
    found = substr(line, RSTART, RLENGTH)
    line = substr(line, RSTART + RLENGTH)
  }
  return found
}
# A refusal of the provider: omp keeps no assistant message for it, only
# this entry, so it stands in for one that ended the turn with an error,
# with the words of omp for it when they are short enough to keep whole.
# Its id is the one the feed gives it (`ts:` and the time of the refused
# message, the first number timestamp, which comes before the data content),
# else the id of the entry.
index($0, "{\"type\":\"custom\",\"customType\":\"provider_refusal\"") == 1 {
  said = (match($0, /"errorMessage":"([^"\\]|\\.)*"/) && RLENGTH <= 2048) ? "," substr($0, RSTART, RLENGTH) : ""
  if (match($0, /"timestamp":[0-9]+[,}]/)) {
    id = "\"id\":\"ts:" substr($0, RSTART + 12, RLENGTH - 13) "\","
  } else {
    id = last_of($0, "\"id\":\"[^\"]*\",\"parentId\":")
    if (id != "") id = substr(id, 1, length(id) - 12) ","
  }
  ts = last_of($0, "\"timestamp\":\"[^\"]*\"")
  if (ts != "") ts = ts ","
  print "{\"type\":\"message\"," id ts "\"message\":{\"role\":\"assistant\",\"stopReason\":\"error\",\"content\":[]" said "}}"
  next
}
# omp keeps data of the provider on an assistant entry that no card shows,
# and it can make a short reply longer than the cap: `providerPayload` on the
# message, and on a content block its signatures, `summary` and the streamed
# `partialArgs`. `slim` returns the line with those values as null; a line
# that is not one whole object, or that stays over the cap, comes back as it
# is. The line is split at its quotes: after an odd number of backslashes a
# quote is part of a string, else it opens or closes one. Only the pieces
# outside strings, short in real entries, are read a character at a time.
# `spent` counts the quotes over the whole read: past the limit the lines are
# left alone, so the read stays within its time. (No `gsub` over the line: macOS awk takes quadratic time for
# many matches.) `path[d]` is the key that opened depth d.
function slim(line, cap,  seg, n, i, s, len, at, d, key, path, j, ch, from, to, cuts, k, size, out, done, str, more, value) {
  if (spent > 300000) return line
  n = split(line, seg, "\"")
  spent += n
  if (spent > 300000) return line
  at = 1; d = 0; cuts = 0; done = -1; size = length(line)
  for (i = 1; i <= n; i++) {
    s = seg[i]; len = length(s)
    if (str) {
      for (k = len; k > 0 && substr(s, k, 1) == "\\"; k--) {}
      if ((len - k) % 2) more = 1
      else {
        str = 0; key = more ? "" : s; more = 0
        if (value) { to[cuts] = at + len + 1; value = 0 }
      }
      at += len + 1
      continue
    }
    str = 1
    if (len > 256) return line
    if (done < 0 && substr(s, 1, 1) == ":" && path[2] == "message" &&
        ((d == 2 && key == "providerPayload") ||
         (d == 4 && path[3] == "content" && key ~ /^(thinkingSignature|textSignature|thoughtSignature|summary|partialArgs)$/))) {
      if (s == ":") {
        from[++cuts] = at + 1; value = 1
      } else if (s ~ /^:[[{]/) {
        from[++cuts] = at + 1; done = d
      }
    }
    for (j = 1; j <= len; j++) {
      ch = substr(s, j, 1)
      if (ch == "{" || ch == "[") path[++d] = (j == 2 && substr(s, 1, 1) == ":") ? key : ""
      else if ((ch == "}" || ch == "]") && --d == done) { to[cuts] = at + j; done = -1 }
    }
    at += len + 1
  }
  # The last piece is outside every string, after the last brace.
  if (!str || d != 0 || done >= 0) return line
  for (k = 1; k <= cuts; k++) size -= to[k] - from[k] - 4
  if (size > cap) return line
  at = 1
  for (k = 1; k <= cuts; k++) { out = out substr(line, at, from[k] - at) "null"; at = to[k] }
  return out substr(line, at)
}
# omp\047s to-do list changed outside the tool, and `/clear`.
index($0, "{\"type\":\"custom\",\"customType\":\"user_todo_edit\"") == 1 {
  if (length($0) > cap) print substr($0, 1, cap + 1); else print $0
  next
}
index($0, "{\"type\":\"reset_boundary\"") == 1 { print "{\"type\":\"reset_boundary\"}"; next }
index($0, "\"role\":\"assistant\"") || index($0, "\"role\":\"user\"") ||
(index($0, "\"role\":\"toolResult\"") && (index($0, "\"toolName\":\"todo\"") || index($0, "\"toolName\":\"ask\"") || index($0, "\"toolName\":\"simul_message\"") || index($0, "\"toolName\":\"simul_spawn\""))) {
  c = (index($0, "\"role\":\"assistant\"") && (index($0, "\"name\":\"ask\"") || index($0, "tool.ask("))) ? ask_cap : cap
  if (length($0) <= c) { print $0; next }
  line = slim($0, c)
  print (length(line) > c ? substr(line, 1, c + 1) : line)
  next
}
match($0, /"role":"[^"]*"/) && (substr($0, RSTART, RLENGTH) == "\"role\":\"developer\"" || substr($0, RSTART, RLENGTH) == "\"role\":\"custom\"") {
  role = substr($0, RSTART + 8, RLENGTH - 9)
  kind = match($0, /"customType":"[^"]*"/) ? "," substr($0, RSTART, RLENGTH) : ""
  # A continue of a stopped turn, which you asked for.
  if (role == "developer" && index($0, "\"userInitiated\":true")) kind = kind ",\"userInitiated\":true"
  print "{\"type\":\"message\",\"message\":{\"role\":\"" role "\"" kind "}}"
  next
}
index($0, "\"role\":\"toolResult\"") && match($0, /"toolCallId":"[^"]*"/) {
  id = substr($0, RSTART, RLENGTH)
  err = index($0, "\"isError\":true") ? "\"isError\":true," : ""
  # The call runs on in the background: this is not its end.
  bg = ""
  if (index($0, "\"async\":{\"state\":\"running\"")) {
    job = match($0, /"async":\{"state":"running","jobId":"[^"\\]*"/) ? "," substr($0, RSTART + 27, RLENGTH - 27) : ""
    bg = "\"details\":{\"async\":{\"state\":\"running\"" job "}},"
  }
  ts = match($0, /^\{[^{]*"timestamp":"[^"]*"/) ? substr($0, RSTART, RLENGTH) : ""
  if (ts != "" && match(ts, /"timestamp":"[^"]*"/)) ts = substr(ts, RSTART, RLENGTH) ","; else ts = ""
  print "{\"type\":\"message\"," ts "\"message\":{\"role\":\"toolResult\"," err bg id "}}"
}' "$dir/raw" > "$dir/cand"
cp "$dir/cand" "$dir/out"
if [ "$(wc -c < "$dir/cand" | tr -d ' ')" -gt "$out_cap" ]; then
  gap=1
  tail -c $((out_cap + 1)) "$dir/cand" | tail -n +2 > "$dir/kept"
  hidden=$(( $(wc -l < "$dir/cand" | tr -d ' ') - $(wc -l < "$dir/kept" | tr -d ' ') ))
  last=$(grep -nE '"toolName":"todo"|^\{"type":"custom","customType":"user_todo_edit"' "$dir/cand" | tail -n 1 | cut -d: -f1)
  if [ -n "$last" ] && [ "$last" -le "$hidden" ]; then
    { sed -n "${last}p" "$dir/cand"; cat "$dir/kept"; } > "$dir/out"
  else
    cp "$dir/kept" "$dir/out"
  fi
fi
printf '@@ %s %s %s %s %s\n' "$size" "$id" "$next" "$restart" "$gap"
cat "$dir/out"
]==]

-- Byte counts and offsets as integers: `tostring` would switch to an exponent
-- for a very large file.
local function whole(n: number): string
	return string.format("%d", n)
end

-- A state for a file not read yet.
function Transcript.start(path: string): ReadState
	return { path = path, offset = -1, id = nil, size = 0 }
end

-- A reader that was killed outright leaves its folder, with up to
-- `progress_first_bytes` of a session in it. Older ones go once per host VM,
-- by a `find` that nobody waits for. A live read is done in seconds.
local SWEEP = [==[
find "${TMPDIR:-/tmp}/" -maxdepth 1 -type d -name 'simul-reader.??????' -mmin +5 -exec rm -rf {} + </dev/null >/dev/null 2>&1 &
]==]
local swept = false

function Transcript.sweep(run: (...any) -> ...any)
	if swept then return end
	swept = true
	pcall(run, { "/bin/sh", "-c", SWEEP }, { timeout_ms = 10000 }, function() end)
end

-- The reader's argv for the next read: `sh -c` with a byte cap on the read, a
-- line cap and an output cap (Contracts.TIME), so one call is bounded whatever
-- the file holds.
function Transcript.reader(state: ReadState): { string }
	return {
		"/bin/sh",
		"-c",
		READER,
		"sh",
		state.path,
		whole(state.offset),
		state.id or "-",
		whole(C.TIME.progress_first_bytes),
		whole(C.TIME.progress_line_bytes),
		whole(C.TIME.progress_out_bytes),
	}
end

-- Retry a failed read even if the file has not changed. A large file can
-- cause a timeout just after an ask call. omp writes nothing while it waits
-- for an answer, so without a retry the card never gets the form.
-- `fails`: the reads of the link that failed in a row. `read_timeout_ms`:
-- the next read's cap, longer after each failure (2, 4, then 8 s);
-- `retry_s`: how long after a failure the same file is read again.
function Transcript.read_timeout_ms(fails: number): number
	return C.TIME.progress_process_s * 1000 * 2 ^ math.min(fails, 2)
end

function Transcript.retry_s(fails: number): number
	return math.min(60, 2 ^ fails)
end

-- The stub that replaces a candidate line the reader cut at the line cap. What
-- it was decides what the stub tells `parse`: a lost todo result (progress is
-- unavailable), a lost prompt (a new turn began), a lost ask answer (the
-- turn's posts belong to the answered call), or a line of no consequence.
local function stub(prefix: string): string
	if string.find(prefix, '{"type":"custom","customType":"user_todo_edit"', 1, true) == 1
		or (string.find(prefix, '"role":"toolResult"', 1, true) and string.find(prefix, '"toolName":"todo"', 1, true)) then
		return '{"gap":"todo"}'
	elseif string.find(prefix, '"role":"toolResult"', 1, true) and string.find(prefix, '"toolName":"ask"', 1, true) then
		return '{"gap":"answer"}'
	elseif string.find(prefix, '"role":"user"', 1, true) or string.find(prefix, '"customType":"collab-prompt"', 1, true) then
		return '{"gap":"user"}'
	end
	return '{"gap":"line"}'
end

-- Splits the reader's output into complete candidate lines and the next state,
-- and says whether the read began again (the caller then drops the facts it
-- had: they belong to another file or an older read). A line over the line cap
-- becomes a stub, and a read that left something out starts with a
-- `{"gap":"read"}` entry, so `parse` never keeps a todo list it cannot vouch
-- for. Text after the last newline is not a line and is dropped. An answer
-- without a usable header (a killed process, garbled output) leaves the state
-- as it was except `size`, the file size the caller saw.
function Transcript.advance(stdout: string, size: number, state: ReadState): ({ string }, ReadState, boolean)
	local unchanged: ReadState = { path = state.path, offset = state.offset, id = state.id, size = size }
	local eol = string.find(stdout, "\n", 1, true)
	if eol == nil or string.sub(stdout, 1, 3) ~= "@@ " then
		return {}, unchanged, false
	end
	local header = string.sub(stdout, 4, eol - 1)
	if header == "gone" then
		return {}, { path = state.path, offset = -1, id = nil, size = 0 }, false
	end
	local fields = string.split(header, " ")
	local reported = tonumber(fields[1])
	local id = fields[2]
	local next_offset = tonumber(fields[3])
	if #fields ~= 5 or reported == nil or id == nil or next_offset == nil then
		return {}, unchanged, false
	end
	local lines: { string } = {}
	if fields[5] == "1" then
		table.insert(lines, '{"gap":"read"}')
	end
	local at = eol + 1
	local limit = C.TIME.progress_line_bytes
	while true do
		local newline = string.find(stdout, "\n", at, true)
		if newline == nil then
			break
		end
		local line = string.sub(stdout, at, newline - 1)
		at = newline + 1
		-- An ask call's entry may take the output cap (READER's `ask_cap`).
		local cap = if #line > limit and string.find(line, '"role":"assistant"', 1, true)
				and (string.find(line, '"name":"ask"', 1, true) or string.find(line, "tool.ask(", 1, true))
			then C.TIME.progress_out_bytes
			else limit
		if #line > cap then
			table.insert(lines, stub(string.sub(line, 1, 512)))
		elseif line ~= "" then
			table.insert(lines, line)
		end
	end
	return lines, { path = state.path, offset = next_offset, id = id, size = reported }, fields[4] == "1"
end

-- Time -----------------------------------------------------------------------

-- Days from 1970-01-01 to a civil date (proleptic Gregorian, UTC).
local function days_from_civil(year: number, month: number, day: number): number
	local y = if month <= 2 then year - 1 else year
	local era = y // 400
	local yoe = y - era * 400
	local doy = (153 * ((month + 9) % 12) + 2) // 5 + day - 1
	local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
	return era * 146097 + doe - 719468
end

-- Epoch seconds of an entry: its ISO `timestamp` (UTC, what omp writes when it
-- appends the entry), else the message's millisecond `timestamp`.
local function entry_time(entry: any, message: any): number?
	local iso = entry.timestamp
	if type(iso) == "string" then
		local y, mo, d, h, mi, s, frac = string.match(iso, "^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)%.?(%d*)Z$")
		if y ~= nil then
			local seconds = days_from_civil(tonumber(y) :: number, tonumber(mo) :: number, tonumber(d) :: number) * 86400
				+ (tonumber(h) :: number) * 3600
				+ (tonumber(mi) :: number) * 60
				+ (tonumber(s) :: number)
			if frac ~= nil and frac ~= "" then
				seconds += (tonumber(frac) :: number) / 10 ^ #frac
			end
			return seconds
		end
	end
	local ms = message.timestamp
	if type(ms) == "number" then
		return ms / 1000
	end
	return nil
end

-- Text ------------------------------------------------------------------------

-- Words that may come before a command in a shell line and are not it.
local SHELL_KEYWORDS: { [string]: boolean } = {
	["if"] = true,
	["then"] = true,
	["else"] = true,
	["elif"] = true,
	["do"] = true,
	["while"] = true,
	["until"] = true,
	["!"] = true,
	["time"] = true,
}

local SHELLS: { [string]: boolean } = { sh = true, bash = true, zsh = true }
-- Words that run a shell named after them (simul-feed.ts `LAUNCHERS`).
local SHELL_LAUNCHERS: { [string]: boolean } = {
	env = true, exec = true, command = true, nohup = true, caffeinate = true, nice = true, sudo = true,
	setsid = true, stdbuf = true, time = true, timeout = true,
}

local function basename(word: string): string
	return string.match(word, "[^/]*$") :: string
end

local function assignment(word: string): boolean
	return string.match(word, "^[%a_][%w_]*=") ~= nil
end

-- The words a redirection takes at `word`: 0 when it is none, 2 when its
-- target is the next word (`>`, `2>`, `>&`).
local function redirection(word: string): number
	if string.match(word, "^%d*[<>]") == nil and string.sub(word, 1, 2) ~= "&>" then return 0 end
	return if string.match(word, "^%d*[<>]+[&|]?$") ~= nil or string.match(word, "^&>+$") ~= nil then 2 else 1
end

-- Where a command's program or first launcher is: past redirections,
-- assignments and keywords (simul-feed.ts `programAt`).
local function program_at(words: { string }): number
	local i = 1
	while words[i] ~= nil do
		local skip = redirection(words[i])
		if skip > 0 then
			i += skip
		elseif assignment(words[i]) or SHELL_KEYWORDS[words[i]] or words[i] == "{" then
			i += 1
		else
			break
		end
	end
	return i
end

-- Sudo's modes that run no command (`-l`, `--help`; simul-feed.ts `LAUNCHERS`).
local SUDO_STOPS: { [string]: boolean } = {
	["--list"] = true, ["--validate"] = true, ["--remove-timestamp"] = true, ["--version"] = true,
	["--edit"] = true, ["--help"] = true,
}

local function sudo_stops(option: string): boolean
	if SUDO_STOPS[option] then return true end
	if string.match(option, "^%-[^-]") == nil then return false end
	for i = 2, #option do
		local letter = string.sub(option, i, i)
		if string.find("lvKVe", letter, 1, true) ~= nil then return true end
		-- `-h` alone is help; with a value in its word, a host.
		if letter == "h" then return i == #option end
		if string.find("CDgpRrTtUuc", letter, 1, true) ~= nil then break end
	end
	return false
end

-- Whether a command is a shell that runs its standard input as its script
-- (simul-feed.ts `readsScript`).
local function reads_script(given: { string }): boolean
	local words: { string } = {}
	local i = 1
	while given[i] ~= nil do
		local skip = redirection(given[i])
		if skip == 0 then table.insert(words, given[i]) end
		i += math.max(skip, 1)
	end
	i = 1
	local launcher: string? = nil
	while words[i] ~= nil and not SHELLS[basename(words[i])] do
		local word = words[i]
		local split = if launcher == "env" then string.match(word, "^%-S(.*)$") or string.match(word, "^%-%-split%-string=?(.*)$") else nil
		if split ~= nil then
			-- `env -S 'bash -s'`: the words of the string follow.
			table.remove(words, i)
			if split == "" then split = table.remove(words, i) or "" end
			local at = i
			for part in string.gmatch(split :: string, "%S+") do
				table.insert(words, at, part)
				at += 1
			end
			continue
		end
		if SHELL_LAUNCHERS[basename(word)] then
			launcher = basename(word)
		elseif launcher == nil then
			if not (assignment(word) or SHELL_KEYWORDS[word] or word == "{") then return false end
		elseif launcher == "sudo" and sudo_stops(word) then
			return false
		-- A launcher's options, their values, its operands.
		elseif not (string.sub(word, 1, 1) == "-" or string.sub(words[i - 1], 1, 1) == "-" or assignment(word)
			or string.match(word, "^%d+[smhd]?$") ~= nil or string.match(word, "^%d*%.%d+[smhd]?$") ~= nil) then
			return false
		end
		i += 1
	end
	if words[i] == nil then return false end
	local stdin, ended = false, false
	i += 1
	while words[i] ~= nil do
		local arg = words[i]
		if arg == "--" then
			ended = true
		elseif arg ~= "-" then
			if ended or string.match(arg, "^[-+].") == nil then return stdin end
			if arg == "--noexec" or string.match(arg, "^%-%a*[cn]%a*$") ~= nil then return false end
			if string.match(arg, "^%-%a*s%a*$") ~= nil then stdin = true end
			-- `-o name`, also at the end of a cluster.
			if string.match(arg, "^[-+]%a*[oO]$") ~= nil then
				i += 1
				if words[i] == "noexec" then return false end
			end
		end
		i += 1
	end
	return true
end

-- The delimiter of the here-document whose `<<` is at `at`, whether it strips
-- tabs, and where the line goes on; nil when `<<` opens none: no delimiter
-- word, or a shift (no blank before it and no delimiter line, `x=1<<2`).
-- `closer` is what may follow the delimiter on its line (`)` in `$(…)`, a
-- backtick in backticks). `last` keeps, over one command, where the last line
-- with each text starts, as written and without its leading tabs; also up to
-- its first `)` or backtick.
local function here_doc(command: string, at: number, closer: string, last: { [string]: number }): (string?, boolean, number)
	local n = #command
	local tabs = string.sub(command, at + 2, at + 2) == "-"
	local i = string.find(command, "[^ \t]", at + (if tabs then 3 else 2)) or (n + 1)
	-- The delimiter: one word, its quotes removed.
	local stop = ""
	local start = i
	while i <= n do
		local q = string.sub(command, i, i)
		if string.find(" \t\r\n;&|()<>", q, 1, true) ~= nil then break end
		if q == "'" or q == '"' then
			local close = string.find(command, q, i + 1, true) or (n + 1)
			stop ..= string.sub(command, i + 1, close - 1)
			i = close + 1
		elseif q == "\\" then
			stop ..= string.sub(command, i + 1, i + 1)
			i += 2
		else
			stop ..= q
			i += 1
		end
	end
	if i == start then return nil, false, at end
	if at == 1 or string.find(" \t\n;&|(", string.sub(command, at - 1, at - 1), 1, true) ~= nil then return stop, tabs, i end
	if next(last) == nil then
		local eol = string.find(command, "\n", 1, true)
		while eol ~= nil do
			local next_eol = string.find(command, "\n", eol + 1, true)
			local line = (string.gsub(string.sub(command, eol + 1, (next_eol or n + 1) - 1), "\r$", ""))
			local cut = string.find(line, "[)`]")
			for _, text in { line, if cut then string.sub(line, 1, cut) else line } do
				last[" " .. text] = eol
				last["-" .. (string.gsub(text, "^\t+", ""))] = eol
			end
			eol = next_eol
		end
	end
	local key = (if tabs then "-" else " ") .. stop
	if (last[key] or 0) >= i or (closer ~= "" and (last[key .. closer] or 0) >= i) then return stop, tabs, i end
	return nil, false, at
end

-- The target pane of the last `tern run <pane> …` or `tern send <pane> …` in a
-- shell command. Only a command counts: the line is split into words with the
-- shell's quoting (single quotes, double quotes, backslash escapes), a command
-- starts after `;`, `&`, `|`, a newline, a parenthesis or a backtick (so also
-- after `&&`, `||` and `$(`), and its first word (after `VAR=value` words and
-- `if`, `then`, `time` and the like) must be `tern` or a path ending in
-- `/tern`. A `tern run 9` inside a quoted argument or after `echo` is text, and
-- so is the body of a here-document, unless a shell reads it as its script
-- (`bash <<EOF`, `cat <<EOF | sh`; simul-feed.ts `shellCommands` follows the
-- same rules).
-- Every target in a shell line, in execution order.
function Transcript.shell_sends(command: string): { number }
	local found: { number } = {}
	local words: { string } = {}
	-- The word being read, as pieces joined once it ends: joining a string per
	-- character took quadratic time (80 ms for one 20 KB word).
	local buf: { string } = {}
	local in_word = false

	local function add(piece: string)
		table.insert(buf, piece)
		in_word = true
	end

	local function end_word()
		if in_word then
			table.insert(words, table.concat(buf))
			table.clear(buf)
			in_word = false
		end
	end

	-- The here-documents of this line whose bodies start after its newline: the
	-- words of each one's command, and of the command it pipes into.
	local docs: { { stop: string, tabs: boolean, owner: { string }, into: { string }? } } = {}
	local last_lines: { [string]: number } = {}
	-- The open `(`, true for a `$(`; how many of those are open; whether
	-- backticks are; and an escaped character, which starts no redirection.
	local opens: { boolean } = {}
	local substitutions = 0
	local ticks = false
	local escaped_at = 0

	local function closer(): string
		return if ticks then "`" elseif substitutions > 0 then ")" else ""
	end

	local function end_command()
		end_word()
		local i = 1
		while words[i] ~= nil and (string.match(words[i], "^[%a_][%w_]*=") ~= nil or SHELL_KEYWORDS[words[i]]) do
			i += 1
		end
		local name, verb, pane = words[i], words[i + 1], words[i + 2]
		if name ~= nil and (name == "tern" or string.sub(name, -5) == "/tern") and (verb == "run" or verb == "send") and pane ~= nil and string.match(pane, "^%d+$") then
			table.insert(found, tonumber(pane) :: number)
		end
		words = {}
	end

	local n = #command
	local i = 1
	while i <= n do
		local c = string.sub(command, i, i)
		local stop: string?, tabs, after = nil, false, i
		if c == "<" and string.sub(command, i + 1, i + 1) == "<" and string.sub(command, i + 2, i + 2) ~= "<" then
			stop, tabs, after = here_doc(command, i, closer(), last_lines)
		end
		if stop ~= nil then
			end_word()
			table.insert(docs, { stop = stop, tabs = tabs, owner = words })
			i = after
		elseif string.sub(command, i, i + 2) == "<<<" then
			-- A here-string: its word stays with the command.
			add("<<<")
			i += 3
		elseif string.sub(command, i, i + 1) == "<<" then
			add("<<")
			i += 2
		elseif (c == "&" and ((i - 1 ~= escaped_at and string.match(string.sub(command, i - 1, i - 1), "^[<>]") ~= nil) or string.sub(command, i + 1, i + 1) == ">"))
			or (c == "|" and i - 1 ~= escaped_at and string.sub(command, i - 1, i - 1) == ">") then
			-- Part of a redirection (`2>&1`, `&>file`, `>|file`), not the end of
			-- a command. `&>` ends the word before it (`omp&>file`).
			if c == "&" and (i - 1 == escaped_at or string.match(string.sub(command, i - 1, i - 1), "^[<>]") == nil) then end_word() end
			add(c)
			i += 1
		elseif c == "|" and string.sub(command, i + 1, i + 1) ~= "|" then
			end_word()
			local owner = words
			end_command()
			for _, doc in docs do
				if doc.owner == owner then doc.into = words end
			end
			i += if string.sub(command, i + 1, i + 1) == "&" then 2 else 1
		elseif c == "\n" and #docs > 0 then
			end_command()
			i += 1
			-- Each body runs to the line that is its delimiter, or to the end.
			local last = closer()
			for _, doc in docs do
				local program = basename(doc.owner[program_at(doc.owner)] or "")
				local run = reads_script(doc.owner)
					or ((program == "cat" or program == "tee") and doc.into ~= nil and reads_script(doc.into))
				local body: { string } = {}
				local closed = false
				while i <= n do
					local eol = string.find(command, "\n", i, true) or (n + 1)
					local text = (string.gsub(string.sub(command, i, eol - 1), "\r$", ""))
					local line = if doc.tabs then (string.gsub(text, "^\t+", "")) else text
					closed = last ~= "" and string.sub(line, 1, #doc.stop + 1) == doc.stop .. last
					-- `EOF)`: the line goes on after the delimiter.
					i = if closed then i + #text - #line + #doc.stop else eol + 1
					if closed or line == doc.stop then break end
					if run then table.insert(body, text) end
				end
				if run then
					for _, pane in Transcript.shell_sends(table.concat(body, "\n")) do
						table.insert(found, pane)
					end
				end
				if closed then break end
			end
			table.clear(docs)
		elseif c == "\\" then
			local escaped = string.sub(command, i + 1, i + 1)
			escaped_at = i + 1
			-- A backslash before a newline joins the lines.
			if escaped ~= "\n" then
				add(escaped)
			end
			i += 2
		elseif c == "'" then
			local close = string.find(command, "'", i + 1, true) or (n + 1)
			add(string.sub(command, i + 1, close - 1))
			i = close + 1
		elseif c == '"' then
			local parts: { string } = {}
			local j = i + 1
			while j <= n and string.sub(command, j, j) ~= '"' do
				local ch = string.sub(command, j, j)
				local after = string.sub(command, j + 1, j + 1)
				if ch == "\\" and (after == '"' or after == "\\" or after == "$" or after == "`") then
					table.insert(parts, after)
					j += 2
				else
					table.insert(parts, ch)
					j += 1
				end
			end
			add(table.concat(parts))
			i = j + 1
		elseif c == " " or c == "\t" or c == "\r" then
			end_word()
			i += 1
		elseif c == "\n" or c == ";" or c == "&" or c == "|" or c == "(" or c == ")" or c == "`" then
			if c == "(" then
				local substitution = string.sub(command, i - 1, i - 1) == "$"
				table.insert(opens, substitution)
				if substitution then substitutions += 1 end
			elseif c == ")" then
				if table.remove(opens) then substitutions -= 1 end
			elseif c == "`" then
				ticks = not ticks
			end
			end_command()
			i += 1
		elseif c == "#" and not in_word then
			i = (string.find(command, "\n", i, true) or (n + 1))
		elseif c == "$" and string.sub(command, i + 1, i + 1) == "(" then
			i += 1
		else
			-- A run of plain characters at once, up to the next one the shell treats
			-- specially ("#" and "$" are taken one at a time above).
			local stop = string.find(command, "[\\'\" \t\r\n;&|()<`#$]", i + 1) or (n + 1)
			add(string.sub(command, i, stop - 1))
			i = stop
		end
	end
	end_command()
	return found
end

-- NAME from a prompt that starts with "[NAME session]".
function Transcript.prefix(text: string): string?
	local name = string.match(text, "^%s*%[([^%]\n]+) session%]")
	if name ~= nil and #name <= 40 then
		return name
	end
	return nil
end

-- Only the first line carries routing metadata; malformed envelopes stay ordinary text.
function Transcript.envelope(text: string): C.PromptEnv?
	local line = string.match(text, "^([^\n]*)") or ""
	local id, pane, title, reply, re = string.match(line,
		"^%[simul_message id: ([A-Za-z0-9_-]+); from: (%d+); title: ([^;%]\r\n]*); reply: (%a+); re: ([A-Za-z0-9_-]+)%]\r?$")
	if id == nil or (reply ~= "yes" and reply ~= "no") then return nil end
	if title == nil or utf8.len(title) == nil then return nil end
	local env = { id = id, from_pane = tonumber(pane), from_title = Progress.clip(title, 200),
		expects_reply = reply == "yes", reply_to = if re == "-" then nil else re }
	return if Feed.prompt_env(env) then env :: C.PromptEnv else nil
end

-- The body of a Simul message, without the envelope or the opening and closing
-- tags (omp/FEED.md §9). A clip can cut the closing tag. Nil without an envelope.
function Transcript.message_body(text: string): string?
	if Transcript.envelope(text) == nil then return nil end
	local rest = string.match(text, "^[^\n]*\n(.*)$") or ""
	local body = string.match(rest, "^<simul%-message [^\n]*>\n[^\n]*\n\n(.*)$")
	if body ~= nil then
		return string.match(body, "^(.*)\n</simul%-message>") or body
	end
	return rest
end

-- The text of a narration block: a thinking block omp marks `narration`
-- (Claude's words to the user between calls, not its reasoning), which Simul
-- treats as the agent's text. Nil for any other block.
local function narration(part: any): string?
	if part.type == "thinking" and part.narration == true and type(part.thinking) == "string" and part.thinking ~= "" then
		return part.thinking
	end
	return nil
end

-- The text of a user or assistant message's content: a string, or the `text`
-- and narration blocks of a list joined by newlines.
local function text_of(content: any): string
	if type(content) == "string" then
		return content
	end
	local parts: { string } = {}
	if type(content) == "table" then
		for _, part in content do
			if type(part) == "table" then
				local text = if part.type == "text" and type(part.text) == "string" then part.text else narration(part)
				if text ~= nil then
					table.insert(parts, text)
				end
			end
		end
	end
	return table.concat(parts, "\n")
end

-- Whether an assistant message's content holds nothing: no text and no tool
-- call (a thinking block alone counts as nothing; a narration block is text).
local function empty(content: any): boolean
	if type(content) == "string" then
		return string.find(content, "%S") == nil
	end
	if type(content) == "table" then
		for _, part in content do
			if type(part) == "table" then
				if part.type == "toolCall" then
					return false
				elseif part.type == "text" and type(part.text) == "string" and string.find(part.text, "%S") ~= nil then
					return false
				elseif string.find(narration(part) or "", "%S") ~= nil then
					return false
				end
			end
		end
	end
	return true
end

-- What a tool call shows as its target: a bash command's first line, else a
-- path (an edit's `input` names its files in its headers), a pattern, a query
-- or a URL.
local function target_of(args: any): string?
	if type(args) ~= "table" then
		return nil
	end
	local found: string? = nil
	if type(args.command) == "string" then
		for line in string.gmatch(args.command, "[^\n]+") do
			if string.match(line, "%S") then
				found = line
				break
			end
		end
	end
	for _, key in { "path", "file_path", "pattern", "query", "url" } do
		if found == nil and type(args[key]) == "string" then
			found = args[key]
		end
	end
	if found == nil and type(args.input) == "string" then
		found = string.match(args.input, "%[([^%]\n]-)#%x+%]") or string.match(args.input, "%*%*%* %a+ File: ([^\n]+)")
	end
	if found == nil or found == "" then
		return nil
	end
	return Progress.line(found, C.LIMIT.tool)
end

-- A tool call's whole input for the open card, when its line is tapped: a
-- command as written, else the first text argument (a path, a pattern, a
-- query, an edit's input), cut at LIMIT.tool_full. A write to an omp
-- `agent://` URL is a message to a subagent: its text or nothing, never its
-- address.
local function full_of(args: any): string?
	if type(args) ~= "table" then
		return nil
	end
	if type(args.path) == "string" and string.sub(args.path, 1, 8) == "agent://" and args.content ~= nil then
		return if type(args.content) == "string" and string.match(args.content, "%S") then Progress.clip(args.content, C.LIMIT.tool_full) else nil
	end
	for _, key in { "command", "input", "path", "file_path", "pattern", "query", "url", "task" } do
		local value = args[key]
		if type(value) == "string" and string.match(value, "%S") then
			return Progress.clip(value, C.LIMIT.tool_full)
		end
	end
	return nil
end

local function thought(part: any): C.StreamItem
	local text = if type(part.thinking) == "string" then part.thinking else nil
	return { k = "think", title = if text ~= nil then Progress.line(string.match(text, "%*%*(.-)%*%*") or text, C.LIMIT.stream_title) else "Thinking",
		text = if text ~= nil and text ~= "" then Progress.clip(text, C.LIMIT.stream_think) else nil }
end

-- Adds the subagents a `task` call starts (its `tasks`, each with a `name`
-- and a `task`) to `subs`, at most LIMIT.subagents in all.
local function subagents_of(subs: { C.Subagent }, args: any)
	if type(args) ~= "table" or type(args.tasks) ~= "table" then
		return
	end
	for _, item in args.tasks do
		if #subs >= C.LIMIT.subagents then
			return
		end
		if type(item) == "table" and type(item.name) == "string" and string.match(item.name, "^[%w_%-]+$") then
			local task = if type(item.task) == "string" then item.task else nil
			local line: string? = nil
			if task ~= nil then
				for text in string.gmatch(task, "[^\n]+") do
					local plain = string.gsub(text, "^#+%s*", "")
					if string.match(plain, "%S") and plain ~= "Target" then
						line = Progress.line(plain, C.LIMIT.tool)
						break
					end
				end
			end
			table.insert(subs, { name = item.name, task = line, state = "running" })
		end
	end
end

-- How many agents a `task` call starts when it is more than one (its
-- `tasks`); the single form starts one.
local function agents_of(args: any): number?
	local tasks = if type(args) == "table" then args.tasks else nil
	return if type(tasks) == "table" and #tasks > 1 then #tasks else nil
end

-- The open question of an `ask` tool call: the first question and its option
-- labels, cut to the limits.
local function dialog_of(args: any): C.Dialog?
	if type(args) ~= "table" or type(args.questions) ~= "table" then
		return nil
	end
	local first = args.questions[1]
	if type(first) ~= "table" or type(first.question) ~= "string" then
		return nil
	end
	local options: { string } = {}
	local more = 0
	if type(first.options) == "table" then
		for _, option in first.options do
			local label = if type(option) == "table" then option.label else option
			if type(label) ~= "string" then
				continue
			end
			if #options < C.LIMIT.options then
				table.insert(options, Progress.line(label, C.LIMIT.option))
			else
				more += 1
			end
		end
	end
	return { question = Progress.clip(first.question, C.LIMIT.question), options = options, more = if more > 0 then more else nil }
end

-- The names of an `ask` form's password fields (its call's `html`), whose
-- answers the card masks as omp's own result does. simul-feed.ts
-- passwordNames is the same.
local function password_names(args: any): { [string]: boolean }
	local names: { [string]: boolean } = {}
	local html = if type(args) == "table" then args.html else nil
	if type(html) ~= "string" then return names end
	for tag in string.gmatch(html, "<[Ii][Nn][Pp][Uu][Tt][^>]*>") do
		local lower = string.lower(tag)
		if string.find(lower, "type%s*=%s*[\"']?password") then
			local name = string.match(tag, "[Nn][Aa][Mm][Ee]%s*=%s*\"([^\"]*)\"")
				or string.match(tag, "[Nn][Aa][Mm][Ee]%s*=%s*'([^']*)'")
				or string.match(tag, "[Nn][Aa][Mm][Ee]%s*=%s*([^%s\"'>]+)")
			if name ~= nil then names[name] = true end
		end
	end
	return names
end

-- The user's answers to an `ask` call, from its result details, as omp shows
-- them: each named field's question and answer text (omp's HTML forms:
-- `answers` of `{ name, question, answer }`), or from an omp before HTML
-- forms (`{ question, selectedOptions, customInput }`, or `results` of
-- those). Password answers are masked; nil when nothing is shaped like an
-- answer. simul-feed.ts answersOf is the same.
local function answers_of(details: any, passwords: { [string]: boolean }): { C.Answer }?
	if type(details) ~= "table" then
		return nil
	end
	local out: { C.Answer } = {}
	local function add(question: string, answer: string)
		if #out < C.LIMIT.answered then
			table.insert(out, { question = Progress.clip(question, C.LIMIT.question), answer = Progress.clip(answer, C.LIMIT.answer_text) })
		end
	end
	if type(details.answers) == "table" then
		for _, one in details.answers do
			if type(one) ~= "table" or type(one.question) ~= "string" or type(one.answer) ~= "string" then continue end
			local masked = type(one.name) == "string" and passwords[one.name] == true
			add(one.question, if masked then string.rep("•", math.min(utf8.len(one.answer) or #one.answer, 12)) else one.answer)
		end
	else
		for _, one in if type(details.results) == "table" then details.results else { details } do
			if type(one) ~= "table" or type(one.question) ~= "string" then continue end
			local picked: { string } = {}
			if type(one.selectedOptions) == "table" then
				for _, option in one.selectedOptions do
					if type(option) == "string" then table.insert(picked, option) end
				end
			end
			if type(one.customInput) == "string" and string.find(one.customInput, "%S") then
				table.insert(picked, "Other: " .. one.customInput)
			end
			add(one.question, table.concat(picked, ", "))
		end
	end
	return if #out > 0 then out else nil
end

-- State kept in memory per pane for the open card and the judge --------------

type Memo = {
	tasks: { C.Task }?,
	blocked: { string },
	final: string?,
	stop: string?,
	ask: string?, -- the id of the open `ask` tool call
	working: boolean, -- a prompt or a tool call came after the last finished turn, or none finished yet
	tools: { C.Tool }, -- the last LIMIT.tools tool calls of the current turn
	work: C.Work?,
	stream: C.Stream?,
	jobs: { C.Job }?,
	work_kinds: { [string]: C.Tally },
	work_calls: { [string]: boolean }, -- counted ids; true once their failure was counted
	pending_hands: { [string]: { C.Hand } },
	-- Agents' messages omp put in its context after you stopped it: no turn
	-- has them yet (simul-feed.ts `owed`).
	owed: { { env: C.PromptEnv, text: string, at: number } }?,
	-- The newest reply ended as your stop, and no turn began since
	-- (simul-feed.ts `userStopped`).
	user_stopped: boolean?,
	say: string?, -- omp's newest text of the current turn, while it works
	say_at: number?, -- when omp wrote `say` (epoch s)
	-- The agent's open `needs_you` request while the turn works (omp/FEED.md
	-- `turn.needs_you`): what you must do, and when omp wrote the call.
	needs_you: { action: string, at: number }?,
	subs: { C.Subagent }, -- the `task` subagents of the current turn
	tan_files: { dir: string, paths: { [string]: boolean } }?, -- this session's /tan dispatches across turns
	started: number?, -- epoch s of the current turn's prompt, when its line was read
	feed: any?, -- the last validated host payload; never evidence after it expires
	full: boolean?, -- false when final contains only the judge's tail
	final_id: string?,
	final_at: number?, -- when omp wrote `final` (epoch s); nil when unknown
	full_text: string?, -- transcript-only full text, separate from the feed's judge tail
	-- The turn's replies (Contracts.Reply), as the open card and the judge
	-- read them: `earlier`, its complete replies before `final`, oldest first
	-- (a feed sends only their ends: `cut`); `after`, the kinds of hidden
	-- message that came before `final` when it is a later reply; `missing`,
	-- an earlier reply the feed's size guard dropped and no transcript read
	-- has given back (the turn is not judged without it).
	earlier: { C.Reply },
	after: { string }?,
	missing: boolean?,
	prompt: string?, -- the prompt that began the turn, cut at LIMIT.prompt (the classifier's context)
	prompt_whole: string?, -- that prompt cut at LIMIT.rewound, only when LIMIT.prompt cut it (a hold menu's Copy prompt)
	blocks: { Reasons.Block }?, -- the turn's visible text blocks as the transcript fold read them (Fold.blocks)
}

-- The transcript fold's replies of a pane's current turn, kept apart from the
-- memo: while a feed is fresh the host adopts it after every slice of a
-- transcript read, and that replaces the memo, so the fold goes on from here.
-- `earlier`: the complete replies before `final` (the first and the newest
-- LIMIT.replies - 1 after it); `after`: the kinds before `final` when it is a
-- later reply; `replied`: a complete reply ended this turn; `pending`: the
-- kinds seen since the last one; `final`, `final_id` and `complete`: the last
-- message that ended the turn, as the transcript holds it, and whether it is
-- a complete reply.
type Fold = {
	earlier: { C.Reply },
	after: { string }?,
	replied: boolean?,
	pending: { string },
	final: string?,
	final_id: string?,
	complete: boolean?,
	final_at: number?, -- when omp wrote `final`
	-- Every visible text block of the turn in order (the classifier's input,
	-- each with what came just before it), at most LIMIT.classify_text
	-- characters (`chars`) of them, the end kept. `before` is what came just
	-- before the next block (a CLASSIFY.AFTER text); `before_kinds`, the kinds
	-- of the hidden messages that came since the last text or tool result;
	-- `woke`, a message that answers a wait (Reasons.WAKES) came since the
	-- last block, tool results or not.
	blocks: { Reasons.Block },
	-- The fold saw the turn's prompt, so `blocks` is the whole turn (a read that
	-- began mid-turn, or a fold started again from a later offset, is not).
	opened: boolean?,
	-- The fold saw where the turn began (its prompt, even one the reader cut),
	-- so its `earlier` starts with the turn's first reply.
	bounded: boolean?,
	start_irc: string?, -- the live opener seen by this fold, if any
	irc_end: string?, -- the feed's final reply seen after that opener
	chars: number,
	before: string,
	before_kinds: { string }?,
	woke: boolean?,
}

local folds: { [number]: Fold } = {}

-- What the transcript read of the current turn's `ask` forms, kept apart
-- from the memo for the same reason as the fold: the password field names
-- of each call this turn showed (by call id), and the newest answers.
-- The feed's stream uses these answers when the size guard omits them.
-- `html`, `form`: the newest ask call's form while it waits for its answer
-- (its call id `call`), and its parse once asked for (`Transcript.ask_form`;
-- false: it does not parse). `last`: that call's id, form and dialog, kept
-- after its result: a resumed omp ends the call ("Ask input was cancelled")
-- and then runs the same call again (`tool_start`), which opens it again.
-- `said`: what the newest ask call showed with its form (`Transcript.ask_text`),
-- `posts`: the same text as its posts, each with its time (`Transcript.ask_posts`),
-- `said_at`: when omp wrote that call. `file`: for an ask made from an
-- `eval` cell (`eval_ask`), the file the cell read its form from, read into
-- `html` once the card asks for the form.
type Asked = {
	passwords: { [string]: { [string]: boolean } },
	answers: { C.Answer }?,
	at: number?,
	timed_out: boolean?,
	cancelled: boolean?,
	call: string?,
	html: string?,
	file: string?,
	form: any?,
	-- `form`: its parse for a cancelled ask (Transcript.cancelled_ask; false: none).
	last: { call: string, html: string?, file: string?, dialog: C.Dialog?, form: any? }?,
	said: string?,
	posts: { C.AskPost }?,
	said_at: number?,
}
local asked: { [number]: Asked } = {}

-- The open ask's form from the feed's form file (FEED.md §4.10), by pane: its
-- call, the `eval` cell that made it (`cell`, the call the transcript holds),
-- its html (nil while the file did not read; `at`, the last try) and its
-- parse. It comes before the transcript's (`asked`): a transcript read can
-- time out on a large session file.
local fed_asks: { [number]: { call: string, cell: string?, html: string?, at: number, form: any? } } = {}
-- The last ask call whose result the transcript holds, by pane: the feed can
-- still name it until its next write, and its form is not the next ask's.
local ended_asks: { [number]: string } = {}

-- Recover an `ask` made from an `eval` cell (`tool.ask({ html = … })` in
-- JS or Python). The transcript holds the cell code, not a separate ask call.
-- Without the HTML, the card cannot show all the form's text.
-- Return `html` for a plain string or `file` for the path in a `read("…")`
-- call. Return nil for other calls.
local function eval_ask(name: string, args: any): { html: string?, file: string? }?
	if name ~= "eval" or type(args) ~= "table" or type(args.code) ~= "string" then
		return nil
	end
	local code: string = args.code
	if string.find(code, "tool%.ask%s*%(") == nil then
		return nil
	end
	-- `html: …` (JS), `"html": …` (a Python dict) or `html=…`, then one
	-- string that ends the value.
	local key = "html[\"']?%s*[:=]%s*"
	local html = string.match(code, key .. "`([^`$]*)`%s*[,}%)]")
		or string.match(code, key .. '"""(.-)"""%s*[,}%)]')
		or string.match(code, key .. "'''(.-)'''%s*[,}%)]")
		or string.match(code, key .. '"([^"\\\n]*)"%s*[,}%)]')
		or string.match(code, key .. "'([^'\\\n]*)'%s*[,}%)]")
	if html ~= nil and string.find(html, "<", 1, true) ~= nil then
		return { html = html }
	end
	return { file = string.match(code, "read%(%s*[\"']([^\"'\n]+)[\"']") }
end

-- The current turn's posts since the last ask answer, oldest first: assistant
-- messages without an ask call and successful `write` calls to an `out://`
-- path. omp shows these writes in chat without ending the turn. An agent can
-- put its findings in either place and then ask without repeating them.
-- The ask takes both kinds into `said` so the card keeps that context.
-- Keep the newest LIMIT.posts of each kind. A message cannot displace an
-- `out://` post that the form refers to. If the card runs out of space,
-- drop message text before post text.
type Post = { id: string?, text: string, said: boolean?, at: number? }
local posts: { [number]: { Post } } = {}

-- `said` stays under the roster's cut (roster.luau `cut_text` marks a text of
-- LIMIT.full_text bytes or more as cut), so the ask's own text is never cut.
local SAID_BYTES = C.LIMIT.full_text - 1

-- At most `limit` bytes (4 or more), cut on a character boundary with "…".
local function clip_bytes(text: string, limit: number): string
	if #text <= limit then
		return text
	end
	local at = limit - 3
	while at > 0 and bit32.band(string.byte(text, at + 1) or 0, 0xC0) == 0x80 do
		at -= 1
	end
	return string.sub(text, 1, at) .. "…"
end

-- The index of `list`'s oldest message text, nil when it holds none.
local function oldest_said(list: { Post }): number?
	for i, item in list do
		if item.said then return i end
	end
	return nil
end

-- Adds a post to `pane`'s list; past LIMIT.posts of its kind (message texts,
-- `out://` writes) the oldest of that kind goes.
local function add_post(pane: number, post: Post)
	local list = posts[pane] or {}
	posts[pane] = list
	table.insert(list, post)
	local kind, count, first = post.said == true, 0, nil
	for i, item in list do
		if (item.said == true) == kind then
			count += 1
			first = first or i
		end
	end
	if count > C.LIMIT.posts and first ~= nil then
		table.remove(list, first)
	end
end

-- `pane`'s posts as an ask's card shows them, oldest first, in at most `room`
-- bytes (4 or more) once joined by a blank line: the oldest message texts go
-- until the rest fits, then the end is cut (the post it falls in ends in "…").
local function fit_posts(pane: number, room: number): { C.AskPost }
	local list = table.clone(posts[pane] or {})
	local size = 0
	for i, item in list do size += #item.text + (if i > 1 then 2 else 0) end
	while size > room do
		local drop = oldest_said(list)
		if drop == nil then break end
		size -= #list[drop].text + (if #list > 1 then 2 else 0)
		table.remove(list, drop)
	end
	local out: { C.AskPost } = {}
	local left = room
	for i, item in list do
		local gap = if i > 1 then 2 else 0
		if #item.text + gap <= left then
			table.insert(out, { text = item.text, at = item.at })
			left -= #item.text + gap
		else
			if left - gap >= 4 then
				table.insert(out, { text = clip_bytes(item.text, left - gap), at = item.at })
			end
			break
		end
	end
	return out
end

local memos: { [number]: Memo } = {}

-- What the transcript read itself saw last, apart from the memo that each
-- feed adoption rebuilds: the newest to-do list (`tasks_seen` once a todo
-- result was read; `tasks` nil then means no list) and the newest ended
-- message's whole text. A read that goes on from its kept offset across feed
-- revisions never reads those lines again, so a feed revision that still
-- names the older list or message must not erase them. A read that starts
-- over, a gap and a new binding drop it.
type Read = { tasks: { C.Task }?, tasks_seen: boolean, final_id: string?, final: string? }
local reads: { [number]: Read } = {}

local function read_of(pane: number): Read
	local r = reads[pane]
	if r == nil then
		r = { tasks_seen = false }
		reads[pane] = r
	end
	return r
end

-- The writer and turn of the last feed adopted for a pane. A lost feed
-- (`clear_feed`) and a transcript read that starts over both drop `memo.feed`;
-- `hold` still tells the same turn from a new one when the feed comes back.
local adopted: { [number]: { pid: number, bound_at: number, started: number? } } = {}

local function fresh(): Memo
	return { tasks = nil, blocked = {}, final = nil, stop = nil, ask = nil, working = true,
		tools = {}, work = nil, work_kinds = {}, work_calls = {}, pending_hands = {}, say = nil, subs = {}, earlier = {} }
end

-- A new turn (a prompt) or a read that cannot see the turn's start: no reply
-- of it is known yet.
local function new_fold(): Fold
	return { earlier = {}, pending = {}, blocks = {}, chars = 0, before = C.CLASSIFY.AFTER.opening }
end

-- A hidden message (Contracts.AFTER's kinds): after a complete reply of the
-- turn it is part of what made omp go on; before the first one it is part of
-- the work.
local function went_on(fold: Fold, kind: any)
	local name = if type(kind) == "string" and kind ~= "" then Progress.line(kind, C.LIMIT.after_kind) else "custom"
	local hidden = fold.before_kinds or {}
	fold.before_kinds = hidden
	if not table.find(hidden, name) and #hidden < C.LIMIT.after_kinds then
		table.insert(hidden, name)
	end
	if Reasons.WAKES[name] then
		fold.woke = true
	end
	if not fold.replied then
		return
	end
	if not table.find(fold.pending, name) and #fold.pending < C.LIMIT.after_kinds then
		table.insert(fold.pending, name)
	end
end

-- A visible text block of the agent: it takes what came just before it as its
-- label, and the next block is "its own earlier text" unless a hidden message,
-- a tool result or a dialog's answer comes first.
local function add_block(fold: Fold, text: string)
	local after = if fold.before_kinds ~= nil then Reasons.after_text(fold.before_kinds) else fold.before
	table.insert(fold.blocks, { after = after, text = text, woke = fold.woke })
	fold.before, fold.before_kinds, fold.woke = C.CLASSIFY.AFTER.own, nil, nil
	fold.chars += utf8.len(text) or #text
	if fold.chars > C.LIMIT.classify_text then
		fold.blocks = Reasons.fit_blocks(fold.blocks)
		fold.chars = 0
		for _, block in fold.blocks do
			fold.chars += utf8.len(block.text) or #block.text
		end
	end
end

-- A message that ended the turn (any stop). The one before it, when it was a
-- complete reply of this turn, becomes an earlier reply (past LIMIT.replies
-- the oldest after the first goes). This one is a later reply when a
-- complete reply came before it: what came between is its `after`. An error
-- or an abort is no reply.
local function ended_turn(fold: Fold, id: string, text: string?, complete: boolean, at: number)
	if fold.complete and fold.final ~= nil then
		table.insert(fold.earlier, { text = fold.final, after = fold.after, at = fold.final_at })
		if #fold.earlier > C.LIMIT.replies then
			table.remove(fold.earlier, 2)
		end
	end
	fold.after = if complete and fold.replied then fold.pending else nil
	if complete then
		fold.replied = true
		fold.pending = {}
	end
	fold.final, fold.final_id, fold.complete, fold.final_at = text, id, complete, at
end

local function reset_work(memo: Memo, started: number?, complete: boolean)
	memo.work = { kinds = {}, calls = 0, failed = 0, thoughts = 0, started = started, whole = complete }
	memo.work_kinds = {}
	memo.work_calls = {}
end

local function work_of(memo: Memo): C.Work
	if memo.work == nil then reset_work(memo, nil, false) end
	return memo.work :: C.Work
end

local function count_call(memo: Memo, raw_name: string, id: any)
	local name = string.lower(raw_name)
	if name == "todo" or name == "ask" then return end
	local work = work_of(memo)
	local kind = memo.work_kinds[name]
	if kind == nil then
		kind = { name = name, n = 0 }
		memo.work_kinds[name] = kind
		table.insert(work.kinds, kind)
	end
	kind.n += 1
	work.calls += 1
	if type(id) == "string" and memo.work_calls[id] == nil then memo.work_calls[id] = false end
end

local function count_failure(memo: Memo, id: string)
	if memo.work_calls[id] == false then
		work_of(memo).failed += 1
		memo.work_calls[id] = true
	end
end

local function stream_of(memo: Memo): C.Stream
	if memo.stream == nil then memo.stream = { items = {}, omitted = 0, whole = false } end
	return memo.stream :: C.Stream
end

-- omp's `async-result` says how background jobs ended: their calls end now.
-- A cancelled job has no result, so its call stays unknown.
local function jobs_ended(memo: Memo, jobs: { any }, at: number?)
	for _, job in jobs do
		if type(job) ~= "table" or type(job.jobId) ~= "string" or (job.status ~= "completed" and job.status ~= "failed") then
			continue
		end
		for _, item in stream_of(memo).items do
			if item.bg ~= job.jobId then continue end
			item.bg, item.job_end = nil, at
			if job.status == "failed" and item.id ~= nil then
				item.failed = true
				count_failure(memo, item.id :: string)
				for _, tool in memo.tools do
					if tool.id == item.id then tool.failed = true end
				end
			end
		end
	end
end

local function add_item(memo: Memo, item: C.StreamItem)
	local stream = stream_of(memo)
	table.insert(stream.items, item)
	if #stream.items > C.LIMIT.stream_items then
		table.remove(stream.items, 1)
		stream.omitted += 1
	end
end

-- Whether an earlier reply of a feed (`turn.replies`) holds less than its
-- whole text: the end only, or nothing after the size guard.
local function partial_reply(reply: any): boolean
	return reply.chars > 0 and (reply.tail == nil or reply.chars > (utf8.len(reply.tail) or #reply.tail))
end

-- The host validates the payload before adoption. A heartbeat keeps any
-- transcript-only detail already read for this revision. A changed revision
-- replaces it; the explicit detail pass may fill only fields the feed omits.
function Transcript.adopt_feed(pane: number, value: any, preserve_detail: boolean?)
	local old = memos[pane]
	local previous = if old ~= nil then old.feed else nil
	local same = previous ~= nil and previous.pid == value.pid and previous.bound_at == value.bound_at and previous.rev == value.rev
	local detail = if preserve_detail or same then old else nil
	local memo = fresh()
	local turn = value.turn
	local start_irc = C.read_start_irc(turn.start_irc)
	local prior = adopted[pane]
	if prior ~= nil and (prior.pid ~= value.pid or prior.bound_at ~= value.bound_at) then
		reads[pane] = nil
	end
	adopted[pane] = { pid = value.pid, bound_at = value.bound_at, started = turn.started_at }
	local known = reads[pane]
	local last = turn.last
	memo.feed = value
	memo.working = turn.working
	memo.started = turn.started_at
	if old ~= nil and old.started == turn.started_at then memo.pending_hands = old.pending_hands end
	memo.say = turn.say
	memo.say_at = turn.say_at
	memo.needs_you = if turn.needs_you ~= nil then { action = turn.needs_you.action, at = turn.needs_you.at } else nil
	memo.prompt = turn.prompt
	if turn.items ~= nil or start_irc ~= nil then
		-- Use the transcript's answers from this turn when the size guard omits them.
		local seen = asked[pane]
		local own = turn.answers == nil and seen ~= nil and seen.answers ~= nil and seen.at ~= nil
			and turn.started_at ~= nil and seen.at >= turn.started_at
		local answers = if own then (seen :: Asked).answers elseif turn.answers ~= nil then turn.answers else nil
		-- Row by row: the host's JSON arrays carry a protected metatable that
		-- table.clone refuses.
		local rows: { C.Answer }? = nil
		if answers ~= nil then
			rows = {}
			for _, row in answers do table.insert(rows :: { C.Answer }, { question = row.question, answer = row.answer }) end
		end
		memo.stream = { items = {}, omitted = turn.items_omitted or 0, whole = turn.items_whole == true,
			prompt = turn.prompt, started = turn.started_at, start_irc = start_irc, guest = turn.guest, answers = rows,
			answers_at = if own then (seen :: Asked).at else turn.answers_at,
			answers_timed_out = if own then (seen :: Asked).timed_out else turn.answers_timed_out,
			answers_cancelled = if own then (seen :: Asked).cancelled else turn.answers_cancelled }
		for _, item in turn.items or {} do table.insert((memo.stream :: C.Stream).items, Kv.shallow(item)) end
		Transcript.release(pane)
	elseif detail ~= nil then
		memo.stream = detail.stream
	end
	if value.jobs ~= nil then
		memo.jobs = {}
		for _, job in value.jobs do table.insert(memo.jobs :: { C.Job }, Kv.shallow(job)) end
	end
	memo.ask = if value.dialog ~= nil then "" else nil
	memo.stop = if last ~= nil then last.stop else nil
	memo.final_id = if last ~= nil then last.id else nil
	memo.final = if last ~= nil then last.final_tail else nil
	memo.final_at = if last ~= nil and type(last.at) == "number" then last.at else nil
	memo.full = last == nil or last.final_chars == 0 or (last.final_chars <= 6000 and last.final_tail ~= nil)
	if not memo.full and memo.final_id ~= nil and known ~= nil and known.final_id == memo.final_id and known.final ~= nil then
		memo.full_text = known.final
		memo.full = true
		if memo.final == nil then
			memo.final = memo.full_text
		end
	elseif not memo.full and detail ~= nil and detail.full ~= false and detail.final_id == memo.final_id and memo.final_id ~= nil then
		memo.full_text = detail.full_text or detail.final
		memo.full = memo.full_text ~= nil
		if memo.final == nil then
			memo.final = memo.full_text
		end
	end
	-- The turn's earlier replies and what came before the last one; a writer
	-- before 0.69.0 sends neither, so its turns read as one reply. The feed
	-- holds only each reply's end (or none, after its size guard): once the
	-- transcript fold has read up to this same message, with as many replies,
	-- its whole replies stand in. Until then a dropped reply keeps the turn
	-- from the judge (`missing`).
	memo.after = if last ~= nil then last.after else nil
	local whole, dropped, count = true, false, 0
	for _, reply in turn.replies or {} do
		count += 1
		local cut = partial_reply(reply)
		whole = whole and not cut
		if reply.tail ~= nil then
			table.insert(memo.earlier, { text = reply.tail, cut = if cut then true else nil, after = reply.after, at = reply.at })
		elseif reply.chars > 0 then
			dropped = true
		end
	end
	local fold = folds[pane]
	if fold ~= nil and fold.start_irc ~= (if start_irc ~= nil then start_irc.id else nil) then fold = nil end
	if not whole and fold ~= nil and fold.final_id ~= nil and fold.final_id == memo.final_id and #fold.earlier == count then
		memo.earlier = fold.earlier
	elseif dropped then
		memo.missing = true
	end
	-- A writer before Simul 0.367.3 sends no reply times: the fold's stand in
	-- for the same replies, so the card can place them around your answers.
	-- The fold must know the whole turn (`bounded`) and the feed must have seen
	-- its prompt (the writer replays fewer entries than the reader reads, so
	-- their first replies can differ), and each reply must end the fold's reply
	-- at its place.
	if fold ~= nil and fold.bounded == true and turn.items_whole == true and memo.earlier ~= fold.earlier
		and fold.final_id ~= nil and fold.final_id == memo.final_id and #fold.earlier == count and #memo.earlier == count then
		for i, reply in memo.earlier do
			local own = fold.earlier[i]
			if reply.at == nil and #own.text >= #reply.text and string.sub(own.text, -#reply.text) == reply.text then
				reply.at = own.at
			end
		end
	end
	-- The feed carries no identity of its prompt that the transcript shares, so only the same
	-- turn start restores it: a time within a few seconds can be the previous prompt, which a
	-- transcript slice ending there has not yet followed to this one. No prompt beats a wrong one.
	if memo.prompt == nil and detail ~= nil and detail.started == turn.started_at then
		memo.prompt = detail.prompt
		-- The stream the card shows carries it too (the feed's size guard drops `turn.prompt`).
		if memo.stream ~= nil and memo.stream.prompt == nil then memo.stream.prompt = detail.prompt end
	end
	-- The transcript fold's blocks stand in for the feed's replies while the
	-- fold has read up to this same message.
	if fold ~= nil and fold.opened and fold.final_id ~= nil and fold.final_id == memo.final_id then
		memo.blocks = fold.blocks
	end
	if value.todo ~= nil and Feed.stale_todo(value) then
		memo.blocked = {}
		memo.tasks = nil
	elseif value.todo ~= nil then
		memo.blocked = value.todo.blocked
		if value.todo.phases ~= nil then
			local progress = Progress.from_details({ phases = value.todo.phases }, true)
			memo.tasks = if progress ~= nil then progress.tasks else nil
		elseif value.todo.phases_omitted and known ~= nil and known.tasks_seen then
			memo.tasks = known.tasks
		elseif value.todo.phases_omitted and detail ~= nil then
			memo.tasks = detail.tasks
		end
	end
	for _, tool in value.tools do
		local full = tool.full
		if full == nil and detail ~= nil and tool.id ~= nil then
			for _, held in detail.tools do
				if held.id == tool.id then
					full = held.full
					break
				end
			end
		end
		-- Running: the feed saw the call start (tool_execution_start) and not end.
		local running = tool.started_at ~= nil and tool.ended_at == nil and turn.working
		table.insert(memo.tools, { id = tool.id, name = tool.name, target = tool.target, full = full, failed = tool.failed, running = running })
	end
	if #memo.tools == 0 and value.tool ~= nil and detail ~= nil then
		memo.tools = detail.tools
	end
	reset_work(memo, turn.started_at, turn.work ~= nil)
	local work = work_of(memo)
	work.ended = if not turn.working and last ~= nil then last.at else nil
	if turn.work ~= nil then
		for _, kind in turn.work.kinds do
			local tally = { name = kind.name, n = kind.n }
			table.insert(work.kinds, tally)
			memo.work_kinds[tally.name] = tally
		end
		work.calls, work.failed, work.thoughts = turn.work.calls, turn.work.failed, turn.work.thoughts
		for _, tool in value.tools do
			local name = string.lower(tool.name)
			if tool.id ~= nil and name ~= "todo" and name ~= "ask" then memo.work_calls[tool.id] = tool.failed == true end
		end
	else
		work.thoughts = nil
		for _, tool in value.tools do
			count_call(memo, tool.name, tool.id)
			local name = string.lower(tool.name)
			if tool.failed and name ~= "todo" and name ~= "ask" then
				if tool.id ~= nil then count_failure(memo, tool.id) else work.failed += 1 end
			end
		end
	end
	memo.subs = Subagents.feed_rows(value)
	if old ~= nil then memo.tan_files = old.tan_files end
	memos[pane] = memo
end

function Transcript.feed_needs_detail(value: any): boolean
	if value.turn.hands == nil or value.turn.answers == nil then return true end
	if value.turn.working and value.turn.items == nil then return true end
	local last = value.turn.last
	if last ~= nil and (last.final_chars > 6000 or (last.final_chars > 0 and last.final_tail == nil)) then
		return true
	end
	-- A failed turn's words come from the transcript when the feed has none
	-- (a writer before Simul 0.375.0, which a running omp keeps until it
	-- restarts, or a value over the cap).
	if last ~= nil and last.stop == "error" and last.error == nil then
		return true
	end
	for _, reply in value.turn.replies or {} do
		if partial_reply(reply) then
			return true
		end
	end
	if value.todo ~= nil and value.todo.phases_omitted and not Feed.stale_todo(value) then
		return true
	end
	if value.tools_full_omitted then return true end
	-- An `ask` call's form (its HTML) and the answers it masks come only
	-- from the transcript (`asked`); an open ask can have left the last
	-- eight tool rows.
	if value.dialog ~= nil or (type(value.wait) == "table" and value.wait.kind == "ask") then return true end
	for _, tool in value.tools do
		local name = string.lower(tool.name)
		-- A running `eval` can also open an ask whose form the feed omits.
		if name == "ask" or (name == "eval" and tool.ended_at == nil) then return true end
	end
	return false
end

function Transcript.feed(pane: number, now: number): any?
	local memo = memos[pane]
	local value = if memo ~= nil then memo.feed else nil
	return if Feed.fresh(value, now) then value else nil
end

-- A failed host validation revokes feed authority without losing last-good
-- detail while the ordinary transcript reader catches up.
function Transcript.clear_feed(pane: number)
	local memo = memos[pane]
	if memo ~= nil then
		memo.feed = nil
	end
	fed_asks[pane] = nil
end

-- The judge may use the tail. The open card must never call it full text.
function Transcript.full_final_text(pane: number): string?
	local memo = memos[pane]
	return if memo ~= nil and memo.full ~= false then memo.full_text or memo.final else nil
end

-- The prompt that began `pane`'s current turn (envelope and prefix
-- included), and whether it is whole. A longer copy kept by the read that
-- saw the prompt counts only while it still starts the turn the memo shows
-- (a feed can start a new turn without it).
function Transcript.prompt(pane: number): (string?, boolean)
	local memo = memos[pane]
	local prompt = if memo ~= nil then memo.prompt else nil
	if memo == nil or prompt == nil then
		return nil, false
	end
	local whole = memo.prompt_whole
	if whole ~= nil and Progress.clip(whole, C.LIMIT.prompt) == prompt then
		return whole, (utf8.len(whole) or #whole) < C.LIMIT.rewound
	end
	return prompt, (utf8.len(prompt) or #prompt) < C.LIMIT.prompt
end

-- Your answers to the newest `ask` of `pane`'s current turn; nil for none.
function Transcript.answers(pane: number): { C.Answer }?
	local memo = memos[pane]
	local stream = if memo ~= nil then memo.stream else nil
	return if stream ~= nil and stream.answers ~= nil and #stream.answers > 0 then stream.answers else nil
end

-- The whole to-do list of `pane` (at most Contracts.LIMIT.todo_items of
-- LIMIT.todo_text), kept in memory by the host half. roster.luau runs in the
-- same VM (host.luau requires it), so the open card reads it here. The
-- published turns also carry validated feed payloads for window consumers.
function Transcript.tasks(pane: number): { C.Task }?
	local memo = memos[pane]
	return if memo ~= nil then memo.tasks else nil
end

-- Whether the host should read `pane`'s form file for open ask `call` (nil:
-- the feed shows none): a new call, or one whose file did not read 5 s ago.
function Transcript.feed_ask_due(pane: number, call: string?, now: number): boolean
	local held = fed_asks[pane]
	if call == nil then return held ~= nil end
	return held == nil or held.call ~= call or (held.html == nil and now - held.at >= 5)
end

-- What the feed says of `pane`'s open ask: `call` (nil for none), the html
-- its form file gave (nil when it did not read) and the `eval` cell that
-- made it (`cell`).
function Transcript.feed_ask(pane: number, call: string?, html: string?, now: number, cell: string?)
	fed_asks[pane] = if call ~= nil then { call = call, cell = cell, html = html, at = now } else nil
end

-- The html of an `eval` cell's ask, from the file it read its form from
-- (`file`): omp keeps a session's `local://` files beside its file, in
-- `local/`. `known` is false when the name does not resolve yet (no session
-- path), so the caller tries again later.
local function file_html(pane: number, file: string): (string?, boolean)
	local name = string.match(file, "^local://(.+)$")
	local dir = Transcript.sub_dir(Transcript.session(pane))
	local path = if name ~= nil then (if dir ~= nil and string.find(name, "..", 1, true) == nil then dir .. "/local/" .. name else nil)
		elseif string.sub(file, 1, 1) == "/" then file
		else nil
	if path == nil and name ~= nil then
		return nil, false
	end
	return if path ~= nil then Transcript.read_file(path) else nil, true
end

-- The whole form of `pane`'s newest ask call that has no answer yet, parsed
-- once; nil when there is none or it does not parse: the feed's form file's
-- (`Transcript.feed_ask`) unless the transcript already holds a newer open
-- call (the feed names the last one until its next write), else the call's
-- `html` in the transcript (lib/form.luau), or for an `eval` cell's ask the
-- file it read the form from. The roster's cards keep their own answers to
-- the form from it (lib/form_answers.luau, which checks it against the form
-- the pane shows).
function Transcript.ask_form(pane: number): any?
	local fed = fed_asks[pane]
	local seen = asked[pane]
	-- The transcript holds the calling `eval` cell's code. The code can build
	-- the form at runtime rather than include its HTML directly.
	local held = if fed ~= nil then fed.cell or fed.call else nil
	if fed ~= nil and fed.html ~= nil and ended_asks[pane] ~= held and (seen == nil or seen.call == nil or seen.call == held) then
		if fed.form == nil then
			local ok, form = pcall(require("./form").parse, fed.html)
			fed.form = if ok and form ~= nil then form else false
		end
		if fed.form ~= false then
			return fed.form
		end
	end
	if seen ~= nil and seen.call ~= nil and seen.html == nil and seen.file ~= nil then
		local html, known = file_html(pane, seen.file)
		if known then
			seen.file = nil
			seen.html = html
		end
	end
	if seen == nil or seen.html == nil then
		return nil
	end
	if seen.form == nil then
		local ok, form = pcall(require("./form").parse, seen.html)
		seen.form = if ok and form ~= nil then form else false
	end
	return if seen.form == false then nil else seen.form
end

-- The ask you cancelled at the end of `pane`'s finished turn. omp aborts the
-- turn at a cancel, so the turn has no final message, and the card shows
-- this in its place: what the call showed with its form (`said`, as
-- Transcript.ask_text), the form with its sections and fields
-- (Form.parse_parts, parsed once; nil when the call has no html or it does
-- not parse), the first question of an ask without html (`dialog`), and when
-- you cancelled it. Nil for any other turn, for an ask with no form or
-- question to draw, and while the read does not hold the turn's start.
function Transcript.cancelled_ask(pane: number): C.CancelledAsk?
	local memo, seen = memos[pane], asked[pane]
	if memo == nil or memo.working or memo.final ~= nil or seen == nil or seen.cancelled ~= true or seen.call ~= nil then
		return nil
	end
	-- A read that lost the turn's start (a gap) cannot tell this turn's cancel
	-- from an earlier turn's.
	if memo.started == nil or seen.at == nil or seen.at < memo.started then
		return nil
	end
	local last = seen.last
	if last == nil then
		return nil
	end
	if last.form == nil then
		local html, known = last.html, true
		if html == nil and last.file ~= nil then
			html, known = file_html(pane, last.file)
		end
		if known then
			local ok, form = false, nil
			if html ~= nil then
				ok, form = pcall(require("./form").parse_parts, html)
			end
			last.form = if ok and form ~= nil then form else false
		end
	end
	local form = if type(last.form) == "table" then last.form else nil
	-- An ask the card cannot draw (a swipe deck) keeps the cancelled bubble.
	if form == nil and last.dialog == nil then
		return nil
	end
	return { said = seen.said, form = form, dialog = last.dialog, at = seen.at }
end

-- A file's text, at most ASK_FILE_BYTES; nil when it cannot be read. Tests
-- replace it.
local ASK_FILE_BYTES = 262144
function Transcript.read_file(path: string): string?
	local ok, text = pcall(function()
		return tern.fs.read(path, ASK_FILE_BYTES)
	end)
	return if ok and type(text) == "string" then text else nil
end

-- What `pane`'s newest ask call that has no answer yet showed with its form:
-- the turn's posts since the last answer (its messages' text and `out://`
-- writes, oldest first), then the text of the message that holds the call
-- whole, each apart by a blank line
-- (at most Contracts.LIMIT.full_text), and when omp wrote the call (nil when
-- its entry has no time). Nil when there is no open call or it showed
-- nothing. The read can trail the pane: the caller checks the time against
-- the dialog's.
function Transcript.ask_text(pane: number): (string?, number?)
	local seen = asked[pane]
	if seen == nil or seen.call == nil then
		return nil, nil
	end
	return seen.said, seen.said_at
end

-- `Transcript.ask_text` as its posts, oldest first, each with its time (nil
-- when the entry had none); the message that holds the call, when it has
-- text, is last and `own`. Nil when there is no open call or it showed nothing.
function Transcript.ask_posts(pane: number): { C.AskPost }?
	local seen = asked[pane]
	return if seen ~= nil and seen.call ~= nil then seen.posts else nil
end

-- The final message of `pane`'s last finished turn (at most
-- Contracts.LIMIT.full_text), kept in memory for the open card's full text;
-- nil when the turn wrote no text, it was not read, or its line was over the
-- line cap.
function Transcript.final_text(pane: number): string?
	local memo = memos[pane]
	return if memo ~= nil then memo.final else nil
end

-- The finished turn of `pane` as the judge reads it: its complete replies,
-- oldest first (Contracts.Reply), the last being the final message. Nil when
-- the final message has no text, or while an earlier reply is missing (the
-- feed dropped it and no transcript read gave it back). Read it only for a
-- turn that ended in a complete reply (`stop` "stop" or "length").
function Transcript.turn_replies(pane: number): { C.Reply }?
	local memo = memos[pane]
	if memo == nil or memo.final == nil or memo.missing then
		return nil
	end
	local out: { C.Reply } = table.clone(memo.earlier)
	table.insert(out, { text = memo.final, after = memo.after })
	return out
end

-- The finished turn of `pane` as the classifier reads it, with the message
-- that started it as context. `who`: Reasons.who of the prompt's sender. The
-- blocks are the turn's visible text in order, each with what came just
-- before it (at most LIMIT.classify_text characters, the end kept): those the
-- transcript fold read when it has the whole turn (`blocks`), else the
-- replies a feed sent (their ends; the first reply follows the opening, a
-- later one the hidden messages `after` names). Nil when the turn has no
-- final text, an earlier reply is missing (as turn_replies), or no block.
function Transcript.classify_input(pane: number, who: string): Reasons.ClassifyInput?
	local replies = Transcript.turn_replies(pane)
	local memo = memos[pane]
	if replies == nil or memo == nil then
		return nil
	end
	local blocks: { Reasons.Block } = {}
	if memo.blocks ~= nil and #memo.blocks > 0 then
		blocks = memo.blocks
	else
		for i, reply in replies do
			table.insert(blocks, { after = if i == 1 then C.CLASSIFY.AFTER.opening else Reasons.after_text(reply.after or {}),
				text = reply.text, woke = if i > 1 and Reasons.wakes(reply.after) then true else nil })
		end
	end
	blocks = Reasons.fit_blocks(blocks)
	if #blocks == 0 then
		return nil
	end
	return { opening = memo.prompt or "", who = who, blocks = blocks }
end

-- What the classifier reads for a mid-turn request (Reasons.midturn): the
-- prompt that started `pane`'s working turn as context, from `who`, and the
-- agent's newest text (`Transcript.say`) as the one block, after tool
-- results. Nil when the turn finished or the agent wrote no text.
function Transcript.midturn_input(pane: number, who: string): Reasons.ClassifyInput?
	local memo = memos[pane]
	if memo == nil or not memo.working or memo.say == nil or string.find(memo.say, "%S") == nil then
		return nil
	end
	return { opening = memo.prompt or "", who = who, blocks = { { after = C.CLASSIFY.AFTER.tools, text = memo.say } } }
end

-- Whether `pane`'s finished turn has every visible text block of the transcript
-- fold (`memo.blocks`, with its final message): a feed alone gives only the
-- replies' ends, until a transcript read has reached the feed's last message.
function Transcript.blocks_ready(pane: number): boolean
	local memo = memos[pane]
	return memo ~= nil and memo.final ~= nil and memo.blocks ~= nil and #memo.blocks > 0
end

-- For the open card: the complete replies of `pane`'s turn before its final
-- message (oldest first; a feed's are cut to their ends until the transcript
-- is read), and what made omp write the final message when it is a later
-- reply. Nil when there are none.
function Transcript.earlier(pane: number): ({ C.Reply }?, { string }?)
	local memo = memos[pane]
	if memo == nil then
		return nil, nil
	end
	return if #memo.earlier > 0 then table.clone(memo.earlier) else nil, memo.after
end

-- How the last finished turn ended: omp's `stopReason` of its last message
-- ("stop", "length", "error" or "aborted"); nil before one was read.
function Transcript.stop(pane: number): string?
	local memo = memos[pane]
	return if memo ~= nil then memo.stop else nil
end

-- The reasons of the blocked tasks in `pane`'s last todo result (normalized,
-- capped); empty when there are none.
function Transcript.blocked(pane: number): { string }
	local memo = memos[pane]
	return if memo ~= nil then memo.blocked else {}
end

-- Whether `pane`'s last read ended a turn and no prompt has come since: the
-- finished turn that `turn`, `final_text` and `stop` describe is the current
-- one.
function Transcript.finished(pane: number): boolean
	local memo = memos[pane]
	return memo ~= nil and not memo.working
end

-- The last Contracts.LIMIT.tools tool calls of `pane`'s current turn (it began
-- at the last user prompt), oldest first, each built like `facts.tool`. Kept
-- in memory only, for the open card; nil when there are none.
function Transcript.tools(pane: number): { C.Tool }?
	local memo = memos[pane]
	if memo == nil or #memo.tools == 0 then
		return nil
	end
	return table.clone(memo.tools)
end

-- Whole-turn counts are independent of the bounded tool trail.
function Transcript.work(pane: number): C.Work?
	local memo = memos[pane]
	local work = if memo ~= nil then memo.work else nil
	if work == nil then return nil end
	local copy = table.clone(work)
	copy.kinds = {}
	for _, kind in work.kinds do table.insert(copy.kinds, table.clone(kind)) end
	return copy
end

-- The stream the open card shows while the host reads a transcript again
-- from the start: what it showed before the read, or nothing on a new turn.
-- An omp from before 0.63.0 sends no stream items, so each revision of its
-- feed drops the stream and starts that read, and the read's first slices
-- hold only the older part of the file (user, 2026-11-07: "the hovercard
-- keeps disappearing and reappearing as the agent works", "the history
-- (content) does the same").
local held: { [number]: { stream: C.Stream? } } = {}

local function copy_stream(stream: C.Stream): C.Stream
	local copy = table.clone(stream)
	copy.items = {}
	for _, item in stream.items do table.insert(copy.items, table.clone(item)) end
	return copy
end

-- Before a read that starts over: `value` is the feed revision that asks for
-- it (nil when the feed was lost and the transcript alone takes over). The
-- stream in hand stays only for the same omp and the same turn; a second hold
-- during the read keeps the first one's stream.
function Transcript.hold(pane: number, value: any?)
	local last = adopted[pane]
	local memo = memos[pane]
	local same = value == nil or (last ~= nil and last.pid == value.pid and last.bound_at == value.bound_at
		and last.started == value.turn.started_at)
	local hold = held[pane]
	if hold == nil then
		local stream = if same and memo ~= nil then memo.stream else nil
		held[pane] = { stream = if stream ~= nil then copy_stream(stream) else nil }
	elseif not same then
		hold.stream = nil
	end
end

-- The read ended, or the feed carries the stream itself.
function Transcript.release(pane: number)
	held[pane] = nil
end

-- The feed's tool rows (every omp's feed sends the turn's last calls with
-- `started_at` and `ended_at` as they happen) over a stream read from the
-- transcript, which lags them: its calls take the feed's times, and a call
-- the feed says runs and the stream does not hold yet ends the stream (user,
-- 2026-11-07: "sometimes the active tool call is nested under a fold, so no
-- activity is visible").
local function overlay(stream: C.Stream, feed: any)
	local tools = feed.tools
	if type(tools) ~= "table" then
		return
	end
	local by_id: { [string]: C.StreamItem } = {}
	for _, item in stream.items do
		if item.k == "call" and item.id ~= nil then
			by_id[item.id] = item
		end
	end
	-- A stream of another turn (its prompt more than a few seconds from the
	-- feed's) takes no call of this one.
	local turn_started = feed.turn.started_at
	local same_turn = stream.started == nil or turn_started == nil or math.abs(stream.started - turn_started) <= 5
	-- The feed's rows are the turn's last calls, oldest first: the ones after
	-- the last the stream holds are newer than the stream. Each is added, a
	-- call that ended too, so it never leaves the card while the transcript
	-- catches up.
	local after = 0
	for i, tool in tools do
		local item = if type(tool.id) == "string" then by_id[tool.id] else nil
		if item ~= nil then
			item.started = tool.started_at or item.started
			item.ended = tool.ended_at or item.ended
			if tool.failed == true then item.failed = true end
			after = i
		end
	end
	if not same_turn or not feed.turn.working then
		return
	end
	for i = after + 1, #tools do
		local tool = tools[i]
		local name = if type(tool.name) == "string" then string.lower(tool.name) else nil
		if type(tool.id) == "string" and tool.started_at ~= nil and name ~= nil and name ~= "todo" and name ~= "ask" then
			table.insert(stream.items, { k = "call", id = tool.id, name = tool.name, target = tool.target, full = tool.full,
				started = tool.started_at, ended = tool.ended_at, failed = if tool.failed == true then true else nil })
		end
	end
end

-- Where `head` starts a line of `t` at byte `from` or later (a line starts
-- `t` or follows a "\n"; `needle` is "\n" .. head): the first such place and
-- how many there are, at most two. Only a "\n" can start a match, so a long
-- run of one character costs one scan.
local function line_starts(t: string, head: string, needle: string, from: number): (number?, number)
	local first: number?, n = nil, 0
	if from <= 1 and string.sub(t, 1, #head) == head then first, n = 1, 1 end
	local s = string.find(t, needle, math.max(from - 1, 1), true)
	while s ~= nil and n < 2 do
		n += 1
		if first == nil then first = s + 1 end
		s = string.find(t, needle, s + 1, true)
	end
	return first, n
end

-- Where what comes before `parts[1..m]` ends in `whole`, when `whole` ends
-- with those parts after byte `floor`, each after a run of "\n" (a message
-- joins its text blocks with "\n", and an empty block, which has no row, adds
-- one more, also at the end); nil when it does not. A part's own newlines at
-- its ends count as the run's.
local function ends_with_parts(whole: string, parts: { string }, m: number, floor: number): number?
	local e = #whole
	while e > floor and string.byte(whole, e) == 10 do e -= 1 end
	for x = m, 1, -1 do
		local from = string.find(parts[x], "[^\n]")
		local part = if from == nil then "" else string.match(parts[x], "^.*[^\n]", from) :: string
		local s = e - #part + 1
		if s - 1 <= floor or string.sub(whole, s, e) ~= part then return nil end
		e = s - 1
		if string.byte(whole, e) ~= 10 then return nil end
		while e > floor and string.byte(whole, e) == 10 do e -= 1 end
	end
	-- A cut part is longer than its head.
	return if e > floor then e else nil
end
Transcript.ends_with_parts = ends_with_parts

-- The stream's cut text items whole, where they are replies of its turn that
-- the feed cut (LIMIT.stream_text). A reply can stand anywhere in the stream:
-- omp ended it, then went on in the same turn for a background job's result
-- or a receipt. What can stand in: the turn's earlier replies, and its final
-- message when the turn ended or omp wrote that message after the turn's
-- prompt (a live turn's final message can be the previous turn's reply, which
-- can share a head with a message of this one). A message joins its text
-- parts with "\n": the cut part's head, at the reply's start or after a
-- "\n", finds where that part starts, and the text rows after it before a
-- call where it ends (see below).
-- A row is an earlier message that the reply quotes when a call row after it
-- began before the reply was written, or when a later text row starts the
-- reply. A head found twice (in one reply or in two) stays cut, as do items
-- that share a head, and a part longer than LIMIT.reply_tail (the feed's own
-- bound on a reply).
local function whole_replies(stream: C.Stream, memo: Memo, final: string?)
	local replies: { { text: string, at: number? } } = {}
	for _, reply in memo.earlier do
		if reply.text ~= nil then table.insert(replies, { text = reply.text, at = reply.at }) end
	end
	local started, final_at = stream.started, memo.final_at
	if final ~= nil and (not memo.working or (final_at ~= nil and started ~= nil and final_at > started)) then
		table.insert(replies, { text = final, at = final_at })
	end
	if #replies == 0 then return end
	local items = stream.items
	-- The earliest start of a call after each item: a row followed by a call
	-- that began before a reply was written is not that reply.
	local first_call: { [number]: number } = {}
	local earliest = math.huge
	for i = #items, 1, -1 do
		first_call[i] = earliest
		local item = items[i]
		if item.k == "call" and item.started ~= nil and item.started < earliest then earliest = item.started end
	end
	local found: { [number]: string } = {}
	-- Each text row's head: a cut row's text without its "…", else its text.
	local heads: { [number]: string } = {}
	local cuts: { [number]: boolean } = {}
	local counts: { [string]: number } = {}
	for i, item in items do
		local text = item.text
		if item.k ~= "text" or text == nil then continue end
		if string.sub(text, -#"…") == "…" and utf8.len(text) == C.LIMIT.stream_text then
			local head = string.sub(text, 1, -#"…" - 1)
			heads[i], cuts[i] = head, true
			counts[head] = (counts[head] or 0) + 1
		else
			heads[i] = text
		end
	end
	for i in cuts do
		local head = heads[i]
		if counts[head] ~= 1 then continue end
		local needle = "\n" .. head
		local whole: string?, at: number?, seen = nil, nil, 0
		for _, reply in replies do
			if reply.at ~= nil and first_call[i] < reply.at then continue end
			local s, n = line_starts(reply.text, head, needle, 1)
			if s ~= nil then whole, at = reply.text, s end
			seen += n
			if seen >= 2 then break end
		end
		if seen ~= 1 or whole == nil or at == nil then continue end
		-- A later text row that starts the reply: the reply's own first row
		-- comes after this one, so this one is an earlier message it quotes.
		local quoted = false
		if at > 1 then
			for j = i + 1, #items do
				local h = heads[j]
				if h ~= nil and h ~= "" and string.sub(whole, 1, #h) == h then
					quoted = true
					break
				end
			end
		end
		if quoted then continue end
		-- The part ends where the message's next text part starts. The text
		-- rows after it before a call are its later parts (thoughts can stand
		-- between them) or later messages (omp went on without a call). When
		-- none of them is cut, the reply ends with the longest run of them that
		-- it ends with; else the next row starts the one line of the rest that
		-- it starts (two: the row stays cut; none: a later message).
		local stop = #whole
		local after: { number } = {}
		local all_whole = true
		for j = i + 1, #items do
			local k = items[j].k
			if k == "call" then break end
			if k == "text" and heads[j] ~= "" then
				table.insert(after, j)
				if cuts[j] then all_whole = false end
			end
		end
		if #after > 0 and all_whole then
			local parts: { string } = {}
			for x, j in after do parts[x] = heads[j] end
			for m = #after, 1, -1 do
				local e = ends_with_parts(whole, parts, m, at + #head - 1)
				if e ~= nil then
					stop = e
					break
				end
			end
		elseif #after > 0 then
			local h = heads[after[1]]
			local p, n = line_starts(whole, h, "\n" .. h, at + #head + 1)
			if n > 1 then continue end
			if p ~= nil then
				-- A cut part is longer than its head.
				if p - 2 <= at + #head - 1 then continue end
				stop = p - 2
			end
		end
		local part = string.sub(whole, at, stop)
		if (utf8.len(part) or math.huge) <= C.LIMIT.reply_tail then found[i] = part end
	end
	for i, part in found do
		items[i].text = part
	end
end

function Transcript.stream(pane: number): C.Stream?
	local memo = memos[pane]
	local hold = held[pane]
	local stream = if hold ~= nil then hold.stream elseif memo ~= nil then memo.stream else nil
	if stream == nil then return nil end
	local copy = copy_stream(stream)
	if memo ~= nil and memo.feed ~= nil then
		overlay(copy, memo.feed)
	end
	if hold == nil and memo ~= nil then
		whole_replies(copy, memo, Transcript.full_final_text(pane))
	end
	return copy
end

function Transcript.jobs(pane: number): { C.Job }?
	local memo = memos[pane]
	if memo == nil or memo.feed == nil or memo.jobs == nil then return nil end
	local copy = {}
	for _, job in memo.jobs do table.insert(copy, table.clone(job)) end
	return copy
end

-- omp's newest text of `pane`'s current turn while it works (what it said
-- before its last tool calls, at most Contracts.LIMIT.say); nil once the turn
-- ended or when it wrote none.
function Transcript.say(pane: number): string?
	local memo = memos[pane]
	return if memo ~= nil and memo.working then memo.say else nil
end

-- When omp wrote `pane`'s `Transcript.say` (epoch s); nil whenever that is.
function Transcript.say_at(pane: number): number?
	local memo = memos[pane]
	return if memo ~= nil and memo.working and memo.say ~= nil then memo.say_at else nil
end

-- Whether `pane`'s turn has an `ask` open (its call came and no answer yet):
-- the chat asks you then, so no mid-turn request does (host.luau).
function Transcript.asking(pane: number): boolean
	local memo = memos[pane]
	return memo ~= nil and memo.ask ~= nil
end

-- `pane`'s open `needs_you` request while its turn works: the action the
-- agent asked of you and when it asked (omp/FEED.md `turn.needs_you`). Newer
-- text, a prompt, another agent's message in the turn and the turn's end
-- close it; nil when none is open.
function Transcript.needs_you(pane: number): { action: string, at: number }?
	local memo = memos[pane]
	local open = if memo ~= nil and memo.working then memo.needs_you else nil
	return if open ~= nil then { action = open.action, at = open.at } else nil
end

-- When `pane`'s current turn began (its prompt's time, epoch s); nil when
-- that line was not read.
function Transcript.turn_start(pane: number): number?
	local memo = memos[pane]
	return if memo ~= nil then memo.started else nil
end

-- At most Contracts.LIMIT.subagents rows; nil when there are none. A feed
-- supplies current-process rows and their states. Transcript fallback knows
-- only the turn's task calls; the roster reads their files for the rest.
function Transcript.subagents(pane: number): { C.Subagent }?
	local memo = memos[pane]
	if memo == nil or #memo.subs == 0 then
		return nil
	end
	return table.clone(memo.subs)
end

-- A fork inherits transcript entries. Match the full dispatch path so an
-- inherited notice cannot label a different child with the same name.
function Transcript.tan_paths(pane: number, dir: string): { [string]: boolean }?
	local memo = memos[pane]
	local files = if memo then memo.tan_files else nil
	return if files and files.dir == dir then files.paths else nil
end

-- The folder omp keeps a session's subagents in: the session file's path
-- without `.jsonl`. Each subagent writes `<name>.jsonl` there, and
-- `<name>.md` (its result) once it is done (omp 18.16, seen 2026-11-05).
function Transcript.sub_dir(session: string?): string?
	if session == nil then
		return nil
	end
	return string.match(session, "^(.+)%.jsonl$")
end

-- From decoded entries of a subagent's file tail: its last tool call (built
-- like `facts.tool`, nil when there is none), whether its turn ended (its
-- newest assistant message stopped with no tool call, as `parse` reads a
-- turn's end, or omp closed its session after it: `session_exit`; input newer
-- than both, a prompt or a `custom_message` that reaches the model such as a
-- message or a job's result, means it runs, in a session reopened after its
-- exit too) and, when it ended, the time of its newest assistant message
-- (epoch s; nil when unknown).
function Transcript.last_tool(entries: { any }): (C.Tool?, boolean, number?)
	local ended: boolean? = nil
	local at: number? = nil
	for i = #entries, 1, -1 do
		local entry = entries[i]
		if type(entry) ~= "table" then
			continue
		end
		if ended == nil and entry.type == "custom" and entry.customType == "session_exit" then
			ended = true
			continue
		end
		local message = entry.message
		if ended == nil and ((entry.type == "custom_message" and entry.excludeFromContext ~= true) or (type(message) == "table" and message.role == "user")) then
			ended = false
		end
		if type(message) == "table" and message.role == "assistant" and type(message.content) == "table" then
			if at == nil then
				at = entry_time(entry, message)
			end
			local stop = message.stopReason
			for k = #message.content, 1, -1 do
				local part = message.content[k]
				if type(part) == "table" and part.type == "toolCall" and type(part.name) == "string" then
					return { name = Progress.line(part.name, C.LIMIT.tool), target = target_of(part.arguments), full = full_of(part.arguments) }, ended == true, if ended == true then at else nil
				end
			end
			if ended == nil then
				ended = stop ~= "toolUse" and type(stop) == "string"
			end
		end
	end
	return nil, ended == true, if ended == true then at else nil
end

-- The omp session file of each linked pane, set by the host half whenever it
-- links them again: the open card reads the BTW history beside it
-- (lib/btw.luau).
local sessions: { [number]: string } = {}

function Transcript.set_sessions(paths: { [number]: string })
	sessions = paths
end

function Transcript.session(pane: number): string?
	return sessions[pane]
end

-- The pane whose open card waits for its whole message, by roster pane (nil:
-- none). The host half reads these transcripts before the others.
local waiting: { [number]: number } = {}

function Transcript.wait_for(roster: number, pane: number?)
	waiting[roster] = pane
end

function Transcript.waited_for(pane: number): boolean
	for _, wanted in waiting do
		if wanted == pane then
			return true
		end
	end
	return false
end

-- Frees what the memory holds for a pane that is gone.
function Transcript.forget(pane: number)
	memos[pane] = nil
	folds[pane] = nil
	reads[pane] = nil
	asked[pane] = nil
	fed_asks[pane] = nil
	ended_asks[pane] = nil
	posts[pane] = nil
	adopted[pane] = nil
	Transcript.release(pane)
end

-- Fold ------------------------------------------------------------------------

-- Folds decoded entries of `pane`'s transcript (oldest first; the host decodes
-- each line the reader gave with `pcall(tern.json.decode, line)` and drops the
-- ones that did not decode) into its facts. `prev` is the facts after the
-- previous read, or nil when the read began again. Unknown or malformed
-- entries are skipped. `reason` carries over from `prev` only while `turn` is
-- unchanged. It also keeps the pane's whole to-do list, final text and open
-- question in memory for `tasks`, `final_text` and `stop`.
-- Only the live feed can name an IRC opener and tell when its run ended.
function Transcript.parse(pane: number, entries: { any }, prev: C.TurnFacts?, now: number, live_feed: Feed.Value?): C.TurnFacts
	local facts: C.TurnFacts = { at = now }
	local memo = fresh()
	local fold = new_fold()
	local live_turn = if live_feed ~= nil then live_feed.turn else nil
	local start_irc = if live_turn ~= nil then C.read_start_irc(live_turn.start_irc) else nil
	-- `turn.working` clears after each complete reply, even within a run.
	local irc_end = if start_irc ~= nil and live_feed ~= nil and live_feed.run.ended_at ~= nil
		and not live_feed.run.will_continue and live_turn.last ~= nil then live_turn.last.id else nil
	if prev ~= nil then
		facts.turn = prev.turn
		facts.turn_at = prev.turn_at
		facts.cleared = prev.cleared
		facts.progress = prev.progress
		facts.tool = prev.tool
		facts.handoffs = if prev.handoffs then Kv.shallow(prev.handoffs) else nil
		facts.turn_started = prev.turn_started
		facts.prompt_from = prev.prompt_from
		facts.prompt_env = prev.prompt_env
		facts.steers = if prev.steers then Kv.shallow(prev.steers) else nil
		facts.task = prev.task
		facts.re_question = prev.re_question
		-- The lineage entry sits at the session's start, out of a tail read:
		-- keep what the feed last said (a read that starts over has none).
		facts.omp_session, facts.forked_from, facts.lineage = prev.omp_session, prev.forked_from, prev.lineage
		facts.dialog = prev.dialog
		facts.text = prev.text
		facts.stop = prev.stop
		facts.error = prev.error
		memo = memos[pane] or memo
		fold = folds[pane] or fold
	else
		reads[pane] = nil
		posts[pane] = nil
	end
	if irc_end ~= nil and fold.final_id == irc_end then fold.irc_end = irc_end end
	memo.feed = nil
	memo.jobs = nil
	local hand_seen: { [string]: boolean } = {}
	for _, hand in facts.handoffs or {} do hand_seen[hand.id or (hand.to .. ":" .. hand.at)] = true end

	local function handed(hand: C.Hand)
		local key = hand.id or (hand.to .. ":" .. hand.at)
		if hand_seen[key] then return end
		hand_seen[key] = true
		facts.handoffs = facts.handoffs or {}
		table.insert(facts.handoffs, hand)
	end

	-- A new prompt starts a turn: what the last turn handed over and asked ends.
	-- Neither an omp message nor a guest's prompt is read as an envelope.
	-- What waited goes to the model with the current turn.
	local function join_owed()
		memo.user_stopped = false
		for _, one in memo.owed or {} do
			local steers = facts.steers or {}
			table.insert(steers, one.env)
			if #steers > C.LIMIT.steers then table.remove(steers, 1) end
			facts.steers = steers
		end
		memo.owed = nil
	end

	local function prompted(text: string?, at: number?, irc: C.IrcStart?, guest: string?)
		memo.started = at
		facts.handoffs = nil
		table.clear(hand_seen)
		table.clear(memo.pending_hands)
		facts.turn_started = at
		-- The ended turn's stop is not this turn's (a prompt the reader cut
		-- has no time, so `turn_started` alone cannot tell them apart).
		facts.stop = nil
		facts.error = nil
		facts.dialog = nil
		memo.ask = nil
		asked[pane] = nil
		posts[pane] = nil
		memo.working = true
		memo.tools = {}
		reset_work(memo, at, text ~= nil)
		memo.stream = { items = {}, omitted = 0, whole = text ~= nil, started = at, start_irc = irc, guest = guest,
			prompt = if text ~= nil then Progress.clip(text, C.LIMIT.prompt) else nil }
		memo.say = nil
		memo.say_at = nil
		memo.needs_you = nil
		memo.subs = {}
		fold = new_fold()
		fold.opened = text ~= nil
		-- It knows where the turn began, even when the reader cut its prompt.
		fold.bounded = true
		fold.start_irc = if irc ~= nil then irc.id else nil
		memo.prompt = if text ~= nil then Progress.clip(text, C.LIMIT.prompt) else nil
		memo.prompt_whole = if text ~= nil and (utf8.len(text) or #text) > C.LIMIT.prompt then Progress.clip(text, C.LIMIT.rewound) else nil
		local own = irc == nil and guest == nil
		facts.prompt_from = if text ~= nil and own then Transcript.prefix(text) else nil
		facts.prompt_env = if text ~= nil and own then Transcript.envelope(text) else nil
		facts.steers = nil
		join_owed()
		facts.task = nil
		-- Only omp's feed knows the requests a turn may still owe (`task`).
		facts.re_question = nil
		-- The last turn's finished list is not this turn's progress.
		if Progress.closed(facts.progress) then
			facts.progress = nil
			memo.tasks = nil
			memo.blocked = {}
			local r = read_of(pane)
			r.tasks, r.tasks_seen = nil, false
		end
	end

	-- The turn and its conversation are unknown or over: the list, the blocked
	-- tasks and the lineage stay.
	local function forget()
		memo.owed, memo.user_stopped = nil, nil
		facts.turn = nil
		facts.turn_at = nil
		facts.text = nil
		facts.stop = nil
		facts.error = nil
		facts.handoffs = nil
		table.clear(hand_seen)
		facts.turn_started = nil
		facts.prompt_from = nil
		facts.prompt_env = nil
		facts.steers = nil
		facts.task = nil
		facts.re_question = nil
		table.clear(memo.pending_hands)
		facts.dialog = nil
		memo.ask = nil
		memo.tools = {}
		memo.started = nil
		memo.prompt = nil
		reset_work(memo, nil, false)
		memo.stream = { items = {}, omitted = 0, whole = false }
		memo.say = nil
		memo.say_at = nil
		memo.needs_you = nil
		memo.subs = {}
		memo.final = nil
		memo.full_text = nil
		memo.final_id = nil
		memo.final_at = nil
		memo.stop = nil
		facts.cleared = nil
		fold = new_fold()
		posts[pane] = nil
	end

	-- `/clear`: the entries before this point stay on the branch, and omp
	-- answers from none of them.
	local function cleared()
		forget()
		memo.working = false
		facts.tool = nil
		facts.reason = nil
		facts.midturn = nil
		facts.cleared = ""
		asked[pane] = nil
		ended_asks[pane] = nil
		local r = read_of(pane)
		r.final_id, r.final = nil, nil
	end

	-- A to-do list omp saved: a `todo` result's details, or the data of its
	-- `user_todo_edit` entry.
	local function listed(details: any)
		local full = Progress.from_details(details, true)
		if full ~= nil then
			memo.tasks = full.tasks
			local r = read_of(pane)
			r.tasks, r.tasks_seen = full.tasks, true
			memo.blocked = Progress.blocked(details)
			full.tasks = nil
			facts.progress = full
		end
	end

	for _, entry in entries do
		if type(entry) ~= "table" then
			continue
		end
		local gap = entry.gap
		if type(gap) == "string" then
			-- A cap left something out: a todo result may be gone.
			if gap == "read" then
				-- Bytes before this point are unseen: the turn, its text, message,
				-- prefix, question and tool calls may be from before the gap. Entries
				-- after the gap rebuild them.
				forget()
				memo.working = true
				reads[pane] = nil
			end
			if gap == "todo" or gap == "read" then
				facts.progress = { done = 0, total = 0, unavailable = true }
				memo.tasks = nil
				memo.blocked = {}
				local r = read_of(pane)
				r.tasks, r.tasks_seen = nil, true
			elseif gap == "user" then
				prompted(nil)
			elseif gap == "line" or gap == "answer" then
				work_of(memo).whole = false
				stream_of(memo).whole = false
				-- An answer the reader left out ends its call's posts, as a read
				-- one does (the `toolResult` below).
				if gap == "answer" then posts[pane] = nil end
				-- A cut entry may be a later turn's end: the user's stop or the
				-- failure may no longer be the last turn's, so the card makes no claim.
				if gap == "line" then facts.stop, facts.error = nil, nil end
			end
			continue
		end
		if entry.type == "reset_boundary" then
			cleared()
			continue
		end
		if entry.type == "custom" and entry.customType == "user_todo_edit" then
			listed(entry.data)
			continue
		end
		if entry.type == "tool_start" then
			-- omp's restore ran the last ask call again after its process exit
			-- ended it ("Ask input was cancelled"), or /retry ran the `eval`
			-- cell that asked: the call waits once more, with its form and its
			-- dialog. A start of a call that still waits, or of another call,
			-- changes nothing.
			local seen = asked[pane]
			if ended_asks[pane] == entry.toolCallId then
				ended_asks[pane] = nil
			end
			local last = if seen ~= nil then seen.last else nil
			if seen ~= nil and last ~= nil and seen.call == nil and entry.toolCallId == last.call then
				seen.call, seen.html, seen.file, seen.form = last.call, last.html, last.file, nil
				if last.dialog ~= nil then
					facts.dialog = last.dialog
					memo.ask = last.call
				end
			end
			continue
		end
		if entry.type == "custom_message" then
			if entry.customType == "collab-prompt" and entry.attribution ~= "agent" then
				-- simul-feed.ts `guestOf`
				local from = if type(entry.details) == "table" then entry.details.from else nil
				local name = if type(from) == "string" then Progress.line((string.gsub(from, "%c", " ")), 64) else ""
				prompted(text_of(entry.content), entry_time(entry, entry) or now, nil, if name ~= "" then name else "Guest")
				continue
			end
			if start_irc ~= nil and entry.customType == "irc:incoming" and type(entry.details) == "table" and entry.details.id == start_irc.id then
				-- The live feed knows which native message woke omp. Replay alone does not.
				local turn = live_turn :: Feed.Value
				prompted(turn.prompt, turn.started_at, start_irc)
				continue
			end
			if entry.customType == "background-tan-dispatch" and type(entry.details) == "table" then
				local file = entry.details.sessionFile
				local dir = Transcript.sub_dir(sessions[pane])
				local child = if type(file) == "string" then string.match(file, "([^/]+%.jsonl)$") else nil
				if dir and child and file == dir .. "/" .. child then
					local files = memo.tan_files
					if not files or files.dir ~= dir then
						files = { dir = dir, paths = {} }
						memo.tan_files = files
					end
					files.paths[child] = true
				end
			end
			-- Another omp's message reached the turn: it ends the agent's open
			-- request to you (simul-feed.ts #heard).
			if entry.customType == "irc:incoming" then
				memo.say, memo.say_at, memo.needs_you = nil, nil, nil
			end
			if entry.customType == "async-result" and type(entry.details) == "table" and type(entry.details.jobs) == "table" then
				jobs_ended(memo, entry.details.jobs, entry_time(entry, entry))
			end
			went_on(fold, entry.customType)
			continue
		end
		local message = entry.message
		if entry.type ~= "message" or type(message) ~= "table" then
			continue
		end
		local role = message.role
		local stamped = entry_time(entry, message) -- nil when the entry carries no time
		local at = stamped or now
		if role == "user" then
			local text = text_of(message.content)
			-- Another agent's message that omp took into a running turn belongs
			-- to that turn (omp/FEED.md §4.3): the turn keeps its prompt, its
			-- sender and its hands, and the message counts as delivered
			-- (`steers`, the newest LIMIT.steers kept). It arrives as an aside
			-- from another agent while the turn works (§9), or as a steer
			-- (Simul before 0.213.0) at any point of the turn.
			local agent = message.attribution == "agent"
			local env = Transcript.envelope(text)
			local taken = message.steering == true or (memo.working and agent)
			-- Between the live IRC opener and its final reply, the feed knows
			-- the turn kept running, even after a complete reply and after an
			-- older aside fell out of its list.
			if not taken and agent and env ~= nil and start_irc ~= nil and fold.start_irc == start_irc.id
				and (irc_end == nil or fold.irc_end ~= irc_end) then
				taken = true
			end
			local steer = if taken and facts.turn_started ~= nil then env else nil
			-- A message with no turn working starts a turn; other injected messages stay hidden.
			local simul_message = agent and env ~= nil
			if env ~= nil and agent and message.steering ~= true and memo.user_stopped then
				-- You stopped omp: it only adds the message to its context,
				-- and the turn that answers it, or your next one, has it.
				local owed = memo.owed or {}
				for i = #owed, 1, -1 do
					if owed[i].env.id == env.id then table.remove(owed, i) end
				end
				table.insert(owed, { env = env, text = text :: string, at = at })
				if #owed > C.LIMIT.steers then table.remove(owed, 1) end
				memo.owed = owed
			elseif steer ~= nil then
				local steers = facts.steers or {}
				for i = #steers, 1, -1 do
					if steers[i].id == steer.id then table.remove(steers, i) end
				end
				table.insert(steers, steer)
				if #steers > C.LIMIT.steers then table.remove(steers, 1) end
				facts.steers = steers
				-- A message to the agent ends its open request to you: its
				-- newest text no longer asks (simul-feed.ts #heard).
				memo.say, memo.say_at, memo.needs_you = nil, nil, nil
				-- omp goes on with it, also after a complete reply: the turn
				-- works again, so an abort that follows ends it.
				memo.working = true
				went_on(fold, "agent")
			elseif message.synthetic == true or (message.attribution == "agent" and not simul_message) then
				if message.attribution == "agent" then
					memo.say, memo.say_at, memo.needs_you = nil, nil, nil
				end
				went_on(fold, if message.attribution == "agent" then "agent" else "custom")
			else
				prompted(text, at)
			end
		elseif role == "developer" then
			if message.userInitiated == true then join_owed() end
			went_on(fold, "developer")
		elseif role == "custom" then
			went_on(fold, message.customType)
		elseif role == "assistant" then
			local stop = message.stopReason
			-- omp writes an empty aborted message when it resumes a session whose
			-- process exited (its resume notice, OmpWords.RESUME_NOTICE), also
			-- when the last turn had ended and only a compaction or a notice came
			-- after it. With no prompt and no tool call since that turn, nothing
			-- was cut: the entry is not a turn, and the turn before keeps its text
			-- and its reason.
			local cut = stop == "aborted" and empty(message.content)
			-- A message waits, and you stopped what it woke before any text:
			-- that reply answers it.
			local answers = memo.owed ~= nil and message.errorMessage == OmpWords.USER_INTERRUPT
			if cut and not memo.working and not answers then
				continue
			end
			-- A reply with no prompt since: the first message that waits woke
			-- omp. omp's resume notice is no reply.
			if memo.owed ~= nil and (answers or not cut) then
				local first = table.remove(memo.owed, 1)
				if first ~= nil then prompted(first.text, first.at) end
			end
			memo.user_stopped = stop == "aborted" and message.errorMessage == OmpWords.USER_INTERRUPT
			local work = work_of(memo)
			-- Any assistant message after an `ask` call means it was answered.
			facts.dialog = nil
			memo.ask = nil
			local calls = 0
			local written = text_of(message.content)
			-- Newer text ends the open request; a needs_you call in this same
			-- message opens one below (simul-feed.ts #foldAssistant).
			if string.find(written, "%S") ~= nil then
				memo.needs_you = nil
			end
			-- A message without an ask call says what the agent did or found:
			-- the next ask's card shows it (`posts`). Its writes follow it.
			local asks = false
			if type(message.content) == "table" then
				for _, part in message.content do
					if type(part) == "table" and part.type == "toolCall" and type(part.name) == "string"
						and (part.name == "ask" or eval_ask(part.name, part.arguments) ~= nil) then asks = true end
				end
			end
			if not asks then
				local said = text_of(message.content)
				if string.find(said, "%S") ~= nil then
					add_post(pane, { text = clip_bytes(said, SAID_BYTES), said = true, at = stamped })
				end
			end
			if type(message.content) == "string" and message.content ~= "" then
				add_item(memo, { k = "text", text = Progress.clip(message.content, C.LIMIT.stream_text) })
				add_block(fold, message.content)
			end
			if type(message.content) == "table" then
				for _, part in message.content do
					local said = if type(part) == "table" then narration(part) else nil
					if said ~= nil then
						add_item(memo, { k = "text", text = Progress.clip(said, C.LIMIT.stream_text) })
						add_block(fold, said)
					elseif type(part) == "table" and part.type == "thinking" then
						work.thoughts = (work.thoughts or 0) + 1
						add_item(memo, thought(part))
					elseif type(part) == "table" and part.type == "text" and type(part.text) == "string" and part.text ~= "" then
						add_item(memo, { k = "text", text = Progress.clip(part.text, C.LIMIT.stream_text) })
						add_block(fold, part.text)
					end
					if type(part) == "table" and part.type == "toolCall" and type(part.name) == "string" then
						calls += 1
						local name = part.name :: string
						count_call(memo, name, part.id)
						local target = target_of(part.arguments)
						local lower = string.lower(name)
						if lower ~= "todo" and lower ~= "ask" then
							add_item(memo, { k = "call", id = if type(part.id) == "string" then part.id else nil,
								name = Progress.line(name, C.LIMIT.tool), target = target, full = full_of(part.arguments), started = stamped,
								agents = if name == "task" then agents_of(part.arguments) else nil })
						end
						facts.tool = { name = Progress.line(name, C.LIMIT.tool), target = target }
						table.insert(memo.tools, {
							name = Progress.line(name, C.LIMIT.tool),
							target = target,
							id = if type(part.id) == "string" then part.id else nil,
							full = full_of(part.arguments),
						})
						if #memo.tools > C.LIMIT.tools then
							table.remove(memo.tools, 1)
						end
						if name == "bash" and type(part.arguments) == "table" and type(part.arguments.command) == "string" then
							local hands: { C.Hand } = {}
							for _, to in Transcript.shell_sends(part.arguments.command) do
								local hand = { to = to, at = at }
								table.insert(hands, hand)
								handed(hand)
							end
							if type(part.id) == "string" then memo.pending_hands[part.id] = hands end
						elseif name == "simul_message" and type(part.id) == "string" and type(part.arguments) == "table" then
							local args = part.arguments
							local to = if type(args.to) == "string" and string.match(args.to, "^%d+$") then tonumber(args.to) else nil
							local hand = { to = to, at = at, expects_reply = if args.expects_reply == nil then false else args.expects_reply,
								reply_to = args.reply_to }
							if type(args.text) == "string" and Feed.hand(hand) then memo.pending_hands[part.id] = { hand :: C.Hand } end
						elseif name == "task" then
							subagents_of(memo.subs, part.arguments)
						elseif name == "needs_you" and type(part.arguments) == "table" and type(part.arguments.action) == "string"
							and string.find(part.arguments.action, "%S") ~= nil then
							memo.needs_you = { action = Progress.line(part.arguments.action, C.LIMIT.need), at = at }
						elseif name == "write" and type(part.arguments) == "table" and type(part.arguments.path) == "string"
							and string.sub(part.arguments.path, 1, 6) == "out://" and type(part.arguments.content) == "string"
							and string.find(part.arguments.content, "%S") ~= nil then
							add_post(pane, { id = if type(part.id) == "string" then part.id else nil,
								text = clip_bytes(part.arguments.content, SAID_BYTES), at = stamped })
						elseif name == "ask" or eval_ask(name, part.arguments) ~= nil then
							local args = if name == "ask" then part.arguments else eval_ask(name, part.arguments)
							local dialog = dialog_of(args)
							if type(part.id) == "string" then
								asked[pane] = asked[pane] or { passwords = {} }
								asked[pane].passwords[part.id] = password_names(args)
								local html = if type(args) == "table" then args.html else nil
								local file = if type(args) == "table" then args.file else nil
								asked[pane].call = part.id
								asked[pane].html = if type(html) == "string" then html else nil
								asked[pane].file = if type(file) == "string" then file else nil
								asked[pane].form = nil
								asked[pane].last = { call = part.id, html = asked[pane].html, file = asked[pane].file, dialog = dialog }
								-- The call's own text stays whole; the posts take the room left.
								local own = text_of(message.content)
								own = if string.find(own, "%S") ~= nil then clip_bytes(own, SAID_BYTES) else ""
								local shown: { C.AskPost }
								if own ~= "" then
									local room = SAID_BYTES - #own - 2
									shown = if room > 3 then fit_posts(pane, room) else {}
									table.insert(shown, { text = own, at = stamped, own = true })
								else
									shown = fit_posts(pane, SAID_BYTES)
								end
								local texts: { string } = {}
								for _, post in shown do table.insert(texts, post.text) end
								asked[pane].said = if #texts > 0 then table.concat(texts, "\n\n") else nil
								asked[pane].posts = if #shown > 0 then shown else nil
								asked[pane].said_at = stamped
							end
							if dialog ~= nil then
								facts.dialog = dialog
								memo.ask = if type(part.id) == "string" then part.id else ""
							end
						end
					end
				end
			end
			local ended = stop ~= "toolUse" and (type(stop) == "string" or calls == 0)
			if not ended then
				if string.find(written, "%S") ~= nil then
					memo.say = Progress.clip(written, C.LIMIT.say)
					memo.say_at = at
				end
			end
			if ended then
				work.ended = at
				memo.say, memo.say_at, memo.needs_you = nil, nil, nil
				local stopped = if type(stop) == "string" then stop else "stop"
				local id = entry.id
				facts.turn = if type(id) == "string" then id else tostring(message.timestamp or at)
				facts.turn_at = at
				local text = text_of(message.content)
				if text ~= "" then facts.cleared = nil end
				memo.final = if text ~= "" then Progress.clip(text, C.LIMIT.full_text) else nil
				memo.full = true
				memo.full_text = nil
				memo.final_id = facts.turn
				memo.final_at = at
				local r = read_of(pane)
				r.final_id, r.final = facts.turn, memo.final
				facts.text = if text ~= "" then Progress.clip(text, C.LIMIT.text) else nil
				memo.stop = stopped
				-- Only the user's abort and a failure go out (the card's note; no
				-- other stop is worth `turns_v2` bytes): omp's own aborts (its resume
				-- notice, a failed edit preview) are no interruption.
				facts.stop = if stopped == "aborted" and message.errorMessage == OmpWords.USER_INTERRUPT then "aborted"
					elseif stopped == "error" then "error" else nil
				facts.error = if stopped == "error" then Failure.text(message.errorMessage) else nil
				memo.working = false
				ended_turn(fold, facts.turn :: string, memo.final, stopped == "stop" or stopped == "length", at)
				if irc_end ~= nil and facts.turn == irc_end then fold.irc_end = irc_end end
			else
				-- A tool call with no prompt before it (omp goes on by itself after
				-- a compaction or another agent's message) is a turn in progress too.
				memo.working = true
				work.ended = nil
			end
		elseif role == "toolResult" then
			-- What came just before the agent's next text: the user's answer to a
			-- dialog, else a tool's result.
			fold.before = if message.toolName == "ask" then C.CLASSIFY.AFTER.answer else C.CLASSIFY.AFTER.tools
			fold.before_kinds = nil
			-- Your answer to an ask (also one an `eval` cell made) ends the
			-- request; the text that asked it no longer asks (simul-feed.ts
			-- #foldToolResult). A cell omp moved to the background has a result,
			-- but it runs on and its ask still waits for you.
			local seen_ask = asked[pane]
			local async = if type(message.details) == "table" then message.details.async else nil
			local runs_on = type(async) == "table" and async.state == "running"
			if message.toolName == "ask" or (not runs_on and seen_ask ~= nil and seen_ask.last ~= nil and seen_ask.last.call == message.toolCallId) then
				memo.say, memo.say_at, memo.needs_you = nil, nil, nil
			end
			-- A tool result is a turn at work: in a normal turn one never follows
			-- the turn's end, but omp runs a pending call again when it resumes
			-- a session, so an abort after that result is a real turn end.
			memo.working = true
			if memo.work ~= nil then memo.work.ended = nil end
			local call_id = message.toolCallId
			local pending = if type(call_id) == "string" then memo.pending_hands[call_id] else nil
			if message.isError ~= true then
				if message.toolName == "simul_message" or message.toolName == "simul_spawn" then
					local details = message.details
					if type(details) == "table" then
						local hand = { to = details.to, at = if pending and pending[1] then pending[1].at else at,
							id = details.id, expects_reply = details.expects_reply, reply_to = details.reply_to,
							delivered = if details.delivered == true then true else nil }
						if Feed.hand(hand) and Feed.message_id(hand.id) and type(hand.expects_reply) == "boolean" then
							handed(hand :: C.Hand)
						end
					end
				elseif pending ~= nil then
					for _, hand in pending do
						if hand.expects_reply == nil then handed(hand) end
					end
				end
			end
			if message.isError == true and pending ~= nil and facts.handoffs ~= nil then
				for _, hand in pending do
					local key = hand.id or (hand.to .. ":" .. hand.at)
					hand_seen[key] = nil
					for i = #facts.handoffs, 1, -1 do
						local recorded = facts.handoffs[i]
						if (recorded.id or (recorded.to .. ":" .. recorded.at)) == key then table.remove(facts.handoffs, i) end
					end
				end
				if #facts.handoffs == 0 then facts.handoffs = nil end
			end
			if type(call_id) == "string" then memo.pending_hands[call_id] = nil end
			-- The result ends its call: a call that started and has no result yet
			-- is the one running (the open card's spinner); with no time in the
			-- entry it ends when it started.
			if type(message.toolCallId) == "string" then
				for _, item in stream_of(memo).items do
					if item.k == "call" and item.id == message.toolCallId then
						item.ended = item.ended or stamped or item.started
						-- A command omp moved to the background: its result says
						-- nothing about how it ends.
						local name = string.lower(item.name or "")
						if runs_on and (name == "bash" or name == "eval") then
							item.bg = if type((async :: any).jobId) == "string" then (async :: any).jobId else ""
						end
					end
				end
			end
			if message.isError == true and type(message.toolCallId) == "string" then
				count_failure(memo, message.toolCallId)
				for _, item in stream_of(memo).items do
					if item.k == "call" and item.id == message.toolCallId then item.failed = true end
				end
				for i = #memo.tools, 1, -1 do
					if memo.tools[i].id == message.toolCallId then
						memo.tools[i].failed = true
						break
					end
				end
				local list = posts[pane]
				if list ~= nil then
					for i = #list, 1, -1 do
						if list[i].id == message.toolCallId then table.remove(list, i) end
					end
				end
			end
			if message.toolName == "todo" then
				listed(message.details)
			elseif message.toolName == "ask" or (not runs_on and asked[pane] ~= nil and asked[pane].call ~= nil
				and message.toolCallId == asked[pane].call) then
				-- The reader's stub of an `eval` cell's result names no tool.
				-- Its posts were what it asked about; later ones go with the next call.
				posts[pane] = nil
				-- Only a call this turn showed: its form says which answers to mask.
				local seen = asked[pane]
				local passwords = if type(message.toolCallId) == "string" and seen ~= nil then seen.passwords[message.toolCallId] else nil
				local answers = if message.isError ~= true and passwords ~= nil then answers_of(message.details, passwords) else nil
				-- You cancelled it (OmpWords.ASK_CANCELLED): the card says so in
				-- place of answers. An omp that exits ends the call with other
				-- words, and its restore asks again.
				local cancelled = message.isError == true and passwords ~= nil and message.toolName == "ask"
					and trim(text_of(message.content)) == OmpWords.ASK_CANCELLED
				if cancelled then answers = {} end
				if type(message.toolCallId) == "string" then
					ended_asks[pane] = message.toolCallId
				end
				if seen ~= nil and seen.call ~= nil and message.toolCallId == seen.call then
					seen.call, seen.html, seen.file, seen.form = nil, nil, nil, nil
				end
				if answers ~= nil and seen ~= nil then
					local stream = stream_of(memo)
					seen.answers, seen.at = answers, at
					seen.timed_out = if not cancelled and message.details.timedOut == true then true else nil
					seen.cancelled = if cancelled then true else nil
					stream.answers, stream.answers_at, stream.answers_timed_out = answers, at, seen.timed_out
					stream.answers_cancelled = seen.cancelled
				end
				if memo.ask == nil then continue end
				if type(message.toolCallId) ~= "string" or message.toolCallId == memo.ask or memo.ask == "" then
					facts.dialog = nil
					memo.ask = nil
				end
			end
		end
	end

	if prev ~= nil and facts.turn == prev.turn then
		facts.reason = prev.reason
	end
	memo.earlier, memo.after, memo.missing, memo.blocks = fold.earlier, fold.after, nil, if fold.opened then fold.blocks else nil
	folds[pane] = fold
	-- What the working card says beside its step (lib/steps.luau).
	facts.step = if memo.stream ~= nil then Steps.facts(memo.stream.items) else nil
	if facts.cleared ~= nil then facts.cleared = memo.say or "" end
	memos[pane] = memo
	return facts
end

return Transcript
