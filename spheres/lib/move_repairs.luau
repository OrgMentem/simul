-- Run a selected native repair by execution id, independent of the foreground
-- move. The request is the restart record. The CLI journal is the effect proof.
local Repair = {}
local Requests = require("./move_requests")

local function failure(disk, change)
	for _, row in disk.failed or {} do if row.id == change then return row.why end end
end

local function calls(disk, change)
	local release = change:match("^release:(.+)$")
	local count = 0
	for _, call in disk.provider_calls or {} do
		if release and call.phase == "release" and call.provider == release then count += 1
		elseif not release and call.phase == "apply" and change:sub(1, #call.provider + 10) == "provider:" .. call.provider .. ":" then
			for _, file in call.files or {} do if change == "provider:" .. call.provider .. ":" .. file then count += 1; break end end
		end
	end
	return count
end

function Repair.step(c, req)
	local api, old = c.api, c.lookup(req.id)
	local rollback, confirm = req.op == "rollback-retry", req.op == "recover-confirm"
	local function finish(why) Requests.update(api, req, if why then "rejected" else "done", why) end
	if req.state == "queued" then
		if not req.target and old and old.plan then req.target = { plan = old.plan.id, from = old.from, to = old.to, project = old.project } end
		if rollback and not (req.target and req.target.rollback) then
			local review = c.review()
			if not (review and review.generation == req.generation and old and old.disk and old.disk.rollback) then
				return finish("The rollback check changed. Open Recover again.")
			end
			req.target.rollback = old.disk.rollback
		end
		if confirm and (not req.digest or not req.target or req.target.confirmation ~= req.digest) then return finish("Open Recover to check the session folders again.") end
		Requests.update(api, req, "running")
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
	local function restore(r, confirmation)
		c.job("recover", function(result, why)
			if result and result.busy then return end
			if not result then return finish(why or "Could not read the recovery result.") end
			if not matches(result) then return finish("The recovery result belongs to a different move.") end
			if confirm then return settle(result, result.resume, if result.outcome == "unknown" then (result.recovery and result.recovery.reason) or "The session folders still need review." else nil) end
			if rollback then
				local path, conflict = c.conflict(result)
				return settle(result, result.resume, if path then conflict or "The link still needs repair." else nil)
			end
			if c.needs_recovery(result) then return end
			settle(result, result.resume, failure(result, req.change) or (if table.find(result.done or {}, req.change) then nil else "The journal does not confirm the repair."))
		end, r, confirmation)
	end
	c.job("status", function(status, why)
		if not status then return finish(why or "Could not read the move journal.") end
		if status.live then return end -- A live owner can finish. Its presence is never a receipt.
		local disk = status.journal
		if not matches(disk) then return finish(if disk then "The move journal no longer matches this request." else "Could not find this move journal.") end
		local r = old or { id = req.id, plan = { id = disk.id, from = disk.from, to = disk.to }, from = disk.from, to = disk.to }
		if rollback then
			local conflict = c.conflict(disk)
			if not conflict and disk.outcome == "refused" and (not disk.kit_bridge or disk.kit_bridge.done) then return settle(disk, status.resume) end
			if conflict ~= req.target.rollback.path then return finish("The rollback link changed. Open Recover again.") end
			return restore(r)
		elseif confirm then
			if disk.outcome == "success" or disk.outcome == "refused" then return settle(disk, status.resume) end
			if disk.outcome ~= "unknown" then return finish("The move no longer needs this confirmation.") end
			return restore(r, req.digest)
		end
		local change = req.change
		if type(change) ~= "string" or not c.retryable(disk.outcome, change) then return finish("This action cannot retry the folder move.") end
		if table.find(disk.done or {}, change) then return settle(disk, status.resume) end
		if req.attempt and c.needs_recovery(disk, true, status.resume) then return restore(r) end
		local problem = failure(disk, change)
		local known = problem or (change:match("^release:") and table.find(disk.steps or {}, change))
		if not known then return finish("The journal does not list this repair.") end
		local sequence = calls(disk, change)
		if req.attempt and sequence > req.attempt.calls then return settle(disk, status.resume, problem or "The provider did not release its hold.") end
		if req.attempt and not c.ready(req.token) then return end
		req.attempt = { calls = sequence }
		Requests.update(api, req, "running")
		c.job("retry", function(result, err)
			if result and (result.busy or (result.outcome == "pending" and result.refused == "moves_locked")) then return end
			if not result then return finish(err or "Could not read the repair result. Check the move journal.") end
			if not matches(result) then return finish("The repair result belongs to a different move.") end
			if c.needs_recovery(result) then return end
			if table.find(result.done or {}, change) then return settle(result, result.resume) end
			settle(result, result.resume, failure(result, change) or "The journal does not confirm the repair.")
		end, r, change)
	end, req)
end

return Repair
