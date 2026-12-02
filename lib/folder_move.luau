-- The folder move's pane coordinator. The CLI journal alone decides the disk
-- outcome. This record holds consent, pane intents and a view of that journal.
local Kv = require("./kv")
local Keys = require("./move_keys")

local Move = { KEY = "folder_moves_v1", REQUEST = "folder_move_request_v1", NOTES = "folder_move_notes_v1" }
local costs = {}
local DOING = { stopping = true, moving = true, resuming = true, unknown = true }

local function map(value)
	return if type(value) == "table" then value else {}
end

local function sorted(values)
	local out = {}
	for _, v in values or {} do table.insert(out, v) end
	return out
end

-- Sort map keys and frame strings with their length. Hash the result, not the
-- encoder's table order. The three lists use stable identity, not display order.
local function encode(value, parts)
	local kind = type(value)
	if kind == "table" then
		local keys = {}
		for key in value do table.insert(keys, key) end
		table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
		table.insert(parts, "{")
		for _, key in keys do encode(key, parts); encode(value[key], parts) end
		table.insert(parts, "}")
	else
		local text = tostring(value)
		table.insert(parts, string.sub(kind, 1, 1) .. #text .. ":" .. text)
	end
end

local function signature(r, permit_idle, hash)
	local agents, runs, shells = sorted(r.agents), sorted(r.runs), sorted(r.shells)
	table.sort(agents, function(a, b) return a.pane < b.pane end)
	table.sort(runs, function(a, b) return a.owner .. a.id < b.owner .. b.id end)
	table.sort(shells, function(a, b) return a.pane < b.pane end)
	local parts = {}
	encode({ r.plan.id, r.from, r.to, r.sphere, r.blocker }, parts)
	encode("agents", parts)
	for _, a in agents do
		encode({ a.pane, a.owner, a.session, a.file, a.profile, a.pid, a.started,
			a.cwd, a.kind, a.argv, a.executable, a.shell, a.shell_cwd,
			if permit_idle and a.state == "idle" then permit_idle[tostring(a.pane)] or a.state else a.state,
			a.cost, a.title }, parts)
	end
	encode("runs", parts)
	for _, run in runs do encode({ run.id, run.owner, run.pane, run.cwd, run.key, run.label, run.cmd }, parts) end
	encode("shells", parts)
	for _, shell in shells do encode({ shell.pane, shell.owner, shell.cwd, shell.program }, parts) end
	return hash(table.concat(parts))
end

local function stages(r)
	local waiting = {}
	for _, a in r.agents do if a.state == "working" then waiting[tostring(a.pane)] = "working" end end
	return waiting
end

local function blocked(r)
	if r.plan.refuse then return r.plan.refuse end
	if r.blocker then return r.blocker end
	for _, a in r.agents do
		if a.state == "waiting_input" then return "An agent waits for an answer" end
		if a.state ~= "idle" and a.state ~= "working" then return "Simul cannot verify an agent's state" end
		if not a.session or not a.file or not a.argv or not a.started or not a.profile then
			return "Simul cannot verify an agent's launch or session"
		end
		if Keys.canon(a.profile) ~= Keys.canon(r.plan.omp_profile) then return "An agent uses a different omp profile" end
	end
	return nil
end

local function failed(r, id, why, file, kind)
	for i, row in r.failed do if row.id == id then table.remove(r.failed, i); break end end
	table.insert(r.failed, { id = id, why = why, file = file, kind = kind })
end

local function merged_disk(r, disk)
	r.disk = disk
	r.done = disk.done or {}
	local keep = {}
	for _, row in r.failed or {} do if row.kind ~= "disk" then table.insert(keep, row) end end
	r.failed = keep
	for _, row in disk.failed or {} do failed(r, row.id, row.why, nil, "disk") end
end

-- io's jobs call back only after they have proof. An absent or lost callback
-- never authorizes another apply, signal, start or close.
function Move.new(io)
	local self = { busy = false, loaded = false, checked_at = 0 }
	local view
	local function save() io.save(view) end
	local function loaded()
		if not self.loaded then
			view = map(io.load())
			view.records = view.records or {}
			local r = view.active
			if r and r.id then self.reloading = true end
			if view.sheet and not view.sheet.plan then view.sheet.attempted = nil end
			self.loaded = true
		end
	end

	local function job(method, cb, ...)
		self.busy = true
		local args = table.pack(...)
		args.n += 1
		args[args.n] = function(...)
			self.busy = false
			cb(...)
		end
		io[method](table.unpack(args, 1, args.n))
	end

	local function sheet(r, message)
		r.phase, r.generation, r.message = "planned", io.id(), message
		r.id, r.waiting, r.deadline = nil, nil, nil
		r.failed, r.done = {}, {}
		view.active, view.sheet = nil, r
		save()
	end

	local function finish(r)
		view.active = nil
		if r.disk and r.disk.outcome == "success" then
			r.phase = "finished"
			table.insert(view.records, 1, r)
		else
			if #r.failed > 0 then
				local old = table.clone(r)
				old.phase = "finished"
				table.insert(view.records, 1, old)
			end
			-- Obtain fresh consent. Do not let the old pane facts authorize a stop.
			sheet({ from = r.from, to = r.to, sphere = r.sphere, project = r.project, projects = r.projects,
				costs = r.costs }, r.error)
			return
		end
		save()
		if io.finished and not r.proof_failed then io.finished(r) end
	end

	local function abort(r, why)
		r.phase, r.error = "resuming", why
		save()
	end

	local function reconcile(r)
		job("status", function(status, why)
			if not status then r.error = why; save(); return end
			if status.live then return end
			self.reloading = nil
			local disk = status.journal
			if disk and (disk.exec_id ~= r.id or disk.id ~= r.plan.id or disk.from ~= r.plan.from or disk.to ~= r.plan.to) then
				r.phase, r.error = "unknown", "The move journal does not match this execution"
			elseif disk and disk.outcome == "success" then
				merged_disk(r, disk)
				r.phase = "resuming"
			elseif (disk and (disk.outcome == "refused" or disk.outcome == "pending")) or (not disk and not r.dispatched) then
				if disk then merged_disk(r, disk) end
				abort(r, (disk and disk.refused) or r.error or "The move stopped before omp mv")
			else
				if disk then merged_disk(r, disk) end
				r.phase, r.error = "unknown", "Simul cannot verify the outcome of omp mv"
			end
			save()
		end, r)
	end

	local function cancelled(r)
		if not io.cancelled or not io.cancelled(r.generation) then return false end
		view.active, view.sheet = nil, nil
		save()
		return true
	end

	local function preview(r, action)
		job("scan", function(inventory, why)
			if cancelled(r) then return end
			if not inventory then
				r.error = why
				if action ~= "open" then r.digest = nil end
				save()
				return
			end
			job("plan", function(plan, err, _cx, wire)
				if cancelled(r) then return end
				if not plan or Keys.canon(plan.from) ~= Keys.canon(r.from) or Keys.canon(plan.to) ~= Keys.canon(r.to) or type(plan.id) ~= "string" then
					r.error, r.digest = err or "The folder plan does not match these paths", nil
					save()
					return
				end
				local fresh = table.clone(r)
				fresh.plan, fresh.agents, fresh.runs, fresh.shells = plan, inventory.agents, inventory.runs, inventory.shells
				fresh.plan_json = wire
				fresh.blocker = inventory.blocker
				for _, a in fresh.agents do a.cost = r.costs and r.costs[tostring(a.pane)] end
				for _, a in fresh.agents do
					if a.kind == "shell" and Keys.under(a.shell_cwd, fresh.from) then
						table.insert(fresh.shells, { pane = a.pane, owner = a.owner, cwd = a.shell_cwd, program = "shell" })
					end
				end
				fresh.manual = {}
				if #fresh.shells > 0 then
					local count = #fresh.shells
					table.insert(fresh.manual, { id = "shells", kind = "shells", file = fresh.to,
						todo = "Run cd -- " .. fresh.to .. " in " .. count .. (if count == 1 then " shell" else " shells"),
						why = "Tern cannot verify that these shells have empty input lines" })
				end
				fresh.digest = signature(fresh, nil, io.hash)
				fresh.error = blocked(fresh)
				if action == "open" then
					fresh.message = r.message
					view.sheet = fresh; save(); return
				end
				local allowed = if action == "settle" then r.waiting else nil
				local reversal = false
				if allowed then
					fresh.settled = table.clone(r.settled or {})
					for _, a in fresh.agents do
						local pane = tostring(a.pane)
						if allowed[pane] and a.state == "idle" then fresh.settled[pane] = true
						elseif fresh.settled[pane] and a.state ~= "idle" then reversal = true end
					end
				end
				if reversal or fresh.error or signature(fresh, allowed, io.hash) ~= r.digest then
					sheet(fresh, fresh.error or "The move plan changed. Review it again.")
					return
				end
				local working = next(stages(fresh)) ~= nil
				if working and action == "confirm" then
					sheet(fresh, "An agent is still working"); return
				end
				if action == "wait" or working then
					if r.phase ~= "waiting" then
						fresh.phase, fresh.generation, fresh.waiting = "waiting", io.id(), stages(fresh)
					else
						fresh.digest = r.digest
					end
					view.sheet, view.active = nil, fresh
					save(); return
				end
				fresh.id, fresh.phase = io.id(), "stopping"
				self.proved, self.preflight = nil, nil
				fresh.done, fresh.failed, fresh.marked = {}, {}, {}
				for _, a in fresh.agents do a.stop = "planned" end
				for _, run in fresh.runs do run.stop = "planned" end
				view.sheet, view.active = nil, fresh
				save()
			end, r)
		end, r)
	end

	local function stop(r, items, method)
		for _, entry in items do
			if entry.stop == "stopped" then continue end
			if entry.stop ~= "planned" then
				abort(r, "Simul cannot verify that it stopped this pane")
				return true
			end
			entry.stop = "intent"
			save()
			job(method, function(result, why)
				entry.stop = result
				if result ~= "stopped" then abort(r, why or "An agent or run changed before it stopped") else save() end
			end, r, entry)
			return true
		end
		return false
	end

	local function resuming(r)
		local moved = r.disk and r.disk.outcome == "success"
		if io.prove and not self.proved and (moved or #r.agents + #r.runs > 0) then
			job("prove", function(ok, why)
				if ok then self.proved = true; return end
				r.proof_failed = true
				failed(r, "folder-identity", why or "The original folder cannot be verified", if moved then r.to else r.from, "recovery")
				finish(r)
			end, r, moved == true)
			return
		end
		if moved and not r.keys then
			job("keys", function(issues)
				r.keys = true
				for _, row in issues or {} do failed(r, row.id, row.why, row.file, row.kind or "state") end
				save()
			end, r)
			return
		end
		for _, group in { { r.agents, "resume_agent", "agent:" }, { r.runs, "resume_run", "run:" } } do
			for _, entry in group[1] do
				if entry.resume == "done" or entry.resume == "failed" or entry.stop == "planned" or entry.stop == "refused" then continue end
				if entry.stop == "intent" and io.recover_stop then
					job("recover_stop", function(result, why)
						entry.stop = result
						if result == "uncertain" then
							entry.resume = "failed"
							failed(r, group[3] .. tostring(entry.pane), why or "Simul cannot verify that it stopped this pane", entry.cwd, "recovery")
						end
						save()
					end, r, entry, group[2])
					return
				end
				local prior = entry.resume
				entry.resume = "intent"
				save()
				job(group[2], function(ok, why)
					entry.resume = if ok then "done" else "failed"
					if not ok then failed(r, group[3] .. tostring(entry.pane), why or "Check the pane before you resume it", entry.cwd, "recovery") end
					save()
				end, r, entry, moved == true, prior == "intent")
				return
			end
		end
		finish(r)
	end

	function self.tick()
		loaded()
		if self.busy then return end
		local req = io.receive()
		if req and req.token ~= view.received then
			view.received = req.token
			save()
			local r = view.active or view.sheet
			if req.op == "open" and view.active == nil then
				local ctx = table.clone(req.ctx)
				ctx.costs = req.costs
				sheet(ctx)
			elseif req.op == "cancel" and r and r.generation == req.generation and not DOING[r.phase] then
				view.active, view.sheet = nil, nil; save(); return
			elseif r and r.phase == "planned" and r.digest == req.digest and r.generation == req.generation
				and r.digest and (req.op == "confirm" or req.op == "wait") then
				local consent = table.clone(r)
				consent.costs = req.costs or r.costs
				view.sheet = consent
				preview(consent, req.op); return
			elseif req.op == "retry" or req.op == "mark" then
				for _, old in view.records do
					if old.id ~= req.id or not old.disk or old.disk.outcome ~= "success" then continue end
					if req.op == "mark" then
						old.marked[req.change] = true; save(); return
					end
					if view.active ~= nil then return end
					for _, row in old.failed do
						if row.id == req.change and row.kind == "disk" and req.change ~= "omp" then
							job("retry", function(disk, why)
								if disk and disk.outcome == "success" then merged_disk(old, disk)
								else failed(old, row.id, why or "Simul cannot verify the change", nil, "disk") end
								save()
							end, old, req.change)
							return
						end
					end
				end
			end
		end
		local r = view.active
		if r then
			if r.phase == "unknown" then return end
			if self.reloading or r.phase == "moving" then reconcile(r); return end
			if r.phase == "waiting" then
				if io.now() >= self.checked_at then self.checked_at = io.now() + 3000; preview(r, "settle") end
			elseif r.phase == "stopping" then
				if io.preflight and not self.preflight then
					job("preflight", function(ok, why)
						if ok then self.preflight = true else abort(r, why) end
					end, r)
					return
				end
				local ready, why = io.fenced(r)
				if why then abort(r, why); return end
				if not ready then
					r.fence_at = r.fence_at or io.now()
					if io.now() - r.fence_at > 65000 then abort(r, "Simul could not fence the folder's jobs") end
					return
				end
				if stop(r, r.agents, "stop_agent") or stop(r, r.runs, "stop_run") then return end
				job("rescan", function(ok, why)
					if not ok then abort(r, why or "An agent changed before omp mv"); return end
					r.phase, r.dispatched = "moving", true
					save()
					job("apply", function(result)
						if result and result.outcome == "pending" and result.refused == "moves_locked" then
							r.dispatched = nil
							r.error = "Another move already holds the moves lock"
							save()
						end
						-- The result is a hint. Read the journal before making a decision.
					end, r)
				end, r)
			elseif r.phase == "resuming" then resuming(r) end
			return
		end
		if view.sheet and not view.sheet.plan and not view.sheet.digest and not view.sheet.attempted then
			view.sheet.attempted = true; save(); preview(view.sheet, "open"); return
		end
		if #view.records > 0 and io.now() >= self.checked_at then
			self.checked_at = io.now() + 10000
			self.check_index = (self.check_index or 0) % #view.records + 1
			local old = view.records[self.check_index]
			if old.disk and old.disk.outcome == "success" then
				job("check", function(check)
					if check and check.id == old.plan.id then
						old.check = check
						if check.shells_done then old.manual = {} end
						save()
					end
				end, old)
			end
		end
	end

	return self
end

function Move.state()
	if not tern then return { records = {} } end
	local raw = map(tern.kv.get(Move.KEY))
	local function public(record)
		if not record or not record.plan_json then return record end
		local out = table.clone(record)
		out.plan_json, out.costs = nil, nil
		return out
	end
	local active, records = public(raw.active), {}
	if active then table.insert(records, active) end
	for _, r in raw.records or {} do table.insert(records, public(r)) end
	return { sheet = public(raw.sheet), records = records, active = active }
end

function Move.offer(ctx)
	if not ctx or not Keys.path(ctx.from, ctx.from, ctx.to) or Keys.under(ctx.from, ctx.to) or Keys.under(ctx.to, ctx.from) then return nil end
	local offer = table.clone(ctx)
	local last = if tern then map(tern.kv.get("folder_move_inventory_v1")) else {}
	offer.agents = {}
	for _, inv in last do
		if tern.now() - inv.at > 10000 then continue end
		for _, a in inv.agents do
			if Keys.under(a.cwd, ctx.from) then
				local row = table.clone(a)
				row.cost = costs[tostring(a.pane)]
				table.insert(offer.agents, row)
			end
		end
	end
	offer.exists = if tern then tern.fs.exists(ctx.to) else false
	return offer
end

function Move.set_costs(values)
	local out = {}
	for key, value in values do out[tostring(key)] = value end
	costs = out
end

local function request(record)
	record.token = tostring(tern.now()) .. ":" .. tostring({})
	Kv.shared(tern, Move.REQUEST, record)
end

function Move.open(offer)
	request({ op = "open", ctx = { from = offer.from, to = offer.to, sphere = offer.sphere,
		project = offer.project, projects = offer.projects }, costs = costs })
end

function Move.confirm(digest, generation) request({ op = "confirm", digest = digest, generation = generation, costs = costs }) end
function Move.wait(digest, generation) request({ op = "wait", digest = digest, generation = generation, costs = costs }) end
function Move.cancel(generation) request({ op = "cancel", generation = generation }) end
function Move.retry(id, change) request({ op = "retry", id = id, change = change }) end
function Move.mark_done(id, leftover) request({ op = "mark", id = id, change = leftover }) end
function Move.notes() return if tern then map(tern.kv.get(Move.NOTES)) else {} end

function Move.active_fence()
	local r = if tern then map(tern.kv.get(Move.KEY)).active else nil
	return if r and DOING[r.phase] then r else nil
end

function Move.fenced(path, pane)
	if not tern then return false end
	local active = Move.active_fence()
	if not active then return false end
	if Keys.under(path, active.from) or Keys.under(path, active.to) then return true end
	if pane ~= nil then
		for _, a in active.agents do if a.pane == pane then return true end end
	end
	return false
end

function Move.destructive(path)
	local active = Move.active_fence()
	return active ~= nil and (Keys.under(path, active.from) or Keys.under(path, active.to)
		or Keys.under(active.from, path) or Keys.under(active.to, path))
end

return Move
