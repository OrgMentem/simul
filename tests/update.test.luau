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
	local api: any = { runs = {}, files = {}, store = {}, removed = {} }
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
		write = function(path: string, text: string)
			api.files[path] = text
		end,
		remove = function(path: string)
			api.files[path] = nil
			table.insert(api.removed, path)
		end,
	}
	api.process = {
		run = function(argv: { string }, opts: any, cb: (any) -> ())
			table.insert(api.runs, { argv = argv, opts = opts, cb = cb })
		end,
	}
	return api
end

local function answer(api: any, stdout: string)
	local run = api.runs[#api.runs]
	run.cb({ status = 0, stdout = stdout, stderr = "" })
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
	local row = Update.settings_row(view, {})
	check("the row offers Update and the release notes", acts(row) == "update-notes,update-run", acts(row))
	local _, url = Update.act(api, "update-notes", 1001)
	check("the release notes link names the tag", url == "https://github.com/OrgMentem/simul/releases/tag/v1.3.0", url)
	Update.tick(api, 1000 + DAY - 1, true)
	check("no second check the same day", #api.runs == 1)
	Update.tick(api, 1000 + DAY, true)
	check("a day later it checks again", #api.runs == 2)

	-- Update: the run, its progress and its end.
	answer(api, "current=1.2.3\nkind=install\nsource=/rel\ntag=v1.3.0\nanswer=yes\n")
	Update.act(api, "update-run", 2000)
	local run = api.runs[3]
	check("Update runs the documented steps for the kind",
		run ~= nil and run.argv[3] == "run" and run.argv[4] == "install" and run.argv[5] == "/rel" and run.argv[6] == DATA and run.argv[7] == "/bin/tern" and run.argv[8] == "1.3.0")
	check("Update shows progress at once", Update.view(api, true).phase == "running")
	api.files[DATA .. "/update-run.txt"] = "state=running\nstep=install\nversion=1.3.0\nfeed=0\nat=2000\nmessage=\n"
	check("a progress step redraws", Update.tick(api, 2001, true) and Update.view(api, true).step == "install")
	check("no check while it runs", #api.runs == 3)
	api.files[DATA .. "/update-run.txt"] = "state=done\nstep=done\nversion=1.3.0\nfeed=1\nat=2000\nmessage=\n"
	run.cb({ status = 0, stdout = "", stderr = "" })
	local done = Update.view(api, true)
	check("the end shows", done.phase == "done" and done.feed)
	local text = texts(Update.settings_row(done, { "LEDGER: import", "API: docs" }))
	check("a new feed names the omp sessions to restart", string.find(text, "Restart these omp sessions to load the new feed: LEDGER: import, API: docs", 1, true) ~= nil, text)
	check("a new feed raises the notice", Update.notice(done, true) ~= nil)
	Update.act(api, "update-ok", 2002)
	check("OK clears the run file", api.files[DATA .. "/update-run.txt"] == nil and Update.view(api, true).phase ~= "done")
end

-- The plugin reloads during its own install: the new VM reads the file.
do
	Update.reset()
	local api = fake("1.3.0")
	api.store[Update.KEY] = { at = 1000, dir = DIR, kind = "install", source = "/rel", current = "1.2.3", latest = "1.3.0", answer = "yes" }
	api.files[DATA .. "/update-run.txt"] = "state=running\nstep=install\nversion=1.3.0\nfeed=0\nat=2000\nmessage=\n"
	Update.tick(api, 2001, true)
	check("a new VM picks up the running update", Update.view(api, true).phase == "running")
	api.files[DATA .. "/update-run.txt"] = "state=done\nstep=done\nversion=1.3.0\nfeed=0\nat=2000\nmessage=\n"
	Update.tick(api, 2002, true)
	local view = Update.view(api, true)
	check("and its end", view.phase == "done" and not view.feed)
	check("no notice without a new feed", Update.notice(view, true) == nil)
	Update.act(api, "update-ok", 2003)
	check("after OK the new version is current", Update.view(api, true).phase == "current")
end

-- A run file left running by a process that stopped.
do
	Update.reset()
	local api = fake()
	api.files[DATA .. "/update-run.txt"] = "state=running\nstep=fetch\nversion=1.3.0\nfeed=0\nat=100\nmessage=\n"
	Update.tick(api, 100 + Update.STALE_S + 1, true)
	local view = Update.view(api, true)
	check("a stale run reads as failed", view.phase == "failed" and view.message == "The update stopped before it finished")
	check("a stale run is written back as failed", string.find(api.files[DATA .. "/update-run.txt"], "state=failed", 1, true) ~= nil)
	api.files[DATA .. "/update-feed"] = ""
	Update.act(api, "update-ok", 100 + Update.STALE_S + 2)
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
	check("the row offers Check now", acts(Update.settings_row(view, {})) == "update-check")
	Update.act(api, "update-run", 1001)
	check("Update does nothing when current", #api.runs == 1)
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
	check("no answer waits a day", (function() Update.tick(quiet, 1000 + 60, true) return #quiet.runs == 1 end)())
	Update.reset()
	local broken = fake()
	broken.process.run = function() error("spawn failed") end
	Update.tick(broken, 1000, true)
	check("a check that cannot start is stored and waits a day", broken.store[Update.KEY] ~= nil and broken.store[Update.KEY].at == 1000)
end

-- A failed pull and a wrong plugin ID, from the run file.
for _, case in { { "pull", "The pull failed: fatal: Not possible to fast-forward, aborting." }, { "check", "The new release is not Simul: its plugin ID differs" } } do
	Update.reset()
	local api = fake("1.2.3")
	api.store[Update.KEY] = { at = 1000, dir = DIR, kind = "pull", source = DIR, latest = "1.3.0", answer = "yes" }
	Update.act(api, "update-run", 1001)
	api.files[DATA .. "/update-run.txt"] = "state=failed\nstep=" .. case[1] .. "\nversion=1.3.0\nfeed=0\nat=1001\nmessage=" .. case[2] .. "\n"
	api.runs[1].cb({ status = 1, stdout = "", stderr = "" })
	local view = Update.view(api, true)
	check("a failed " .. case[1] .. " shows its error", view.phase == "failed" and view.message == case[2], view.message)
	local text = texts(Update.settings_row(view, {}))
	check("the error sits in the row (" .. case[1] .. ")", string.find(text, case[2], 1, true) ~= nil)
	check("a failure raises the notice (" .. case[1] .. ")", Update.notice(view, true) ~= nil)
	Update.act(api, "update-ok", 1002)
	Update.tick(api, 1003, true)
	check("OK after a failure checks again (" .. case[1] .. ")", #api.runs == 2 and api.runs[2].argv[3] == "check")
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

-- Linked and tern-release copies: no check.
do
	Update.reset()
	local api = fake("1.2.3")
	Update.tick(api, 1000, true)
	answer(api, "current=1.2.3\nkind=none\n")
	local view = Update.view(api, true)
	check("a linked or tern-release copy is never offered an update", view.phase == "none" and Update.notice(view, true) == nil)
	check("its row offers no Update, only Check now", acts(Update.settings_row(view, {})) == "update-check")
end

-- A copy from a Git URL, or one whose release folder is missing.
for _, kind in { "url", "manual" } do
	Update.reset()
	local api = fake("1.2.3")
	Update.tick(api, 1000, true)
	answer(api, "current=1.2.3\nkind=" .. kind .. "\ntag=v1.3.0\nanswer=yes\n")
	local view = Update.view(api, true)
	check(kind .. ": the notice shows", view.phase == "available" and Update.notice(view, true) ~= nil)
	check(kind .. ": the guide instead of Update", acts(Update.settings_row(view, {})) == "update-notes,update-guide")
	Update.act(api, "update-run", 1001)
	check(kind .. ": Update never runs", #api.runs == 1)
	local _, url = Update.act(api, "update-guide", 1001)
	check(kind .. ": the guide link", url == Update.GUIDE)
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
	api.files[DATA .. "/update-run.txt"] = "state=running\nstep=pull\nversion=1.3.0\nfeed=0\nat=1002\nmessage=\n"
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
	api.files[DATA .. "/update-run.txt"] = "state=running\nstep=install\nversion=1.3.0\nfeed=0\nat=999\nmessage=\n"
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
	api.files[DATA .. "/update-run.txt"] = "state=running\nstep=pull\nversion=1.3.0\nfeed=1\nat=1001\nmessage=\n"
	api.runs[1].cb({ status = 143, stdout = "", stderr = "" })
	Update.tick(api, 1002, true)
	local view = Update.view(api, true)
	check("an early end is written back as failed, so polls keep it", view.phase == "failed" and string.find(api.files[DATA .. "/update-run.txt"], "state=failed", 1, true) ~= nil)
	-- A newer run started meanwhile: OK on the old row leaves its file.
	api.files[DATA .. "/update-run.txt"] = "state=running\nstep=fetch\nversion=1.3.0\nfeed=0\nat=1005\nmessage=\n"
	api.files[DATA .. "/update-feed"] = ""
	Update.act(api, "update-ok", 1006)
	check("OK never removes a newer run's file", api.files[DATA .. "/update-run.txt"] ~= nil and api.files[DATA .. "/update-feed"] ~= nil)
end

T.done()
