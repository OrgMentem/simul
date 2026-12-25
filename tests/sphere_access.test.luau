--!strict
local Access = require("../lib/sphere_access")
local J = require("../lib/ojson")
local Spheres = require("../lib/spheres")
local F = require("./fixtures/spheres/fixtures")
local T = require("./helpers/check")

local fixture = J.decode(F.access)
local home = J.get(fixture, "home")
for _, case in J.get(fixture, "cases").items do
	local projects = {}
	for _, project in J.get(case, "projects").items do
		local key = J.get(project, "key")
		local root = J.get(project, "root") or key
		local anchors = if root == key then { root } else { root, key }
		local remotes = J.get(project, "remotes")
		table.insert(projects, {
			id = root, root = Spheres.norm(root, home) :: string, key = key,
			primary = if root == key then nil else Spheres.norm(key, home),
			incomplete = J.get(project, "incomplete"),
			identity_incomplete = J.get(project, "identity_incomplete"),
			facts = { anchors = anchors, project_keys = anchors, remotes = if remotes then remotes.items else nil },
		})
	end
	local before = Spheres.read(J.encode(J.get(case, "before")), home)
	local after = Spheres.read(J.encode(J.get(case, "after")), home)
	local result = Access.opened(before, after, projects, home, J.get(case, "policy_paths_unknown"))
	local got = {}
	for _, list in result.lists do
		for _, item in list.items do
			local row = { list.list, item.text, if item.uncertain then "uncertain" else "opened" }
			for _, key in item.keys do table.insert(row, key) end
			table.insert(got, J.arr(row))
		end
	end
	local name = J.get(case, "name")
	local want = J.get(case, "expect")
	local actual = J.arr(got)
	T.check(name, J.equal(actual, want), J.encode(actual))
	local unknown = J.get(case, "unknown") or J.arr()
	local unknown_actual = {}
	for _, checkout in result.unknown do
		local entry = J.obj()
		J.set(entry, "root", checkout.root)
		local lists = {}
		for _, list in checkout.lists do
			local value = J.obj()
			J.set(value, "list", list.list)
			J.set(value, "patterns", J.arr(list.patterns))
			table.insert(lists, value)
		end
		J.set(entry, "lists", J.arr(lists))
		table.insert(unknown_actual, entry)
	end
	T.check(name .. ": unknown checkouts and patterns", J.equal(J.arr(unknown_actual), unknown), J.encode(J.arr(unknown_actual)))
	local status = if #want.items > 0 then "opened" else "safe"
	for _, row in want.items do
		if row.items[3] == "uncertain" then status = "uncertain"; break end
	end
	if #unknown.items > 0 then status = "uncertain" end
	T.check(name .. ": " .. status, result.status == status, result.status)
end

-- A project entry denies in its folder, without a sphere. An edit that takes that deny away asks.
local function entry(items: string)
	return Spheres.read([[{"version":2,"spheres":[{"name":"w","projects_folder":"/work"}],
		"lists":{"L":{"items":]] .. items .. [[}},"projects":{"/link/p":{"deny":["L"]}}}]], home)
end
local function resolved(reg)
	return Spheres.canonical(reg, function(path) return (string.gsub(path, "^/link", "/work")) end)
end
local function opened(known: boolean): string
	local anchors = { "/work/p/sub" }
	local project = { id = "p", root = "/work/p/sub", key = "p", incomplete = not known, identity_incomplete = not known,
		facts = { anchors = anchors, project_keys = anchors } }
	local result = Access.opened(resolved(entry('["tool:bash"]')), resolved(entry("[]")), { project }, home)
	local list = result.lists[1]
	local unknown = result.unknown[1]
	return result.status .. " " .. (if list then list.list .. " " .. list.items[1].text
		elseif unknown then unknown.lists[1].list .. " " .. unknown.lists[1].patterns[1] else "")
end
T.check("a project entry's deny that an edit takes away is asked about", opened(true) == "opened L tool:bash", opened(true))
T.check("so it is for a checkout whose facts are unknown", opened(false) == "uncertain L tool:bash", opened(false))

T.done()
