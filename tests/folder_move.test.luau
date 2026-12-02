local Move = require("../lib/folder_move")
local Keys = require("../lib/move_keys")
local Kv = require("../lib/kv")
local Restart = require("../lib/restart")

local FROM, TO, PROFILE = "/tmp/one", "/tmp/projects/one", "/tmp/profile"
local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local function agent(pane, state)
	return { pane = pane, owner = "main", session = "s-" .. pane, state = state or "idle", title = "Agent " .. pane,
		file = PROFILE .. "/sessions/prj/2026_s-" .. pane .. ".jsonl", cwd = FROM .. "/sub", profile = PROFILE,
		pid = 100 + pane, started = 123, kind = "direct", argv = { "omp", "--debug" } }
end

local function harness()
	local h = { time = 0, serial = 0, agents = { agent(3) }, calls = {}, plan_id = "disk-sha", expect = "success" }
	local function log(name, ...)
		table.insert(h.calls, { name, ... })
	end
	local function id() h.serial += 1; return tostring(h.serial) end
	local function jobs(r)
		return { exec_id = r.id, id = r.plan.id, from = r.plan.from, to = r.plan.to,
			outcome = h.expect, done = if h.expect == "success" then { "omp" } else {},
			marker = TO .. "/.project-move-incomplete.json", failed = h.disk_fail }
	end
	local io = {
		load = function() return copy(h.view) end,
		save = function(view) h.view = copy(view) end,
		receive = function() local req = h.req; h.req = nil; return req end,
		cancelled = function(gen) return h.req and h.req.op == "cancel" and h.req.generation == gen end,
		now = function() return h.time end,
		id = id,
		hash = function(text) return text end,
		scan = function(_, done)
			local agents = {}
			for _, a in h.agents do if not a.stopped then table.insert(agents, copy(a)) end end
			local runs = if h.run and not h.run.stopped then { copy(h.run) } else {}
			if h.hold_scan then h.scan_result = function() done({ agents = agents, runs = runs, shells = {} }) end
			else done({ agents = agents, runs = runs, shells = {} }) end
		end,
		plan = function(_, done) done({ id = h.plan_id, from = FROM, to = TO, omp_profile = PROFILE }) end,
		fenced = function() return h.no_fence ~= true end,
		stop_agent = function(r, entry, done)
			assert(h.view.active.phase == "stopping" and h.view.active.id == r.id)
			for _, a in h.agents do
				if a.pane ~= entry.pane then continue end
				if a.state ~= "idle" then return done("refused", "The agent is not idle") end
				assert(entry.session == a.session and entry.file == a.file and entry.started == a.started)
				assert(h.view.active.agents[1].stop == "intent" or h.view.active.agents[2].stop == "intent")
				a.stopped = true
				log("stop", entry.pane)
				if h.lose_stop then h.lost_receipt = entry.pane; return end
				return done("stopped")
			end
			done("refused")
		end,
		stop_run = function(_, entry, done)
			assert(h.run.owner == entry.owner and h.run.pane == entry.pane and h.agents[1].stopped)
			log("stop_run")
			h.run.stopped = true
			done("stopped")
		end,
		recover_stop = function(_, entry, _, done)
			done(if h.lost_receipt == entry.pane then "stopped" else "uncertain")
		end,
		rescan = function(_, done)
			log("rescan")
			for _, a in h.agents do if not a.stopped then return done(false, "A newcomer made the plan stale") end end
			assert(h.run == nil or h.run.stopped)
			done(true)
		end,
		apply = function(r, done)
			assert(h.view.active.phase == "moving" and h.view.active.dispatched)
			log("apply", r.id)
			h.journal = jobs(r)
			if not h.lose_apply then done(h.journal) end
		end,
		status = function(_, done) log("status"); done({ live = h.live, journal = copy(h.journal) }) end,
		keys = function(_, done) log("keys"); done({}) end,
		resume_agent = function(r, entry, moved, prior, done)
			assert(entry.stop == "stopped")
			assert(h.view.active.phase == "resuming")
			local target = if moved then Keys.path(entry.cwd, r.from, r.to) else entry.cwd
			if prior then
				assert(h.adopted == entry.session, "a lost callback must not permit another launch")
				log("adopt", target, entry.session)
			else
				log("resume", target, entry.session)
				if h.lose_resume then h.adopted = entry.session; return end
			end
			done(true)
		end,
		resume_run = function(r, entry, moved, prior, done)
			assert(h.count("resume") == 1 and not prior)
			log("resume_run", if moved then Keys.path(entry.cwd, r.from, r.to) else entry.cwd)
			done(true)
		end,
		retry = function(r, change, done)
			assert(change == "link:x")
			log("retry", change)
			local result = jobs(r)
			result.failed, result.done = {}, { "omp", "link:x" }
			done(result)
		end,
		check = function(r, done) done({ id = r.plan.id, found = {} }) end,
	}
	function h.reload() h.coordinator = Move.new(io) end
	function h.tick(n)
		for _ = 1, n or 1 do h.time += 3100; h.coordinator.tick() end
	end
	function h.ask(op, payload)
		local req = copy(payload or {})
		req.op, req.token = op, id()
		h.req = req
		h.tick()
	end
	function h.open()
		h.ask("open", { ctx = { from = FROM, to = TO, project = "one", sphere = "work", projects = {} } })
		assert(h.view.sheet.phase == "planned")
		return h.view.sheet
	end
	function h.confirm(op)
		h.ask(op or "confirm", { digest = h.view.sheet.digest, generation = h.view.sheet.generation })
	end
	function h.count(name)
		local n = 0
		for _, call in h.calls do if call[1] == name then n += 1 end end
		return n
	end
	function h.path(name)
		for _, call in h.calls do if call[1] == name then return call[2] end end
	end
	h.reload()
	return h
end

-- A planned sheet survives reload. Consent is bound to the current generation;
-- the CLI receives one apply and the pane resumes in the same subfolder.
do
	local h = harness()
	local p = h.open()
	h.reload()
	h.ask("confirm", { digest = p.digest, generation = "old" })
	assert(h.view.active == nil)
	h.confirm()
	h.tick(10)
	assert(h.view.records[1] and h.view.records[1].phase == "finished" and h.view.records[1].disk.outcome == "success",
		string.format("active=%s (%s) sheet=%s (%s) stops=%d applies=%d", tostring(h.view.active and h.view.active.phase), tostring(h.view.active and h.view.active.error),
			tostring(h.view.sheet and h.view.sheet.error), tostring(h.view.sheet and h.view.sheet.message), h.count("stop"), h.count("apply")))
	assert(h.count("apply") == 1 and h.count("stop") == 1 and h.count("keys") == 1)
	assert(h.path("resume") == TO .. "/sub")
	h.reload()
	h.tick(3)
	assert(h.count("apply") == 1 and h.count("resume") == 1)
end

-- A reload while waiting keeps the consent. Only the named working agent may
-- become idle. A cancel for the planned generation cannot cancel the wait.
do
	local h = harness()
	h.agents[1].state = "working"
	local p = h.open()
	h.confirm("wait")
	assert(h.view.active.phase == "waiting")
	local wait = h.view.active.generation
	h.reload()
	h.ask("cancel", { generation = p.generation })
	assert(h.view.active.generation == wait and h.count("stop") == 0)
	h.agents[1].state = "idle"
	h.tick(10)
	assert(h.count("apply") == 1 and h.count("resume") == 1)
end

do
	local h = harness()
	h.agents[1].state = "working"
	h.open(); h.confirm("wait")
	h.hold_scan = true
	h.agents[1].state = "idle"
	h.tick()
	h.ask("cancel", { generation = h.view.active.generation })
	h.scan_result()
	h.tick(3)
	assert(not h.view.active and not h.view.sheet and h.count("stop") == 0)
end

-- A newer agent changes consent, and a newcomer after stop aborts before apply.
do
	local h = harness()
	local plan = h.open()
	table.insert(h.agents, agent(4))
	h.confirm()
	assert(h.view.sheet.generation ~= plan.generation and h.count("stop") == 0)
	h.confirm(); h.tick(2)
	table.insert(h.agents, agent(5))
	h.tick(8)
	assert(h.count("apply") == 0 and h.count("resume") == 2 and h.path("resume") == FROM .. "/sub")
	assert(h.view.sheet.phase == "planned" and h.view.sheet.error == nil and h.view.sheet.message)
end

-- Stop checks current idle state. An untouched agent is never resumed.
do
	local h = harness()
	table.insert(h.agents, agent(4))
	h.open(); h.confirm(); h.tick()
	h.agents[2].state = "working"
	h.tick(8)
	assert(h.count("apply") == 0 and h.count("resume") == 1 and h.path("resume") == FROM .. "/sub")
end

-- Reconcile a lost stop receipt and roll back only the stopped agent.
do
	local h = harness()
	h.lose_stop = true
	h.open(); h.confirm(); h.tick()
	assert(h.view.active.phase == "stopping" and h.view.active.agents[1].stop == "intent")
	h.reload(); h.tick(8)
	assert(h.count("apply") == 0 and h.count("resume") == 1 and h.path("resume") == FROM .. "/sub")
end

-- The helper survives a reload. No callback is not permission to resume early
-- or re-run omp; when it ends, the coordinator reads the success journal.
do
	local h = harness()
	h.lose_apply = true
	h.open(); h.confirm(); h.tick(2)
	assert(h.view.active.phase == "moving")
	h.live = true
	h.reload(); h.tick(4)
	assert(h.count("apply") == 1 and h.count("resume") == 0 and h.count("keys") == 0)
	h.live = false
	h.tick(5)
	assert(h.count("resume") == 1 and h.count("status") >= 2)
end

-- When a resume callback disappears, adopt the verified replacement instead.
do
	local h = harness()
	h.lose_resume = true
	h.open(); h.confirm(); h.tick(5)
	assert(h.view.active.phase == "resuming" and h.view.active.agents[1].resume == "intent")
	h.reload(); h.tick(4)
	assert(h.count("apply") == 1 and h.count("keys") == 1 and h.count("resume") == 1 and h.count("adopt") == 1)
end

-- The journal decides the result, not the worker callback or a path alone.
do
	local h = harness()
	h.expect = "refused"
	h.open(); h.confirm(); h.tick(10)
	assert(h.count("keys") == 0 and h.path("resume") == FROM .. "/sub")

	h = harness()
	h.expect = "unknown"
	h.open(); h.confirm(); h.tick(9)
	assert(h.view.active.phase == "unknown" and h.view.active.disk.marker)
	h.reload(); h.tick(6)
	assert(h.count("apply") == 1 and h.count("resume") == 0 and h.count("keys") == 0)
end

-- Retry a disk change without reopening the execution or stopping agents.
do
	local h = harness()
	h.disk_fail = { { id = "link:x", why = "it changed" } }
	h.open(); h.confirm(); h.tick(8)
	local r = h.view.records[1]
	h.ask("retry", { id = r.id, change = "omp" })
	assert(h.count("retry") == 0)
	h.ask("retry", { id = r.id, change = "link:x" })
	assert(h.count("retry") == 1 and h.count("apply") == 1 and h.count("stop") == 1)
end

-- Preserve unrelated directories and destination values. Repeating a rebase
-- cannot overwrite a destination or drop history that has already moved.
do
	local data = {
		run_cmds_v1 = { [FROM .. "/sub"] = { "old" }, [TO .. "/sub"] = { "new" }, [FROM .. "_sibling"] = { "other" } },
		run_pins_v1 = { [FROM] = { "b", "a" } },
		probe_history_v1 = { schema = 1, projects = { [FROM] = { { at = 3, items = { ["f:" .. FROM .. "/AGENTS.md"] = 20 } } } } },
		probes_v1 = { schema = 1, projects = { [FROM] = { at = 3 }, [TO] = { at = 4 } } },
		settings = { primary = { one = FROM .. "/sub" }, logos = { one = FROM .. "/logo.svg" } },
	}
	local api = {
		kv = { get = function(k) return copy(data[k]) end, set = function(k, v) data[k] = copy(v) end },
		fs = { exists = function() return false end },
	}
	local move = { from = FROM, to = TO, project = "one", agents = {} }
	local errors = Keys.apply(api, move)
	assert(#errors == 1 and errors[1].file == TO .. "/sub")
	assert(data.run_cmds_v1[FROM .. "/sub"][1] == "old" and data.run_cmds_v1[TO .. "/sub"][1] == "new")
	assert(data.run_cmds_v1[FROM .. "_sibling"][1] == "other" and Kv.equal(data.run_pins_v1[TO], { "b", "a" }))
	assert(data.probes_v1.projects[FROM] == nil and data.probes_v1.projects[TO].at == 4)
	assert(data.probe_history_v1.projects[TO][1].items["f:" .. TO .. "/AGENTS.md"] == 20)
	assert(data.settings.primary.one == TO .. "/sub" and data.settings.logos.one == TO .. "/logo.svg")
	Keys.apply(api, move)
	assert(data.probe_history_v1.projects[TO][1].at == 3)
end

-- The other owner stops its own run before the rescan and starts it after
-- the agents. The run's command still uses the same subfolder.
do
	local h = harness()
	h.run = { id = "docs", pane = 6, owner = "2", cwd = FROM .. "/guide", label = "Docs", key = "docs", cmd = "serve" }
	h.open(); h.confirm(); h.tick(12)
	assert(h.count("stop_run") == 1 and h.count("resume_run") == 1)
	assert(h.path("resume_run") == TO .. "/guide")
end

-- The real pane adapter sends no signal for a changed session or working
-- state, and never types in the old shell when it starts the replacement.
do
	local p = agent(10)
	local signals, launched = {}, nil
	local cx = {
		procs = { signal = function(_, pid, signal)
			table.insert(signals, { pid, signal })
			return { signaled = true }
		end },
		layout = { split = function(_, pane, direction, options, reveal)
			assert(pane == p.pane and direction == "right" and not reveal.focus)
			launched = options
			return 20
		end },
		run = function() error("the shell must not receive text") end,
	}
	local other = copy(p)
	other.session = "s-other"
	assert(not Restart.stop(cx, p, other))
	other.session, other.state = p.session, "working"
	assert(not Restart.stop(cx, p, other))
	assert(#signals == 0 and Restart.stop(cx, p, p) and signals[1][1] == p.pid and signals[1][2] == "terminate")
	p.kind = "shell"
	local moved_file = PROFILE .. "/sessions/new/2026_s-10.jsonl"
	assert(Restart.resume(cx, p, moved_file, TO .. "/sub", { at_prompt = true }) == 20)
	assert(launched.cwd == TO .. "/sub" and string.find(launched.command, moved_file, 1, true))
	assert(not string.find(launched.command, p.file, 1, true))
end

print("folder move: consent, pane phases, reload, outcomes, retry and keys pass")
