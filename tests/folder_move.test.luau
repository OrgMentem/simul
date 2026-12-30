local Move = require("../lib/folder_move")
local Keys = require("../lib/move_keys")
local Kv = require("../lib/kv")
local Restart = require("../lib/restart")
local Window = require("../lib/folder_move_window")
local Simul = require("../lib/simul")
local Spheres = require("../lib/spheres")

local FROM, TO, PROFILE = "/tmp/one", "/tmp/projects/one", "/tmp/profile"
local protected = { __metatable = "protected" }
local function copy(value, meta)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v, meta) end
	return if meta then setmetatable(out, meta) else out
end

local function agent(pane, state)
	return { pane = pane, owner = "main", session = "s-" .. pane, state = state or "idle", title = "Agent " .. pane,
		file = PROFILE .. "/sessions/prj/2026_s-" .. pane .. ".jsonl", cwd = FROM .. "/sub", profile = PROFILE,
		pid = 100 + pane, started = 123, cwd_id = "1:10", kind = "direct", argv = { "omp", "--debug" } }
end

local function fake_kv()
	local data = {}
	local api = { kv = { get = function(k) return copy(data[k]) end, set = function(k, v) data[k] = copy(v) end } }
	require("./helpers/move_request_fs")(api)
	return api
end

-- Two independent VMs can publish at the same time, including while a third
-- request is still being written. No heartbeat or unrelated receipt consumes one.
do
	local a, b = require("../lib/move_requests"), require("../spheres/lib/move_requests")
	local api = fake_kv()
	api.now = function() return 100 end
	local write, incomplete, finish = api.fs.write, true, nil
	api.fs.write = function(path, text)
		if not incomplete then write(path, text); return end
		incomplete = false
		write(path, text:sub(1, 2))
		finish = function() write(path, text) end
	end
	local one = a.put(api, { op = "open", ctx = { project = "one" } })
	local two = b.put(api, { op = "retry", id = "two", change = "release:library" })
	assert(one ~= two and a.receive(api).token == two)
	finish()
	local second = b.get(api, two)
	assert(second.state == "queued" and second.id == "two")
	b.update(api, second, "running")
	assert(a.get(api, two).state == "running" and a.pending(api).two["release:library"] == two)
	b.update(api, second, "rejected", "The provider changed")
	assert(a.get(api, two).reason == "The provider changed" and not a.pending(api).two)
	local first = b.receive(api)
	assert(first.token == one and first.ctx.project == "one")
	b.update(api, first, "running"); b.update(api, first, "done")
	assert(a.get(api, one).state == "done" and not b.waiting(api))
end

local function harness(controller)
	local h = { time = 0, serial = 0, agents = { agent(3) }, calls = {}, plan_id = "disk-sha", expect = "success" }
	if controller == "Spheres" then h.agents[1].user = "fixture" end
	h.inbox, h.queue_api = require("../spheres/lib/move_requests"), fake_kv()
	h.queue_api.now = function() return h.time end
	h.cancel_api = fake_kv()
	h.cancel_api.fs = { exists = function() return false end }
	local function log(name, ...)
		table.insert(h.calls, { name, ... })
	end
	local function id() h.serial += 1; return tostring(h.serial) end
	local allowed = { state = "allowed" }
	local function jobs(r)
		local result = { exec_id = r.id, id = r.plan.id, from = r.plan.from, to = r.plan.to,
			outcome = h.expect, done = if h.expect == "success" then { "omp" } else {},
			resume = allowed,
			marker = TO .. "/.project-move-incomplete.json", failed = h.disk_fail }
		for k, value in h.journal_extra or {} do result[k] = copy(value) end
		return result
	end
	local io = {
		controller = controller,
		load = function() return copy(h.view, h.protected and protected) end,
		save = function(view) h.saves = (h.saves or 0) + 1; h.view = copy(view); h.queue_api.kv.set(Move.KEY, h.view) end,
		request_api = h.queue_api,
		cancelled = function(gen)
			return h.cancel_api.kv.get(Move.CANCEL .. gen) == true
		end,
		ack_cancel = function(gen) h.cancel_api.kv.set(Move.CANCEL .. gen, nil) end,
		now = function() return h.time end,
		id = id,
		hash = function(text) return text end,
		scan = function(r, done)
			if h.scan_raises then error("inventory unavailable") end
			local agents = {}
			for _, a in h.agents do
				if not a.stopped and Keys.under(a.cwd, r.from) then table.insert(agents, copy(a)) end
			end
			local runs = if h.run and not h.run.stopped then { copy(h.run) } else {}
			local result = { agents = agents, runs = runs, shells = copy(h.shells or {}), probe = h.probe, blocker = h.blocker }
			if h.hold_scan then
				h.scan_done = done
				h.scan_result = function() done(result) end
			else done(result) end
		end,
		offer = function(r, done)
			local context = copy(h.offer or r)
			context.agents = nil
			context.key_image = Keys.capture(h.cancel_api, context)
			done(context)
		end,
		plan = function(r, progress, done)
			log("plan")
			h.plan_search_ms = r.search_ms
			if progress then
				progress({ links = "done", search = "wait" })
				h.steps_seen = h.view.sheet and copy(h.view.sheet.steps)
			end
			local result = { id = h.plan_id, from = r.from, to = r.to, omp_profile = PROFILE, projects = r.projects,
				changes_complete = h.changes_complete, searched = { ms = h.search_ms } }
			for k, value in h.plan_extra or {} do result[k] = copy(value) end
			done(result, nil, nil, "test wire")
		end,
		adoption_status = function(id, done)
			if h.hold_kit_status then return end
			local entry = h.adoption_journal
			if not entry and h.plan_extra and h.plan_extra.adoption then
				entry = copy(h.plan_extra.adoption)
				entry.op = "adopt-bundle"
				h.adoption_journal = entry
			end
			done(if entry and entry.id == id then copy(entry) else { id = id, missing = true })
		end,
		kit_adoption = function(adoption, choice, project, done)
			log("kit_adoption", adoption.id, choice, project)
			h.adoption_project = project
			h.pause_checks = function(left)
				h.plan_extra.adoption.remaining = left
				h.adoption_journal.remaining = left
				h.adoption_journal.adoptionRefusals = { [adoption.request_token] = { choice = choice, why = tostring(left) .. " projects left to check" } }
				done(false, tostring(left) .. " projects left to check")
			end
			h.finish_adoption = function(lost)
				if choice == "undo" then h.adoption_journal.phase, h.adoption_journal.undo = "undone", "child"
				else h.adoption_journal.closed = true end
				h.plan_id, h.plan_extra = "after-kit", nil
				if lost then return end
				if h.timeout_kit then return done(false, "The reply timed out") end
				done(true)
			end
		end,
		fenced = function() return not h.probe and h.no_fence ~= true end,
		stop_agent = function(r, entry, done)
			assert(h.view.active.phase == "stopping" and h.view.active.id == r.id)
			for _, a in h.agents do
				if a.pane ~= entry.pane then continue end
				if a.state ~= "idle" then return done("refused", "The agent is not idle") end
				assert(entry.session == a.session and entry.file == a.file and entry.started == a.started)
				assert(h.view.active.agents[1].stop == "intent" or h.view.active.agents[2].stop == "intent")
				a.stopped = true
				log("stop", entry.pane)
				for _, saved in h.panes.agents do
					if saved.pane == entry.pane then
						assert(saved.stop == "intent")
						saved.stop = "stopped"
					end
				end
				h.panes.revision += 1
				Window.stop_receipt(h.cancel_api, r.id, entry, { phase = "done", value = "stopped" })
				if h.lose_stop then return end
				return done("stopped", nil, h.panes.revision)
			end
			done("refused")
		end,
		manual_stop = function(_, entry, done)
			assert(h.run.owner == entry.owner and h.run.id == entry.id and not h.agents[1].stopped)
			log("manual_stop")
			h.run.stopped = true
			done("stopped")
		end,
		recover_stop = function(_, entry, done)
			for _, saved in h.panes.agents do
				if saved.pane == entry.pane and saved.stop == "stopped" then return done("stopped", nil, h.panes.revision) end
			end
			done("uncertain")
		end,
		rescan = function(r, done)
			log("rescan")
			for _, a in h.agents do
				if not a.stopped and Keys.under(a.cwd, r.from) then return done(false, "A newcomer made the plan stale") end
			end
			assert(h.run == nil or h.run.stopped)
			done(true)
		end,
		destination = function(r, done) done(h.destination or r) end,
		apply = function(r, done)
			assert(h.view.active.phase == "moving" and h.view.active.dispatched)
			log("apply", r.id)
			if h.launch_gap then h.late_journal = jobs(r); return end
			h.journal = jobs(r)
			if h.journals then h.journals[r.id] = h.journal end
			if not h.lose_apply then done(if h.worker_died then nil else h.journal) end
		end,
		status = function(r, done)
			log("status")
			if h.hold_resume_check and r.phase == "resuming" and not r.change then return end
			if h.hold_retry_status and r.change then return end
			if h.timeout_retry_status and r.change then h.timeout_retry_status = nil; return done(nil, "status timeout") end
			if h.hold_rollback and r.op == "rollback-retry" then return end
			local journal = if h.journals then h.journals[r.id] else h.journal
			local resume = if journal then journal.resume else allowed
			done({ live = h.live, launch = copy(h.launch), journal = copy(journal), resume = copy(resume) })
		end,
		seal = function(r, done)
			log("seal", r.id)
			if h.seal_journal then
				h.journal = h.seal_journal(h.journal)
				return done({ journal = copy(h.journal), resume = copy(h.journal.resume) })
			end
			h.journal = { exec_id = r.id, outcome = "refused", refused = "never_launched", resume = allowed }
			done({ journal = copy(h.journal), resume = allowed })
		end,
		recover = function(r, confirmation, done)
			log("recover", r.id, confirmation)
			if h.recovery_busy then done({ exec_id = r.id, busy = true }); return end
			local disk = if h.journals then h.journals[r.id] else h.journal
			if h.recover_decide then disk = h.recover_decide(copy(disk), confirmation)
			elseif h.recover_journal then disk = h.recover_journal(disk) end
			if r.request_token then
				local why = disk.recovery and disk.recovery.reason
				for _, row in disk.failed or {} do if disk.kit_bridge and row.id == disk.kit_bridge.relayBlocked then why = row.why end end
				disk.repairs = disk.repairs or {}
				disk.repairs[r.request_token] = { op = if confirmation then "recover-confirm" else "rollback-retry",
					confirmation = confirmation, why = why, recovery = disk.recovery }
			end
			h.journal = disk
			if h.journals then h.journals[r.id] = disk end
			if h.timeout_repair and r.request_token then return done(nil, "repair timeout") end
			done(copy(disk))
		end,
		keys = function(_, done)
			log("keys")
			if h.broken_keys then error("settings are unavailable") end
			done({})
		end,
		resume_agent = function(r, entry, moved, prior, done)
			assert(entry.stop == "stopped")
			assert(h.view.active.phase == "resuming")
			if h.resume_blocked then return done("blocked", h.resume_blocked) end
			if h.broken_keys then assert(h.view.active.failed[1].id == "simul-state") end
			local target = if moved then Keys.path(entry.cwd, r.from, r.to) else entry.cwd
			local receipt
			for _, a in h.panes.agents do if a.pane == entry.pane then receipt = a end end
			assert(receipt and receipt.session == entry.session)
			if h.defer_resume then
				receipt.resume = "deferred"
				receipt.resume_why = "The pane exited before Tern could confirm the session."
				h.panes.revision += 1
				return done("deferred", receipt.resume_why)
			end
			local file = PROFILE .. "/sessions/relocated/" .. entry.file:match("[^/]+$")
			if prior then
				-- The old window cannot see the new pane. The daemon still
				-- links it to the exact relocated session.
				assert(Window.resumed_pane(h.adopted, function() return nil end, file, target) == 60)
				log("adopt", target, entry.session)
			else
				assert(receipt.resume == "checking")
				receipt.resume = "intent"
				h.panes.revision += 1
				log("resume", target, entry.session)
				if h.unspent_resume then
					receipt.resume_token = "unspent"
					return done("exited", "The replacement pane exited.", nil, receipt.resume_token)
				end
				if h.lose_resume then
					h.adopted = { panes = { { pane = 60, cwd = target, omp_session_file = file },
						{ pane = 61, cwd = FROM, omp_session_file = file },
						{ pane = entry.pane, cwd = target, omp_session_file = file, exited = 0 } } }
					return
				end
			end
			receipt.resume = "done"
			h.panes.revision += 1
			if h.timeout_resume then return done(nil, "The owner reply timed out") end
			done(true)
		end,
		retry = function(r, change, done)
			assert(change == (h.retry_change or "link:x") or change == h.other_release)
			if h.hold_before_retry then return end
			log("retry", change)
			local journal = if h.journals then h.journals[r.id] else h.journal
			local result = copy(journal)
			h.launch = { pid = 401, started = "retry-" .. tostring(h.count("retry")) }
			if h.interrupt_retry then
				h.interrupt_retry(result)
				for i = #(journal.provider_calls or {}) + 1, #(result.provider_calls or {}) do result.provider_calls[i].request = r.request_token end
				h.journal = result
				if h.journals then h.journals[r.id] = result end
				return
			end
			result.failed = {}
			for _, row in journal.failed or {} do
				if row.id ~= change then table.insert(result.failed, row) end
			end
			table.insert(result.done, change)
			if h.retry_receipt then h.retry_receipt(result) end
			if r.request_token then
				result.repairs = result.repairs or {}
				result.repairs[r.request_token] = { op = "retry", change = change }
				if h.reject_repair then
					result.done, result.failed = journal.done, {{ id = change, why = h.reject_repair }}
				end
				for _, row in result.failed or {} do if row.id == change then result.repairs[r.request_token].why = row.why end end
			end
			h.journal = result
			if h.journals then h.journals[r.id] = result end
			if h.lose_retry then return end
			if h.timeout_repair then return done(nil, "repair timeout") end
			done(result)
		end,
		check = function(r, done)
			log("check", r.id)
			if h.check_answer then return done(h.check_answer()) end
			done({ id = r.plan.id, found = {} }, nil, h.shells_closed)
		end,
	}
	io.discover = function(done) done(true, nil, copy(h.panes, h.protected and protected)) end
	io.checkpoint = function(r, done)
		if h.store_unavailable then return done(false, "The host cannot save the move") end
		assert(r.revision == (h.panes and h.panes.revision or 0) + 1)
		h.panes = copy(r)
		done(true)
	end
	io.retire = function(r, done)
		assert(h.panes.id == r.id and h.panes.revision == r.revision and h.panes.finishing)
		h.archived, h.panes = h.panes, nil
		if h.lose_retire then return end
		done(true)
	end
	io.retry_resume = function(req, done)
		assert(not h.panes and h.archived and h.archived.id == req.id and h.archived.controller == req.controller)
		assert(req.generation == (h.archived.generation or h.archived.id))
		local next_record = copy(h.archived)
		for _, saved in next_record.agents do
			if saved.pane ~= req.pane then continue end
			assert(saved.resume == "deferred")
			saved.resume, saved.resume_why = "checking", nil
		end
		next_record.failed, next_record.finishing = {}, nil
		next_record.resume_request, next_record.revision = { token = req.token, pane = req.pane }, next_record.revision + 1
		h.panes = next_record
		log("retry_resume")
		if h.lose_resume_check then return end
		done(true, nil, copy(next_record))
	end
	function h.reload() h.coordinator = Move.new(io) end
	function h.tick(n)
		for _ = 1, n or 1 do h.time += 3100; h.coordinator.tick() end
	end
	function h.ask(op, payload)
		local req = copy(payload or {})
		req.op = op
		if op == "cancel" then Move.cancel(req.generation, h.cancel_api)
		else h.last_token = h.inbox.put(h.queue_api, req) end
		h.tick()
	end
	function h.open()
		h.ask("open", { ctx = { from = FROM, to = TO, project = "one", sphere = "work", projects = {}, controller = controller } })
		assert(h.view.sheet.phase == "planned")
		return h.view.sheet
	end
	function h.confirm(op)
		local sheet = h.view.sheet
		h.ask(op or "confirm", { id = sheet.move_id, digest = sheet.digest, generation = sheet.generation, costs = h.confirm_costs })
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

-- The sheet has the short macOS spelling. The CLI and the next Kit scan have the physical spelling.
do
	local h = harness()
	local source, dest = "/private" .. FROM, "/private" .. TO
	h.plan_extra = { from = source, to = dest }
	h.open(); h.confirm(); h.tick(10)
	assert(h.count("resume") == 1 and h.path("resume") == TO .. "/sub")
	local old, new = source .. "/tools/mcp.json", dest .. "/tools/mcp.json"
	local prefix = "mcp\tmail\t"
	local api = fake_kv()
	api.runtime = { os = "macos" }
	api.kv.set("kit_reviewed_v1", { [source .. "/SKILL.md"] = 4, [source .. "-old/SKILL.md"] = 3 })
	api.kv.set("kit_faults_left_v1", { [prefix .. old] = 5, ["~ids"] = { serial = 2, [prefix .. old] = 2 } })
	local set = api.kv.set
	api.kv.set = function(key, value)
		if key == "kit_faults_left_v1" then error("interrupted write") end
		set(key, value)
	end
	assert(not pcall(Keys.kit, api, h.archived))
	assert(api.kv.get("kit_reviewed_v1")[dest .. "/SKILL.md"] == 4 and api.kv.get("kit_faults_left_v1")[prefix .. old] == 5)
	api.kv.set = set
	for _ = 1, 2 do assert(#Keys.kit(api, h.archived) == 0) end
	local seen, left = api.kv.get("kit_reviewed_v1"), api.kv.get("kit_faults_left_v1")
	assert(seen[dest .. "/SKILL.md"] == 4 and seen[source .. "/SKILL.md"] == nil and seen[source .. "-old/SKILL.md"] == 3)
	assert(left[prefix .. new] == 5 and left["~ids"][prefix .. new] == 2 and left[prefix .. old] == nil and left["~ids"][prefix .. old] == nil)
	assert(Keys.kit_undo(h.view, true, left, prefix .. old, 5, true) == prefix .. new)
end

-- The coordinator resumes at the verified path. A normal receipt never asks.
for _, scenario in { "receipt", "complete", "mixed", "missing", "keep-old" } do
	local h = harness()
	local automatic = scenario == "receipt" or scenario == "complete"
	local keep = scenario == "keep-old"
	local reason = if keep then "The original folder is still at the old path"
		elseif scenario == "mixed" then "The session folders differ from the pre-move list" else "No pre-move session list"
	h.worker_died = true
	if scenario ~= "receipt" then
		h.expect, h.journal_extra = "unknown", { intent = {} }
	end
	local approvals = 0
	h.recover_decide = function(disk, confirmation)
		if confirmation then approvals += 1 end
		if automatic or confirmation == "current" then
			disk.outcome, disk.recovery, disk.done = if keep then "refused" else "success", nil, if keep then {} else { "omp" }
			if keep then disk.refused = "The move stopped before the folder moved" end
			h.journal = disk
		else
			disk.recovery = { state = scenario, reason = reason, choice = if keep then "keep-old" else "finish-move",
				confirmation = if confirmation then "current" else "first" }
		end
		return disk
	end
	h.open()
	h.confirm()
	h.tick(12)
	if automatic then
		assert(approvals == 0 and h.view.recovery == nil and h.path("resume") == TO .. "/sub", scenario)
	else
		local active = h.view.active
		assert(active.phase == "unknown" and active.error == reason and h.count("resume") == 0)
		assert(h.view.recovery == nil, "the CLI must inspect the disk before the user reviews it")
		h.ask("recover-open", { id = active.id, owner = "roster" })
		local generation = h.view.recovery.generation
		h.ask("recover-confirm", { id = active.id, generation = "old-sheet", digest = "first" })
		assert(approvals == 0)
		h.ask("recover-confirm", { id = active.id, generation = generation, digest = "first" })
		assert(approvals == 1 and h.count("resume") == 0 and h.view.active.disk.recovery.confirmation == "current")
		h.ask("recover-confirm", { id = active.id, generation = generation, digest = "current" })
		h.tick(8)
		assert(approvals == 2 and h.view.recovery == nil and h.path("resume") == (if keep then FROM else TO) .. "/sub")
	end
	assert(h.count("apply") == 1, scenario)
	if keep then
		assert(h.view.active == nil and h.view.sheet.message == "The move stopped before the folder moved" and h.count("keys") == 0)
	else
		assert(h.view.records[1].disk.outcome == "success", scenario)
	end
end

-- The CLI can write success or refusal before its reply times out.
-- A timeout reading that journal cannot become a refusal, either.
for _, why in { false, "The link changed during Retry" } do
	local h = harness()
	h.disk_fail = {{ id = "link:x", why = "Review this link" }}
	h.open(); h.confirm(); h.tick(10)
	h.timeout_retry_status, h.timeout_repair, h.reject_repair = true, true, why
	h.ask("retry", { id = h.view.records[1].id, change = "link:x" })
	h.tick(8)
	local receipt = h.inbox.get(h.queue_api, h.last_token)
	assert(h.count("retry") == 1 and receipt.state == (if why then "rejected" else "done"))
	assert(not why or receipt.reason == why)
	assert(#h.view.records[1].failed == (if why then 1 else 0))
end

-- A refusal does not resume stopped panes until the CLI has removed any
-- temporary Kit paths and the startup fence, even after the bridge receipt.
for _, stage in { "unknown intent", "sealed bridge", "sealed bridge receipt", "sealed fence only" } do
	local h = harness()
	h.worker_died = true
	if stage == "unknown intent" then
		h.expect, h.journal_extra = "unknown", { intent = {}, kit_bridge = {} }
	else
		h.expect = "pending"
		h.seal_journal = function(disk)
			disk.outcome, disk.refused = "refused", "The folder move did not start"
			if stage ~= "sealed fence only" then disk.kit_bridge = { done = stage == "sealed bridge receipt" } end
			if stage ~= "sealed bridge" then
				disk.resume = { state = "blocked", reasons = {{ id = "fence", why = "The Kit policy is still in use", action = "recover" }} }
			end
			return disk
		end
	end
	h.recover_journal = function(disk)
		assert(h.count("resume") == 0 and h.view.active.phase == "moving", stage)
		disk.outcome, disk.refused = "refused", "The move stopped before the folder moved"
		if disk.kit_bridge then disk.kit_bridge.done = true end
		disk.resume = { state = "allowed" }
		return disk
	end
	h.open()
	h.confirm()
	h.tick(14)
	assert(h.count("recover") == 1 and h.count("apply") == 1, stage)
	assert(h.path("resume") == FROM .. "/sub" and h.count("keys") == 0, stage)
	assert(h.view.sheet and h.view.sheet.message == "The move stopped before the folder moved", stage)
end

-- A refused rollback releases its provider holds, resumes the old panes once,
-- and keeps the repair available without running recovery on every frame.
for _, controller in { "Simul", "Spheres" } do
	local h = harness(if controller == "Spheres" then controller else nil)
	local path = FROM .. "/.agents/skills"
	local blocked = "link:" .. path
	h.expect = "refused"
	h.plan_extra = { changes = {{ kind = "link", id = blocked, path = path, expected = "../Kit/skills" }} }
	h.journal_extra = { kit_bridge = { relayBlocked = blocked }, refused = "The folder did not move",
		failed = {{ id = blocked, why = "The link changed" }}, steps = { "release:independent" } }
	local repaired = false
	h.recover_journal = function(disk)
		if not table.find(disk.done, "release:independent") then
			assert(h.count("resume") == 0)
			table.insert(disk.done, "release:independent")
		end
		if repaired then disk.kit_bridge, disk.failed = { done = true }, {} end
		return disk
	end
	h.open(); h.confirm(); h.tick(14)
	local r = h.view.active
	assert(r and r.phase == "rollback-blocked", string.format("%s: phase=%s error=%s sheet=%s apply=%d recover=%d resume=%d",
		controller, tostring(r and r.phase), tostring(r and r.error), tostring(h.view.sheet and h.view.sheet.message),
		h.count("apply"), h.count("recover"), h.count("resume")))
	assert(r.disk.rollback.path == path and r.disk.rollback.why == "The link changed")
	assert(r.disk.rollback.target == "../Kit/skills")
	assert(h.count("recover") == 1 and h.path("resume") == FROM .. "/sub" and h.count("keys") == 0)
	assert(h.panes.phase == "rollback-blocked" and h.panes.agents[1].resume == "done")
	local first = h.view.recovery.generation
	Move.cancel(first, h.cancel_api)
	h.tick(2)
	assert(not h.view.recovery and h.view.active.id == r.id)
	h.reload(); h.tick(3)
	assert(h.count("recover") == 1 and h.count("resume") == 1)
	h.ask("recover-open", { id = r.id, owner = "reviewer" })
	local gen = h.view.recovery.generation
	assert(h.view.recovery.owner == "reviewer")
	h.ask("rollback-retry", { generation = first, id = r.id })
	assert(h.count("recover") == 1)
	h.ask("rollback-retry", { generation = gen, id = r.id })
	h.tick(6)
	assert(h.count("recover") == 2 and h.view.active.disk.rollback.path == path and h.view.recovery.owner == "reviewer")
	repaired = true
	h.ask("rollback-retry", { generation = h.view.recovery.generation, id = r.id })
	h.tick(8)
	assert(h.panes == nil and h.view.active == nil and h.view.recovery == nil)
	assert(h.view.sheet.message == "The folder did not move")
	assert(h.count("recover") == 3 and h.count("apply") == 1 and h.count("stop") == 1 and h.count("resume") == 1)
end

do
	local h, path = harness(), FROM .. "/rules"
	local blocked, release = "link:" .. path, "release:watcher"
	h.expect, h.retry_change = "refused", release
	h.journal_extra = { kit_bridge = { relayBlocked = blocked }, steps = { release },
		resume = { state = "blocked", reasons = {{ id = release, why = "Still held" }} },
		provider_calls = {{ phase = "release", provider = "watcher", result = { status = "failed" } }},
		failed = {{ id = blocked, why = "Changed" }, { id = release, why = "Still held" }} }
	h.retry_receipt = function(disk)
		disk.provider_calls[1].result.status = "released"
		disk.resume = { state = "allowed" }
	end
	h.open(); h.confirm(); h.tick(10)
	local r = h.view.active
	assert(r.phase == "rollback-blocked" and h.count("resume") == 0 and h.panes)
	h.ask("retry", { id = r.id, change = release }); h.tick(12)
	assert(h.count("retry") == 1 and h.view.active.phase == "rollback-blocked")
	assert(h.path("resume") == FROM .. "/sub" and h.count("resume") == 1 and h.count("apply") == 1)
end

-- The CLI permission, not the presence of a link row or the order of the
-- repairs, controls a stopped pane in both hosts, including after a reload.
for _, controller in { "Simul", "Spheres" } do
	for _, order in { "link first", "provider first", "both", "neither", "crash between", "crash before release" } do
		local h = harness(if controller == "Spheres" then controller else nil)
		local link, release = "link:" .. FROM .. "/rules", "release:watcher"
		h.expect, h.retry_change = "refused", release
		h.journal_extra = { kit_bridge = { relayBlocked = link }, steps = { release },
			failed = {{ id = link, why = "Changed" }, { id = release, why = "Still held" }},
			resume = { state = "blocked", reasons = {{ id = release, why = "Still held" }} },
			provider_calls = {{ provider = "watcher", phase = "release", result = { status = "failed" } }} }
		local function fixed_link(disk)
			disk.kit_bridge = { done = true }
			for i, row in disk.failed do if row.id == link then table.remove(disk.failed, i); break end end
			return disk
		end
		h.retry_receipt = function(disk)
			disk.provider_calls[1].result.status = "released"
			disk.resume = { state = "allowed" }
			if order == "both" then fixed_link(disk) end
		end
		h.open(); h.confirm(); h.tick(10)
		local id = h.view.active.id
		assert(h.panes.phase == "rollback-blocked" and h.count("resume") == 0, order)
		if order == "link first" or order == "crash between" or order == "crash before release" then
			h.recover_journal = fixed_link
			h.ask("rollback-retry", { generation = h.view.recovery.generation, id = id }); h.tick(8)
			assert(h.count("resume") == 0 and h.panes.phase == "resume-blocked" and not h.view.active.disk.rollback, order)
			if order == "crash between" then
				h.reload(); h.tick(8)
				assert(h.count("resume") == 0 and h.panes.phase == "resume-blocked")
				h.lose_retry = true
			end
			h.hold_before_retry = order == "crash before release"
		end
		if order ~= "neither" then
			h.ask("retry", { id = id, change = release })
			if h.lose_retry or h.hold_before_retry then
				h.hold_before_retry = nil
				h.reload()
			end
			h.tick(14)
			if order == "crash before release" then assert(h.count("retry") == 1 and h.count("recover") == 1) end
			assert(h.path("resume") == FROM .. "/sub" and h.count("resume") == 1, order)
			if order == "provider first" then
				assert(h.panes.phase == "rollback-blocked")
				h.recover_journal = fixed_link
				h.ask("rollback-retry", { generation = h.view.recovery.generation, id = id }); h.tick(8)
			end
			assert(h.panes == nil and h.view.active == nil and h.count("resume") == 1, order)
		else
			local parked = h.panes
			h.reload(); h.tick(8)
			assert(h.panes.phase == "rollback-blocked" and h.count("resume") == 0)
			assert(h.panes.revision == parked.revision and h.panes.checkpoint_token == parked.checkpoint_token, "An unchanged rollback keeps its revision")
		end
		assert(h.count("apply") == 1 and h.count("keys") == 0)
	end
	-- A shutdown after claiming a rollback cannot consume it. Its own disk
	-- journal is enough to finish or explain the refusal without a cached card.
	for _, repaired in { true, false } do
		local h, link = harness(controller), "link:" .. FROM .. "/rules"
		h.expect, h.agents = "refused", {}
		h.journal_extra = { kit_bridge = { relayBlocked = link }, failed = {{ id = link, why = "Changed link" }} }
		h.open(); h.confirm(); h.tick(12)
		local id, generation = h.panes.id, h.view.recovery.generation
		h.hold_rollback = true
		h.ask("rollback-retry", { generation = generation, id = id })
		local token = h.last_token
		assert(h.inbox.get(h.queue_api, token).state == "running")
		local before = h.count("recover")
		h.hold_rollback, h.panes, h.view = nil, nil, {}
		h.queue_api.kv.set(Move.KEY, nil)
		if repaired then h.recover_journal = function(d) d.kit_bridge.done, d.failed = true, {}; return d end end
		h.timeout_repair = true
		h.reload(); h.tick(10)
		local request = h.inbox.get(h.queue_api, token)
		assert(h.count("recover") == before + 1 and h.count("apply") == 1)
		assert(request.state == (if repaired then "done" else "rejected") and request.id == id)
		if not repaired then
			local state = Move.state(h.queue_api)
			assert(request.reason == "Changed link" and state.rejected[1].token == token)
			local card = require("../lib/v_move").parked_card(controller, nil, nil, state)
			assert(require("./helpers/fake_ui").text(card):find(request.reason, 1, true))
		end
	end
	-- No local row can turn a missing verdict or an independent fence into permission.
	do
		local h = harness(controller)
		h.open(); h.confirm()
		for _ = 1, 12 do if h.view.active and h.view.active.phase == "resuming" then break end; h.tick() end
		assert(h.count("resume") == 0 and h.journal.resume.state == "allowed")
		h.journal.resume = { state = "blocked", reasons = {{ id = "fence", why = "Another move holds the folder" }} }
		h.tick(12)
		assert(h.count("resume") == 0 and h.panes.phase == "resume-blocked", "An old allowance cannot authorize a new agent")
		h.journal.resume = { state = "allowed" }
		h.ask("recover-open", { id = h.panes.id }); h.tick(10)
		assert(h.count("resume") == 1 and h.count("apply") == 1)
	end
	for _, state in { "missing", "blocked" } do
		local h = harness(if controller == "Spheres" then controller else nil)
		h.expect = "refused"
		h.journal_extra = { resume = if state == "missing" then false else { state = "blocked", reasons = {{ id = "fence", why = "Check the policy" }} } }
		h.open(); h.confirm(); h.tick(10)
		assert(h.count("resume") == 0 and h.panes.phase == "resume-blocked")
		h.journal.resume = { state = "allowed" }
		h.ask("recover-open", { id = h.view.active.id }); h.tick(8)
		assert(h.count("resume") == 1 and h.panes == nil)
	end
	-- Remove the window and its KV view. The host still has the durable receipt.
	local h = harness(if controller == "Spheres" then controller else nil)
	local change, other = "release:watcher", "release:other"
	h.expect, h.retry_change, h.other_release = "refused", change, other
	h.journal_extra = { steps = { change, other }, provider_calls = {{ phase = "release", provider = "watcher", result = { status = "failed" } },
		{ phase = "release", provider = "other", result = { status = "failed" } }}, failed = {{ id = change, why = "The watcher is busy" }, { id = other, why = "Other hold" }},
		resume = { state = "blocked", reasons = {{ id = change, why = "The watcher is busy" }, { id = other, why = "Other hold" }} } }
	h.open(); h.confirm(); h.tick(12)
	local id = h.panes.id
	h.view = {}
	local api = h.queue_api
	api.kv.set(Move.KEY, nil)
	local runner = if controller == "Spheres" then require("../spheres/lib/folder_move") else Move
	runner.host_fence(h.panes, nil, api, controller)
	local saved = runner.state(api)
	assert(saved.active.id == id and saved.active.phase == "resume-blocked" and saved.active.agents == nil)
	assert(saved.active.failed[1].id == change and not api.kv.get(runner.KEY))
	if controller == "Spheres" then
		local Fake = require("./helpers/fake_ui")
		local sv = require("../spheres/lib/v_move")
		local original = runner.state
		runner.state = function() return original(api) end
		local st = { snap = { cards = {}, reg = { spheres = {} } }, inventory = { gaps = {}, host = "local" }, home = "/test" }
		local ctx = { move = runner.state(), settings = { discovery = "off" } }
		local board = require("../spheres/lib/standalone_projects").board(st, ctx)
		local repair = Fake.by_key(board, "parked-move")
		assert(repair and Fake.text(repair):find("The watcher is busy", 1, true))
		local prefix = id .. ":" .. saved.active.generation .. ":failed:"
		assert(Fake.act(Fake.by_key(repair, "f1")) == "move-parked-fix=" .. prefix .. change .. ":1")
		local tokens = {}
		local retry = runner.retry
		runner.retry = function(move, generation, step)
			table.insert(tokens, h.inbox.put(api, { id = move, generation = generation, change = step, op = "retry" }))
		end
		sv.act({ ui = {} }, "move-parked-fix", prefix .. change .. ":1", "phone")
		ctx.move = runner.state()
		assert(Fake.text(require("../spheres/lib/standalone_projects").board(st, ctx)):find("Finishes when a desktop window opens", 1, true))
		sv.act({ ui = {} }, "move-parked-fix", prefix .. other .. ":1", "phone")
		assert(#tokens == 2 and tokens[1] ~= tokens[2])
		runner.retry, runner.state = retry, original
	else
		h.inbox.put(api, { id = id, change = change, op = "retry" })
		h.inbox.put(api, { id = id, change = other, op = "retry" })
	end
	local first = h.inbox.receive(api)
	assert(first.change == change and h.inbox.receive(api).token == first.token)
	h.retry_receipt = function(disk)
		local both = table.find(disk.done, other) ~= nil
		disk.provider_calls[if both then 2 else 1].result.status = "released"
		disk.resume = if both then { state = "allowed" } else { state = "blocked", reasons = {{ id = other, why = "Other hold" }} }
	end
	assert(h.count("retry") == 0 and h.count("resume") == 0)
	h.hold_retry_status = true
	h.reload(); h.tick(3)
	assert(h.inbox.get(api, first.token).state == "running" and h.count("retry") == 0)
	local remaining = h.inbox.pending(api)[id]
	assert(remaining[other] and remaining[change] and h.count("resume") == 0)
	h.hold_retry_status = nil
	h.reload(); h.tick(30)
	assert(h.count("retry") == 2 and h.count("apply") == 1 and h.count("resume") == 1 and h.panes == nil, controller)
	assert(not h.inbox.waiting(api) and h.inbox.get(api, first.token).state == "done")
	runner.host_fence(nil, id, api, controller)
	assert(runner.state(api).active == nil)
end

-- Main wrote this shape to one KV slot. The imported tap and its native receipt
-- must share one CLI-safe token, including after a lost reply and a cold start.
for _, host in { "Simul", "Spheres" } do
	local h, legacy = harness(host), "9310.25:table: 0x010203"
	h.agents, h.disk_fail = {}, {{ id = "link:x", why = "Changed link" }}
	h.open(); h.confirm(); h.tick(8)
	local id, api = h.view.records[1].id, h.queue_api
	api.kv.set("folder_move_request_v1", { op = "retry", id = id, change = "link:x", token = legacy })
	local token = h.inbox.receive(api).token
	assert(token:match("^[%w_-]+$") and #token <= 96 and h.inbox.get(api, token).id == id)
	h.lose_retry = true
	h.tick(3)
	assert(h.journal.repairs[token] and not h.journal.repairs[legacy] and h.count("retry") == 1)
	h.view = {}; api.kv.set(Move.KEY, nil)
	h.reload(); h.tick(10)
	assert(h.inbox.get(api, legacy).state == "done" and h.inbox.get(api, token).state == "done")
	assert(not api.kv.get("folder_move_request_v1") and not h.inbox.waiting(api) and h.count("retry") == 1)
end

-- Old main retained its last tap after it cleared the active Retry. The old
-- condition can now pass, but only a new tap can authorize another repair.
for _, host in { "Simul", "Spheres" } do
	for _, phase in { "settled", "unrelated", "accepted", "enrolled", "not enrolled" } do
		local h, legacy, change = harness(host), "9330:table: 0x3321", "link:x"
		h.agents, h.disk_fail = {}, {{ id = change, why = "Changed link" }}
		h.open(); h.confirm(); h.tick(8)
		local id, api = h.view.records[1].id, h.queue_api
		local launch = { pid = 42, started = "first execution" }
		h.launch = if phase == "enrolled" then { pid = 43, started = "old Retry" } else launch
		h.view.received = legacy
		if phase ~= "settled" then
			h.view.retry = { id = id, change = if phase == "unrelated" then "link:y" else change }
			if phase == "enrolled" or phase == "not enrolled" then
				h.view.retry.attempt, h.view.retry.previous_launch = true, launch
			end
		end
		api.kv.set(Move.KEY, h.view)
		api.kv.set("folder_move_request_v1", { op = "retry", id = id, change = change, token = legacy })
		h.reload(); h.tick(16)
		local runs = if phase == "accepted" or phase == "not enrolled" then 1 else 0
		assert(h.count("retry") == runs, host .. ": old Retry " .. phase)
		assert(not h.inbox.waiting(api))
		if runs == 0 then
			assert(not table.find(h.journal.done, change))
			h.ask("retry", { id = id, change = change }); h.tick(6)
			assert(h.count("retry") == 1 and table.find(h.journal.done, change))
		end
	end
end

-- A reload while waiting keeps the consent. Only the named working agent may
-- become idle. A cancel for the planned generation cannot cancel the wait.
for _, controller in { "Simul", "Spheres" } do
	local h = harness(if controller == "Spheres" then controller else nil)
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

-- 0.363.1 wrote a wait with a generation but no execution ID. The phone
-- must see the same ID as the first checkpoint, even before a coordinator runs.
for _, host in { "Simul", "Spheres" } do
	for _, cancel in { false, true } do
		local h = harness(host)
		h.agents[1].state = "working"
		h.open(); h.confirm("wait")
		h.view.active.move_id = nil
		h.queue_api.kv.set(Move.KEY, h.view)
		local seen = Move.state(h.queue_api).active
		local id = seen and (seen.id or seen.move_id)
		assert(id, host .. ": the saved wait must have an action ID before a window opens")
		if cancel then Move.cancel(seen.generation, h.cancel_api) end
		h.agents[1].state = "idle"
		h.reload(); h.tick(12)
		if cancel then
			assert(not h.view.active and h.count("apply") == 0 and h.count("stop") == 0)
		else
			assert(h.count("apply") == 1 and h.archived.id == id)
		end
	end
end

-- A last tap in the 0.363.1 KV slot can carry over only the consent it names.
-- In that release, the ack can precede the checkpoint. It is not launch proof.
for _, phase in { "queued", "acknowledged", "wrong generation", "wrong digest" } do
	local h, token = harness(), "9385:table: 0x9912"
	local sheet, api = h.open(), h.queue_api
	h.view.sheet.move_id = nil
	if phase == "acknowledged" then h.view.received = token end
	api.kv.set(Move.KEY, h.view)
	api.kv.set("folder_move_request_v1", { token = token, op = "confirm",
		generation = if phase == "wrong generation" then "earlier" else sheet.generation,
		digest = if phase == "wrong digest" then sheet.digest .. " changed" else sheet.digest })
	local rendered = Move.state(api).sheet
	h.reload(); h.tick(12)
	if phase == "queued" or phase == "acknowledged" then
		assert(h.count("apply") == 1 and h.archived.id == rendered.move_id, phase)
		assert(h.inbox.get(api, token).state == "done")
	else
		assert(h.count("apply") == 0 and h.count("stop") == 0, phase)
		assert(h.view.sheet.move_id == rendered.move_id and h.inbox.get(api, token).state == "rejected")
	end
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

-- Recover verified stop proof from disk after KV loses the owner's reply.
do
	local h = harness()
	h.lose_stop = true
	h.open(); h.confirm(); h.tick()
	assert(h.view.active.phase == "stopping" and h.view.active.agents[1].stop == "intent")
	local execution, entry = h.view.active.id, h.view.active.agents[1]
	assert(Window.stop_receipt(h.cancel_api, execution, entry).value == "stopped")
	h.cancel_api.kv.set(Window.stop_key(execution, entry), nil)
	h.reload(); h.tick()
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

-- No window can have launched a pane while its permission check is outstanding.
for _, host in { "Simul", "Spheres" } do
	local h = harness(host)
	h.hold_resume_check = true
	h.open(); h.confirm(); h.tick(9)
	assert(h.panes.phase == "resuming" and h.panes.agents[1].resume == "checking" and h.count("resume") == 0)
	h.hold_resume_check, h.timeout_resume = false, true
	h.reload(); h.tick(8)
	assert(h.count("resume") == 1 and h.count("adopt") == 0 and h.panes == nil)
	assert(#h.view.records[1].failed == 0)
end

-- A closed owner cannot service the launch. Use a live window, and keep an
-- uncertain original pane on the durable card so the user can check it again.
do
	local entry = agent(4)
	entry.owner, entry.stop, entry.resume, entry.resume_token = "2", "stopped", "intent", "unspent"
	assert(Window.resume_route({ main = true }, "main", entry) == "main")
	assert(Window.resume_route({ main = true, ["2"] = true }, "main", entry) == "2")
end
for _, host in { "Simul", "Spheres" } do
	local h = harness(host)
	h.resume_blocked = "Open the agent's original Tern window."
	h.open(); h.confirm(); h.tick(12)
	local id = h.panes.id
	assert(h.panes.phase == "resume-blocked" and h.count("resume") == 0)
	assert(h.view.active.disk.resume.reasons[1].why == h.resume_blocked)
	h.reload(); h.tick(6)
	assert(h.count("resume") == 0 and h.panes.id == id)
	h.resume_blocked = nil
	h.ask("recover-open", { id = id }); h.tick(10)
	assert(h.count("resume") == 1 and h.count("apply") == 1 and h.panes == nil)
end

-- Consumption does not prove that omp started. The live starter blocks
-- another claim. Only a complete snapshot can prove that its pane is gone.
do
	local e = agent(4)
	local id = "move-a"
	e.resume, e.resume_token, e.resume_window, e.replacement = "consumed", "claim", "3", 65
	local views = { main = { panes = {} }, ["3"] = { panes = {{ pane = 65 }} } }
	local function observed() return Window.resume_observation(views, e, id, e.file, e.cwd) end
	local state, pane = observed()
	assert(state == "waiting" and pane == 65)
	views["3"].panes[1].omp_session_file, views["3"].panes[1].cwd = e.file, e.cwd
	state, pane = observed()
	assert(state == "resumed" and pane == 65)
	views["3"].panes[1].cwd = TO
	assert(observed() == "uncertain")
	views["3"].panes[1].exited = 1
	state, pane = observed()
	assert(state == "reclaim" and pane == 65)
	views["3"] = nil
	assert(observed() == "uncertain")
	views["3"] = { panes = {} }
	assert(observed() == "reclaim")
	e.resume, e.resume_token, e.replacement = "intent", nil, nil
	assert(observed() == "uncertain")
end

-- A pane that exits before it consumes the claim must not launch forever.
do
	local h = harness()
	h.unspent_resume = true
	h.open(); h.confirm(); h.tick(12)
	assert(not h.panes and h.count("resume") == 1)
	assert(h.archived.agents[1].resume == "failed")
	assert(h.view.records[1].failed[1].why == "The replacement pane exited.")
end

-- Retirement may commit just before the owner reloads. The repair must
-- remain available even when every pane resumed successfully.
do
	local h = harness()
	h.lose_retire = true
	h.disk_fail = {{ id = "link:x", why = "Review this link" }}
	h.open(); h.confirm(); h.tick(12)
	assert(h.archived and not h.panes)
	h.reload(); h.tick(2)
	local state = Move.state(h.queue_api)
	assert(not state.active and #state.records == 1 and state.records[1].id == h.archived.id)
	assert(state.records[1].failed[1].id == "link:x")
	h.ask("retry", { id = h.archived.id, change = "link:x" })
	h.tick(4)
	assert(#h.view.records[1].failed == 0 and h.count("apply") == 1 and h.count("resume") == 1)
end

-- A finished move can leave a stopped agent for Check again without keeping
-- the fence. A lost reply must not reopen the move or start the agent twice.
for _, host in { "Simul", "Spheres" } do
	for _, outcome in { "success", "refused" } do
		local h, view = harness(host), require("../spheres/lib/v_move")
		h.expect, h.defer_resume, h.lose_retire = outcome, true, true
		h.open(); h.confirm(); h.tick(12)
		assert(h.panes == nil and h.archived.agents[1].resume == "deferred")
		local id, api = h.archived.id, h.queue_api
		h.reload(); h.tick(5)
		assert(h.view.active == nil and h.count("apply") == 1 and #h.view.records == 1)
		local parked = view.parked_card(host, nil, nil, Move.state(api))
		local Fake = require("./helpers/fake_ui")
		assert(Fake.text(parked):find("The pane exited", 1, true))
		local action = assert(Fake.act(Fake.by_key(parked, "f1")))
		local value = assert(action:match("^move%-parked%-fix=(.+)$"))
		local runner, old_state, old_retry = view.run, view.run.state, view.run.retry_resume
		runner.state = function() return Move.state(api) end
		runner.retry_resume = function(move, generation, change)
			assert(move == id and generation == h.archived.generation and change == "agent:3")
			h.ask("retry-resume", { id = move, generation = generation, change = change })
		end
		h.defer_resume, h.lose_retire, h.lose_resume_check = false, false, outcome == "success"
		view.act({ ui = {} }, "move-parked-fix", value, "phone")
		runner.state, runner.retry_resume = old_state, old_retry
		local token, recoveries = h.last_token, h.count("recover")
		assert(h.panes.resume_request.token == token and h.inbox.get(api, token).state == "running")
		assert((h.view.active == nil) == h.lose_resume_check)
		Move.host_fence(h.panes, nil, api, host)
		assert(not Move.active_fence() and not Move.state(api).active)
		local conflict = if outcome == "success" then "This session is open in another folder." else nil
		h.resume_blocked = conflict
		local draft = h.inbox.put(api, { op = "open", ctx = { from = FROM, to = TO, project = "one", sphere = "work",
			projects = {}, controller = host } })
		h.reload(); h.tick(12)
		assert(h.inbox.get(api, draft).state == "done" and h.view.sheet.phase == "planned")
		assert(h.panes == nil and h.view.active == nil)
		assert(h.count("apply") == 1 and h.count("recover") == recoveries and h.count("retry_resume") == 1)
		local req = h.inbox.get(api, token)
		if conflict then
			assert(h.count("resume") == 0 and h.archived.agents[1].resume == "failed")
			assert(req.state == "rejected" and req.reason == conflict)
			assert(h.view.records[1].failed[1].id == "agent:3" and h.view.records[1].failed[1].why == conflict)
		else
			assert(h.count("resume") == 1 and h.archived.agents[1].resume == "done" and req.state == "done")
			assert(#h.view.records == 1 and not view.parked_card(host, nil, nil, Move.state(api)))
		end
	end
end

-- A link repair and an archived check have independent terminal receipts.
for _, host in { "Simul", "Spheres" } do
	local h = harness(host)
	h.defer_resume = true
	h.disk_fail = {{ id = "link:x", why = "The link changed" }, { id = "link:y", why = "Another link changed" }}
	h.open(); h.confirm(); h.tick(12)
	assert(not h.panes and #h.view.records[1].failed == 3)
	h.defer_resume, h.timeout_repair = false, host == "Spheres"
	local id, api = h.archived.id, h.queue_api
	local check = h.inbox.put(api, { op = "retry-resume", id = id, generation = h.archived.generation, change = "agent:3" })
	local retry = h.inbox.put(api, { op = "retry", id = id, generation = h.archived.generation, change = "link:x" })
	if host == "Spheres" then
		h.tick()
		h.view.records = {}
		api.kv.set(Move.KEY, h.view)
		h.reload()
	end
	for _ = 1, 10 do
		if h.inbox.get(api, retry).state == "done" then break end
		h.tick()
	end
	assert(h.inbox.get(api, retry).state == "done" and h.panes.resume_request.token == check)
	if host == "Spheres" then h.reload() end
	h.tick(12)
	assert(h.inbox.get(api, check).state == "done" and not h.panes)
	local r = assert(Move.state(api).records[1])
	assert(r.phase == "finished" and table.find(r.done, "link:x"))
	assert(#r.failed == 1 and r.failed[1].id == "link:y")
	assert(h.count("apply") == 1 and h.count("retry") == 1 and h.count("resume") == 1)
end

-- A pane check on A cannot lend its ID to a confirmation of B's preview.
for _, host in { "Simul", "Spheres" } do
	local h = harness(host)
	h.defer_resume = true
	h.open(); h.confirm(); h.tick(12)
	local a, api = h.archived, h.queue_api
	h.ask("open", { ctx = { from = FROM .. "-second", to = TO .. "-second", project = "two", controller = host, projects = {} } })
	local b = h.view.sheet
	h.defer_resume = false
	h.ask("retry-resume", { id = a.id, generation = a.generation, change = "agent:3" })
	assert(h.panes.id == a.id and h.panes.resume_request and b.move_id ~= a.id)
	local unbound = h.inbox.put(api, { op = "confirm", generation = b.generation, digest = b.digest })
	assert(h.inbox.get(api, unbound).id == nil, "the store must not bind an incomplete tap to the active pane")
	local wrong_move = h.inbox.put(api, { op = "confirm", id = a.id, generation = b.generation, digest = b.digest })
	local stale = h.inbox.put(api, { op = "confirm", id = b.move_id, generation = "old-preview", digest = b.digest })
	local confirm = h.inbox.put(api, { op = "confirm", id = b.move_id, generation = b.generation, digest = b.digest })
	h.tick(24)
	assert(h.inbox.get(api, unbound).state == "rejected")
	assert(h.inbox.get(api, wrong_move).state == "rejected" and h.inbox.get(api, stale).state == "rejected")
	assert(h.inbox.get(api, confirm).state == "done" and h.view.records[1].id == b.move_id)
	assert(h.count("apply") == 2 and h.count("retry_resume") == 1)
end

-- When a resume callback disappears, adopt the verified replacement instead.
do
	local h = harness()
	h.lose_resume = true
	h.open(); h.confirm(); h.tick(5)
	assert(h.panes.phase == "resuming" and h.panes.agents[1].resume == "intent")
	h.reload(); h.tick(4)
	assert(h.count("apply") == 1 and h.count("keys") == 1 and h.count("resume") == 1 and h.count("adopt") == 1)
	assert(h.panes == nil and h.view.records[1].disk.outcome == "success")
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
-- cannot overwrite a destination or drop history that has already moved. The
-- probe keys may be tables (an older release) or packed strings
-- (lib/packed.luau), also when the move was planned before the value became one.
for _, form in { "table", "packed" } do
	local json = require("./helpers/json")
	local move = { from = FROM, to = TO, project = "one", agents = {} }
	local data = {
		run_cmds_v1 = { [FROM .. "/sub"] = { "old" }, [TO .. "/sub"] = { "new" }, [FROM .. "_sibling"] = { "other" } },
		run_pins_v1 = { [FROM] = { "b", "a" } },
		probe_history_v1 = { schema = 1, projects = { [FROM] = { { at = 3, items = { ["f:" .. FROM .. "/AGENTS.md"] = 20 } } } } },
		probes_v1 = { schema = 1, projects = { [FROM] = { at = 3 }, [TO] = { at = 4 } } },
		settings = { primary = { one = FROM .. "/sub" }, logos = { one = FROM .. "/logo.svg" } },
	}
	if form == "packed" then
		data.probes_v1 = json.encode(data.probes_v1)
		data.probe_history_v1 = json.encode(data.probe_history_v1)
	end
	local function probes(key)
		local value = data[key]
		return (if type(value) == "string" then json.decode(value) else value).projects
	end
	local api = {
		json = json,
		kv = { get = function(k) return copy(data[k], protected) end, set = function(k, v) data[k] = copy(v) end },
		fs = { exists = function() return false end },
	}
	local errors = Keys.apply(api, move)
	assert(#errors == 1 and errors[1].file == TO .. "/sub")
	assert(data.run_cmds_v1[FROM .. "/sub"][1] == "old" and data.run_cmds_v1[TO .. "/sub"][1] == "new")
	assert(data.run_cmds_v1[FROM .. "_sibling"][1] == "other" and Kv.equal(data.run_pins_v1[TO], { "b", "a" }))
	assert(probes("probes_v1")[FROM] == nil and probes("probes_v1")[TO].at == 4)
	assert(probes("probe_history_v1")[TO][1].items["f:" .. TO .. "/AGENTS.md"] == 20)
	assert(data.settings.primary.one == TO .. "/sub" and data.settings.logos.one == TO .. "/logo.svg")
	-- An image picked in the mark menu is stored as `~/…`.
	do
		local home = assert(string.match(FROM, "^(/[^/]+)/"), "setup: a folder above")
		local stored = { logos = { one = "~" .. FROM:sub(#home + 1) .. "/docs/logo.svg", other = "~/elsewhere.svg" } }
		local short = { json = json, getenv = function(k) return if k == "HOME" then home else nil end, fs = api.fs,
			kv = { get = function(k) return if k == "settings" then copy(stored) else nil end, set = function(k, v) if k == "settings" then stored = copy(v) end end } }
		assert(#Keys.apply(short, { from = FROM, to = TO, project = "one", agents = {} }) == 0)
		local want = if TO:sub(1, #home + 1) == home .. "/" then "~" .. TO:sub(#home + 1) else TO
		assert(stored.logos.one == want .. "/docs/logo.svg", stored.logos.one)
		assert(stored.logos.other == "~/elsewhere.svg")
	end
	Keys.apply(api, move)
	assert(probes("probe_history_v1")[TO][1].at == 3)
	assert(type(data.probes_v1) == "string" and type(data.probe_history_v1) == "string")
	-- A value that does not decode has no path to move.
	data.probes_v1, data["probes_v1~w"] = "{broken", { w = "other", n = 1 }
	assert(#Keys.apply(api, move) == 1 and data.probes_v1 == "{broken")
	-- A read that fails ends the step, which then runs again.
	local get = api.kv.get
	api.kv.get = function(k)
		if k == "probes_v1" then error("kv.json: read failed") end
		return get(k)
	end
	assert(not pcall(Keys.apply, api, move))
end

-- A free-form command can detach children. Only an explicit stop can
-- clear this blocker, and the run does not start again after the move.
do
	local h = harness()
	h.run = { id = "docs", pane = 6, owner = "2", cwd = FROM .. "/guide", label = "Docs", key = "docs", cmd = "serve &" }
	local sheet = h.open()
	assert(sheet.error and sheet.manual[1].todo == "Stop Docs yourself" and sheet.manual[1].run == "docs")
	h.confirm(); h.tick()
	assert(not h.view.active and h.count("apply") == 0 and h.count("stop") == 0)
	h.ask("stop-run", { id = sheet.move_id, generation = "old", run = "docs" })
	assert(h.count("manual_stop") == 0)
	h.ask("stop-run", { id = h.view.sheet.move_id, generation = h.view.sheet.generation, run = "docs" })
	h.tick()
	assert(h.count("manual_stop") == 1 and not h.view.sheet.error and #h.view.sheet.manual == 0)
	h.confirm(); h.tick(9)
	assert(h.count("apply") == 1 and h.run.stopped)
end

-- The real pane adapter sends no signal for a changed session or working
-- state, and never types in the old shell when it starts the replacement.
do
	local p = agent(10)
	local signals, launched = {}, nil
	local live = { at_prompt = true, cwd = p.cwd, title = "Original session" }
	p.snap_at, p.snap_cwd, p.snap_title = 300, p.cwd, live.title
	local cx = {
		session = { pane = function() return live end },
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
	assert(not Restart.stop(cx, p, other, 400))
	other.session, other.state = p.session, "working"
	assert(not Restart.stop(cx, p, other, 400))
	live.title = "Another session"
	assert(not Restart.stop(cx, p, p, 400))
	live.title = p.snap_title
	live.at_prompt = false
	assert(not Restart.stop(cx, p, p, 400))
	live.at_prompt = true
	assert(not Restart.stop(cx, p, p, 3400))
	assert(#signals == 0 and Restart.stop(cx, p, p, 400) and signals[1][1] == p.pid and signals[1][2] == "terminate")
	p.kind = "shell"
	p.argv = { "omp", "--cwd", FROM, "--debug", "--cwd=" .. FROM .. "/sub" }
	local moved_file = PROFILE .. "/sessions/new/2026_s-10.jsonl"
	assert(Restart.resume(cx, copy(p, protected), moved_file, TO .. "/sub", { at_prompt = true }) == 20)
	assert(launched.cwd == TO .. "/sub" and string.find(launched.command, moved_file, 1, true))
	assert(not string.find(launched.command, p.file, 1, true))
	assert(not string.find(launched.command, "--cwd", 1, true) and string.find(launched.command, "--debug", 1, true))
	assert(launched.command:find("/usr/bin/env -u OMP_PROFILE -u PI_PROFILE PI_CODING_AGENT_DIR=" .. PROFILE, 1, true))
	local xdg = "/xdg/omp/profiles/work/sessions/new/2026_s-10.jsonl"
	local env = { HOME = "/home", PI_CONFIG_DIR = ".config-omp", PI_CODING_AGENT_DIR = "/home/.config-omp/profiles/work/agent",
		XDG_DATA_HOME = "/xdg", OMP_PROFILE = "work" }
	assert(Restart.resume(cx, p, xdg, TO .. "/sub", { at_prompt = true }, nil, env) == 20)
	assert(launched.command:find("XDG_DATA_HOME=/xdg OMP_PROFILE=work", 1, true))
	assert(launched.command:find("--resume " .. xdg, 1, true))
	assert(table.find(Simul.restart_command(p, nil), "--cwd") ~= nil)
	-- The move takes the launch's own paths in the folder along: the program
	-- and path flags in both forms, `..` resolved. A path outside the folder,
	-- or the value of a flag that takes no path, stays; so does a prompt
	-- flag's value unless a file is at its new place.
	p.argv = { "omp", "--add-dir", FROM .. "/lib", "--config=" .. FROM .. "/c.json", "--debug", "-e", FROM .. "_sibling/x.ts",
		"--prompt-cache-key=" .. FROM .. "/k", "--plugin-dir", FROM .. "/./p/../q", "--add-dir", FROM .. "/../shared/x",
		"--skill", FROM .. "/s", "--system-prompt", FROM .. "/prompt.md", "--append-system-prompt=" .. FROM .. "/notes" }
	p.executable = FROM .. "/bin/omp"
	local files = { [TO .. "/prompt.md"] = true }
	local move = { from = FROM, to = TO, is_file = function(path) return files[path] == true end }
	assert(Restart.resume(cx, copy(p, protected), moved_file, TO .. "/sub", { at_prompt = true }, nil, nil, nil, nil, move) == 20)
	assert(launched.command:find(TO .. "/bin/omp --add-dir " .. TO .. "/lib --config=" .. TO .. "/c.json --debug -e " .. FROM .. "_sibling/x.ts"
		.. " --prompt-cache-key=" .. FROM .. "/k --plugin-dir " .. TO .. "/q --add-dir " .. FROM .. "/../shared/x"
		.. " --skill " .. TO .. "/s --system-prompt " .. TO .. "/prompt.md --append-system-prompt=" .. FROM .. "/notes --resume", 1, true))
	assert(Restart.resume(cx, p, moved_file, TO .. "/sub", { at_prompt = true }) == 20 and launched.command:find(FROM .. "/bin/omp", 1, true))
end

-- R1, D2: a late helper enrolls during the launch gap. Recover the journal
-- after it exits, before any pane or state operation.
do
	local h = harness()
	h.launch_gap = true
	h.open(); h.confirm(); h.tick(2)
	h.reload(); h.tick()
	assert(h.view.active.phase == "moving" and h.count("seal") == 0)
	h.launch, h.live = { pid = 400, started = "apply" }, true
	h.tick(3)
	assert(h.count("resume") == 0 and h.count("seal") == 0)
	h.live, h.journal = false, h.late_journal
	h.tick(6)
	assert(h.count("recover") == 1 and h.count("resume") == 1 and h.count("apply") == 1)
end

do
	local h = harness()
	h.launch_gap = true
	h.open(); h.confirm(); h.tick(2)
	h.reload(); h.tick(2)
	assert(h.count("seal") == 0 and h.count("resume") == 0)
	h.tick(7)
	assert(h.count("seal") == 1 and h.path("resume") == FROM .. "/sub" and h.count("apply") == 1)
end

-- A previous seal must not shorten a new execution's launch grace period.
do
	local h = harness()
	h.agents, h.expect = {}, "pending"
	h.open(); h.confirm(); h.tick(8)
	assert(h.count("seal") == 1 and not h.view.active)
	h.open(); h.confirm(); h.tick(3)
	assert(h.count("apply") == 2 and h.count("seal") == 1)
	h.tick()
	assert(h.count("seal") == 2)
end

-- R2: another command reply and a second owner reload cannot replace the
-- stop receipt for the same execution and pane.
do
	local api = fake_kv()
	local a, b = agent(3), agent(4)
	Window.stop_receipt(api, "move-a", a, { phase = "signaled" })
	api.kv.set("folder_move_owner_v1:main", { token = "next-command", phase = "done" })
	Window.stop_receipt(api, "move-a", b, { phase = "done", value = "refused" })
	Window.stop_receipt(api, "another-execution", a, { phase = "intent" })
	assert(Window.stop_receipt(api, "move-a", a).phase == "signaled")
end

-- R4: a directory with the same name or an alias to a different subfolder
-- cannot authorize a resume.
do
	assert(Window.directory_proof(TO .. "/sub", "3:15", { path = "/private" .. TO .. "/sub", id = "3:15" }))
	assert(not Window.directory_proof(TO .. "/sub", "3:15", { path = TO .. "/sub", id = "3:16" }))
	assert(not Window.directory_proof(TO .. "/sub", "3:15", { path = TO, id = "3:15" }))
end

-- R6: neither project step can perform its side effect on a fenced path.
do
	local calls = 0
	local before = Move.fenced
	Move.fenced = function(path) return Keys.under(path, TO) end
	local function mutate() calls += 1; return true end
	assert(not Move.project_step(TO, mutate))
	assert(not Move.project_step(TO .. "/repo", mutate))
	assert(Move.project_step("/tmp/unrelated", mutate))
	assert(calls == 1)
	Move.fenced = before
end

-- R7: movement of the sphere's projects folder invalidates both a stale
-- confirmation and consent that was waiting for an agent.
for _, waiting in { false, true } do
	local h = harness()
	if waiting then h.agents[1].state = "working" end
	local previous = h.open()
	if waiting then h.confirm("wait"); h.agents[1].state = "idle" end
	h.offer = { from = FROM, to = "/tmp/other/one", sphere = "other", home = "/tmp/other", projects = { "/tmp/third" } }
	if waiting then h.tick() else h.confirm() end
	assert(h.view.sheet.to == h.offer.to and h.view.sheet.generation ~= previous.generation)
	assert(h.count("stop") == 0)
end

-- R8: a live Retry survives a reload; its journal replaces the failed row.
do
	local h = harness()
	h.disk_fail, h.lose_retry = { { id = "link:x", why = "it changed" } }, true
	h.open(); h.confirm(); h.tick(9)
	h.ask("retry", { id = h.view.records[1].id, change = "link:x" })
	h.live = true
	h.reload(); h.tick(4)
	assert(h.inbox.get(h.queue_api, h.last_token).state == "running" and h.count("retry") == 1)
	h.live = false
	h.tick()
	assert(h.inbox.get(h.queue_api, h.last_token).state == "done" and #h.view.records[1].failed == 0 and h.count("apply") == 1)
end

-- R9: a preparation has no child to wait for. A launched removal must
-- prove child exit; an absent or partial receipt does not prove it.
do
	assert(Move.removal_exited("prepare"))
	assert(not Move.removal_exited("launch") and not Move.removal_exited("launch", "running 52\n"))
	assert(Move.removal_exited("launch", "exited\n"))
	assert(Move.removal_exited("launch", "sealed\n"))
end

-- R11: both projects keep their own settings when the unsuffixed name
-- changes owner. A second reconciliation does not swap them again.
do
	local api = fake_kv()
	api.fs = { exists = function() return false end }
	local a, b, dest = "/tmp/aa/one", "/tmp/bb/one", "/tmp/zz/one"
	local r = { from = a, to = dest, project = "one", project_rows = {
		{ cwd = a, name = "one" }, { cwd = b, name = "one (bb)" },
	} }
	api.kv.set("settings", { colors = { one = "blue", ["one (bb)"] = "green" }, primary = { one = a } })
	r.key_image = Keys.capture(api, r)
	for _ = 1, 2 do assert(#Keys.apply(api, r) == 0) end
	local settings = api.kv.get("settings")
	assert(settings.colors.one == "green" and settings.colors["one (zz)"] == "blue")
	assert(settings.colors["one (bb)"] == nil and settings.primary["one (zz)"] == dest)
end

-- R13: retain a live coordinator, then elect another live window on expiry.
do
	local windows = { main = { at = 2000 }, ["2"] = { at = 11000 } }
	assert(Window.elect(windows, 11999, "main") == "main")
	assert(Window.elect(windows, 16000, "main") == "2")
	assert(Window.elect(windows, 25000, "2") == nil)
end

-- R14: an exception before a callback reaches the ordinary error path and
-- leaves the next request free to run.
do
	local h = harness()
	h.scan_raises = true
	h.open()
	assert(h.view.sheet.error:find("inventory unavailable", 1, true) and not h.coordinator.busy)
	h.scan_raises = false
	assert(h.open().digest)
end

-- R15: retain UI facts without launch details or wire data. Do not wake the
-- CLI to check a finished move with no leftover.
do
	local h = harness()
	h.open(); h.confirm(); h.tick(15)
	local r = h.view.records[1]
	assert(r.phase == "finished" and r.project == "one")
	assert(r.agents == nil and r.plan_json == nil and r.disk.exec_id == nil)
	h.reload(); h.tick(20)
	assert(h.count("check") == 0)
end

-- R16: each shell keeps its subfolder; a path with a quote remains one shell
-- argument. Shells at the same subfolder share a row.
do
	local h = harness()
	h.shells = {
		{ pane = 7, owner = "main", cwd = FROM .. "/a'b", program = "zsh" },
		{ pane = 8, owner = "main", cwd = FROM .. "/a'b", program = "zsh" },
		{ pane = 9, owner = "2", cwd = FROM .. "/different", program = "zsh" },
	}
	local rows = h.open().manual
	assert(#rows == 2 and rows[1].todo == "Run cd -- '" .. TO .. "/a'\\''b' in 2 shells")
	assert(rows[2].file == TO .. "/different")
end

-- R17: restart bookkeeping can fail before and after dispatch without
-- leaving the pane marked as restarting or blocking another restart.
do
	local a, dispatches = agent(3), 0
	a.launch, a.name = copy(a), "Run"
	local api = {
		kv = { get = function() error("read failed") end, set = function() error("write failed") end },
		log = { warn = function() end },
		process = { run = function(_, _, done) dispatches += 1; done({ status = 0, stdout = "5" }) end },
	}
	local opts = { api = api, key = "restart", versions_key = "versions", restarting = {}, cli = "/tmp/stub", fence = function() return false end }
	Restart.normal(nil, { a }, opts)
	Restart.normal(nil, { a }, opts)
	assert(dispatches == 2 and not opts.restarting[a.pane])
	local b = agent(9)
	b.launch, b.name = copy(b), "Other run"
	opts.fence = function(_, pane) if pane == a.pane then error("cannot read fence") end; return false end
	Restart.normal(nil, { a, b }, opts)
	assert(dispatches == 3 and not opts.restarting[a.pane] and not opts.restarting[b.pane])
	-- One end for all: the panes that run omp now, and why the others do not.
	local ends = {}
	opts.done = function(ok, why, _, panes) table.insert(ends, { ok = ok, why = why, panes = panes }) end
	Restart.normal(nil, { a, b }, opts)
	Restart.normal(nil, { a }, opts)
	assert(#ends == 2 and ends[1].ok and #ends[1].panes == 1 and string.find(ends[1].why, "Run: Simul cannot check", 1, true) == 1)
	assert(not ends[2].ok and #ends[2].panes == 0 and ends[2].why ~= nil)
end

-- R18: a command from another roster cannot displace cancellation while
-- the coordinator is waiting for an outstanding read.
do
	local h = harness()
	h.agents[1].state = "working"
	h.open(); h.confirm("wait")
	h.hold_scan, h.agents[1].state = true, "idle"
	h.tick()
	local generation = h.view.active.generation
	Move.cancel(generation, h.cancel_api)
	h.ask("open", { ctx = { from = FROM, to = TO, owner = "another-roster" } })
	h.scan_result()
	assert(not h.view.active and h.count("stop") == 0)
	assert(h.cancel_api.kv.get(Move.CANCEL .. generation) == nil)
end

-- Re-read placement after the rescan. A stale destination cannot run omp mv.
for _, destination in {
	{ from = FROM, to = TO, sphere = "different" },
	{ from = FROM, to = "/tmp/somewhere-else/prj", sphere = "work", home = "/tmp/somewhere-else" },
} do
	local h = harness()
	h.open(); h.confirm()
	h.destination = destination
	h.tick(9)
	assert(h.count("rescan") == 1 and h.count("apply") == 0 and h.path("resume") == FROM .. "/sub")
end

-- The apply worker can exit after moving the disk but before repairing it.
-- A recovery result that lacks the lock cannot make agent resume safe.
for _, reload in { false, true } do
	local h = harness()
	h.open(); h.confirm()
	h.recovery_busy, h.worker_died = true, true
	h.tick(3)
	assert(h.count("apply") == 1 and h.count("recover") == 1 and h.count("keys") == 0)
	if reload then h.reload() end
	h.tick(2)
	assert(h.view.active.phase == "moving" and h.count("resume") == 0)
	h.recovery_busy = false
	h.tick(5)
	assert(h.count("apply") == 1 and h.path("resume") == TO .. "/sub")
end

-- A failed state write becomes a recovery check before the pane resumes.
do
	local h = harness()
	h.broken_keys = true
	h.open(); h.confirm(); h.tick(9)
	local row = h.view.records[1].failed[1]
	assert(row.id == "simul-state" and row.kind == "recovery" and row.why:find("settings are unavailable", 1, true))
	assert(h.path("resume") == TO .. "/sub")
end

-- An async inventory read or dispatch error clears the busy state.
for _, message in { "cannot read the owner", "cannot write the command" } do
	local h = harness()
	h.hold_scan = true
	h.open()
	h.scan_result = Window.protect_job(h.scan_done, function() error(message) end)
	h.scan_result()
	assert(h.view.sheet.error:find(message, 1, true))
	h.hold_scan = false
	h.open()
	assert(h.view.sheet.digest and not h.view.sheet.error)
end

-- Do not overwrite either project's settings when both names collapse.
do
	local api = fake_kv()
	local root, to = "/tmp/source", "/tmp/target"
	api.fs = { exists = function(path) return path == to .. "/.git" end }
	local r = { from = root, to = to, project = "one", project_rows = {
		{ cwd = root .. "/a", name = "one", fixed = true },
		{ cwd = root .. "/b", name = "two", fixed = true },
	} }
	local image = { primary = { one = root .. "/a", two = root .. "/b" },
		logos = { one = root .. "/a.jpg", two = root .. "/b.jpg" } }
	api.kv.set("settings", image)
	r.key_image = Keys.capture(api, r)
	local issues = Keys.apply(api, r)
	assert(#issues == 1 and issues[1].id == "project-name:target")
	for field, entries in image do
		for name, value in entries do assert(api.kv.get("settings")[field][name] == value) end
	end
end

-- A change in current restart costs requires new consent, even when the
-- only state change allowed by Wait is from working to idle.
do
	local h = harness()
	h.agents[1].state = "working"
	h.offer = { from = FROM, to = TO, project = "one", sphere = "work", projects = {}, costs = { ["3"] = { text = "+$0.20" } } }
	h.open(); h.confirm("wait")
	assert(h.view.active.phase == "waiting")
	h.agents[1].state = "idle"
	h.offer.costs["3"] = { text = "+$0.40" }
	h.tick()
	assert(h.view.sheet.agents[1].cost.text == "+$0.40" and not h.view.active and h.count("stop") == 0)
	assert(h.view.sheet.message == "The move plan changed. Review it again.")
end

-- Schedule the unresolved check even when newer moves have no work left.
do
	local h = harness()
	local records = {}
	for i = 1, 25 do
		records[i] = { id = "settled-" .. i, from = FROM, to = TO, disk = { outcome = "success" },
			plan = { id = "finished" }, manual = {}, failed = {}, marked = {} }
	end
	records[26] = { id = "pending", from = FROM, to = TO, disk = { outcome = "success" },
		plan = { id = "unresolved", found = { { file = "/tmp/leftover" } } }, manual = {}, failed = {}, marked = {} }
	h.view = { records = records }
	h.tick()
	assert(h.path("check") == "pending" and #h.view.records == 20 and h.view.records[20].id == "settled-20")
	h.tick(8)
	assert(h.count("check") == 1)
end

-- An open leftover is checked for as long as it stays: less often while the
-- answer is the same, and an unchanged answer is not saved.
do
	local h = harness()
	h.view = { records = { { id = "open", from = FROM, to = TO, disk = { outcome = "success" },
		plan = { id = "p" }, manual = { { id = "m", kind = "chezmoi" } }, failed = {}, marked = {} } } }
	local checks = {}
	h.check_answer = function()
		table.insert(checks, h.time)
		return { id = "p", manual = { { id = "m", kind = "chezmoi" } }, found = h.hits or {}, searched = { complete = true, ms = #checks } }
	end
	h.tick(200) -- about ten minutes
	assert(#checks >= 45, "every ten seconds while you may work on it: " .. #checks)
	h.tick(200)
	local before = #checks
	h.tick(200)
	assert(#checks - before >= 8 and #checks - before <= 11, "then about one check a minute: " .. #checks - before)
	local saves = h.saves
	h.tick(60)
	assert(h.saves == saves, "a check that says the same is not saved")
	h.hits = { { file = "/tmp/new-hit" } }
	h.tick(30)
	assert(h.saves > saves and h.view.records[1].check.found[1].file == "/tmp/new-hit", "a new answer is saved")
end

-- Tern's KV can protect the metatables of the stored request and view.
do
	local h = harness()
	h.protected = true
	h.agents[1].state = "working"
	h.open()
	h.reload()
	h.confirm("wait")
	h.tick()
	h.reload()
	h.agents[1].state = "idle"
	h.tick(9)
	assert(h.count("apply") == 1 and h.path("resume") == TO .. "/sub")
end

do
	local h = harness()
	h.shells = { { pane = 8, owner = "main", cwd = FROM, program = "zsh" } }
	h.open(); h.confirm(); h.tick(10)
	assert(h.view.records[1].manual[1].kind == "shells")
	h.shells_closed = true
	h.tick(5)
	assert(#h.view.records[1].manual == 0 and h.view.records[1].shells == nil)
end

-- The stale KV view can come back after both halves reload. The disk
-- record preserves the execution and the stopped agent under either outcome.
for _, committed in { false, true } do
	local h = harness()
	h.open()
	local stale = copy(h.view)
	h.confirm()
	local id = h.panes.id
	assert(h.panes.agents[1].stop == "planned" and h.count("stop") == 0)
	h.lose_apply, h.lose_stop = committed, not committed
	h.tick(3)
	assert(h.count("stop") == 1 and h.panes.id == id)
	assert(h.panes.agents[1].stop == "stopped")
	h.view = stale
	h.reload()
	h.tick(9)
	assert(h.count("apply") == (if committed then 1 else 0))
	assert(h.count("stop") == 1 and h.count("resume") == 1)
	assert(h.path("resume") == (if committed then TO else FROM) .. "/sub")
	assert(h.panes == nil)
	if committed then assert(h.view.records[1].id == id) end
end

-- Refuse to signal an agent while the host cannot save the stop intent.
do
	local h = harness()
	h.open(); h.confirm()
	h.store_unavailable = true
	h.tick(4)
	assert(h.count("stop") == 0 and h.panes.agents[1].stop == "planned")
	h.store_unavailable = false
	h.tick(9)
	assert(h.count("stop") == 1 and h.path("resume") == TO .. "/sub")
end

-- The host can still fence the two paths when the entire KV view is gone.
do
	Move.host_fence({ id = "active", from = FROM, to = TO, phase = "stopping" })
	assert(Move.destructive(FROM .. "/sub") and Move.destructive(TO) and not Move.destructive("/tmp/unrelated"))
	Move.host_fence(nil, "already-retired")
	assert(Move.destructive(FROM))
	Move.host_fence(nil, "active")
	assert(not Move.destructive(FROM))
end

-- Only a registered carrier in the same process sample identifies its omp.
do
	local script = "/tmp/plugin/tools/probe.sh"
	local receipt = "/tmp/plugin-data/folder-job-a123"
	local jobs = { a123 = { receipt = receipt, cwd = FROM, mode = "state" } }
	local found = {
		[15] = { pid = 15, name = "bash", started = 2, cwd = FROM,
			command = { "/bin/bash", "-c", Move.PROBE_CARRIER, "sh", receipt, "/bin/bash", script, "state", "/tmp/omp" } },
		[16] = { pid = 16, parent = 15, name = "bash", started = 3, cwd = FROM },
		[17] = { pid = 17, parent = 16, name = "omp", started = 4, cwd = FROM,
			command = { "/tmp/omp", "--mode", "rpc", "--no-session" } },
	}
	local blocker, running = Window.project_processes(found, {}, jobs, {}, script)
	assert(not blocker and running)
	assert(Window.project_processes(found, {}, {}, {}, script))
	found[18] = { pid = 18, parent = 1, name = "omp", started = 5, cwd = FROM, command = found[17].command }
	assert(Window.project_processes(found, {}, {}, jobs, script))
	assert(not Window.project_processes(found, { [18] = true }, {}, jobs, script))
	found[15].started = 10
	assert(Window.project_processes(found, { [18] = true }, {}, jobs, script))
end

-- The first sheet keeps its spinner until its probe finishes. If another
-- probe starts before confirm, the first stop waits for the host fence.
do
	local h = harness()
	h.probe = true
	h.open(); h.tick(2)
	assert(not h.view.sheet.plan and not h.view.sheet.error)
	h.probe = false
	h.tick()
	assert(h.view.sheet.digest and not h.view.sheet.error)
	h.probe = true
	h.confirm(); h.tick(2)
	assert(h.view.active.phase == "stopping" and h.count("stop") == 0 and h.count("apply") == 0)
	h.probe = false
	h.tick(8)
	assert(h.count("apply") == 1 and h.path("resume") == TO .. "/sub")
end

do
	local h = harness()
	h.probe = true
	h.open(); h.tick(24)
	assert(h.view.sheet.error == "The project check took too long" and not h.view.sheet.digest)
	h = harness()
	h.probe = true
	h.blocker = "Simul found an omp process it cannot map to a pane"
	h.open()
	assert(h.view.sheet.error == h.blocker)
end

-- The recheck uses the placement alias's current target. It keeps the
-- configured projects folder and uses the physical checkout's basename.
do
	local source = "/tmp/real/checkout"
	local alias = "/tmp/link/placement-name"
	local reg = Spheres.read([[{"version":2,"owner":"tools","spheres":[{"name":"work","projects_folder":"/tmp/projects-alias"}],"placements":{"/tmp/link/placement-name":"work"}}]], "/tmp")
	local resolved = source
	local io = { plugin_dir = "/tmp/plugin", now = function() return 0 end,
		run = function(argv, opts, done)
			assert(argv[3] == "--folders" and opts.stdin == alias .. "\0")
			done({ status = 0, stdout = resolved .. "\0" })
		end }
	local offer
	local function accept(value) offer = value end
	Window.resolve_destination(io, reg, source, accept)
	assert(offer.from == source and offer.to == "/tmp/projects-alias/checkout" and offer.sphere == "work")
	resolved = "/tmp/real/something-else"
	Window.resolve_destination(io, reg, source, accept)
	assert(offer == nil)
end

-- Live roster projects can change order, appear, or disappear without
-- changing the move. The full roots still reach the CLI for its search.
do
	local h = harness()
	local source = { cwd = FROM, name = "one", fixed = true }
	local subfolder = { cwd = FROM .. "/docs", name = "guide", fixed = false }
	local elsewhere = agent(20, "working")
	elsewhere.cwd = "/tmp/unrelated"
	table.insert(h.agents, elsewhere)
	h.offer = { from = FROM, to = TO, project = "one", sphere = "work",
		projects = { elsewhere.cwd, FROM, subfolder.cwd },
		project_rows = { { cwd = elsewhere.cwd, name = "unrelated", fixed = true }, subfolder, source },
		costs = { ["3"] = { text = "+$0.50" } } }
	h.open()
	h.agents[2] = agent(21, "waiting_input")
	h.agents[2].cwd = "/tmp/new-project"
	h.agents[1].title = "Current display name"
	h.offer.projects = { FROM, h.agents[2].cwd, subfolder.cwd }
	h.offer.project_rows = { source, { cwd = h.agents[2].cwd, name = "new-project", fixed = true }, subfolder }
	h.confirm_costs = { ["3"] = { text = "+$0.54", why = "New explanation" } }
	h.changes_complete, h.search_ms = false, 115
	h.confirm()
	assert(h.view.active.agents[1].cost.text == "+$0.54" and h.view.active.agents[1].title == "Current display name")
	assert(h.view.active.plan.projects[2] == "/tmp/new-project")
	assert(h.view.active.plan.changes_complete == false)
	h.tick(8)
	assert(h.count("apply") == 1 and h.count("stop") == 1 and h.path("resume") == TO .. "/sub")
end

-- A row in the moving folder, a name that can conflict with its settings,
-- or an actual CLI edit can still invalidate consent.
for _, change in { "source", "collision", "disk-edit" } do
	local h = harness()
	h.offer = { from = FROM, to = TO, project = "one", sphere = "work", projects = { FROM },
		project_rows = { { cwd = FROM, name = "one", fixed = true } } }
	local old = h.open()
	if change == "source" then
		table.insert(h.offer.project_rows, { cwd = FROM .. "/new", name = "nested", fixed = true })
	elseif change == "collision" then
		table.insert(h.offer.project_rows, { cwd = "/tmp/other/one", name = "one (other)", fixed = false })
	else
		h.plan_id = "changed-link-or-remote"
	end
	h.confirm()
	assert(not h.view.active and h.view.sheet.generation ~= old.generation and h.count("stop") == 0)
end

-- A return can open before the roster drops the old checkout. The former
-- folder is not an owner of setting keys at the now empty destination.
do
	local h = harness()
	local current = { cwd = FROM, name = "one", fixed = true }
	local old = { cwd = TO, name = "one", fixed = false }
	h.offer = { from = FROM, to = TO, project = "one", sphere = "work", projects = { FROM, TO },
		project_rows = { current, old } }
	local preview = h.open()
	assert(#preview.key_image.rows == 1 and preview.key_image.rows[1].cwd == FROM)
	h.offer.projects, h.offer.project_rows = { FROM }, { current }
	h.confirm()
	h.tick(8)
	assert(h.count("apply") == 1 and h.path("resume") == TO .. "/sub")

	-- If the destination actually exists, its row still participates.
	h.cancel_api.fs.exists = function(path) return path == TO .. "/." end
	h.offer.project_rows = { current, old }
	local image = Keys.capture(h.cancel_api, h.offer)
	assert(#image.rows == 2 and image.rows[2].cwd == TO)
end

-- Several small changes while waiting must not move the accepted estimate.
do
	local h = harness()
	h.agents[1].state = "working"
	h.offer = { from = FROM, to = TO, project = "one", sphere = "work", projects = {},
		costs = { ["3"] = { text = "+$0.50" } } }
	h.open()
	h.confirm_costs = { ["3"] = { text = "+$0.53" } }
	h.confirm("wait")
	for _, text in { "+$0.56", "+$0.59" } do
		h.offer.costs["3"] = { text = text }
		h.tick()
		assert(h.view.active.phase == "waiting" and h.view.active.agents[1].cost.text == text)
	end
	h.offer.costs["3"] = { text = "+$0.63" }
	h.agents[1].state = "idle"
	h.tick()
	assert(not h.view.active and h.view.sheet.agents[1].cost.text == "+$0.63" and h.count("stop") == 0)
end

local provider = { id = "rumen", label = "Rumen", path = "/tmp/bin/rumen", sha256 = "program-hash", holds = true }
local provider_file = "/tmp/config/rumen:local.yaml"
local provider_id = "provider:rumen:" .. provider_file
local release_id = "release:rumen"
local provider_change = { id = provider_id, kind = "provider", provider = "rumen", label = "Rumen", file = provider_file,
	edits = { { key = "projects.one.path", from = FROM, to = TO } } }
local function release_call(outcome, result)
	return { phase = "release", provider = "rumen", outcome = outcome, result = result }
end
local release_error = { status = "failed", why = "the lock is held",
	release_failed = { { file = "/tmp/rumen.yaml", why = "the lock is held" } } }
local function apply_call(result)
	return { phase = "apply", provider = "rumen", files = { provider_file }, result = result }
end
local apply_error = { status = "applied", done = {}, failed = { { id = provider_id, why = "the file changed" } } }

-- An early hold names the provider and does not stop agents.
do
	local h = harness()
	local refused = table.clone(provider)
	refused.refuse = "a run works in this folder"
	h.plan_extra = { refuse = "provider", providers = { refused } }
	local sheet = h.open()
	assert(sheet.error == "Rumen holds the move: a run works in this folder")
	h.confirm()
	assert(h.count("stop") == 0 and h.count("apply") == 0)
end

-- A provider file retry routes the full step ID and leaves other failures.
do
	local h = harness()
	h.plan_extra = { providers = { provider }, changes = { provider_change } }
	h.disk_fail = { { id = provider_id, why = "the file changed" }, { id = release_id, why = "the lock is held" } }
	h.agents = {} -- No stopped pane needs to wait for this historical file retry.
	h.journal_extra = { steps = { provider_id, release_id }, resume = { state = "blocked", reasons = {{ id = release_id, why = "The lock is held" }} },
		provider_calls = { apply_call(apply_error), release_call("moved", release_error) } }
	h.open(); h.confirm(); h.tick(8)
	local old = h.view.records[1]
	assert(old.plan.changes[1].edits[1].to == TO and old.plan.providers[1].label == "Rumen")
	assert(old.failed[1].file == provider_file and old.failed[1].label == "Rumen" and old.failed[1].why == "the file changed")
	h.retry_change = provider_id
	h.ask("retry", { id = old.id, change = provider_id })
	h.tick()
	local updated = h.view.records[1]
	assert(h.path("retry") == provider_id and #updated.failed == 1 and updated.failed[1].id == release_id)
	assert(updated.failed[1].release_failed[1].file == "/tmp/rumen.yaml")
end

-- A lost callback leaves the old failure row in the journal. Recover the
-- original intent instead of clearing the request or applying another file.
do
	local h = harness()
	h.plan_extra = { providers = { provider }, changes = { provider_change } }
	h.disk_fail = { { id = provider_id, why = "the file changed" } }
	h.journal_extra = { steps = { provider_id }, provider_calls = { apply_call(apply_error) } }
	h.open(); h.confirm(); h.tick(8)
	local old = h.view.records[1]
	h.retry_change = provider_id
	h.interrupt_retry = function(disk)
		table.insert(disk.provider_calls, apply_call(nil))
	end
	h.ask("retry", { id = old.id, change = provider_id })
	local before = h.count("recover")
	h.recovery_busy = true
	h.reload(); h.tick(3)
	assert(h.count("recover") > before and h.inbox.get(h.queue_api, h.last_token).state == "running" and #h.view.records[1].failed == 1)
	h.recovery_busy = false
	h.recover_journal = function(disk)
		assert(disk.provider_calls[2].files[1] == provider_file and disk.provider_calls[2].result == nil)
		disk.provider_calls[2].result = { status = "applied", done = { provider_id }, failed = {} }
		disk.failed = {}
		table.insert(disk.done, provider_id)
		return disk
	end
	h.tick(2)
	assert(h.inbox.get(h.queue_api, h.last_token).state == "done" and #h.view.records[1].failed == 0 and h.count("retry") == 1)
end

local undo_hold = "Enable the paused project in Rumen."

-- A late refusal keeps stopped panes until the last hold releases.
do
	local h = harness()
	h.plan_extra = { providers = { provider, { id = "other", label = "Other", holds = true } } }
	h.expect = "refused"
	h.disk_fail = { { id = release_id, why = "the lock is held" } }
	h.journal_extra = { prepare_refusal = { provider = "other", label = "Other", why = "run 21 started" },
		resume = { state = "blocked", reasons = {{ id = release_id, why = "The lock is held" }} },
		steps = { release_id }, provider_calls = {
			{ phase = "prepare", provider = "rumen", result = { status = "held", undo = undo_hold } },
			{ phase = "prepare", provider = "other", result = { status = "refused", why = "run 21 started" } },
			release_call("aborted", release_error),
		} }
	h.open(); h.confirm(); h.tick(8)
	assert(h.count("resume") == 0 and h.count("keys") == 0 and h.panes.phase == "resume-blocked")
	local old = h.view.active
	assert(old.disk.prepare_refusal.provider == "other" and old.failed[1].label == "Rumen")
	assert(old.failed[1].release_failed[1].why == "the lock is held")
	assert(old.failed[1].undo == undo_hold and old.disk.provider_calls[1].undo == undo_hold)
	h.retry_change = release_id
	h.retry_receipt = function(disk)
		disk.provider_calls[3].result = { status = "released" }
		disk.resume = { state = "allowed" }
	end
	h.ask("retry", { id = old.id, change = release_id })
	h.tick(12)
	assert(h.path("retry") == release_id and h.view.sheet.message == "Other holds the move: run 21 started")
	assert(h.path("resume") == FROM .. "/sub" and h.panes == nil and h.count("resume") == 1)
end

-- Only confirmed outcomes wait for the CLI to settle an owed release.
for _, outcome in { "success", "refused" } do
	local h = harness()
	h.plan_extra = { providers = { provider } }
	h.expect = if outcome == "refused" then "pending" else outcome
	h.lose_apply, h.recovery_busy = true, true
	h.journal_extra = { steps = { release_id }, provider_calls = {
		if outcome == "success" then release_call("moved", nil) else { phase = "prepare", provider = "rumen" },
	} }
	h.open(); h.confirm(); h.tick(2)
	h.reload(); h.tick(3)
	assert(h.count("recover") > 0 and h.count("keys") == 0 and h.count("resume") == 0)
	h.recover_journal = function(disk)
		disk.outcome = outcome
		disk.failed = {}
		table.insert(disk.done, release_id)
		if outcome == "success" then
			disk.provider_calls[1].result = { status = "released" }
		else
			table.insert(disk.provider_calls, release_call("aborted", { status = "released" }))
		end
		return disk
	end
	h.recovery_busy = false
	h.tick(8)
	assert(h.path("resume") == (if outcome == "success" then TO else FROM) .. "/sub")
	if outcome == "success" then
		local record = h.view.records[1]
		assert(table.find(record.done, release_id) and record.disk.provider_calls[1].status == "released")
	end
	assert(h.count("apply") == 1)
end

-- Unknown never sends automatic release. An interrupted explicit release
-- remains a visible Retry and never resumes agents.
do
	local h = harness()
	h.plan_extra = { providers = { provider } }
	h.lose_apply, h.expect = true, "unknown"
	h.journal_extra = { steps = { release_id }, provider_calls = {
		{ phase = "prepare", provider = "rumen", result = { status = "failed", unconfirmed = true,
			why = "Rumen changed while Simul ran it", undo = undo_hold } },
	} }
	h.open(); h.confirm(); h.tick(2)
	h.reload(); h.tick(8)
	local unknown = h.view.active
	assert(unknown.phase == "unknown" and unknown.failed[1].id == release_id)
	assert(unknown.failed[1].undo == undo_hold)
	assert(unknown.disk.provider_calls[1].unconfirmed and unknown.disk.provider_calls[1].undo == undo_hold)
	assert(h.count("recover") == 0 and h.count("retry") == 0 and h.count("keys") == 0 and h.count("resume") == 0)
	h.retry_change = release_id
	h.interrupt_retry = function(disk)
		local call = release_call("aborted", nil)
		call.program_changed = true
		table.insert(disk.provider_calls, call)
	end
	h.ask("retry", { id = unknown.id, change = release_id })
	h.reload(); h.tick(8)
	assert(h.inbox.get(h.queue_api, h.last_token).state == "rejected" and h.view.active.failed[1].id == release_id and h.count("retry") == 1)
	assert(h.view.active.disk.provider_calls[2].pending and h.view.active.disk.provider_calls[2].program_changed)
	assert(h.count("recover") == 0)
	h.interrupt_retry = nil
	h.retry_receipt = function(disk)
		assert(disk.provider_calls[2].result == nil)
		local why = "Rumen changed while Simul ran it"
		disk.provider_calls[2].result = { status = "failed", why = why, program_changed = true, unconfirmed = true }
		disk.failed = { { id = release_id, why = why } }
		table.remove(disk.done, table.find(disk.done, release_id))
	end
	h.ask("retry", { id = unknown.id, change = release_id })
	h.tick(3)
	local active = h.view.active
	assert(active.phase == "unknown" and #active.failed == 1 and h.inbox.get(h.queue_api, h.last_token).reason == active.failed[1].why)
	assert(active.failed[1].unconfirmed and active.failed[1].program_changed)
	assert(active.failed[1].why == "Rumen changed while Simul ran it")
	assert(active.failed[1].undo == undo_hold)
	assert(h.count("recover") == 0 and h.count("retry") == 2 and h.count("resume") == 0 and h.count("apply") == 1)
end

-- The same release ID in two executions stays reachable by execution ID,
-- including while another execution remains stopped with an unknown outcome.
do
	local h = harness()
	h.journals = {}
	h.plan_extra = { providers = { provider } }
	h.expect = "refused"
	h.disk_fail = { { id = release_id, why = release_error.why } }
	h.agents = {}
	h.journal_extra = { steps = { release_id }, resume = { state = "blocked", reasons = {{ id = release_id, why = release_error.why }} },
		provider_calls = { release_call("aborted", release_error) } }
	h.open(); h.confirm(); h.tick(8)
	local first = h.view.records[1].id
	h.agents = {}
	h.open(); h.confirm(); h.tick(8)
	local second = h.view.records[1].id
	assert(first ~= second and h.view.records[2].id == first and h.view.records[2].failed[1].id == release_id)
	h.agents, h.retry_change = { agent(5, "working") }, release_id
	h.open(); h.confirm("wait")
	assert(h.view.active.phase == "waiting")
	h.ask("retry", { id = first, change = release_id })
	assert(h.inbox.get(h.queue_api, h.last_token).state == "done" and h.view.active.phase == "waiting")
	assert(#h.view.records[2].failed == 0 and h.view.records[1].failed[1].id == release_id)
	h.ask("cancel", { generation = h.view.active.generation })
	-- For the next independent tap, the provider reports a new hold for A.
	h.journals[first].done, h.journals[first].failed = {}, copy(h.journals[second].failed)
	h.agents, h.expect, h.disk_fail = { agent(3) }, "unknown", {}
	h.journal_extra = { steps = { release_id } }
	h.open(); h.confirm(); h.tick(8)
	local third = h.view.active.id
	assert(h.view.active.phase == "unknown" and h.view.active.failed[1].id == release_id)
	h.retry_change, h.lose_retry = release_id, true
	h.ask("retry", { id = first, change = release_id })
	h.reload(); h.tick(8)
	assert(h.view.active.id == third and h.view.active.failed[1].id == release_id)
	assert(h.view.records[1].id == second and h.view.records[1].failed[1].id == release_id)
	assert(h.view.records[2].id == first and #h.view.records[2].failed == 0 and h.count("retry") == 2)
	h.lose_retry = nil
	h.ask("retry", { id = second, change = release_id })
	h.tick(3)
	assert(#h.view.records[1].failed == 0 and h.view.active.failed[1].id == release_id and h.count("retry") == 3)
end

-- A prepare that never acquired a hold uses the normal seal, not recovery.
do
	local h = harness()
	h.plan_extra = { providers = { provider } }
	h.lose_apply, h.expect = true, "pending"
	h.journal_extra = { steps = {}, provider_calls = { { phase = "prepare", provider = "rumen",
		result = { status = "failed", why = "Rumen is unavailable" } } } }
	h.seal_journal = function(disk)
		disk.outcome, disk.refused = "refused", "The move stopped before omp mv"
		return disk
	end
	h.open(); h.confirm(); h.tick(2)
	h.reload(); h.tick(8)
	assert(h.count("seal") == 1 and h.count("recover") == 0 and h.count("apply") == 1)
	assert(h.path("resume") == FROM .. "/sub" and h.count("keys") == 0)
end

-- A new CLI digest still invalidates consent when a provider's edit changes.
do
	local h = harness()
	h.plan_extra = { providers = { provider }, changes = { provider_change } }
	local plan = h.open()
	h.plan_id = "provider-edit-changed"
	h.confirm()
	assert(h.count("stop") == 0 and h.view.sheet.generation ~= plan.generation
		and h.view.sheet.plan.changes[1].edits[1].key == "projects.one.path")
end

-- The sheet shows the page's agents at once and each check while the plan
-- runs. Search longer plans once more with a longer search and keeps the
-- sheet's generation, so consent still works after it.
do
	local h = harness()
	h.hold_scan = true
	h.ask("open", { ctx = { from = FROM, to = TO, project = "one", sphere = "work", projects = {}, agents = { agent(3) } } })
	assert(h.view.sheet and not h.view.sheet.plan and h.view.sheet.agents[1].pane == 3)
	h.hold_scan = false
	h.scan_result()
	assert(h.steps_seen and h.steps_seen.links == "done" and h.steps_seen.search == "wait")
	local p = h.view.sheet
	assert(p.plan and p.steps == nil and p.search_ms == nil and h.plan_search_ms == nil)
	h.ask("longer", { id = p.move_id, generation = p.generation })
	local q = h.view.sheet
	assert(h.plan_search_ms == 15000 and q.search_ms == 15000 and not q.longer and q.plan and q.generation == p.generation)
	h.ask("longer", { id = q.move_id, generation = q.generation })
	assert(h.count("plan") == 2)
	h.confirm()
	h.tick(10)
	assert(h.count("apply") == 1 and h.count("resume") == 1)
end

-- Resolving Kit recovers the disk first. The move still needs fresh consent.
do
	local h = harness("Spheres")
	h.plan_extra = { refuse = "kit_adoption", adoption = { id = "kit-doomed", phase = "done" } }
	local blocked = h.open()
	h.ask("kit-adoption", { id = blocked.move_id, generation = "old", adoption_id = "kit-doomed", choice = "undo" })
	h.ask("kit-adoption", { id = blocked.move_id, generation = blocked.generation, adoption_id = "other", choice = "done" })
	assert(h.count("kit_adoption") == 0)
	h.ask("kit-adoption", { id = blocked.move_id, generation = blocked.generation, adoption_id = "kit-doomed", choice = "undo" })
	assert(h.count("kit_adoption") == 1 and h.view.sheet.adoption_busy == "undo")
	h.finish_adoption()
	local next = h.view.sheet
	assert(next.generation ~= blocked.generation and next.plan.id == "after-kit" and not next.error)
	assert(h.count("apply") == 0)
	h.confirm()
	h.tick(10)
	assert(h.count("apply") == 1)
end

-- A new desktop uses the adoption entry even when the original sheet has gone.
for _, host in { "Simul", "Spheres" } do
	for _, choice in { "done", "undo" } do
		for _, crash in { "before CLI", "after CLI", "timeout" } do
			local h = harness(host)
			h.plan_extra = { refuse = "kit_adoption", adoption = { id = "original", source = FROM .. "/bundle", phase = "done" } }
			local blocked = h.open()
			h.hold_kit_status = crash == "before CLI"
			h.ask("kit-adoption", { id = blocked.move_id, generation = blocked.generation, adoption_id = "original", choice = choice })
			local token = h.last_token
			if crash ~= "before CLI" then h.timeout_kit = true; h.finish_adoption(crash == "after CLI") end
			if crash == "after CLI" then h.adoption_journal.source = TO .. "/bundle" end -- A later move rebased the settled entry.
			if crash ~= "timeout" then
				h.view = {}; h.queue_api.kv.set(Move.KEY, nil)
				h.hold_kit_status = false; h.reload(); h.tick(5)
				if crash == "before CLI" then h.finish_adoption() end
			end
			h.tick(5)
			assert(h.inbox.get(h.queue_api, token).state == "done", host .. ": " .. choice .. " " .. crash)
			assert(h.count("kit_adoption") == 1 and h.adoption_project == FROM and h.count("apply") == 0)
		end
	end
end

for _, host in { "Simul", "Spheres" } do
	local h = harness(host)
	h.plan_extra = { refuse = "kit_adoption", adoption = { id = "split", phase = "done" } }
	local blocked = h.open()
	h.ask("kit-adoption", { id = blocked.move_id, generation = blocked.generation, adoption_id = "split", choice = "done" })
	assert(h.adoption_project == FROM)
	h.pause_checks(4)
	assert(h.view.sheet.plan.adoption.remaining == 4 and h.count("apply") == 0)
	h.ask("kit-adoption", { id = h.view.sheet.move_id, generation = h.view.sheet.generation, adoption_id = "split", choice = "done" })
	h.finish_adoption()
	assert(h.view.sheet.plan.id == "after-kit" and h.count("apply") == 0)
end

-- Maintenance does not bypass a Tern run. Retry the scan and take fresh
-- consent before stopping the idle omp or moving anything.
do
	local h = harness("Spheres")
	h.run = { id = "runner", pane = 6, owner = "main", cwd = FROM, label = "Run" }
	local blocked = h.open()
	assert(blocked.error == "Stop its runs before you move the folder")
	h.ask("maintenance", { id = blocked.move_id, generation = blocked.generation })
	assert(h.view.sheet.maintenance and h.view.sheet.error == blocked.error)
	h.confirm()
	assert(h.count("stop") == 0 and h.count("apply") == 0)
	h.run = nil
	h.ask("maintenance", { id = h.view.sheet.move_id, generation = h.view.sheet.generation })
	assert(h.view.sheet.maintenance and not h.view.sheet.error)
	h.confirm()
	h.tick(10)
	assert(h.count("apply") == 1 and h.count("resume") == 1)
end

-- A controller must not recover the other plugin's suspended pane actions.
do
	local h = harness("Spheres")
	h.panes = { id = "simul-pending", phase = "stopping", revision = 1, agents = { agent(3) } }
	h.tick(4)
	assert(h.view.storage_error == "Recover the move in Simul")
	assert(h.count("stop") == 0 and h.count("apply") == 0 and h.count("resume") == 0)
end

-- Spheres cannot start an agent under an unproved destination policy.
do
	local h = harness("Spheres")
	h.disk_fail = { { id = "spheres", why = "The spheres file changed" } }
	h.journal_extra = { steps = { "spheres" }, resume = { state = "blocked", reasons = {{ id = "spheres", why = "The spheres file changed" }} } }
	h.open()
	h.confirm()
	h.tick(10)
	assert(h.count("apply") == 1 and h.count("resume") == 0)
	assert(h.view.active.disk.resume.reasons[1].why == "The spheres file changed" and h.panes.phase == "resume-blocked")
	h.retry_change = "spheres"
	h.retry_receipt = function(disk) disk.resume = { state = "allowed" } end
	h.ask("retry", { id = h.view.active.id, change = "spheres" }); h.tick(12)
	assert(h.count("resume") == 1 and h.path("resume") == TO .. "/sub" and h.panes == nil)
end

-- A missed pane inside a known alias or the destination never passes the
-- standalone reconciliation, even if its window is not attached.
do
	local panes = {
		{ pane = 3, kind = "agent", cwd = FROM, state = "working" },
		{ pane = 4, cwd = "/tmp/alias/sub", parked = true },
		{ pane = 5, kind = "agent", cwd = TO },
		{ pane = 6, kind = "agent", cwd = FROM, state = "exited" },
		{ pane = 7, kind = "plugin", cwd = FROM },
	}
	local aliases = { ["/tmp/alias"] = true }
	assert(Window.unverified_panes(panes, { [3] = true }, FROM, TO, aliases) == "Spheres cannot stop unverified Tern panes: 4, 5")
	assert(Window.unverified_panes(panes, { [3] = true, [4] = true, [5] = true }, FROM, TO, aliases) == nil)
end

-- A wake races the normal poll, never a second request. The helper requires
-- exactly one replacement pane, one launch and a verified end.
do
	local Messages = require("../lib/move_messages")
	local owner = require("./helpers/folder_move_owner")
	local pkg = { name = "Simul", move = Move, window = Window }
	for _, route in { "direct", "reload", "secondary", "missing", "no-hook" } do
		local writes, starts, wakes, redirects = 0, 0, 0, 0
		local recorded = true
		owner(pkg, 1, "retained", function() end, function(cx, runtime, store)
			local receive, busy
			local get, set = runtime.kv.get, runtime.kv.set
			local function serve(token)
				local request = get(Move.STOP_REQUEST)
				local reply = get(Move.STOP_REPLY)
				if busy or not request or (token and request.token ~= token)
					or (reply and reply.token == request.token) then return false end
				busy = true
				starts += 1
				-- A 2 s poll + 4.5 s child fits the original deadline, but not
				-- if a silent send takes 6 s before the window writes the request.
				runtime.timer(4500, function()
					set(Move.STOP_REPLY, store(request))
					busy = false
				end)
				return true
			end
			runtime.kv.set = function(key, value)
				set(key, value)
				if key ~= Move.STOP_REQUEST then return end
				writes += 1
				runtime.timer(2000, function() serve(nil) end)
			end
			if route == "missing" then return end
			runtime.on = function(_, fn) receive = fn end
			Messages.install(runtime, { owns = function() return route ~= "secondary" end },
				{ pane_store = serve }, {})
			cx.hosts.send = function(_, target, data)
				local request = get(Move.STOP_REQUEST)
				recorded = recorded and target == "local" and request and request.token == data.token
				if route == "reload" then
					-- The host vanishes after the write, before it can hear the
					-- wake or answer. Only the new host's kv poll runs.
					return { next = function(_, done)
						runtime.timer(6000, function() done(nil, "send timed out", cx) end)
					end }
				end
				if route == "no-hook" then error("plugin simul has no `message` handler on this host") end
				local ack = receive({ data = data })
				if ack.ok then wakes += 1 elseif ack.via_kv then redirects += 1 end
			end
		end)
		assert(recorded and writes == 2 and starts == 2, "claim or proof missing or replayed: " .. route)
		if route == "direct" then assert(wakes == 2, "the lease holder did not start the pending work immediately") end
		if route == "secondary" then assert(redirects == 2, "the secondary stole the pending request") end
	end
end

-- A window that shows another host opens no tab there, and lists none of its panes.
do
	local owner = require("./helpers/folder_move_owner")
	local packages = { { name = "Simul", move = Move, window = Window },
		{ name = "Spheres", move = require("../spheres/lib/folder_move"), window = require("../spheres/lib/folder_move_window") } }
	for _, pkg in packages do
		owner(pkg, 1, "away", function() end)
		owner(pkg, 2, "away-late", function() end)
	end
	local listed = owner(packages[1], 3, "remote-panes", function() end)
	assert(listed == "61", "the inventory is not the local panes: " .. tostring(listed))
	for seed, pkg in packages do
		listed = owner(pkg, 3 + seed, "no-hosts", function() end)
		assert(listed == "61,62", pkg.name .. ": an unreadable host list dropped a pane: " .. tostring(listed))
	end
	local Page = require("../lib/v_move")
	for _, away in { true, false } do
		local tabs, toasts = 0, {}
		local cx = { hosts = { list = function() return { { kind = if away then "remote" else "local", current = true } } end },
			session = { panes = function() return {} end },
			new_block = function() tabs += 1; return 1 end,
			toast = function(_, _, title) table.insert(toasts, title) end }
		Page.simul_route({ url = "tern-simul-move:///tmp/project" }, cx)
		assert(tabs == (if away then 0 else 1) and (#toasts == 1) == away, "the folder move link opened a tab on another host")
		-- The shell link of a finished move.
		cx.layout = { new_tab = function() tabs += 1; return 1 end }
		local was, stored = getfenv(Move.state).tern, {}
		local api = { fs = { exists = function(path) return path == TO .. "/." end }, now = function() return 0 end,
			plugin = { data = "/fixture/data" },
			kv = { get = function(key) return if key == Move.KEY then { records = {{ id = "m", to = TO, phase = "finished",
				disk = { outcome = "success" } }} } else stored[key] end, set = function(key, value) stored[key] = value end } }
		getfenv(Move.state).tern, getfenv(Page.shell_route).tern = api, api
		tabs, toasts = 0, {}
		Page.shell_route({ url = "tern-spheres-move-shell://" .. TO }, cx)
		getfenv(Move.state).tern, getfenv(Page.shell_route).tern = was, was
		assert(tabs == (if away then 0 else 1) and toasts[1] == (if away then "Could not open a shell in this folder" else nil),
			"the shell link opened a tab on another host: " .. tostring(toasts[1]))
	end
end

print("folder move: consent, pane phases, reload, outcomes, retry and keys pass")

-- The remembered places of a window: a move rekeys them on top of a write that
-- another process's write lost, not on the value it put back.
do
	local store = {}
	local api = { kv = { get = function(k) return copy(store[k]) end, set = function(k, v) store[k] = copy(v) end },
		fs = { exists = function() return false end } }
	local C = require("../lib/contracts")
	local key = C.places_key("main")
	local function memory(...)
		local sessions = {}
		for _, id in { ... } do sessions[id] = { name = "p", project = "/p", cwd = FROM } end
		return { schema = C.SCHEMA, sessions = sessions }
	end
	Kv.set(api, key, memory("1"))
	local old = store[key]
	Kv.set(api, key, memory("1", "2"))
	store[key] = old
	Keys.places(api, "main", FROM, TO)
	assert(store[key].sessions["2"] ~= nil and store[key].sessions["2"].cwd == TO, "a lost remembered place is rekeyed, not dropped")
end
