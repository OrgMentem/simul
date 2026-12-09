-- Run a selected native repair by execution id, independent of the foreground
-- move. The request is the restart record. The CLI journal is the effect proof.
local Repair = {}
local Requests = require("./move_requests")
local Kv = require("./kv")

local function failure(disk, change)
	for _, row in disk.failed or {} do if row.id == change then return row.why end end
end

local function selected_call(disk, req)
	local n = 0
	for _, call in disk.provider_calls or {} do
		local match = call.phase == "release" and req.change == "release:" .. call.provider
		if call.phase == "apply" then
			for _, file in call.files or {} do if req.change == "provider:" .. call.provider .. ":" .. file then match = true; break end end
		end
		if match then
			n += 1
			if call.request == req.token or (req.attempt and req.attempt.calls and n > req.attempt.calls) then return call end
		end
	end
end

function Repair.step(c, req)
	local api, old = c.api, c.lookup(req.id)
	local rollback, confirm = req.op == "rollback-retry", req.op == "recover-confirm"
	local function finish(why) Requests.update(api, req, if why then "rejected" else "done", why) end
	if req.op == "retry" and not req.revision and req.generation and ((old and not Requests.matches(old, req)) or (not old and not req.target)) then
		return finish("The move changed. Open it again.")
	end
	if req.state == "queued" then
		if not req.target and old and old.plan then req.target = { plan = old.plan.id, from = old.from, to = old.to, project = old.project } end
		if rollback and not (req.target and req.target.rollback) then
			local review = c.review()
			if not (Requests.matches(review, req) and old and old.disk and old.disk.rollback) then
				return finish("The rollback check changed. Open Recover again.")
			end
			req.target.rollback = old.disk.rollback
		end
		if confirm and (not req.digest or not req.target or req.target.confirmation ~= req.digest) then return finish("Open Recover to check the session folders again.") end
		if not req.revision then Requests.update(api, req, "running") end
	end
	local function matches(disk)
		local wanted = req.target
		return disk and disk.exec_id == req.id and disk.id and (not wanted or
			(wanted.plan == disk.id and wanted.from == disk.from and wanted.to == disk.to))
	end
	local function settle(disk, resume, why)
		if not matches(disk) then return finish("The move journal no longer matches this request.") end
		-- Publish the result before the terminal receipt. Replaying this projection is harmless.
		c.merge(req, disk, resume)
		finish(why)
	end
	local read
	local function advance(status, disk, dispatch, parked)
		if parked and (not parked.plan or parked.plan.id ~= disk.id or parked.from ~= disk.from or parked.to ~= disk.to) then
			return finish("The move journal no longer matches this request.")
		end
		local method, argument, maintenance = "recover", nil, false
		if rollback then
			local conflict = c.conflict(disk)
			if not conflict and disk.outcome == "refused" and (not disk.kit_bridge or disk.kit_bridge.done) then return settle(disk, status.resume) end
			if conflict ~= req.target.rollback.path then return finish("The rollback link changed. Open Recover again.") end
		elseif confirm then
			if disk.outcome == "success" or disk.outcome == "refused" then return settle(disk, status.resume) end
			if disk.outcome ~= "unknown" then return finish("The move no longer needs this confirmation.") end
			argument = req.digest
		else
			local change = req.change
			if type(change) ~= "string" or not c.retryable(disk.outcome, change) then return finish("This action cannot retry the folder move.") end
			if table.find(disk.done or {}, change) then return settle(disk, status.resume) end
			maintenance = req.attempt and c.needs_recovery(disk, true, status.resume)
			if not maintenance then
				local problem = failure(disk, change)
				local attempt = req.attempt
				if attempt and attempt.legacy and (attempt.returned or not Kv.equal(attempt.previous_launch, status.launch)) then
					-- An older CLI did not tag its launch with this request. Do
					-- not run a potentially finished repair again under a new token.
					return settle(disk, status.resume, problem or "Check the move before you retry.")
				end
				if not problem and not (change:match("^release:") and table.find(disk.steps or {}, change)) then return finish("The journal does not list this repair.") end
				local call = selected_call(disk, req)
				if call and (call.result or disk.outcome == "unknown") then
					return settle(disk, status.resume, (call.result and call.result.why) or problem or "The provider has no confirmed release.")
				end
				method, argument = "retry", change
			end
		end
		if not dispatch or (req.attempt and not maintenance and not c.ready(req.token)) then return end
		if not req.attempt or (req.attempt.legacy and not maintenance) then
			req.attempt = {}
			Requests.update(api, req, "running")
		end
		local saved = parked or old
		local r = if saved then Kv.shallow(saved) else { id = req.id, plan = { id = disk.id }, from = disk.from, to = disk.to }
		if not maintenance then r.request_token = req.token end
		-- Never settle from the worker reply. It is only a signal to read the journal.
		c.job(method, function() read(false) end, r, argument)
	end
	read = function(dispatch)
		c.job("status", function(status)
			if not status or status.live then return end
			local disk = status.journal
			if not matches(disk) then return finish(if disk then "The move journal no longer matches this request." else "Could not find this move journal.") end
			local receipt = disk.repairs and disk.repairs[req.token]
			if receipt then
				if receipt.op ~= req.op or receipt.change ~= req.change or (confirm and receipt.confirmation ~= req.digest) then
					return finish("The repair receipt belongs to a different request.")
				end
				if receipt.recovery and disk.outcome == "unknown" then disk.recovery = receipt.recovery end
				return settle(disk, status.resume, receipt.why)
			end
			if req.revision then
				-- A receipt can settle an earlier dispatch. Without one the
				-- original native revision still controls what this tap can do.
				if dispatch then c.verify_parked(req, finish, function(parked) advance(status, disk, true, parked) end) end
			else advance(status, disk, dispatch) end
		end, req)
	end
	read(true)
end

return Repair
