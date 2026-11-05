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
Past.SCRIPT = [==[
PATH=/usr/bin:/bin
set -f
keep=$1; bytes=$2; os=$3; shift 3
nl='
'
live=$nl$(cat)$nl
for d in "$@"; do
  printf '@@@ dir %s\n' "$d"
  names=$(ls -t -- "$d" 2>/dev/null) || continue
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
    if [ "$os" = macos ]; then st=$(stat -f '%m %N' -- $files 2>/dev/null); else st=$(stat -c '%Y %n' -- $files 2>/dev/null); fi
    for line in $st; do
      m=${line%% *}; f=${line#* }
      case $m in '' | *[!0-9]*) continue ;; esac
      printf '@@@ file %s %s\n' "$m" "$f"
      head -c "$bytes" -- "$f" 2>/dev/null
      printf '\n'
    done
  fi
  unset IFS
done
]==]

-- The script's command line for `folders` on operating system `os`
-- (`tern.runtime.os`).
function Past.argv(folders: { string }, os: string): { string }
	local args: { string } = { "/bin/sh", "-c", Past.SCRIPT, "sh", tostring(C.LIMIT.past), tostring(C.LIMIT.past_head), os }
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
	first = string.match(first, "^%s*(.-)%s*$") or ""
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

-- The script's output: the past sessions of each folder, newest first. A
-- folder that was listed but holds none has an empty list.
function Past.parse(out: string, decode: (string) -> any): { [string]: { C.PastSession } }
	local result: { [string]: { C.PastSession } } = {}
	local folder: string? = nil
	local file: string? = nil
	local at = 0
	local lines: { string } = {}
	local function flush()
		if folder ~= nil and file ~= nil then
			local title = Past.title(lines, decode)
			local list = result[folder]
			if title ~= nil and list ~= nil and #list < C.LIMIT.past then
				table.insert(list, { file = file, title = title, at = at })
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
			elseif mtime ~= nil and path ~= nil then
				flush()
				file, at = path, tonumber(mtime) or 0
			end
		elseif file ~= nil then
			table.insert(lines, line)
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
			if #sessions > 0 then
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
		if most == nil or #dirs[most] == 0 then
			break
		end
		table.remove(dirs[most])
		if #dirs[most] == 0 then
			dirs[most] = nil
		end
	end
	return value
end

-- The store (shared by the host half and the roster) -----------------------------

local store: { [string]: { C.PastSession } } = {}
local store_sig = ""
local revision = 0
local claims: { [string]: number } = {}
local wants: { [number]: { string } } = {}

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

-- Grows on every change of the sessions or the claims: the roster renders again.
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

-- The sessions to show by directory: the store without the claimed files (an
-- expired claim is dropped).
function Past.view(now: number): { [string]: { C.PastSession } }
	local any = false
	for file, until_s in claims do
		if until_s <= now then
			claims[file] = nil
		else
			any = true
		end
	end
	if not any then
		return store
	end
	local out: { [string]: { C.PastSession } } = {}
	for dir, sessions in store do
		local kept: { C.PastSession } = {}
		for _, session in sessions do
			if claims[session.file] == nil then
				table.insert(kept, session)
			end
		end
		if #kept > 0 then
			out[dir] = kept
		end
	end
	return out
end

-- The project directories roster `owner` shows; nil forgets the roster.
function Past.want(owner: number, dirs: { string }?)
	wants[owner] = dirs
end

-- Every directory some roster shows, sorted, each once.
function Past.wanted(): { string }
	local seen: { [string]: boolean } = {}
	local out: { string } = {}
	for _, dirs in wants do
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

-- Forgets the store, the claims and the wants (tests).
function Past.reset()
	store, store_sig, revision, claims, wants = {}, "", 0, {}, {}
end

return Past
