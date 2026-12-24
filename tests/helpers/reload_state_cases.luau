--!nonstrict
-- Run with: bash tests/reload_state.test.sh
local H = require("./focus_runtime")
local Reply = require("../../lib/reply")
local Kit = require("../../lib/kit_state")
local Arena = require("../../lib/kit_arena")
local Write = require("../../lib/kit_write")
local Sheets = require("../../lib/v_sheets")
local Update = require("../../lib/update")
local C = require("../../lib/contracts")
local sample = require("../samples/model")
local T = require("./check")

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for key, child in value do out[key] = copy(child) end
	return out
end

return { run = function(R)
	local now = os.time()
	local list = copy(sample.list)
	list.at = now
	local function pane(id)
		local cx = table.clone(H.cx)
		cx.pane = id
		local roster, saved
		cx.save = function() saved = copy(H.block.save(roster)) end
		return function()
			roster = H.block.init(cx, {}, saved)
			R.adopt(roster, copy(list), now)
			return roster
		end
	end
	local open_roster, open_other = pane(900), pane(901)
	local roster, other = open_roster(), open_other()
	local ui = roster.ui
	ui.view, ui.lane, ui.open, ui.open_in_projects, ui.cursor.projects = "projects", "idle", 101, true, 101
	R.perform(roster, "sheet-settings", nil)
	local reply = Reply.draft(ui, list.agents[2], now)
	local second = Reply.draft(ui, list.agents[3], now)
	Reply.replace(reply, "Keep both readers for a week.")
	Reply.replace(second, "Try the narrow layout first.")
	other.ui.sheet = { kind = "new", sel = 1, step = 2, filter = { text = "", cursor = 0 },
		form = { cwd = "/work/ledger-app", prompt = { text = "Check the migration plan.", cursor = 25 } } }

	-- Reload as soon as the installer starts, before the input hook can save.
	Update.act = function(_, act)
		assert(act == "update-run")
		local old_row
		for i, field in Sheets.SETTINGS do
			if field.name == "update_check" then old_row = i; break end
		end
		table.insert(Sheets.SETTINGS, 1, table.remove(Sheets.SETTINGS, assert(old_row)))
		roster, other = open_roster(), open_other()
		return true
	end
	R.perform(roster, "update-run", nil)
	ui = roster.ui
	T.check("the Projects view, lane and open card survive an update", ui.view == "projects" and ui.lane == "idle" and ui.open == 101 and ui.open_in_projects)
	T.check("Settings reopens on the moved Updates row", ui.sheet ~= nil and ui.sheet.kind == "settings"
		and Sheets.page(ui.sheet) == Sheets.ALERTS and Sheets.SETTINGS[ui.sheet.sel].name == "update_check")
	T.check("each agent keeps its unsent draft", ui.drafts["101"].buf.text == "Keep both readers for a week."
		and ui.drafts["104"].buf.text == "Try the narrow layout first.")
	T.check("another roster keeps its unsent new-agent prompt", other.ui.sheet.kind == "new"
		and other.ui.sheet.form.prompt.text == "Check the migration plan.")

	-- A receipt can arrive on the timer, with no input hook to save it.
	local record = assert(Reply.action(ui, ui.drafts["101"], roster.pane, now))
	table.insert(roster.outbox, record)
	R.absorb(roster, record.id, { status = "sent", gen = record.gen, at = now })
	roster = open_roster()
	T.check("an acknowledged reply does not come back", roster.ui.drafts["101"] == nil
		and roster.ui.drafts["104"].buf.text == "Try the narrow layout first.")
	H.block.event(roster, { ev = "action", act = "clear", value = "104" }, roster.cx)
	T.check("a cleared reply does not come back", open_roster().ui.drafts["104"] == nil)

	local start = { act = "start", id = "start", gen = other.ui.gen, at = now }
	other.ui.sheet.pending = start.id
	table.insert(other.outbox, start)
	R.absorb(other, start.id, { status = "done", gen = start.gen, at = now })
	T.check("a prompt that started an agent does not come back", open_other().ui.sheet == nil)

	-- The Apply callback can arrive after Projects replaces Kit.
	roster = open_roster()
	roster.ui.view, roster.ui.arena_kit = "projects", true
	local kit = Kit.init(roster.ui, H.api, nil, { render = function() end,
		save = function() roster.cx:save(); return true end })
	local complete
	kit.active, kit.recover_id, kit.recover_op = true, "applied-off-page", "apply"
	kit.write_cli = function(_, _, _, done) complete = done end
	kit.write_scan = function() end
	assert(Write.restore(kit))
	Arena.leave(roster.ui, false)
	complete({ phase = "done", id = "applied-off-page", op = "move" })
	roster = open_roster()
	local hidden, record = roster.ui.arena_kit, roster.restored_kit_view
	T.check("reload in Projects keeps the Undo from a write that finished off-page",
		not hidden and record and record.undo and record.undo.id == "applied-off-page" and not record.recover_id)

	-- A new block in place of an old one of this host (lib/omp_card.luau `renew`).
	Reply.replace(Reply.draft(roster.ui, list.agents[2], now), "Not sent yet.")
	roster.ui.page = { name = "ledger-app" }
	local function block(id, args, saved)
		local cx = table.clone(H.cx)
		cx.pane = id
		return H.block.init(cx, args, saved)
	end
	local fresh = block(950, { "take", "900" })
	T.check("a new roster takes the old one's reply, view and project page",
		Reply.draft(fresh.ui, list.agents[2], now).buf.text == "Not sent yet." and fresh.ui.view == roster.ui.view and fresh.ui.page.name == "ledger-app")
	Reply.replace(Reply.draft(fresh.ui, list.agents[2], now), "Later.")
	local again = block(950, { "take", "900" }, copy(H.block.save(fresh)))
	T.check("its own saved state wins on the next reload", Reply.draft(again.ui, list.agents[2], now).buf.text == "Later.")
	T.check("an old roster that is gone gives a plain new one", block(951, { "take", "77777" }).ui.page == nil)

	-- Tern drops a block's saved state with its pane, so the layer choices also
	-- outlive the block (lib/layer_choices.luau). kv holds a copy, as Tern's does,
	-- and Tern saves a block right after its init and each event.
	H.tern.kv.set = function(key, value) H.values[key] = copy(value) end
	local function mount(id, saved)
		local live = block(id, {}, saved)
		H.block.save(live)
		return live
	end
	local function press(live, act, value)
		H.block.event(live, { ev = "action", act = act, value = value }, live.cx)
		return copy(H.block.save(live))
	end
	local function view(ui, id) return (ui.layer_views or {})[id] or {} end
	H.values[C.LAYER_CHOICES_KEY] = nil
	local first, kept = mount(960), nil
	press(first, "view-projects")
	-- A new pane after each choice, so one that did not go out shows at once.
	for i, case in {
		{ "a layer you turned on", "layer", "git", function(ui) return ui.layers.git == true end },
		{ "a layer you turned off", "layer", "agents", function(ui) return (ui.layers_off or {}).agents == true end },
		{ "the layers' order", "layer-view", "git:order:git,agents", function(ui) return table.concat(ui.layer_order or {}, ",") == "git,agents" end },
		{ "a card's shape", "layer-view", "git:shape:bars", function(ui) return view(ui, "git").shape == "bars" end },
		{ "a second choice in the same sheet", "layer-view", "git:shape:table", function(ui) return view(ui, "git").shape == "table" end },
		{ "a layer's option", "layer-view", "usage:opt:window=30d", function(ui) return (view(ui, "usage").opts or {}).window == "30d" end },
		{ "a layer card's sort", "vm-lines", "git:pick:project", function(ui) return ((ui.vm_lines or {}).git or {}).key == "project" end },
		{ "the projects' sort", "layers", "sort:name", function(ui) return ui.vm_sort == "name" end },
		{ "the grouping", "pivot", "layer", function(ui) return ui.pivot == "layer" end },
	} do
		kept = press(first, case[2], case[3])
		T.check("a new Simul has " .. case[1], case[4](mount(960 + i).ui))
	end

	-- Side by side, each keeps its own; the last change counts, not the last reload.
	local second = mount(970)
	press(second, "layer", "git")
	T.check("an open Simul keeps its own layers", first.ui.layers.git == true)
	mount(960, kept)
	T.check("a reload does not bring older layer choices into a new Simul", mount(971).ui.layers.git == nil)

	-- Choices saved with a block before Simul shared them.
	H.values[C.LAYER_CHOICES_KEY] = nil
	mount(972)
	mount(960, kept)
	T.check("choices from before an update reach a new Simul, past an empty pane", mount(973).ui.layers.git == true)
	T.done()
end }
