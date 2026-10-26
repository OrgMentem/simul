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

type Roster = { cx: BlockCx, cursor: string?, modal: string?, ready: { any }, cancel: boolean }

local rosters: { [number]: Roster } = {}
-- The roster the windows stored last, and its stamp.
local data: any = nil
local data_at: number? = nil
local blocks_published = ""
local warned: { [string]: boolean } = {}

-- One source for the sheet, including the window commands and block keys.
local KEYS = {
	{ "Global", "⌥⌘J", "Next agent needing you" },
	{ "Global", "⌃⌥⌘J", "Agent needing you most" },
	{ "Global", "⌃⌥⌘K", "Previous agent in the queue" },
	{ "Global", "⌃⌥⌘H", "Recently focused agent" },
	{ "Global", "⌃⌥⌘M", "Show the roster" },
	{ "Global", "⌃⌥⌘1–5", "Jump to marker 1–5" },
	{ "Global", "⌃⌥⌘N", "Dismiss the focused agent" },
	{ "Global", "⇧⌥⌘J", "Back to the pane before the jump" },
	{ "Roster", "j / ↓", "Next agent" },
	{ "Roster", "k / ↑", "Previous agent" },
	{ "Roster", "enter", "Open the selected agent" },
	{ "Roster", "r", "Review idle agents to restart" },
	{ "Roster", ",", "Settings / Done" },
	{ "Roster", "?", "Keys" },
	{ "Sheet", "esc", "Cancel / close" },
	{ "Restart", "tab / ← / →", "Select Cancel or Restart (starts on Cancel)" },
	{ "Restart", "enter", "Restart the listed idle agents" },
	{ "Restart", "space", "Activate the selected button (starts on Cancel)" },
}

local function send(act: string, value: string?)
	local ok, prev = pcall(tern.kv.get, ACTION_KEY)
	local n = if ok and type(prev) == "table" and type(prev.n) == "number" then prev.n + 1 else 1
	tern.kv.set(ACTION_KEY, { n = n, act = act, value = value or "", at = os.time() })
end

local function items(): { any }
	return if type(data) == "table" and type(data.items) == "table" then data.items else {}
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
	if type(data) == "table" and type(data.ready) == "table" then
		for _, agent in data.ready do table.insert(roster.ready, table.clone(agent)) end
	end
	if #roster.ready > 0 then roster.modal, roster.cancel = "restart", true end
end

local function confirm(roster: Roster)
	local ids = {}
	for _, agent in roster.ready do table.insert(ids, agent.id) end
	send("restart-confirm", tern.json.encode(ids))
	roster.modal = nil
end

local function activate(roster: Roster, act: string, value: string?)
	if act == "keys" then roster.modal = "keys"
	elseif act == "close" then roster.modal = nil
	elseif act == "sheet" then return
	elseif act == "restart" then open_restart(roster)
	elseif act == "confirm" then confirm(roster)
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

local function button(label: string, action: string, focus: boolean, primary: boolean): Node
	return tern.ui.el("button", {
		class = "ar-button" .. (if primary then " is-primary" else "") .. (if focus then " is-cursor" else ""),
		actions = { click = action },
	}, { tern.ui.text({ tern.ui.span(label) }), tern.ui.node("kbd", { keys = { if primary then "enter" else "esc" } }) })
end

local function sheet(roster: Roster): Node?
	if roster.modal == nil then return nil end
	local rows = {}
	local title = "Keys"
	if roster.modal == "keys" then
		for _, entry in KEYS do
			table.insert(rows, tern.ui.node("row", { gap = "md" }, {
				tern.ui.node("kbd", { keys = { entry[2] } }),
				tern.ui.text({ tern.ui.span(entry[1] .. " · " .. entry[3]) }),
			}))
		end
		table.insert(rows, tern.ui.text({ tern.ui.span("Global chords shown for macOS; use Ctrl instead of Cmd for next/back on other systems.", "muted") }))
	else
		title = string.format("Restart %d idle agents?", #roster.ready)
		table.insert(rows, tern.ui.text({ tern.ui.span("Each agent resumes its session in its pane. Working and waiting agents stay unchanged.") }))
		for _, agent in roster.ready do
			table.insert(rows, tern.ui.text({ tern.ui.span(agent.name), tern.ui.span(" · omp " .. agent.version .. " → " .. agent.latest, "muted") }))
		end
	end
	local buttons = { button("Cancel", "close", roster.cancel, false) }
	if roster.modal == "restart" then table.insert(buttons, button("Restart", "confirm", not roster.cancel, true)) end
	return tern.ui.col({ div("ar-scrim", {
		div("ar-sheet", {
			tern.ui.text({ tern.ui.span(title, "strong") }),
			div("ar-sheet-body", rows),
			div("ar-sheet-footer", buttons),
		}, { actions = { click = "sheet" } }),
	}, { actions = { click = "close" } }) })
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
		local roster: Roster = { cx = cx, cursor = if type(saved) == "table" then saved.cursor else nil, modal = nil, ready = {}, cancel = true }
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
			local item = items()[selected(roster)]
			local main = cursor_tree(data.main, if item then item.key else nil)
			main.p = main.p or {}
			main.p.key = "roster"
			return {
				main = tern.ui.col({ main }),
				dock = if roster.modal then tern.ui.col({ tern.ui.text({ tern.ui.span(if roster.modal == "restart" then "esc cancel · enter restart · tab choose · space activate" else "esc close", "muted") }) })
					else if type(data.dock) == "table" then tern.ui.col({ data.dock }) else nil,
				layer = sheet(roster),
			}
		end
		return { main = tern.ui.col({ tern.ui.text({ tern.ui.span("Waiting for a Tern window to list the agents…", "muted") }) }) }
	end,

	save = function(roster: Roster): any
		return { cursor = roster.cursor }
	end,

	key = function(roster: Roster, key: Key, cx: BlockCx): boolean?
		if key.ctrl or key.alt or key.meta then return false end
		local name = key.text or key.name
		if roster.modal then
			if key.name == "escape" then roster.modal = nil
			elseif roster.modal == "restart" and (key.name == "tab" or key.name == "left" or key.name == "right") then roster.cancel = not roster.cancel
			elseif roster.modal == "restart" and key.name == "enter" then confirm(roster)
			elseif roster.modal == "restart" and key.name == "space" then
				if roster.cancel then roster.modal = nil else confirm(roster) end
			end
			return true
		end
		if name == "?" then roster.modal = "keys"; return true end
		if name == "r" then open_restart(roster); return true end
		if name == "," then send("mode", if type(data) == "table" and data.mode == "settings" then "agents" else "settings"); return true end
		local rows = items()
		if #rows == 0 then return false end
		local index = selected(roster)
		if name == "j" or key.name == "down" then index = math.min(#rows, index + 1)
		elseif name == "k" or key.name == "up" then index = math.max(1, index - 1)
		elseif key.name == "enter" then
			local act, value = string.match(rows[index].action, "^([^=]+)=(.*)$")
			if act then activate(roster, act, value) end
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
