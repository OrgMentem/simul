-- The folder move's pane coordinator. The CLI journal alone decides the disk
-- outcome. This record holds consent, pane intents and a view of that journal.
local Kv = require("./kv")
local Keys = require("./move_paths")
local Requests = require("./move_requests")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Move = { KEY = "folder_moves_v1", NOTES = "folder_move_notes_v1" }
Move.CANCEL = "folder_move_cancel_v1:"
Move.PROJECTS = "folder_move_projects_v1:"
Move.PANES_REQUEST = "folder_move_panes_request_v1"
Move.PANES_REPLY = "folder_move_panes_reply_v1"
Move.PARKED = "folder_move_parked_v1"
Move.STOP_REQUEST = "folder_move_stop_request_v1"
Move.STOP_REPLY = "folder_move_stop_reply_v1"
Move.PROBE_JOBS = "folder_move_probe_job_v1"
Move.PROBE_CARRIER = [==[
set -u
receipt=$1; shift
umask 077
(set -C; printf 'running %s\n' "$$" >"$receipt") || exit 74
"$@"
code=$?
if [ "$code" -lt 128 ]; then printf 'exited\n' >"$receipt"; fi
exit "$code"
]==]
local GRACE_MS = 5000
local JOB_WAIT_MS = 65000
-- Search longer on the sheet: the file search's budget in ms (the CLI's own default is 3000).
local LONGER_SEARCH_MS = 15000
-- How long a finished move with open leftovers waits for its next check:
-- while you may be at work on them, and once CHECK_SAME answers said the same.
local CHECK_MS, CHECK_SLOW_MS, CHECK_SAME = 10000, 60000, 60
local costs = {}
local DOING = { stopping = true, moving = true, resuming = true, unknown = true, ["rollback-blocked"] = true, ["resume-blocked"] = true }
local PARKED = { ["rollback-blocked"] = true, ["resume-blocked"] = true }
local CHANGED_MOVE = "The move changed. Open it again."
local host_record

local function reviewable(phase)
	return PARKED[phase] or phase == "unknown"
end

function Move.bun_args(script, args)
	local argv = { "/bin/sh", "-c", 'PATH="$HOME/.bun/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"; export PATH; exec bun "$@"', "sh", script }
	for _, arg in args do table.insert(argv, arg) end
	return argv
end

function Move.removal_exited(stage, receipt)
	return stage == "prepare" or (stage == "launch" and (receipt == "exited\n" or receipt == "sealed\n"))
end

function Move.project_step(cwd, action)
	if Move.fenced(cwd) then return false, "This folder is moving" end
	return action()
end

local function map(value)
	return if type(value) == "table" then value else {}
end

local function array_copy(values)
	local out = {}
	for _, v in values or {} do table.insert(out, v) end
	return out
end

-- Sort map keys and frame strings with their length. Hash the result, not the
-- encoder's table order. The three lists use stable identity, not display order.
local function encode(value, parts, omit)
	local kind = type(value)
	if kind == "table" then
		local keys = {}
		for key in value do if not omit or not omit[key] then table.insert(keys, key) end end
		table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
		table.insert(parts, "{")
		for _, key in keys do encode(key, parts); encode(value[key], parts) end
		table.insert(parts, "}")
	else
		local text = tostring(value)
		table.insert(parts, string.sub(kind, 1, 1) .. #text .. ":" .. text)
	end
end

local CHECKPOINT_FIELDS = { revision = true, checkpoint_token = true, plan_json = true }
local function parked_digest(record, hash)
	local parts = {}
	encode(record, parts, CHECKPOINT_FIELDS)
	return hash(table.concat(parts))
end

local function estimate(cost)
	local text = if type(cost) == "table" then cost.text else cost
	if type(text) ~= "string" then return "other", nil end
	if text == "cold" then return "dollars", 0 end
	local dollars = text:match("^%+?%$(%d+%.?%d*)$")
	if dollars then return "dollars", tonumber(dollars) end
	local number, suffix = text:match("^(%d+%.?%d*)([KM]?)$")
	if number then return "tokens", tonumber(number) * (if suffix == "M" then 1000000 elseif suffix == "K" then 1000 else 1) end
	return "other", text
end

local function cost_anchors(agents)
	local costs = {}
	for _, a in agents do costs[tostring(a.pane)] = a.cost end
	return costs
end

local function costs_changed(agents, approved)
	for _, a in agents do
		local kind, old = estimate(approved[tostring(a.pane)])
		local fresh_kind, fresh = estimate(a.cost)
		if kind ~= fresh_kind then return true end
		if kind == "other" then
			if old ~= fresh then return true end
		elseif math.abs(fresh - old) > math.max(old * 0.10, if kind == "dollars" then 0.10 else 1000) then
			return true
		end
	end
	return false
end

local function signature(r, permit_idle, hash, approved)
	local agents, runs, shells = array_copy(r.agents), array_copy(r.runs), array_copy(r.shells)
	local function pane_order(a, b) return if a.pane == b.pane then a.owner < b.owner else a.pane < b.pane end
	table.sort(agents, pane_order)
	table.sort(runs, function(a, b) return if a.owner == b.owner then a.id < b.id else a.owner < b.owner end)
	table.sort(shells, pane_order)
	local parts = {}
	-- The CLI id already covers the roots that contributed actual edits.
	-- The full roster's search inventory is not a move operand.
	encode({ r.plan.id, r.from, r.to, r.sphere, r.home, r.key_image and r.key_image.rows, r.blocker, r.maintenance }, parts)
	encode("agents", parts)
	for _, a in agents do
		local cost = a.cost
		if approved then cost = approved[tostring(a.pane)] end
		local unit, value = estimate(cost)
		encode({ a.pane, a.owner, a.session, a.file, a.profile, a.pid, a.started,
			a.cwd, a.cwd_id, a.kind, a.argv, a.executable, a.shell, a.shell_cwd,
			if permit_idle and a.state == "idle" then permit_idle[tostring(a.pane)] or a.state else a.state,
			unit, value, a.user }, parts)
	end
	encode("runs", parts)
	for _, run in runs do encode({ run.id, run.owner, run.pane, run.cwd, run.key, run.label, run.cmd }, parts) end
	encode("shells", parts)
	for _, shell in shells do encode({ shell.pane, shell.owner, shell.cwd }, parts) end
	return hash(table.concat(parts))
end

local function stages(r)
	local waiting = {}
	for _, a in r.agents do if a.state == "working" then waiting[tostring(a.pane)] = "working" end end
	return waiting
end

local function hold_message(label, why)
	return label .. " holds the move: " .. why
end

local function blocked(r)
	if r.plan.refuse == "provider" then
		for _, provider in r.plan.providers or {} do
			if type(provider.refuse) == "string" then return hold_message(provider.label, provider.refuse) end
		end
	end
	if r.plan.refuse then return r.plan.refuse end
	if r.blocker then return r.blocker end
	if #r.runs > 0 then return "Stop its runs before you move the folder" end
	local sessions = r.plan.omp_sessions or (r.plan.omp_profile .. "/sessions")
	for _, a in r.agents do
		if a.state == "waiting_input" then return "An agent waits for an answer" end
		if a.state ~= "idle" and a.state ~= "working" then return (r.controller or "Simul") .. " cannot verify an agent's state" end
		if not a.session or not a.file or not a.argv or not a.started or not a.profile or not a.cwd_id
			or (r.controller == "Spheres" and not a.user) then
			return (r.controller or "Simul") .. " cannot verify an agent's launch or session"
		end
		if Keys.canon(a.profile .. "/sessions") ~= Keys.canon(sessions) then return "An agent uses a different omp profile" end
	end
	return nil
end

local function failed(r, id, why, file, kind, provider, label, receipt, undo)
	for i, row in r.failed do if row.id == id then table.remove(r.failed, i); break end end
	table.insert(r.failed, { id = id, why = why, file = file, kind = kind, provider = provider, label = label,
		release_failed = receipt and receipt.release_failed, program_changed = receipt and receipt.program_changed,
		unconfirmed = receipt and receipt.unconfirmed, undo = undo })
end

local function release_provider(id)
	return id:match("^release:(.+)$")
end

local function retryable(outcome, id)
	if outcome == "success" then return id ~= "omp" end
	return (outcome == "refused" or outcome == "unknown") and release_provider(id) ~= nil
end

function Move.resume_verdict(status, id, from, to, moved, dispatched, why)
	if status then
		if status.resume and status.resume.state == "blocked" then return status.resume end
		local j = status.journal
		local match = if j then j.exec_id == id and j.outcome == (if moved then "success" else "refused")
			and ((j.from == from and j.to == to) or (not moved and j.refused == "never_launched"))
			else not moved and not dispatched
		if not status.live and match and status.resume and status.resume.state == "allowed" then return status.resume end
	end
	return { state = "blocked", reasons = {{ id = "move", why = why or "Check this move before resuming the agent" }} }
end

local function pending_release(disk, status)
	local calls = disk.provider_calls or {}
	local seen = {}
	for i = #calls, 1, -1 do
		local call = calls[i]
		if call.phase ~= "release" or seen[call.provider] then continue end
		seen[call.provider] = true
		if call.result == nil then return true end
	end
	local settled
	for _, id in disk.steps or {} do
		if not release_provider(id) then continue end
		if not settled then
			settled = {}
			for _, done in disk.done or {} do settled[done] = true end
			for _, row in disk.failed or {} do
				-- Status can synthesize a failure before the first release call.
				if not status or seen[release_provider(row.id)] then settled[row.id] = true end
			end
		end
		if not settled[id] then return true end
	end
	return false
end

local function rollback_conflict(disk)
	if disk.outcome ~= "refused" or not disk.kit_bridge or disk.kit_bridge.done then return nil end
	local id = disk.kit_bridge.relayBlocked
	local path = id and string.match(id, "^link:(/.+)$")
	if path then
		for _, row in disk.failed or {} do
			if row.id == id then return path, row.why end
		end
	end
	return nil
end

local function needs_recovery(disk, status, resume)
	if disk.outcome == "unknown" then return false end
	if status and disk.outcome == "refused" and type(resume) == "table" then
		for _, reason in resume.reasons or {} do if reason.action == "recover" then return true end end
	end
	-- A completed bridge needs no rollback. Only its own remaining fence needs recovery.
	if disk.outcome == "refused" and disk.kit_bridge and not disk.kit_bridge.done and not rollback_conflict(disk) then return true end
	if disk.outcome == "success" then
		for _, call in disk.provider_calls or {} do
			if call.phase == "apply" and call.result == nil then return true end
		end
	end
	return pending_release(disk, status)
end

local function merged_disk(r, disk, resume)
	local calls, receipts, undo_by_provider
	if disk.provider_calls then
		calls = {}
		for _, call in disk.provider_calls do
			local receipt = call.result
			local undo = if call.phase == "prepare" and receipt then receipt.undo else nil
			if undo then
				undo_by_provider = undo_by_provider or {}
				undo_by_provider[call.provider] = undo
			end
			if call.phase == "release" then
				receipts = receipts or {}
				receipts[call.provider] = receipt
			end
			table.insert(calls, { phase = call.phase, provider = call.provider, files = call.files,
				outcome = call.outcome, pending = receipt == nil, status = receipt and receipt.status,
				why = receipt and receipt.why, program_changed = call.program_changed or (receipt and receipt.program_changed),
				unconfirmed = receipt and receipt.unconfirmed, undo = undo })
		end
	end
	local path, why = rollback_conflict(disk)
	r.disk = { outcome = disk.outcome, marker = disk.marker, prepare_refusal = disk.prepare_refusal, resume = resume,
		rollback = if path then { path = path, why = why } else nil,
		steps = disk.steps, provider_calls = calls, recovery = disk.recovery or (disk.outcome == "unknown" and r.disk and r.disk.recovery) or nil }
	r.done = disk.done or {}
	local keep = {}
	for _, row in r.failed or {} do if row.kind ~= "disk" then table.insert(keep, row) end end
	r.failed = keep
	local rows = disk.failed or {}
	local settled_releases
	if disk.outcome == "unknown" and #(disk.steps or {}) > 0 then
		-- A hold without a receipt still needs an explicit Retry. A raw
		-- recover reply can omit the failure row that status adds.
		settled_releases = {}
		for _, id in r.done do settled_releases[id] = true end
		for _, row in rows do settled_releases[row.id] = true end
	end
	if #rows == 0 and not settled_releases then return end
	local changes, labels = {}, {}
	for _, change in r.plan.changes or {} do changes[change.id] = change end
	for _, provider in r.plan.providers or {} do labels[provider.id] = provider.label end
	for _, row in rows do
		local change = changes[row.id]
		if path and row.id == disk.kit_bridge.relayBlocked and change then r.disk.rollback.target = change.expected end
		local release = release_provider(row.id)
		local provider = if change then change.provider else release
		local label = (change and change.label) or (provider and labels[provider])
		failed(r, row.id, row.why, change and change.file, "disk", provider, label,
			receipts and receipts[release], undo_by_provider and undo_by_provider[release])
	end
	if settled_releases then
		for _, id in disk.steps or {} do
			local provider = release_provider(id)
			if provider and not settled_releases[id] then
				failed(r, id, "Simul cannot verify that the provider released its hold", nil, "disk", provider, labels[provider],
					nil, undo_by_provider and undo_by_provider[provider])
			end
		end
	end
end

local function shell_rows(r)
	local counts, dirs, out = {}, {}, {}
	for _, shell in r.shells do
		local cwd = Keys.path(shell.cwd, r.from, r.to)
		if not cwd then continue end
		if not counts[cwd] then table.insert(dirs, cwd) end
		counts[cwd] = (counts[cwd] or 0) + 1
	end
	table.sort(dirs)
	for _, cwd in dirs do
		local count = counts[cwd]
		table.insert(out, { id = "shells:" .. cwd, kind = "shells", file = cwd,
			todo = "Run cd -- '" .. cwd:gsub("'", "'\\''") .. "' in " .. count .. (if count == 1 then " shell" else " shells"),
			why = "Tern cannot verify that these shells have empty input lines" })
	end
	for _, run in r.runs do
		table.insert(out, { id = "run-stop:" .. run.id, kind = "run-stop", file = run.cwd,
			todo = "Stop " .. run.label .. " yourself", run = run.id, owner = run.owner,
			why = "Simul cannot verify which processes this command started" })
	end
	return out
end

local function open_leftovers(r)
	local plan = r.check or r.plan or {}
	if not r.marked.found and #(plan.found or {}) > 0 then return true end
	for _, rows in { plan.manual or {}, r.manual or {} } do
		for _, row in rows do if not r.marked[row.id] then return true end end
	end
	return false
end

local function prune(records)
	local settled = 0
	local kept
	for i, record in records do
		if #(record.failed or {}) == 0 and not open_leftovers(record) then
			settled += 1
			if settled > 20 then
				if not kept then kept = table.move(records, 1, i - 1, 1, {}) end
				continue
			end
		end
		if kept then table.insert(kept, record) end
	end
	return kept or records
end

local function same_destination(a, b)
	return b ~= nil and a.from == b.from and a.to == b.to and a.sphere == b.sphere and a.home == b.home
end

local function compact(r)
	local plan = r.plan
	local changes = {}
	for _, c in plan and plan.changes or {} do
		table.insert(changes, { id = c.id, kind = c.kind, path = c.path, file = c.file, repo = c.repo, name = c.name,
			provider = c.provider, label = c.label, what = c.what, edits = c.edits })
	end
	local providers
	if plan and plan.providers then
		providers = {}
		for _, p in plan.providers do table.insert(providers, { id = p.id, label = p.label }) end
	end
	return { id = r.id, generation = r.generation, owner = r.owner, controller = r.controller,
		project = r.project, from = r.from, to = r.to, phase = "finished",
		disk = r.disk, failed = r.failed, done = r.done, marked = r.marked or {},
		manual = r.manual, shells = if r.shells and #r.shells > 0 then r.shells else nil,
		plan = if plan then { id = plan.id, changes = changes, providers = providers,
			to = if plan.to ~= r.to then plan.to else nil,
			manual = plan.manual, found = plan.found, inside = plan.inside, searched = plan.searched } else nil }
end

-- io's jobs call back only after they have proof. An absent or lost callback
-- never authorizes another apply, signal, start or close.
function Move.new(io)
	local self = { busy = false, loaded = false, checked_at = 0 }
	local api = io.request_api
	local view
	local saved_parked
	local function remember_parked(record, digest)
		saved_parked = if record and PARKED[record.phase] then {
			id = record.id, revision = record.revision, token = record.checkpoint_token,
			digest = digest or parked_digest(record, io.hash),
		} else nil
	end

	local function save()
		if #view.records > 20 then view.records = prune(view.records) end
		io.save(view)
	end

	local function job(method, cb, ...)
		self.busy = true
		local args = table.pack(...)
		args.n += 1
		local completed = false
		local function finish(...)
			if completed then return end
			completed = true
			self.busy = false
			if not io.owns then return cb(...) end
			local ok, owner = pcall(io.owns)
			if not ok then return cb(nil, tostring(owner)) end
			if owner then cb(...) end
		end
		args[args.n] = finish
		local ok, why = pcall(function()
			io[method](table.unpack(args, 1, args.n))
		end)
		if not ok then
			if completed then error(why, 0) end
			finish(nil, tostring(why))
		end
	end

	local function loaded()
		if self.loaded then return true end
		if self.discover_at and io.now() < self.discover_at then return false end
		view = Requests.upgrade(api, map(io.load()))
		view.records = view.records or {}
		if view.sheet and not view.sheet.plan then view.sheet.attempted = nil end
		job("discover", function(ok, why, record)
			if not ok then
				local text = why or "Simul cannot read its move records"
				if view.storage_error ~= text then view.storage_error = text; save() end
				return
			end
			if record and (record.controller or "Simul") ~= (io.controller or "Simul") then
				self.discover_at = io.now() + 3000
				local text = "Recover the move in " .. (record.controller or "Simul")
				if view.storage_error ~= text then view.storage_error = text; save() end
				return
			end
			self.loaded, view.storage_error, self.absent_since = true, nil, nil
			remember_parked(record)
			if record then
				if record.resume_request then
					view.active = record
					self.reloading, self.proved = nil, nil
				else
					if record.phase ~= "rollback-blocked" or not view.active or view.active.id ~= record.id then view.recovery = nil end
					self.reloading, view.active, view.sheet = true, record, nil
					-- A command from the previous window cannot stop another agent.
					if record.phase == "stopping" then record.phase = "moving" end
				end
			elseif view.active and view.active.phase ~= "waiting" then
				view.active = nil
			end
			save()
		end)
		return self.loaded
	end

	local function flush()
		local pending = self.pending
		job(pending.op, function(ok, why, _, stale)
			if stale then
				-- A previous owner won this revision. Adopt its record instead
				-- of running the effect tied to this losing write.
				self.pending, self.loaded, self.reloading = nil, false, nil
				return
			end
			if not ok then
				local text = why or "Simul could not write the move record"
				if view.storage_error ~= text then view.storage_error = text; save() end
				return
			end
			self.pending, view.storage_error = nil, nil
			remember_parked(if pending.op == "checkpoint" then pending.record else nil, pending.parked_digest)
			pending.after()
		end, pending.record)
	end

	local function checkpoint(r, after)
		local digest
		if PARKED[r.phase] then
			digest = parked_digest(r, io.hash)
			-- Recovery can pass through resuming in memory and find the
			-- exact same blocker and pane proofs. Keep the native revision.
			local prior = saved_parked
			if prior and prior.id == r.id and prior.revision == r.revision
				and prior.token == r.checkpoint_token and prior.digest == digest then return after() end
		end
		r.revision, r.checkpoint_token = (r.revision or 0) + 1, io.id()
		local record = Kv.shallow(r)
		-- On reload Simul uses the CLI journal. It never dispatches this plan again.
		record.plan_json = nil
		self.pending = { op = "checkpoint", record = record, after = after, parked_digest = digest }
		flush()
	end

	local function sheet(r, message)
		r.phase, r.generation, r.message = "planned", io.id(), message
		r.move_id = r.move_id or io.id()
		r.id, r.waiting, r.deadline = nil, nil, nil
		r.cost_anchor = nil
		r.failed, r.done = {}, {}
		view.active, view.sheet = nil, r
		save()
	end

	local function remember_finished(r)
		for i, old in view.records do
			if old.id ~= r.id then continue end
			if r.resume_request then
				-- A check only updates its pane. A disk repair may have updated
				-- the finished move since the pane receipt went to the archive.
				local completed, id = Kv.shallow(old), "agent:" .. tostring(r.resume_request.pane)
				completed.failed = {}
				for _, row in old.failed or {} do if row.id ~= id then table.insert(completed.failed, row) end end
				for _, row in r.failed do
					if row.id == id then table.insert(completed.failed, row) end
				end
				view.records[i] = completed
			else
				local completed = compact(r)
				completed.marked = old.marked
				view.records[i] = completed
			end
			return
		end
		table.insert(view.records, 1, compact(r))
	end

	local function publish_finished(r)
		view.active = nil
		if r.cancelled then
			view.sheet = nil
			save()
			if io.ack_cancel then io.ack_cancel(r.generation) end
			return
		end
		if not r.resume_request and not (r.disk and r.disk.outcome == "success") then
			-- Obtain fresh consent. Do not let the old pane facts authorize a stop.
			sheet({ from = r.from, to = r.to, sphere = r.sphere, home = r.home, owner = r.owner, controller = r.controller,
				project = r.project, projects = r.projects, project_rows = r.project_rows, costs = r.costs, aliases = r.aliases }, r.error)
			if io.release then io.release(r) end
			return
		end
		save()
		if io.release and not r.resume_request then io.release(r) end
		if r.resume_request then
			local req = Requests.get(api, r.resume_request.token)
			if not req then return end
			local why
			for _, row in r.failed do
				if row.id == req.change and row.kind ~= "resume" then
					why = row.why
					break
				end
			end
			Requests.update(api, req, if why then "rejected" else "done", why)
			return
		end
		if io.finished and not r.proof_failed then io.finished(r) end
	end

	local function finish(r)
		local function retire()
			-- After retirement, discovery can no longer rebuild the receipt if
			-- the reply is lost. Save it while the pane journal still exists.
			if not r.cancelled and (r.resume_request or (r.disk and r.disk.outcome == "success") or #r.failed > 0) then
				remember_finished(r)
				save()
			end
			self.pending = { op = "retire", record = r, after = function() publish_finished(r) end }
			flush()
		end
		if r.finishing then return retire() end
		r.finishing = true
		checkpoint(r, retire)
	end

	local function abort(r, why)
		r.error = why
		if r.disk then r.phase = "resuming"
		else r.phase, r.dispatched = "moving", nil end -- Check the CLI before undoing a local stop.
		save()
	end

	local function reconcile(r, review, confirmation, complete, verify)
		local function matches(disk)
			return disk.exec_id == r.id and disk.id == r.plan.id and disk.from == r.plan.from and disk.to == r.plan.to
		end
		local function resolved(disk, resume)
			self.reloading = nil
			local parked = r.phase == "rollback-blocked"
			merged_disk(r, disk, resume)
			if r.disk.rollback then
				if review or not parked then
					view.recovery = { id = r.id, owner = if review then review.owner else r.owner, generation = io.id() }
				end
				r.phase, r.error = "resuming", nil
				save()
				if complete then complete() end
				return
			end
			if disk.outcome ~= "unknown" then view.recovery = nil
			elseif review and disk.recovery then view.recovery = review end
			if disk.outcome == "success" then
				r.phase, r.error = "resuming", nil
			elseif disk.outcome == "refused" then
				local refusal = disk.prepare_refusal
				if complete then complete() end
				return abort(r, if refusal then hold_message(refusal.label, refusal.why)
					elseif disk.refused == "kit_adoption" then "A bundle move to Kit started after the move check"
					else disk.refused or r.error)
			else
				r.phase, r.error = "unknown", disk.recovery and disk.recovery.reason or "Simul cannot verify the outcome of omp mv"
			end
			save()
			if complete then complete() end
		end
		local function recover(disk)
			job("recover", function(result, why)
				if result and result.busy == true then
					if review then r.error = "Another process holds the moves lock"; save() end
					return
				end
				job("status", function(status, err)
					if not status or status.live then return end
					local recorded = status.journal
					if not recorded or not matches(recorded) then
						r.error = "The move journal does not match this execution"; save(); if complete then complete(r.error) end; return
					end
					if recorded.outcome == "pending" or (recorded.outcome == "unknown" and recorded.intent and not recorded.recovery)
						or needs_recovery(recorded, true, status.resume) then
						r.error = err or why or "Simul cannot verify the recovered journal"; save(); return
					end
					resolved(recorded, status.resume)
				end, r)
			end, r, confirmation)
		end
		local function inspect(status, why)
			if not status then r.error = why; save(); return end
			if status.live then
				self.absent_since = nil
				if review then r.error = "Another process holds the moves lock"; save() end
				return
			end
			local disk = status.journal
			if disk then
				local tombstone = disk.exec_id == r.id and disk.outcome == "refused" and disk.refused == "never_launched"
					and disk.id == nil and disk.from == nil and disk.to == nil
				if tombstone then
					self.reloading = nil
					merged_disk(r, disk, status.resume)
					return abort(r, "The move process did not start")
				elseif not matches(disk) then
					self.reloading = nil
					r.phase, r.error = "unknown", "The move journal does not match this execution"
					save()
					if complete then complete(r.error) end
					return
				elseif disk.outcome == "success" or (disk.outcome == "unknown" and disk.intent) or needs_recovery(disk, true, status.resume)
					or (review and r.phase == "rollback-blocked" and rollback_conflict(disk)) then
					-- The CLI verifies session evidence and settles interrupted repairs.
					return recover(disk)
				elseif disk.outcome ~= "pending" then
					return resolved(disk, status.resume)
				end
			end
			self.absent_since = self.absent_since or io.now()
			if not r.dispatched and not status.launch and not disk then
				self.reloading = nil
				r.disk = { outcome = "refused", resume = status.resume }
				abort(r, r.error or "The move stopped before omp mv")
			elseif io.seal and io.now() - self.absent_since >= GRACE_MS then
				job("seal", function(sealed, err)
					if sealed and sealed.journal and sealed.journal.outcome ~= "pending" and not sealed.live then inspect(sealed)
					elseif err then r.error = err; save() end
				end, r)
			end
		end
		job("status", function(status, why)
			if verify and status and not status.live then
				verify(function() inspect(status, why) end)
			else inspect(status, why) end
		end, r)
	end

	local function cancelled(r)
		if not io.cancelled or not io.cancelled(r.generation) then return false end
		view.active, view.sheet = nil, nil
		save()
		if io.ack_cancel then io.ack_cancel(r.generation) end
		return true
	end

	local function scan_preview(r, action, complete)
		job("scan", function(inventory, why)
			if not inventory and r.controller == "Spheres" and not r.longer then
				inventory = { agents = {}, runs = {}, shells = {}, blocker = why or "Spheres cannot verify the current panes" }
			end
			if cancelled(r) then if complete then complete("The move was cancelled.") end; return end
			if not inventory then
				-- A longer search that fails keeps the plan the sheet already shows.
				if r.longer then r.longer, r.message = nil, why; save(); if complete then complete(why or "The longer search did not finish.") end; return end
				r.error = why
				if action ~= "open" then r.digest = nil end
				save()
				if complete then complete(why or "Could not check the project.") end
				return
			end
			if action == "open" and not r.plan and inventory.probe and not inventory.blocker then
				r.probe_deadline = r.probe_deadline or io.now() + JOB_WAIT_MS
				if io.now() >= r.probe_deadline then
					r.error = "The project check took too long"
				else
					-- Keep the existing loading state until a fresh inventory
					-- shows that the probe finished.
					r.attempted = nil
				end
				save()
				return
			end
			-- The sheet shows each check while the plan runs (lib/v_move.luau).
			local progress = if action == "open" then function(steps)
				if view.sheet ~= r then return end
				r.steps = steps
				save()
			end else nil
			job("plan", function(plan, err, _cx, wire)
				if cancelled(r) then if complete then complete("The move was cancelled.") end; return end
				if not plan or Keys.canon(plan.from) ~= Keys.canon(r.from) or Keys.canon(plan.to) ~= Keys.canon(r.to) or type(plan.id) ~= "string" then
					if r.longer then r.longer, r.message = nil, err or "The longer search did not finish"; save(); if complete then complete(r.message) end; return end
					r.error, r.digest = err or "The folder plan does not match these paths", nil
					save()
					if complete then complete(r.error) end
					return
				end
				local fresh = Kv.shallow(r)
				fresh.plan, fresh.agents, fresh.runs, fresh.shells = plan, inventory.agents, inventory.runs, inventory.shells
				fresh.plan_json = wire
				fresh.blocker = inventory.blocker
				fresh.probe_deadline, fresh.steps, fresh.longer = nil, nil, nil
				for _, a in fresh.agents do a.cost = r.costs and r.costs[tostring(a.pane)] end
				for _, a in fresh.agents do
					if a.kind == "shell" and Keys.under(a.shell_cwd, fresh.from) then
						table.insert(fresh.shells, { pane = a.pane, owner = a.owner, cwd = a.shell_cwd, program = "shell" })
					end
				end
				fresh.manual = shell_rows(fresh)
				fresh.digest = signature(fresh, nil, io.hash)
				fresh.error = blocked(fresh)
				if action == "open" then
					fresh.message = r.message
					view.sheet = fresh; save(); if complete then complete() end; return
				end
				local allowed = if action == "settle" then r.waiting else nil
				local reversal = false
				if allowed then
					fresh.settled = Kv.shallow(r.settled or {})
					for _, a in fresh.agents do
						local pane = tostring(a.pane)
						if allowed[pane] and a.state == "idle" then fresh.settled[pane] = true
						elseif fresh.settled[pane] and a.state ~= "idle" then reversal = true end
					end
				end
				local approved = r.cost_anchor or cost_anchors(r.agents)
				if reversal or fresh.error or costs_changed(fresh.agents, approved)
					or signature(fresh, allowed, io.hash, approved) ~= r.digest then
					sheet(fresh, fresh.error or "The move plan changed. Review it again.")
					if complete then complete(fresh.error or "The move plan changed. Review it again.") end
					return
				end
				local working = next(stages(fresh)) ~= nil
				if working and action == "confirm" then
					sheet(fresh, "An agent is still working"); if complete then complete(fresh.message) end; return
				end
				if action == "wait" or working then
					if r.phase ~= "waiting" then
						fresh.phase, fresh.generation, fresh.waiting = "waiting", io.id(), stages(fresh)
					end
					fresh.digest, fresh.cost_anchor = r.digest, approved
					view.sheet, view.active = nil, fresh
					save(); if complete then complete() end; return
				end
				fresh.id, fresh.phase = fresh.move_id, "stopping"
				self.proved, self.preflight, self.absent_since = nil, nil, nil
				fresh.done, fresh.failed, fresh.marked = {}, {}, {}
				for _, a in fresh.agents do a.stop = "planned" end
				checkpoint(fresh, function()
					view.sheet, view.active = nil, fresh
					if io.cancelled and io.cancelled(fresh.generation) then
						fresh.cancelled = true
						finish(fresh)
					else save() end
					if complete then complete(if fresh.cancelled then "The move was cancelled." else nil) end
				end)
			end, r, progress)
		end, r)
	end

	local function preview(r, action, complete)
		local waiting = action == "settle"
		if not io.offer then return scan_preview(r, action, complete) end
		job("offer", function(offer, why)
			if cancelled(r) then if complete then complete("The move was cancelled.") end; return end
			if not offer then
				local stale = Kv.shallow(r)
				stale.error, stale.digest, stale.attempted = why or "The project no longer offers a folder move", nil, true
				sheet(stale, "The move plan changed. Review it again.")
				if complete then complete(stale.error) end
				return
			end
			local fresh = Kv.shallow(r)
			for _, k in { "from", "to", "sphere", "home", "project", "projects", "project_rows" } do fresh[k] = offer[k] end
			fresh.key_image = offer.key_image
			if (waiting or action == "open") and offer.costs ~= nil then fresh.costs = offer.costs end
			if action ~= "open" and not same_destination(r, fresh) then
				fresh.plan, fresh.digest = nil, nil
				sheet(fresh, "The move plan changed. Review it again.")
				if complete then complete("The destination changed. Review it again."); complete = nil end
				action = "open"
			end
			if view.active then view.active = fresh else view.sheet = fresh end
			scan_preview(fresh, action, complete)
		end, r)
	end

	-- The owner updates the disk record before it answers. A different
	-- revision means another write won; adopt the whole record, not one field.
	local function accept_stop(r, result, revision)
		if result ~= "stopped" then return true end
		if revision == r.revision + 1 then r.revision = revision; return true end
		self.loaded, self.reloading = false, nil
		return false
	end

	local function stop(r)
		for _, entry in r.agents do
			if entry.stop == "stopped" then continue end
			if entry.stop ~= "planned" then
				abort(r, "Simul cannot verify that it stopped this pane")
				return true
			end
			entry.stop = "intent"
			checkpoint(r, function()
				save()
				job("stop_agent", function(result, why, revision)
					if not accept_stop(r, result, revision) then return end
					entry.stop = if result ~= "stopped" and result ~= "refused" then "intent" else result
					if result ~= "stopped" then abort(r, why or "An agent changed before it stopped") else save() end
				end, r, entry)
			end)
			return true
		end
		return false
	end

	local function settle_panes(r)
		if not (r.disk and r.disk.rollback) then finish(r); return end
		-- The CLI owns the policy fence. Keep the pane receipts for the next retry.
		r.phase = "rollback-blocked"
		checkpoint(r, save)
	end

	local function refuse_agent_check(r, entry, why)
		entry.resume, entry.resume_why = "failed", nil
		failed(r, "agent:" .. tostring(entry.pane), why or "Tern cannot verify this session.", entry.cwd, "recovery", nil, entry.title)
		finish(r)
	end

	local function resuming(r)
		local moved = r.disk and r.disk.outcome == "success"
		local entry
		for _, candidate in r.agents do
			if r.resume_request and r.resume_request.pane ~= candidate.pane then continue end
			local deferred = candidate.resume == "deferred"
			if (candidate.resume == "failed" or deferred) and candidate.resume_why then
				failed(r, "agent:" .. tostring(candidate.pane), candidate.resume_why, candidate.cwd,
					if deferred then "resume" else "recovery", nil, candidate.title)
				candidate.resume_why = nil
			end
			if not deferred and candidate.resume ~= "done" and candidate.resume ~= "failed"
				and candidate.stop ~= "planned" and candidate.stop ~= "refused" then
				entry = candidate
				break
			end
		end
		if not entry and r.resume_request then return finish(r) end
		local permission = r.disk and r.disk.resume
		if entry and not r.resume_request and (type(permission) ~= "table" or permission.state ~= "allowed") then
			-- Keep the stop receipt. Retry must read a fresh CLI permission.
			r.phase = if r.disk and r.disk.rollback then "rollback-blocked" else "resume-blocked"
			checkpoint(r, save)
			return
		end
		if io.prove and not self.proved and (moved or #r.agents > 0) then
			job("prove", function(ok, why)
				if ok then self.proved = true; return end
				if r.resume_request and entry then return refuse_agent_check(r, entry, why) end
				r.proof_failed = true
				failed(r, "folder-identity", why or "The original folder cannot be verified", if moved then r.to else r.from, "recovery")
				settle_panes(r)
			end, r, moved == true)
			return
		end
		if moved and not r.resume_request and io.keys and not r.keys and not r.keys_error then
			job("keys", function(issues, why)
				if type(issues) ~= "table" then
					r.keys_error = true
					failed(r, "simul-state", why or "Simul could not update its own folder settings", r.to, "recovery")
				else
					r.keys = true
					for _, row in issues do failed(r, row.id, row.why, row.file, row.kind or "state") end
				end
				save()
			end, r)
			return
		end
		if entry then
			if entry.stop == "intent" then
				job("recover_stop", function(result, why, revision)
					if not accept_stop(r, result, revision) then return end
					entry.stop = result
					if result ~= "stopped" and result ~= "refused" then
						entry.resume = "failed"
						failed(r, "agent:" .. tostring(entry.pane), why or "Simul cannot verify that it stopped this pane", entry.cwd, "recovery")
					end
					save()
				end, r, entry)
				return
			end
			local prior = entry.resume == "consumed" or entry.resume == "launched" or (entry.resume == "intent" and not entry.resume_token)
			if not entry.resume then entry.resume = "checking" end
			local function park(verdict)
				if r.resume_request then
					local reason = verdict.reasons and verdict.reasons[1]
					return refuse_agent_check(r, entry, reason and reason.why)
				end
				r.disk.resume = verdict
				r.phase = if r.disk.rollback then "rollback-blocked" else "resume-blocked"
				checkpoint(r, save)
			end
			checkpoint(r, function()
				save()
				job("status", function(status, err)
					-- The journal uses the plan's physical paths, not the sheet's /tmp or /var spelling.
					local verdict = Move.resume_verdict(status, r.id, r.plan.from, r.plan.to, moved, r.dispatched, err)
					if verdict.state ~= "allowed" then return park(verdict) end
					job("resume_agent", function(result, why, _, owner_token)
						-- The owner's reply can arrive after a native receipt, or never arrive.
						-- Read the pane journal after success, refusal, or timeout alike.
						job("discover", function(read, _, record)
							if not read or not record or record.id ~= r.id or record.phase ~= "resuming" then
								self.loaded = false
								return
							end
							view.active = record
							if result == "blocked" or result == "exited" or (result == nil and record.resume_request) then
								for _, saved in record.agents do
									if saved.pane ~= entry.pane then continue end
									if result == nil and record.revision ~= r.revision and saved.resume ~= "intent" then break end
									if result == "exited" then
										-- A consumed claim needs a fresh inventory and a reclaim.
										-- Only an unspent claim from this command can fail here.
										if not owner_token or saved.resume_token ~= owner_token or saved.resume ~= "intent" then break end
										saved.resume, saved.resume_why = "failed", why
									else
										if (saved.resume_token ~= entry.resume_token and saved.resume_token ~= owner_token)
											or saved.resume == "done" or saved.resume == "failed" or saved.resume == "deferred" then break end
										if record.resume_request then return refuse_agent_check(record, saved, why) end
										record.phase = "resume-blocked"
										record.disk.resume = { state = "blocked", reasons = {{ id = "pane:" .. tostring(saved.pane), why = why }} }
									end
									checkpoint(record, save)
									return
								end
							end
							save()
						end)
					end, r, entry, moved == true, prior)
				end, r)
			end)
			return
		end
		settle_panes(r)
	end

	local function find_move(id)
		local active = view.active
		if active and not active.resume_request and active.id == id then return active end
		for _, row in view.records do if row.id == id then return row end end
	end

	local function verify_parked(req, finish, after)
		job("discover", function(ok, _, record)
			if not ok then return end
			if not record or record.resume_request or not reviewable(record.phase)
				or (record.controller or "Simul") ~= (io.controller or "Simul")
				or not Requests.matches(record, req) then return finish(CHANGED_MOVE) end
			local _, generation = Requests.identity(record)
			if req.state == "queued" or not req.generation then
				-- Keep the original revision, including on restart before an effect.
				req.generation = generation
				local saved = Requests.update(api, req, "running")
				if not saved or saved.state ~= "running" then return end
			end
			after(record)
		end)
	end

	local function open_recovery(req, complete)
		local function open(r)
			if r.phase == "rollback-blocked" then
				view.recovery = { id = r.id, owner = req.owner, generation = io.id() }
				save(); complete()
				return
			end
			self.advance = req.token
			local verify = if req.revision then function(after) verify_parked(req, complete, after) end else nil
			reconcile(r, { id = r.id, owner = req.owner, generation = io.id() }, nil, complete, verify)
		end
		if req.revision then
			return verify_parked(req, complete, function(record)
				local current = view.active
				if not Requests.matches(current, req) or current.phase ~= record.phase then
					remember_parked(record)
					view.active, view.sheet, view.recovery = record, nil, nil
					self.reloading = true
				end
				open(view.active)
			end)
		end
		local r = view.active
		if not r or r.id ~= req.id or not reviewable(r.phase) or (req.generation and not Requests.matches(r, req)) then
			return complete("The move sheet changed. Open it again.")
		end
		if r.resume_request then return complete("This move has already finished.") end
		if req.state == "queued" then Requests.update(api, req, "running") end
		open(r)
	end

	local repairs = { api = api, job = job, lookup = find_move, review = function() return view.recovery end,
		needs_recovery = needs_recovery, conflict = rollback_conflict, retryable = retryable, verify_parked = verify_parked }
	local dispatch_after = {}
	repairs.ready = function(token)
		local now = io.now()
		if not dispatch_after[token] then dispatch_after[token] = now + GRACE_MS end
		return now >= dispatch_after[token]
	end
	repairs.merge = function(req, disk, resume)
		local old = find_move(req.id)
		if not old then
			local check = view.active
			if not check or not check.resume_request or check.id ~= req.id then return end
			-- A cold window can lose the finished view, but not the disk receipt.
			old = compact(check)
			table.insert(view.records, 1, old)
		end
		merged_disk(old, disk, resume)
		if old == view.active then
			self.reloading = nil
			if disk.outcome ~= "unknown" then
				old.phase, old.error = "resuming", disk.refused or old.error
				if disk.outcome == "refused" and not old.error and not old.disk.rollback then old.error = "The folder did not move" end
				if not old.disk.rollback then view.recovery = nil end
			end
		end
		save()
	end

	function self.tick()
		if io.owns and not io.owns() then return end
		if self.busy then return end
		if self.pending then flush(); return end
		if not loaded() then return end
		if view.recovery and io.cancelled and io.cancelled(view.recovery.generation) then
			if io.ack_cancel then io.ack_cancel(view.recovery.generation) end
			view.recovery = nil
			save()
			return
		end
		local current = view.active or view.sheet
		if current and not DOING[current.phase] and cancelled(current) then return end
		local advancing = self.advance and Requests.get(api, self.advance)
		local req = if advancing and advancing.state == "running" then nil else Requests.receive(api, self.request_cursor, view)
		self.advance = false
		if req then
			self.request_cursor = req.token
			local function complete(why)
				Requests.update(api, req, if why then "rejected" else "done", why)
				dispatch_after[req.token] = nil
			end
			if not req.id then return complete("The move sheet changed. Open it again.") end
			if req.op == "retry" or req.op == "rollback-retry" or req.op == "recover-confirm" then
				self.advance = view.active and req.token
				require("./move_repairs").step(repairs, req)
				return
			end
			if req.op == "recover-open" then return open_recovery(req, complete) end
			if req.op == "retry-resume" then
				local active = view.active
				if active then
					if active.resume_request then
						if req.state == "queued" then Requests.update(api, req, "running") end
						self.advance = req.token
						return
					end
					return complete("Finish the open move before you check this agent again.")
				end
				local pane = if type(req.change) == "string" then tonumber(req.change:match("^agent:(%d+)$")) else nil
				if not pane then return complete("Could not find this stopped agent.") end
				if req.state == "queued" then Requests.update(api, req, "running") end
				job("retry_resume", function(ok, _, record)
					if not ok or not record or record.waiting == true then return end
					if record.refused or record.done == true then return complete(record.refused) end
					local check = record.resume_request
					if record.id ~= req.id or not check or check.token ~= req.token or check.pane ~= pane then
						return complete("The saved move does not match this check.")
					end
					self.proved, self.reloading = nil, nil
					view.active = record
					save()
					self.advance = req.token
				end, { id = req.id, generation = req.generation, pane = pane, token = req.token, controller = io.controller or "Simul" })
				return
			end
			if req.op == "kit-adoption" then
				local sheet = view.sheet
				local match = Requests.matches(sheet, req)
				local a = match and sheet.plan and sheet.plan.adoption
				local running = req.state == "running"
				if not req.adoption and a and a.id == req.adoption_id then req.adoption = { project = sheet.from, source = a.source } end
				if not req.adoption_id or not req.adoption or (not running and (not a or a.id ~= req.adoption_id))
					or (req.choice ~= "done" and req.choice ~= "undo") then
					complete("The move sheet changed. Open it again."); return
				end
				if not running then Requests.update(api, req, "running") end
				if match and a and a.id == req.adoption_id and sheet.adoption_busy ~= req.choice then
					sheet.adoption_busy, sheet.message = req.choice, nil; save()
				end
				self.advance = view.active and req.token
				local function settle(why, message)
					local refresh = match and view.sheet == sheet and sheet.generation == req.generation
					if refresh then
						sheet.adoption_busy, sheet.message = nil, message or why
						sheet.plan, sheet.digest, sheet.error, sheet.attempted = nil, nil, nil, nil
						sheet.generation = io.id()
						save()
					end
					complete(why)
					if refresh then scan_preview(sheet, "open") end
				end
				local read
				read = function(dispatch)
					job("adoption_status", function(j, err)
						if not j then
							if match and err and sheet.message ~= err then sheet.message = err; save() end
							return
						end
						if j.id ~= req.adoption_id or j.missing or j.op ~= "adopt-bundle" then
							return settle("The Kit journal does not match this bundle.")
						end
						local refusal = j.adoptionRefusals and j.adoptionRefusals[req.token]
						if refusal then return settle(if refusal.choice == req.choice then refusal.why else "The Kit receipt belongs to another action.") end
						if j.phase == "undone" or j.closed then
							if (req.choice == "undo") ~= (j.phase == "undone") then
								return settle(if j.closed then "Kit already closed this entry." else "Kit already put this bundle back.")
							end
							return settle(nil, if #(j.kept or {}) > 0 then "Kept files at " .. table.concat(j.kept, ", ") else nil)
						end
						-- A later move may rebase a completed entry. Only a new write needs the original source.
						if req.adoption and req.adoption.source and j.source ~= req.adoption.source then
							return settle("The Kit journal does not match this bundle.")
						end
						if not req.adoption or (j.phase ~= "pending" and j.phase ~= "done") or (j.undo and req.choice ~= "undo") then
							return settle("Review the bundle move in Kit.")
						end
						if not dispatch or (req.attempt and not repairs.ready(req.token)) then return end
						if not req.attempt then req.attempt = true; Requests.update(api, req, "running") end
						job("kit_adoption", function() read(false) end, { id = j.id, phase = if j.undo then "undoing" else j.phase,
							undo = j.undo, request_token = req.token }, req.choice, req.adoption.project)
					end, req.adoption_id)
				end
				read(true)
				return
			end
			-- Keep sheet requests queued until the pane writer is free. Disk
			-- repairs are independent and use their own receipts above.
			if view.active and view.active.resume_request and req.op ~= "mark" then
				if req.state == "queued" then Requests.update(api, req, "running") end
				self.advance = req.token
				return
			end
			local r = view.active or view.sheet
			local bound = Requests.matches(r, req)
			local was_running = req.state == "running"
			if not was_running then Requests.update(api, req, "running") end
			if was_running and (req.op == "confirm" or req.op == "wait") then
				local prior = find_move(req.id) or (view.active and view.active.move_id == req.id and view.active)
				if prior and prior.consent_token == req.token then complete(); return end
			end
			if req.op == "open" and not view.active and (req.ctx.controller or "Simul") == (io.controller or "Simul") then
				if view.sheet and view.sheet.move_id == req.id then complete(); return end
				local ctx = Kv.shallow(req.ctx)
				ctx.costs, ctx.move_id = req.costs, req.id
				sheet(ctx)
				complete()
			elseif req.op == "cancel" and bound and not DOING[r.phase] then
				view.active, view.sheet = nil, nil; save(); complete(); return
			elseif req.op == "maintenance" and bound and r.controller == "Spheres" and r.phase == "planned" then
				r.maintenance, r.plan, r.digest, r.attempted, r.error = true, nil, nil, nil, nil
				save(); complete()
			elseif req.op == "longer" and bound and view.active == nil and r.phase == "planned"
				and r.plan and not r.longer and (r.search_ms or 0) < LONGER_SEARCH_MS then
				local again = Kv.shallow(r)
				again.search_ms, again.longer = LONGER_SEARCH_MS, true
				view.sheet = again
				save()
				scan_preview(again, "open", complete); return
			elseif bound and r.phase == "planned" and r.digest == req.digest and r.digest and (req.op == "confirm" or req.op == "wait") then
				local consent = Kv.shallow(r)
				consent.costs, consent.consent_token = req.costs or r.costs, req.token
				view.sheet = consent
				preview(consent, req.op, complete); return
			elseif req.op == "stop-run" and bound and r.phase == "planned" then
				for _, run in r.runs or {} do
					if run.id ~= req.run then continue end
					job("manual_stop", function(ok, why)
						if not ok then r.message = why or "Simul could not stop the run"; save() end
						complete(if ok == "stopped" or ok == true then nil else why or "Could not confirm that the run stopped.")
						self.run_check_at = 0
					end, r, run)
					return
				end
				complete("The selected run is no longer on this sheet.")
			elseif req.op == "mark" then
				for _, old in view.records do
					if old.id ~= req.id or not old.disk or old.disk.outcome ~= "success" then continue end
					if req.generation and not Requests.matches(old, req) then break end
					old.marked[req.change] = true
					if not open_leftovers(old) then old.shells = nil end
					save(); complete()
					return
				end
				complete("The move no longer has this item.")
			else
				complete(if req.op == "open" and view.active then "Finish the open move before opening another."
					else "The move sheet changed. Open it again.")
			end
		end
		local r = view.active
		if r then
			if r.finishing then finish(r); return end
			if self.reloading or r.phase == "moving" then reconcile(r); return end
			if r.phase == "unknown" then return end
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
					if io.now() - r.fence_at > JOB_WAIT_MS then abort(r, "Simul could not fence the folder's jobs") end
					return
				end
				if stop(r) then return end
				-- Record intent before the final scan. There is no disk write
				-- or handoff between the final policy check and dispatch.
				r.dispatched, r.dispatched_at = true, io.now()
				checkpoint(r, function()
					job("rescan", function(ok, why)
						if not ok then abort(r, why or "An agent changed before omp mv"); return end
						job("destination", function(current, err)
							if not same_destination(r, current) then
								abort(r, err or "The destination changed before the move")
								return
							end
							r.phase = "moving"
							save()
							job("apply", function(result)
								if result and result.outcome == "pending" and result.refused == "moves_locked" then
									r.dispatched = nil
									r.error = "Another move already holds the moves lock"
									save()
								end
							end, r)
						end, r)
					end, r)
				end)
			elseif r.phase == "resuming" then resuming(r) end
			return
		end
		if view.sheet and not view.sheet.plan and not view.sheet.digest and not view.sheet.attempted then
			view.sheet.attempted = true; save(); preview(view.sheet, "open"); return
		end
		if view.sheet and #(view.sheet.runs or {}) > 0 and io.now() >= (self.run_check_at or 0) and not view.sheet.maintenance then
			self.run_check_at = io.now() + 3000
			if not io.runs_changed or io.runs_changed(view.sheet) then
				preview(view.sheet, "open")
				return
			end
		end
		if #view.records > 0 and io.now() >= self.checked_at then
			self.checked_at = io.now() + CHECK_MS
			self.checks = self.checks or {}
			for _ = 1, #view.records do
				self.check_index = (self.check_index or 0) % #view.records + 1
				local old = view.records[self.check_index]
				if not (old.disk and old.disk.outcome == "success" and open_leftovers(old)) then continue end
				-- A leftover can stay open for weeks, and each check starts a
				-- process and searches the disk.
				local pace = self.checks[old.id] or { same = 0, due = 0 }
				if io.now() < pace.due then continue end
				self.checks[old.id] = pace
				pace.due = if pace.same >= CHECK_SAME then io.now() + CHECK_SLOW_MS else 0
				job("check", function(check, _, shells_done)
					if check and check.id == old.plan.id then
						local Moves = require("./move_search")
						local merged = Moves.merge(old, check)
						local plan, changed = old.plan, not Moves.same(old.check, merged)
						if plan.manual or plan.found or plan.inside or plan.searched then
							plan.manual, plan.found, plan.inside, plan.searched = nil, nil, nil, nil
							changed = true
						end
						for i = #old.manual, 1, -1 do
							if shells_done and old.manual[i].kind == "shells" then table.remove(old.manual, i); changed = true end
						end
						if not changed then pace.same += 1; return end
						old.check = merged
						if not open_leftovers(old) then old.shells = nil end
						pace.same, pace.due = 0, 0
						save()
					end
				end, old)
				return
			end
		end
	end

	return self
end

function Move.state(api, sheet_owner)
	api = api or tern
	if not api then return { records = {} } end
	local raw = map(api.kv.get(Move.KEY))
	-- A roster key checks modal ownership. Do not scan request files for a
	-- sheet that this roster does not have.
	if sheet_owner and not ((raw.sheet and raw.sheet.owner == sheet_owner) or (raw.recovery and raw.recovery.owner == sheet_owner)) then return {} end
	raw = Requests.upgrade(api, raw)
	local current, parked = raw.active, api.kv.get(Move.PARKED)
	if current and current.resume_request then
		if parked and parked.id == current.id then parked = nil end
		current = nil
	end
	if parked and (not current or current.id ~= parked.id or (current.revision or 0) < parked.revision) then current = parked end
	local pending = if current or (raw.records and #raw.records > 0) then Requests.pending(api, raw) else {}
	local function public(record, storage_error)
		if not record then return nil end
		local queued = record.id and pending[record.id]
		if not queued and not record.plan_json and not storage_error then return record end
		local out = Kv.shallow(record)
		out.plan_json, out.costs = nil, nil
		if storage_error then out.error = storage_error end
		if queued then out.queued, out.offline = queued, not require("./folder_move_window").online(api) end
		return out
	end
	local active = public(current, raw.storage_error)
	local sheet = public(raw.sheet, if not active then raw.storage_error else nil)
	local review = raw.recovery
	if review and active and review.id == active.id and active.disk and ((active.phase == "unknown" and active.disk.recovery)
		or (active.phase == "rollback-blocked" and active.disk.rollback)) then
		sheet = { id = active.id, owner = review.owner, generation = review.generation, project = active.project,
			controller = active.controller, from = active.from, to = active.to, recovery = active.disk.recovery,
			rollback = active.disk.rollback, error = active.error, queued = active.queued, offline = active.offline }
	end
	if sheet_owner then return { sheet = sheet } end
	local records = {}
	if active then table.insert(records, active) end
	for _, r in raw.records or {} do if not active or r.id ~= active.id then table.insert(records, public(r)) end end
	return { sheet = sheet, records = records, active = active, rejected = Requests.rejections(api) }
end

-- `fs`: for a draw, one that does not wait (lib/mount_fs.luau).
function Move.offer(ctx, fs)
	if not ctx or not Keys.path(ctx.from, ctx.from, ctx.to) or Keys.under(ctx.from, ctx.to) or Keys.under(ctx.to, ctx.from) then return nil end
	local offer = Kv.shallow(ctx)
	local last = if tern then map(tern.kv.get("folder_move_inventory_v1")) else {}
	offer.agents = {}
	for _, inv in last do
		-- `at` is the app's clock, and this runs in the host (Window.online).
		if inv.seen_s == nil or os.time() - inv.seen_s > 10 then continue end
		for _, a in inv.agents do
			if Keys.under(a.cwd, ctx.from) then
				local row = Kv.shallow(a)
				row.cost = costs[tostring(a.pane)]
				table.insert(offer.agents, row)
			end
		end
	end
	offer.exists = if tern then (fs or tern.fs).exists(ctx.to) else false
	return offer
end

local function pane_costs(values)
	local out = {}
	for key, value in values do out[tostring(key)] = value end
	return out
end

function Move.set_costs(values)
	costs = pane_costs(values)
end

local function request(record)
	Requests.put(tern, record)
end

function Move.publish_projects(owner, projects, rows, displayed_costs)
	if type(owner) ~= "string" then return end
	local key = Move.PROJECTS .. owner
	local ordered = array_copy(rows)
	table.sort(ordered, function(a, b) return a.cwd < b.cwd end)
	local paths = array_copy(projects)
	table.sort(paths)
	local previous = tern.kv.get(key)
	local now = os.time()
	local current = if displayed_costs then pane_costs(displayed_costs) else previous and previous.costs
	if not previous or now - (previous.at or 0) >= 10 or not Kv.equal(previous.projects, paths)
		or not Kv.equal(previous.rows, ordered) or not Kv.equal(previous.costs, current) then
		Kv.set(tern, key, { projects = paths, rows = ordered, costs = current, at = now })
	end
end

function Move.open(offer)
	Move.publish_projects(offer.owner, offer.projects, offer.project_rows, costs)
	-- The agents show on the sheet at once; the scan replaces them before the plan.
	request({ op = "open", ctx = { from = offer.from, to = offer.to, sphere = offer.sphere, home = offer.home, owner = offer.owner,
		controller = offer.controller, project = offer.project, projects = offer.projects, project_rows = offer.project_rows,
		aliases = offer.aliases, agents = offer.agents }, costs = costs })
end

function Move.confirm(id, generation, digest) request({ op = "confirm", id = id, generation = generation, digest = digest, costs = costs }) end
function Move.wait(id, generation, digest) request({ op = "wait", id = id, generation = generation, digest = digest, costs = costs }) end
function Move.open_recovery(id, generation, owner, revision)
	request({ op = "recover-open", id = id, generation = generation, revision = revision, owner = owner })
end
function Move.confirm_recovery(id, generation, digest) request({ op = "recover-confirm", id = id, generation = generation, digest = digest }) end
function Move.retry_rollback(id, generation) request({ op = "rollback-retry", id = id, generation = generation }) end
function Move.cancel(generation, api)
	if type(generation) == "string" then Kv.shared(api or tern, Move.CANCEL .. generation, true) end
end
function Move.retry(id, generation, change, revision)
	request({ op = "retry", id = id, generation = generation, revision = revision, change = change })
end
function Move.retry_resume(id, generation, change) request({ op = "retry-resume", id = id, generation = generation, change = change }) end
function Move.stop_run(id, generation, run) request({ op = "stop-run", id = id, generation = generation, run = run }) end
function Move.search_longer(id, generation) request({ op = "longer", id = id, generation = generation }) end
function Move.maintenance(id, generation) request({ op = "maintenance", id = id, generation = generation }) end
function Move.resolve_adoption(id, generation, adoption_id, choice)
	request({ op = "kit-adoption", id = id, generation = generation, adoption_id = adoption_id, choice = choice })
end
function Move.mark_done(id, generation, leftover) request({ op = "mark", id = id, generation = generation, change = leftover }) end
function Move.dismiss_request(token) Requests.dismiss(tern, token) end
function Move.notes() return if tern then map(tern.kv.get(Move.NOTES)) else {} end

function Move.host_fence(record, retired, api, controller)
	if retired and host_record and host_record.id ~= retired then return end
	if record and record.resume_request then record = nil end
	host_record = record
	if not api then return end
	-- A phone can read the parked receipt before a desktop window has restored its view.
	local prior = api.kv.get(Move.PARKED)
	if record and (record.controller or "Simul") == controller and PARKED[record.phase] then
		if prior and prior.id == record.id and prior.revision == record.revision and prior.generation == record.generation then return end
		local parked = compact(record)
		parked.phase, parked.revision = record.phase, record.revision
		Kv.set(api, Move.PARKED, parked)
	elseif prior and (not retired or prior.id == retired) then Kv.set(api, Move.PARKED, nil) end
end

function Move.active_fence()
	local r = if tern then map(tern.kv.get(Move.KEY)).active else nil
	if r and r.resume_request then r = nil end
	if host_record and (not r or not DOING[r.phase] or r.id ~= host_record.id) then return host_record end
	return if r and DOING[r.phase] then r else nil
end

-- Whether the active move may still change Simul's path keys
-- (lib/move_keys.luau): until it ends, unless its folder did not move
-- (`refused`, as in a rollback). A record's `keys` says only that the
-- rekey ran, not that its write survived another process's write, so the
-- whole move counts.
function Move.rekey_pending()
	local r = Move.active_fence()
	return r ~= nil and not (r.disk and r.disk.outcome == "refused")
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
