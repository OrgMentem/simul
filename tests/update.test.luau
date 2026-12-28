--!strict
-- Run with: luau tests/update.test.luau
-- The update check and Update (lib/update.luau) with a fake Tern: versions,
-- the daily check and the setting, the remote's answers, the install kinds,
-- the run file the update writes, and the notice and settings row.
-- tests/update.test.sh runs tools/update.sh itself on local repositories.
local Update = require("../lib/update")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local T = require("./helpers/check")
local check = T.check
U.use(Fake.ui)

local DIR, DATA = "/plugins/simul", "/data/simul"
local DAY = Update.DAY_S

local function fake(version: string?): any
	local api: any = { runs = {}, clears = {}, links = {}, warnings = {}, files = {}, store = {} }
	api.log = { warn = function(what: string) table.insert(api.warnings, what) end }
	api.plugin = { dir = DIR, data = DATA }
	api.runtime = { os = "macos" }
	api.files[DIR .. "/plugin.toml"] = 'schema = 1\nid = "simul"\nversion = "' .. (version or "1.2.3") .. '"\n'
	api.store.cli = { path = "/bin/tern" }
	api.getenv = function(_name: string): string? return nil end
	api.kv = {
		get = function(key: string): any return api.store[key] end,
		set = function(key: string, value: any) api.store[key] = value end,
	}
	api.fs = {
		read = function(path: string, _max: number?): string
			local text = api.files[path]
			if text == nil then error("no such file: " .. path) end
			return text
		end,
		exists = function(path: string): boolean return api.files[path] ~= nil end,
	}
	api.process = {
		run = function(argv: { string }, opts: any, cb: (any) -> ())
			local into = if argv[2] == DIR .. "/tools/spheres-links.sh" then api.links
				elseif argv[3] == "clear" then api.clears else api.runs
			table.insert(into, { argv = argv, opts = opts, cb = cb })
		end,
	}
	return api
end

local function answer(api: any, stdout: string)
	local run = api.runs[#api.runs]
	run.cb({ status = 0, stdout = stdout, stderr = "" })
end

local function finish_clear(api: any)
	local clear = table.remove(api.clears, 1)
	local path = DATA .. "/update-run.txt"
	local run = if api.files[path] ~= nil then Update.parse_run(api.files[path]) else nil
	local status = 1
	if api.files[DATA .. "/update.lock"] then
		status = 3
	elseif run ~= nil and clear.argv[4] == DATA and clear.argv[5] == run.id then
		api.files[path] = nil
		if run.state == "done" and run.feed then api.files[DATA .. "/update-feed"] = nil end
		status = 0
	end
	clear.cb({ status = status, stdout = "", stderr = "" })
end

local function texts(node: any): string
	local out: { string } = {}
	Fake.walk(node, function(n: any)
		if n.p.text ~= nil and type(n.p.text) == "string" then table.insert(out, n.p.text) end
	end)
	return table.concat(out, " | ")
end

local function acts(node: any): string
	local out: { string } = {}
	Fake.walk(node, function(n: any)
		if n.p.actions ~= nil and n.p.actions.click ~= nil then table.insert(out, n.p.actions.click) end
	end)
	return table.concat(out, ",")
end

-- Versions.
check("a higher patch is newer", Update.newer("1.2.4", "1.2.3"))
check("numbers compare as numbers", Update.newer("0.10.0", "0.9.9") and not Update.newer("0.9.9", "0.10.0"))
check("the same version is not newer", not Update.newer("1.2.3", "1.2.3"))
check("a bad version is never newer", not Update.newer("1.2", "1.0.0") and not Update.newer(nil, "1.0.0"))
check("the highest tag wins, odd tags left out",
	Update.latest({ "v0.9.0", "v0.10.1", "vnext", "v0.10.0", "x1.0.0" }) == "0.10.1")
check("no tags, no version", Update.latest({}) == nil)

-- A newer version on the remote.
do
	Update.reset()
	local api = fake("1.2.3")
	check("the first tick checks", Update.tick(api, 1000, true) and #api.runs == 1)
	local argv = api.runs[1].argv
	check("the check runs the script on this copy", argv[1] == "/bin/sh" and argv[2] == DIR .. "/tools/update.sh" and argv[3] == "check" and argv[4] == DIR and argv[5] == "/bin/tern")
	check("a check in flight shows", Update.view(api, true).phase == "checking")
	answer(api, "current=1.2.3\nkind=install\nsource=/rel\ntag=v1.2.3\ntag=v1.3.0\nanswer=yes\n")
	local view = Update.view(api, true)
	check("a newer version is available", view.phase == "available" and view.latest == "1.3.0" and view.kind == "install", view.phase)
	check("the check is stored", api.store[Update.KEY] ~= nil and api.store[Update.KEY].at == 1000)
	local notice = Update.notice(view, true)
	check("the notice names the version and opens Settings at Updates",
		notice ~= nil and notice.label == "Simul 1.3.0 is available" and notice.id == "sheet-settings=alerts.updates")
	local row = Update.settings_row(view, {}, 1001)
	check("the row offers Update, Skip and the release notes", acts(row) == "update-notes,update-skip,update-run", acts(row))
	check("the row says what the update does to running agents",
		string.find(texts(row), "Takes about 10 seconds. Simul reloads; your agents keep running.", 1, true) ~= nil)
	local _, url = Update.act(api, "update-notes", 1001)
	check("the release notes link names the tag", url == "https://github.com/OrgMentem/simul/releases/tag/v1.3.0", url)
	Update.tick(api, 1000 + DAY - 1, true)
	check("no second check the same day", #api.runs == 2 and api.runs[2].argv[3] == "notes")
	Update.tick(api, 1000 + DAY, true)
	check("a day later it checks again", #api.runs == 3 and api.runs[3].argv[3] == "check")

	-- Update: the run, its progress and its end.
	answer(api, "current=1.2.3\nkind=install\nsource=/rel\ntag=v1.3.0\nanswer=yes\n")
	Update.act(api, "update-run", 2000)
	local run = api.runs[4]
	check("Update runs the documented steps for the kind",
		run ~= nil and run.argv[3] == "run" and run.argv[4] == "install" and run.argv[5] == "/rel" and run.argv[6] == DATA and run.argv[7] == "/bin/tern" and run.argv[8] == "1.3.0")
	check("Update shows progress at once", Update.view(api, true).phase == "running")
	api.files[DATA .. "/update-run.txt"] = "id=42-2000\nstate=running\nstep=install\nversion=1.3.0\nfeed=0\nat=2000\nmessage=\n"
	check("a progress step redraws", Update.tick(api, 2001, true) and Update.view(api, true).step == "install")
	check("no check while it runs", #api.runs == 4)
	api.files[DATA .. "/update-run.txt"] = "id=42-2000\nstate=done\nstep=done\nversion=1.3.0\nfeed=1\nat=2000\nmessage=\n"
	run.cb({ status = 0, stdout = "", stderr = "" })
	local done = Update.view(api, true)
	check("the end shows", done.phase == "done" and done.feed)
	local row_with_feed = Update.settings_row(done, { "LEDGER: import", "API: docs" }, 2002)
	local text = texts(row_with_feed)
	check("the feed row offers Restart them and OK", acts(row_with_feed) == "update-ok,update-restart"
		and string.find(text, "Restart them", 1, true) ~= nil)
	check("a new feed names the omp sessions to restart", string.find(text, "Restart these omp sessions to load the new feed: LEDGER: import, API: docs", 1, true) ~= nil, text)
	check("a new feed raises the notice", Update.notice(done, true) ~= nil)
	local _, completion = Update.tick(api, 2002, true)
	check("feed work keeps the run file and waits for OK", completion == nil and api.files[DATA .. "/update-run.txt"] ~= nil)
	Update.act(api, "update-ok", 2002)
	finish_clear(api)
	check("OK clears the run file", api.files[DATA .. "/update-run.txt"] == nil and Update.view(api, true).phase ~= "done")
end

-- The plugin reloads during its own install: the new VM reads the file.
do
	Update.reset()
	local api = fake("1.3.0")
	api.store[Update.KEY] = { at = 1000, dir = DIR, kind = "install", source = "/rel", current = "1.2.3", latest = "1.3.0", answer = "yes" }
	api.files[DATA .. "/update-run.txt"] = "id=42-2000\nstate=running\nstep=install\nversion=1.3.0\nfeed=0\nat=2000\nmessage=\n"
	Update.tick(api, 2001, true)
	check("a new VM picks up the running update", Update.view(api, true).phase == "running")
	api.files[DATA .. "/update-run.txt"] = "id=42-2000\nstate=done\nstep=done\nversion=1.3.0\nfeed=0\nat=2000\nmessage=\n"
	Update.tick(api, 2002, true)
	local view = Update.view(api, true)
	local row = Update.settings_row(view, {}, 2002)
	check("a finished update names the installed version and needs no OK",
		view.phase == "done" and string.find(texts(row), "Simul 1.3.0 is installed", 1, true) ~= nil and acts(row) == "")
	finish_clear(api)
	local changed, completion = Update.tick(api, 2003, true)
	check("the completion announces success and clears the run", changed and completion == "Updated to Simul 1.3.0"
		and api.files[DATA .. "/update-run.txt"] == nil)
	local _, repeated = Update.tick(api, 2004, true)
	check("the new version is current without another notice", repeated == nil and Update.view(api, true).phase == "current")
end

-- The child callback can arrive after a tick already cleared its done file.
do
	Update.reset()
	local api = fake()
	api.store[Update.KEY] = { at = 1000, dir = DIR, kind = "pull", source = DIR, latest = "1.3.0", answer = "yes" }
	Update.act(api, "update-run", 1001)
	api.files[DATA .. "/update-run.txt"] = "id=42-1001\nstate=done\nstep=done\nversion=1.3.0\nfeed=0\nat=1001\nmessage=\n"
	Update.tick(api, 1002, true)
	finish_clear(api)
	answer(api, "")
	Update.tick(api, 1003, true)
	check("clearing the run before its process callback does not report a failure", Update.view(api, true).phase ~= "failed")
end

-- A newer run can replace the done file between polling and clearing it.
do
	Update.reset()
	local api = fake("1.3.0")
	local path = DATA .. "/update-run.txt"
	api.files[path] = "id=18-1000\nstate=done\nstep=done\nversion=1.3.0\nfeed=0\nat=1000\nmessage=\n"
	Update.tick(api, 1001, false)
	check("clear uses the exact ID from the displayed run", api.clears[1].argv[5] == "18-1000")
	local newer = "id=19-1000\nstate=done\nstep=done\nversion=1.3.0\nfeed=1\nat=1000\nmessage=\n"
	api.files[path] = newer
	api.files[DATA .. "/update-feed"] = ""
	finish_clear(api)
	local _, completion = Update.tick(api, 1002, false)
	check("a newer run from the same second keeps its file and feed",
		completion == nil and api.files[path] == newer and api.files[DATA .. "/update-feed"] ~= nil)
end

-- Skipping affects only one release and does not hide the Update control.
do
	Update.reset()
	local api = fake()
	Update.tick(api, 1000, true)
	answer(api, "kind=pull\nsource=/rel\ntag=v1.3.0\nanswer=yes\n")
	Update.act(api, "update-skip", 1001)
	Update.reset() -- A new block VM reads the same preference.
	local view = Update.view(api, true)
	local row = Update.settings_row(view, {}, 1001)
	check("a skipped release stays available quietly after reload",
		Update.notice(view, true) == nil and acts(row) == "update-notes,update-run"
		and string.find(texts(row), "Simul 1.3.0 skipped", 1, true) ~= nil)
	Update.tick(api, 1000 + DAY, true)
	answer(api, "kind=pull\nsource=/rel\ntag=v1.3.0\nanswer=yes\n")
	check("a fresh check for the same release preserves Skip", Update.notice(Update.view(api, true), true) == nil)
	Update.tick(api, 1000 + 2 * DAY, true)
	answer(api, "kind=pull\nsource=/rel\ntag=v1.3.1\nanswer=yes\n")
	local next_notice = Update.notice(Update.view(api, true), true)
	check("a newer release alerts again", next_notice ~= nil and next_notice.label == "Simul 1.3.1 is available")
end

-- A run file left running by a process that stopped.
do
	Update.reset()
	local api = fake()
	api.files[DATA .. "/update-run.txt"] = "id=42-100\nstate=running\nstep=fetch\nversion=1.3.0\nfeed=0\nat=100\nmessage=\n"
	Update.tick(api, 100 + Update.STALE_S + 1, true)
	local view = Update.view(api, true)
	check("a stale run reads as failed", view.phase == "failed" and view.message == "The update stopped before it finished")
	check("polls keep a stale run failed without rewriting the file",
		(function() Update.tick(api, 100 + Update.STALE_S + 2, true) return Update.view(api, true).phase == "failed" end)()
		and string.find(api.files[DATA .. "/update-run.txt"], "state=running", 1, true) ~= nil)
	api.files[DATA .. "/update-feed"] = ""
	Update.act(api, "update-ok", 100 + Update.STALE_S + 2)
	finish_clear(api)
	check("OK clears a stale run", api.files[DATA .. "/update-run.txt"] == nil)
	check("a failed run's OK keeps the feed waiting for restarts", api.files[DATA .. "/update-feed"] ~= nil)
end

-- The daily check's claim: the other VM waits while one VM asks.
do
	Update.reset()
	local api = fake("1.2.3")
	Update.tick(api, 1000, true)
	check("the check passes the data folder", api.runs[1].argv[6] == DATA)
	check("the check claims the day", api.store[Update.CLAIM_KEY] == 1000)
	Update.reset() -- the other VM, same kv
	Update.tick(api, 1001, true)
	check("the other VM does not ask while the claim holds", #api.runs == 1)
	Update.tick(api, 1000 + Update.CLAIM_S, true)
	check("a lapsed claim (its VM went) lets a check run", #api.runs == 2)
end

-- The same version.
do
	Update.reset()
	local api = fake("1.3.0")
	Update.tick(api, 1000, true)
	answer(api, "current=1.3.0\nkind=pull\nsource=/plugins/simul\ntag=v1.3.0\nanswer=yes\n")
	local view = Update.view(api, true)
	check("the same version is current", view.phase == "current")
	check("no notice when current", Update.notice(view, true) == nil)
	local row = Update.settings_row(view, {}, 1120)
	check("the row offers Check now", acts(row) == "update-check")
	check("a current result says when Simul checked", string.find(texts(row), "This is the newest version · checked 2m ago", 1, true) ~= nil)
	Update.act(api, "update-run", 1001)
	check("Update does nothing when current", #api.runs == 1)
	Update.act(api, "update-check", 1120)
	check("Check now immediately shows progress", Update.view(api, true).phase == "checking")
	Update.tick(api, 1121, true)
	check("the wait stays visible until the answer", Update.view(api, true).phase == "checking")
	answer(api, "kind=pull\nsource=/rel\ntag=v1.3.0\nanswer=yes\n")
	local checked = Update.settings_row(Update.view(api, true), {}, 1122)
	check("the same answer resets the visible check age",
		string.find(texts(checked), "This is the newest version · checked just now", 1, true) ~= nil)
end

-- No answer.
do
	Update.reset()
	local api = fake("1.2.3")
	api.store[Update.KEY] = { at = 0, dir = DIR, kind = "install", source = "/rel", latest = "1.3.0", answer = "yes" }
	Update.tick(api, DAY + 5, true)
	answer(api, "current=1.2.3\nkind=install\nsource=/rel\nanswer=no\n")
	check("no answer keeps the version found before", Update.view(api, true).phase == "available" and api.store[Update.KEY].at == DAY + 5)
	Update.reset()
	local quiet = fake("1.2.3")
	Update.tick(quiet, 1000, true)
	answer(quiet, "current=1.2.3\nkind=install\nsource=/rel\nanswer=no\n")
	local view = Update.view(quiet, true)
	check("no answer is quiet: no notice", view.phase == "noanswer" and Update.notice(view, true) == nil)
	local row = Update.settings_row(view, {}, 1001)
	check("no answer shows when Simul checked and lets you check again", acts(row) == "update-check"
		and string.find(texts(row), "No answer from GitHub · checked just now", 1, true) ~= nil)
	check("no answer waits a day", (function() Update.tick(quiet, 1000 + 60, true) return #quiet.runs == 1 end)())
	Update.reset()
	local broken = fake()
	broken.process.run = function() error("spawn failed") end
	Update.tick(broken, 1000, true)
	check("a check that cannot start is stored and waits a day", broken.store[Update.KEY] ~= nil and broken.store[Update.KEY].at == 1000)
	check("a spawn error does not turn a checkable copy into a linked copy",
		Update.view(broken, true).phase == "noanswer")
end

-- Failed steps have one way forward and a separate dismissal.
for _, case in {
	{ "start", "The release folder has local changes", "update-guide" },
	{ "pull", "The pull failed: fatal: Not possible to fast-forward, aborting.", "update-guide" },
	{ "check", "The new release is not Simul: its plugin ID differs", "update-retry" },
	{ "fetch", "The download failed", "update-retry" },
	{ "install", "The install failed", "update-retry" },
	{ "verify", "Simul 1.3.0 did not start", "update-retry" },
} do
	Update.reset()
	local api = fake("1.2.3")
	api.store[Update.KEY] = { at = 1000, dir = DIR, kind = "pull", source = DIR, latest = "1.3.0", answer = "yes" }
	Update.act(api, "update-run", 1001)
	api.files[DATA .. "/update-run.txt"] = "id=42-1001\nstate=failed\nstep=" .. case[1] .. "\nversion=1.3.0\nfeed=0\nat=1001\nmessage=" .. case[2] .. "\n"
	api.runs[1].cb({ status = 1, stdout = "", stderr = "" })
	local view = Update.view(api, true)
	check("a failed " .. case[1] .. " shows its error", view.phase == "failed" and view.message == case[2], view.message)
	local row = Update.settings_row(view, {}, 1002)
	check("the error sits in the row (" .. case[1] .. ")", string.find(texts(row), case[2], 1, true) ~= nil)
	check("the failure offers one next step and OK (" .. case[1] .. ")", acts(row) == case[3] .. ",update-ok")
	check("a failure raises the notice (" .. case[1] .. ")", Update.notice(view, true) ~= nil)
	Update.act(api, "update-ok", 1002)
	finish_clear(api)
	Update.tick(api, 1003, true)
	check("OK after a failure checks again (" .. case[1] .. ")", #api.runs == 2 and api.runs[2].argv[3] == "check")
end

-- Retry checks before running again and never runs from an old answer.
for _, case in {
	{ "kind=install\nsource=/rel\ntag=v1.3.1\nanswer=yes\n", "1.3.1" },
	{ "kind=install\nsource=/rel\nanswer=no\n" },
	{ "kind=install\nsource=/rel\ntag=v1.2.3\nanswer=yes\n" },
	{ "kind=manual\ntag=v1.3.1\nanswer=yes\n" },
} do
	Update.reset()
	local api = fake()
	api.store[Update.KEY] = { at = 1000, dir = DIR, kind = "install", source = "/rel", latest = "1.3.0", answer = "yes" }
	local path = DATA .. "/update-run.txt"
	api.files[path] = "id=42-1000\nstate=failed\nstep=install\nversion=1.3.0\nfeed=0\nat=1000\nmessage=The install failed\n"
	Update.tick(api, 1001, true)
	Update.act(api, "update-retry", 1002)
	finish_clear(api)
	Update.tick(api, 1003, true)
	check("retry clears the failure and starts only a check", api.files[path] == nil
		and #api.runs == 1 and api.runs[1].argv[3] == "check" and Update.view(api, true).phase == "checking")
	answer(api, case[1])
	Update.tick(api, 1004, true)
	if case[2] ~= nil then
		check("retry updates to the freshly confirmed release", #api.runs == 2 and api.runs[2].argv[3] == "run"
			and api.runs[2].argv[8] == case[2] and Update.view(api, true).phase == "running")
	else
		check("retry needs a confirmed newer release and a runnable copy",
			Update.view(api, true).phase ~= "running" and (#api.runs == 1 or api.runs[2].argv[3] == "notes"))
	end
end

-- An install with no Tern command.
do
	Update.reset()
	local api = fake("1.2.3")
	api.store.cli = nil
	api.store[Update.KEY] = { at = 1000, dir = DIR, kind = "install", source = "/rel", latest = "1.3.0", answer = "yes" }
	Update.act(api, "update-run", 1001)
	check("an install needs the Tern command", #api.runs == 0 and Update.view(api, true).phase == "failed")
end

do
	Update.reset()
	local api = fake()
	api.store.cli = nil
	Update.tick(api, 1000, true)
	check("the check passes an empty command when lookup fails", api.runs[1].argv[5] == "")
	answer(api, "current=1.2.3\nkind=none\nreason=nocli\n")
	local row = Update.settings_row(Update.view(api, true), {}, 1001)
	check("a missing Tern command explains the problem and offers Check now",
		api.store[Update.KEY].reason == "nocli" and acts(row) == "update-check"
		and string.find(texts(row), "Simul cannot find the Tern command; it tries again at the next check", 1, true) ~= nil)
	api.store.cli = { path = "/bin/tern" }
	Update.act(api, "update-check", 1002)
	check("Check now tries the command lookup again", #api.runs == 2 and api.runs[2].argv[5] == "/bin/tern")
	answer(api, "current=1.2.3\nkind=none\nreason=nocli\n")
	Update.tick(api, 1002 + DAY, true)
	check("the normal daily check also retries the command lookup", #api.runs == 3 and api.runs[3].argv[3] == "check")
end

-- Linked and tern-release copies: no check.
for _, managed in { false, true } do
	Update.reset()
	local api = fake("1.2.3")
	if managed then
		api.files[DIR .. "/.tern-release.json"] = '{\n  "id": "simul",\n  "source": "/src/simul"\n}\n'
		api.files["/src/simul"] = ""
	else
		Update.tick(api, 1000, true)
		answer(api, "current=1.2.3\nkind=none\n")
	end
	local view = Update.view(api, true)
	check("a linked or tern-release copy is never offered an update", view.phase == "none" and Update.notice(view, true) == nil)
	local row = Update.settings_row(view, {}, 1001)
	local hint = if managed then "This copy comes from tools/tern-release: release a new version with it"
		else "This copy is linked to a folder: update that folder"
	check("none explains the install kind without offering Check now", acts(row) == "" and string.find(texts(row), hint, 1, true) ~= nil)
	Update.act(api, "update-check", 1001)
	Update.tick(api, 1001 + DAY, true)
	-- A `none` answer is asked again after a day: `update.sh check` then
	-- returns before it asks the remote.
	check("a tern-release copy never checks; a linked one checks again after a day", #api.runs == (if managed then 0 else 2))
	if not managed then
		answer(api, "current=1.2.3\nkind=pull\nsource=/rel\nanswer=yes\ntag=v1.3.0\n")
		check("a clone back on the release branch offers Update again", Update.view(api, true).phase == "available")
	end
end

-- A tern-release copy from another Mac: its source folder is not here, so it
-- checks like any copy and installs a new minor version by itself.
do
	Update.reset()
	local api = fake("1.2.3")
	api.files[DIR .. "/.tern-release.json"] = '{\n  "id": "simul",\n  "source": "/elsewhere/simul"\n}\n'
	Update.tick(api, 1000, true, true)
	check("a tern-release copy from another Mac checks the remote", #api.runs == 1 and api.runs[1].argv[3] == "check")
	answer(api, "current=1.2.3\nkind=install\nsource=/rel\ntag=v1.3.0\ntag=v2.0.0\nanswer=yes\n")
	local _, _, auto = Update.tick(api, 1001, true, true)
	check("a new major version is never installed by itself", auto == nil)
	Update.reset()
	api = fake("1.2.3")
	api.files[DIR .. "/.tern-release.json"] = '{\n  "id": "simul",\n  "source": "/elsewhere/simul"\n}\n'
	Update.tick(api, 1000, true, true)
	answer(api, "current=1.2.3\nkind=install\nsource=/rel\ntag=v1.3.0\nanswer=yes\n")
	_, _, auto = Update.tick(api, 1001, true, true)
	check("a new minor version installs by itself", auto == "1.3.0")
end

-- A copy from a Git URL, or one whose release folder is missing or holds
-- another version: Update installs from the release folder as an install
-- does, with the same run file; Copy still gives the shell command.
for _, kind in { "url", "manual" } do
	Update.reset()
	local api = fake("1.2.3")
	api.getenv = function(name: string): string? return if name == "HOME" then "/Users/me" else nil end
	Update.tick(api, 1000, true)
	answer(api, "current=1.2.3\nkind=" .. kind .. "\ntag=v1.3.0\nanswer=yes\n")
	local view = Update.view(api, true)
	check(kind .. ": the notice shows", view.phase == "available" and Update.notice(view, true) ~= nil)
	local row = Update.settings_row(view, {}, 1001)
	check(kind .. ": the row offers Update, with Copy beside it", acts(row) == "update-notes,update-skip,update-copy,update-run")
	local handled, link, clipboard = Update.act(api, "update-copy", 1001)
	Update.act(api, "update-auto", 1001, "1.3.0")
	check(kind .. ": it never updates by itself", #api.runs == 1)
	Update.act(api, "update-run", 1001)
	local run = api.runs[2]
	check(kind .. ": Update runs the script as an install from the release folder", run ~= nil and run.argv[2] == DIR .. "/tools/update.sh"
		and run.argv[3] == "run" and run.argv[4] == "install" and run.argv[5] == "/Users/me/.local/share/simul-release"
		and run.argv[6] == DATA and run.argv[7] == "/bin/tern" and run.argv[8] == "1.3.0" and run.opts.env.SIMUL_UPDATE_AUTO == "0")
	check(kind .. ": Copy runs Update without the terminal's instance overrides", handled and link == nil
		and clipboard == "/usr/bin/env -u TERN_CONFIG_DIR -u TERN_DAEMON_SOCKET " .. table.concat(run.argv, " "), clipboard)
	check(kind .. ": the row shows the run's progress", Update.view(api, true).phase == "running")
	api.files[DATA .. "/update-run.txt"] = "id=9-1\nstate=failed\nstep=start\nversion=1.3.0\nmessage=/Users/me/.local/share/simul-release is not a clone of Simul's release branch\nat=1001\n"
	run.cb({ status = 1, stdout = "id=9-1\n", stderr = "" })
	local failed = Update.view(api, true)
	local failed_row = Update.settings_row(failed, {}, 1002)
	check(kind .. ": a failure shows its cause and the guide in the row", failed.phase == "failed"
		and string.find(texts(failed_row), "is not a clone of Simul's release branch", 1, true) ~= nil
		and acts(failed_row) == "update-guide,update-ok")
end

do
	Update.reset()
	local api = fake("1.2.3")
	api.runtime.os = "linux"
	local env: { [string]: string } = { HOME = "/home/me", XDG_CONFIG_HOME = "", XDG_RUNTIME_DIR = "" }
	api.getenv = function(name: string): string? return env[name] end
	Update.tick(api, 1000, true)
	answer(api, "current=1.2.3\nkind=url\ntag=v1.3.0\nanswer=yes\n")
	local function instance(label: string, config: string, socket: string)
		local _, _, command = Update.act(api, "update-copy", 1001)
		check("Linux Copy: " .. label, command ~= nil
			and string.find(command, " TERN_CONFIG_DIR=" .. config .. " TERN_DAEMON_SOCKET=" .. socket .. " ", 1, true) ~= nil, command)
	end
	instance("empty XDG paths use HOME", "/home/me/.config/tern", "/home/me/.config/tern/daemon.sock")
	env.XDG_CONFIG_HOME = "/cfg"
	instance("the socket defaults to the config folder", "/cfg/tern", "/cfg/tern/daemon.sock")
	env.TERN_CONFIG_DIR = "/custom"
	env.XDG_RUNTIME_DIR = "/run"
	instance("the runtime folder takes precedence for the socket only", "/custom", "/run/tern/daemon.sock")
	env.TERN_DAEMON_SOCKET = "/other.sock"
	instance("explicit Tern paths win over XDG", "/custom", "/other.sock")
end

-- The setting off.
do
	Update.reset()
	local api = fake("1.2.3")
	check("off: no check", not Update.tick(api, 1000, false) and #api.runs == 0)
	check("off: the row says it has not checked", Update.view(api, false).phase == "off")
	Update.act(api, "update-check", 1001)
	check("off: Check now still asks", #api.runs == 1)
	answer(api, "current=1.2.3\nkind=install\nsource=/rel\ntag=v1.3.0\nanswer=yes\n")
	local view = Update.view(api, false)
	check("off: no notice", view.phase == "available" and Update.notice(view, false) == nil)
	check("off: no daily check later", (function() Update.tick(api, 1000 + 2 * DAY, false) return #api.runs == 1 end)())
end

-- The phone never checks.
do
	Update.reset()
	local api = fake()
	api.runtime.os = "ios"
	check("iOS: no check", not Update.tick(api, 1000, true) and #api.runs == 0 and Update.view(api, true).phase == "none")
	local row = Update.settings_row(Update.view(api, true), {}, 1001)
	check("iOS: the row gives Mac status without buttons", acts(row) == "" and texts(row) == "Simul 1.2.3 | Updates run on the Mac")
end

-- A test remote reaches the script.
do
	Update.reset()
	local api = fake()
	api.getenv = function(name: string): string? return if name == "SIMUL_UPDATE_REMOTE" then "/tmp/remote.git" else nil end
	Update.tick(api, 1000, true)
	local env = api.runs[1].opts.env
	check("SIMUL_UPDATE_REMOTE passes to the script", env ~= nil and env.SIMUL_UPDATE_REMOTE == "/tmp/remote.git" and env.SIMUL_RELEASE_DIR == nil)
end

-- Two VMs (the daemon's and the app's copy share kv and files).
do
	Update.reset()
	local api = fake("1.2.3")
	api.store[Update.KEY] = { at = 1000, dir = DIR, kind = "install", source = "/rel", latest = "1.3.0", answer = "yes" }
	Update.tick(api, 1001, true)
	check("the idle VM offers Update", Update.view(api, true).phase == "available")
	api.files[DATA .. "/update-run.txt"] = "id=42-1002\nstate=running\nstep=pull\nversion=1.3.0\nfeed=0\nat=1002\nmessage=\n"
	check("the other VM's run redraws this one", Update.tick(api, 1003, true) and Update.view(api, true).phase == "running")
	api.store[Update.KEY] = { at = 1004, dir = DIR, kind = "install", source = "/rel", latest = "1.3.1", answer = "yes" }
	check("the other VM's check redraws this one", Update.tick(api, 1005, true))
end

-- A second Update while another run holds the lock (exit 3).
do
	Update.reset()
	local api = fake("1.2.3")
	api.store[Update.KEY] = { at = 1000, dir = DIR, kind = "install", source = "/rel", latest = "1.3.0", answer = "yes" }
	Update.act(api, "update-run", 1001)
	api.files[DATA .. "/update-run.txt"] = "id=42-999\nstate=running\nstep=install\nversion=1.3.0\nfeed=0\nat=999\nmessage=\n"
	api.runs[1].cb({ status = 3, stdout = "", stderr = "" })
	local view = Update.view(api, true)
	check("a busy run shows the other run, not a failure", view.phase == "running" and view.step == "install")
end

-- A process that ended while its file still said running.
do
	Update.reset()
	local api = fake("1.2.3")
	api.store[Update.KEY] = { at = 1000, dir = DIR, kind = "pull", source = DIR, latest = "1.3.0", answer = "yes" }
	Update.act(api, "update-run", 1001)
	api.files[DATA .. "/update-run.txt"] = "id=99-1001\nstate=running\nstep=pull\nversion=1.3.0\nfeed=1\nat=1001\nmessage=\n"
	api.runs[1].cb({ status = -1, stdout = "id=99-1001\n", stderr = "" })
	Update.tick(api, 1002, true)
	local view = Update.view(api, true)
	check("a killed run stays failed in this VM without changing the shared file", view.phase == "failed"
		and string.find(api.files[DATA .. "/update-run.txt"], "state=running", 1, true) ~= nil)
	-- A newer run started meanwhile: OK on the old row leaves its file.
	api.files[DATA .. "/update-run.txt"] = "id=100-1001\nstate=running\nstep=fetch\nversion=1.3.0\nfeed=0\nat=1001\nmessage=\n"
	api.files[DATA .. "/update-feed"] = ""
	Update.act(api, "update-ok", 1006)
	finish_clear(api)
	check("OK never removes a newer run's file", api.files[DATA .. "/update-run.txt"] ~= nil and api.files[DATA .. "/update-feed"] ~= nil)
end

local function with_update(latest: string, kind: string?): any
	Update.reset()
	local api = fake()
	api.store[Update.KEY] = { at = 1000, dir = DIR, kind = kind or "install", source = "/rel", latest = latest, answer = "yes" }
	return api
end

local NOTES = "## Changes in 1.2.5\n- **Latest fix.** More detail.\n- **Another fix.** Detail.\n"
	.. "## Changes in 1.2.4\n- **Earlier fix.** Detail.\n- **Fourth fix.** Detail.\n"
	.. "## Changes in 1.2.3\n- **Installed fix.** Detail.\n"

do
	local api = with_update("1.2.5")
	api.getenv = function(name: string): string? return if name == "SIMUL_UPDATE_NOTES_URL" then "file:///notes" else nil end
	Update.tick(api, 1001, true)
	Update.reset()
	Update.tick(api, 1002, true)
	local fetch = api.runs[1]
	check("the other VM sees the claim and does not fetch the same notes",
		api.store.update_notes_v1.claim_at == 1001 and #api.runs == 1
		and table.concat(fetch.argv, " ") == "/bin/sh " .. DIR .. "/tools/update.sh notes 1.2.5 1.2.3"
		and fetch.opts.timeout_ms == 15000 and fetch.opts.env.SIMUL_UPDATE_NOTES_URL == "file:///notes")
	answer(api, NOTES)
	check("a notes answer redraws the available row", Update.tick(api, 1003, true))
	local row = Update.settings_row(Update.view(api, true), {}, 1003)
	check("the row shows three summaries after the title", string.find(texts(row),
		"Simul 1.2.5 is available | · Latest fix. | · Another fix. | · Earlier fix. | Takes about", 1, true) ~= nil)
	Update.reset()
	Update.tick(api, 1004, true)
	check("a new VM reads the same notes without fetching", texts(Update.settings_row(Update.view(api, true), {}, 1004)) == texts(row)
		and #api.runs == 1)
	Update.reset()
	api.files[DIR .. "/plugin.toml"] = 'schema = 1\nversion = "1.2.4"\n'
	check("an intermediate install hides the old summary", Update.view(api, true).notes == nil)
	Update.tick(api, 1005, true)
	answer(api, NOTES)
	local lines = Update.view(api, true).notes
	check("the new summary excludes changes already installed", lines ~= nil and table.concat(lines, "|") == "Latest fix.|Another fix.")
end

do
	local api = with_update("1.2.5")
	local before = texts(Update.settings_row(Update.view(api, true), {}, 1000))
	Update.tick(api, 1001, true)
	api.runs[1].cb({ status = 1, stdout = NOTES, stderr = "" })
	Update.tick(api, 1002, true)
	local row = Update.settings_row(Update.view(api, true), {}, 1002)
	check("a notes failure adds no lines and leaves the link", texts(row) == before
		and acts(row) == "update-notes,update-skip,update-run" and #api.runs == 1)
	local retry_at = api.store.update_notes_v1.retry_at
	Update.reset()
	Update.tick(api, retry_at - 1, true)
	check("the failed download survives reload and waits six hours", retry_at >= 1001 + 6 * 3600 and #api.runs == 1)
	Update.tick(api, retry_at, true)
	check("the same version can fetch notes again when the cooldown ends", #api.runs == 2 and api.runs[2].argv[4] == "1.2.5")
	api.runs[2].cb({ status = 1, stdout = "", stderr = "" })
	api.store[Update.KEY].latest = "1.2.6"
	Update.tick(api, retry_at + 1, true)
	check("a new version can fetch its own notes after a failure", #api.runs == 3 and api.runs[3].argv[4] == "1.2.6")
end

do
	local api = with_update("1.2.5")
	Update.tick(api, 1001, true)
	api.store[Update.KEY].latest = "1.2.6"
	Update.tick(api, 1002, true)
	answer(api, "## Changes in 1.2.6\n- **New fix.** Detail.\n")
	api.runs[1].cb({ status = 0, stdout = NOTES, stderr = "" })
	Update.reset()
	Update.tick(api, 1003, true)
	local lines = Update.view(api, true).notes
	check("a late answer does not replace the newer notes", #api.runs == 2 and lines ~= nil and lines[1] == "New fix.")
end

do
	local api = with_update("1.2.5")
	Update.tick(api, 1001, true)
	Update.reset()
	Update.tick(api, 1001 + Update.CLAIM_S, true)
	api.runs[1].cb({ status = 0, stdout = NOTES, stderr = "" })
	check("an answer from a lapsed claim does not take over a fresh claim",
		#api.runs == 2 and Update.view(api, true).notes == nil)
	answer(api, NOTES)
	local lines = Update.view(api, true).notes
	check("the new claim can publish release notes", lines ~= nil and lines[1] == "Latest fix.")
end

for _, case in {
	{ name = "major", latest = "2.0.0", notes = true },
	{ name = "busy", busy = true, notes = true },
	{ name = "skipped", skipped = true },
	{ name = "checks off", off = true },
	{ name = "auto off", auto_off = true, notes = true },
	{ name = "linked", kind = "none" },
	{ name = "iOS", ios = true },
} do
	local latest = case.latest or "1.2.5"
	local api = with_update(latest, case.kind)
	if case.skipped then Update.act(api, "update-skip", 1000) end
	if case.ios then api.runtime.os = "ios" end
	local _, _, start_auto = Update.tick(api, 1001, not case.off, not case.auto_off, case.busy == true)
	check(case.name .. " does not start an automatic update", start_auto == nil)
	check(case.name .. " only fetches notes when eligible", #api.runs == (if case.notes then 1 else 0)
		and (not case.notes or api.runs[1].argv[3] == "notes"))
	if case.busy then
		local _, _, after = Update.tick(api, 1002, true, true, false)
		check("the same patch is ready after the roster stops being busy", after == latest)
	end
end

do
	local api = with_update("1.2.5")
	local path = DATA .. "/update-run.txt"
	local _, _, start_auto = Update.tick(api, 1001, true, true, false)
	check("an available patch waits for the roster to save", start_auto == "1.2.5" and #api.runs == 1 and api.runs[1].argv[3] == "notes")
	Update.act(api, "update-auto", 1001, start_auto)
	Update.act(api, "update-auto", 1002, start_auto)
	local run = api.runs[2]
	check("auto starts the normal run in automatic mode without a KV claim",
		#api.runs == 2 and run.argv[3] == "run" and run.argv[8] == "1.2.5" and run.opts.env.SIMUL_UPDATE_AUTO == "1"
		and api.store.update_auto_v1 == nil and Update.view(api, true).phase == "running")
	api.files[DATA .. "/update-auto"] = "1.2.4\n1.2.5\n1.2.6\n"
	api.files[path] = "id=55-1001\nstate=failed\nstep=fetch\nversion=1.2.5\nfeed=0\nat=1001\nmessage=The download failed\nauto=1\n"
	api.runs[2].cb({ status = 1, stdout = "", stderr = "" })
	local failed = Update.view(api, true)
	check("an automatic failure has the normal notice and retry",
		Update.notice(failed, true) ~= nil and acts(Update.settings_row(failed, {}, 1002)) == "update-retry,update-ok")
	Update.act(api, "update-ok", 1003)
	finish_clear(api)
	Update.tick(api, 1004, true, true, false)
	answer(api, "kind=install\nsource=/rel\ntag=v1.2.5\nanswer=yes\n")
	Update.reset()
	local _, _, repeated = Update.tick(api, 1005, true, true, false)
	check("an automatic failure never runs again for that patch after dismissal and reload", repeated == nil)
	Update.act(api, "update-run", 1006)
	check("the shell claim does not block a manual run", api.runs[4].opts.env.SIMUL_UPDATE_AUTO == "0")
	api.files[DIR .. "/plugin.toml"] = '\nversion = "1.2.5"\n'
	api.files[path] = "id=56-1007\nstate=done\nstep=done\nversion=1.2.5\nfeed=0\nat=1007\nmessage=\nauto=0\n"
	Update.reset()
	Update.tick(api, 1008, true, true, false)
	finish_clear(api)
	local _, manual_notice = Update.tick(api, 1009, true, true, false)
	check("a later manual run for that patch does not say it ran automatically", manual_notice == "Updated to Simul 1.2.5")
end

-- A failed run nobody dismissed must not stop the daily check for good.
for _, case in {
	{ name = "an automatic failure", auto = "1", on = true, age = DAY, clears = 1 },
	{ name = "an automatic failure younger than a day", auto = "1", on = true, age = DAY - 1, clears = 0 },
	{ name = "a manual failure", auto = "0", on = true, age = DAY, clears = 0 },
	{ name = "an automatic failure with automatic updates off", auto = "1", on = false, age = DAY, clears = 0 },
} do
	local api = with_update("1.2.5")
	local path = DATA .. "/update-run.txt"
	api.files[DATA .. "/update-auto"] = "1.2.5\n"
	api.files[path] = "id=61-1001\nstate=failed\nstep=verify\nversion=1.2.5\nfeed=0\nat=1001\nmessage=Simul 1.2.5 did not start\nauto=" .. case.auto .. "\n"
	local later = 1001 + case.age
	Update.tick(api, later, true, case.on, false)
	check(case.name .. " clears after a day only when it blocks automatic updates", #api.clears == case.clears)
	if case.clears == 1 then
		finish_clear(api)
		Update.tick(api, later + 1, true, true, false)
		check("the daily check runs again after the failure expires", api.runs[#api.runs].argv[3] == "check")
		answer(api, "kind=install\nsource=/rel\ntag=v1.2.5\nanswer=yes\n")
		local _, _, same = Update.tick(api, later + 2, true, true, false)
		check("the version that failed does not install itself again", same == nil)
		api.store[Update.KEY].latest = "1.2.6"
		local _, _, next_version = Update.tick(api, later + 3, true, true, false)
		check("a newer version installs itself after the failure expires", next_version == "1.2.6")
	end
end

do
	local api = with_update("1.2.5")
	api.files[DATA .. "/update-auto"] = "1.2.4\n1.2.50\n"
	local _, _, ready = Update.tick(api, 1001, true, true, false)
	check("only a complete matching version line blocks an attempt", ready == "1.2.5")
	Update.act(api, "update-auto", 1001, ready)
	local path = DATA .. "/update-run.txt"
	api.files[path] = "id=98-1001\nstate=running\nstep=fetch\nversion=1.2.5\nat=1001\nauto=1\n"
	Update.tick(api, 1002, true, true, true)
	api.files[path] = nil
	api.runs[2].cb({ status = 5, stdout = "id=98-1001\n", stderr = "" })
	local redraw, notice, while_busy = Update.tick(api, 1003, true, true, true)
	local view = Update.view(api, true)
	check("a deferred update redraws as available without a failure or completion",
		redraw and view.phase == "available" and view.message == nil and notice == nil and while_busy == nil)
	local _, _, after = Update.tick(api, 1004, true, true, false)
	Update.act(api, "update-auto", 1004, after)
	check("the same version starts again once the roster is idle",
		after == "1.2.5" and #api.runs == 3 and api.runs[3].argv[8] == "1.2.5" and Update.view(api, true).phase == "running")
end

do
	local api = with_update("1.2.5")
	local _, _, start_auto = Update.tick(api, 1001, true, true, false)
	Update.act(api, "update-auto", 1001, start_auto)
	api.files[DIR .. "/plugin.toml"] = '\nversion = "1.2.5"\n'
	api.files[DATA .. "/update-run.txt"] = "id=57-1002\nstate=done\nstep=done\nversion=1.2.5\nfeed=0\nat=1002\nmessage=\nauto=1\n"
	Update.reset()
	Update.tick(api, 1003, true, true, false)
	finish_clear(api)
	local _, completion = Update.tick(api, 1004, true, true, false)
	local _, repeated = Update.tick(api, 1005, true, true, false)
	check("the new VM announces the automatic update only once", completion == "Updated to Simul 1.2.5 automatically" and repeated == nil)
end

do
	local api = with_update("1.2.5")
	Update.act(api, "update-auto", 1001)
	api.runs[1].cb({ status = 4, stdout = "", stderr = "" })
	local _, completion, repeated = Update.tick(api, 1002, true, true, false)
	check("a rejected auto claim returns to available and is not retried",
		Update.view(api, true).phase == "available" and completion == nil and repeated == nil and #api.clears == 0)
end

-- A failed run from a clock that was ahead does not wait for that time.
do
	local api = with_update("1.2.5")
	api.files[DATA .. "/update-run.txt"] = "id=62-9000\nstate=failed\nstep=verify\nversion=1.2.5\nfeed=0\nat=9000\nmessage=Simul 1.2.5 did not start\nauto=1\n"
	Update.tick(api, 1001, true, true, false)
	check("an automatic failure with a future time is cleared", #api.clears == 1 and api.clears[1].argv[5] == "62-9000")
end

-- A failure before the run file exists is this VM's alone.
for _, how in { "no Tern command", "no run ID", "spawn error" } do
	local api = with_update("1.2.5")
	local _, _, ready = Update.tick(api, 1001, true, true, false)
	local spawn = api.process.run
	if how == "no Tern command" then api.store.cli = nil end
	if how == "spawn error" then api.process.run = function() error("spawn failed") end end
	Update.act(api, "update-auto", 1001, ready)
	if how == "no run ID" then api.runs[#api.runs].cb({ status = 1, stdout = "", stderr = "" }) end
	api.process.run = spawn
	local before = #api.runs
	Update.tick(api, 1001 + DAY - 1, true, true, false)
	check("an automatic failure before the file stays for a day (" .. how .. ")",
		Update.view(api, true).phase == "failed" and #api.runs == before)
	local redraw = Update.tick(api, 1001 + DAY, true, true, false)
	check("it expires and the daily check starts (" .. how .. ")",
		redraw and Update.view(api, true).phase == "checking" and api.runs[#api.runs].argv[3] == "check" and #api.clears == 0)
	answer(api, "kind=install\nsource=/rel\ntag=v1.2.5\nanswer=yes\n")
	local _, _, same = Update.tick(api, 1002 + DAY, true, true, false)
	check("the version that failed before the file does not install itself again (" .. how .. ")", same == nil)
end

do
	local api = with_update("1.2.5")
	api.store.cli = nil
	Update.act(api, "update-run", 1001)
	Update.tick(api, 1001 + DAY, true, true, false)
	check("a manual failure before the file does not expire", Update.view(api, true).phase == "failed" and #api.runs == 0)
end

-- A clear that fails (a read-only data folder) waits before the next try.
for _, case in {
	{ name = "a finished run", state = "done", auto = "0" },
	{ name = "an expired failure", state = "failed", auto = "1" },
} do
	local api = with_update("1.2.5")
	api.files[DATA .. "/update-run.txt"] = "id=63-1\nstate=" .. case.state .. "\nstep=verify\nversion=1.2.5\nfeed=0\nat=1001\nmessage=\nauto=" .. case.auto .. "\n"
	local start = 1001 + DAY
	local function tick(at: number) Update.tick(api, at, true, true, false) end
	local function fail_clear() table.remove(api.clears, 1).cb({ status = 3, stdout = "", stderr = "" }) end
	tick(start)
	fail_clear()
	tick(start + 1)
	tick(start + Update.CLEAR_RETRY_S - 1)
	check("a failed clear is not repeated within 10 minutes (" .. case.name .. ")", #api.clears == 0)
	tick(start + Update.CLEAR_RETRY_S)
	check("it is tried again after 10 minutes (" .. case.name .. ")", #api.clears == 1)
	fail_clear()
	Update.act(api, "update-ok", start + Update.CLEAR_RETRY_S + 1)
	check("Dismiss clears at once during the wait (" .. case.name .. ")", #api.clears == 1)
end

do
	local api = with_update("1.2.5")
	api.files[DATA .. "/update-run.txt"] = "id=64-1\nstate=done\nstep=done\nversion=1.2.5\nfeed=0\nat=1001\nmessage=\nauto=0\n"
	api.files[DATA .. "/update.lock"] = ""
	Update.tick(api, 1001, true)
	finish_clear(api)
	api.files[DATA .. "/update.lock"] = nil
	Update.tick(api, 1002, true)
	check("a clear that met a held lock waits a moment", #api.clears == 0)
	Update.tick(api, 1001 + Update.CLEAR_LOCKED_S, true)
	check("then it is tried again", #api.clears == 1)
end

-- A finished run can carry a warning: a Spheres link that did not move.
do
	local api = with_update("1.3.0")
	local path = DATA .. "/update-run.txt"
	api.files[path] = "id=65-1\nstate=done\nstep=done\nversion=1.3.0\nfeed=0\nat=1001\nmessage=Simul cannot move a Spheres link\nauto=1\n"
	Update.tick(api, 1001, true)
	finish_clear(api)
	local _, completion = Update.tick(api, 1002, true)
	check("the completion notice shows the run's message after the version",
		completion == "Updated to Simul 1.3.0 automatically; Simul cannot move a Spheres link", completion)
	api.files[path] = "id=66-1\nstate=done\nstep=done\nversion=1.3.0\nfeed=1\nat=1003\nmessage=Simul cannot move a Spheres link\nauto=0\n"
	Update.tick(api, 1003, true)
	check("a feed run shows the message in its row",
		string.find(texts(Update.settings_row(Update.view(api, true), {}, 1003)), "Simul cannot move a Spheres link", 1, true) ~= nil)
end

-- The new version moves Spheres' links on its first start.
for _, kind in { "install", "manual", "url" } do
	local api = with_update("1.2.3", kind)
	Update.tick(api, 1001, false)
	local links = api.links[1]
	check(kind .. ": the first tick moves the links of this copy",
		#api.links == 1 and table.concat(links.argv, " ") == "/bin/sh " .. DIR .. "/tools/spheres-links.sh " .. DIR)
	Update.tick(api, 1002, false)
	Update.reset() -- the other VM, same kv
	Update.tick(api, 1003, false)
	check(kind .. ": no second run while the first is in flight", #api.links == 1)
	links.cb({ status = 0, stdout = "", stderr = "" })
	Update.reset()
	Update.tick(api, 1001 + 2 * DAY, false)
	check(kind .. ": once per version", #api.links == 1)
	api.files[DIR .. "/plugin.toml"] = '\nversion = "1.2.4"\n'
	Update.reset()
	Update.tick(api, 1002 + 2 * DAY, false)
	check(kind .. ": the next version runs it again", #api.links == 2)
end

do
	local api = with_update("1.2.3")
	Update.tick(api, 1001, false)
	api.links[1].cb({ status = 1, stdout = "", stderr = "cannot move /Users/me/.local/bin/simul\n" })
	Update.reset()
	local _, completion = Update.tick(api, 1001 + DAY - 1, false)
	check("a failed link move is logged without a notice and not retried the same day",
		#api.links == 1 and #api.warnings == 1 and completion == nil and Update.notice(Update.view(api, false), false) == nil)
	Update.tick(api, 1001 + DAY, false)
	check("a failed link move is tried again the next day", #api.links == 2)
end

for _, case in {
	{ name = "a pull copy", kind = "pull" },
	{ name = "a linked copy", kind = "none" },
	{ name = "a release folder", kind = "install", managed = true },
	{ name = "iOS", kind = "install", ios = true },
	{ name = "another folder's record", kind = "install", dir = "/elsewhere" },
	{ name = "no record", kind = "install", missing = true },
} do
	local api = with_update("1.2.3", case.kind)
	if case.managed then
		api.files[DIR .. "/.tern-release.json"] = '{ "source": "/src/simul" }'
		api.files["/src/simul"] = ""
	end
	if case.ios then api.runtime.os = "ios" end
	if case.dir then api.store[Update.KEY].dir = case.dir end
	if case.missing then api.store[Update.KEY] = nil end
	Update.tick(api, 1001, false)
	check("no link move for " .. case.name, #api.links == 0)
end

T.done()
