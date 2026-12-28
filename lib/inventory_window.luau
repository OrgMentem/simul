--!nonstrict
-- Supplement daemon evidence while a desktop window is attached. The host
-- accepts these rows only for IDs present in its own native pane set.
local Kv = require("./kv")
local Window = { REQUEST = "inventory_window_request_v1", PREFIX = "inventory_window_v1:" }
local TTL = 25000

local function facts(cx)
	local hosts, managed = {}, {}
	for _, host in cx.hosts:list() do
		if host.kind == "local" then
			for _, id in host.panes do hosts[id] = true end
		end
	end
	for _, session in cx.sessions:list() do managed[session.id] = session.name end
	local sessions, tabs, agent = {}, {}, {}
	for _, session in cx.session:sessions() do sessions[session.id] = managed[session.id] or session.name end
	for _, tab in cx.session:tabs() do tabs[tab.id] = sessions[tab.session] end
	for _, a in cx.agents:list() do agent[a.pane] = a.state end
	local rows = {}
	for _, p in cx.session:panes() do
		if not hosts[p.pane] or (p.kind ~= "agent" and p.kind ~= "terminal") then continue end
		local name = tabs[p.tab]
		table.insert(rows, { pane = p.pane, cwd = p.cwd, kind = p.kind,
			parked = p.parked, session = if name ~= "Default" then name else nil,
			state = agent[p.pane] or (if p.exited then "exited" elseif p.busy then "working" else "idle") })
	end
	return rows
end

function Window.install(api)
	if api.runtime.os == "ios" then return end
	-- The request stamp is the host's tern.now(); this app's clock starts at
	-- another time, so a request's age is measured here from when this window
	-- first saw its stamp.
	local published, seen, seen_at
	local function tick(cx)
		api.timer(2000, tick)
		pcall(Kv.check, api)
		if not cx then return end
		local ok, at = pcall(api.kv.get, Window.REQUEST)
		if not ok or type(at) ~= "number" or at == published then return end
		if at ~= seen then seen, seen_at = at, api.now() end
		if api.now() - seen_at > TTL then return end
		local read, rows = pcall(facts, cx)
		if read then
			Kv.shared(api, Window.PREFIX .. cx:window_key(), { at = at, rows = rows })
			published = at
		end
	end
	api.timer(150, tick)
end

function Window.merge(api, panes, max_window)
	if #panes == 0 then return end
	local indexed = {}
	for _, p in panes do indexed[p.pane] = p end
	local now = api.now()
	for i = 1, max_window do
		local key = if i == 1 then "" else tostring(i)
		local ok, packet = pcall(api.kv.get, Window.PREFIX .. key)
		-- A stamp ahead of this host's clock can survive a daemon restart.
		if not ok or type(packet) ~= "table" or type(packet.at) ~= "number" or packet.at > now
			or now - packet.at > TTL or type(packet.rows) ~= "table" then continue end
		for _, row in packet.rows do
			if type(row) ~= "table" then continue end
			local p = indexed[row.pane]
			if p then
				p.window, p.kind, p.parked, p.session, p.state = key, row.kind, row.parked, row.session, row.state
				if row.cwd and row.cwd ~= "" then p.cwd = row.cwd end
			end
		end
	end
end

return Window
