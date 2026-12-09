-- Run with Luau. After -a, pass [count [first-seed [handoff|awaits|upgrade|gate11|gate12|owner|agent-check|sheet-binding]]].
-- Run the exact-release upgrade matrix with tests/folder_move_release_upgrade.test.sh.
-- The handoff mode also runs against versions that predate durable records.
-- Use gate11 for the old CLI that cannot store a refusal receipt; upgrade uses the new CLI contract.
local Fake = require("./helpers/fake_ui")
local request_fs = require("./helpers/move_request_fs")
local ReleaseFixture = require("./helpers/move_release_fixture")
local Simul, Spheres = require("../lib/folder_move"), require("../spheres/lib/folder_move")
local packages: { any } = {
	{ name = "Simul", move = Simul, requests = if Simul.REQUEST then nil else require("../lib/move_requests"),
		window = require("../lib/folder_move_window"), page = require("../lib/v_move"), ui = require("../lib/view_ui") },
	{ name = "Spheres", move = Spheres, requests = if Spheres.REQUEST then nil else require("../spheres/lib/move_requests"),
		window = require("../spheres/lib/folder_move_window"), page = require("../spheres/lib/v_move"), ui = require("../spheres/lib/view_ui") },
}

local function release_package(name, version)
	local dir = "../releases/" .. version .. (if name == "Spheres" then "/spheres/lib" else "/lib")
	return { name = name, move = require(dir .. "/folder_move"), window = require(dir .. "/folder_move_window"),
		requests = if version == "0.363.1" then nil else require(dir .. "/move_requests"),
		page = require(dir .. "/v_move"), ui = require(dir .. "/view_ui") }
end

local PROFILE, OWNER, RELEASE = "/fixture/profile", "phone", "release:watcher"
local PHASES = { "planned", "waiting", "dispatched", "native", "policy", "done" }
local CUTS = { "before running", "after running", "before status reply", "after status reply" }
local LOST_WINDOW = "fixture: the desktop process stopped"
local DELAY, CLOSE_WAIT, CLOSE_NATIVE, CUT = 1, 2, 4, 8
local CHURN = DELAY + CLOSE_WAIT + CLOSE_NATIVE + CUT
local function has(churn, event) return bit32.band(churn, event) ~= 0 end
local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local function check(ok, invariant, detail)
	if not ok then error(invariant .. " | " .. (detail or ""), 0) end
end

local function random(seed)
	local state = seed % 2147483646 + 1
	return function(n)
		state = state * 16807 % 2147483647
		return state % n + 1
	end, function(saved)
		if saved then state = saved end
		return state
	end
end

local function project(name, pane, rollback, release, staged)
	local from = "/fixture/source/" .. name
	return { name = name, from = from, to = "/fixture/destination/" .. name,
		link = "link:" .. from .. "/rules", rollback = rollback, release = release, staged = staged,
		agent = if pane then { pane = pane, owner = "desktop", session = "session-" .. pane, state = "working", title = name,
			file = PROFILE .. "/sessions/2026_session-" .. pane .. ".jsonl", cwd = from, profile = PROFILE,
			pid = 100 + pane, started = 20, cwd_id = "1:" .. pane, kind = "direct", argv = { "omp" }, user = "fixture" } else nil }
end

local function move_generation(record)
	return record.generation or record.id
end

-- The fixture models the host and CLI, not the coordinator's state machine. A
-- native receipt, a CLI resume verdict, and delivery to the desktop are separate events.
local function world(pkg, seed, trace, churn)
	local Move, Requests, Window, V = pkg.move, pkg.requests, pkg.window, pkg.page
	local legacy = not Requests or not Requests.get
	-- Keep the historical reproduction runnable before actions carried a generation.
	local bound_actions = Move.retry_resume and debug.info(Move.retry_resume, "a") == 3
	local rand, random_state = random(seed)
	local h = { now = 0, projects = {}, moves = {}, issued = {}, replies = {},
		desktop = { left = true }, inventory = {}, serial = 0, ctx = { ui = {} } }
	h.adoptions = {}
	local data, pane, current, in_desktop, archive = {}, nil, nil, nil, {}
	local api = { now = function() return h.now end,
		kv = { get = function(k) return copy(data[k]) end, set = function(k, v) data[k] = copy(v) end } }
	local _, save_files, load_files = request_fs(api)
	local encode, decode = api.json.encode, api.json.decode
	api.json.encode = function(value) return encode(copy(value)) end
	api.json.decode = function(text) return copy(decode(text)) end
	getfenv(Move.state).tern = api
	getfenv(V.act).tern = api
	pkg.ui.use(Fake.ui)

	local function note(text)
		if trace[#trace] ~= text then table.insert(trace, text) end
	end
	h.note = note
	h.owner_case = function(case) return require("./helpers/folder_move_owner")(pkg, seed, case, note) end
	-- The coordinator can catch an I/O exception. Keep the first violation
	-- outside its callbacks so it cannot turn into an ordinary job refusal.
	local function observe(ok, invariant, detail)
		if ok then return end
		h.violation = h.violation or invariant .. " | " .. detail
		error(h.violation, 0)
	end
	local function start_omp(m)
		m.resumes += 1
		observe(m.resumes == 1, "resumed the same agent twice", m.project.name)
		note("launch omp " .. m.project.name)
	end
	local function guard()
		if in_desktop and in_desktop ~= current then error(LOST_WINDOW, 0) end
	end
	local function crash(label)
		if not current then return end
		note("crash " .. current.name .. " " .. label)
		h.desktop[current.name], current = nil, nil
		h.reopen_at = h.now + 3100 * rand(6)
	end
	local function migration_edge(edge)
		if h.migration_cut ~= edge then return end
		h.migration_cut, h.migration_hit = nil, edge
		crash(edge)
		error(LOST_WINDOW, 0)
	end
	local function cut(at, request)
		if request and request.token == h.cut_token and at == h.cut_at and not h.cut_hit then
			h.cut_hit = true
			crash(at)
			error(LOST_WINDOW, 0)
		end
	end
	local fs = api.fs
	local write, read, remove, set = fs.write, fs.read, fs.remove, api.kv.set
	-- The old acknowledgement says only that a window read the request.
	-- The handoff scenarios still require the effect in the native journal.
	local function watched_request()
		local token = h.cut_token
		if not token then return nil end
		if not legacy then return Requests.get(api, token) end
		local view = data[Move.KEY]
		return { token = token, state = if view and view.received == token then "running" else "queued" }
	end
	local function saving(persist, key, value)
		guard()
		local before = in_desktop and not h.cut_hit and watched_request()
		-- Compare the public record, not storage names or encoding. A temporary
		-- file write is not the save boundary if the store later renames it.
		if before and before.state == "queued" and h.cut_at == "before running" and not h.cut_hit then
			local prev = if persist == set then copy(data[key]) elseif fs.exists(key) then read(key) else nil
			persist(key, value)
			local after = watched_request()
			if after and after.state == "running" then
				if persist == set then set(key, prev) elseif prev then write(key, prev) else remove(key) end
				cut("before running", before)
			end
			return
		end
		persist(key, value)
		local attempt_cut = before and h.cut_at == "after attempt save" and not before.attempt
		local after = before and (before.state == "queued" or attempt_cut) and watched_request()
		if after and after.state == "running" then
			if attempt_cut and after.attempt then cut("after attempt save", after) end
			cut("after running", after)
		end
	end
	fs.write = function(path, text) saving(write, path, text) end
	fs.remove = function(path) guard(); remove(path) end
	fs.rename = function(from, to)
		saving(write, to, read(from))
		remove(from)
	end
	api.kv.set = function(k, v) saving(set, k, v) end

	local function own(w)
		return current == w and Window.elect(h.inventory, h.now, h.leader) == w.name
	end
	local function within(w, work)
		in_desktop = w
		local ok, why = pcall(work)
		in_desktop = nil
		if not ok and not tostring(why):find(LOST_WINDOW, 1, true) then error(why, 0) end
	end
	local function job(w, fn, request, late)
		table.insert(h.replies, { w = w, fn = fn, request = request, late = late })
	end
	-- Durable I/O and delivery are separate. The process can write a receipt
	-- even when the desktop never gets the reply.
	local function fault_at(kind, id, edge)
		local first = h.first_timeout
		if first and first.kind == kind and first.id == id and edge == "before reply" then
			h.first_timeout = nil
			note("timeout " .. kind .. " before reply")
			return true
		end
		local f = h.fault
		if not f or f.hit or f.kind ~= kind or f.id ~= id or f.edge ~= edge then return false end
		f.hit = true
		local at = kind .. " " .. edge
		if f.timeout then note("timeout " .. at); return true end
		crash(at)
		error(LOST_WINDOW, 0)
	end
	local function exchange(w, kind, id, effect, done, request)
		local function send(values)
			job(w, function()
				if fault_at(kind, id, "before reply") or not values then
					done(nil, "The CLI reply timed out")
				else
					done(table.unpack(values, 1, values.n))
				end
				fault_at(kind, id, "after reply")
			end, request)
		end
		if fault_at(kind, id, "before call") then return send(nil) end
		return job(w, function()
			if not own(w) then note("ignore delayed launch from " .. w.name); return nil end
			if fault_at(kind, id, "before journal") then return send(nil) end
			local values = table.pack(effect())
			if fault_at(kind, id, "after journal") then return send(nil) end
			return send(values)
		end, nil, kind == "pane launch")
	end
	local function disk(m)
		local p, failed = m.project, {}
		if m.link or m.disk_link then table.insert(failed, { id = p.link, why = "The link changed" }) end
		local hold_why = m.hold_why or "The provider holds the lock"
		if m.hold then table.insert(failed, { id = RELEASE, why = hold_why }) end
		local calls
		if p.release then
			calls = {}
			for _, row in m.releases do
				table.insert(calls, { phase = "release", provider = "watcher", outcome = if p.rollback then "aborted" else "moved",
					request = row.request, result = { status = row.status, why = row.why } })
			end
		end
		local resume = if not m.policy and seed % 2 == 0 then nil
			elseif not m.policy then { state = "blocked", reasons = {{ id = "spheres", why = "Policy verification is pending", action = "recover" }} }
			elseif m.hold then { state = "blocked", reasons = {{ id = RELEASE, why = hold_why }} }
			elseif p.agent and m.link then { state = "blocked", reasons = {{ id = p.link, why = "The rollback link changed" }} }
			else { state = "allowed" }
		return { exec_id = m.id, id = "plan-" .. p.name, from = p.from, to = p.to,
			outcome = if m.unknown then "unknown" elseif p.rollback then "refused" else "success",
			refused = if p.rollback then "The folder did not move" else nil,
			kit_bridge = if p.rollback then (if m.link then { relayBlocked = p.link } else { done = true }) else nil,
			steps = if p.release then { RELEASE } else {},
			done = if p.disk_link and not m.disk_link then { p.link } elseif p.release and not m.hold then { RELEASE } else {}, failed = failed,
			provider_calls = calls, resume = resume, repairs = if next(m.repairs) then copy(m.repairs) else nil }
	end
	local function move_for(p, id)
		local m = { project = p, id = id, link = p.rollback, disk_link = p.disk_link, hold = p.release, launch = 1,
			dispatches = 0, resumes = 0, link_attempts = 0, release_attempts = 0, repairs = {},
			releases = if p.release then {{ status = "failed", why = "The provider holds the lock" }} else {} }
		h.moves[id], p.move = m, m
		return m
	end
	local function io_for(w)
		local function saved(r)
			pane = copy(r)
			Move.host_fence(pane, nil, api, pkg.name)
		end
		local function resume_route(entry, r, prior)
			if Window.resume_route then return Window.resume_route(h.desktop, w.name, entry) end
			-- The historical adapter has no pure selector. Capture the real
			-- command it publishes, without running any Tern timer or pane job.
			local command = "folder_move_command_v1"
			getfenv(Window.tick).tern = api
			api.runtime = { os = "macos" }
			local function noop() end
			api.getenv, api.timer, api.on = noop, noop, noop
			local function empty() return {} end
			local cx = { window_key = function() return w.name end, session = { panes = empty },
				hosts = { list = empty }, agents = { list = empty } }
			if not pkg.old_pane_job then
				if pkg.name == "Spheres" then Window.install() end
				local new = Move.new
				Move.new = function(opts) pkg.old_pane_job = opts.resume_agent; return { tick = noop } end
				local ok, why = pcall(Window.tick, cx)
				Move.new = new
				if not ok then error(why, 0) end
			else Window.tick(cx) end
			pkg.old_pane_job(r, entry, true, prior, noop)
			local sent = api.kv.get(command)
			api.kv.set(command, nil)
			return sent and next(sent.owners)
		end
		return {
			controller = pkg.name, request_api = api, now = api.now, hash = function(s) return s end,
			id = function() h.serial += 1; return tostring(h.serial) end,
			receive = if not legacy then nil else function(received)
				if Requests then return Requests.receive(api, received) end
				local req = api.kv.get(Move.REQUEST)
				if not req or req.token == w.received then return nil end
				w.received = req.token
				return req
			end,
			owns = function() return own(w) end,
			load = function()
				local saved_view = api.kv.get(Move.KEY)
				migration_edge("after migration read")
				return saved_view
			end,
			save = function(v)
				if not own(w) then return end
				migration_edge("before projection save")
				api.kv.set(Move.KEY, v)
				local probe, r = h.repark_probe, v.active
				if probe and not probe.record and r and r.id == probe.move.id and r.phase == "resume-blocked"
					and (probe.move.recover_calls or 0) > probe.recoveries then
					probe.record = copy(r)
					probe.native_revision, probe.native_checkpoint = pane.revision, pane.checkpoint_token
					note("startup republishes the provider blocker at native revision " .. pane.revision)
				end
			end,
			discover = function(done)
				if h.native_owner_changed then
					Move.host_fence(pane, nil, api, pkg.name)
					h.native_owner_changed = nil
				end
				done(true, nil, copy(pane))
			end,
			cancelled = function(generation) return api.kv.get(Move.CANCEL .. generation) == true end,
			ack_cancel = function(generation) api.kv.set(Move.CANCEL .. generation, nil) end,
			checkpoint = function(r, done)
				guard()
				if pane and pane.id ~= r.id then return done(false, "Another move owns the pane record") end
				if type(r.id) ~= "string" or not r.id:match("^[A-Za-z0-9][A-Za-z0-9_-]*$") or #r.id > 96 then
					h.invalid_checkpoint = true
					note("pane CLI rejects the checkpoint without an execution ID")
					return done(false, "Invalid move execution id")
				end
				saved(r)
				if h.lose_park_ack and (r.phase == "rollback-blocked" or r.phase == "resume-blocked") then
					h.park_ack_lost = true
					note("old host keeps the parked checkpoint; desktop misses its reply")
					return
				end
				migration_edge("after first new checkpoint")
				return done(true)
			end,
			retire = function(r, done)
				guard()
				if h.hold_retire then note("old desktop stops before retiring its pane record"); return end
				local m = h.moves[r.id]
				local finished_check = m and m.project.agent_check and r.agents[1]
					and (r.agents[1].resume == "deferred" or r.agents[1].resume == "failed" or r.agents[1].resume == "done")
				local pane_safe = not m or not m.project.stopped or m.resumes == 1
					or finished_check or (m.project.pane_error and m.resume_failure == m.project.pane_error)
				local settled = not m or (m.native and m.policy and not m.link and pane_safe)
				observe(settled, "fence retired before its move completed", h:label(r.id))
				observe(pane and pane.id == r.id and pane.finishing, "fence retired before its move completed", h:label(r.id))
				note("retire " .. h:label(r.id))
				h.last_retired = pane
				if m and m.project.agent_check then archive[r.id] = copy(pane) end
				pane = nil
				Move.host_fence(nil, r.id, api, pkg.name)
				done(true)
			end,
			retry_resume = function(req, done)
				observe(not pane and archive[req.id] and archive[req.id].finishing, "check did not use a retired move", req.id)
				local r = copy(archive[req.id])
				observe(not bound_actions or req.generation == move_generation(r), "check reopened the wrong move generation", req.id)
				local a = r.agents[1]
				observe(a.pane == req.pane and a.resume == "deferred", "check reopened the wrong pane", req.id)
				r.finishing, r.phase, r.revision = nil, "resuming", r.revision + 1
				r.resume_request = { token = req.token, pane = req.pane }
				r.checkpoint_token = req.token
				a.resume, a.resume_why = "checking", nil
				for i = #r.failed, 1, -1 do
					if r.failed[i].id == "agent:" .. a.pane then table.remove(r.failed, i) end
				end
				saved(r)
				note("reopen retired pane " .. a.pane)
				done(true, nil, copy(r))
			end,
			scan = function(r, done)
				local p = assert(h.projects[r.from])
				done({ agents = if p.agent and not p.stopped then { copy(p.agent) } else {}, runs = {}, shells = {} })
			end,
			offer = function(r, done)
				if h.hold_offer then note("old desktop waits for a refreshed preview"); return end
				done(copy(r))
			end,
			plan = function(r, _, done)
				local p = assert(h.projects[r.from])
				local journal = p.adoption
				local review = if journal and not journal.closed and journal.phase ~= "undone" then copy(journal) else nil
				if review and review.undo then review.phase = "undoing" end
				done({ id = "plan-" .. p.name, from = r.from, to = r.to, omp_profile = PROFILE, projects = {},
					refuse = if review then "kit_adoption" else nil, adoption = review,
					changes = if p.rollback or p.disk_link then {{ id = p.link, kind = "link", path = p.from .. "/rules", expected = "../Kit/rules" }} else {},
					providers = if p.release then {{ id = "watcher", label = "Watcher", holds = true }} else {} })
			end,
			adoption_status = function(id, done)
				exchange(w, "Kit status", id, function()
					note("read Kit journal " .. id)
					return copy(h.adoptions[id])
				end, done)
			end,
			kit_adoption = function(entry, choice, root, done)
				exchange(w, "Kit action", entry.id, function()
					local p = h.projects[root]
					local j = h.adoptions[entry.id]
					observe(j and p and p.adoption == j, "Kit action used the wrong adoption ID", entry.id)
					observe(not j.closed and j.phase ~= "undone", "Kit action ran twice", entry.id)
					if p.kit_refusal then
						local token = entry.request_token
						observe(type(token) == "string", "Kit refusal has no request token", entry.id)
						j.adoptionRefusals = j.adoptionRefusals or {}
						observe(not j.adoptionRefusals[token], "Kit action ran twice for one token", entry.id)
						j.adoptionRefusals[token] = { choice = choice, why = p.kit_refusal }
						note("write Kit refusal " .. j.id .. " " .. choice)
						return false, p.kit_refusal
					end
					if choice == "undo" or entry.phase == "undoing" then
						j.phase, j.undo = "undone", j.undo or "undo-" .. j.id
					else
						j.closed = true
					end
					note("write Kit journal " .. j.id .. " " .. (if j.phase == "undone" then "undo" else "done"))
					return true
				end, done)
			end,
			fenced = function(r) return pane ~= nil and pane.id == r.id end,
			stop_agent = function(r, entry, done)
				guard()
				local p = assert(h.projects[r.from])
				p.stopped = true
				for _, agent in pane.agents do if agent.pane == entry.pane then agent.stop = "stopped" end end
				pane.revision += 1
				Window.stop_receipt(api, r.id, entry, { phase = "done", value = "stopped" })
				done("stopped", nil, pane.revision)
			end,
			recover_stop = function(r, entry, done)
				local receipt = Window.stop_receipt(api, r.id, entry)
				done(if receipt then receipt.value else "uncertain", nil, pane.revision)
			end,
			rescan = function(_, done) done(true) end,
			destination = function(r, done) done(r) end,
			apply = function(r, done)
				guard()
				local p = assert(h.projects[r.from])
				local m = h.moves[r.id] or move_for(p, r.id)
				m.dispatches += 1
				observe(m.dispatches == 1, "native dispatch ran twice", p.name)
				note("dispatch " .. p.name)
				if not p.staged then m.native, m.policy = true, true end
				-- The process has launched. The native receipt will arrive on its own.
				done(nil)
			end,
			status = function(r, done)
				local m = h.moves[r.id]
				local token = if not legacy and h.cut_token then Requests.get(api, h.cut_token) else nil
				local entry = pane and pane.id == r.id and pane.agents and pane.agents[1]
				local resume = entry and (entry.resume == "checking" or entry.resume == "intent")
				exchange(w, if resume then "resume status" else "move status", r.id, function()
					local journal = if m and m.native then disk(m) else nil
					return { live = m ~= nil and not m.native, launch = m and { pid = 401, started = tostring(m.launch) },
						journal = journal, resume = journal and journal.resume }
				end, function(receipt, why)
					if receipt and receipt.journal then
						m.read_native = true
						m.allowed_seen = m.allowed_seen or (receipt.resume and receipt.resume.state == "allowed")
					end
					done(receipt, why)
				end, if token and token.id == r.id and token.state == "running" then token else nil)
			end,
			recover = function(r, confirmation, done)
				if type(confirmation) == "function" then done, confirmation = confirmation, nil end
				exchange(w, "recover", r.id, function()
					local m = assert(h.moves[r.id])
					local token = r.request_token
					if token and m.repairs[token] then return disk(m) end
					m.recover_calls = (m.recover_calls or 0) + 1
					if m.repair_block == "lock" then
						note("CLI lock is busy")
						return { exec_id = r.id, outcome = "pending", busy = true, refused = "moves_locked" }
					elseif m.repair_block == "missing" then
						note("CLI reply is missing")
						return nil, "The CLI reply timed out"
					elseif m.identity_error then
						note("CLI refuses changed folder identity")
						if m.record_validation and token then
							m.repairs[token] = { op = "rollback-retry", why = m.identity_error }
						end
						return nil, m.identity_error
					end
					if m.link then
						m.link_attempts += 1
						if m.unjam_link then m.link = false end
						note("repair link " .. m.project.name .. (if m.link then " fails" else " succeeds"))
					end
					m.launch += 1
					if token then
						m.repairs[token] = { op = if confirmation then "recover-confirm" else "rollback-retry",
							confirmation = confirmation, why = if m.link then "The link changed" else nil }
					end
					return disk(m)
				end, done)
			end,
			retry = function(r, change, done)
				h.retry_starts = (h.retry_starts or 0) + 1
				exchange(w, if change == RELEASE then "provider Retry" else "disk Retry", r.id, function()
					local m = assert(h.moves[r.id])
					local token = r.request_token
					if token and (#token > 96 or not token:match("^[A-Za-z0-9][A-Za-z0-9_-]*$")) then
						note("CLI rejects invalid request ID")
						return nil, "Invalid move execution id"
					end
					if token and m.repairs[token] then return disk(m) end
					if change == m.project.link and m.project.disk_link then
						observe(m.disk_link and pane and pane.resume_request, "disk Retry did not run during the pane check", m.project.name)
						m.disk_link = false
						m.repairs[token] = { op = "retry", change = change }
						note("disk Retry saves repaired link")
						return disk(m)
					end
					if token then
						for _, row in m.releases do if row.request == token then return disk(m) end end
					end
					observe(change == RELEASE and m.project.release, "repair ran against the wrong move", h:label(r.id))
					m.release_attempts += 1
					if m.unjam_release then m.hold = false end
					m.release_request = token
					m.launch += 1
					local why = if m.hold then "The provider holds the lock" else nil
					table.insert(m.releases, { status = if m.hold then "failed" else "released", request = token, why = why })
					note("release " .. m.project.name .. (if m.hold then " fails" else " succeeds"))
					if fault_at("provider receipt", r.id, "after journal") then return nil, "The CLI reply timed out" end
					if token then m.repairs[token] = { op = "retry", change = change, why = why } end
					return disk(m)
				end, done)
			end,
			keys = function(_, done) done({}) end,
			resume_agent = function(r, entry, _, prior, done)
				local function resolved(ok, why)
					if ok == nil then return done(nil, why) end
					return exchange(w, "pane receipt", r.id, function()
						for _, saved in pane.agents do
							if saved.pane ~= entry.pane then continue end
							if saved.resume ~= "checking" and saved.resume ~= "intent" and saved.resume ~= "launched" and saved.resume ~= "consumed" then continue end
							saved.resume = if ok == "deferred" then "deferred" elseif ok then "done" else "failed"
							saved.resume_why = if ok == true then nil else why
							pane.revision += 1
							break
						end
						if not ok then h.moves[r.id].resume_failure = why end
						note(if ok == "deferred" then "record deferred pane" elseif ok then "verify resumed pane " .. h:label(r.id) else "record failed pane: " .. why)
						return ok, why
					end, done)
				end
				local m = h.moves[r.id]
				if m.project.agent_check then
					if not r.resume_request then return resolved("deferred", "The replacement pane exited.") end
					if m.project.agent_check == "already-open" then
						local environment = getfenv(Window.tick)
						local prior_api = environment.tern
						local ok, reply, reason = pcall(h.owner_case, "already-open")
						environment.tern = prior_api
						getfenv(Move.state).tern = api
						Move.host_fence(pane, nil, api, pkg.name)
						if not ok then error(reply, 0) end
						if reply == false then return resolved(false, reason) end
						return done(reply, reason)
					end
				end
				local owner
				if m.project.route_resume then
					owner = resume_route(entry, r, prior)
					note("route resume to " .. tostring(owner))
					if m.project.expected_owner and h.desktop[m.project.expected_owner] then
						observe(owner == m.project.expected_owner, "resume bypassed the live original owner", tostring(owner))
					end
					if not owner or not h.desktop[owner] then
						return exchange(w, "owner reply", r.id, function()
							return nil, "The owning window did not verify its panes"
						end, done)
					end
				end
				observe(m and m.allowed_seen and m.policy and not m.hold, "resumed without a CLI allowed verdict", h:label(r.id))
				local reclaim
				local replacement = m.replacement
				if replacement and Window.resume_observation then
					local file, cwd = entry.file, r.to
					local views = {}
					m.observations = (m.observations or 0) + 1
					if h.desktop[replacement.window] and (not m.project.hide_evidence or m.observations > 2) then
						views[replacement.window] = { panes = { {
							pane = replacement.pane, cwd = cwd, exited = if replacement.alive then nil else 0,
							omp_session_file = if m.resumes == 1 then file else nil,
							args = { "start-resume " .. r.id .. " " .. replacement.token },
						} } }
					end
					local evidence, detail = Window.resume_observation(views, entry, r.id, file, cwd, function() return nil end)
					note("pane evidence " .. evidence)
					if evidence == "resumed" then
						observe(m.resumes == 1 and detail == replacement.pane, "recorded resume without an exact native launch", m.project.name)
						return resolved(true)
					elseif evidence == "waiting" or evidence == "uncertain" then
						return exchange(w, "pane observation", r.id, function() return nil, evidence end, done)
					elseif evidence == "reclaim" then
						observe(not replacement.alive and views[replacement.window] ~= nil, "reclaimed a pane without proof that its starter exited", m.project.name)
						reclaim = true
					end
				end
				if prior and not reclaim then
					note("observe prior pane launch " .. m.project.name)
					return resolved(m.resumes == 1, "No pane shows the resumed session")
				end
				if m.project.pane_error then return resolved(false, m.project.pane_error) end
				return exchange(w, "pane claim", r.id, function()
					for _, saved in pane.agents do
						if saved.pane ~= entry.pane then continue end
						local available = saved.resume == "checking" or (saved.resume == "intent"
							and (saved.resume_token ~= nil or entry.resume == "intent")) or reclaim
						observe(available, "pane launch has no owner claim", h:label(r.id))
						h.serial += 1
						saved.resume_token = if h.old_claim then nil else "launch-" .. h.serial
						saved.resume = "intent"
						saved.replacement, saved.resume_window, saved.resume_starter = nil, nil, nil
						pane.revision += 1
						note("save pane claim " .. m.project.name)
						return true, saved.resume_token
					end
					return nil, "The original pane is gone"
				end, function(claimed, token)
					if not claimed then return done(nil, token) end
					note("receive pane claim " .. m.project.name)
					return exchange(w, "pane launch", r.id, function()
						local saved
						for _, candidate in pane.agents do if candidate.pane == entry.pane then saved = candidate; break end end
						if not saved or saved.resume ~= "intent" or saved.resume_token ~= token then
							return nil, "The pane claim changed"
						end
						if token then
							saved.resume = if m.project.modern_consume and Window.resume_observation then "consumed" else "launched"
							pane.revision += 1
						end
						if not m.project.exec_gap then start_omp(m); return true end
						local replacement = { move = m, pane = 600 + pane.revision, window = owner or w.name,
							token = token, alive = true }
						m.replacement = replacement
						saved.replacement, saved.resume_window = replacement.pane, replacement.window
						saved.resume_starter = { pid = replacement.pane, started = "starter-" .. replacement.pane }
						note("consume resume token")
						if m.project.exec_gap == "dies" and not m.dead_starter then
							m.dead_starter, replacement.alive = true, false
							note("replacement exits before omp")
						else
							replacement.exec_at = h.now + 62000
							h.pending_starter = replacement
						end
						fault_at("pane consume", r.id, "after journal")
						return nil, "The replacement has not started omp"
					end, resolved)
				end)
			end,
			check = function(r, done) done({ id = r.plan.id, found = {} }) end,
		}
	end

	function h:add(p) self.projects[p.from] = p; return p end
	function h:label(id) return if self.moves[id] then self.moves[id].project.name else tostring(id) end
	function h:verify()
		if self.violation then error(self.violation, 0) end
		for _, p in self.projects do
			if p.move then check(p.move.dispatches <= 1, "native dispatch ran twice", p.name) end
			local fenced = pane ~= nil and pane.from == p.from
			if fenced and pane.resume_request then
				p.check_took_fence = p.check_took_fence or Move.destructive(p.from) or Move.destructive(p.to)
				continue
			end
			check(Move.destructive(p.from) == fenced and Move.destructive(p.to) == fenced,
				"fence changed for the wrong move", p.name .. (if fenced then " lost its fence" else " acquired an unrelated fence"))
		end
		for _, issued in self.issued do
			if legacy then
				local view = data[Move.KEY]
				if issued.state == "queued" and view and view.received == issued.token then
					issued.state = "acknowledged"
					note(issued.label .. " -> acknowledged")
				end
				continue
			end
			local record = Requests.get(api, issued.token)
			check(record ~= nil and record.token == issued.token and record.op == issued.op,
				"request vanished or changed identity", issued.label)
			if issued.id then check(record.id == issued.id, "request changed its target move", issued.label) end
			if issued.generation then check(record.generation == issued.generation, "request changed its move generation", issued.label) end
			local previous, next_state = issued.state, record.state
			check(next_state == "queued" or next_state == "running" or next_state == "done" or next_state == "rejected",
				"invalid request state", issued.label)
			check((previous ~= "running" or next_state ~= "queued") and
				((previous ~= "done" and previous ~= "rejected") or previous == next_state), "request state went backwards", issued.label)
			if previous ~= next_state then note(issued.label .. " -> " .. next_state) end
			issued.state = next_state
			if previous ~= next_state and self:terminal(issued) and issued.journal then
				local expected, why = issued.journal()
				check(next_state == expected, "request terminal state disagrees with its journal",
					issued.label .. ": " .. next_state .. " versus " .. expected)
				check(not why or (record.reason and record.reason:find(why, 1, true)),
					"request rejection did not report the journal failure", issued.label .. ": " .. tostring(record.reason))
			end
			if next_state == "rejected" then
				check(type(record.reason) == "string" and #record.reason > 0, "request rejected without a reason", issued.label)
			end
		end
	end
	function h:tap(action, label, via, expect_ignored)
		local token
		if not Requests then
			if via then via()
			elseif action.op == "open" then Move.open(action.ctx)
			elseif action.op == "confirm" then Move.confirm(action.digest, action.generation)
			elseif action.op == "wait" then Move.wait(action.digest, action.generation)
			elseif action.op == "retry" then Move.retry(action.id, action.change)
			elseif action.op == "rollback-retry" then Move.retry_rollback(action.id, action.generation)
			else error("unsupported action in the historical fixture: " .. action.op, 0) end
			local req = api.kv.get(Move.REQUEST)
			if req then token = req.token end
		elseif via then
			local put = Requests.put
			Requests.put = function(runtime, request) token = put(runtime, request); return token end
			local ok, why = pcall(via)
			Requests.put = put
			if not ok then error(why, 0) end
		else token = Requests.put(api, action) end
		if expect_ignored then
			check(token == nil, "stale sheet action queued a request", label)
			note("ignore " .. label)
			return
		end
		check(token ~= nil, "phone tap did not publish a request", label)
		if not legacy then check(Requests.waiting(api), "phone request cannot wake a desktop window", label) end
		local issued = { token = token, op = action.op, id = action.id, generation = if bound_actions then action.generation else nil,
			label = label, state = "queued" }
		table.insert(self.issued, issued)
		note("tap " .. label)
		self:verify()
		return issued
	end
	function h:view() return Move.state(api) end
	function h:record(p)
		for _, r in self:view().records do if r.from == p.from then return r end end
		return nil
	end
	function h:checking_pane() return pane and pane.resume_request end
	-- Take a real phone request from a historical recovery review, then close
	-- that review. Only the native journal and the request survive the close.
	function h:historical_rollback(p)
		local id, generation = "historical-" .. p.name, "review-" .. p.name
		local m = move_for(p, id)
		m.native, m.policy, m.unjam_link = true, true, true
		local view = api.kv.get(Move.KEY) or { records = {} }
		local with_review = copy(view)
		local receipt = disk(m)
		table.insert(with_review.records, {
			id = id, controller = pkg.name, project = p.name, from = p.from, to = p.to, phase = "rollback-blocked",
			plan = { id = receipt.id, from = p.from, to = p.to }, disk = { outcome = receipt.outcome,
				rollback = { path = p.from .. "/rules", target = "../Kit/rules", why = "The link changed" } },
		})
		with_review.recovery = { id = id, generation = generation, owner = OWNER }
		api.kv.set(Move.KEY, with_review)
		local issued = self:tap({ op = "rollback-retry", id = id, generation = generation }, "historical link Retry")
		api.kv.set(Move.KEY, view)
		return issued
	end
	function h:step()
		self.now += self.tick_ms or 3100
		local starter = self.pending_starter
		if starter and self.now >= starter.exec_at then
			self.pending_starter = nil
			if starter.alive then start_omp(starter.move) end
		end
		-- The dead window's last heartbeat can still win the election. The
		-- new window must wait for it to expire, even if the phone is online.
		if not next(self.desktop) and self.now >= (self.reopen_at or 0) then
			local name = if self.leader == "left" then "right" else "left"
			self.desktop[name] = true; note("open " .. name)
		end
		for name in self.desktop do self.inventory[name] = { at = self.now } end
		for _, beat in self.inventory do beat.seen_s = os.time() - math.floor((self.now - beat.at) / 1000) end
		api.kv.set("folder_move_inventory_v1", self.inventory)
		local leader = Window.elect(self.inventory, self.now, self.leader)
		if leader and self.desktop[leader] then
			self.leader = leader
			if not current or current.name ~= leader then
				for _, issued in self.issued do
					if not legacy and not self:terminal(issued) then
						check(Requests.waiting(api), "interrupted request cannot wake the next window", issued.label)
						break
					end
				end
				local w = { name = leader }
				current = w; w.runner = Move.new(io_for(w))
			end
		end
		local reply = self.replies[1]
		if reply and (not has(churn, DELAY) or rand(4) ~= 1) then
			table.remove(self.replies, 1)
			within(reply.w, function()
				if not own(reply.w) and not reply.late then return end
				if reply.request then note("status reply " .. self:label(reply.request.id)) end
				cut("before status reply", reply.request)
				reply.fn()
				cut("after status reply", reply.request)
			end)
		end
		if current and own(current) then within(current, current.runner.tick) end
		self:verify()
	end
	function h:until_(test, invariant, detail)
		for _ = 1, 100 do
			if test() then return end
			self:step()
		end
		check(test(), invariant, detail)
	end
	function h:close(stay_offline)
		if current then note("close " .. current.name); self.desktop[current.name] = nil end
		current = nil
		self.reopen_at = self.now + 3100 * rand(6)
		if not stay_offline then for _ = 1, 5 do self:step() end end
	end
	function h:open(p)
		return self:tap({ op = "open", ctx = { from = p.from, to = p.to, project = p.name,
			sphere = "work", projects = {}, controller = pkg.name, owner = OWNER } }, "open " .. p.name)
	end
	function h:plan(p)
		self:settled(self:open(p))
		local sheet
		self:until_(function()
			sheet = self:view().sheet
			return sheet and sheet.from == p.from and sheet.digest ~= nil
		end, "unrelated move could not reach its plan", p.name)
		return sheet
	end
	function h:consent(p, sheet, op, label)
		return self:tap({ op = op, id = sheet.move_id, digest = sheet.digest, generation = sheet.generation }, label or op .. " " .. p.name)
	end
	function h:sheet_action(key)
		local panel = V.sheet(self.ctx, function() return "/fixture" end, OWNER)
		local button = panel and Fake.by_key(panel, key)
		local action = button and Fake.act(button)
		check(action ~= nil, "move preview did not offer the action", key)
		return action
	end
	function h:tap_sheet(action, op, label, expect_ignored)
		local act, value = action:match("^([^=]+)=(.+)$")
		return self:tap({ op = op }, label, function() V.act(self.ctx, act, value, OWNER) end, expect_ignored)
	end
	function h:policy(p)
		p.move.policy = true; note("CLI policy receipt " .. p.name)
	end
	function h:finish(p)
		self:until_(function()
			local m = p.move
			local settled = m and (not p.agent or m.resumes == 1 or (p.pane_error and m.resume_failure == p.pane_error))
			return settled and (not pane or pane.id ~= m.id)
		end,
			"move did not finish after the CLI allowed it", p.name)
	end
	function h:release(p, label, via_page)
		local r = assert(self:record(p))
		local action = { op = "retry", id = r.id, generation = move_generation(r), change = RELEASE }
		return self:tap(action, label, if not via_page then nil else function()
			local value
			for _, row in V.checks(nil, p.from, { name = p.name }, nil, self:view().records) do
				for _, fix in row.fixes do if fix.kind == "retry" and fix.target == RELEASE then value = fix.action end end
			end
			check(value ~= nil, "provider Retry missing from the page", p.name)
			V.page_act(self.ctx, nil, p.from, { name = p.name }, "page-mv-fix", value:match("=(.+)$"), nil, OWNER)
		end)
	end
	function h:rollback(p, label, via_page)
		local r = assert(self:record(p))
		-- Provider release can move the record through resuming before the
		-- coordinator presents its still-unrepaired link again.
		local sheet
		self:until_(function()
			sheet = self:view().sheet
			return sheet and sheet.id == r.id and sheet.rollback
		end, "rollback review missing from the page", p.name)
		return self:tap({ op = "rollback-retry", id = r.id, generation = sheet.generation }, label, if not via_page then nil else function()
			local panel = V.sheet(self.ctx, function() return "/fixture" end, OWNER)
			local go = panel and Fake.by_key(panel, "go")
			local act = go and Fake.act(go)
			check(act and act:match("^move%-confirm="), "rollback Retry missing from the page", p.name)
			if bound_actions then check(act == "move-confirm=" .. r.id .. ":" .. sheet.generation, "rollback Retry lost its review binding", p.name) end
			V.act(self.ctx, "move-confirm", act:match("=(.+)$"), OWNER)
		end)
	end
	function h:check_agent(p)
		local r = assert(self:record(p))
		local action = { op = "retry-resume", id = r.id, generation = move_generation(r), change = "agent:" .. p.agent.pane }
		return self:tap(action, "Check again", function()
			local card = V.parked_card(pkg.name, nil, "/fixture", self:view())
			local button = card and Fake.by_key(card, "f1")
			local action = button and Fake.act(button)
			check(action and action:match("^move%-parked%-fix="), "Check again missing from finished move", p.name)
			V.act(self.ctx, "move-parked-fix", action:match("=(.+)$"), OWNER)
		end)
	end
	function h:link_action(p)
		for _, row in V.checks(nil, p.to, { name = p.name }, nil, self:view().records) do
			for _, fix in row.fixes do
				if fix.kind == "retry" and fix.target == p.link then return fix.action end
			end
		end
	end
	function h:repair_link(p)
		local value = self:link_action(p)
		check(value ~= nil, "disk Retry missing from the page", p.name)
		local r = assert(self:record(p))
		return self:tap({ op = "retry", id = r.id, generation = move_generation(r), change = p.link }, "link Retry", function()
			V.page_act(self.ctx, nil, p.to, { name = p.name }, "page-mv-fix", value:match("=(.+)$"), nil, OWNER)
		end)
	end
	function h:adopt(p, choice)
		local sheet = self:plan(p)
		return self:tap({ op = "kit-adoption", id = sheet.move_id, generation = sheet.generation }, "Kit " .. choice, function()
			local panel = V.sheet(self.ctx, function() return "/fixture" end, OWNER)
			local button = panel and Fake.by_key(panel, "kit-" .. choice)
			local action = button and Fake.act(button)
			check(action ~= nil, "Kit action missing from the move sheet", choice)
			V.act(self.ctx, "move-kit-" .. choice, action:match("=(.+)$"), sheet.owner)
		end)
	end
	function h:terminal(issued)
		return issued.state == "done" or issued.state == "rejected" or issued.state == "acknowledged"
	end
	function h:settled(issued)
		self:until_(function() return self:terminal(issued) end, "request never reached a terminal state", issued.label)
	end
	function h:check_page()
		local view = self:view()
		local card = V.parked_card(pkg.name, nil, "/fixture", view)
		local shown = if card then Fake.text(card) else ""
		for _, issued in self.issued do
			check(self:terminal(issued), "request never reached a terminal state", issued.label .. " is " .. issued.state)
			if issued.state == "rejected" then
				local record = Requests.get(api, issued.token)
				check(shown:find(record.reason, 1, true), "rejection reason not visible on the page", issued.label .. ": " .. record.reason)
			end
		end
	end
	function h:legacy_release(p, prior)
		self:close(true)
		-- The old phone writes this shape to shared KV before the new window starts.
		local token = tostring(self.now) .. ":table: 0x" .. string.format("%x", seed)
		api.kv.set("folder_move_request_v1", { token = token, op = "retry", id = p.move.id, change = RELEASE })
		if prior then
			local view = api.kv.get(Move.KEY)
			view.received = token
			if prior ~= "finished" then
				view.retry = { id = p.move.id, change = RELEASE, attempt = true,
					previous_launch = { pid = 401, started = tostring(p.move.launch) } }
			else
				view.retry = nil
			end
			if prior ~= "unfinished" then
				p.move.release_attempts += 1
				p.move.launch += 1
				table.insert(p.move.releases, { status = "failed", why = "The provider holds the lock" })
			end
			api.kv.set(Move.KEY, view)
			note("old desktop left " .. prior .. " Retry in KV")
			if prior == "finished" then return token end
		end
		note("old phone queues Retry with colon token")
		for _, row in V.checks(nil, p.from, { name = p.name }, nil, self:view().records) do
			for _, fix in row.fixes do if fix.kind == "retry" and fix.target == RELEASE and fix.pending then return token end end
		end
		error("legacy Retry is not visible before the new desktop starts", 0)
	end
	-- The release boundary drops callbacks and retains only host state.
	local persisted = { "now", "projects", "moves", "adoptions", "desktop", "inventory", "serial",
		"leader", "reopen_at", "last_retired" }
	function h:release_start(arrange)
		local saved = self.release_input
		if saved then
			for _, key in persisted do self[key] = saved.host[key] end
			data, pane, archive = saved.kv, saved.pane, saved.archive
			current = if saved.window then { name = saved.window } else nil
			load_files(saved.files)
			random_state(saved.random)
			note("load host state from the release fixture")
			return table.unpack(saved.args, 1, saved.args.n)
		end
		local args, host = table.pack(arrange()), {}
		for _, key in persisted do host[key] = self[key] end
		self.release_output = ReleaseFixture.encode({ host = host, kv = data, pane = pane, archive = archive,
			window = current and current.name, files = save_files(), random = random_state(), args = args })
		return table.unpack(args, 1, args.n)
	end

	function h:upgrade_release(next_pkg, version, cut_point, phone_first)
		self:close(true)
		table.clear(self.replies)
		table.clear(self.issued)
		Move.host_fence(nil, nil, if phone_first then nil else api, pkg.name)
		pkg = next_pkg
		Move, Requests, Window, V = pkg.move, pkg.requests, pkg.window, pkg.page
		legacy = not Requests or not Requests.get
		bound_actions = Move.retry_resume and debug.info(Move.retry_resume, "a") == 3
		self.migration_cut = cut_point
		getfenv(Move.state).tern = api
		getfenv(V.act).tern = api
		pkg.ui.use(Fake.ui)
		if pane then Move.host_fence(pane, nil, if phone_first then nil else api, pkg.name) end
		note("reload production from release " .. version)
	end
	function h:cancel_action(p)
		for _, row in V.checks(nil, p.from, { name = p.name }, nil, self:view().records) do
			for _, fix in row.fixes do if fix.kind == "cancel" then return fix.action end end
		end
	end
	function h:migrated_desktop() return current and current.runner.loaded end
	function h:cancel_wait(action)
		V.act(self.ctx, "move-cancel", action:match("=(.+)$"), OWNER)
		note("tap saved wait Cancel")
	end
	function h:release_consent(sheet, op, writer)
		if not writer then
			return self:tap({ op = op }, "old " .. op, function() Move[op](sheet.digest, sheet.generation) end).token
		end
		-- A 0.364.0 phone can write a durable request while a 0.363.1 window
		-- still owns the ID-less draft. Use that phone's actual writer.
		getfenv(writer.move.state).tern = api
		local put, token = writer.requests.put, nil
		writer.requests.put = function(runtime, action) token = put(runtime, action); return token end
		local ok, why = pcall(writer.move[op], sheet.digest, sheet.generation)
		writer.requests.put = put
		if not ok then error(why, 0) end
		check(token ~= nil, "0.364.0 phone did not queue consent")
		note("0.364.0 phone queues " .. op)
		return token, writer.requests.get(api, token).id
	end
	function h:request_state(token)
		if not legacy then return self:request(token).state end
		local view = api.kv.get(Move.KEY)
		return if view and view.received == token then "acknowledged" else "queued"
	end
	function h:release_retry(p)
		return self:tap({ op = "retry", id = p.move.id }, "old Retry", function() Move.retry(p.move.id, RELEASE) end).token
	end
	function h:request(token) return token and Requests.get(api, token) end
	function h:pane_receipt() return copy(pane) end
	function h:phone_parked() return api.kv.get(Move.PARKED) end
	function h:change_parked_revision()
		pane.revision += 1
		pane.checkpoint_token = "newer-native-checkpoint"
		note("native pane checkpoint advances while the phone is offline")
	end
	function h:watch_repark(move)
		-- Let the old heartbeat expire before measuring the new window's
		-- grace period. Keep its reply and tick events below that period.
		self.now = math.max(self.reopen_at, self.now + 12000)
		self.tick_ms = 200
		self.repark_probe = { move = move, recoveries = move.recover_calls or 0 }
		return self.repark_probe
	end
	function h:replace_native_pane(record, project)
		check(not current and record.id ~= pane.id and record.revision == pane.revision,
			"fixture did not replace the native owner at the same revision", project.name)
		self:add(project)
		self.moves[record.id] = project.move
		pane, self.native_owner_changed = record, true
		Move.host_fence(pane, nil, nil, pkg.name)
		note("reconnect finds another native execution at the same revision")
	end
	function h:tap_parked(label, op, id, owner)
		local card = V.parked_card(pkg.name, nil, "/fixture", self:view())
		local button = Fake.find(card, function(node)
			local act = Fake.act(node)
			return act and act:match("^move%-parked%-fix=") and Fake.text(node) == label
		end)
		local action = button and Fake.act(button)
		check(action ~= nil, "upgraded phone did not render the parked action", label)
		return self:tap({ op = op, id = id }, label .. " from the parked phone card", function()
			V.act(self.ctx, "move-parked-fix", action:match("=(.+)$"), owner)
		end)
	end
	function h:check_pending_rollback(req)
		check(not self:terminal(req), "transient CLI failure ended the request", req.label)
		local panel = V.sheet(self.ctx, function() return "/fixture" end, OWNER)
		local pending = panel and Fake.by_key(panel, "pending")
		check(pending ~= nil, "retryable rollback is not visible on the page", req.label)
	end
	function h:check_pane_failure(p)
		for _, row in V.checks(nil, p.to, { name = p.name }, nil, self:view().records) do
			if row.sub == p.pane_error then return end
		end
		error("stopped agent has no visible failure reason | " .. p.name, 0)
	end
	function h:assert_other_fence(id)
		if not pane then return end
		local owner = pane.id
		check(owner ~= id, "fixture has no independent fence to check")
		Move.host_fence(nil, id, api, pkg.name)
		self:verify()
	end
	function h:cleanup() Move.host_fence(nil, nil, api, pkg.name) end
	return h
end

local function scenario(h, seed, churn)
	local phase = PHASES[(seed - 1) % #PHASES + 1]
	local cut_at = CUTS[math.floor((seed - 1) / #PHASES) % #CUTS + 1]
	local release_first = math.floor((seed - 1) / (#PHASES * #CUTS)) % 2 == 0
	local cut_link = math.floor((seed - 1) / (2 * #PHASES * #CUTS)) % 2 == 0
	local local_cut = math.floor((seed - 1) / (4 * #PHASES * #CUTS)) % 2 == 1
	local older = h:add(project("older", nil, false, true, false))
	local historical = h:add(project("historical", nil, true, false, false))
	local primary = h:add(project("primary", 31, true, true, true))
	local second = h:add(project("second", nil, false, false, false))
	local third = h:add(project("third", nil, false, false, false))
	local function start(p) h:consent(p, h:plan(p), "confirm") end

	start(older); h:finish(older)
	local first_release = h:release(older, "old release (fails)", true)
	h:settled(first_release)
	check(older.move.release_attempts >= 1 and older.move.hold, "failed release did not leave its own work", older.name)
	older.move.unjam_release = true

	local old_second, old_third = h:plan(second), h:plan(third)
	local sheet = h:plan(primary)
	local function contest(at)
		if phase ~= at then return end
		h.note("interleave at " .. at)
		local a = h:consent(second, old_second, "confirm", "stale consent second")
		local b = h:consent(third, old_third, "wait", "stale consent third")
		local stale = h:tap({ op = "recover-open", id = "missing-move", generation = "missing-generation", owner = OWNER }, "reopen missing recovery")
		local link, rel
		local function release() rel = h:release(older, "old release (succeeds)") end
		local function rollback() link = h:historical_rollback(historical) end
		if release_first then release(); rollback() else rollback(); release() end
		if has(churn, CUT) and not local_cut then
			h.cut_token, h.cut_at = (if cut_link then link else rel).token, cut_at
		end
		if math.floor((seed - 1) / 6) % 2 == 1 then h:release(older, "second tap of old release") end
		local open_second, open_third = h:open(second), h:open(third)
		h:settled(rel)
		check(not older.move.hold and rel.state == "done", "another move's phase blocked a provider release", at)
		h:settled(link)
		check(not historical.move.link and link.state == "done", "another move's phase blocked a rollback retry", at)
		h:settled(stale)
		check(stale.state == "rejected", "missing recovery was not rejected", at)
		h:settled(a); h:settled(b)
		check(a.state == "rejected" and b.state == "rejected", "another move accepted stale consent", at)
		h:settled(open_second); h:settled(open_third)
		if at == "planned" then
			-- Either preview can replace an unconfirmed plan. Use fresh consent.
			local current = h:view().sheet
			if not current or current.generation ~= sheet.generation then sheet = h:plan(primary) end
		end
		h:assert_other_fence(older.move.id)
	end
	contest("planned")
	h:consent(primary, sheet, "wait")
	h:until_(function() local r = h:record(primary); return r and r.phase == "waiting" end, "move did not keep Wait and move consent", primary.name)
	contest("waiting")
	if has(churn, CLOSE_WAIT) and seed % 2 == 0 then h:close() end
	primary.agent.state = "idle"; h.note("agent becomes idle")
	h:until_(function() return primary.move ~= nil end, "native move did not dispatch", primary.name)
	contest("dispatched")
	primary.move.native = true; h.note("native receipt primary")
	contest("native")
	h:until_(function() return primary.move.read_native end, "native receipt never reached the desktop", primary.name)
	if has(churn, CLOSE_NATIVE) and seed % 3 == 0 then h:close() end
	h:policy(primary)
	contest("policy")
	h:until_(function()
		local r = h:record(primary)
		return r and r.phase == "rollback-blocked" and h:view().sheet ~= nil
	end, "rollback never became actionable", primary.name)

	local function repair(link, succeed, page)
		local m = primary.move
		if link then m.unjam_link = succeed else m.unjam_release = succeed end
		local label = (if link then "link retry" else "provider retry") .. (if succeed then " (succeeds)" else " (fails)")
		local before = if link then m.link_attempts else m.release_attempts
		local req = if link then h:rollback(primary, label, page) else h:release(primary, label, page)
		-- Some seeds cut a local repair whose effect can precede its reply.
		if local_cut and has(churn, CUT) and not h.cut_token then h.cut_token, h.cut_at = req.token, cut_at end
		h:settled(req)
		check((not succeed or req.state == "done") and (if link then m.link_attempts else m.release_attempts) > before,
			"independent repair never reached its CLI journal", label)
		check((if link then m.link else m.hold) ~= succeed, "repair changed the wrong work", label)
	end
	repair(release_first, false, true)
	repair(not release_first, false, true)
	-- Two other moves can ask for a plan while the recovery request is queued.
	-- Their requests must not erase the repair or clear its fence.
	local a, b = h:open(second), h:open(third)
	repair(release_first, true, false)
	repair(not release_first, true, false)
	h:settled(a); h:settled(b)
	h:finish(primary)
	contest("done")
	start(second); h:finish(second)
	start(third); h:finish(third)
	for _, req in h.issued do h:settled(req) end
	h:check_page()
	check(not has(churn, CUT) or h.cut_hit, "scheduled cut did not reach the handoff", cut_at)
end

-- Check each effect in isolation. A lost tap must not mask another failure.
-- These cases use the same phone, desktop and CLI fixture on older revisions
-- that cannot report a durable terminal state.
local function handoff(h, seed, churn)
	local kind = (seed - 1) % 4
	local function release_project(name)
		local p = h:add(project(name, nil, false, true, false))
		h:consent(p, h:plan(p), "confirm")
		h:finish(p)
		p.move.unjam_release = true
		return p
	end
	if kind == 0 then
		local older, newer = release_project("older"), release_project("newer")
		h:release(older, "first queued Retry")
		h:release(newer, "second queued Retry")
		h:until_(function() return not older.move.hold and not newer.move.hold end,
			"two queued Retry taps did not both reach the CLI", "two move IDs")
	elseif kind == 1 or kind == 2 then
		local older = release_project("older")
		local current = h:add(project("current", 32, false, false, true))
		h:consent(current, h:plan(current), "wait")
		h:until_(function() local r = h:record(current); return r and r.phase == "waiting" end,
			"fixture did not reach Wait and move", current.name)
		if kind == 2 then
			current.agent.state = "idle"; h.note("agent becomes idle")
			h:until_(function() return current.move ~= nil end, "fixture did not acquire the move fence", current.name)
		end
		local phase = if kind == 1 then "Wait and move" else "another move holds the fence"
		h.note(phase)
		h:release(older, "release Retry")
		h:until_(function() return not older.move.hold end, "another move blocked a provider release", phase)
	else
		local p = h:add(project("rollback", nil, true, false, false))
		h:consent(p, h:plan(p), "confirm")
		h:until_(function() local r = h:record(p); return r and r.phase == "rollback-blocked" end,
			"fixture did not reach rollback", p.name)
		p.move.unjam_link = true
		local retry = h:rollback(p, "rollback Retry", true)
		if has(churn, CUT) then h.cut_token, h.cut_at = retry.token, "after running" end
		h:until_(function() return not p.move.link end, "rollback Retry did not reach the CLI", "desktop closes after saving the token")
		check(not has(churn, CUT) or h.cut_hit, "scheduled cut did not reach the handoff", "after running")
	end
end

local AWAIT_TARGETS = {
	{ "resume", "resume status" }, { "resume", "pane launch" }, { "resume", "pane receipt" },
	{ "release", "provider Retry" }, { "release", "move status" },
	{ "rollback", "recover" }, { "rollback", "move status" },
	{ "done", "Kit action" }, { "undo", "Kit action" },
	{ "done", "Kit status" }, { "undo", "Kit status" },
}
local AWAIT_EDGES = { "before call", "before journal", "after journal", "before reply", "after reply",
	"before journal", "before reply" }
local AWAIT_COUNT = #AWAIT_TARGETS * #AWAIT_EDGES
local AWAIT_SWEEP = 2 * AWAIT_COUNT + 12
local function awaits(h, seed, churn)
	local slot = (seed - 1) % AWAIT_SWEEP
	local target = AWAIT_TARGETS[slot % #AWAIT_TARGETS + 1]
	local family, kind = target[1], target[2]
	local index = math.floor(slot / #AWAIT_TARGETS) % #AWAIT_EDGES + 1
	local edge, timeout = AWAIT_EDGES[index], index > 5
	local expected_failure = slot >= AWAIT_COUNT
	local extra = slot - 2 * AWAIT_COUNT
	if extra >= 4 then
		family, kind, edge = "done", "Kit action", "before reply"
		timeout = extra % 2 == 1
		if extra >= 8 and extra < 10 then family = "undo" end
	elseif extra >= 0 then
		family, kind, edge = "release", "provider receipt", "after journal"
		timeout, expected_failure = extra % 2 == 1, extra >= 2
	end
	local function arm(id)
		if has(churn, CUT) then h.fault = { id = id, kind = kind, edge = edge, timeout = timeout } end
	end
	local function start(p)
		h:consent(p, h:plan(p), "confirm")
		h:until_(function() return p.move ~= nil end, "fixture did not dispatch", p.name)
	end
	local function parked(p)
		h:until_(function() local r = h:record(p); return r and r.phase == "rollback-blocked" end,
			"fixture did not reach rollback", p.name)
	end
	if family == "resume" then
		local p = h:add(project("resume", 33, false, false, false))
		p.agent.state = "idle"
		start(p)
		arm(p.move.id)
		if h.fault and timeout then
			h:until_(function()
				local r = h:record(p)
				if h.fault.hit and r and r.phase == "resume-blocked" then
					h:tap({ id = r.id, generation = move_generation(r), op = "recover-open", owner = OWNER }, "recheck resume")
					return true
				end
				return p.move.resumes == 1 and h.fault.hit
			end, "could not recover the pane launch", kind .. " " .. edge)
		end
		h:finish(p)
	elseif family == "release" or family == "rollback" then
		local p = h:add(project(family, nil, true, family == "release", false))
		start(p)
		parked(p)
		if family == "release" then
			p.move.unjam_link = true
			local rollback = h:rollback(p, "complete rollback", true)
			h:settled(rollback)
			h:finish(p)
			check(not p.move.link and p.move.hold, "fixture needs a completed rollback and a failed release")
		end
		arm(p.move.id)
		local before = if family == "release" then p.move.release_attempts else p.move.link_attempts
		p.move.unjam_release, p.move.unjam_link = not expected_failure, not expected_failure
		local req = if family == "release" then h:release(p, "provider Retry", true) else h:rollback(p, "rollback Retry", true)
		req.journal = function()
			local attempts = if family == "release" then p.move.release_attempts else p.move.link_attempts
			if attempts <= before then return "no new receipt" end
			local row = p.move.repairs[req.token]
			if not row and family == "release" then
				for _, call in p.move.releases do if call.request == req.token then row = call; break end end
			end
			if row then return if row.why then "rejected" else "done", row.why end
			if next(p.move.repairs) then return "receipt for a different token" end
			if family == "release" and p.move.hold then return "rejected", "The provider holds the lock" end
			if family == "rollback" and p.move.link then return "rejected", "The link changed" end
			return "done"
		end
		h:settled(req)
		if req.state == "rejected" then h:check_page() end
	else
		local p = h:add(project("adoption", nil, false, false, false))
		local id = "chosen-adoption"
		local other = { id = "other-adoption", op = "adopt-bundle", phase = "done" }
		local finish_undo = extra == 4 or extra == 5
		local paused = extra >= 10
		local refusal = if paused then "Other manifests still refer to this bundle"
			elseif extra >= 6 then "The bundle changed after the check" else nil
		p.kit_refusal = refusal
		p.adoption = { id = id, op = "adopt-bundle", source = p.from .. "/bundle", phase = "done",
			undo = if finish_undo then "existing-undo" else nil, remaining = if paused then 2 else nil }
		h.adoptions[id], h.adoptions[other.id] = p.adoption, other
		local req = h:adopt(p, family)
		local choice = if finish_undo then "undo" else family
		arm(id)
		if h.fault and kind == "Kit status" then h.first_timeout = { kind = "Kit action", id = id } end
		local function expect(req, may_refuse)
			req.journal = function()
				local row = h.adoptions[id]
				local failed = row.adoptionRefusals and row.adoptionRefusals[req.token]
				if failed and failed.choice == choice then return "rejected", failed.why end
				local complete = if choice == "undo" then row.phase == "undone" and row.undo ~= nil else row.closed == true
				return if complete and not may_refuse then "done" else "no terminal receipt"
			end
			h:settled(req)
		end
		expect(req, refusal ~= nil)
		if refusal then
			check(req.state == "rejected", "Kit action ignored the refusal receipt", id)
			h:check_page()
			-- The same adoption ID has an old refusal. A fresh tap can still succeed.
			p.kit_refusal = nil
			expect(h:adopt(p, family), false)
		end
		check(not other.closed and other.phase == "done", "Kit action changed a different adoption journal", other.id)
		check(not p.move, "Kit action dispatched a move without fresh consent", id)
	end
	check(not h.fault or h.fault.hit, "scheduled await fault did not occur", kind .. " " .. edge)
end

local UPGRADE_CASES = 8
local function upgrade(h, seed, churn, old_native)
	local case = (seed - 1) % UPGRADE_CASES + 1
	local function start(p)
		h:consent(p, h:plan(p), "confirm")
		h:until_(function() return p.move ~= nil end, "fixture did not dispatch", p.name)
	end
	if case <= 2 or case == 8 then
		local p = h:add(project("claimed-pane", 34, false, false, false))
		h.old_claim = old_native
		p.agent.state = "idle"
		if case == 8 then p.pane_error = "The original pane cannot be verified" end
		start(p)
		if case <= 2 and has(churn, CUT) then
			h.fault = { id = p.move.id, kind = "pane claim", edge = if case == 1 then "after journal" else "after reply" }
		end
		h:finish(p)
		if p.pane_error then h:check_pane_failure(p) end
	elseif case == 3 then
		local p = h:add(project("legacy", nil, false, true, false))
		start(p); h:finish(p)
		p.move.unjam_release = true
		h:legacy_release(p)
		h:until_(function() return not p.move.hold end, "upgraded Retry never dispatched", "old KV token contains colons")
		h:until_(function()
			local req = h:request(p.move.release_request)
			return req and req.state == "done"
		end, "upgraded Retry has no terminal receipt", p.name)
	else
		local p = h:add(project("rollback", nil, true, false, false))
		start(p)
		h:until_(function() local r = h:record(p); return r and r.phase == "rollback-blocked" end,
			"fixture did not reach rollback", p.name)
		local m = p.move
		m.unjam_link = true
		local before = m.recover_calls or 0
		if case == 4 or case == 5 then
			local reason = "The Kit move bridge changed: " .. p.from
			m.identity_error, m.record_validation = reason, not old_native
			local denied = h:rollback(p, "Retry with changed folder identity", true)
			denied.journal = function() return "rejected", reason end
			if has(churn, CUT) then
				h.fault = { id = m.id, kind = "recover", edge = "before reply", timeout = case == 5 }
			end
			h:until_(function() return (m.recover_calls or 0) > before end, "CLI did not validate the repair", p.name)
			if not old_native then
				-- The first refusal survives a lost reply and even a later restore of the folder.
				m.identity_error = nil
				h.note("restore original folder identity")
			end
			h:until_(function() return h:terminal(denied) end, "permanent CLI refusal stayed queued", reason)
			check(m.link, "a refused token repaired the folder", p.name)
			h:check_page()
			m.identity_error = nil
			local fresh = h:rollback(p, "Retry with original folder identity", true)
			check(fresh.token ~= denied.token, "new Retry reused a refused token", p.name)
			h:settled(fresh)
			check(fresh.state == "done" and not m.link, "fresh Retry did not repair the folder", p.name)
		else
			m.repair_block = if case == 6 then "lock" else "missing"
			local req = h:rollback(p, "rollback Retry with transient CLI refusal", true)
			h:until_(function() return (m.recover_calls or 0) > before end, "CLI did not see the Retry", p.name)
			for _ = 1, 12 do h:step() end
			h:check_pending_rollback(req)
			if has(churn, CLOSE_WAIT) and seed % 3 == 0 then h:close(); h:check_pending_rollback(req) end
			m.repair_block = nil
			h.note("transient refusal clears")
			h:settled(req)
			check(req.state == "done" and not m.link, "retryable request did not finish when the CLI returned", req.label)
		end
	end
	check(not h.fault or h.fault.hit, "scheduled upgrade fault did not occur", tostring(case))
end

-- The original validator returns an error before it can persist a receipt.
local function gate11(h, seed, churn) return upgrade(h, seed, churn, true) end

local WINDOW_CASES = 7
local function gate12(h, seed, churn)
	local case = (seed - 1) % WINDOW_CASES + 1
	if case <= 4 then
		local p = h:add(project("pane", 41, false, false, false))
		p.agent.state = "idle"
		p.agent.owner = if case == 1 then "left" else "right"
		p.route_resume = true
		p.expected_owner = p.agent.owner
		if case ~= 1 then h.desktop.right = true end
		if case >= 3 then
			p.exec_gap = if case == 3 then "lives" else "dies"
			p.modern_consume = math.floor((seed - 1) / WINDOW_CASES) % 2 == 1
			p.hide_evidence = case == 4 and seed % 2 == 1
		end
		h:consent(p, h:plan(p), "confirm")
		h:until_(function() return p.move ~= nil end, "fixture did not dispatch", p.name)
		if case ~= 2 and has(churn, CUT) then
			h.fault = { id = p.move.id, kind = if case == 1 then "pane claim" else "pane consume", edge = "after journal" }
		end
		h:finish(p)
		check(not h.fault or h.fault.hit, "scheduled window fault did not occur", tostring(case))
	else
		local p = h:add(project("upgrade", nil, false, true, false))
		h:consent(p, h:plan(p), "confirm"); h:finish(p)
		p.move.unjam_release = true
		local has_receipt = case == 7 and math.floor((seed - 1) / WINDOW_CASES) % 2 == 1
		local prior = if case == 5 then "finished" elseif has_receipt then "unread result" elseif case == 7 then "unfinished" else nil
		local token = h:legacy_release(p, prior)
		if case == 5 then
			for _ = 1, 30 do h:step() end
			check(p.move.hold and p.move.release_attempts == 1, "upgrade replayed a finished Retry without a fresh tap", p.name)
			local fresh = h:release(p, "fresh provider Retry", true)
			h:settled(fresh)
			check(fresh.state == "done" and not p.move.hold, "fresh Retry did not repair the provider hold", p.name)
		elseif has_receipt then
			h:until_(function()
				local req = h:request(token)
				return req and req.state == "rejected" and req.reason == "The provider holds the lock"
			end, "upgraded Retry lost the old native result", p.name)
			check(p.move.hold and p.move.release_attempts == 1, "upgrade replayed a Retry with an unread receipt", p.name)
		else
			h:until_(function() return not p.move.hold end, "upgrade did not dispatch pending legacy Retry", tostring(case))
			h:until_(function()
				local req = h:request(p.move.release_request or token)
				return req and req.state == "done"
			end, "upgraded Retry has no terminal receipt", p.name)
		end
	end
end

local OWNER_CASES = { "deleted", "retained", "timeout", "unavailable" }
local function owner(h, seed) h.owner_case(OWNER_CASES[(seed - 1) % #OWNER_CASES + 1]) end

local function agent_check(h, seed)
	local link_case = seed % 2 == 0
	local p = h:add(project("retired", 41))
	p.agent_check, p.disk_link = if link_case then "disk-race" else "already-open", link_case
	p.agent.state = "idle"
	h:settled(h:consent(p, h:plan(p), "confirm"))
	h:until_(function() return h:record(p) and not h:view().active end, "move did not retire before Check again", p.name)
	local request = h:check_agent(p)
	if link_case then
		-- Use both page actions before the desktop reads either request.
		h.now += 1
		-- The owner starts the agent but loses its reply. The pane receipt
		-- survives, and the link Retry can settle before rediscovery.
		h.first_timeout = { kind = "pane launch", id = p.move.id }
		local repair = h:repair_link(p)
		h:settled(repair)
		check(repair.state == "done" and not p.move.disk_link, "link Retry did not settle during the check", p.name)
	end
	h:until_(function() return h:terminal(request) and not h:checking_pane() end,
		"Check again kept the finished move fenced", p.name)
	if link_case then
		check(request.state == "done" and p.move.resumes == 1, "successful pane check did not resume exactly once", p.name)
		check(not h:link_action(p), "the retired pane check brought back a settled disk Retry", p.name)
	else
		check(request.state == "rejected" and p.move.resumes == 0, "Check again did not refuse an already-open session", p.name)
		check(h:request(request.token).reason:find("another folder", 1, true), "Check again lost the owner refusal", p.name)
	end
	check(not p.check_took_fence, "Check again fenced a retired move while it ran", p.name)
	h:check_page()
end

local SHEET_CASES = { "confirm", "wait", "done", "undo", "stale" }
local function sheet_binding(h, seed)
	local choice = SHEET_CASES[(seed - 1) % #SHEET_CASES + 1]
	local a = h:add(project("archived-A", 41))
	a.agent_check, a.agent.state = "already-open", "idle"
	h:settled(h:consent(a, h:plan(a), "confirm"))
	h:until_(function() return h:record(a) and not h:view().active end, "move A did not retire before Check again", a.name)

	local kit = choice == "done" or choice == "undo"
	local p = h:add(project("preview-B", if choice == "wait" then 42 else nil))
	if kit then
		p.adoption = { id = "adoption-B", op = "adopt-bundle", source = p.from .. "/bundle", phase = "done" }
		h.adoptions[p.adoption.id] = p.adoption
	end
	local sheet = h:plan(p)
	local action = h:sheet_action(if kit then "kit-" .. choice else "go")
	local stale
	if choice == "stale" then
		stale = action
		p = h:add(project("preview-C"))
		sheet = h:plan(p)
		action = h:sheet_action("go")
	end
	local again = h:check_agent(a)
	h:until_(function() return h:checking_pane() end, "Check again did not acquire the retired pane receipt", a.name)
	if stale then h:tap_sheet(stale, "confirm", "stale confirm from B", true) end
	local op = if kit then "kit-adoption" elseif choice == "wait" then "wait" else "confirm"
	local consent = h:tap_sheet(action, op, choice .. " " .. p.name)
	local stored = assert(h:request(consent.token))
	local owner = if stored.id == a.move.id then "archived A" else stored.id
	h.note("sheet action binds " .. (if stored.id == sheet.move_id then p.name else owner))
	check(stored.id == sheet.move_id and stored.generation == sheet.generation,
		"sheet action selected a different move", p.name .. " picked " .. owner)

	h:settled(again)
	h:settled(consent)
	check(consent.state == "done" and a.move.dispatches == 1, "correctly bound sheet action could not settle", p.name)
	if kit then
		check(if choice == "done" then p.adoption.closed else p.adoption.phase == "undone", "Kit action changed the wrong adoption", p.name)
	else
		if p.agent then p.agent.state = "idle" end
		h:finish(p)
		check(p.move.id == sheet.move_id, "native move did not use the preview ID", p.name)
	end
end

local function migrate(h, next_pkg, version, cut_point)
	h:upgrade_release(next_pkg, version, cut_point)
	local before = if cut_point then h:view() else nil
	h:until_(function() return h:migrated_desktop() end, "no desktop reopened after upgrade", version)
	return before
end

local function finished_wait(h, p, version)
	p.agent.state = "idle"
	h.note("agent becomes idle")
	h:until_(function() return p.move or h.invalid_checkpoint end, "saved wait did not advance after upgrade", version)
	check(not h.invalid_checkpoint, "saved wait tried to checkpoint without an execution ID", version)
	h:finish(p)
	check(p.move.dispatches == 1, "saved wait repeated the native dispatch", version)
end

local function release_wait(h, choice, next_pkg, version, cut_point)
	local p, saved = h:release_start(function()
		local p = h:add(project("saved-wait", 41))
		h:release_consent(h:plan(p), "wait")
		h:until_(function() local r = h:view().active; return r and r.phase == "waiting" end,
			"old release did not save Wait and move", version)
		local saved = h:view().active
		if version == "0.363.1" then
			check(saved.id == nil and saved.move_id == nil, "old release did not produce its ID-less wait", version)
		end
		return p, saved
	end)
	local before = migrate(h, next_pkg, version, cut_point)
	local cancel = h:cancel_action(p)
	if choice == "cancel-waiting" then
		check(cancel ~= nil, "saved wait has no Cancel action after upgrade", version)
		h:cancel_wait(cancel)
		h:until_(function() return not h:view().active end, "saved wait could not be cancelled", version)
		check(not p.move, "cancelled wait still dispatched", version)
	else
		finished_wait(h, p, version)
		check(cancel ~= nil, "saved wait lost its Cancel action", version)
		if before then
			local projected = before.active
			check(h.migration_hit and projected and (projected.id or projected.move_id) == p.move.id and projected.generation == saved.generation,
				"phone projection and restarted desktop disagreed on the saved wait", version)
		end
	end
end

local function release_draft(h, choice, next_pkg, version, cut_point)
	local wait = choice == "wait-queued" or choice == "wait-running"
	local stale = choice == "stale-generation" or choice == "stale-digest" or choice == "mixed-stale"
	local mixed = choice == "mixed-confirm" or choice == "mixed-stale"
	local running = choice == "confirm-running" or choice == "wait-running"
	local p, draft, token, request_id = h:release_start(function()
		local p = h:add(project("saved-draft", if wait then 41 else nil))
		local other = if stale then h:plan(h:add(project("other-draft"))) else nil
		local draft = h:plan(p)
		local input = copy(draft)
		if choice == "stale-generation" then input.generation = other.generation
		elseif stale then input.digest = other.digest end
		local token, request_id
		if choice ~= "draft" then
			token, request_id = h:release_consent(input, if wait then "wait" else "confirm",
				if mixed then release_package(next_pkg.name, "0.364.0") else nil)
			check((version ~= "0.363.1" or mixed or token:find(":table:", 1, true)), "release did not write its legacy consent token", version)
			if running then
				h.hold_offer = true
				h:until_(function() return h:request_state(token) ~= "queued" end, "old release did not start the consent", version)
				h.hold_offer = nil
			end
		end
		return p, draft, token, request_id
	end)
	local before = migrate(h, next_pkg, version, cut_point)
	if not token then
		local next_draft = h:view().sheet
		check(next_draft and next_draft.generation == draft.generation and next_draft.digest == draft.digest,
			"upgrade changed the saved draft", version)
		if before then
			check(h.migration_hit and before.sheet and before.sheet.move_id == next_draft.move_id and next_draft.move_id ~= nil,
				"draft ID changed when the desktop restarted before saving", version)
		end
		local request = h:tap_sheet(h:sheet_action("go"), "confirm", "approve the saved draft")
		token = request.token
	end
	local receipt
	h:until_(function()
		receipt = h:request(token)
		return receipt and (receipt.state == "done" or receipt.state == "rejected")
	end, "saved consent never settled after upgrade", choice .. " from " .. version)
	if stale then
		check(receipt.state == "rejected" and receipt.reason and not p.move and not h:view().active,
			"stale release consent took effect", choice .. " from " .. version)
		local current_sheet = h:view().sheet
		check(current_sheet and current_sheet.generation == draft.generation and current_sheet.digest == draft.digest,
			"stale consent changed the current draft", version)
		if not draft.move_id and request_id then
			check(current_sheet.move_id ~= request_id, "stale consent donated its ID to another draft", version)
		end
		return
	end
	check(receipt.state == "done", "upgrade discarded matching saved consent",
		choice .. " from " .. version .. ": " .. tostring(receipt.reason))
	if wait then finished_wait(h, p, version) else h:finish(p) end
	local expected_id = draft.move_id or request_id
	check(p.move.dispatches == 1 and (not expected_id or p.move.id == expected_id),
		"upgrade did not preserve the approved execution ID", version)
end

local function release_native(h, phase, next_pkg, version, cut_point)
	local p, move = h:release_start(function()
		local p = h:add(project("saved-" .. phase, 41, false, false, true))
		p.agent.state = "idle"
		h:release_consent(h:plan(p), "confirm")
		if phase == "stopping" then
			h:until_(function() local active = h:view().active; return active and active.phase == "stopping" end,
				"old release did not save the stopping phase", version)
			return p
		end
		h:until_(function() return p.move and p.move.dispatches == 1 end, "old release did not dispatch", version)
		local move = p.move
		if phase ~= "dispatched" then move.native = true end
		if phase ~= "dispatched" and phase ~= "native" then h:policy(p) end
		if phase == "unknown" then move.unknown = true end
		if phase == "unknown" or phase == "resuming" then
			h:until_(function() local active = h:view().active; return active and active.phase == phase end,
				"old release did not save the selected phase", phase .. " from " .. version)
		elseif phase == "finished" then h:finish(p) end
		return p, move
	end)
	if phase == "stopping" then
		migrate(h, next_pkg, version)
		h:until_(function() return not h:view().active end, "upgrade could not retire a move that never dispatched", version)
		check(not p.move and not p.stopped, "upgrade used old consent to dispatch or stop a pane", version)
		return
	end
	migrate(h, next_pkg, version, cut_point)
	if phase == "unknown" then
		h:until_(function() local active = h:view().active; return active and active.phase == "unknown" and active.id == move.id end,
			"upgrade lost the unresolved move ID", version)
		check(move.dispatches == 1 and move.resumes == 0, "upgrade acted on an unresolved move", version)
		return
	end
	if not move.native then move.native = true; h.note("CLI native receipt after upgrade") end
	if not move.policy then
		check(move.resumes == 0, "upgrade resumed before the policy receipt", version)
		h:policy(p)
	end
	h:finish(p)
	check(p.move == move and move.dispatches == 1 and move.resumes == 1 and h:record(p).id == move.id,
		"upgrade lost the move receipt or repeated a native action", phase .. " from " .. version)
	if cut_point then check(h.migration_hit == cut_point, "upgrade did not reach its first new checkpoint", version) end
end

local function release_legacy_retry(h, choice, next_pkg, version)
	local p, token = h:release_start(function()
		local p = h:add(project("saved-retry", nil, false, true))
		h:release_consent(h:plan(p), "confirm")
		h:finish(p)
		p.move.unjam_release = true
		local token = h:release_retry(p)
		if choice == "retry-receipt" then
			h:until_(function() return p.move.release_attempts == 1 and not p.move.hold end,
				"old Retry did not leave its native receipt", version)
		end
		return p, token
	end)
	migrate(h, next_pkg, version)
	local receipt
	h:until_(function()
		receipt = h:request(token)
		return receipt and (receipt.state == "done" or receipt.state == "rejected")
	end, "saved Retry did not settle", version)
	check(receipt.state == "done" and not p.move.hold and p.move.release_attempts == 1,
		"upgrade discarded or repeated a saved Retry", version)
end

local function release_parked(h, phase, next_pkg, version)
	local rollback = phase == "rollback-blocked"
	local p, old, review = h:release_start(function()
		local p = h:add(project("saved-" .. phase, 41, rollback, not rollback))
		p.agent.state = "idle"
		h:release_consent(h:plan(p), "confirm")
		h:until_(function()
			local active = h:view().active
			return active and active.phase == phase
		end, "0.364.0 did not park its move", phase)
		local old = h:pane_receipt()
		check(old and old.phase == phase and old.agents[1].stop == "stopped" and p.move.resumes == 0,
			"old writer did not save a parked stop receipt", phase)
		return p, old, if rollback then h:view().sheet else nil
	end)
	migrate(h, next_pkg, version)
	local saved = h:pane_receipt()
	check(saved and saved.id == old.id and saved.generation == old.generation
		and saved.revision == old.revision and saved.checkpoint_token == old.checkpoint_token,
		"upgrade replaced a parked pane receipt", phase)
	check(p.move.resumes == 0 and p.move.dispatches == 1, "upgrade acted without permission on a parked move", phase)
	local repair
	if rollback then
		check(review and h:view().sheet and h:view().sheet.generation == review.generation,
			"upgrade lost the rollback review", phase)
		p.move.unjam_link = true
		repair = h:rollback(p, "restore the saved link", true)
	else
		p.move.unjam_release = true
		repair = h:release(p, "release the saved provider hold", true)
	end
	h:settled(repair)
	check(repair.state == "done", "upgrade could not repair the parked move", phase)
	h:finish(p)
	check(p.move.id == old.id and p.move.dispatches == 1 and p.move.resumes == 1 and h.last_retired.id == old.id,
		"upgrade repeated the native move or retired the wrong pane", phase)
end

local function release_finishing(h, _, next_pkg, version)
	local p, finishing = h:release_start(function()
		local p = h:add(project("saved-finishing", 41))
		p.agent.state = "idle"
		h.hold_retire = true
		h:release_consent(h:plan(p), "confirm")
		local finishing
		h:until_(function()
			finishing = h:pane_receipt()
			return finishing and finishing.finishing
		end, "0.364.0 did not save the finishing checkpoint", p.name)
		check(p.move.resumes == 1 and finishing.agents[1].resume == "done" and type(finishing.agents[1].resume_token) == "string",
			"old finishing receipt did not include the resumed pane", p.name)
		h.hold_retire = nil
		return p, finishing
	end)
	migrate(h, next_pkg, version)
	h:finish(p)
	local retired = h.last_retired
	check(p.move.dispatches == 1 and p.move.resumes == 1 and retired.id == finishing.id and retired.revision == finishing.revision
		and retired.checkpoint_token == finishing.checkpoint_token and retired.agents[1].resume_token == finishing.agents[1].resume_token,
		"upgrade replaced the finishing checkpoint or repeated a native action", p.name)
end

local function release_running_kit(h, choice, next_pkg, version)
	local p, token, saved = h:release_start(function()
		local p = h:add(project("saved-Kit"))
		local id = "release-adoption"
		p.adoption = { id = id, op = "adopt-bundle", phase = "done", source = p.from .. "/bundle" }
		h.adoptions[id] = p.adoption
		local request = h:adopt(p, choice)
		if choice == "done" then
			-- Stop the old window with a durable attempt but before any effect.
			h.fault = { id = id, kind = "Kit action", edge = "before journal", timeout = true }
			h:until_(function() return h.fault.hit end, "old Kit Done did not reach the native call", choice)
			h.fault = nil
			check(not p.adoption.closed, "running old Kit Done already closed the adoption", choice)
		else
			-- The undo effect survives losing the reply and changing the writer.
			h:until_(function() return p.adoption.phase == "undone" end, "old Kit Undo did not save its effect", choice)
		end
		local saved = h:request(request.token)
		check(saved.state == "running" and saved.attempt and saved.adoption_id == id, "old Kit action did not leave a running receipt", choice)
		return p, request.token, saved
	end)
	migrate(h, next_pkg, version)
	local receipt
	h:until_(function()
		receipt = h:request(token)
		return receipt and (receipt.state == "done" or receipt.state == "rejected")
	end, "upgraded Kit action did not settle", choice)
	check(receipt.state == "done" and receipt.id == saved.id
		and (if choice == "done" then p.adoption.closed else p.adoption.phase == "undone"),
		"upgrade lost the running Kit resolution", choice)
end

local function leave_old_parked(h, p, label)
	p.agent.state = "idle"
	h.lose_park_ack = true
	h:release_consent(h:plan(p), "confirm")
	h:until_(function() return h.park_ack_lost end, "old host did not publish a parked checkpoint", label)
	h.lose_park_ack = nil
	return h:pane_receipt()
end

local function begin_parked_phone(h, choice, next_pkg, version, review)
	local owner = "upgraded-phone"
	local p, old, compact, replacement, newer = h:release_start(function()
		local p = h:add(project("parked-phone", 41, review, not review))
		local old = leave_old_parked(h, p, choice)
		local compact = h:phone_parked()
		check(compact and compact.id == old.id and compact.revision == old.revision and compact.generation == nil,
			"0.364.0 did not leave the old compact parked record", choice)
		if choice == "retry-id-mismatch" then
			-- Save another valid checkpoint from the old writer. Keep both CLI journals.
			local other_host = world(release_package(next_pkg.name, version), 1, {}, 0)
			local replacement = other_host:add(project("other-native-owner", 42, false, true))
			local newer = leave_old_parked(other_host, replacement, choice)
			other_host:cleanup()
			return p, old, compact, replacement, newer
		end
		return p, old, compact
	end)
	h:upgrade_release(next_pkg, version, nil, true)
	check(not h:migrated_desktop() and h:view().active.revision == compact.revision,
		"phone did not start from the old parked record", choice)
	local request = h:tap_parked(if review then "Review" else "Retry", if review then "recover-open" else "retry", old.id, owner)
	return p, request, old, compact, owner, replacement, newer
end

local function release_parked_phone(h, choice, next_pkg, version)
	local review = choice:match("^review") ~= nil
	local mismatch = choice:match("mismatch$") ~= nil
	local restart = choice:match("restart") ~= nil
	local p, request, old, compact, owner, replacement, newer = begin_parked_phone(h, choice, next_pkg, version, review)
	if not review then p.move.unjam_release = true end
	if restart then
		h.cut_token, h.cut_at = request.token, "after running"
		h:until_(function() return h.cut_hit end, "Retry did not reach its durable running state", choice)
		local saved = h:request(request.token)
		check(saved.state == "running" and saved.id == old.id and saved.generation == old.generation
			and saved.revision == compact.revision and p.move.release_attempts == 0,
			"restart did not preserve the already migrated request before its effect", choice)
		h.note("restart with migrated Retry still running")
	elseif choice == "retry-receipt" then
		h:until_(function() return p.move.release_attempts == 1 or h:terminal(request) end,
			"Retry did not leave a native receipt", choice)
		check(p.move.repairs[request.token] and not h:terminal(request), "Retry failed before writing a native receipt", choice)
		h:close(true)
	end
	if replacement then
		h:replace_native_pane(newer, replacement)
	elseif mismatch or choice == "retry-receipt" then
		h:change_parked_revision()
	end

	h:settled(request)
	local sheet = h:view().sheet
	if mismatch then
		local receipt = h:request(request.token)
		check(receipt.state == "rejected" and receipt.reason == "The move changed. Open it again.",
			"mismatched parked tap did not report the changed move", choice .. ": " .. tostring(receipt.reason))
		check(p.move.release_attempts == 0 and p.move.resumes == 0 and (not sheet or sheet.owner ~= owner),
			"mismatched parked tap repaired a move or opened a review", choice)
		if replacement then
			local active = h:pane_receipt()
			check(active and active.id == replacement.move.id and p.move.native and p.move.hold
				and replacement.move.hold and replacement.move.release_attempts == 0 and replacement.move.resumes == 0,
				"mismatched Retry changed either native execution", choice)
		end
		h:check_page()
		return
	end
	check(request.state == "done", "phone tap against the unchanged parked record did not settle",
		choice .. ": " .. tostring(h:request(request.token).reason))
	if review then
		check(sheet and sheet.id == old.id and sheet.owner == owner and sheet.rollback and p.move.link,
			"Review did not open the selected parked move", choice)
	else
		h:finish(p)
		check(p.move.release_attempts == 1 and p.move.dispatches == 1 and p.move.resumes == 1,
			"phone Retry did not repair and resume exactly once", choice)
	end
end

local function release_retry_repark(h, choice, next_pkg, version)
	local p, request, old, compact = begin_parked_phone(h, choice, next_pkg, version, false)
	local move = p.move
	local changed = choice == "changed"
	h.cut_token, h.cut_at = request.token, "after attempt save"
	h:until_(function() return h.cut_hit end, "Retry did not save its attempt before the CLI call", choice)
	local saved = h:request(request.token)
	check(saved.state == "running" and saved.attempt and saved.id == old.id and saved.generation == old.generation
		and saved.revision == compact.revision and not h.retry_starts and move.release_attempts == 0,
		"restart did not capture a durable attempt before dispatch", choice)
	if changed then
		move.hold_why = "A different provider run now holds the folder"
		table.insert(move.releases, { status = "failed", why = move.hold_why })
		h.note("native provider journal records a different blocker")
	end
	move.unjam_release = true
	local probe = h:watch_repark(move)
	h:until_(function() return probe.record end, "startup did not republish the blocker while Retry waited", choice)
	local reason = probe.record.disk.resume.reasons[1].why
	check(reason == (move.hold_why or "The provider holds the lock") and request.state == "running" and not h.retry_starts,
		"fixture did not observe repark before the resumed Retry", choice)

	h:settled(request)
	local result = h:request(request.token)
	if changed then
		check(result.state == "rejected" and result.reason == "The move changed. Open it again."
			and probe.native_revision > compact.revision and probe.native_checkpoint ~= old.checkpoint_token
			and move.release_attempts == 0 and move.resumes == 0 and not h.retry_starts,
			"Retry ran or ignored the new blocker", choice)
		h:check_page()
	else
		check(result.state == "done", "unchanged startup repark discarded the saved Retry", tostring(result.reason))
		h:finish(p)
		check(probe.native_revision == compact.revision and probe.native_checkpoint == old.checkpoint_token
			and move.release_attempts == 1 and move.dispatches == 1 and move.resumes == 1,
			"unchanged repark changed the receipt or repeated an effect", choice)
	end
end

local RELEASE_CASES = {
	{ release_wait, "waiting" }, { release_wait, "cancel-waiting" },
	{ release_draft, "draft" }, { release_draft, "confirm-queued" }, { release_draft, "confirm-running" },
	{ release_draft, "wait-queued" }, { release_draft, "wait-running" }, { release_draft, "stale-generation" },
	{ release_draft, "stale-digest" }, { release_draft, "mixed-confirm" }, { release_draft, "mixed-stale" },
	{ release_native, "stopping" }, { release_native, "dispatched" }, { release_native, "native" },
	{ release_native, "policy" }, { release_native, "resuming" }, { release_native, "unknown" }, { release_native, "finished" },
	{ release_wait, "waiting", "after migration read" }, { release_draft, "draft", "before projection save" },
	{ release_native, "native", "after first new checkpoint" },
	{ release_legacy_retry, "retry-queued" }, { release_legacy_retry, "retry-receipt" },
}

-- 0.363.1 did not write these parked phases or durable Kit requests.
local DURABLE_RELEASE_CASES = {
	{ release_parked, "rollback-blocked" }, { release_parked, "resume-blocked" }, { release_finishing },
	{ release_running_kit, "done" }, { release_running_kit, "undo" },
	{ release_parked_phone, "retry" }, { release_parked_phone, "review" },
	{ release_parked_phone, "retry-mismatch" }, { release_parked_phone, "review-mismatch" },
	{ release_parked_phone, "retry-restart" }, { release_parked_phone, "retry-restart-mismatch" },
	{ release_parked_phone, "retry-receipt" },
	{ release_parked_phone, "retry-id-mismatch" },
	{ release_retry_repark, "unchanged" }, { release_retry_repark, "changed" },
}
local RELEASE_SWEEP = 2 * #RELEASE_CASES + #DURABLE_RELEASE_CASES

local function release_case(seed)
	local index = (seed - 1) % RELEASE_SWEEP + 1
	if index <= #RELEASE_CASES then return RELEASE_CASES[index], "0.363.1" end
	if index <= 2 * #RELEASE_CASES then return RELEASE_CASES[index - #RELEASE_CASES], "0.364.0" end
	return DURABLE_RELEASE_CASES[index - 2 * #RELEASE_CASES], "0.364.0"
end

local function release_upgrade(h, spec, next_pkg, version)
	local check_release, choice, cut_point = spec[1], spec[2], spec[3]
	check_release(h, choice, next_pkg, version, cut_point)
end

local count_arg, first_arg, mode = ...
local capture = mode == "capture-release"
local release_mode = mode == "release-upgrade" or capture
local count = if release_mode and count_arg == "all" then RELEASE_SWEEP else tonumber(count_arg or "96")
local first = tonumber(first_arg or "1")
assert(count and count >= 1 and count % 1 == 0 and first and first >= 1 and first % 1 == 0
	and (mode == nil or mode == "handoff" or mode == "awaits" or mode == "upgrade" or mode == "gate11" or mode == "gate12"
		or mode == "owner" or mode == "agent-check" or mode == "sheet-binding" or release_mode),
	"usage: luau tests/folder_move_model.test.luau -a [count [first-seed [handoff|awaits|upgrade|gate11|gate12|owner|agent-check|sheet-binding]]]")
local test = if mode == "handoff" then handoff elseif mode == "awaits" then awaits
	elseif mode == "upgrade" then upgrade elseif mode == "gate11" then gate11 elseif mode == "gate12" then gate12
	elseif mode == "owner" then owner elseif mode == "agent-check" then agent_check
	elseif mode == "sheet-binding" then sheet_binding elseif release_mode then release_upgrade else scenario
local inputs = if mode == "release-upgrade" then require("./fixtures/folder_move_upgrade") else nil
if capture then
	math.randomseed(1)
	print("-- Release records generated by tools/generate-folder-move-upgrade-fixtures.")
	print("return {")
end
if test ~= handoff then
	for _, pkg in packages do
		assert(pkg.requests and pkg.requests.get, "Use the handoff mode for historical request stores")
	end
end
local function run(case, pkg, seed, churn)
	local trace = {}
	local spec, version
	if case == release_upgrade then spec, version = release_case(seed) end
	local key = if spec then table.concat({ pkg.name, version, debug.info(spec[1], "n"), spec[2] or "-", spec[3] or "-" }, ":") else nil
	local starter = if version and capture then release_package(pkg.name, version) else pkg
	local h = world(starter, seed, trace, churn)
	if version and inputs then
		local row = assert(inputs[key], "Missing folder move release fixture: " .. key)
		h.release_input = ReleaseFixture.decode(row)
	end
	local ok, err
	if version then
		table.insert(trace, "save with " .. version)
		ok, err = pcall(case, h, spec, pkg, version)
		if capture and ok then print("\t[" .. string.format("%q", key) .. "]=" .. assert(h.release_output) .. ",") end
	else
		ok, err = pcall(case, h, seed, churn)
	end
	h:cleanup()
	return ok, tostring(err), trace
end
local failures, attempts, shown = 0, 0, {}
local function check_case(case: any, pkg: any, seed: number)
	attempts += 1
	local ok, err, trace = run(case, pkg, seed, CHURN)
	if ok then return end
	failures += 1
	local signature = pkg.name .. ": " .. err
	print(string.format("FAIL %s seed=%d %s", pkg.name, seed, err))
	if count == 1 or not shown[signature] then
		shown[signature] = true
		-- Remove optional disturbances that the same violation does not need.
		local churn = CHURN
		for _, event in { DELAY, CLOSE_WAIT, CLOSE_NATIVE, CUT } do
			local trial = churn - event
			local trial_ok, trial_err, trial_trace = run(case, pkg, seed, trial)
			if not trial_ok and trial_err == err then churn, trace = trial, trial_trace end
		end
		print("FAIL trace: " .. table.concat(trace, " -> "))
	end
end
if not count_arg then
	for seed = 1, 4 do
		for _, pkg in packages do check_case(handoff, pkg, seed) end
	end
	for seed = 1, AWAIT_SWEEP do
		for _, pkg in packages do check_case(awaits, pkg, seed) end
	end
	for seed = 1, UPGRADE_CASES do
		for _, pkg in packages do check_case(upgrade, pkg, seed) end
	end
	for seed = 1, 2 * WINDOW_CASES do
		for _, pkg in packages do check_case(gate12, pkg, seed) end
	end
	for seed = 1, #OWNER_CASES do
		for _, pkg in packages do check_case(owner, pkg, seed) end
	end
	for seed = 1, 2 do
		for _, pkg in packages do check_case(agent_check, pkg, seed) end
	end
	for seed = 1, #SHEET_CASES do
		for _, pkg in packages do check_case(sheet_binding, pkg, seed) end
	end
end
for seed = first, first + count - 1 do
	for _, pkg in packages do check_case(test, pkg, seed) end
end
if capture then
	print("}")
else
	print(string.format("%s folder move %s: %d interleavings, %d failures (seeds %d–%d; Simul and Spheres)",
		if failures == 0 then "ok" else "FAIL", mode or "model", attempts, failures, first, first + count - 1))
end
if failures > 0 then error("folder move model invariant failed", 0) end
