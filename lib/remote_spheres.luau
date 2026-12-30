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
	local view = Store.view(Store.io(), {}, home)
	local snapshot = Membership.of(rows, nil, nil, view, home)
	-- A pending policy or link can affect the whole answer. Mount reads
	-- identify individual folders. Keep the batch flag for older windows.
	local shared = view.link_pending == true or Membership.waiting()
	local pending_folders: { boolean }? = if not shared and snapshot.uncertain ~= nil then {} else nil
	-- This also starts the look at the links that `paths` names.
	Membership.folders(snapshot, {}, {}, function(): string? return nil end)
	local spheres: { any } = {}
	for i, row in rows do
		spheres[i] = tern.json.array(table.clone(snapshot.spheres[row.pane] or {}))
		if pending_folders ~= nil then pending_folders[i] = snapshot.uncertain[row.pane] == true end
	end
	return { v = Remote.VERSION, pending = shared or pending_folders ~= nil, spheres = tern.json.array(spheres),
		pending_folders = if pending_folders ~= nil then tern.json.array(pending_folders) else nil }
end

-- The window's side ---------------------------------------------------------------------

-- `after`: the last known path refreshed, independent of newly seen paths.
-- `answers`: whether its last request got an answer.
type Host = { id: any?, due: number, busy_until: number, generation: number, after: string?, answers: boolean, folders: { [string]: { string } } }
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
		if answer.pending == true and not (type(answer.pending_folders) == "table" and answer.pending_folders[i] == false) then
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
				host = { due = 0, busy_until = 0, generation = 0, answers = false, folders = {} }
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
		if host.id ~= id then host.id, host.due, host.busy_until, host.after, host.answers = id, 0, 0, nil, false end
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
		local asked = cwds
		local after: string? = nil
		local more = false
		if #cwds > Remote.FOLDERS then
			-- Split a full request between first looks and refreshes. Either
			-- side may use space the other does not need. A path cursor
			-- survives insertions and removals ahead of it in the sorted list.
			local first = new + 1
			local cursor = host.after
			if cursor ~= nil then
				while first <= #cwds and cwds[first] <= cursor do first += 1 end
				if first > #cwds then first = new + 1 end
			end
			local reserve = math.min(new, math.floor(Remote.FOLDERS / 2))
			local last = math.min(#cwds, first + Remote.FOLDERS - reserve - 1)
			local fresh = math.min(new, Remote.FOLDERS - (last - first + 1))
			asked = table.move(cwds, 1, fresh, 1, {})
			table.move(cwds, first, last, fresh + 1, asked)
			if last < #cwds then after = cwds[last] end
			more = fresh < new or after ~= nil
		end
		local function done(ok: boolean, pending: boolean?)
			host.busy_until, host.answers = 0, ok
			if ok then host.after = after end
			host.due = api.now() + (if not ok then Remote.MISSING_MS elseif pending or more then Remote.PENDING_MS else Remote.EVERY_MS)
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
