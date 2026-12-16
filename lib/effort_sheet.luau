--!strict
-- The thinking level sheet: a small pane's way to an omp agent's Effort
-- (user, 2026-12-16: "on the phone, make effort a single row that opens a
-- sheet like compact does"). The Mac's card menu has an Effort submenu; on a
-- small pane the menu has one "Effort…" row that opens this sheet. Tern
-- 0.9.58's phone shell kept a submenu on the screen but laid it over the
-- menu's own rows, and the iPhone app drew one off the screen (0.9.50,
-- lib/menus.luau add_compact).
--
-- A row a level (Menus.EFFORTS), the level the session is set to ticked; a
-- tap on another runs `effort-set` (lib/role_switch.luau presses omp's
-- thinking chord until the feed shows it) and closes the sheet. It wears
-- the compaction sheet's frame and rows (cold.css, compact.css): a bottom
-- drawer on a phone, in the middle elsewhere; a tap outside or Esc closes it.
--
-- State per roster ui: the pane whose sheet is open. Not saved.
local Menus = require("./menus")
local OmpKeys = require("./omp_keys")
local U = require("./ui")

local M = {}

local open: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any

local function agent_of(list: any, pane: number?): any
	for _, agent in if list ~= nil and pane ~= nil then list.agents else {} do
		if agent.pane == pane then return agent end
	end
	return nil
end

-- The sheet in the roster's layer, or nil. Nil also clears a sheet whose
-- agent has gone or no longer offers Effort (Menus.takes_effort).
function M.layer(ctx: any): any?
	local ui = ctx.ui_root or ctx.ui
	local pane = open[ui]
	if pane == nil then return nil end
	local agent = agent_of(ctx.list, pane)
	if agent == nil or not Menus.takes_effort(agent, OmpKeys.read(agent.omp_keys or ctx.omp_keys)) then
		open[ui] = nil
		return nil
	end
	local at = tostring(pane)
	local rows: { any } = {}
	for _, level in Menus.EFFORTS do
		local on = level == agent.effort_configured
		table.insert(rows, U.el("button", { key = "r-" .. level, class = "cpx-row" .. (if on then " is-on" else ""),
			actions = if on then nil else { click = "effort-go=" .. at .. ":" .. level } },
			{ U.div("cpx-top", { U.text("cpx-l", level, "l") }, "top"), U.div("cpx-tick", if on then { U.icon("check") } else {}, "tick") }))
	end
	local touch = (ui.settings_cols or 100) <= 60 or (ui.settings_rows or 40) <= 22
	local props: any = { key = "effortsheet", role = "ar.coldpop", size = "sm", head = "", modal = true, actions = { outside = "effort-close=" .. at } }
	if touch then props.side = "bottom" else props.anchor = "center" end
	return U.node("col", nil, { U.div("ar-cold-layer", { U.node("overlay", props, { U.div("ar-cold-pop cpx-pop", {
		U.div("ar-cold-head", { U.text("ar-cold-title", "Effort", "t") }, "head"),
		U.div("cpx-scroll", { U.div("cpx-rows", rows, "rows") }, "scroll"),
	}, "pop") }) }, "scrim") })
end

-- `effort-open=<pane>`, `effort-close=<pane>` and `effort-go=<pane>:<level>`
-- (closes the sheet, then the roster's `effort-set`). True when the act was
-- the sheet's.
function M.act(ui: any, act: string, value: string?, run: (string, string?) -> ()): boolean
	if act ~= "effort-open" and act ~= "effort-close" and act ~= "effort-go" then return false end
	local pane_text, level = string.match(value or "", "^(%d+):?([%w_%-]*)$")
	local pane = tonumber(pane_text)
	open[ui] = if act == "effort-open" and pane ~= nil then pane else nil
	if act == "effort-go" and pane ~= nil and level ~= nil and table.find(Menus.EFFORTS, level) ~= nil then
		run("effort-set", tostring(pane) .. ":" .. level)
	end
	return true
end

-- Esc closes the sheet. True when it did.
function M.key(ui: any, key: any): boolean
	if type(key) ~= "table" or key.name ~= "escape" or open[ui] == nil then return false end
	open[ui] = nil
	return true
end

return M
