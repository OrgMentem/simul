-- A message wakes the local host; it never carries work or a launch permit.
-- The window has already written the request. Both halves keep polling kv on
-- older Tern, after a reload, or when the call reaches a secondary host VM.
local Messages = {}
local PANES, PROBES = "simul-move-panes", "simul-project-probes"

local function wake(cx, data)
	-- Do not await the acknowledgement. The normal kv poll owns the deadline.
	-- nil would follow the selected host, not necessarily this Mac's journal.
	pcall(function() cx.hosts:send("local", data, { timeout_ms = 1000 }) end)
end

function Messages.panes(cx, token)
	wake(cx, { kind = PANES, token = token })
end

function Messages.probes(cx)
	wake(cx, { kind = PROBES })
end

function Messages.install(api, primary, host, page)
	local function probe()
		-- Leave the request in kv until we can start it, not in a VM-local
		-- queue that disappears on reload. Never hurry a worktree removal.
		if not primary.owns() or not host.loaded or not host.pane_store_loaded or host.busy
			or #host.probes > 0 or #host.removals > 0 then return false end
		host.take(true)
		-- Match the regular poll's recovery if a probe fails before it can
		-- install its completion callback.
		local ok, err = pcall(host.pump)
		if not ok then
			host.busy = false
			api.log.warn("simul host: cannot run the probes", tostring(err))
		end
		return ok
	end
	local function receive(ev)
		local data = ev.data
		if type(data) ~= "table" then return nil end
		if data.kind == PROBES then return if probe() then { ok = true } else { via_kv = true } end
		if data.kind ~= PANES or type(data.token) ~= "string" then return nil end
		if primary.owns() and host.pane_store(data.token) then return { ok = true } end
		return { via_kv = true }
	end
	-- Blocks already run in the host VM. Wake it after the block hook exits.
	if pcall(api.on, "message", receive) then
		page.wake_probes = function() api.timer(0, probe) end
	end
end

return Messages
