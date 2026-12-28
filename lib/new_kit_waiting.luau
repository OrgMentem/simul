--!nonstrict
local Kit = require("./kit_state")
local Arena = require("./kit_arena")
local Sources = require("./kit_sources")
local SourceView = require("./kit_source_view")
local View = require("./kit_view")
local Route = require("./route")
local U = require("./view_ui")
local Waiting = {}
local states = setmetatable({}, { __mode = "k" })

local function target(ui)
	local sheet = ui.sheet
	if not sheet or sheet.kind ~= "new" then return nil end
	local extra = Route.extra(sheet)
	if extra.step ~= 2 or not extra.form or extra.form.cwd == "" then return nil end
	return sheet, extra.form.cwd, extra.pending
end

local function current(ui, state)
	local sheet, cwd = target(ui)
	return states[ui] == state and state.sheet == sheet and state.cwd == cwd
end

local function repaint(roster)
	pcall(function() roster.cx:render() end)
end

local function read(roster, state, done)
	if state.reading then return end
	state.reading = true
	Kit.waiting_updates(tern, state.cwd, function(notices)
		state.reading = nil
		if not current(roster.ui, state) then return end
		if notices then
			state.notices = notices
			state.serial += 1
		end
		if done then done(notices) end
		repaint(roster)
	end)
end

local function leave_kit(state)
	if state.kit and state.detached then Kit.leave(state.kit) end
	state.kit, state.detached, state.candidate, state.source_review = nil, nil, nil, nil
end

function Waiting.sync(roster)
	local ui = roster.ui
	if tern.getenv("SIMUL_FIXTURE") == "1" and not tern.getenv("SIMUL_KIT_FIXTURE_HOME") then return end
	local sheet, cwd, pending = target(ui)
	local state = states[ui]
	if state and (state.sheet ~= sheet or state.cwd ~= cwd) then
		leave_kit(state)
		states[ui] = nil
		state = nil
	end
	if not sheet or pending then return end
	if state then
		local kit = state.kit
		if state.candidate and kit and not kit.pending and not kit.sources.loading then
			local candidate = state.candidate
			local id = candidate.request.id
			state.candidate = nil
			if kit.sources.form then
				state.error = "Finish the open Kit draft before you review the update."
			elseif kit.model and kit.sources.by_id[id] then
				Sources.act(kit, if candidate.verb == "follow" then "kit-s-follow" else "kit-s-update", id)
				state.source_review = kit.sources.form ~= nil
				if state.source_review then kit.sources.form.launch = true end
				if not state.source_review then state.error = "Finish the open Kit draft before you review the update." end
			else state.error = "Kit cannot find this update." end
			if not state.source_review then leave_kit(state); read(roster, state) end
		elseif state.source_review and not kit.sources.form then
			leave_kit(state)
			read(roster, state)
		end
		return
	end
	state = { sheet = sheet, cwd = cwd, notices = {}, serial = 0 }
	states[ui] = state
	local function refresh()
		if not current(ui, state) then return end
		local _, _, starting = target(ui)
		if not state.kit and not starting then read(roster, state) end
		tern.timer(30000, refresh)
	end
	read(roster, state)
	tern.timer(30000, refresh)
end

-- A closed roster ends its waiting check, so the 30-second refresh does not arm again.
function Waiting.close(ui)
	local state = states[ui]
	if not state then return end
	leave_kit(state)
	states[ui] = nil
end

function Waiting.count(ui)
	local state = states[ui]
	local sheet, cwd = target(ui)
	return if state and state.sheet == sheet and state.cwd == cwd then #state.notices else 0
end

local function label(n)
	return n.name or (n.bundle and n.bundle:match("([^/]+)/?$") or "Source")
end

function Waiting.layer(ui)
	local state = states[ui]
	if not state or not state.show then return nil end
	if state.source_review then
		local tree = SourceView.sheet(state.kit, true)
		View.walk(state.kit, tree)
		return tree
	end
	local rows = {}
	for i, n in state.notices do
		local action = n.action
		local ready = not state.reading and not state.candidate and action and action.request and action.request.id
		table.insert(rows, U.div("kit-nt ks-notice kit-proactive is-info", { U.icon("branch"),
			U.div("kit-proactive-copy", { U.text("kit-nt-t", label(n), "title"), U.text("kit-o", n.message, "detail") }, "copy"),
			U.button("action", action.label, if ready then "new-kit-update=" .. state.serial .. ":" .. i else nil,
				{ class = "kit-link" .. (if ready then "" else " is-off"), title = action.label }),
		}, "update-" .. i))
	end
	if state.error then table.insert(rows, U.text("kit-write-error", state.error, "error")) end
	if state.reading or state.candidate then table.insert(rows, U.wait_spinner("Check for updates"))
	elseif #rows == 0 then table.insert(rows, U.text("kit-ro", "No updates waiting", "empty")) end
	return View.overlay("kit-launch-updates", "Updates for " .. (state.cwd:match("[^/]+/?$") or state.cwd), "branch", "new-kit-close", rows,
		{ U.button("close", "Back to new agent", "new-kit-close", { title = "Back to new agent" }) })
end

-- Whether the updates sheet is up over the form it belongs to.
function Waiting.shown(ui)
	local state = states[ui]
	return state ~= nil and state.show == true and current(ui, state)
end

local function close(roster, state, frame)
	state.show, state.error, state.recheck = nil, nil, nil
	leave_kit(state)
	frame(roster, nil, "main.app.new.body.prompt.editor")
end

function Waiting.event(roster, ev, frame)
	local ui = roster.ui
	local state = states[ui]
	local _, _, pending = target(ui)
	if not state or pending or not current(ui, state) then return false end
	local act = if ev.ev == "action" then ev.act else nil
	if act == "new-kit-review" then
		if #state.notices > 0 then
			state.show, state.error = true, nil
			frame(roster, nil, "main.app")
			read(roster, state)
		end
		return true
	end
	if not state.show then return false end
	if state.source_review then
		if act and act:sub(1, 6) == "kit-s-" then Kit.event(state.kit, ev)
		elseif ev.ev == "focus" or ev.ev == "edit" then Kit.event(state.kit, ev) end
		return true
	end
	if act == "new-kit-close" then close(roster, state, frame); return true end
	if type(act) ~= "string" then return true end
	local value = if act == "new-kit-update" then ev.value else act:match("^new%-kit%-update=(.*)$")
	local serial, index
	if type(value) == "string" then serial, index = value:match("^(%d+):(%d+)$") end
	local notice = tonumber(serial) == state.serial and state.notices[tonumber(index)]
	local request = notice and notice.action and notice.action.request
	if not request or state.reading or state.candidate then return true end
	state.error, state.recheck = nil, request
	read(roster, state, function(notices)
		-- Closing cancels the press even if the reader has reopened the list.
		if state.recheck ~= request then return end
		state.recheck = nil
		for _, next_notice in notices or {} do
			if next_notice.action and next_notice.action.request and next_notice.action.request.id == request.id then
				local kit = Arena.init(roster, roster.restored_kit_view, frame)
				roster.restored_kit_view = nil
				state.kit, state.detached, state.candidate = kit, not kit.active, next_notice.action
				if state.detached then Kit.open(kit) end
				return
			end
		end
		state.error = if notices then "This update no longer waits for this project." else "Kit could not recheck this update."
	end)
	return true
end

function Waiting.key(roster, key, frame)
	if not Waiting.shown(roster.ui) then return false end
	local state = states[roster.ui]
	if state.source_review then
		-- The review's sheet is a Kit sheet: Tab walks it, ⏎ presses its button.
		if Kit.repeats(state.kit, key) or Kit.walk_key(state.kit, key) then return true end
		if key.name == "tab" then return false end
		Sources.key(state.kit, key)
	elseif key.name == "tab" then return false
	elseif key.name == "escape" and not key.ctrl and not key.meta and not key.alt then close(roster, state, frame) end
	return true
end

return Waiting
