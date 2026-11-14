--!nonstrict
-- Contract 2b9e8c9 through production functions. No prototype writer or UI.
local J = require("../lib/ojson")
local Areas = require("../lib/areas")
local Fixtures = require("./fixtures/agent-areas/fixtures")
local count = 0
local function check(name, ok)
	assert(ok, name)
	count += 1
	print("ok   " .. name)
end
local function text(raw)
	return if raw == nil or raw == J.null then nil else J.encode(raw)
end
local function names(list)
	return if list == nil then "all" else table.concat(list, "\0")
end
for _, file in { "focus", "focus-modes", "focus-looks" } do
	local doc = J.decode(Fixtures[file])
	local reg = Areas.read(J.encode(J.get(doc, "areas_file")))
	for _, case in J.get(doc, "resolve").items do
		local want = J.get(case, "expect")
		check(file .. " resolve: " .. J.get(case, "name"), names(Areas.focus(text(J.get(case, "file")), reg).view) == names(if J.is_arr(want) then want.items else nil))
	end
end
for _, case in J.get(J.decode(Fixtures["focus-modes"]), "known").items do
	check("known: " .. J.get(case, "name"), names(Areas.known(text(J.get(case, "file")))) == names(J.get(case, "expect").items))
end
for _, case in J.get(J.decode(Fixtures["focus-looks"]), "looks").items do
	local got = Areas.looks(text(J.get(case, "file")))
	local want = J.get(case, "expect")
	local n = 0
	for name, look in got do
		n += 1
		local expected = J.get(want, name)
		assert(J.is_obj(expected) and look.symbol == J.get(expected, "symbol") and look.tint == J.get(expected, "tint"), J.get(case, "name"))
	end
	check("looks: " .. J.get(case, "name"), n == #want.keys)
end
local projects_folder = J.decode(Fixtures["projects-folder"])
for _, case in J.get(projects_folder, "cases").items do
	local tree = J.obj()
	J.set(tree, "version", J.num(1))
	J.set(tree, "areas", J.arr({ J.get(case, "area") }))
	local reg = Areas.read(J.encode(tree))
	local want = J.get(J.get(case, "expect"), "projects_folder")
	check("projects folder: " .. J.get(case, "name"), Areas.projects_folder(reg.areas[1], J.get(projects_folder, "home")) == (if want == J.null then nil else want))
end
-- The five matching cases exercise the resolved view and which areas.
-- This brief does not add a filter; matching here is the contract's set rule.
local doc = J.decode(Fixtures.focus)
local reg = Areas.read(J.encode(J.get(doc, "areas_file")))
for _, case in J.get(doc, "matches").items do
	local file = J.obj()
	J.set(file, "version", J.num(1))
	J.set(file, "areas", J.get(case, "view"))
	local view = Areas.focus(J.encode(file), reg).view
	local matched = view == nil
	for _, name in J.get(case, "areas").items do
		if view ~= nil and table.find(view, name) then matched = true end
	end
	check("match: " .. J.get(case, "name"), matched == J.get(case, "expect"))
end
check("invalid JSON means everything", Areas.focus("{", reg).view == nil)
check("invalid JSON has no known modes or looks", #Areas.known("{") == 0 and next(Areas.looks("{")) == nil)
print("focus contract: " .. count .. " cases (69 fixture cases + 2 malformed JSON checks)")
