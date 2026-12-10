--!nonstrict
local Kit = require("./kit_state")
local View = require("./kit_view")
local Presence = require("./spheres_presence")
local Keys = require("./kit_keys")
local Arena = {}
local HELP = "https://orgmentem.github.io/simul/install/#spheres"

function Arena.active(ui)
	return ui.view == "projects" and ui.arena_kit == true and ui.page == nil
end

function Arena.init(roster, saved, frame, ask)
	return Kit.init(roster.ui, tern, saved, {
		render = function() pcall(function() roster.cx:render() end) end,
		focus = function(path) frame(roster, nil, path) end,
		reveal = function(path, edge) frame(roster, { path }, nil, edge or "nearest") end,
		open = function(target) roster.cx:open(target) end,
		copy = function(text) roster.cx:copy(text) end,
		check_write = function(done) Presence.check(tern, roster.cx.pane, done) end,
		save = function() return pcall(function() roster.cx:save() end) end,
		ask = ask,
	})
end

function Arena.select(roster, saved, frame, ask, sphere)
	local ui = roster.ui
	local st = Arena.init(roster, saved, frame, ask)
	st.callbacks.ask = ask
	ui.arena_kit = true
	Kit.enter(st)
	if st.active then Kit.open(st, sphere); return end
	if sphere then st.entry_sphere = sphere end
	if st.presence_pending then
		return
	end
	local request = {}
	st.presence_pending, st.status = request, nil
	Presence.check(tern, roster.cx.pane, function(status)
		if st.presence_pending ~= request then return end
		st.presence_pending, st.status = nil, status
		if not Arena.active(ui) then return end
		if status == "ready" then Kit.open(st, st.entry_sphere) end
		st.entry_sphere = nil
		st.callbacks.render()
	end)
end

function Arena.leave(ui, remember)
	local st = Kit.get(ui)
	if st then st.presence_pending, st.entry_sphere = nil, nil; Kit.leave(st) end
	if not remember then ui.arena_kit = nil end
end

function Arena.save(ui) return Kit.save(Kit.get(ui)) end

function Arena.body(ui, cx)
	local st = Kit.get(ui)
	return if st then View.body(st, st.status, cx) else nil
end

function Arena.layer(ui, cx)
	local st = Kit.get(ui)
	return View.sheet(st, cx)
end

function Arena.event(roster, ev)
	if not Arena.active(roster.ui) or roster.ui.sheet then return false end
	if ev.ev == "action" and ev.act == "kit-help" then roster.cx:open(HELP); return true end
	return Kit.event(Kit.get(roster.ui), ev)
end

function Arena.key(ui, key)
	if not Arena.active(ui) or ui.sheet then return false end
	return Kit.key(Kit.get(ui), key, Keys.command(key))
end

return Arena
