--!strict
-- The update check and Update (0.338.0, design "option C"). Tern has no
-- update command, so Simul asks the public repository for its version tags
-- at most once a day (Settings › Alerts › Check for updates, on by default)
-- or when you ask, and Update runs the documented steps for this install
-- kind. Never silently: each update runs new code with your full access.
--
-- tools/update.sh does the Git and Tern work: `check` names the install kind
-- and lists the tags with one anonymous `git ls-remote`; `run` fetches, checks
-- the plugin ID and version, fast-forwards and, for a copy, runs `tern plugin
-- install --force`. That install reloads the plugin: the process runs on, and
-- it writes its progress to `<data>/update-run.txt`, which the new VM reads.
--
-- The last check lives in kv `update_v1` (Kv.shared: every block VM may write
-- it): `{ at, dir, kind, source, current, latest, answer }`. `latest` stays
-- from an earlier check when the remote gives no answer.
local Kv = require("./kv")
local U = require("./ui")

local Update = {}
Update.KEY = "update_v1"
Update.CLAIM_KEY = "update_claim_v1" -- a VM's daily check in flight (epoch s)
Update.CLAIM_S = 60
Update.DAY_S = 86400
Update.STALE_S = 600 -- a run file still `running` after this long has stopped
Update.CHECK_MS = 30000
Update.RUN_MS = 300000
Update.RUN_FILE = "update-run.txt"
Update.NOTES = "https://github.com/OrgMentem/simul/releases/tag/v"
Update.GUIDE = "https://github.com/OrgMentem/simul/blob/main/docs/install.md#update-or-remove-simul"

export type Record = { at: number, dir: string?, kind: string, source: string?, current: string?, latest: string?, answer: string? }
export type Run = { state: string, step: string, version: string?, feed: boolean, message: string, at: number }
export type View = {
	phase: string, -- off, none, unknown, checking, current, available, noanswer, running, done, failed
	current: string?, latest: string?, kind: string?, step: string?, message: string?, feed: boolean, checked: number?,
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
	return { state = state, step = f.step or "", version = f.version, feed = f.feed == "1", message = f.message or "", at = tonumber(f.at) or 0 }
end

-- The run file's text for `run` (tools/update.sh writes the same lines).
function Update.format_run(run: Run): string
	return string.format("state=%s\nstep=%s\nversion=%s\nfeed=%s\nat=%d\nmessage=%s\n",
		run.state, run.step, run.version or "", if run.feed then "1" else "0", run.at, run.message)
end

-- This VM's state: the check or run it started, the run file it read.
local S: { checking: boolean, asked: boolean, run: Run?, current: string?, current_read: boolean, dirty: boolean, seen: string? } = {
	checking = false, asked = false, run = nil, current = nil, current_read = false, dirty = false, seen = nil,
}

-- For tests: forget this VM's state.
function Update.reset()
	S.checking, S.asked, S.run, S.current, S.current_read, S.dirty, S.seen = false, false, nil, nil, false, false, nil
end

function Update.record(api: any): Record?
	local ok, raw = pcall(api.kv.get, Update.KEY)
	if not ok or type(raw) ~= "table" or type(raw.at) ~= "number" or type(raw.kind) ~= "string" then return nil end
	return raw :: any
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

-- Test overrides, passed on to the script when set (the quoted names let a
-- sandbox pass them: tern-sandbox only forwards variables a plugin names).
local function env(api: any): { [string]: string }?
	local out: { [string]: string } = {}
	local any = false
	for _, name in { "SIMUL_UPDATE_REMOTE", "SIMUL_RELEASE_DIR" } do
		local ok, value = pcall(api.getenv, name)
		if ok and type(value) == "string" and value ~= "" then
			out[name] = value
			any = true
		end
	end
	return if any then out else nil
end

local function run_file(api: any): string
	return api.plugin.data .. "/" .. Update.RUN_FILE
end

local function feed_file(api: any): string
	return api.plugin.data .. "/update-feed"
end

-- Reads the run file on every call: the other VM's run, or this VM's after
-- a reload, shows here too.
local function poll_run(api: any, now: number): boolean
	local before = S.run
	local ok, text = pcall(api.fs.read, run_file(api), 4096)
	local run = if ok and type(text) == "string" then Update.parse_run(text) else nil
	if run ~= nil and run.state == "running" and now - run.at > Update.STALE_S then
		-- Written back, so OK can clear it and every VM reads the end.
		run = { state = "failed", step = run.step, version = run.version, feed = run.feed, message = "The update stopped before it finished", at = run.at }
		pcall(api.fs.write, run_file(api), Update.format_run(run))
	end
	if run == nil and before ~= nil and (before.state == "running" or before.step == "start") then
		-- The file is not there yet (the run just started), or this VM's own
		-- run could not start and wrote none.
		return false
	end
	S.run = run
	local a, b = before, run
	return (a == nil) ~= (b == nil) or (a ~= nil and b ~= nil and (a.state ~= b.state or a.step ~= b.step or a.message ~= b.message or a.at ~= b.at))
end

local function start_check(api: any, now: number, asked: boolean)
	S.checking, S.asked, S.dirty = true, false, true
	local dir = api.plugin.dir
	local before = Update.record(api)
	if not asked then
		-- A short claim, so the other VM does not ask too; it lapses if this
		-- VM goes before its answer.
		pcall(Kv.shared, api, Update.CLAIM_KEY, now)
	end
	local argv = { "/bin/sh", dir .. "/tools/update.sh", "check", dir, cli_path(api) or "", api.plugin.data }
	local started = pcall(api.process.run, argv, { timeout_ms = Update.CHECK_MS, env = env(api) }, function(result: any)
		S.checking, S.dirty = false, true
		local fields, tags = Update.parse_lines(if type(result.stdout) == "string" then result.stdout else "")
		local kind = fields.kind or "none"
		local answer = fields.answer
		local latest = if answer == "yes" then Update.latest(tags)
			elseif before ~= nil and before.dir == dir then before.latest else nil
		local record = { at = now, dir = dir, kind = kind, source = fields.source, current = fields.current, latest = latest, answer = answer }
		pcall(Kv.shared, api, Update.KEY, record)
	end)
	if not started then
		S.checking = false
		pcall(Kv.shared, api, Update.KEY, { at = now, dir = dir, kind = "none" })
	end
end

-- What a redraw depends on in the stored check.
local function signature(record: Record?): string?
	if record == nil then return nil end
	return table.concat({ tostring(record.at), record.kind, tostring(record.latest), tostring(record.answer), tostring(record.dir) }, "|")
end

-- One look, every second from the roster's tick: reads a running update's
-- progress and starts the daily check (or the one you asked for). True when
-- the view changed.
function Update.tick(api: any, now: number, enabled: boolean): boolean
	if api.runtime.os == "ios" then return false end
	local changed = poll_run(api, now)
	if not S.checking and (S.run == nil or S.run.state ~= "running") then
		local record = Update.record(api)
		local ok_claim, claim = pcall(api.kv.get, Update.CLAIM_KEY)
		local claimed = ok_claim and type(claim) == "number" and now >= claim and now - claim < Update.CLAIM_S
		local due = enabled and not claimed
			and (record == nil or record.dir ~= api.plugin.dir or now - record.at >= Update.DAY_S or now < record.at)
		if S.asked or due then start_check(api, now, S.asked) end
	end
	-- Another VM's check changes the stored record: redraw.
	local seen = signature(Update.record(api))
	if seen ~= S.seen then
		S.seen = seen
		changed = true
	end
	changed = changed or S.dirty
	S.dirty = false
	return changed
end

-- What the settings row and the notice show.
function Update.view(api: any, enabled: boolean): View
	local current = Update.current(api)
	local record = Update.record(api)
	local run = S.run
	local out: View = { phase = "unknown", current = current, feed = false }
	if record ~= nil and record.dir == api.plugin.dir then
		out.kind, out.latest, out.checked = record.kind, record.latest, record.at
	end
	if api.runtime.os == "ios" then
		out.phase = "none"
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

-- Whether the kind can update from Simul.
function Update.can_run(kind: string?): boolean
	return kind == "pull" or kind == "install"
end

-- Starts Update for the version the last check found.
local function start_run(api: any, now: number): boolean
	local record = Update.record(api)
	if record == nil or not Update.can_run(record.kind) or record.source == nil or S.checking then return false end
	if S.run ~= nil and S.run.state == "running" then return false end
	local version = record.latest
	if not Update.newer(version, Update.current(api)) then return false end
	local cli = cli_path(api)
	if record.kind == "install" and cli == nil then
		S.run = { state = "failed", step = "start", version = version, feed = false, message = "Simul cannot find the Tern command", at = now }
		return true
	end
	local dir = api.plugin.dir
	S.run = { state = "running", step = "fetch", version = version, feed = false, message = "", at = now }
	local argv = { "/bin/sh", dir .. "/tools/update.sh", "run", record.kind, record.source :: string, api.plugin.data, cli or "", version :: string }
	local started, err = pcall(api.process.run, argv, { timeout_ms = Update.RUN_MS, env = env(api) }, function(result: any)
		-- The file says how it ended; a process that died early left it running.
		-- Status 3: another run holds the lock, and the file is that run's.
		S.dirty = true
		local ok, text = pcall(api.fs.read, run_file(api), 4096)
		local run = if ok and type(text) == "string" then Update.parse_run(text) else nil
		-- A held lock (status 3, or a newer run that took it since): the
		-- file belongs to that run.
		local okx, locked = pcall(api.fs.exists, api.plugin.data .. "/update.lock")
		if result.status == 3 or (okx and locked == true) then
			S.run = run
			return
		end
		if run ~= nil and run.state == "running" then
			-- Written back, so every VM's poll reads the end.
			run.state, run.message = "failed", "The update stopped before it finished"
			pcall(api.fs.write, run_file(api), Update.format_run(run))
		end
		S.run = run or { state = "failed", step = "start", version = version, feed = false, message = "The update did not start", at = now }
	end)
	if not started then
		S.run = { state = "failed", step = "start", version = version, feed = false, message = "The update did not start: " .. tostring(err), at = now }
	end
	return true
end

-- The update acts. Returns whether it handled `act`, and a link to open.
function Update.act(api: any, act: string, now: number): (boolean, string?)
	if act == "update-check" then
		S.asked = true
		Update.tick(api, now, false)
		return true, nil
	elseif act == "update-run" then
		start_run(api, now)
		return true, nil
	elseif act == "update-ok" then
		-- After a failure, look again: the branch may hold a newer version.
		local run = S.run
		if run ~= nil and run.state == "failed" then S.asked = true end
		-- Only the run this row showed: a newer run's file stays.
		local ok, text = pcall(api.fs.read, run_file(api), 4096)
		local file = if ok and type(text) == "string" then Update.parse_run(text) else nil
		if file ~= nil and run ~= nil and file.at == run.at and file.state ~= "running" then
			pcall(api.fs.remove, run_file(api))
			-- The feed waits for omp restarts until an update finished.
			if file.state == "done" then pcall(api.fs.remove, feed_file(api)) end
		end
		S.run = nil
		return true, nil
	elseif act == "update-notes" then
		local record = Update.record(api)
		local version = if S.run ~= nil and S.run.version ~= nil then S.run.version elseif record ~= nil then record.latest else nil
		return true, if version ~= nil then Update.NOTES .. version else nil
	elseif act == "update-guide" then
		return true, Update.GUIDE
	end
	return false, nil
end

local STEPS: { [string]: string } = {
	fetch = "Downloading", pull = "Updating the release folder", install = "Installing", check = "Checking the release", verify = "Starting the new version",
}

-- The notice for the view switch's hold, and its dot: nil when nothing waits.
function Update.notice(view: View, enabled: boolean): any?
	if view.phase == "available" and enabled then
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
function Update.settings_row(view: View, sessions: { string }): any
	local lines: { any } = {}
	local buttons: { any } = {}
	local version = tostring(view.latest)
	local function line(text: string, key: string, fail: boolean?)
		table.insert(lines, if fail then U.el("div", { class = "ar-set-h", key = key }, { U.text("ar-fail", text, "t") }) else U.text("ar-set-h", text, key))
	end
	local function check_now()
		table.insert(buttons, U.button("check", "Check now", "update-check"))
	end
	local notes = U.button("notes", "Release notes", "update-notes")
	local phase = view.phase
	if phase == "none" then
		line("This copy is linked to a folder or runs on a phone: update it where it came from", "h")
		check_now()
	elseif phase == "checking" then
		line("Checking for a new version", "h")
		table.insert(buttons, U.wait_spinner("Checking"))
	elseif phase == "available" then
		if Update.can_run(view.kind) then
			line("Update downloads and installs it", "h")
			table.insert(buttons, notes)
			table.insert(buttons, U.button("run", "Update", "update-run", { class = "is-primary" }))
		else
			line(if view.kind == "url" then "Simul cannot update a copy installed from a Git address: install it from the release branch"
				else "Simul cannot find its release folder: update with the install guide's steps", "h")
			table.insert(buttons, notes)
			table.insert(buttons, U.button("guide", "Install guide", "update-guide"))
		end
	elseif phase == "running" then
		line(STEPS[view.step or ""] or "Updating", "h")
		table.insert(buttons, U.wait_spinner("Updating"))
	elseif phase == "done" then
		line("Installed", "h")
		if view.feed then
			local names = table.concat(sessions, ", ", 1, math.min(#sessions, 3)) .. (if #sessions > 3 then string.format(" and %d more", #sessions - 3) else "")
			line(if #sessions > 0 then "Restart these omp sessions to load the new feed: " .. names else "Restart omp sessions to load the new feed", "feed")
		end
		table.insert(buttons, U.button("ok", "OK", "update-ok"))
	elseif phase == "failed" then
		line(view.message or "The update failed", "h", true)
		table.insert(buttons, U.button("ok", "OK", "update-ok"))
	elseif phase == "noanswer" then
		line("No answer from GitHub. Simul tries again tomorrow", "h")
		check_now()
	elseif phase == "current" then
		line("This is the newest version", "h")
		check_now()
	else
		line("Simul has not checked yet", "h")
		check_now()
	end
	local title = if phase == "available" or (phase == "running" or phase == "done" or phase == "failed") then "Simul " .. version
		else "Simul " .. tostring(view.current)
	if phase == "available" then title ..= " is available" end
	table.insert(lines, 1, U.text("ar-set-l", title, "l"))
	return U.div("ar-set ar-choice-setting", {
		U.div("ar-set-b", lines, "b"),
		U.div("ar-set-r", buttons, "r"),
	}, "update")
end

return Update
