--!strict
-- The process that reads an omp transcript: what lib/transcript.luau folds.
-- A module of its own, because a remote host runs it too, beside the file
-- (lib/remote_service.luau): it requires nothing.
local Reader = {
	FIRST_BYTES = 4194304, -- first read of a transcript
	LINE_BYTES = 65536,
	OUT_BYTES = 262144,
}

-- Where the reader stopped in one file. `offset` is the byte just past the last
-- complete line read (-1: unknown, read the end of the file); `id` is the
-- file's identity as `stat` reports it ("device:inode"; nil before the first
-- read); `size` is the size the reader last reported. A shrink or a new id
-- restarts from the last FIRST_BYTES. The reader never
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
-- long assistant entry to null (`slim`), which no card shows, and its
-- thinking text too when the entry is still over the cap. A stub leaves
-- only the clipped fields omp shows. When
-- the candidates exceed the output cap, the reader drops the oldest but
-- keeps the last to-do update or reset if it read one.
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
tail -c +$((from + 1)) -- "$path" 2>/dev/null > "$dir/raw" || exit 1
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
# The opening id and sender come from details, never the entry or body.
# Keep at most 64 escaped Unicode code points each (12 JSON bytes apiece).
function irc_stub(line, prefix, suffix, tail, i, opening, sender, stub) {
  if (!match(line, /[,{]"details":\{/)) return prefix suffix
  tail = substr(line, RSTART + RLENGTH)
  for (i = 0; i < 8 && match(tail, /^"([^"\\]|\\.)*":("([^"\\]|\\.)*"|true|false|null|[-+0-9.eE]+)[,}]/); i++) {
    if (index(tail, "\"id\":\"") == 1 && RLENGTH <= 776) opening = substr(tail, 1, RLENGTH - 1)
    if (index(tail, "\"from\":\"") == 1 && RLENGTH <= 778) sender = substr(tail, 1, RLENGTH - 1)
    if ((opening != "" && sender != "") || substr(tail, RLENGTH, 1) == "}") break
    tail = substr(tail, RLENGTH + 1)
  }
  if (opening == "" && sender == "") return prefix suffix
  stub = prefix ",\"details\":{" opening (opening != "" && sender != "" ? "," : "") sender "}" suffix
  if (length(stub) <= cap) return stub
  stub = prefix ",\"details\":{" opening "}" suffix
  return (opening != "" && length(stub) <= cap ? stub : prefix suffix)
}
index($0, "{\"type\":\"custom_message\"") == 1 {
  kind = match($0, /"customType":"[^"]*"/) ? substr($0, RSTART, RLENGTH) "," : ""
  if (kind == "\"customType\":\"collab-prompt\",") {
    if (length($0) > cap) print substr($0, 1, cap + 1); else print $0
    next
  }
  if (kind == "\"customType\":\"irc:incoming\",") {
    print irc_stub($0, "{" kind "\"type\":\"custom_message\"", "}")
    next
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
# The report that the writer sent for the agent (omp/FEED.md 4.3).
index($0, "{\"type\":\"custom\",\"customType\":\"simul-answered\"") == 1 {
  if (length($0) <= cap) print $0
  next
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
# `partialArgs`. `slim` returns the line with those values as null. A line
# still over the cap then loses the `thinking` text too, so that its reply
# and how the turn ended are read. A line that is not one whole object, or
# that stays over the cap, comes back as it
# is. The line is split at its quotes: after an odd number of backslashes a
# quote is part of a string, else it opens or closes one. Only the pieces
# outside strings, short in real entries, are read a character at a time.
# `spent` counts the quotes over the whole read: past the limit the lines are
# left alone, so the read stays within its time. (No `gsub` over the line: macOS awk takes quadratic time for
# many matches.) `path[d]` is the key that opened depth d.
function slim(line, cap,  seg, n, i, s, len, at, d, key, path, j, ch, from, to, cuts, k, size, out, done, str, more, value, think, over) {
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
    if (s == ":" && d == 4 && key == "thinking" && path[2] == "message" && path[3] == "content") {
      from[++cuts] = at + 1; value = 1; think[cuts] = 1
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
  for (k = 1; k <= cuts; k++) if (!(k in think)) size -= to[k] - from[k] - 4
  if (size > cap) {
    over = 1
    for (k in think) size -= to[k] - from[k] - 4
  }
  if (size > cap) return line
  at = 1
  for (k = 1; k <= cuts; k++) if (over || !(k in think)) { out = out substr(line, at, from[k] - at) "null"; at = to[k] }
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
  if (role == "custom" && kind == ",\"customType\":\"collab-prompt\"") {
    if (length($0) > cap) print substr($0, 1, cap + 1); else print $0
    next
  }
  # A continue of a stopped turn, which you asked for.
  if (role == "developer" && index($0, "\"userInitiated\":true")) kind = kind ",\"userInitiated\":true"
  stub = "{\"type\":\"message\",\"message\":{\"role\":\"" role "\"" kind
  if (role == "custom" && kind == ",\"customType\":\"irc:incoming\"") print irc_stub($0, stub, "}}")
  else print stub "}}"
  next
}
index($0, "\"role\":\"toolResult\"") && match($0, /"toolCallId":"[^"]*"/) {
  id = substr($0, RSTART, RLENGTH)
  # The message\047s own mark follows its `details`, which can hold many: it is
  # looked for at the line\047s end first.
  err = ""
  if (index($0, "\"isError\":true")) {
    err = last_of(substr($0, length($0) > 400 ? length($0) - 399 : 1), "\"isError\":(true|false)")
    if (err == "") err = last_of($0, "\"isError\":(true|false)")
    err = err == "\"isError\":true" ? err "," : ""
  }
  # The call runs on in the background: this is not its end.
  bg = ""
  if (index($0, "\"async\":{\"state\":\"running\"")) {
    job = match($0, /"async":\{"state":"running","jobId":"[^"\\]*"/) ? "," substr($0, RSTART + 27, RLENGTH - 27) : ""
    bg = "\"details\":{\"async\":{\"state\":\"running\"" job "}},"
  }
  # omp ended a call that never ran, or cut one that ran: no failure.
  if (index($0, "\"__synthetic\":true") || index($0, "\"text\":\"Tool was not executed because the run was aborted")) bg = "\"details\":{\"__synthetic\":true,\"executed\":false},"
  else if (index($0, "\"__interrupted\":true")) bg = "\"details\":{\"__interrupted\":true},"
  ts = match($0, /^\{[^{]*"timestamp":"[^"]*"/) ? substr($0, RSTART, RLENGTH) : ""
  if (ts != "" && match(ts, /"timestamp":"[^"]*"/)) ts = substr(ts, RSTART, RLENGTH) ","; else ts = ""
  print "{\"type\":\"message\"," ts "\"message\":{\"role\":\"toolResult\"," err bg id "}}"
}' "$dir/raw" > "$dir/cand" || exit 1
out="$dir/cand"
if [ "$(wc -c < "$dir/cand" | tr -d ' ')" -gt "$out_cap" ]; then
  gap=1
  tail -c $((out_cap + 1)) "$dir/cand" | tail -n +2 > "$dir/kept"
  hidden=$(( $(wc -l < "$dir/cand" | tr -d ' ') - $(wc -l < "$dir/kept" | tr -d ' ') ))
  # A reset supersedes every to-do update before it, even outside the kept tail.
  last=$(grep -nE '"toolName":"todo"|^\{"type":"custom","customType":"user_todo_edit"|^\{"type":"reset_boundary"' "$dir/cand" | tail -n 1 | cut -d: -f1)
  out="$dir/kept"
  if [ -n "$last" ] && [ "$last" -le "$hidden" ]; then
    out="$dir/out"
    sed -n "${last}p" "$dir/cand" > "$out" || exit 1
    cat "$dir/kept" >> "$out" || exit 1
  fi
fi
printf '@@ %s %s %s %s %s\n' "$size" "$id" "$next" "$restart" "$gap"
cat "$out"
]==]

-- Byte counts and offsets as integers: `tostring` would switch to an exponent
-- for a very large file.
local function whole(n: number): string
	return string.format("%d", n)
end

-- A state for a file not read yet.
function Reader.start(path: string): ReadState
	return { path = path, offset = -1, id = nil, size = 0 }
end

-- The reader's argv for the next read: `sh -c` with a byte cap on the read, a
-- line cap and an output cap (above), so one call is bounded whatever
-- the file holds.
function Reader.argv(state: ReadState): { string }
	return {
		"/bin/sh",
		"-c",
		READER,
		"sh",
		state.path,
		whole(state.offset),
		state.id or "-",
		whole(Reader.FIRST_BYTES),
		whole(Reader.LINE_BYTES),
		whole(Reader.OUT_BYTES),
	}
end

-- A reader that was killed outright leaves its folder, with up to
-- FIRST_BYTES of a session in it. Older ones go once per host VM,
-- by a `find` that nobody waits for. A live read is done in seconds.
local SWEEP = [==[
find "${TMPDIR:-/tmp}/" -maxdepth 1 -type d -name 'simul-reader.??????' -mmin +5 -exec rm -rf {} + </dev/null >/dev/null 2>&1 &
]==]
local swept = false

function Reader.sweep(run: (...any) -> ...any)
	if swept then return end
	swept = true
	pcall(run, { "/bin/sh", "-c", SWEEP }, { timeout_ms = 10000 }, function() end)
end

return Reader
