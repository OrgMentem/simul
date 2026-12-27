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
local function entry(folder: string, items: string)
	return Spheres.read([[{"version":2,"spheres":[{"name":"w","projects_folder":"/work"}],
		"lists":{"L":{"items":]] .. items .. [[}},"projects":{"]] .. folder .. [[":{"deny":["L"]}}}]], home)
end
local function resolved(reg)
	return Spheres.canonical(reg, function(path) return (string.gsub(path, "^/link", "/work")) end)
end
local function opened(folder: string, projects)
	return Access.opened(resolved(entry(folder, '["tool:bash"]')), resolved(entry(folder, "[]")), projects, home)
end
local function known(root: string, facts: boolean)
	local anchors = { root }
	return { id = "p", root = root, key = "p", incomplete = not facts, identity_incomplete = not facts,
		facts = { anchors = anchors, project_keys = anchors } }
end
local function asked(folder: string, projects): string
	local result = opened(folder, projects)
	local list = result.lists[1]
	return result.status .. if list then " " .. list.list .. " " .. list.items[1].text .. " " .. table.concat(list.items[1].keys, " ") else ""
end
for _, case in {
	{ "the project that the entry names", "/link/p", { known("/work/p", true) }, "opened L tool:bash /work/p" },
	{ "a folder below a project", "/link/p/secret", { known("/work/p", true) }, "opened L tool:bash /work/p/secret" },
	{ "a folder with no known project", "/elsewhere", {}, "opened L tool:bash /elsewhere" },
} do
	local got = asked(case[2], case[3])
	T.check("an edit that takes away an entry's deny asks: " .. case[1], got == case[4], got)
end
local unknown = opened("/link/p", { known("/work/p", false) })
T.check("so it does for a checkout whose facts are unknown", unknown.status == "uncertain"
	and unknown.unknown[1] ~= nil and unknown.unknown[1].lists[1].patterns[1] == "tool:bash", unknown.status)

do
	local before = Spheres.read([[{"version":2,"spheres":[{"name":"w","projects_folder":"/work","deny":["L"]}],
		"lists":{"L":{"items":["tool:bash"]}},"projects":{"/work/app":{"bundles":["~/kit"]}}}]], home)
	local after = Spheres.read([[{"version":2,"spheres":[]}]], home)
	T.check("a bundle alone does not supply a project deny to check", Access.opened(before, after, {}, home).status == "safe")
	T.check("a known project with a bundle still checks the sphere's deny",
		Access.opened(before, after, { known("/work/app", true) }, home).status == "opened")
end

T.done()
