--!strict
-- The spheres of folders on another host (omp/FEED.md §10.2). Only that host
-- can say them: its spheres file, folders, links and Git remotes are there.
-- `answer` runs in its host half (lib/remote_service.luau); `step` and `names`
-- in a window here, beside lib/remote_window.luau's feeds but on a slow clock
-- of its own: a folder's sphere seldom changes.
local Remote = {
	VERSION = 1,
	-- Folders in one request, and the longest path in it.
	FOLDERS = 256,
	PATH_BYTES = 4096,
	SEND_MS = 5000,
	EVERY_MS = 15000,
	-- The host still follows its links: ask again soon.
	PENDING_MS = 2000,
	-- A host without this part of Simul, or with an older one.
	MISSING_MS = 60000,
}

local function folder_ok(path: any): boolean
	return type(path) == "string" and #path <= Remote.PATH_BYTES and string.sub(path, 1, 1) == "/" and string.find(path, "%c") == nil
end

-- The host's side -----------------------------------------------------------------------

-- The spheres of each asked folder, the display sphere first, in the order
-- asked. A folder in no sphere has an empty list. `pending`: the spheres file
-- or a link is not read yet, so a later answer can differ.
function Remote.answer(folders: any): any
	local Membership = require("./membership")
	local Store = require("./spheres_file")
	local home = Store.home(tern.getenv)
	local rows: { any } = {}
	for i, path in if type(folders) == "table" then folders else {} do
		if #rows >= Remote.FOLDERS then break end
		table.insert(rows, { pane = i, cwd = if folder_ok(path) then path else "" })
	end
	local io = Store.io()
	local view = Store.view(io, {}, home)
	local misses = io.facts_fs.misses
	local snapshot = Membership.of(rows, nil, nil, view, home)
	local pending = view.link_pending == true or Membership.waiting() or io.facts_fs.misses ~= misses
	-- This also starts the look at the links that `paths` names.
	Membership.folders(snapshot, {}, {}, function(): string? return nil end)
	local spheres: { any } = {}
	for i, row in rows do spheres[i] = tern.json.array(table.clone(snapshot.spheres[row.pane] or {})) end
	return { v = Remote.VERSION, pending = pending, spheres = tern.json.array(spheres) }
end

-- The window's side ---------------------------------------------------------------------

-- `from`: how many folders the last requests of this round asked for already;
-- `answers`: whether its last request got an answer.
type Host = { id: any?, due: number, busy_until: number, generation: number, from: number, answers: boolean, folders: { [string]: { string } } }
-- Already asked, but no answer yet. Do not put it ahead of every new folder again.
local UNKNOWN: { string } = {}
local hosts: { [string]: Host } = {}
local shown: { [number]: Host } = {}

-- The spheres of an agent on another host by name, nil while they are unknown.
function Remote.names(pane: number, cwd: string?): { string }?
	local host = shown[pane]
	local names = if host ~= nil and cwd ~= nil then host.folders[cwd] else nil
	return if names ~= UNKNOWN then names else nil
end

local function take(host: Host, asked: { string }, answer: any): boolean
	if type(answer) ~= "table" or answer.v ~= Remote.VERSION or type(answer.spheres) ~= "table" then return false end
	for i, cwd in asked do
		local names: { string } = {}
		for _, name in if type(answer.spheres[i]) == "table" then answer.spheres[i] else {} do
			if type(name) == "string" and name ~= "" and #name <= 200 then table.insert(names, name) end
		end
		-- An unfinished answer never takes a sphere away.
		if answer.pending == true then
			local previous = host.folders[cwd]
			if #names == 0 then
				host.folders[cwd] = previous or UNKNOWN
				continue
			end
			for _, name in previous or UNKNOWN do
				if not table.find(names, name) then table.insert(names, name) end
			end
		end
		host.folders[cwd] = names
	end
	return true
end

-- Asks each connected host for the folders of the agents that this window
-- shows there. An answer stays while the host is away.
function Remote.step(api: any, cx: any, agents: { any })
	local rows = cx.hosts:list()
	local now = api.now()
	-- A pane number that two hosts list names no agent there.
	local owners: { [number]: number } = {}
	for _, row in rows do
		for _, pane in if type(row.panes) == "table" then row.panes else {} do owners[pane] = (owners[pane] or 0) + 1 end
	end
	local seen: { [string]: boolean } = {}
	local panes: { [number]: Host } = {}
	for _, row in rows do
		if row.kind ~= "remote" or type(row.panes) ~= "table" then continue end
		local here: { [number]: boolean } = {}
		for _, pane in row.panes do if owners[pane] == 1 then here[pane] = true end end
		local key = if type(row.address) == "string" and row.address ~= "" then row.address else tostring(row.name)
		local host = hosts[key]
		local cwds: { string } = {}
		local listed: { [string]: boolean } = {}
		local new = 0
		for _, agent in agents do
			if not here[agent.pane] or not folder_ok(agent.cwd) then continue end
			if host == nil then
				host = { due = 0, busy_until = 0, generation = 0, from = 0, answers = false, folders = {} }
				hosts[key] = host
			end
			panes[agent.pane] = host
			if not listed[agent.cwd] then
				listed[agent.cwd] = true
				table.insert(cwds, agent.cwd)
				if host.folders[agent.cwd] == nil then new += 1 end
			end
		end
		if host == nil or #cwds == 0 then continue end
		seen[key] = true
		for cwd in host.folders do if not listed[cwd] then host.folders[cwd] = nil end end
		local id = if row.state == "connected" then row.id else nil
		if host.id ~= id then host.id, host.due, host.busy_until, host.from, host.answers = id, 0, 0, 0, false end
		if id == nil or now < host.busy_until then continue end
		-- A folder that is new to a host that answers is asked for at once.
		if now < host.due and not (new > 0 and host.answers) then continue end
		host.busy_until = now + 2 * Remote.SEND_MS
		host.generation += 1
		local generation = host.generation
		-- New folders first; more than one request holds go in turns.
		table.sort(cwds, function(a: string, b: string): boolean
			local na, nb = host.folders[a] == nil, host.folders[b] == nil
			return if na ~= nb then na else a < b
		end)
		-- A batch of new folders changes the sort order. Never apply its
		-- offset to the next, alphabetically sorted refresh.
		local priority = new > 0 and #cwds > Remote.FOLDERS
		if new > 0 or host.from >= #cwds then host.from = 0 end
		local count = if priority then new else #cwds
		local asked = table.move(cwds, host.from + 1, math.min(count, host.from + Remote.FOLDERS), 1, {})
		local last = not priority and host.from + #asked >= #cwds
		local function done(ok: boolean, pending: boolean?)
			host.busy_until, host.answers = 0, ok
			host.from = if ok and not priority and not last then host.from + #asked else 0
			host.due = api.now() + (if not ok then Remote.MISSING_MS elseif pending or not last then Remote.PENDING_MS else Remote.EVERY_MS)
		end
		local sent = pcall(function()
			cx.hosts:send(id, { op = "remote_spheres", v = Remote.VERSION, folders = asked }, { timeout_ms = Remote.SEND_MS }):next(function(answer: any, err: any)
				if hosts[key] ~= host or host.id ~= id or host.generation ~= generation then return end
				local ok = err == nil and take(host, asked, answer)
				done(ok, ok and answer.pending == true)
			end)
		end)
		-- A host that cannot be called holds back no other one.
		if not sent then done(false) end
	end
	shown = panes
	for key in hosts do if not seen[key] then hosts[key] = nil end end
end

return Remote
