--!strict
-- The folder a new project or a temp agent starts in (the new-agent form's
-- "new project" and "temp, no project"): where it goes, what a typed name or
-- path makes of it, and the window half's two steps before omp opens there:
-- `prepare` (make the folder) and `init_argv` (the process that runs
-- `git init` in it). Pure: the file calls come in as `Fs`, so the tests run
-- on a table.

local NewFolder = {}

-- Where a new project goes unless SIMUL_ROOTS says otherwise (its first
-- entry); the form shows it as typed, and the window half expands the `~`.
NewFolder.DEFAULT_ROOT = "~"
-- Where a temp agent runs: a new folder per start in omp-scratch, this user's
-- own folder (tools/private-dir.sh) in the user's temporary folder, so no
-- other user can make, see or swap it. The window half makes it (`temp_argv`)
-- and learns its full path then; the form shows this, the folder as a shell
-- would name it. The session is not saved there, only what the agent writes.
NewFolder.TEMP = "$TMPDIR/omp-scratch"

export type Fs = {
	exists: (path: string) -> boolean,
	list: (path: string) -> { string },
	mkdir: (path: string) -> (),
}

-- A folder name from a typed name: lower case, a dash for each run of other
-- characters, and no dash or dot at either end (so a name is never `.` or
-- `..`).
function NewFolder.slug(text: string): string
	local name = string.gsub(string.lower(text), "[^%w%._]+", "-")
	name = string.gsub(name, "^[%-%.]+", "")
	name = string.gsub(name, "[%-%.]+$", "")
	return name
end

-- The "new projects folder" setting (`project_root` in `tern.kv` `settings`,
-- 0.92.0): `~`, a path under it (`~/…`) or a full path (`/…`), trailing
-- slashes trimmed. Returns the value to store ("" for none: the setting is
-- reset), or nil and why it is refused. Whether the folder exists is not
-- checked: a start makes it.
NewFolder.MAX_ROOT = 512
function NewFolder.parse_root(text: string): (string?, string?)
	local typed = string.match(text, "^%s*(.-)%s*$") :: string
	if typed == "" then
		return "", nil
	end
	if string.find(typed, "%c") ~= nil then
		return nil, "one line, no control characters"
	end
	if #typed > NewFolder.MAX_ROOT then
		return nil, string.format("at most %d characters", NewFolder.MAX_ROOT)
	end
	if not (typed == "~" or string.sub(typed, 1, 2) == "~/" or string.sub(typed, 1, 1) == "/") then
		return nil, "a folder starts with / or ~/"
	end
	local trimmed = string.gsub(typed, "/+$", "")
	if trimmed == "" then
		return nil, "not the top folder /"
	end
	return trimmed, nil
end

-- The setting as `tern.kv` holds it: a valid folder, else nil (none set).
function NewFolder.read_setting(raw: any): string?
	if type(raw) ~= "string" then
		return nil
	end
	local value = NewFolder.parse_root(raw)
	return if value ~= nil and value ~= "" then value else nil
end

-- The folder in effect and where it comes from: the setting, else the first
-- entry of SIMUL_ROOTS (colon-separated, as tools/layers.sh reads it),
-- else the home folder (`~`); without a trailing slash. `source` is
-- "setting", "SIMUL_ROOTS" or "default".
function NewFolder.effective(setting: string?, roots: string?): (string, string)
	local set = NewFolder.read_setting(setting)
	if set ~= nil then
		return set, "setting"
	end
	local first = if roots ~= nil then string.match(roots, "[^:]+") else nil
	if first ~= nil then
		local trimmed = string.gsub(first, "/+$", "")
		if trimmed ~= "" then
			return trimmed, "SIMUL_ROOTS"
		end
	end
	return NewFolder.DEFAULT_ROOT, "default"
end

-- Where a plain name typed in the form goes: NewFolder.effective. `forced`
-- (the fixture's own folder under /tmp) replaces all of it, so a sandbox
-- never makes a folder in a real root.
function NewFolder.root(setting: string?, roots: string?, forced: string?): string
	if forced ~= nil and forced ~= "" then
		local trimmed = string.gsub(forced, "/+$", "")
		return if trimmed == "" then NewFolder.DEFAULT_ROOT else trimmed
	end
	return (NewFolder.effective(setting, roots))
end

-- Fallback roots for repository discovery when no sphere supplies folders:
-- the setting's one folder (`~` expanded), else SIMUL_ROOTS, else home.
function NewFolder.layer_roots(setting: string?, roots: string?, home: string): string
	local set = NewFolder.read_setting(setting)
	if set == nil then
		return if roots ~= nil and roots ~= "" then roots else home
	end
	if set == "~" then
		return home
	elseif string.sub(set, 1, 2) == "~/" then
		return home .. string.sub(set, 2)
	end
	return set
end

-- Whether a typed name is a path (a full path or one under the home folder),
-- which names the folder itself.
function NewFolder.is_path(text: string): boolean
	local first = string.sub(text, 1, 1)
	return first == "/" or first == "~"
end

-- What the name field makes of `text`: the folder and the name to show, or
-- nil for text that names nothing. A plain name goes under `root` as its slug;
-- a path starting with `/` or `~/` is that folder.
function NewFolder.resolve(text: string, root: string): (string?, string?)
	local typed = string.match(text, "^%s*(.-)%s*$") :: string
	if typed == "" then
		return nil, nil
	end
	if NewFolder.is_path(typed) then
		local path = string.gsub(typed, "/+$", "")
		if string.sub(path, 1, 1) == "~" and string.sub(path, 1, 2) ~= "~/" then
			return nil, nil
		end
		local name = string.match(path, "([^/]+)$")
		if name == nil or name == "~" or name == "." or name == ".." then
			return nil, nil
		end
		return path, name
	end
	local name = NewFolder.slug(typed)
	if name == "" then
		return nil, nil
	end
	return root .. "/" .. name, name
end

-- A temp agent's folder as the form shows it; `stamp` is NewFolder.temp_stamp.
function NewFolder.temp(stamp: string): string
	return NewFolder.TEMP .. "/" .. stamp
end

-- The first part of a temp start's folder name: the time as MMDD-HHMMSS, the
-- roster's whole pane id and that roster's count of temp taps. The name is
-- made when temp is tapped and kept in the form; the window half adds a
-- random part when it makes the folder (`temp_argv`), so every start, a retry
-- of the same one too, gets a folder nobody had before.
function NewFolder.temp_stamp(date: string, pane: number, seq: number): string
	return string.format("%s-p%.0f-%.0f", date, pane, seq)
end

-- The stamp of a temp start from the folder the form shows, or nil when it
-- names none (only letters, digits and dashes, at most 64).
function NewFolder.temp_stamp_of(cwd: string): string?
	local stamp = string.match(cwd, "([^/]+)$")
	if stamp == nil or #stamp > 64 or string.match(stamp, "^[%w%-]+$") == nil then
		return nil
	end
	return stamp
end

-- The window half's process that makes a temp start's folder: omp-scratch in
-- this user's own folder (`private` is tools/private-dir.sh: mode 700, of this
-- user, no link, else it fails), then a folder in it that `mktemp -d` makes
-- new (mode 700, the stamp and a random part), checked once more as a folder
-- of this user with mode 700. Prints its full path.
local TEMP_SCRIPT = [[set -u
umask 077
base=$(/bin/sh "$1" omp-scratch) || exit 1
dir=$(mktemp -d "$base/$2.XXXXXX") || { echo "cannot make a folder in $base" >&2; exit 1; }
[ -n "$(find "$dir" -prune -type d -user "$(id -u)" -perm 700)" ] || { echo "$dir is not this user's own folder" >&2; exit 1; }
printf '%s\n' "$dir"]]

function NewFolder.temp_argv(private: string, stamp: string): { string }
	return { "/bin/sh", "-c", TEMP_SCRIPT, "sh", private, stamp }
end

-- The folder the process made: one full path on its line whose name starts
-- with the stamp and a dot, and none of whose parts is `.` or `..` (a part: a
-- TMPDIR such as /tmp/a..b is a plain folder). Returns it, or nil and why. A
-- path that is refused is named, because the process has made that folder.
function NewFolder.temp_result(status: number, timed_out: boolean, stdout: string, stderr: string, stamp: string): (string?, string?)
	if timed_out then
		return nil, "making the temp folder took longer than 5 s"
	end
	local path = string.match(stdout, "^(/[^\n]+)\n?$")
	if status == 0 and path ~= nil then
		for part in string.gmatch(path, "[^/]+") do
			if part == "." or part == ".." then
				return nil, "the temp folder " .. string.sub(path, 1, 160) .. " has a . or .. in its path, so it is not used"
			end
		end
		local name = string.match(path, "([^/]+)$")
		if name ~= nil and string.sub(name, 1, #stamp + 1) == stamp .. "." then
			return path, nil
		end
		return nil, "the temp folder " .. string.sub(path, 1, 160) .. " is not named for this start, so it is not used"
	end
	local words = string.match(stderr, "^%s*(.-)%s*$") :: string
	return nil, if words ~= "" then "temp folder: " .. string.sub(words, 1, 160) else string.format("making the temp folder exited %d", status)
end

-- A sandbox's: the folder new projects go in, and the folders its starts may
-- make (`guard`, below).
NewFolder.FIXTURE_ROOT = "/tmp/simul-fixture-projects"

local function plain(err: any): string
	local text = tostring(err)
	local clean = string.match(text, "^[^:]*:%d+: (.*)$")
	return clean or text
end

-- Window half, a new project's folder (a temp start's is `temp_argv`'s):
-- makes `cwd` (a full path) and its parents, unless it exists and holds
-- something. A folder that holds nothing, or only the `.git` an earlier start
-- of this form left behind when omp did not open, is used as it is: the user
-- named it. Returns true, or false and why.
function NewFolder.prepare(fs: Fs, cwd: string): (boolean, string?)
	if string.sub(cwd, 1, 1) ~= "/" then
		return false, "not a full path: " .. cwd
	end
	local read, found = pcall(fs.exists, cwd)
	if not read then
		return false, "cannot read " .. cwd .. ": " .. plain(found)
	end
	if found == true then
		local listed, names = pcall(fs.list, cwd)
		if not listed then
			return false, cwd .. " exists and is not a folder"
		end
		for _, name in names :: { string } do
			if name ~= ".git" then
				return false, cwd .. " already exists and is not empty"
			end
		end
		return true, nil
	end
	local made, err = pcall(fs.mkdir, cwd)
	if not made then
		return false, "cannot make " .. cwd .. ": " .. plain(err)
	end
	return true, nil
end

-- The process that runs `git init` in `cwd` (a shell, so git comes from the
-- PATH the app has, as the plugin's other git calls do).
function NewFolder.init_argv(cwd: string): { string }
	return { "/bin/sh", "-c", 'exec git -C "$1" init -q', "sh", cwd }
end

-- A sandbox makes folders only under its own roots, links followed. The shell
-- prints the real path of `cwd`, of /tmp and of each root, one line each (an
-- empty line when it has none): the deepest part that exists is resolved (`pwd -P`, a
-- link included, a dangling one refused), the rest is as typed.
local CANON = [[canon() {
  p=$1; rest=
  while [ ! -e "$p" ] && [ ! -L "$p" ] && [ "$p" != / ]; do rest="/${p##*/}$rest"; p=${p%/*}; [ -n "$p" ] || p=/; done
  d=$(cd "$p" 2>/dev/null && pwd -P) || { echo; return; }
  [ "$d" = / ] && d=
  echo "$d$rest"
}
for a in "$@"; do canon "$a"; done]]

-- Trailing slashes go first (`/` stays): the shell keeps a missing part as
-- typed, so `/tmp/root/` would not match a folder under `/tmp/root`.
local function trim_slash(path: string): string
	local trimmed = string.gsub(path, "/+$", "")
	return if trimmed == "" then "/" else trimmed
end

function NewFolder.canon_argv(cwd: string, roots: { string }): { string }
	local argv = { "/bin/sh", "-c", CANON, "sh", trim_slash(cwd), "/tmp" }
	for _, root in roots do
		table.insert(argv, trim_slash(root))
	end
	return argv
end

-- Whether the real path of `cwd` (the first line of the shell's output) lies
-- under the real path of one of the roots (the third line on). A root counts
-- only when its real path lies under the real /tmp (the second line): a root
-- that is itself a link out of /tmp is not trusted. Returns true, or false and
-- why.
function NewFolder.guard_result(status: number, stdout: string, cwd: string): (boolean, string?)
	local refused = "the fixture makes folders under its own roots only: " .. cwd
	if status ~= 0 then
		return false, refused
	end
	local lines = string.split(stdout, "\n")
	local real = lines[1]
	if real == nil or real == "" or string.find(real, "..", 1, true) ~= nil then
		return false, refused
	end
	local tmp = lines[2]
	if tmp == nil or tmp == "" or tmp == "/" then
		return false, refused
	end
	for i = 3, #lines do
		local root = lines[i]
		if root ~= "" and string.sub(root, 1, #tmp + 1) == tmp .. "/" and string.sub(real, 1, #root + 1) == root .. "/" then
			return true, nil
		end
	end
	return false, refused
end

-- What a failed `git init` says: its own words, else its exit code.
function NewFolder.init_failure(status: number, timed_out: boolean, stderr: string): string
	if timed_out then
		return "git init took longer than 15 s"
	end
	local words = string.match(stderr, "^%s*(.-)%s*$") :: string
	if words ~= "" then
		return "git init: " .. string.sub(words, 1, 160)
	end
	return string.format("git init exited %d", status)
end

return NewFolder
