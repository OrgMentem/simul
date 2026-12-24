--!strict
local Kv = require("./kv")
local Signals = require("./sphere_signals")
local Spheres = require("./spheres")

local Suggest = {}
local DISMISSED = "sphere_dismissed_v1"
local test_api: any = nil

export type Suggestion = { id: string, add: Spheres.AutoAdd, sphere: string?, name: string?, keys: { string } }
type Dismissed = { [string]: boolean }
type Mark = { keys: { string }, common: { string } }

local function of(raw: any): Dismissed
	local out: Dismissed = {}
	if type(raw) == "table" then
		for id, on in raw do
			if type(id) == "string" and on == true then out[id] = true end
		end
	end
	return out
end

local function read(api: any): Dismissed
	return of(api.kv.get(DISMISSED))
end

function Suggest.use(api: any)
	test_api = api
end

function Suggest.dismissed(): Dismissed
	local api = test_api or tern
	if api == nil then return {} end
	local ok, value = pcall(read, api)
	return if ok then value else {}
end

-- Return the previous state for Undo. A changed state does not pass its guard.
function Suggest.dismiss(id: string, on: boolean, expected: boolean?): (boolean?, string?)
	local api = test_api or tern
	if api == nil then return nil, "Cannot save suggestions" end
	local ok, raw = Kv.fresh(api, DISMISSED)
	if not ok then return nil, "Cannot read dismissed suggestions" end
	local current = of(raw)
	local before = current[id] == true
	if expected ~= nil and before ~= expected then return nil, "The dismissal changed" end
	if before == on then return before, nil end
	current[id] = if on then true else nil
	if not pcall(Kv.shared, api, DISMISSED, if next(current) then current else nil) then
		return nil, "Cannot save dismissed suggestions"
	end
	return before, nil
end

local function has(sphere: Spheres.Sphere, kind: string, value: string): boolean
	for _, add in sphere.auto_adds do
		if add.kind == kind and add.value == value then return true end
	end
	return false
end

function Suggest.list(projects: { Signals.Project }, reg: Spheres.SpheresFile, of: (string) -> Signals.Signals?,
	dismissed: Dismissed): { Suggestion }
	local orgs: { [string]: { string } } = {}
	local marks: { [string]: Mark } = {}
	local seen: { [string]: Signals.Project } = {}
	local ids: { [string]: boolean } = {}
	local unknown_members = false
	for _, project in projects do
		if seen[project.root] ~= nil or ids[project.id] then continue end
		seen[project.root], ids[project.id] = project, true
		local which = project.which
		if which == nil then unknown_members = true; continue end
		if which.other_by_hand or which.display ~= nil then continue end
		local sig = of(project.root)
		if sig == nil then continue end
		local key = project.id
		for _, org in sig.orgs do
			local keys = orgs[org]
			if keys == nil then keys = {}; orgs[org] = keys end
			table.insert(keys, key)
		end
		for _, marker in sig.markers do
			local mark = marks[marker]
			if mark == nil then
				marks[marker] = { keys = { key }, common = table.clone(sig.orgs) }
			else
				table.insert(mark.keys, key)
				for i = #mark.common, 1, -1 do
					if not table.find(sig.orgs, mark.common[i]) then table.remove(mark.common, i) end
				end
			end
		end
	end

	-- An org can have a home only once every display member's remotes are known.
	local homes: { [string]: Spheres.Sphere | false } = {}
	if not unknown_members and next(orgs) ~= nil then
		local spheres: { [string]: Spheres.Sphere } = {}
		for _, sphere in reg.spheres do spheres[sphere.name] = sphere end
		for _, project in seen do
			local which = project.which
			local name = if which then which.display else nil
			if name == nil then continue end
			local sig, sphere = of(project.root), spheres[name]
			if sig == nil or sphere == nil then unknown_members = true; break end
			for _, org in sig.orgs do
				if orgs[org] == nil then continue end
				local home = homes[org]
				homes[org] = if home == nil or home == sphere then sphere else false
			end
		end
	end

	local out: { Suggestion } = {}
	local function offer(sphere: Spheres.Sphere?, name: string?, kind: string, value: string, keys: { string })
		local id = (if sphere then "to:" .. sphere.name else "new:" .. (name :: string)) .. ":" .. kind .. ":" .. value
		if dismissed[id] or (sphere ~= nil and has(sphere, kind, value)) then return end
		table.sort(keys)
		table.insert(out, { id = id, add = { kind = kind, value = value }, sphere = if sphere then sphere.name else nil, name = name, keys = keys })
	end
	if not unknown_members then
		for org, keys in orgs do
			local home = homes[org]
			if home then offer(home, nil, "remote", org, keys) end
		end
	end
	for marker, mark in marks do
		if #mark.keys < 2 or (unknown_members and #mark.common > 0) then continue end
		local near: Spheres.Sphere? = nil
		for _, org in mark.common do
			local home = homes[org]
			if not home then continue end
			if near ~= nil and near ~= home then near = nil; break end
			near = home
		end
		local name = if near then nil else Spheres.name_for(string.match(marker, "^kata:(.+)$") or marker)
		offer(near, name, "marker", marker, mark.keys)
	end
	table.sort(out, function(a: Suggestion, b: Suggestion) return a.id < b.id end)
	return out
end

return Suggest
