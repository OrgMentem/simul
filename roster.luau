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

type Roster = { cx: BlockCx }

local rosters: { [number]: Roster } = {}
-- The roster the windows stored last, and its stamp.
local data: any = nil
local data_at: number? = nil
local blocks_published = ""
local warned: { [string]: boolean } = {}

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
	init = function(cx: BlockCx, _args: { string }, _saved: any): Roster
		local roster = { cx = cx }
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
	view = function(_roster: Roster, _cx: BlockCx): BlockView
		if type(data) == "table" and type(data.main) == "table" then
			return {
				main = tern.ui.col({ data.main }),
				dock = if type(data.dock) == "table" then tern.ui.col({ data.dock }) else nil,
			}
		end
		return { main = tern.ui.col({ tern.ui.text({ tern.ui.span("Waiting for a Tern window to list the agents…", "muted") }) }) }
	end,

	-- A click on a row, a setting or a button, for the window half to act on.
	event = function(_roster: Roster, ev: UiEvent, _cx: BlockCx)
		if ev.ev ~= "action" or type(ev.act) ~= "string" then
			return
		end
		local prev = tern.kv.get(ACTION_KEY)
		local n = if type(prev) == "table" and type(prev.n) == "number" then prev.n + 1 else 1
		tern.kv.set(ACTION_KEY, { n = n, act = ev.act, value = if type(ev.value) == "string" then ev.value else "", at = os.time() })
	end,
})

tern.timer(0, tick)
