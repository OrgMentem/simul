--!strict
-- The update check and Update (0.338.0, design "option C"). Tern has no
-- update command, so Simul asks the public repository for its version tags
-- at most once a day (Settings › Alerts › Check for updates, on by default)
-- or when you ask, and Update runs the documented steps for this install
-- kind. Automatic updates (minor and patch versions, never a new major) are
-- opt-in.
--
-- tools/update.sh does the Git and Tern work: `check` names the install kind
-- and lists the tags with one anonymous `git ls-remote`; `run` fetches, checks
-- the plugin ID and version, fast-forwards and, for a copy, runs `tern plugin
-- install --force`. That install reloads the plugin: the process runs on, and
-- it writes its progress to `<data>/update-run.txt`, which the new VM reads.
--
-- The last check lives in kv `update_v1` (Kv.shared: every block VM may write
-- it): `{ at, dir, kind, reason, source, current, latest, answer }`. `latest` stays
-- from an earlier check when the remote gives no answer.
--
-- A copy Tern installed also runs tools/spheres-links.sh once per version: the
-- script that runs an update is the old version's, so a link move that a version
-- adds would otherwise wait for the next update. kv `update_links_v1` is
-- `{ version, retry_at }`; no `retry_at` means the links are done.
local Auto = require("./update_auto")
local Kv = require("./kv")
local Model = require("./model")
local Notes = require("./update_notes")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Update = {}
Update.KEY = "update_v1"
local SKIP_KEY = "update_skip_v1"
local NOTES_KEY = "update_notes_v1"
local NOTES_RETRY_S = 6 * 3600
local LINKS_KEY = "update_links_v1"
Update.CLAIM_KEY = "update_claim_v1" -- a VM's daily check in flight (epoch s)
Update.CLAIM_S = 60
Update.DAY_S = 86400
Update.STALE_S = 600 -- a run file still `running` after this long has stopped
Update.CLEAR_RETRY_S = 600 -- between automatic attempts to clear one run
Update.CLEAR_LOCKED_S = 10 -- the same while another process holds the lock
Update.CHECK_MS = 30000
Update.RUN_MS = 300000
Update.RUN_FILE = "update-run.txt"
Update.NOTES = "https://github.com/OrgMentem/simul/releases/tag/v"
Update.GUIDE = "https://github.com/OrgMentem/simul/blob/main/docs/install.md#update-or-remove-simul"

export type Record = { at: number, dir: string?, kind: string, reason: string?, source: string?, current: string?, latest: string?, answer: string? }
export type Run = { id: string?, state: string, step: string, version: string?, feed: boolean, automatic: boolean?, message: string, at: number }
type NotesRecord = { version: string, current: string?, lines: { string }?, claim_at: number?, retry_at: number? }
export type View = {
	phase: string, -- off, none, unknown, checking, current, available, noanswer, running, done, failed
	current: string?, latest: string?, kind: string?, step: string?, message: string?, feed: boolean, checked: number?,
	reason: string?, release_managed: boolean?, skipped: boolean?,
	notes: { string }?,
}

-- `major.minor.patch` as numbers, or nil.
function Update.parse_version(text: string?): { number }?
	if type(text) ~= "string" then return nil end
	local a, b, c = string.match(text, "^(%d+)%.(%d+)%.(%d+)$")
	if a == nil then return nil end
	return { tonumber(a) :: number, tonumber(b) :: number, tonumber(c) :: number }
end

-- Whether version `a` is above version `b`; false when either does not parse.
function Update.newer(a: string?, b: string?): boolean
	local x, y = Update.parse_version(a), Update.parse_version(b)
	if x == nil or y == nil then return false end
	for i = 1, 3 do
		if x[i] ~= y[i] then return x[i] > y[i] end
	end
	return false
end

-- The highest `v<version>` tag of the list, without its `v`.
function Update.latest(tags: { string }): string?
	local best: string? = nil
	for _, tag in tags do
		local version = string.match(tag, "^v(.+)$")
		if version ~= nil and Update.parse_version(version) ~= nil and (best == nil or Update.newer(version, best)) then
			best = version
		end
	end
	return best
end

-- `key=value` lines; `tag` lines collect in `tags`.
function Update.parse_lines(text: string): ({ [string]: string }, { string })
	local fields: { [string]: string } = {}
	local tags: { string } = {}
	for line in string.gmatch(text, "[^\n]+") do
		local key, value = string.match(line, "^(%a+)=(.*)$")
		if key == "tag" then
			table.insert(tags, value :: string)
		elseif key ~= nil then
			fields[key] = value :: string
		end
	end
	return fields, tags
end

-- The run file, or nil when it does not parse.
function Update.parse_run(text: string): Run?
	local f = Update.parse_lines(text)
	local state = f.state
	if state ~= "running" and state ~= "done" and state ~= "failed" then return nil end
	local id = f.id
	if id == nil or id == "" then return nil end
	return { id = id, state = state, step = f.step or "", version = f.version, feed = f.feed == "1",
		automatic = f.auto == "1", message = f.message or "", at = tonumber(f.at) or 0 }
end

-- This VM's state: the check or run it started, the run file it read.
local S: {
	checking: boolean, asked: boolean, run_after_check: boolean, retry_record: Record?,
	run: Run?, current: string?, current_read: boolean, release_managed: boolean?, dirty: boolean, seen: string?,
	clearing: boolean, clear_try: { id: string, at: number, wait: number }?, completion: string?, stopped_id: string?, auto_declined: string?, notes_seen: { string }?,
} = {
	checking = false, asked = false, run_after_check = false, current_read = false, dirty = false,
	clearing = false,
}

-- For tests: forget this VM's state.
function Update.reset()
	S.checking, S.asked, S.run, S.current, S.current_read, S.dirty, S.seen = false, false, nil, nil, false, false, nil
	S.run_after_check, S.retry_record, S.release_managed = false, nil, nil
	S.clearing, S.clear_try, S.completion, S.stopped_id, S.auto_declined, S.notes_seen = false, nil, nil, nil, nil, nil
end

function Update.record(api: any): Record?
	local ok, raw = pcall(api.kv.get, Update.KEY)
	if not ok or type(raw) ~= "table" or type(raw.at) ~= "number" or type(raw.kind) ~= "string" then return nil end
	return raw :: any
end

-- A tools/tern-release folder on the Mac that holds its source: that Mac
-- releases with tern-release. A copy of one on another Mac, whose source
-- folder is not there, updates from the public release like any copy.
local function release_managed(api: any): boolean
	if S.release_managed == nil then
		local ok, text = pcall(api.fs.read, api.plugin.dir .. "/.tern-release.json", 65536)
		local source = if ok and type(text) == "string" then string.match(text, '"source"%s*:%s*"([^"]+)"') else nil
		local found, exists = false, false
		if source ~= nil then found, exists = pcall(api.fs.exists, source) end
		S.release_managed = found and exists == true
	end
	return S.release_managed == true
end

local function skipped_version(api: any): string?
	local ok, version = pcall(api.kv.get, SKIP_KEY)
	return if ok and type(version) == "string" then version else nil
end

local function notes_record(api: any, version: string, current: string?): NotesRecord?
	local ok, raw = pcall(api.kv.get, NOTES_KEY)
	if not ok or type(raw) ~= "table" or raw.version ~= version then return nil end
	-- A summary omits changes already present in the running version.
	return if raw.lines == nil or raw.current == current then raw else nil
end

local function auto_attempted(api: any, version: string): boolean
	if S.auto_declined == version then return true end
	local ok, text = pcall(api.fs.read, api.plugin.data .. "/update-auto", 65536)
	if not ok or type(text) ~= "string" then return false end
	for attempted in text:gmatch("[^\n]+") do
		if attempted == version then return true end
	end
	return false
end

-- The running version, from this copy's plugin.toml (read once per VM).
function Update.current(api: any): string?
	if not S.current_read then
		S.current_read = true
		local ok, text = pcall(api.fs.read, api.plugin.dir .. "/plugin.toml", 65536)
		if ok and type(text) == "string" then
			S.current = string.match(text, '\nversion = "([^"\n]+)"')
		end
	end
	return S.current
end

-- The Tern command: the host's published path (kv `cli`), else the same
-- lookup the host makes (lib/inspect.luau).
local function cli_path(api: any): string?
	local ok, raw = pcall(api.kv.get, "cli")
	if ok and type(raw) == "table" and type(raw.path) == "string" and raw.path ~= "" then return raw.path end
	local found, cli = pcall(require("./inspect").cli, api)
	return if found then cli else nil
end

-- Pass test overrides when set. A run explicitly sets its own update mode.
-- The quoted names let tern-sandbox forward the variables.
local function env(api: any, automatic: boolean?): { [string]: string }?
	local out: { [string]: string } = {}
	if automatic ~= nil then out.SIMUL_UPDATE_AUTO = if automatic then "1" else "0" end
	for _, name in { "SIMUL_UPDATE_REMOTE", "SIMUL_RELEASE_DIR", "SIMUL_UPDATE_NOTES_URL" } do
		local ok, value = pcall(api.getenv, name)
		if ok and type(value) == "string" and value ~= "" then
			out[name] = value
		end
	end
	return if next(out) ~= nil then out else nil
end

local function fetch_notes(api: any, latest: string, current: string, now: number, notes: NotesRecord?)
	if notes ~= nil then
		local claim, retry = notes.claim_at, notes.retry_at
		if (claim ~= nil and now >= claim and now - claim < Update.CLAIM_S) or (retry ~= nil and now < retry) then return end
	end
	if not pcall(Kv.shared, api, NOTES_KEY, { version = latest, claim_at = now }) then return end
	local stamp_key = Kv.stamp_key(NOTES_KEY)
	local stamped, stamp = pcall(api.kv.get, stamp_key)
	if not stamped then return end
	local dir, started_at = api.plugin.dir, os.time()
	local function finish(result: any)
		local record = Update.record(api)
		local cached = notes_record(api, latest, current)
		local ok, owner = pcall(api.kv.get, stamp_key)
		-- A late answer must not replace a new version or a renewed claim.
		if record == nil or record.dir ~= dir or record.latest ~= latest or cached == nil
			or cached.claim_at ~= now or not ok or not Kv.equal(stamp, owner) then return end
		if result ~= nil and result.status == 0 and type(result.stdout) == "string" then
			pcall(Kv.shared, api, NOTES_KEY, { version = latest, current = current, lines = Notes.summary(result.stdout, current, latest, 3) })
		else
			local retry_at = now + math.max(0, os.time() - started_at) + NOTES_RETRY_S
			pcall(Kv.shared, api, NOTES_KEY, { version = latest, retry_at = retry_at })
		end
	end
	local started = pcall(api.process.run, { "/bin/sh", dir .. "/tools/update.sh", "notes", latest, current },
		{ timeout_ms = 15000, env = env(api) }, finish)
	if not started then finish(nil) end
end

local function run_file(api: any): string
	return api.plugin.data .. "/" .. Update.RUN_FILE
end

local function read_run(api: any): Run?
	local ok, text = pcall(api.fs.read, run_file(api), 4096)
	return if ok and type(text) == "string" then Update.parse_run(text) else nil
end

-- The script compares the ID and removes the run and its feed under the lock.
local function clear_run(api: any, run: Run, cleared: () -> ())
	if S.clearing then return end
	if run.id == nil then
		-- Only this VM holds it. A file that appeared since is another run,
		-- which the next poll shows.
		if read_run(api) == nil then
			-- The script may not have claimed the version in `update-auto`:
			-- it still does not start again by itself.
			if run.automatic then S.auto_declined = run.version end
			S.run, S.dirty = nil, true
			cleared()
		end
		return
	end
	S.clearing = true
	local started = pcall(api.process.run, { "/bin/sh", api.plugin.dir .. "/tools/update.sh", "clear", api.plugin.data, run.id },
		{ timeout_ms = 5000 }, function(result: any)
			S.clearing, S.dirty = false, true
			if result.status == 0 then cleared() end
		end)
	if not started then S.clearing = false end
end

-- The clear nobody clicked for. One that fails (a read-only data folder) would
-- otherwise start again each second.
local function auto_clear(api: any, run: Run, now: number, cleared: () -> ())
	local last = S.clear_try
	if last ~= nil and last.id == run.id and now >= last.at and now - last.at < last.wait then return end
	-- A held lock is a run that finishes or another window's clear: it passes
	-- by itself, so it costs a short wait only.
	local asked, locked = pcall(api.fs.exists, api.plugin.data .. "/update.lock")
	local id = run.id
	S.clear_try = if id ~= nil then { id = id, at = now, wait = if asked and locked then Update.CLEAR_LOCKED_S else Update.CLEAR_RETRY_S } else nil
	clear_run(api, run, cleared)
end

local function mark_stopped(run: Run)
	run.state, run.message = "failed", "The update stopped before it finished"
end

-- Reads the run file on every call: the other VM's run, or this VM's after
-- a reload, shows here too.
local function poll_run(api: any, now: number): boolean
	local before = S.run
	local run = read_run(api)
	if run ~= nil and run.state == "running" and (run.id == S.stopped_id or now - run.at > Update.STALE_S) then
		mark_stopped(run)
	end
	if run == nil and before ~= nil and before.id == nil then
		-- A new run has not written a file, or failed before writing one.
		return false
	end
	S.run = run
	local a, b = before, run
	return (a == nil) ~= (b == nil) or (a ~= nil and b ~= nil and (a.id ~= b.id or a.state ~= b.state or a.step ~= b.step or a.message ~= b.message))
end

local function start_check(api: any, now: number, asked: boolean)
	S.checking, S.asked, S.dirty = true, false, true
	local retry = asked and S.run_after_check
	S.run_after_check = false
	local dir = api.plugin.dir
	local before = Update.record(api)
	if before ~= nil and before.dir ~= dir then before = nil end
	if not asked then
		-- A short claim, so the other VM does not ask too; it lapses if this
		-- VM goes before its answer.
		pcall(Kv.shared, api, Update.CLAIM_KEY, now)
	end
	local argv = { "/bin/sh", dir .. "/tools/update.sh", "check", dir, cli_path(api) or "", api.plugin.data }
	local function finish(stdout: string)
		S.checking, S.dirty = false, true
		local fields, tags = Update.parse_lines(stdout)
		local kind = fields.kind or (if before ~= nil then before.kind else "unknown")
		local answer = fields.answer
		local latest = if answer == "yes" then Update.latest(tags) elseif before ~= nil then before.latest else nil
		local source = fields.source or (if fields.kind == nil and before ~= nil then before.source else nil)
		local reason = fields.reason or (if fields.kind == nil and before ~= nil then before.reason else nil)
		local record = { at = now, dir = dir, kind = kind, reason = reason, source = source, current = fields.current, latest = latest, answer = answer }
		pcall(Kv.shared, api, Update.KEY, record)
		if retry and answer == "yes" then S.retry_record = record end
	end
	local started = pcall(require("./deadline").run, api, argv, { timeout_ms = Update.CHECK_MS, env = env(api) }, function(result: any)
		finish(if type(result.stdout) == "string" then result.stdout else "")
	end)
	if not started then finish("") end
end

-- What a redraw depends on in the stored check.
local function signature(record: Record?, skipped: string?): string?
	if record == nil then return nil end
	return table.concat({ tostring(record.at), record.kind, tostring(record.reason), tostring(record.latest), tostring(record.answer), tostring(record.dir), tostring(skipped) }, "|")
end

local function view_of(api: any, enabled: boolean, record: Record?): View
	local current = Update.current(api)
	local run = S.run
	local out: View = { phase = "unknown", current = current, feed = false }
	local same_copy = record ~= nil and record.dir == api.plugin.dir
	if same_copy and record ~= nil then
		out.kind, out.reason, out.latest, out.checked = record.kind, record.reason, record.latest, record.at
	end
	local ios = api.runtime.os == "ios"
	out.release_managed = not ios and release_managed(api)
	if ios or out.release_managed then
		out.phase = "none"
		if ios then out.reason = "ios" end
	elseif run ~= nil then
		out.phase, out.step, out.message, out.feed = run.state, run.step, run.message, run.feed
		out.latest = run.version or out.latest
	elseif S.checking then
		out.phase = "checking"
	elseif out.kind == "none" then
		out.phase = "none"
	elseif out.kind ~= nil and Update.newer(out.latest, current) then
		out.phase = "available"
	elseif out.kind ~= nil and record ~= nil and record.answer ~= "yes" then
		out.phase = "noanswer"
	elseif out.kind ~= nil then
		out.phase = "current"
	elseif not enabled then
		out.phase = "off"
	end
	return out
end

-- What the settings row and the notice show. The notice does not need the notes.
function Update.view(api: any, enabled: boolean, include_notes: boolean?): View
	local out = view_of(api, enabled, Update.record(api))
	if out.phase == "available" and out.latest ~= nil then
		out.skipped = out.latest == skipped_version(api)
		if include_notes ~= false and not out.skipped then
			local notes = notes_record(api, out.latest, out.current)
			out.notes = if notes ~= nil then notes.lines else nil
		end
	end
	return out
end

-- A copy that updates by hand: one installed from a Git URL, or one whose
-- release folder is missing or holds another version (tools/update.sh
-- `check`). Its Update installs from the release folder as an install does,
-- and Copy gives the same run as a shell command, to run it yourself.
local function by_hand(kind: string?): boolean
	return kind == "manual" or kind == "url"
end

-- Whether the kind can update from Simul (automatic updates: pull and
-- install only, lib/update_auto.luau).
function Update.can_run(kind: string?): boolean
	return kind == "pull" or kind == "install" or by_hand(kind)
end

-- The release folder a copy by hand installs from: the one tools/update.sh
-- checks (SIMUL_RELEASE_DIR, default ~/.local/share/simul-release), which
-- the run makes at the new tag when it is missing.
local function release_dir(api: any): string?
	local ok, dir = pcall(api.getenv, "SIMUL_RELEASE_DIR")
	if ok and type(dir) == "string" and dir ~= "" then return dir end
	local found, home = pcall(api.getenv, "HOME")
	return if found and type(home) == "string" and home ~= "" then home .. "/.local/share/simul-release" else nil
end

-- Moves Spheres' links into this version's copy. Every VM may tick at once:
-- the claim keeps it to one, and the script itself is safe in parallel.
local function move_links(api: any, record: Record?, now: number)
	if record == nil or record.dir ~= api.plugin.dir or not (record.kind == "install" or by_hand(record.kind))
		or release_managed(api) then return end
	local version = Update.current(api)
	if version == nil then return end
	local ok, last = pcall(api.kv.get, LINKS_KEY)
	if ok and type(last) == "table" and last.version == version then
		local retry_at = last.retry_at
		-- A time over a day ahead is from a clock that was wrong.
		if retry_at == nil or (now < retry_at and retry_at - now <= Update.DAY_S) then return end
	end
	if not pcall(Kv.shared, api, LINKS_KEY, { version = version, retry_at = now + Update.CLAIM_S }) then return end
	local function finish(result: any)
		if result.status == 0 then
			pcall(Kv.shared, api, LINKS_KEY, { version = version })
			return
		end
		pcall(Kv.shared, api, LINKS_KEY, { version = version, retry_at = now + Update.DAY_S })
		pcall(api.log.warn, "simul: cannot move a Spheres link", tostring(result.status), string.sub(result.stderr or "", 1, 200))
	end
	local dir = api.plugin.dir
	local started, err = pcall(api.process.run, { "/bin/sh", dir .. "/tools/spheres-links.sh", dir }, { timeout_ms = 30000 }, finish)
	if not started then finish({ status = -1, stderr = tostring(err) }) end
end

-- Starts Update for the version the last check found.
local function start_run(api: any, now: number, record: Record?, automatic: boolean, expected: string?): boolean
	if record == nil or record.dir ~= api.plugin.dir or not Update.can_run(record.kind)
		or S.checking or S.clearing or api.runtime.os == "ios" or release_managed(api) then return false end
	-- A copy by hand runs as an install from the release folder, and never
	-- by itself.
	local kind, source = record.kind, record.source
	if by_hand(kind) then
		if automatic then return false end
		kind, source = "install", release_dir(api)
	end
	if source == nil then return false end
	if S.run ~= nil and S.run.state == "running" then return false end
	local version, current = record.latest, Update.current(api)
	if version == nil or not Update.newer(version, current) then return false end
	if automatic and (not Auto.is_minor(version, current) or (expected ~= nil and version ~= expected)
		or version == skipped_version(api) or auto_attempted(api, version)) then return false end
	local cli = cli_path(api)
	if cli == nil then
		S.run = { state = "failed", step = "start", version = version, feed = false, automatic = automatic, message = "Simul cannot find the Tern command", at = now }
		return true
	end
	local dir = api.plugin.dir
	S.run = { state = "running", step = "fetch", version = version, feed = false, message = "", at = now }
	local argv = { "/bin/sh", dir .. "/tools/update.sh", "run", kind, source, api.plugin.data, cli, version }
	local started, err = pcall(api.process.run, argv, { timeout_ms = Update.RUN_MS, env = env(api, automatic) }, function(result: any)
		S.dirty = true
		local run = read_run(api)
		-- A held lock, a duplicate or a busy roster is not an update failure.
		if result.status == 3 or result.status == 4 or result.status == 5 then
			if result.status == 4 then S.auto_declined = version end
			S.run = run
			return
		end
		local fields = if type(result.stdout) == "string" then Update.parse_lines(result.stdout) else nil
		if run ~= nil and run.state == "running" and result.status ~= 0 and fields ~= nil then
			if run.id == fields.id then
				S.stopped_id = run.id
				mark_stopped(run)
			end
		end
		-- Another VM can clear the file before this process reports its exit.
		S.run = if run ~= nil or result.status == 0 or (fields ~= nil and fields.id ~= nil) then run
			else { state = "failed", step = "start", version = version, feed = false, automatic = automatic, message = "The update did not start", at = now }
	end)
	if not started then
		S.run = { state = "failed", step = "start", version = version, feed = false, automatic = automatic, message = "The update did not start: " .. tostring(err), at = now }
	end
	return true
end

-- A `none` answer can pass (a release clone on another branch, a `git` that
-- failed), so it is checked again like any other; such a check asks no remote.
local function can_check(api: any): boolean
	return api.runtime.os ~= "ios" and not release_managed(api)
end

-- Returns a redraw, a completion notice, and the version to install after
-- the roster saves its state. The roster passes that version to update-auto.
function Update.tick(api: any, now: number, enabled: boolean, auto: boolean?, busy: boolean?): (boolean, string?, string?)
	if api.runtime.os == "ios" then return false, nil, nil end
	local changed = poll_run(api, now)
	local run = S.run
	if run ~= nil and run.state == "done" and not run.feed then
		auto_clear(api, run, now, function()
			S.completion = "Updated to Simul " .. tostring(run.version) .. (if run.automatic then " automatically" else "")
				.. (if run.message ~= "" then "; " .. run.message else "")
		end)
	elseif run ~= nil and run.state == "failed" and run.automatic and enabled and auto == true
		and (now - run.at >= Update.DAY_S or now < run.at) then
		-- Nobody dismissed it for a day (or the clock was ahead when it ran):
		-- clear it so the daily check goes on. This version still does not
		-- install itself again.
		auto_clear(api, run, now, function() end)
	end
	local completion = S.completion
	S.completion = nil
	local record = Update.record(api)
	move_links(api, record, now)
	local retry = S.retry_record
	S.retry_record = nil
	if retry ~= nil and S.run == nil then
		changed = start_run(api, now, retry, false) or changed
	end
	if not S.checking and S.run == nil and can_check(api) then
		local due = enabled and (record == nil or record.dir ~= api.plugin.dir or now - record.at >= Update.DAY_S or now < record.at)
		if due and not S.asked then
			local ok, claim = pcall(api.kv.get, Update.CLAIM_KEY)
			due = not (ok and type(claim) == "number" and now >= claim and now - claim < Update.CLAIM_S)
		end
		if S.asked or due then
			start_check(api, now, S.asked)
			record = Update.record(api)
		end
	end
	local skipped = skipped_version(api)
	local seen = signature(record, skipped)
	if seen ~= S.seen then
		S.seen = seen
		changed = true
	end
	local view = view_of(api, enabled, record)
	local latest, current = view.latest, view.current
	local lines: { string }? = nil
	local auto_version: string? = nil
	if view.phase == "available" and latest ~= nil and current ~= nil and latest ~= skipped then
		local notes = notes_record(api, latest, current)
		lines = if notes ~= nil then notes.lines else nil
		if enabled and lines == nil then fetch_notes(api, latest, current, now, notes) end
		if record ~= nil and record.source ~= nil then
			if Auto.due({ phase = view.phase, kind = view.kind, current = current, latest = latest, skipped = skipped }, {
				enabled = enabled, auto = auto == true, busy = busy == true,
			}) and not auto_attempted(api, latest) then
				auto_version = latest
			end
		end
	end
	if not Kv.equal(S.notes_seen, lines) then
		S.notes_seen = lines
		changed = true
	end
	changed = changed or S.dirty
	S.dirty = false
	return changed, completion, auto_version
end

-- The run that Update starts for a copy by hand, for any shell: the script's
-- checks of the release folder and its rollback apply to it too.
local function manual_command(api: any, view: View): string?
	local source, version = release_dir(api), view.latest
	if not by_hand(view.kind) or source == nil or version == nil then return nil end
	local quote = require("./move_panes").shell_quote
	-- The terminal can belong to another instance. Clear its overrides even
	-- when this window uses Tern's defaults.
	local words = { "/usr/bin/env", "-u", "TERN_CONFIG_DIR", "-u", "TERN_DAEMON_SOCKET" }
	local function path(name: string): string?
		local value = api.getenv(name)
		return if value ~= "" then value else nil
	end
	local config, socket = path("TERN_CONFIG_DIR"), path("TERN_DAEMON_SOCKET")
	if api.runtime.os == "linux" then
		-- Pin Tern's paths, not the terminal's XDG settings for other tools.
		if not config then
			local root = path("XDG_CONFIG_HOME")
			if not root then
				local home = path("HOME")
				if not home then return nil end
				root = home .. "/.config"
			end
			config = root .. "/tern"
		end
		if not socket then
			local runtime = path("XDG_RUNTIME_DIR")
			socket = (if runtime then runtime .. "/tern" else config) .. "/daemon.sock"
		end
	end
	if config then table.insert(words, "TERN_CONFIG_DIR=" .. config) end
	if socket then table.insert(words, "TERN_DAEMON_SOCKET=" .. socket) end
	for _, word in { "/bin/sh", api.plugin.dir .. "/tools/update.sh", "run", "install", source, api.plugin.data, cli_path(api) or "tern", version } do
		table.insert(words, word)
	end
	for i, word in words do words[i] = quote(word) end
	return table.concat(words, " ")
end

local function offers_retry(step: string?): boolean
	return step ~= "start" and step ~= "pull"
end

-- Returns whether it handled `act`, a link to open, and text to copy.
function Update.act(api: any, act: string, now: number, auto_version: string?): (boolean, string?, string?)
	if act == "update-check" then
		if not S.checking and S.run == nil and can_check(api) then start_check(api, now, true) end
		return true, nil, nil
	elseif act == "update-run" or act == "update-auto" then
		start_run(api, now, Update.record(api), act == "update-auto", auto_version)
		return true, nil, nil
	elseif act == "update-ok" or act == "update-retry" then
		local run = S.run
		if run == nil or run.state == "running" then return true, nil, nil end
		local failed = run.state == "failed"
		local retry = act == "update-retry"
		if retry and (not failed or not offers_retry(run.step)) then return true, nil, nil end
		clear_run(api, run, function()
			if S.run == nil or S.run.id == run.id then
				S.run = nil
				if failed then S.asked, S.run_after_check = true, retry end
			end
		end)
		return true, nil, nil
	elseif act == "update-skip" then
		local view = Update.view(api, false, false)
		if view.phase == "available" and view.latest ~= nil and not view.skipped then
			pcall(Kv.shared, api, SKIP_KEY, view.latest)
		end
		return true, nil, nil
	elseif act == "update-copy" then
		local view = Update.view(api, false, false)
		return true, nil, if view.phase == "available" then manual_command(api, view) else nil
	elseif act == "update-notes" then
		local record = Update.record(api)
		local version = if S.run ~= nil and S.run.version ~= nil then S.run.version elseif record ~= nil then record.latest else nil
		return true, if version ~= nil then Update.NOTES .. version else nil, nil
	elseif act == "update-guide" then
		return true, Update.GUIDE, nil
	end
	return false, nil, nil
end

local STEPS: { [string]: string } = {
	fetch = "Downloading", pull = "Updating the release folder", install = "Installing", check = "Checking the release", verify = "Starting the new version",
}

-- The notice for the view switch's hold, and its dot: nil when nothing waits.
function Update.notice(view: View, enabled: boolean): any?
	if view.phase == "available" and enabled and not view.skipped then
		return { id = "sheet-settings=alerts.updates", label = "Simul " .. tostring(view.latest) .. " is available", icon = "download" }
	elseif view.phase == "done" and view.feed then
		return { id = "sheet-settings=alerts.updates", label = "Restart omp sessions for the new feed", icon = "download" }
	elseif view.phase == "failed" then
		return { id = "sheet-settings=alerts.updates", label = "The Simul update failed", icon = "download" }
	end
	return nil
end

-- The status row under Check for updates. `sessions`: the titles of the
-- live omp agents (a new feed loads when they restart).
function Update.settings_row(view: View, sessions: { string }, now: number): any
	local lines: { any } = {}
	local buttons: { any } = {}
	local version = tostring(view.latest)
	local function line(text: string, key: string, fail: boolean?)
		table.insert(lines, if fail then U.el("div", { class = "ar-set-h", key = key }, { U.text("ar-fail", text, "t") }) else U.text("ar-set-h", text, key))
	end
	local function check_now()
		table.insert(buttons, U.button("check", "Check now", "update-check"))
	end
	local function checked(): string
		if view.checked == nil then return "" end
		local age = Model.age(now - view.checked, true)
		return " · checked " .. (if age == "now" then "just now" else age)
	end
	local phase = view.phase
	if phase == "none" then
		if view.reason == "ios" then
			line("Updates run on the Mac", "h")
		elseif view.release_managed then
			line("This copy comes from tools/tern-release: release a new version with it", "h")
		elseif view.reason == "nocli" then
			line("Simul cannot find the Tern command; it tries again at the next check", "h")
			check_now()
		else
			line("This copy is linked to a folder: update that folder", "h")
		end
	elseif phase == "checking" then
		line("Checking for a new version", "h")
		table.insert(buttons, U.wait_spinner("Checking"))
	elseif phase == "available" then
		if not view.skipped and view.notes ~= nil then
			for i, note in view.notes do line("· " .. note, "note-" .. i) end
		end
		table.insert(buttons, U.button("notes", "Release notes", "update-notes"))
		if not view.skipped then table.insert(buttons, U.button("skip", "Skip", "update-skip")) end
		if Update.can_run(view.kind) then
			line("Takes about 10 seconds. Simul reloads; your agents keep running.", "h")
			-- A copy by hand also offers the shell command, to run it yourself.
			if by_hand(view.kind) then
				table.insert(buttons, U.button("copy", "Copy", "update-copy", { title = "Copy the update command to run it in a terminal" }))
			end
			table.insert(buttons, U.button("run", "Update", "update-run", { class = "is-primary" }))
		else
			table.insert(buttons, U.button("guide", "Install guide", "update-guide"))
		end
	elseif phase == "running" then
		line(STEPS[view.step or ""] or "Updating", "h")
		table.insert(buttons, U.wait_spinner("Updating"))
	elseif phase == "done" then
		if view.feed then
			-- This row stands in for the completion notice, which waits for no feed.
			if view.message ~= nil and view.message ~= "" then line(view.message, "warn", true) end
			local names = table.concat(sessions, ", ", 1, math.min(#sessions, 3)) .. (if #sessions > 3 then string.format(" and %d more", #sessions - 3) else "")
			line(if #sessions > 0 then "Restart these omp sessions to load the new feed: " .. names else "Restart omp sessions to load the new feed", "feed")
			table.insert(buttons, U.button("ok", "OK", "update-ok"))
			table.insert(buttons, U.button("restart", "Restart them", "update-restart", { class = "is-primary" }))
		end
	elseif phase == "failed" then
		line(view.message or "The update failed", "h", true)
		table.insert(buttons, if offers_retry(view.step) then U.button("retry", "Try again", "update-retry")
			else U.button("guide", "Install guide", "update-guide"))
		table.insert(buttons, U.button("ok", "OK", "update-ok"))
	elseif phase == "noanswer" then
		line("No answer from GitHub" .. checked(), "h")
		check_now()
	elseif phase == "current" then
		line("This is the newest version" .. checked(), "h")
		check_now()
	else
		line("Simul has not checked yet", "h")
		check_now()
	end
	local title = if phase == "available" then "Simul " .. version .. (if view.skipped then " skipped" else " is available")
		elseif phase == "done" then "Simul " .. version .. " is installed"
		elseif phase == "running" or phase == "failed" then "Simul " .. version
		else "Simul " .. tostring(view.current)
	table.insert(lines, 1, U.text("ar-set-l", title, "l"))
	return U.div("ar-set ar-choice-setting", {
		U.div("ar-set-b", lines, "b"),
		U.div("ar-set-r", buttons, "r"),
	}, "update")
end

return Update
