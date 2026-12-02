--!nonstrict
local J = require("../lib/ojson")
local Spheres = require("../lib/spheres")
local Focus = require("../lib/focus")
local Store = require("../lib/spheres_file")
local V = require("../lib/focus_view")
local C = require("../lib/contracts")
local Fixtures = require("./fixtures/spheres/fixtures")
local T = require("./helpers/check")
local check = T.check

local function text(raw)
	return if raw == J.null then nil elseif type(raw) == "string" then raw else J.encode(raw)
end

local function cases(file)
	return J.get(J.decode(Fixtures[file]), "cases").items
end

for _, reason in { "v1_conflict", "migration_refused", "unreadable", "invalid_file", "wrong_version",
	"plan_failed", "rollback_failed", "deny_skipped", "rewrite_failed", "needs_restart", "extension_unavailable" } do
	local policy = C.read_sphere_policy({ state = "unavailable", reason = reason })
	check("the policy reader preserves " .. reason, policy ~= nil and policy.reason == reason)
end

for _, case in cases("focus") do
	local reg = Spheres.read(text(J.get(case, "spheres_file")), J.get(case, "home"))
	for _, query in J.get(case, "queries").items do
		local input = text(J.get(query, "file"))
		local want = J.get(query, "expect")
		local name = J.get(query, "name")
		local focus = Spheres.focus(input, reg)
		local raw = Spheres.focus_file(input)
		local got = J.obj()
		J.set(got, "view", if focus.view then J.arr(focus.view) else J.null)
		J.set(got, "mode", focus.mode or J.null)
		J.set(got, "modes", J.arr(Spheres.known(input)))
		local looks = J.obj()
		for title, look in Spheres.looks(input) do
			local node = J.obj()
			if look.symbol then J.set(node, "symbol", look.symbol) end
			if look.tint then J.set(node, "tint", look.tint) end
			J.set(looks, title, node)
		end
		J.set(got, "looks", looks)
		J.set(got, "at", if J.number(J.get(raw, "at")) then J.get(raw, "at") else J.null)
		J.set(got, "by", if type(J.get(raw, "by")) == "string" then J.get(raw, "by") else J.null)
		check("focus: " .. name, J.equal(got, want), J.encode(got))
		local cards = J.get(query, "cards")
		if J.is_arr(cards) then
			for i, card in cards.items do
				local display = J.get(card, "display")
				-- Test display matching on its own, not Simul's rule for showing Other.
				local shown = focus.view == nil or (display ~= J.null and C.in_view({ display }, focus.view))
				check("focus card: " .. name .. " #" .. i, shown == J.get(card, "expect"))
			end
		end
		local write = J.get(query, "write")
		if J.is_obj(write) then
			local out = Spheres.focus_write(input, J.get(write, "kind"), J.get(write, "value"), J.number(J.get(write, "at")), J.get(write, "by"))
			check("focus write: " .. name, J.equal(J.decode(out), J.get(write, "expect")), out)
		end
	end
end

for _, case in cases("projects-folder") do
	local home = J.get(case, "home")
	local reg = Spheres.read(text(J.get(case, "file")), home)
	local result = J.null
	for _, sphere in reg.spheres do
		if sphere.name == J.get(case, "sphere") then
			result = Spheres.projects_folder(sphere, home) or J.null
			break
		end
	end
	check("projects folder: " .. J.get(case, "name"), result == J.get(J.get(case, "expect"), "projects_folder"))
end

do
	local previous = { focus_view = { identity = '"Work"|mode' }, focus_override = { spheres = { "source" } } }
	local saved = V.dump(previous, table.clone)
	check("A saved choice uses the new field", saved.spheres[1] == "source" and saved.areas == nil) -- v1 saved key
	local function new_roster(raw)
		return { list = { focus = { mode = "Work", view = { "papers" } } }, focus_restored = V.load({ focus = raw }) }
	end
	local current = new_roster(saved)
	V.resolve(current)
	check("A v2 saved choice restores Choose", current.focus_view.kind == "choose" and V.view(current)[1] == "source")
	local old = new_roster({ identity = '"Work"|direct|"papers"', areas = { "source" } }) -- v1 saved key
	old.focus_restored = V.load({ focus = V.dump(old, table.clone) })
	V.resolve(old)
	check("A v1 saved Choose under direct Focus restores All once", old.focus_view.kind == "all" and V.view(old) == nil and old.focus_ended == nil)
	old.list.focus = { mode = "Personal", view = { "source" } }
	V.resolve(old)
	check("The next Focus change ends the restored All", old.focus_view.kind == "follow")
end

do
	Store.reset()
	local config = "/tmp/focus-contract/config"
	local state = "/tmp/focus-contract/state"
	local paths = {
		[config .. "/simul/spheres.json"] = [[{"version":2,"spheres":[
			{"name":"source","projects_folder":"/source"},
			{"name":"runner","auto_adds":[{"kind":"folder","value":"/source/runner"}]}
		],"placements":{"/source/runner/neutral":null}}]],
		[state .. "/simul/focus.json"] = '{"version":2,"spheres":["source"]}',
	}
	local io = {
		getenv = function(k) return ({ HOME = "/home/user", XDG_CONFIG_HOME = config, XDG_STATE_HOME = state })[k] end,
		now = function() return 0 end,
		fs = {
			exists = function(p) return paths[p] ~= nil end,
			read = function(p) return assert(paths[p], p) end,
		},
	}
	Focus.poll({
		{ cwd = "/source/runner", pane = 1 },
		{ cwd = "/source", pane = 2 },
		{ cwd = "/source/runner/neutral", pane = 3 },
	}, io)
	check("the poll hides a card whose holding spheres include Focus, but whose display sphere does not",
		not Focus.matches(1) and #Focus.current.spheres[1] == 1 and Focus.current.spheres[1][1] == "runner")
	check("the poll shows the chosen display sphere and keeps Simul's Other rule", Focus.matches(2) and Focus.matches(3)
		and #Focus.current.spheres[3] == 0)
end
T.done()
