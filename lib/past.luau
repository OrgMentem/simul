--!strict
-- Past sessions (user, 2026-11-01: "the last line of each card show the last
-- closed session (via omp session history?) and a button (same line) to open
-- older sessions"). omp writes each session to a file in a folder named after
-- the session's working directory (cache.slugs), and its own picker
-- (`omp --resume`) lists that folder. A past session of a project directory is
-- one of those files that no pane writes now.
--
-- The host half looks (host.luau, "Past sessions"): one `sh` (Past.SCRIPT)
-- lists each folder newest first, skips the files the panes write (given on
-- stdin), stats the first LIMIT.past others with one `stat` per folder and
-- prints the head of each. This module turns that into sessions and keeps
-- them for the roster, which shares the host VM.
-- It also keeps what the rosters ask for:
--   want   the project directories each roster shows (the host looks only at those)
--   claim  a session being resumed: off its card's last line until a look that
--          left it out as running ends the claim, or the claim runs out
--   ask    the sessions an open session explorer lists: the host reads their
--          summaries (Past.SUMMARY_SCRIPT) once per file and modification time
--
-- Titles follow omp's picker (session-listing.ts, `sessionDisplayName`): the
-- title slot (the first line, which omp rewrites in place when it renames the
-- session; an empty one means no title), else the session header's title when
-- there is no slot, else the first line of the first user message. A session
-- with none of them never had a turn and is left out, as the picker leaves out
-- empty sessions.
--
-- Pure: no `tern` call. The host and the roster pass `tern.json.decode` in.

local C = require("./contracts")
local Cache = require("./cache")
local trim = require("./trim")

local Past = {}

-- The host's last file-backed look (one writer), carried across reloads.
Past.KEY = C.PAST_KEY

-- Arguments: how many sessions to print per folder, how many bytes of each,
-- the operating system as `tern.runtime.os` names it (it picks `stat`'s
-- flags), then the folders. Stdin: the base names of the session files the
-- panes write, one per line (omp names a file `<start time>_<session id>.jsonl`,
-- so a name is unique). Prints, per folder, "@@@ dir <folder>", then per past
-- session "@@@ file <mtime> <path>", that many bytes of the file's start and a
-- newline. A JSON line never starts with "@@@ ", so the markers cannot be
-- forged by a session's text. Files in subfolders (subagents) are not sessions
-- of the folder. One `stat` per folder names the times of all its chosen files.
-- `@@@ failed` discards just this folder, even after some files were read.
Past.SCRIPT = [==[
PATH=/usr/bin:/bin
set -f
keep=$1; bytes=$2; os=$3; shift 3
nl='
'
live=$nl$(cat)$nl
for d in "$@"; do
  printf '@@@ dir %s\n' "$d"
  [ -e "$d" ] || continue
  if [ ! -d "$d" ] || ! names=$(ls -t -- "$d" 2>/dev/null); then
    printf '@@@ failed\n'
    continue
  fi
  n=0
  files=
  IFS=$nl
  for name in $names; do
    case $name in
      *.jsonl) ;;
      *) continue ;;
    esac
    case $live in
      *"$nl$name$nl"*) continue ;;
    esac
    f=$d/$name
    [ -f "$f" ] || continue
    files=$files$f$nl
    n=$((n + 1))
    [ "$n" -lt "$keep" ] || break
  done
  if [ -n "$files" ]; then
    if ! st=$(if [ "$os" = macos ]; then stat -f '%m %N' -- $files; else stat -c '%Y %n' -- $files; fi 2>/dev/null); then
      printf '@@@ failed\n'
      unset IFS
      continue
    fi
    for line in $st; do
      m=${line%% *}; f=${line#* }
      case $m in '' | *[!0-9]*) continue ;; esac
      printf '@@@ file %s %s\n' "$m" "$f"
      if ! head -c "$bytes" -- "$f" 2>/dev/null; then
        printf '\n@@@ failed\n'
        break
      fi
      printf '\n'
    done
  fi
  unset IFS
done
]==]

-- The script's command line for `folders` on operating system `os`
-- (`tern.runtime.os`); `keep` sessions per folder (LIMIT.past unless several
-- directories share a folder, `Past.assign`).
function Past.argv(folders: { string }, os: string, keep: number?): { string }
	local args: { string } = { "/bin/sh", "-c", Past.SCRIPT, "sh", tostring(keep or C.LIMIT.past), tostring(C.LIMIT.past_head), os }
	for _, folder in folders do
		table.insert(args, folder)
	end
	return args
end

-- The script's stdin: the base names of the files the panes write.
function Past.stdin(live: { string }): string
	local names: { string } = {}
	for _, path in live do
		local name = string.match(path, "([^/]+)$")
		if name ~= nil then
			table.insert(names, name)
		end
	end
	return table.concat(names, "\n")
end

-- Titles ------------------------------------------------------------------------

-- The first line of a text with control characters removed and spaces trimmed,
-- cut at LIMIT.title characters; nil when nothing is left.
local function clean(value: any): string?
	if type(value) ~= "string" then
		return nil
	end
	local first = string.match(value, "^[^\r\n]*") or ""
	first = string.gsub(first, "[%z\1-\31\127]", "")
	first = trim(first)
	if first == "" then
		return nil
	end
	if (utf8.len(first) or #first) > C.LIMIT.title then
		local stop = utf8.offset(first, C.LIMIT.title + 1)
		if stop ~= nil then
			first = string.sub(first, 1, stop - 1)
		end
	end
	return first
end
Past.clean = clean

-- The text of a user message's content: a string, or its first text part.
local function text_of(content: any): string?
	if type(content) == "string" then
		return content
	end
	if type(content) == "table" then
		for _, part in content do
			if type(part) == "table" and part.type == "text" and type(part.text) == "string" then
				return part.text
			end
		end
	end
	return nil
end

-- The title of a session from the lines at its start, as omp's picker names it;
-- nil when it has none (no title and no user message in those lines). A title
-- in the slot ends the read: most sessions have one.
function Past.title(lines: { string }, decode: (string) -> any): string?
	local has_slot = false
	local header: string? = nil
	local first_user: string? = nil
	for i, line in lines do
		if string.sub(line, 1, 1) == "{" then
			local ok, entry = pcall(decode, line)
			if ok and type(entry) == "table" then
				if entry.type == "title" and i == 1 then
					local slot = clean(entry.title)
					if slot ~= nil then
						return slot
					end
					has_slot = true
				elseif entry.type == "session" and header == nil then
					header = clean(entry.title)
				elseif entry.type == "message" and type(entry.message) == "table" and entry.message.role == "user" then
					first_user = clean(text_of(entry.message.content))
					break
				end
			end
		end
	end
	return (if has_slot then nil else header) or first_user
end

-- The folder a session's header names (`"cwd"`), from the lines at its
-- start; nil when no header in them names one.
local function header_cwd(lines: { string }, decode: (string) -> any): string?
	for i, line in lines do
		if i > 4 then break end
		if string.find(line, '"session"', 1, true) ~= nil then
			local ok, entry = pcall(decode, line)
			if ok and type(entry) == "table" and entry.type == "session" then
				return if type(entry.cwd) == "string" and entry.cwd ~= "" then entry.cwd else nil
			end
		end
	end
	return nil
end

-- The script's output: the past sessions of each folder, newest first, at
-- most `keep` each (LIMIT.past). A folder that was listed but holds none has
-- an empty list; a failed look has no key. The second result: the folder
-- each session's header names, by file (`Past.assign`).
function Past.parse(out: string, decode: (string) -> any, keep: number?): ({ [string]: { C.PastSession } }, { [string]: string })
	local cap = keep or C.LIMIT.past
	local result: { [string]: { C.PastSession } } = {}
	local cwds: { [string]: string } = {}
	local folder: string? = nil
	local file: string? = nil
	local at = 0
	local lines: { string } = {}
	local function flush()
		if folder ~= nil and file ~= nil then
			local title = Past.title(lines, decode)
			local list = result[folder]
			if title ~= nil and list ~= nil and #list < cap then
				table.insert(list, { file = file, title = title, at = at })
				local cwd = header_cwd(lines, decode)
				if cwd ~= nil then cwds[file] = cwd end
			end
		end
		file, lines = nil, {}
	end
	for line in string.gmatch(out, "([^\n]*)\n?") do
		if string.sub(line, 1, 4) == "@@@ " then
			local dir = string.match(line, "^@@@ dir (.+)$")
			local mtime, path = string.match(line, "^@@@ file (%d+) (.+)$")
			if dir ~= nil then
				flush()
				folder = dir
				if result[dir] == nil then
					result[dir] = {}
				end
			elseif line == "@@@ failed" and folder ~= nil then
				result[folder] = nil
				folder, file = nil, nil
				table.clear(lines)
			elseif mtime ~= nil and path ~= nil then
				flush()
				file, at = path, tonumber(mtime) or 0
			end
		elseif file ~= nil then
			table.insert(lines, line)
		end
	end
	flush()
	return result, cwds
end

-- The sessions of each directory, at most LIMIT.past each. omp gives `/a-b`,
-- `/a/b` and `/a:b` one session folder, so a session belongs to the wanted
-- directory its header names (by `canon`: `/tmp` is `/private/tmp`; in any
-- case, as macOS's usual volumes find a folder in any case). A header that
-- names another directory of this same folder (its `Cache.slugs` give the
-- folder's name, `home` the home folder) is that directory's: nobody's here.
-- A header that names no directory, or one whose sessions omp keeps in
-- another folder (a link to the directory: omp files a session by the real
-- path), stays with the folder's first directory. `dirs_of`: the wanted
-- directories by session folder, projects first (`Past.wanted`).
function Past.assign(found: { [string]: { C.PastSession } }, cwds: { [string]: string }, dirs_of: { [string]: { string } }, canon: (string) -> string, home: string?): { [string]: { C.PastSession } }
	local out: { [string]: { C.PastSession } } = {}
	for folder, sessions in found do
		local dirs = dirs_of[folder]
		local slug = string.match(folder, "([^/]+)$")
		if dirs ~= nil and #dirs > 0 then
			-- Even a single wanted directory can lose every recent row to
			-- another directory with the same slug. The index fills its list.
			if #dirs == 1 then
				out[dirs[1]] = {}
			else
				-- A card and its primary can spell a macOS alias differently.
				local lists: { [string]: { C.PastSession } } = {}
				for _, d in dirs do
					local key = canon(d)
					lists[key] = lists[key] or {}
					out[d] = lists[key]
				end
			end
			for _, session in sessions do
				local named = cwds[session.file]
				local dir: string? = dirs[1]
				if named ~= nil then
					local want = string.lower(canon(named))
					local match: string? = nil
					for _, d in dirs do
						if string.lower(canon(d)) == want then match = d; break end
					end
					if match ~= nil then
						dir = match
					elseif slug ~= nil and table.find(Cache.slugs(named, home, canon), slug) ~= nil then
						dir = nil
					end
				end
				if dir ~= nil then
					local list = out[dir]
					if #list < C.LIMIT.past then table.insert(list, session) end
				end
			end
		end
	end
	return out
end

-- Summaries ------------------------------------------------------------------

-- What the session explorer says of the sessions it lists (user, 2026-11-05:
-- "a session explorer modal so the user can view session summaries before
-- reviving"), read from each file only while an explorer lists it. Arguments:
-- the byte caps (the first prompt and the last reply; a scan; the end of the
-- file read backwards, at first and at most), how many file paths, the operating system as
-- `tern.runtime.os` names it, then the files.
-- Prints per file "@@@ sum <path>" and, when the file is there, one line per
-- fact, a letter and a space first:
--   S <bytes>                     the file's size
--   A "text":"…  or "content":"…  the first user message's text (cut at the cap)
--   E "timestamp":"…"             the last message's time
--   O "type":"text","text":"…"    the last assistant text (cut at the cap)
--   M "model":"…"                 that reply's model, else the first model_change's
--   T <n>                         user messages
--   F <path>                      a file an edit or write call named, each once,
--                                 first named first, one more than the cap
-- T and F need a scan of the whole file and are left out for a file over the
-- scan cap; the last message and reply come from the file's last
-- LIMIT.summary_tail bytes read backwards (`tail -c` then `tail -r`, `tac` on
-- Linux; the first line of a longer file left out when the cut splits it) and stop at the first
-- match, so a large session costs no more than a small one. A tail with no
-- assistant text (a reply's line can be longer than it: hidden provider data)
-- is read again four times as long, up to LIMIT.summary_tail_max. A JSON
-- string holds no raw newline, so a fact is one line, and no line of a session
-- can pose as a marker.
Past.SUMMARY_SCRIPT = [==[
PATH=/usr/bin:/bin
LC_ALL=C
export LC_ALL
set -f
textb=$1; scan=$2; tailb=$3; tailmax=$4; nfiles=$5; os=$6; shift 6
back() {
  if [ "$size" -le "$2" ]; then cat -- "$1"
  elif [ "$(tail -c $(($2 + 1)) -- "$1" | head -c 1 | od -An -tx1 | tr -d ' \n')" = 0a ]; then tail -c "$2" -- "$1"
  else tail -c "$2" -- "$1" | sed 1d; fi \
    | if [ "$os" = macos ]; then tail -r; else tac; fi
}
text='"(content|text)":"([^"\\]|\\.)*"?'
for f in "$@"; do
  printf '@@@ sum %s\n' "$f"
  [ -f "$f" ] || continue
  if [ "$os" = macos ]; then size=$(stat -f %z -- "$f" 2>/dev/null); else size=$(stat -c %s -- "$f" 2>/dev/null); fi
  case $size in '' | *[!0-9]*) continue ;; esac
  printf 'S %s\n' "$size"
  printf 'A %s\n' "$(grep -m 1 -F '"role":"user"' -- "$f" | head -c $((textb + 4096)) | grep -oE "$text" | head -n 1 | head -c "$textb")"
  n=$tailb
  while :; do
    last=$(back "$f" "$n" | grep -F '"role":"assistant"' | grep -m 1 -F '"type":"text"')
    [ -z "$last" ] && [ "$n" -lt "$size" ] && [ "$n" -lt "$tailmax" ] || break
    n=$((n * 4))
  done
  printf 'E %s\n' "$(back "$f" "$n" | grep -m 1 -F '"type":"message"' | grep -oE '"timestamp":"[0-9][0-9T:.Z-]*"' | head -n 1)"
  if [ -n "$last" ]; then
    printf 'O %s\n' "$(printf '%s\n' "$last" | grep -oE '"type":"text","text":"([^"\\]|\\.)*"' | tail -n 1 | head -c "$textb")"
    printf 'M %s\n' "$(printf '%s\n' "$last" | grep -oE '"model":"[^"]*"' | head -n 1)"
  else
    printf 'M %s\n' "$(grep -m 1 -F '"type":"model_change"' -- "$f" | head -c 4096 | grep -oE '"model":"[^"]*"' | head -n 1)"
  fi
  if [ "$size" -le "$scan" ]; then
    printf 'T %s\n' "$(grep -c -F '"role":"user"' -- "$f")"
    grep -oE '"name":"(edit|write)","arguments":\{("_?i":"([^"\\]|\\.)*",)?"(path|input)":"\[?[^]"#\\]+' -- "$f" \
      | sed -E 's/^.*"(path|input)":"\[?//' | awk '!seen[$0]++' | head -n $((nfiles + 1)) | sed 's/^/F /'
  fi
done
exit 0
]==]

-- The summary script's command line for `files` on operating system `os`.
function Past.summary_argv(files: { string }, os: string): { string }
	local L = C.LIMIT
	local args: { string } = { "/bin/sh", "-c", Past.SUMMARY_SCRIPT, "sh", tostring(L.summary_text), tostring(L.summary_scan), tostring(L.summary_tail), tostring(L.summary_tail_max), tostring(L.summary_files), os }
	for _, file in files do
		table.insert(args, file)
	end
	return args
end

-- Decode the text up to its closing quote or the byte cap. Drop any partial
-- escape or UTF-8 character before adding an ellipsis to cut text.
-- The backslashes that end `body` at byte `last` (as a pattern, `(\\*)$` is
-- quadratic in a run that does not end there).
local function slashes(body: string, last: number): number
	local at = last
	while at > 0 and string.byte(body, at) == 92 do
		at -= 1
	end
	return last - at
end

-- The second result distinguishes a byte cut from a literal trailing ellipsis.
local function json_text(body: string, decode: (string) -> any): (string?, boolean)
	local cut = true
	if string.sub(body, -1) == '"' and slashes(body, #body - 1) % 2 == 0 then
		body, cut = string.sub(body, 1, -2), false
	end
	if cut then
		body = string.gsub(body, "\\[uU][dD][89abAB]%x%x$", "")
		body = string.gsub(body, "\\u%x?%x?%x?$", "")
		if slashes(body, #body) % 2 == 1 then
			body = string.sub(body, 1, -2)
		end
		for _ = 1, 3 do
			if utf8.len(body) ~= nil then
				break
			end
			body = string.sub(body, 1, -2)
		end
	end
	local ok, value = pcall(decode, '["' .. body .. '"]')
	if not ok or type(value) ~= "table" or type(value[1]) ~= "string" then
		return nil, cut
	end
	local text = trim(value[1])
	if text == "" then
		return nil, cut
	end
	return (if cut then text .. "…" else text), cut
end
Past.json_text = json_text

-- When a session began, from its file's name (`<start time>_<id>.jsonl`, the
-- time with `-` for `:` and `.`), in epoch seconds; nil for another name.
-- A name never changes its time, so each is parsed once: the new-agent form
-- scores every project by its sessions' starts at each render (lib/new_agent.luau).
local started_memo: { [string]: number | false } = {}
function Past.started(file: string): number?
	local known = started_memo[file]
	if known ~= nil then
		return if known == false then nil else known
	end
	local y, mo, d, h, mi, s, ms = string.match(file, "(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d)%-(%d%d)%-(%d%d)%-(%d+)Z_[^/]*$")
	local at = if y == nil then nil else Cache.iso(string.format("%s-%s-%sT%s:%s:%s.%sZ", y, mo :: string, d :: string, h :: string, mi :: string, s :: string, ms :: string))
	started_memo[file] = if at == nil then false else at
	return at
end

-- The summary script's output: a summary per file that gave a first prompt or
-- a last reply. A file that gave neither (gone, empty, unreadable) has none.
function Past.parse_summaries(out: string, decode: (string) -> any): { [string]: C.PastSummary }
	local result: { [string]: C.PastSummary } = {}
	local file: string? = nil
	local sum: C.PastSummary = {}
	local files: { string } = {}
	local size = 0
	local function flush()
		local cut = size > C.LIMIT.summary_tail_max and sum.outcome == nil
		if file ~= nil and (sum.prompt ~= nil or sum.outcome ~= nil or cut) then
			if cut then
				sum.tail_cut = true
			end
			if #files > C.LIMIT.summary_files then
				files = table.move(files, 1, C.LIMIT.summary_files, 1, {})
				sum.more = true
			end
			if sum.turns ~= nil then
				sum.files = files
			end
			result[file] = sum
		end
		file, sum, files, size = nil, {}, {}, 0
	end
	for line in string.gmatch(out, "([^\n]*)\n?") do
		local path = string.match(line, "^@@@ sum (.+)$")
		if path ~= nil then
			flush()
			file = path
			sum.started = Past.started(path)
		elseif file ~= nil and string.sub(line, 2, 2) == " " then
			local tag, value = string.sub(line, 1, 1), string.sub(line, 3)
			if tag == "S" then
				size = tonumber(value) or 0
			elseif tag == "A" then
				local body = string.match(value, '^"content":"(.*)$') or string.match(value, '^"text":"(.*)$')
				sum.prompt = if body ~= nil then json_text(body, decode) else nil
			elseif tag == "O" then
				local body = string.match(value, '^"type":"text","text":"(.*)$')
				if body ~= nil then
					sum.outcome, sum.outcome_cut = json_text(body, decode)
				end
			elseif tag == "E" then
				sum.ended = Cache.iso(string.match(value, '^"timestamp":"([^"]*)"$'))
			elseif tag == "M" then
				local model = string.match(value, '^"model":"([^"]*)"$')
				-- A model_change names its provider first (`anthropic/…`).
				model = if model ~= nil then string.match(model, "([^/]+)$") else nil
				sum.model = if model ~= nil and model ~= "" then model else nil
			elseif tag == "T" then
				sum.turns = tonumber(value)
			elseif tag == "F" and value ~= "" and not string.find(value, "://", 1, true) then
				-- An omp internal URL (`conflict://1`, `local://notes.md`) is no file of the project.
				table.insert(files, value)
			end
		end
	end
	flush()
	return result
end

-- The file-backed value --------------------------------------------------------

local function session_of(raw: any): C.PastSession?
	if type(raw) ~= "table" or type(raw.file) ~= "string" or type(raw.title) ~= "string" or type(raw.at) ~= "number" then
		return nil
	end
	if raw.file == "" or raw.title == "" then
		return nil
	end
	return { file = raw.file, title = raw.title, at = raw.at }
end

-- The sessions by directory from the stored value: known fields of the right
-- type, at most LIMIT.past per directory. Anything else gives none.
function Past.read(raw: any): { [string]: { C.PastSession } }
	local out: { [string]: { C.PastSession } } = {}
	if type(raw) ~= "table" or raw.schema ~= C.SCHEMA or type(raw.dirs) ~= "table" then
		return out
	end
	for dir, list in raw.dirs do
		if type(dir) == "string" and dir ~= "" and type(list) == "table" then
			local sessions: { C.PastSession } = {}
			for _, item in list do
				local session = session_of(item)
				if session ~= nil and #sessions < C.LIMIT.past then
					table.insert(sessions, session)
				end
			end
			if #sessions > 0 or next(list) == nil then
				out[dir] = sessions
			end
		end
	end
	return out
end

-- The value to store, within LIMIT.past_bytes by `size` (the encoded length):
-- while it is over, the directory with the most sessions loses its oldest.
function Past.value(by_dir: { [string]: { C.PastSession } }, at: number, size: (any) -> number): any
	local dirs: { [string]: { C.PastSession } } = {}
	for dir, sessions in by_dir do
		dirs[dir] = table.clone(sessions)
	end
	local value = { schema = C.SCHEMA, at = at, dirs = dirs }
	while size(value) > C.LIMIT.past_bytes do
		local most: string? = nil
		for dir, sessions in dirs do
			if most == nil or #sessions > #dirs[most] or (#sessions == #dirs[most] and dir < most) then
				most = dir
			end
		end
		if most == nil then break end
		if #dirs[most] == 0 then
			-- The directory names alone exceed the byte cap.
			dirs[most] = nil
		else
			table.remove(dirs[most])
		end
	end
	return value
end

-- The store (shared by the host half and the roster) -----------------------------

local store: { [string]: { C.PastSession } } = {}
local store_sig = ""
local revision = 0
local claims: { [string]: number } = {}
local live_names: { [string]: boolean } = {}
local visible: { [string]: { C.PastSession } }? = nil
local visible_rev = -1
-- The directories a finished look of this run covered, independent of
-- what an older or size-limited store restored.
local covered: { [string]: boolean } = {}
local wants: { [number]: { string } } = {}
local extras: { [number]: { string } } = {}
local asks: { [number]: { C.PastSession } } = {}
-- The summaries read, by file, and the modification time each was read at.
local sums: { [string]: C.PastSummary | false } = {}
local sum_at: { [string]: number } = {}
-- A summary read runs (Past.read_next).
local reading = false

local function signature(by_dir: { [string]: { C.PastSession } }): string
	local dirs: { string } = {}
	for dir in by_dir do
		table.insert(dirs, dir)
	end
	table.sort(dirs)
	local parts: { string } = {}
	for _, dir in dirs do
		table.insert(parts, dir)
		for _, session in by_dir[dir] do
			table.insert(parts, session.file .. "\1" .. session.title .. "\1" .. tostring(session.at))
		end
	end
	return table.concat(parts, "\2")
end

-- Grows on every change of the sessions, the claims or the summaries: the roster renders again.
function Past.rev(): number
	return revision
end

-- Compare before persistence, so a failed store does not commit the signature.
function Past.same(by_dir: { [string]: { C.PastSession } }): boolean
	return signature(by_dir) == store_sig
end

-- Replaces the sessions by directory. Returns whether they changed.
function Past.set(by_dir: { [string]: { C.PastSession } }): boolean
	local sig = signature(by_dir)
	if sig == store_sig then
		return false
	end
	store, store_sig = by_dir, sig
	revision += 1
	return true
end

-- The sessions by directory as last set, claims included.
function Past.all(): { [string]: { C.PastSession } }
	return store
end

-- Records the directories a finished look covered (with or without sessions);
-- a new one grows the revision, so rosters waiting on it look again.
function Past.cover(dirs: { string })
	local grew = false
	for _, dir in dirs do
		if not covered[dir] then
			covered[dir] = true
			grew = true
		end
	end
	if grew then
		revision += 1
	end
end

-- Whether a finished look of this run covered `dir` (nil: any directory).
function Past.covered(dir: string?): boolean
	if dir == nil then
		return next(covered) ~= nil
	end
	return covered[dir] == true
end

-- Keeps `file` off the lines until `until_s` (epoch s), or until released.
function Past.claim(file: string, until_s: number)
	if claims[file] ~= until_s then
		claims[file] = until_s
		revision += 1
	end
end

function Past.release(file: string)
	if claims[file] ~= nil then
		claims[file] = nil
		revision += 1
	end
end

-- A look that left these files out as running: their claims end (from now on
-- the looks leave them out), so a session closed again soon shows at once.
-- Matched by base name, as the script matches the live files.
function Past.running(live: { string })
	local names: { [string]: boolean } = {}
	for _, path in live do
		local name = string.match(path, "([^/]+)$")
		if name ~= nil then
			names[name] = true
		end
	end
	for file in claims do
		local name = string.match(file, "([^/]+)$")
		if name ~= nil and names[name] then
			claims[file] = nil
			revision += 1
		end
	end
end

function Past.claimed(file: string, now: number): boolean
	local until_s = claims[file]
	return until_s ~= nil and until_s > now
end

-- Archive.live supplies a new set on change. A restored or retained list can
-- still include a file that a pane now writes, even after its claim ends.
function Past.live(names: { [string]: boolean })
	live_names = names
	revision += 1
end

-- Keep empty lists so the index can still supply the older sessions.
function Past.view(now: number): { [string]: { C.PastSession } }
	for file, until_s in claims do
		if until_s <= now then
			claims[file] = nil
			revision += 1
		end
	end
	if next(claims) == nil and next(live_names) == nil then return store end
	if visible ~= nil and visible_rev == revision then return visible end
	local out = store
	for dir, sessions in store do
		local kept: { C.PastSession }? = nil
		for i, session in sessions do
			local file = session.file
			if claims[file] or live_names[string.match(file, "([^/]+)$") or file] then
				if kept == nil then kept = table.move(sessions, 1, i - 1, 1, {}) end
			elseif kept ~= nil then
				table.insert(kept, session)
			end
		end
		if kept ~= nil then
			if out == store then out = table.clone(store) end
			out[dir] = kept
		end
	end
	visible, visible_rev = out, revision
	return out
end

-- The project directories roster `owner` shows; nil forgets the roster, and
-- what its explorer asked for. `extra`: more directories (the new-agent
-- form's sphere folders) that come after every roster's projects, so a
-- session whose header names no directory stays with a project when both
-- share one session folder (`Past.assign`).
function Past.want(owner: number, dirs: { string }?, extra: { string }?)
	wants[owner] = dirs
	extras[owner] = if dirs ~= nil then extra else nil
	if dirs == nil then
		asks[owner] = nil
	end
end

-- Every directory some roster shows, sorted, each once; the extras after.
function Past.wanted(): { string }
	local seen: { [string]: boolean } = {}
	local function collect(from: { [number]: { string } }): { string }
		local out: { string } = {}
		for _, dirs in from do
			for _, dir in dirs do
				if dir ~= "" and not seen[dir] then
					seen[dir] = true
					table.insert(out, dir)
				end
			end
		end
		table.sort(out)
		return out
	end
	local out = collect(wants)
	for _, dir in collect(extras) do table.insert(out, dir) end
	return out
end

-- Set by the host half: reads the summaries asked for now (a timer, outside
-- the caller's hook), so an explorer that opens gets them without waiting for
-- the host's next tick.
Past.wake = nil :: (() -> ())?

-- The sessions roster `owner`'s open explorer lists; nil when none is open.
-- A new list wakes the host half.
function Past.ask(owner: number, sessions: { C.PastSession }?)
	local before = asks[owner]
	asks[owner] = sessions
	local wake = Past.wake
	if sessions == nil or wake == nil then
		return
	end
	local same = before ~= nil and #before == #sessions
	if same and before ~= nil then
		for i, session in sessions do
			if before[i].file ~= session.file or before[i].at ~= session.at then
				same = false
			end
		end
	end
	if not same and #Past.asked() > 0 then
		wake()
	end
end

-- The asked sessions whose summary was not read at their modification time,
-- each once, by file.
function Past.asked(): { C.PastSession }
	local seen: { [string]: boolean } = {}
	local out: { C.PastSession } = {}
	for _, sessions in asks do
		for _, session in sessions do
			if not seen[session.file] and (sums[session.file] == nil or sum_at[session.file] ~= session.at) then
				seen[session.file] = true
				table.insert(out, session)
			end
		end
	end
	table.sort(out, function(a: C.PastSession, b: C.PastSession): boolean
		return a.file < b.file
	end)
	return out
end

-- Keeps what one read gave for `sessions`: each one's summary from `found`,
-- else false (`no summary`). Past LIMIT.summary_keep summaries, the ones no
-- explorer lists are forgotten.
function Past.put(sessions: { C.PastSession }, found: { [string]: C.PastSummary })
	for _, session in sessions do
		sums[session.file] = found[session.file] or false
		sum_at[session.file] = session.at
	end
	local n = 0
	for _ in sums do
		n += 1
	end
	if n > C.LIMIT.summary_keep then
		local listed: { [string]: boolean } = {}
		for _, list in asks do
			for _, session in list do
				listed[session.file] = true
			end
		end
		for file in sums do
			if not listed[file] then
				sums[file], sum_at[file] = nil, nil
			end
		end
	end
	revision += 1
end

-- Reads the summary of the first asked session (Past.asked), one file per
-- process: a file that overruns the process's time costs only its own
-- summary, and the files not read yet stay asked, so the next read takes
-- them (the end of a read wakes the host again while any is left). One read
-- at a time. `spawn(argv, done)` starts the process and returns at once (it
-- raises when it cannot start); `done` gets its result. `warn(key, …)` logs
-- once per key. Returns whether a read started.
function Past.read_next(os: string, decode: (string) -> any, spawn: (argv: { string }, done: (result: any) -> ()) -> (), warn: (key: string, ...any) -> ()): boolean
	if reading then
		return false
	end
	local session = Past.asked()[1]
	if session == nil then
		return false
	end
	local argv = Past.summary_argv({ session.file }, os)
	reading = true
	local function done(result: any)
		reading = false
		local found: { [string]: C.PastSummary } = {}
		if result.timed_out then
			warn("summary-time", "a session summary took too long", session.file)
		elseif result.status ~= 0 then
			warn("summary", "reading a session summary failed", result.status, result.stderr)
		else
			local ok, parsed = pcall(Past.parse_summaries, result.stdout, decode)
			if ok then
				found = parsed
			else
				warn("summary-read", "cannot read the session summaries", tostring(parsed))
			end
		end
		Past.put({ session }, found)
		local wake = Past.wake
		if wake ~= nil and #Past.asked() > 0 then
			wake()
		end
	end
	local started, err = pcall(spawn, argv, done)
	if not started then
		-- No process runs here: every asked session has no summary, so the
		-- explorers stop waiting; a changed file is asked again.
		reading = false
		warn("summary-spawn", "cannot run /bin/sh", tostring(err))
		Past.put(Past.asked(), {})
		return false
	end
	return true
end

-- The summaries read, by file (false: the file gave none).
function Past.summaries(): { [string]: C.PastSummary | false }
	return sums
end

-- Forgets the store, the claims, the coverage, the wants and the summaries (tests).
function Past.reset()
	store, store_sig, revision, claims, covered, wants, extras = {}, "", 0, {}, {}, {}, {}
	live_names, visible, visible_rev = {}, nil, -1
	asks, sums, sum_at, reading = {}, {}, {}, false
	Past.wake = nil
end

return Past
