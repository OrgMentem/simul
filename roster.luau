--!strict
-- Agent Radar's roster block, host side. The window half builds the roster
-- (only a window can list the agents) and stores it in `tern.kv` (`roster`);
-- this block draws it and hands its clicks back (`roster_action`). Tern calls
-- the block's `view` and the block re-renders through its own `cx`, so no pane
-- id is involved: a window cannot update a canvas whose pane id it cut (see
-- `radar.window_pane`), but it never has to address this block.
--
-- `roster_blocks` lists the daemon's id of each open roster, so a window
-- publishes the roster only while one is open and can go to it in any session.

local ROSTER_KEY = "roster"
local BLOCKS_KEY = "roster_blocks"
local ACTION_KEY = "roster_action"
local TITLE = "Agent Radar"
-- How often the block looks for a new roster from the window, in milliseconds.
local LOOK_MS = 250

type Roster = { cx: BlockCx, cursor: string?, modal: string?, ready: { any }, cancel: boolean, sel: number? }

local rosters: { [number]: Roster } = {}
-- The roster the windows stored last, and its stamp.
local data: any = nil
local data_at: number? = nil
local blocks_published = ""
local warned: { [string]: boolean } = {}

-- One source for the dock hints, the keys sheet and the README keys table.
-- Each entry is { scope, keys, action, optional tap command }.
local KEYS = {
	{ "Global", "alt+cmd+j", "Next agent needing you", "next-attention" },
	{ "Global", "ctrl+alt+cmd+j", "Agent needing you most", "attention-head" },
	{ "Global", "ctrl+alt+cmd+k", "Previous agent in the queue", "prev-attention" },
	{ "Global", "ctrl+alt+cmd+h", "Recently focused agent", "previous-agent" },
	{ "Global", "ctrl+alt+cmd+m", "Show the roster", "open" },
	{ "Global", "ctrl+alt+cmd+1", "Jump to marker 1", "marker-1" },
	{ "Global", "ctrl+alt+cmd+2", "Jump to marker 2", "marker-2" },
	{ "Global", "ctrl+alt+cmd+3", "Jump to marker 3", "marker-3" },
	{ "Global", "ctrl+alt+cmd+4", "Jump to marker 4", "marker-4" },
	{ "Global", "ctrl+alt+cmd+5", "Jump to marker 5", "marker-5" },
	{ "Global", "ctrl+alt+cmd+n", "Dismiss the focused agent", "dismiss" },
	{ "Global", "alt+cmd+shift+j", "Back to the pane before the jump", "back" },
	{ "Roster", "↑↓ / j k", "Move to the next or previous agent" },
	{ "Roster", "enter", "Open the selected agent" },
	{ "Roster", "r", "Review idle agents to restart" },
	{ "Roster", ",", "Settings" },
	{ "Roster", "?", "Keys" },
	{ "Settings sheet", "↑↓", "Choose a row" },
	{ "Settings sheet", "enter", "Change the setting" },
	{ "Settings sheet", "esc", "Close" },
	{ "Restart sheet", "tab / ← / →", "Select Cancel or Restart (starts on Cancel)" },
	{ "Restart sheet", "enter", "Restart the listed idle agents" },
	{ "Restart sheet", "space", "Activate the selected button (starts on Cancel)" },
	{ "Restart sheet", "esc", "Close without restarting" },
	{ "Keys sheet", "esc", "Close" },
}

-- The settings rows of the settings sheet: the shared values arrive in the
-- roster (`settings`), the labels and hints live here with the sheet.
local SETTINGS_FIELDS = {
	{ name = "toast_waiting", label = "Toast when an agent waits for input", hint = "Names the agent and its project. Never for the pane you are looking at.", default = true },
	{ name = "toast_finished", label = "Toast when an agent finishes or fails a turn", hint = "Only when Tern did not announce the turn itself.", default = true },
	{ name = "show_idle", label = "Show the idle count in the status line", hint = "Working and waiting counts always show while an agent is open.", default = true },
	{ name = "sound", label = "Sound when an agent needs you", hint = "Plays with each notice: Glass on macOS, pw-play or paplay on Linux. One window plays it.", default = false },
	{ name = "export", label = "Write attention.json for the SketchyBar item and the hotkey", hint = "One window writes the agent to go to first and when its cache dies; the bar item and the Hammerspoon hotkey read it.", default = false },
}

local function send(act: string, value: string?)
	local ok, prev = pcall(tern.kv.get, ACTION_KEY)
	local n = if ok and type(prev) == "table" and type(prev.n) == "number" then prev.n + 1 else 1
	tern.kv.set(ACTION_KEY, { n = n, act = act, value = value or "", at = os.time() })
end

local function items(): { any }
	return if type(data) == "table" and type(data.items) == "table" then data.items else {}
end

local function ready(): { any }
	return if type(data) == "table" and type(data.ready) == "table" then data.ready else {}
end

local function selected(roster: Roster): number
	local rows = items()
	if #rows == 0 then return 1 end
	for i, item in rows do
		if item.id == roster.cursor then return i end
	end
	roster.cursor = if rows[1] then rows[1].id else nil
	return 1
end

local function open_restart(roster: Roster)
	roster.ready = {}
	for _, agent in ready() do table.insert(roster.ready, table.clone(agent)) end
	roster.modal, roster.cancel = "restart", true
end

local function confirm(roster: Roster)
	local ids = {}
	for _, agent in roster.ready do table.insert(ids, agent.id) end
	send("restart-confirm", tern.json.encode(ids))
	roster.modal = nil
end

-- Closes the open sheet. A settings sheet also clears the shared request that
-- opened it, so it stays closed.
local function close_modal(roster: Roster)
	if roster.modal == "settings" then send("mode", "agents") end
	roster.modal, roster.sel = nil, nil
end

local function toggle_setting(roster: Roster)
	local field = SETTINGS_FIELDS[roster.sel or 1]
	if field then send("set", field.name) end
end

-- Opens the selected roster row: the same action a click on it sends.
local function open_selected(roster: Roster)
	local item = items()[selected(roster)]
	if item then
		local act, value = string.match(item.action, "^([^=]+)=(.*)$")
		if act then send(act, value or "") end
	end
end

local function activate(roster: Roster, act: string, value: string?)
	if act == "keys" then roster.modal, roster.cancel = "keys", true
	elseif act == "close" then close_modal(roster)
	elseif act == "sheet" then return
	elseif act == "restart" or act == "restart=all" then open_restart(roster)
	elseif act == "confirm" then confirm(roster)
	elseif act == "restart-choice" then
		if roster.modal == "restart" then roster.cancel = not roster.cancel end
	elseif act == "space-btn" then
		if roster.modal == "restart" then
			if roster.cancel then close_modal(roster) else confirm(roster) end
		end
	elseif act == "row-open" then
		if roster.modal == nil then open_selected(roster) end
	elseif act == "set-up" then
		if roster.modal == "settings" then roster.sel = math.max(1, (roster.sel or 1) - 1) end
	elseif act == "set-down" then
		if roster.modal == "settings" then roster.sel = math.min(#SETTINGS_FIELDS, (roster.sel or 1) + 1) end
	elseif act == "set-toggle" then
		if roster.modal == "settings" then toggle_setting(roster) end
	elseif act == "settings" then send("mode", "settings")
	elseif act == "command" then close_modal(roster); send(act, value)
	elseif act == "set" then
		for i, field in SETTINGS_FIELDS do
			if field.name == value then roster.sel = i end
		end
		send(act, value or "")
	elseif act == "refresh" or act == "mode" then send(act, value or "")
	elseif roster.modal == nil then
		for _, item in items() do
			if item.action == act .. "=" .. (value or "") then roster.cursor = item.id end
		end
		send(act, value)
	end
end

local function div(class: string, children: { Node }, props: any?): Node
	local p = props or {}
	p.class = class
	return tern.ui.el("div", p, children)
end

local function span(class: string, text: string): Node
	return tern.ui.el("span", { class = class, text = text })
end

-- Keep shifted letters uppercase without a separate Shift cap.
local function keycap(keys: { string }): Node
	if #keys == 1 and string.find(keys[1], "+", 1, true) then
		keys = string.split(keys[1], "+")
	end
	local shift = table.find(keys, "shift")
	local letter: number? = nil
	for i, key in keys do
		if string.match(key, "^[a-zA-Z]$") then letter = i end
	end
	if shift and letter then
		keys = table.clone(keys)
		keys[letter] = string.upper(keys[letter])
		table.remove(keys, shift)
		return tern.ui.node("kbd", { keys = keys, role = "key-upper" })
	end
	return tern.ui.node("kbd", { keys = keys })
end

local function button(label: string, action: string, focus: boolean, primary: boolean): Node
	return tern.ui.el("button", {
		class = "ar-button" .. (if primary then " is-primary" else "") .. (if focus then " is-cursor" else ""),
		actions = { click = action },
	}, { tern.ui.text({ tern.ui.span(label) }), keycap({ if primary then "enter" else "esc" }) })
end

local function setting_row(roster: Roster, field: any, i: number, on: boolean): Node
	local mark: Node = if on == field.default
		then tern.ui.text({ tern.ui.span("(default)", "muted") })
		else span("ar-set-pad", "")
	return tern.ui.el("div", {
		key = "s-" .. field.name,
		class = "ar-set" .. (if (roster.sel or 1) == i then " is-cur" else ""),
		role = "agent-radar.setting",
		actions = { click = "set=" .. field.name },
	}, {
		div("ar-set-b", {
			span("ar-set-l", field.label),
			span("ar-set-h", field.hint),
		}, { key = "b" }),
		div("ar-set-r", {
			tern.ui.badge(if on then "On" else "Off", if on then "accent" else "neutral"),
			mark,
		}, { key = "r" }),
	})
end

-- A single-key hint is one tappable verb; cursor-only hints hide on phones.
local function hint(keys: { string }, label: string, act: string): Node
	local cursor = #keys > 1 or act == "restart-choice" or act == "space-btn" or act == "set-up" or act == "set-down"
	local extra = if act == "settings" or act == "keys" then " is-utility" else ""
	return tern.ui.el("button", {
		class = "ar-hint " .. (if cursor then "is-multi" else "is-tap") .. extra .. " ar-hint-" .. act,
		key = "h-" .. act, actions = { click = act },
	}, {
		div("ar-hint-key", { keycap(keys) }, {}),
		tern.ui.text({ tern.ui.span(label, "muted") }),
	})
end

-- The dock: one line of summary on the left, and the keys that work in the
-- current focus on the right. Every chip does what its key does.
local function dock(roster: Roster): Node
	-- An older window still publishes the dock tree itself; draw that.
	if type(data) == "table" and type(data.summary) ~= "string" and type(data.dock) == "table" then
		return tern.ui.col({ data.dock })
	end
	local left: Node
	local err = if type(data) == "table" and type(data.err) == "string" and data.err ~= "" then data.err else nil
	if err then
		-- The rows above are from the last poll that worked.
		left = div("ar-dock-summary", {
			tern.ui.node("icon", { name = "warn", tone = "error" }),
			tern.ui.text({ tern.ui.span("Not updating: " .. err, "error") }),
		}, {})
	else
		local summary = if type(data) == "table" and type(data.summary) == "string" then data.summary else ""
		local synced = if type(data) == "table" and type(data.synced) == "number" then " · synced " .. os.date("%H:%M", data.synced) else ""
		local text = if #items() > 0 then summary .. synced else "No agents are running"
		left = div("ar-dock-summary", { tern.ui.text({ tern.ui.span(text, "muted") }) }, {})
	end
	local hints: { Node } = {}
	if err then table.insert(hints, hint({ "refresh" }, "retry", "refresh")) end
	if roster.modal == "settings" then
		table.insert(hints, hint({ "↑" }, "previous row", "set-up"))
		table.insert(hints, hint({ "↓" }, "next row", "set-down"))
		table.insert(hints, hint({ "enter" }, "change", "set-toggle"))
		table.insert(hints, hint({ "esc" }, "close", "close"))
	elseif roster.modal == "keys" then
		table.insert(hints, hint({ "esc" }, "close", "close"))
	elseif roster.modal == "restart" then
		table.insert(hints, hint({ "tab" }, "choose", "restart-choice"))
		table.insert(hints, hint({ "enter" }, "restart", "confirm"))
		table.insert(hints, hint({ "space" }, "activate", "space-btn"))
		table.insert(hints, hint({ "esc" }, "cancel", "close"))
	else
		if #items() > 0 then
			table.insert(hints, hint({ "enter" }, "open", "row-open"))
		end
		if #ready() > 0 then
			table.insert(hints, hint({ "r" }, "restart", "restart"))
		end
		table.insert(hints, hint({ "," }, "settings", "settings"))
		table.insert(hints, hint({ "?" }, "actions", "keys"))
	end
	return div("ar-dock" .. (if err then " is-error" else ""), { left, div("ar-fill", {}, {}), div("ar-hints", hints, {}) }, {})
end

local function sheet_head(icon: string, title: string, sub: string): Node
	return div("ar-sheet-h", {
		tern.ui.node("icon", { name = icon }),
		tern.ui.node("col", { gap = "none" }, {
			tern.ui.text({ tern.ui.span(title, "strong") }),
			tern.ui.text({ tern.ui.span(sub, "muted") }),
		}),
	}, {})
end

local function sheet_foot(buttons: { Node }, note: string?): Node
	local kids = table.clone(buttons)
	if note then table.insert(kids, tern.ui.text({ tern.ui.span(note, "muted") })) end
	return div("ar-sheet-footer", kids, {})
end

local function keys_sheet(): Node
	local groups: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, entry in KEYS do
		if not seen[entry[1]] then
			seen[entry[1]] = true
			table.insert(groups, entry[1])
		end
	end
	local body: { Node } = {}
	for _, scope in groups do
		table.insert(body, tern.ui.node("rule", { key = "k-" .. scope, label = scope }))
		for _, entry in KEYS do
			if entry[1] == scope then
				table.insert(body, div("ar-key-row" .. (if entry[4] then " is-action" else ""), {
					keycap({ entry[2] }),
					tern.ui.text({ tern.ui.span(entry[3]) }),
				}, if entry[4] then { actions = { click = "command=" .. entry[4] } } else {}))
			end
		end
	end
	return tern.ui.col({ div("ar-scrim", {
		div("ar-sheet", {
			sheet_head("keyboard", "Keys and actions", "Tap a global action. It uses the desktop window's focus."),
			div("ar-sheet-body", body, {}),
			sheet_foot({ button("Close", "close", true, false) }, "Global chords shown for macOS; use Ctrl instead of Cmd on other systems."),
		}, { actions = { click = "sheet" } }),
	}, { actions = { click = "close" } }) })
end

local function settings_sheet(roster: Roster): Node
	local values = if type(data) == "table" and type(data.settings) == "table" then data.settings else {}
	local rows: { Node } = {}
	for i, field in SETTINGS_FIELDS do
		local raw = values[field.name]
		local on = if type(raw) == "boolean" then raw else field.default
		table.insert(rows, setting_row(roster, field, i, on))
	end
	return tern.ui.col({ div("ar-scrim", {
		div("ar-sheet", {
			sheet_head("sliders", "Settings", "Shared by every window. A change applies at the next poll."),
			div("ar-sheet-body", rows, {}),
			sheet_foot({ button("Close", "close", true, false) }, "↑↓ choose · enter changes the setting"),
		}, { actions = { click = "sheet" } }),
	}, { actions = { click = "close" } }) })
end

local function restart_sheet(roster: Roster): Node
	local body: { Node } = {}
	if #roster.ready == 0 then
		table.insert(body, tern.ui.text({ tern.ui.span("No idle agents run an older omp right now.") }))
	else
		for _, agent in roster.ready do
			table.insert(body, tern.ui.text({ tern.ui.span(agent.name), tern.ui.span(" · omp " .. agent.version .. " → " .. agent.latest, "muted") }))
		end
	end
	local buttons = { button("Cancel", "close", roster.cancel, false) }
	if #roster.ready > 0 then table.insert(buttons, button("Restart", "confirm", not roster.cancel, true)) end
	return tern.ui.col({ div("ar-scrim", {
		div("ar-sheet", {
			sheet_head("app-omp", string.format("Restart %d idle agents?", #roster.ready), "Each agent resumes its session in its pane. Working and waiting agents stay unchanged."),
			div("ar-sheet-body", body, {}),
			sheet_foot(buttons, nil),
		}, { actions = { click = "sheet" } }),
	}, { actions = { click = "close" } }) })
end

local function sheet(roster: Roster): Node?
	local content: Node?
	if roster.modal == "keys" then content = keys_sheet()
	elseif roster.modal == "settings" then content = settings_sheet(roster)
	elseif roster.modal == "restart" then content = restart_sheet(roster)
	end
	if content == nil then return nil end
	-- Tern routes modal input to the layer. Keep its dock in that region too.
	return tern.ui.col({ content, div("ar-layer-dock", { dock(roster) }, {}) })
end

-- Clone only the rendered node tree; shared snapshots never acquire pane-local state.
local function cursor_tree(node: any, key: string?): any
	local copy = table.clone(node)
	if type(node.p) == "table" then
		copy.p = table.clone(node.p)
		if key ~= nil and node.p.key == key then copy.p.role = (node.p.role or "") .. " is-cursor" end
	end
	if type(node.c) == "table" then
		copy.c = {}
		for _, child in node.c do table.insert(copy.c, cursor_tree(child, key)) end
	end
	return copy
end

local function warn_once(key: string, ...: any)
	if not warned[key] then
		warned[key] = true
		tern.log.warn("agent-radar roster:", ...)
	end
end

-- Stores the open rosters' ids when they changed; closed ones drop out.
local function publish_blocks()
	local live: { [number]: boolean } = {}
	for _, info in tern.pane.list() do
		live[info.pane] = true
	end
	local panes: { number } = {}
	for pane in rosters do
		if live[pane] then
			table.insert(panes, pane)
		else
			rosters[pane] = nil
		end
	end
	table.sort(panes)
	local signature = table.concat(panes, ",")
	if signature ~= blocks_published then
		blocks_published = signature
		local list = tern.json.array()
		for _, pane in panes do
			table.insert(list, pane)
		end
		tern.kv.set(BLOCKS_KEY, { panes = list })
	end
end

-- Re-reads the roster; re-renders every open roster when it changed.
local function look()
	local raw = tern.kv.get(ROSTER_KEY)
	local at = if type(raw) == "table" and type(raw.at) == "number" then raw.at else nil
	if at ~= data_at then
		data, data_at = raw, at
		for _, roster in rosters do
			pcall(function()
				roster.cx:render()
			end)
		end
	end
	publish_blocks()
end

local function tick()
	-- Armed first, so an error below never stops the loop.
	tern.timer(LOOK_MS, tick)
	local ok, err = pcall(look)
	if not ok then
		warn_once("look", "cannot read the roster", tostring(err))
	end
end

tern.block.define("roster", {
	init = function(cx: BlockCx, _args: { string }, saved: any): Roster
		local roster: Roster = { cx = cx, cursor = if type(saved) == "table" then saved.cursor else nil, modal = nil, ready = {}, cancel = true, sel = 1 }
		rosters[cx.pane] = roster
		local ok, err = pcall(publish_blocks)
		if not ok then
			warn_once("publish", "cannot list the rosters", tostring(err))
		end
		return roster
	end,

	title = function(_roster: Roster): string?
		return if type(data) == "table" and type(data.title) == "string" then data.title else TITLE
	end,

	-- The window's view and dock, each inside a column: a region's root is not
	-- drawn, only its children, so the stored roots keep their own layout.
	view = function(roster: Roster, _cx: BlockCx): BlockView
		if type(data) == "table" and type(data.main) == "table" then
			-- The settings live in a sheet now. The shared `mode` is the open
			-- request: the palette command and the icon set it, closing the
			-- sheet clears it.
			if data.mode == "settings" and roster.modal == nil then
				roster.modal, roster.cancel, roster.sel = "settings", true, 1
			elseif roster.modal == "settings" and data.mode ~= "settings" then
				roster.modal, roster.sel = nil, nil
			end
			local item = items()[selected(roster)]
			local main = cursor_tree(data.main, if item then item.key else nil)
			main.p = main.p or {}
			main.p.key = "roster"
			return {
				main = tern.ui.col({ main }),
				dock = if roster.modal == nil then tern.ui.col({ dock(roster) }) else nil,
				layer = sheet(roster),
			}
		end
		return { main = tern.ui.col({ tern.ui.text({ tern.ui.span("Waiting for a desktop Tern window to list the agents…", "muted") }) }) }
	end,

	save = function(roster: Roster): any
		return { cursor = roster.cursor }
	end,

	key = function(roster: Roster, key: Key, cx: BlockCx): boolean?
		if key.ctrl or key.alt or key.meta then return false end
		local name = key.text or key.name
		if roster.modal then
			if key.name == "escape" then close_modal(roster)
			elseif roster.modal == "restart" and (key.name == "tab" or key.name == "left" or key.name == "right") then roster.cancel = not roster.cancel
			elseif roster.modal == "restart" and key.name == "enter" then confirm(roster)
			elseif roster.modal == "restart" and key.name == "space" then
				if roster.cancel then close_modal(roster) else confirm(roster) end
			elseif roster.modal == "settings" and (key.name == "down" or name == "j") then roster.sel = math.min(#SETTINGS_FIELDS, (roster.sel or 1) + 1)
			elseif roster.modal == "settings" and (key.name == "up" or name == "k") then roster.sel = math.max(1, (roster.sel or 1) - 1)
			elseif roster.modal == "settings" and key.name == "enter" then toggle_setting(roster)
			elseif roster.modal == "keys" and name == "?" then close_modal(roster)
			end
			return true
		end
		if name == "?" then roster.modal, roster.cancel = "keys", true; return true end
		if name == "r" then open_restart(roster); return true end
		if name == "," then send("mode", if type(data) == "table" and data.mode == "settings" then "agents" else "settings"); return true end
		local rows = items()
		if #rows == 0 then return false end
		local index = selected(roster)
		if name == "j" or key.name == "down" then index = math.min(#rows, index + 1)
		elseif name == "k" or key.name == "up" then index = math.max(1, index - 1)
		elseif key.name == "enter" then
			open_selected(roster)
			return true
		else return false end
		roster.cursor = rows[index].id
		cx:render()
		cx:frame({ { "reveal", "main/roster/" .. rows[index].key, "nearest" } })
		return true
	end,

	event = function(roster: Roster, ev: UiEvent, _cx: BlockCx)
		if ev.ev == "action" and type(ev.act) == "string" then activate(roster, ev.act, ev.value) end
	end,
})

tern.timer(0, tick)
