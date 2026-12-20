-- Only Simul sends these messages. Standalone Spheres has its own kv host.
local Messages = {}
local PANES, PROBES = "simul-move-panes", "simul-project-probes"
local operations = { discover = true, checkpoint = true, retire = true, ["retry-resume"] = true,
	["verified-stop"] = true, ["claim-resume"] = true, ["verified-resume"] = true }

-- Tern routes to one host VM, not necessarily the lease holder. A secondary
-- must redirect the window to kv immediately: no other VM hears this call.
-- Reuse the exact request on kv: a late disk write still faces the same
-- checkpoint revision or pane proof and cannot mint a second launch token.
local function fallback(err)
	return err == "send timed out" or err:find("predates plugin messages", 1, true)
		or err:find("has no `message` handler", 1, true) or err:find("no `message` hook", 1, true)
end

local function send(cx, data, timeout, done)
	-- nil means the currently selected host, which may have changed while
	-- the move ran. The journal, project folders and old kv are always local.
	local available, method = pcall(function() return cx.hosts and cx.hosts.send end)
	if not available or not method then return done(nil, nil, cx) end
	local ok, call = pcall(method, cx.hosts, "local", data, { timeout_ms = timeout })
	if not ok then
		if fallback(tostring(call)) then return done(nil, nil, cx) end
		return done(nil, tostring(call), cx)
	end
	call:next(function(reply, err, fresh)
		if (err and fallback(err)) or (type(reply) == "table" and reply.via_kv) then
			return done(nil, nil, fresh)
		end
		if err then return done(nil, err, fresh) end
		if type(reply) ~= "table" then return done(nil, "Simul cannot read the host reply", fresh) end
		done(reply, nil, fresh)
	end)
end

function Messages.panes(cx, request, done)
	-- The child has 5 s. Leave the other half of the 12 s window for kv.
	send(cx, { kind = PANES, request = request }, 6000, done)
end

function Messages.probes(cx, cwds, done)
	send(cx, { kind = PROBES, cwds = cwds }, 1000, done)
end

function Messages.install(api, primary, host, page)
	local function enqueue(cwds)
		if not primary.owns() or not host.loaded or not host.pane_store_loaded then return false end
		-- A fenced destination must survive until the move releases it. Leave
		-- the whole batch on kv rather than accepting a partial request.
		if #cwds + #host.probes > host.QUEUE_MAX then return false end
		for _, cwd in cwds do
			if type(cwd) ~= "string" or cwd:sub(1, 1) ~= "/" or host.Move.fenced(cwd) then return false end
		end
		for _, cwd in cwds do
			if not table.find(host.probes, cwd) then table.insert(host.probes, cwd) end
		end
		return true
	end
	local function receive(ev)
		local data = ev.data
		if type(data) ~= "table" then return nil end
		if data.kind == PROBES and type(data.cwds) == "table" then
			return if enqueue(data.cwds) then { ok = true } else { via_kv = true }
		end
		local req = data.request
		if data.kind ~= PANES or type(req) ~= "table" or type(req.token) ~= "string" or not operations[req.op] then return nil end
		-- Do not bypass startup discovery, or race another pane-store child.
		if not primary.owns() or not host.pane_store_loaded or host.pane_store_busy then return { via_kv = true } end
		host.run_pane_store(req, function(reply)
			if not reply or not primary.owns() then reply = { via_kv = true } end
			local ok, why = pcall(function() ev:reply(reply) end)
			if not ok then api.log.warn("simul move: cannot answer the window", tostring(why)) end
		end)
		return nil
	end
	-- Older hosts reject the event name. Blocks in this VM can use the same
	-- queue directly; only window halves have cx.hosts:send.
	if pcall(api.on, "message", receive) then page.enqueue = enqueue end
end

return Messages
