--!nonstrict
-- Run with: luau tests/new_model_pick.test.luau
local NewPick = require("../lib/new_model_pick")
local Pick = require("../lib/model_pick")
local ViewState = require("../lib/view_state")
local Fake = require("./helpers/fake_ui")
local T = require("./helpers/check")
local check = T.check
require("../lib/ui").use(Fake.ui)

local function restored(query, selected)
	local sheet = {
		kind = "new", sel = 1, model_roles = { default = "other/branch" }, options = {},
		form = { cwd = "/fixture", prompt = { text = "", cursor = 0 } }, filter = { text = "", cursor = 0 },
		mpick = { query = { text = query, cursor = #query }, sel = selected },
	}
	local ui = { drafts = {} }
	ViewState.restore(ViewState.dump({ sheet = sheet, drafts = {} }), ui)
	return { ui = ui }
end

local function noop() end
local function api(fixture, rerender)
	return { set = noop, focus = noop, reveal = noop, fixture = fixture, rerender = rerender }
end

-- One VM reload can restore several rosters with a picker already open.
do
	local callback, reads
	reads = 0
	require("../lib/store").get = function() return { bin = "/fixture/omp" } end
	getfenv(Pick.prefetch).tern = {
		process = { run = function(_argv, _opts, done) reads += 1; callback = done end },
		json = { decode = function()
			return { models = {
				{ selector = "test/atlas", name = "Atlas" },
				{ selector = "test/atlas-mini", name = "Atlas Mini" },
				{ selector = "test/~atlas(large)", name = "Atlas Large" },
			} }
		end },
	}
	local function roster_picker(selected)
		local roster = restored("atlas", selected)
		local picker
		local live
		local function draw()
			picker = Fake.by_key(NewPick.layer(roster, live), "mpick").p
			return picker
		end
		live = api(function() return nil end, draw)
		return draw, function() return picker end
	end
	local draw_one, one = roster_picker("test/atlas-mini")
	local draw_two, two = roster_picker("test/atlas")
	local large = restored("atlas", "test/~atlas(large)")
	local large_api = api(function() return nil end, noop)
	NewPick.layer(large, large_api)
	local loaded_state, second_state = draw_one().state, draw_two().state
	check("first restored layers show loading and share one catalogue read (simul-31055d352c6e7bb9)",
		loaded_state == "loading" and second_state == "loading" and reads == 1, loaded_state .. " / " .. second_state)
	if callback ~= nil then callback({ status = 0, stdout = "fixture" }) end
	check("the result restores model rows and the saved selection in each open picker",
		one().state == "ready" and two().state == "ready" and one().query == "atlas" and two().query == "atlas"
		and one().selected == "test/atlas-mini" and two().selected == "test/atlas"
		and table.find(one().order, "test/atlas") ~= nil and table.find(two().order, "test/atlas-mini") ~= nil)
	NewPick.key(large, { name = "enter" }, noop, large_api)
	check("a catalogue alias with parentheses reaches the start options unchanged",
		large.ui.sheet.options.model == "test/~atlas(large)", large.ui.sheet.options.model)
	getfenv(Pick.prefetch).tern = nil
end

-- The key hook can reach restored state before the first layer builds.
do
	Pick.use(nil, nil)
	local roster = restored("atla", nil)
	local fixture = api(function()
		return { { selector = "test/atlas", name = "Atlas", hay = "test/atlas atlas" } }
	end, noop)
	NewPick.key(roster, { name = "s", text = "s" }, noop, fixture)
	NewPick.key(roster, { name = "enter" }, noop, fixture)
	check("a key before the first restored layer can search and choose a model (simul-31055d352c6e7bb9)",
		roster.ui.sheet.options.model == "test/atlas", roster.ui.sheet.options.model)
end

local function pending_catalogue()
	Pick.use(nil, nil)
	local state = { now = 100, bin = "/fixture/omp", starts = 0 }
	local pick_env, new_env = getfenv(Pick.prefetch), getfenv(NewPick.layer)
	local clock = { time = function() return state.now end }
	pick_env.os, new_env.os = clock, clock
	require("../lib/store").get = function() return { bin = state.bin } end
	pick_env.tern = {
		process = { run = function(_argv, _opts, done)
			state.starts += 1
			if state.raise then error("cannot start") end
			state.done = done
		end },
		json = { decode = function() return { models = { { selector = "test/atlas", name = "Atlas" } } } end },
		log = { warn = noop },
	}
	function state.finish()
		state.done({ status = 0, stdout = "fixture" })
	end
	function state.reset()
		pick_env.os, new_env.os, pick_env.tern = nil, nil, nil
	end
	return state
end

local function draw(roster, live)
	return Fake.by_key(NewPick.layer(roster, live), "mpick").p
end

do
	local roster = restored("", "@default")
	roster.ui.sheet.model_roles = { slow = "test/large", task = "alias" }
	local live = api(function() return {} end, noop)
	local view = draw(roster, live)
	check("an implicit default stays selected and the total excludes roles without selectors",
		view.selected == "@default" and view.total == 2 and #view.items == 2)
	NewPick.key(roster, { name = "enter" }, noop, live)
	check("Enter keeps omp's implicit default instead of switching roles", roster.ui.sheet.options.model == "default")
end

do
	for _, method in { "enter", "pick" } do
		local catalog = pending_catalogue()
		local roster = restored("atlas", "test/atlas")
		local live = api(function() return nil end, noop)
		roster.ui.sheet.options.model = "default"
		local view = draw(roster, live)
		if method == "enter" then
			NewPick.key(roster, { name = "enter" }, noop, live)
		else
			NewPick.event(roster, { id = "layer.mpick", ev = "action", act = "pick" }, noop, live)
		end
		check(method .. " does not apply a saved selection while its row is hidden",
			view.state == "loading" and view.selected == nil and #view.items == 0
			and roster.ui.sheet.options.model == "default", roster.ui.sheet.options.model)
		catalog.reset()
	end
end

do
	local catalog = pending_catalogue()
	local roster = restored("atlas", "test/atlas")
	local live = api(function() return nil end, noop)
	catalog.bin = nil
	local first = draw(roster, live).state
	catalog.bin = "/fixture/omp"
	catalog.now += Pick.RETRY_S - 1
	local early = draw(roster, live).state
	catalog.now += 1
	local retry = draw(roster, live).state
	if catalog.done ~= nil then catalog.finish() end
	check("an open restored picker retries when omp appears and the delay ends",
		first == "error" and early == "error" and retry == "loading" and catalog.starts == 1
		and draw(roster, live).selected == "test/atlas",
		first .. " / " .. early .. " / " .. retry .. ", starts " .. catalog.starts)
	catalog.reset()
end

do
	local catalog = pending_catalogue()
	local roster = restored("atlas", "test/atlas")
	local live = api(function() return nil end, noop)
	catalog.raise = true
	draw(roster, live)
	NewPick.key(roster, { name = "a", text = "a" }, noop, live)
	NewPick.key(roster, { name = "b", text = "b" }, noop, live)
	check("keys respect the delay after a launch failure", catalog.starts == 1, tostring(catalog.starts))
	local before = catalog.starts
	catalog.now += Pick.RETRY_S
	NewPick.key(roster, { name = "escape" }, noop, live)
	check("Escape does not start a catalogue read even after the delay ends",
		catalog.starts == before and roster.ui.sheet.mpick == nil, tostring(catalog.starts - before))
	catalog.reset()
end

do
	local catalog = pending_catalogue()
	local a, b = restored("atlas", "test/atlas"), restored("atlas", "test/atlas")
	local draws_a, draws_b = 0, 0
	local live_a = api(function() return nil end, function() draws_a += 1 end)
	local live_b = api(function() return nil end, function() draws_b += 1 end)
	draw(a, live_a)
	draw(b, live_b)
	NewPick.event(b, { id = "layer.mpick", ev = "action", act = "close" }, noop, live_b)
	catalog.finish()
	check("a closed picker does not receive the shared catalogue result",
		draws_a == 1 and draws_b == 0 and b.ui.sheet.mpick == nil, draws_a .. " / " .. draws_b)
	catalog.reset()
end

do
	local catalog = pending_catalogue()
	local a, b = restored("atlas", "test/atlas"), restored("atlas", "test/atlas")
	local live_a, live_b, view_a, view_b
	local updates_a, updates_b = 0, 0
	live_a = api(function() return nil end, function()
		updates_a += 1
		view_a = draw(a, live_a)
	end)
	live_b = api(function() return nil end, function()
		updates_b += 1
		view_b = draw(b, live_b)
	end)
	catalog.bin = nil
	view_a, view_b = draw(a, live_a), draw(b, live_b)
	catalog.bin = "/fixture/omp"
	catalog.now += Pick.RETRY_S
	NewPick.key(a, { name = "tab" }, noop, live_a)
	catalog.done({ status = 1, stderr = "read failed" })
	catalog.now += Pick.RETRY_S
	NewPick.key(a, { name = "tab" }, noop, live_a)
	catalog.finish()
	check("pickers that saw the error get each shared completion without rejoining",
		view_a.state == "ready" and view_b.state == "ready" and updates_a == 2 and updates_b == 2
		and catalog.starts == 2, view_a.state .. " / " .. view_b.state .. ", updates " .. updates_a .. " / " .. updates_b)
	catalog.reset()
end

T.done()
