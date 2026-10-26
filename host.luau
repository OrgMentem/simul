--!strict
-- Agent Radar, host half. It runs in the session daemon, so it keeps working
-- whichever windows are open or awake. Two jobs:
--
-- 1. Cache state. It finds the omp transcript of each agent pane, reads the tail
--    of the file for the last request, its measured cache lifetime and any reset
--    since (`cache.observe`), and stores the result in `tern.kv` (`cache`) for the
--    windows, which turn it into a state per agent.
-- 2. The export's watchdog. The window that holds the export lease keeps
--    `attention.json` current. When the lease goes stale and no window is left,
--    this half marks the file stale, so the SketchyBar item hides.
-- 3. omp versions. For each omp pane, `tern process` names the omp process,
--    its command line and the shell it runs in; Tern's managed omp names each
--    build's executable by its version. With the newest omp's own
--    `omp --version`, that goes to `tern.kv` (`versions`): the roster shows an
--    agent that runs an older omp, and a window restarts it from there.
--
-- Which transcript is whose. Tern knows: `tern inspect --json` lists, per pane,
-- the session file an omp agent writes (`omp_session_file`). That is the exact
-- link ("exact"). When Tern names none for an omp agent the window told this half
-- about (`omp` in `tern.kv`), the newest transcript of the pane's directory
-- counts for an agent that is alone in its directory ("cwd"); two agents in one
-- directory that Tern cannot tell apart are "ambiguous", and a window shows that
-- agent's cache as unknown.
--
-- Pane ids. A window names some panes differently from the daemon (see
-- `radar.window_pane`): `tern.pane.list` and `tern inspect` give the daemon's
-- id, the windows report and read by theirs. So this half keys what it stores
-- by the window's id. It also stores the daemon's id of each pane (`ids` in
-- `tern.kv`, with the CLI's path), which a window needs to focus a pane whose id
-- it cut: `tern focus <daemon id>`.
--
-- Cost: one `tern inspect --json` every ten seconds (about 90 ms), one `sh`
-- per two seconds that runs `stat` on each linked transcript and `tail` on the
-- ones that changed, and one `sh` every fifteen seconds that runs
-- `omp --version` and `tern process` per omp pane (about 40 ms each). Nothing
-- here runs in a window.

-- The roster block draws what a window lists, on every platform.
require("./roster")
-- The isolated prototype never starts transcript readers or real backends.
if require("./prototype/fixture").enabled then return end

if tern.runtime.os == "windows" then
	return
end

local cache = require("./cache")
local publish = require("./publish")
local radar = require("./radar")

local TICK_MS = 2000
local INSPECT_MS = 10000
local WATCH_EVERY = 3
-- How many relevant transcript lines are decoded per read, and how many bytes
-- of tail are read: a transcript line can be large, so a tail that holds no
-- complete turn is read again with the next size.
local KEEP = 40
local TAIL_BYTES = { 256 * 1024, 1024 * 1024, 4 * 1024 * 1024 }
local TAIL_TIMEOUT_MS = 4000
-- The most one tail callback spends applying what it read, in milliseconds.
local TAIL_BUDGET_MS = 20
local VERSIONS_MS = 15000
local VERSIONS_TIMEOUT_MS = 10000
local HOME = tern.getenv("HOME") or ""
local OMP_KEY = "omp"
local VERSIONS_KEY = "versions"
-- A window sets this to `os.time()` after a restart, for a fresh look at once.
local VERSIONS_REQUEST_KEY = "versions_request"
-- The daemon's PATH is short: look for the CLI where the app and its link live.
local TERN_PATHS = {
	"/Applications/Tern.app/Contents/MacOS/tern",
	HOME .. "/.local/bin/tern",
	"/opt/homebrew/bin/tern",
	"/usr/local/bin/tern",
	"/usr/bin/tern",
}

-- The tail read. Arguments, per transcript: pane, path, size and mtime last read
-- ("-" when none) and how many bytes of tail to read. Prints, per transcript,
-- "@@ <pane> same" when the size and mtime did not change, "@@ <pane> gone" when
-- it cannot be read, else "@@ <pane> <size> <mtime> <bytes>", then that many
-- bytes of tail and a newline.
local TAIL_SCRIPT = [==[
PATH=/usr/bin:/bin
tmp=$(mktemp) || exit 1
trap 'rm -f "$tmp"' EXIT
os=$(uname)
while [ $# -ge 5 ]; do
  pane=$1; path=$2; seen_size=$3; seen_mtime=$4; bytes=$5; shift 5
  if [ "$os" = Darwin ]; then st=$(stat -f '%z %m' -- "$path" 2>/dev/null); else st=$(stat -c '%s %Y' -- "$path" 2>/dev/null); fi
  if [ -z "$st" ]; then printf '@@ %s gone\n' "$pane"; continue; fi
  size=${st% *}; mtime=${st#* }
  if [ "$size" = "$seen_size" ] && [ "$mtime" = "$seen_mtime" ]; then printf '@@ %s same\n' "$pane"; continue; fi
  tail -c "$bytes" -- "$path" > "$tmp" 2>/dev/null
  n=$(wc -c < "$tmp" | tr -d ' ')
  printf '@@ %s %s %s %s\n' "$pane" "$size" "$mtime" "$n"
  cat "$tmp"; printf '\n'
done
]==]

type Link = {
	-- "exact", "cwd" or "ambiguous".
	via: string,
	path: string?,
	-- Index into TAIL_BYTES.
	level: number,
	-- Size and mtime when the transcript was last read.
	size: string?,
	mtime: string?,
	obs: cache.Obs?,
	-- Epoch seconds when the host last looked at the transcript.
	checked: number?,
	-- The newest omp build stamp in the transcript's tail.
	version: string?,
	-- Epoch seconds when the transcript's newest turn was written.
	written: number?,
}

local links: { [number]: Link } = {}
-- What `tern inspect` said at its last run: pane to session file.
local exact: { [number]: string } = {}
-- The daemon's id of each pane by the window's, as the last tick listed them;
-- the CLI's path; what `ids` in `tern.kv` holds.
local daemon_ids: { [number]: number } = {}
local cli_path: string? = nil
local ids_published = ""
-- The panes the last tick listed, and the omp panes the windows reported then,
-- to notice a new one.
local listed: { [number]: boolean } = {}
local reported = ""
local inspect_at = -math.huge
local inspect_busy = false
local tail_busy = false
local published = ""
local watch_at = 0
local watching = false
local warned: { [string]: boolean } = {}
local channel = publish.channel()
-- The last look at the omp versions: the newest omp, the binary that said so
-- and each omp pane's launch; the panes it asked about, and when.
local versions: radar.Versions = { panes = {} }
local versions_at = -math.huge
local versions_busy = false
local versions_asked = ""
local versions_request = 0
local versions_published = ""
-- What `parked` in `tern.kv` holds, encoded: the omp panes in no tab.
local parked_published = ""

local function warn_once(key: string, ...: any)
	if not warned[key] then
		warned[key] = true
		tern.log.warn("agent-radar host:", ...)
	end
end

-- The Tern CLI: kv `tern`, else the first of TERN_PATHS that exists.
local function tern_cli(): string?
	local configured = tern.kv.get("tern")
	if type(configured) == "string" and configured ~= "" then
		return configured
	end
	for _, path in TERN_PATHS do
		if tern.fs.exists(path) then
			return path
		end
	end
	return nil
end

-- The folder omp keeps sessions in: kv `sessions_dir`, else `~/.omp/agent/sessions`.
local function sessions_dir(): string
	local configured = tern.kv.get("sessions_dir")
	if type(configured) == "string" and configured ~= "" then
		return configured
	end
	return HOME .. "/.omp/agent/sessions"
end

-- The newest transcript by modification time in each folder given: one line
-- "<folder>\t<path>" per folder that holds one. A name's date says when a
-- session began; the file written last is the live one.
local NEWEST_SCRIPT = [==[
PATH=/usr/bin:/bin
for d in "$@"; do
  f=$(ls -t -- "$d"/*.jsonl 2>/dev/null | head -n 1)
  if [ -n "$f" ]; then printf '%s\t%s\n' "$d" "$f"; fi
done
]==]

-- The folder omp names after a working directory, when it exists.
local function folder_of(cwd: string): string?
	local root = sessions_dir()
	for _, slug in cache.slugs(cwd, HOME) do
		local dir = root .. "/" .. slug
		if tern.fs.exists(dir) then
			return dir
		end
	end
	return nil
end

-- The omp panes the windows reported (pane and working directory), from kv.
local function omp_panes(): { { pane: number, cwd: string } }
	local out: { { pane: number, cwd: string } } = {}
	local raw = tern.kv.get(OMP_KEY)
	if type(raw) == "table" then
		for key, cwd in raw do
			local pane = tonumber(key)
			if pane ~= nil and type(cwd) == "string" and cwd ~= "" then
				table.insert(out, { pane = pane, cwd = cwd })
			end
		end
	end
	table.sort(out, function(a, b)
		return a.pane < b.pane
	end)
	return out
end

local relinking = false
local relink_again = false

-- Rebuilds the links from the exact transcripts Tern named and the directory
-- match for the omp panes it did not (the newest transcript of their folder, found
-- by one `ls` spawn). A link whose transcript did not change keeps what was read
-- from it; the old links stand until the new ones are ready.
local function relink()
	if relinking then
		relink_again = true
		return
	end
	local panes = omp_panes()
	local folders: { [string]: string } = {}
	local list: { string } = {}
	local listed_folder: { [string]: boolean } = {}
	for _, row in panes do
		if exact[row.pane] == nil and folders[row.cwd] == nil then
			local dir = folder_of(row.cwd)
			if dir ~= nil then
				folders[row.cwd] = dir
				if not listed_folder[dir] then
					listed_folder[dir] = true
					table.insert(list, dir)
				end
			end
		end
	end
	local function finish(found: { [string]: string })
		relinking = false
		local out: { [number]: Link } = {}
		local function put(pane: number, via: string, path: string?)
			local old = links[pane]
			if old ~= nil and old.via == via and old.path == path then
				out[pane] = old
			else
				out[pane] = { via = via, path = path, level = 1 }
			end
		end
		for pane, path in exact do
			put(pane, "exact", path)
		end
		local function newest(cwd: string): string?
			local dir = folders[cwd]
			return if dir ~= nil then found[dir] else nil
		end
		for pane, match in cache.fallback(panes, exact, newest) do
			put(pane, match.via, match.path)
		end
		links = out
		if relink_again then
			relink_again = false
			relink()
		end
	end
	if #list == 0 then
		finish({})
		return
	end
	relinking = true
	local args: { string } = { "/bin/sh", "-c", NEWEST_SCRIPT, "sh" }
	for _, dir in list do
		table.insert(args, dir)
	end
	local started, err = pcall(function()
		tern.process.run(args, { timeout_ms = TAIL_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			local found: { [string]: string } = {}
			if result.status == 0 then
				for line in string.gmatch(result.stdout, "[^\n]+") do
					local dir, path = string.match(line, "^(.-)\t(.+)$")
					if dir ~= nil and path ~= nil then
						found[dir] = path
					end
				end
			else
				warn_once("newest", "listing transcripts failed", result.status, result.stderr)
			end
			local ok, failure = pcall(finish, found)
			if not ok then
				relinking = false
				warn_once("relink", "cannot link transcripts", tostring(failure))
			end
		end)
	end)
	if not started then
		warn_once("newest-spawn", "cannot run /bin/sh", tostring(err))
		finish({})
	end
end

-- Asks Tern for the transcript of each pane; runs `done(info)` with the decoded
-- answer, or nil when it could not be had.
local function inspect(done: (info: any?) -> ())
	local cli = tern_cli()
	cli_path = cli
	if cli == nil then
		warn_once("cli", "no tern binary found; only directory matches are possible")
		done(nil)
		return
	end
	local started, err = pcall(function()
		tern.process.run({ cli, "inspect", "--json" }, { timeout_ms = INSPECT_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			if result.status ~= 0 then
				warn_once("inspect", "tern inspect failed", result.status, result.stderr)
				done(nil)
				return
			end
			local ok, info = pcall(tern.json.decode, result.stdout)
			if not ok then
				warn_once("inspect-json", "tern inspect gave no JSON")
			end
			done(if ok then info else nil)
		end)
	end)
	if not started then
		warn_once("inspect-spawn", "cannot run", cli, tostring(err))
		done(nil)
	end
end

-- `by_daemon` keyed by the window's id of each pane instead; a pane no window
-- id names for sure is left out.
local function by_window<T>(by_daemon: { [number]: T }): { [number]: T }
	local out: { [number]: T } = {}
	for window, daemon in daemon_ids do
		local value = by_daemon[daemon]
		if value ~= nil then
			out[window] = value
		end
	end
	return out
end

-- Stores the omp panes in no tab (`parked`: by the window's id, with the
-- daemon's id the window needs to bring one back) when they changed.
local function publish_parked(info: any)
	local panes: { [string]: any } = {}
	for window, pane in by_window(radar.parked_panes(info)) do
		panes[tostring(window)] = { daemon = daemon_ids[window], title = pane.title, cwd = pane.cwd, file = pane.file }
	end
	local encoded = tern.json.encode(panes)
	if encoded ~= parked_published then
		parked_published = encoded
		tern.kv.set("parked", { panes = panes })
	end
end

local function run_inspect()
	inspect_busy = true
	inspect(function(info: any?)
		inspect_busy = false
		inspect_at = tern.now()
		exact = if info ~= nil then by_window(cache.sessions(info)) else {}
		local ok, failure = pcall(relink)
		if not ok then
			warn_once("relink", "cannot link transcripts", tostring(failure))
		end
		if info ~= nil then
			local ok_parked, failure_parked = pcall(publish_parked, info)
			if not ok_parked then
				warn_once("parked", "cannot store the parked panes", tostring(failure_parked))
			end
		end
	end)
end

-- Applies one transcript's read to its link. `text` is the tail; `size` and
-- `mtime` are what `stat` said.
local function apply_tail(link: Link, size: string, mtime: string, text: string, now: number)
	local truncated = (tonumber(size) or 0) > #text
	local entries = cache.entries(text, truncated, function(line: string): any
		local ok, value = pcall(tern.json.decode, line)
		return if ok then value else nil
	end, KEEP)
	link.obs = cache.observe(entries)
	link.checked = now
	link.version = cache.runtime_version(entries)
	link.written = cache.written(entries)
	if link.obs == nil and truncated and link.level < #TAIL_BYTES then
		-- Not one complete turn fit in the tail: look again with a longer one.
		link.level += 1
		link.size, link.mtime = nil, nil
	else
		link.size, link.mtime = size, mtime
	end
end

-- Reads the tails of the linked transcripts that changed. The callback applies
-- them for at most TAIL_BUDGET_MS: a hook past 50 ms is cut off and the plugin
-- loaded again, and the first read after a load, when every tail is new, would
-- loop that way. A tail it leaves keeps its old size and time, so the next read
-- (every TICK_MS) brings it again.
local function run_tails(now: number)
	local panes: { number } = {}
	for pane, link in links do
		if link.path ~= nil and (link.via == "exact" or link.via == "cwd") then
			table.insert(panes, pane)
		end
	end
	if #panes == 0 then
		return
	end
	table.sort(panes)
	local args: { string } = { "/bin/sh", "-c", TAIL_SCRIPT, "sh" }
	for _, pane in panes do
		local link = links[pane]
		table.insert(args, tostring(pane))
		table.insert(args, link.path :: string)
		table.insert(args, link.size or "-")
		table.insert(args, link.mtime or "-")
		table.insert(args, tostring(TAIL_BYTES[link.level]))
	end
	tail_busy = true
	local started, err = pcall(function()
		tern.process.run(args, { timeout_ms = TAIL_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			tail_busy = false
			local began = tern.now()
			if result.status ~= 0 then
				warn_once("tail", "transcript read failed", result.status, result.stderr)
				return
			end
			local out = result.stdout
			local at = 1
			while true do
				local header_start = string.find(out, "@@ ", at, true)
				if header_start == nil then
					break
				end
				local newline = string.find(out, "\n", header_start, true)
				if newline == nil then
					break
				end
				local fields = string.split(string.sub(out, header_start + 3, newline - 1), " ")
				local pane = tonumber(fields[1])
				local link = if pane ~= nil then links[pane] else nil
				at = newline + 1
				if #fields >= 4 then
					local count = tonumber(fields[4]) or 0
					local body = string.sub(out, at, at + count - 1)
					at += count + 1
					if link ~= nil and tern.now() - began < TAIL_BUDGET_MS then
						pcall(apply_tail, link, fields[2], fields[3], body, now)
					end
				elseif link ~= nil and fields[2] == "same" then
					link.checked = now
				elseif link ~= nil and fields[2] == "gone" then
					link.obs, link.checked, link.size, link.mtime = nil, now, nil, nil
				end
			end
		end)
	end)
	if not started then
		tail_busy = false
		warn_once("tail-spawn", "cannot run /bin/sh", tostring(err))
	end
end

-- Stores what the windows read: per pane the match, the last request, the
-- measured lifetime, the provider and model, the reset and when it was
-- looked at. Written every tick while any transcript is linked (the windows
-- trust a read only if it is newer than the agent's last state change), and
-- once more when the last one goes.
local function publish_cache(now: number)
	local panes: { [string]: any } = {}
	local count = 0
	for pane, link in links do
		local entry: { [string]: any } = { via = link.via, checked = link.checked, written = link.written }
		local obs = link.obs
		if obs ~= nil then
			entry.at = obs.at
			entry.ttl = obs.ttl
			entry.provider = obs.provider
			entry.model = obs.model
			entry.reset = obs.reset
		end
		panes[tostring(pane)] = entry
		count += 1
	end
	local value = { v = 1, at = now, panes = panes }
	local signature = if count == 0 then "empty" else tern.json.encode(value)
	if signature ~= published and (count > 0 or published ~= "empty") then
		published = signature
		tern.kv.set("cache", value)
	end
end

-- Where Tern keeps its configuration, and so its managed omp: the test
-- Tern's `TERN_CONFIG_DIR`, else the platform's default folder.
local function managed_omp(): { string }
	local out: { string } = {}
	local configured = tern.getenv("TERN_CONFIG_DIR")
	if configured ~= nil and configured ~= "" then
		table.insert(out, configured .. "/omp/bin/omp")
	end
	if tern.runtime.os == "macos" then
		table.insert(out, HOME .. "/Library/Application Support/Tern/omp/bin/omp")
	else
		local xdg = tern.getenv("XDG_CONFIG_HOME")
		table.insert(out, (if xdg ~= nil and xdg ~= "" then xdg else HOME .. "/.config") .. "/tern/omp/bin/omp")
	end
	return out
end

-- The newest omp: kv `omp_bin`, else Tern's managed omp, else the first omp in
-- the usual places. Tern links `omp/bin/omp` to the build it installed last.
local function omp_binary(): string?
	local configured = tern.kv.get("omp_bin")
	if type(configured) == "string" and configured ~= "" then
		return configured
	end
	local candidates = managed_omp()
	for _, path in { HOME .. "/.local/bin/omp", HOME .. "/.bun/bin/omp", "/opt/homebrew/bin/omp", "/usr/local/bin/omp", "/usr/bin/omp" } do
		table.insert(candidates, path)
	end
	for _, path in candidates do
		if tern.fs.exists(path) then
			return path
		end
	end
	return nil
end

-- The version look. Arguments: the Tern CLI, the newest omp ("" when none),
-- then the window's and the daemon's id of each omp pane. Prints
-- "@@ latest <what omp --version printed>", then per pane "@@ <window id> "
-- and `tern process --json` on one line.
local VERSIONS_SCRIPT = [==[
PATH=/usr/bin:/bin
cli=$1; bin=$2; shift 2
if [ -n "$bin" ]; then printf '@@ latest %s\n' "$("$bin" --version 2>/dev/null | head -n 1)"; fi
while [ $# -ge 2 ]; do
  printf '@@ %s ' "$1"
  "$cli" process "$2" --json 2>/dev/null | tr -d '\n'
  printf '\n'
  shift 2
done
]==]

-- The panes to look at: those Tern links to an omp session, and the omp panes
-- the windows reported, by the window's id; only panes with a daemon id.
local function version_panes(): { number }
	local wanted: { [number]: boolean } = {}
	for pane in exact do
		wanted[pane] = true
	end
	for _, row in omp_panes() do
		wanted[row.pane] = true
	end
	local out: { number } = {}
	for pane in wanted do
		if daemon_ids[pane] ~= nil then
			table.insert(out, pane)
		end
	end
	table.sort(out)
	return out
end

-- Stores what the version look found (`versions`) when it changed.
local function publish_versions(now: number)
	local panes: { [string]: any } = {}
	for pane, launch in versions.panes do
		panes[tostring(pane)] = {
			pid = launch.pid,
			version = launch.version,
			via = launch.via,
			argv = launch.argv,
			cwd = launch.cwd,
			shell = launch.shell,
			shell_cwd = launch.shell_cwd,
			file = launch.file,
		}
	end
	local value = { v = 1, latest = versions.latest, bin = versions.bin, panes = panes }
	local signature = tern.json.encode(value)
	if signature ~= versions_published then
		versions_published = signature
		value.at = now
		tern.kv.set(VERSIONS_KEY, value)
	end
end

-- Looks at the newest omp and at each omp pane's process: one `sh` spawn.
local function run_versions(panes: { number })
	local cli = tern_cli()
	if cli == nil then
		return
	end
	local bin = omp_binary()
	local args: { string } = { "/bin/sh", "-c", VERSIONS_SCRIPT, "sh", cli, bin or "" }
	for _, pane in panes do
		table.insert(args, tostring(pane))
		table.insert(args, tostring(daemon_ids[pane]))
	end
	versions_busy = true
	local started, err = pcall(function()
		tern.process.run(args, { timeout_ms = VERSIONS_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			versions_busy = false
			versions_at = tern.now()
			if result.status ~= 0 then
				warn_once("versions", "version look failed", result.status, result.stderr)
				return
			end
			local found: radar.Versions = { bin = bin, panes = {} }
			for line in string.gmatch(result.stdout, "[^\n]+") do
				local key, rest = string.match(line, "^@@ (%S+) ?(.*)$")
				if key == "latest" then
					found.latest = radar.version_line(rest)
				elseif key ~= nil and rest ~= nil and rest ~= "" then
					local pane = tonumber(key)
					local ok, info = pcall(tern.json.decode, rest)
					if pane ~= nil and ok then
						local link = links[pane]
						local launch = radar.launch(info, exact[pane], if link ~= nil then link.version else nil)
						if launch ~= nil then
							found.panes[pane] = launch
						end
					end
				end
			end
			versions = found
			local ok, failure = pcall(publish_versions, os.time())
			if not ok then
				warn_once("versions-publish", "cannot store versions", tostring(failure))
			end
		end)
	end)
	if not started then
		versions_busy = false
		versions_at = tern.now()
		warn_once("versions-spawn", "cannot run /bin/sh", tostring(err))
	end
end

-- Looks at the versions every VERSIONS_MS, when the omp panes change, and when
-- a window asks after a restart.
local function check_versions()
	if versions_busy then
		return
	end
	local panes = version_panes()
	local asked = tern.json.encode(panes)
	local request = tern.kv.get(VERSIONS_REQUEST_KEY)
	local requested = type(request) == "number" and request > versions_request
	if requested then
		versions_request = request :: number
	end
	if asked ~= versions_asked or requested or tern.now() - versions_at >= VERSIONS_MS then
		versions_asked = asked
		run_versions(panes)
	end
end

-- Stores the daemon's id of each pane by the window's (`ids`: `panes`, and the
-- CLI's path as `cli`) when either changed. A window focuses a pane whose id it
-- cut through the CLI, with the daemon's id.
local function publish_ids()
	local windows: { number } = {}
	for window in daemon_ids do
		table.insert(windows, window)
	end
	table.sort(windows)
	local panes: { [string]: number } = {}
	local parts: { string } = { cli_path or "" }
	for _, window in windows do
		local daemon = daemon_ids[window]
		panes[tostring(window)] = daemon
		table.insert(parts, tostring(window) .. "=" .. tostring(daemon))
	end
	local signature = table.concat(parts, " ")
	if signature ~= ids_published then
		ids_published = signature
		tern.kv.set("ids", { cli = if cli_path ~= nil then cli_path else tern.json.null, panes = panes })
	end
end

-- Whether a decoded `tern inspect` answer lists a window.
local function has_window(info: any): boolean
	if type(info) ~= "table" or type(info.clients) ~= "table" then
		return false
	end
	for _, client in info.clients do
		if type(client) == "table" and client.kind == "window" then
			return true
		end
	end
	return false
end

-- Marks `attention.json` stale when the window that wrote it is gone: its lease
-- is stale and no window is attached. A window that is merely asleep (Tern runs
-- a hidden window's timers only when something wakes it) still counts.
local function watch_export(now: number)
	if watching then
		return
	end
	local lease = radar.lease(tern.kv.get("export_lease"))
	if lease == nil or not radar.lease_stale(lease, now) then
		return
	end
	local current = publish.read(lease.dir)
	if type(current) ~= "table" or current.live ~= true then
		tern.kv.set("export_lease", nil)
		return
	end
	watching = true
	inspect(function(info: any?)
		watching = false
		-- No answer is no proof: leave the file as it is.
		if info == nil or has_window(info) then
			return
		end
		local stamp = os.time()
		local held = radar.lease(tern.kv.get("export_lease"))
		if held ~= nil and not radar.lease_stale(held, stamp) then
			return
		end
		channel.send(lease.dir, radar.attention_file({}, false, stamp))
		tern.kv.set("export_lease", nil)
	end)
end

local function step()
	local now = os.time()
	local ids: { number } = {}
	for _, info in tern.pane.list() do
		table.insert(ids, info.pane)
	end
	daemon_ids = radar.daemon_panes(ids)
	local seen: { [number]: boolean } = {}
	local fresh = false
	for pane in daemon_ids do
		seen[pane] = true
		if not listed[pane] then
			fresh = true
		end
	end
	listed = seen
	-- A new omp pane the windows reported counts as fresh, too.
	local panes = omp_panes()
	local key = tern.json.encode(panes)
	if key ~= reported then
		reported = key
		fresh = true
		local ok, failure = pcall(relink)
		if not ok then
			warn_once("relink", "cannot link transcripts", tostring(failure))
		end
	end
	for pane in links do
		if not seen[pane] then
			links[pane] = nil
		end
	end
	if not inspect_busy and (fresh or tern.now() - inspect_at >= INSPECT_MS) then
		run_inspect()
	end
	if not tail_busy then
		run_tails(now)
	end
	publish_cache(now)
	publish_ids()
	if now - watch_at >= WATCH_EVERY then
		watch_at = now
		watch_export(now)
	end
	check_versions()
end

local function tick()
	-- Armed first, so an error below never stops the loop.
	tern.timer(TICK_MS, tick)
	local ok, err = pcall(step)
	if not ok then
		warn_once("step", "tick failed", tostring(err))
	end
end

tern.timer(0, tick)
