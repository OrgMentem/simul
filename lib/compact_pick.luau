--!strict
-- omp's compaction methods in a drawer of their own, for a small pane
-- (user, 2026-12-12). The phone's hold menu cannot hold them: Tern drew the
-- Compact context submenu off the iPhone's screen, and the methods as rows
-- of the menu filled its height, so the only tap outside it landed on the
-- rail and opened another card. The menu's "Compact context…" row opens
-- this drawer; Tern's modal backdrop takes a tap outside it, so that tap
-- only closes it. A pick goes the way the menu's `cmd` rows go.
--
-- State: `ui.compact_pick`, the pane whose methods show. Not saved.

local C = require("./contracts")
local Menus = require("./menus")
local U = require("./ui")

local M = {}

local function agent_of(list: C.List?, pane: number): C.Agent?
	for _, agent in if list ~= nil then list.agents else {} do
		if agent.pane == pane then return agent end
	end
	return nil
end

-- The drawer for `ui.compact_pick`, or nil. Nil also clears a pane that has
-- gone or no longer takes omp's commands.
function M.layer(ctx: C.ViewCtx): any?
	local ui = ctx.ui
	local pane = ui.compact_pick
	if pane == nil then return nil end
	local agent = agent_of(ctx.list, pane)
	if agent == nil or not Menus.takes_compact(agent) then
		ui.compact_pick = nil
		return nil
	end
	local id = tostring(pane)
	local head: { any } = { U.text("ar-cold-title", "Compact context", "t"),
		U.el("button", { key = "close", class = "ar-cold-x", title = "Close", actions = { click = "compact-pick=" } }, { U.icon("x") }) }
	local out: { any } = { U.div("ar-cold-head", head, "head") }
	if require("./after_dialog").waits(agent, "cmd") then
		table.insert(out, U.div("ar-cold-advice", { U.icon("clock"), U.text("ar-cold-advice-t", "Runs after you answer the question.", "t") }, "advice"))
	end
	local opts: { any } = {}
	for _, method in Menus.compact_choices(agent) do
		local command = if method.cmd == "handoff" then "/handoff" else "/" .. method.cmd
		table.insert(opts, U.el("button", { key = "m-" .. string.gsub(method.cmd, " ", "-"), class = "ar-cold-opt",
			actions = { click = "compact-go=" .. id .. ":" .. method.cmd } }, {
			U.div("ar-cold-opt-b", { U.div("ar-cold-opt-top", { U.text("ar-cold-opt-l", method.label, "l") }, "top"),
				U.text("ar-cold-opt-s", command, "s") }, "b"),
		}))
	end
	table.insert(out, U.div("ar-cold-opts", opts, "opts"))
	local touch = (ui.settings_cols or 100) <= 60 or (ui.settings_rows or 40) <= 22
	local props: any = {
		key = "compactpick", role = "ar.compactpick", size = "md", head = "",
		modal = true, actions = { outside = "compact-pick=" },
	}
	if touch then props.side = "bottom" else props.anchor = "center" end
	return U.node("col", nil, { U.div("ar-cold-layer", { U.node("overlay", props, { U.div("ar-cold-pop", out, "pop") }) }, "scrim") })
end

-- `compact-pick=<pane>` opens the drawer, `compact-pick=` closes it, and
-- `compact-go=<pane>:<command>` closes it and runs the method through
-- `run` (the roster's own `cmd`). True when the act was the drawer's.
function M.act(ui: C.Ui, act: string, value: string?, run: (string, string) -> ()): boolean
	if act == "compact-pick" then
		ui.compact_pick = tonumber(value)
		return true
	elseif act == "compact-go" then
		ui.compact_pick = nil
		if value ~= nil and string.match(value, "^%d+:.+$") ~= nil then run("cmd", value) end
		return true
	end
	return false
end

-- Escape closes an open drawer. True when it did.
function M.key(ui: C.Ui, key: any): boolean
	if ui.compact_pick == nil or type(key) ~= "table" or key.name ~= "escape" then return false end
	ui.compact_pick = nil
	return true
end

return M
