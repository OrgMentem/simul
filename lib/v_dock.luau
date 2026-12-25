--!strict
-- The dock (CSS in sheets.css): the keys valid for the current focus (the
-- `when` of each lib/keys.luau row, decided by lib/route.luau) that the
-- `key_hints` setting still shows (lib/hints.luau: a learned key's hint goes,
-- and the foot row's own caps never repeat here), and at the left a notice
-- while one lasts. It never names the selected agent or session: the card
-- already shows its title and cache (user, 2026-11-06: the title in the
-- hint bar "is unnecessary"). `send` shows only while the selected agent's
-- draft has text. A row with an act is a click target; a row without one is
-- a cursor hint. With no hint and no notice the dock folds away
-- (`is-folded`). While the views' own hints are quiet (lib/hints.luau
-- `Hints.quiet`), the foot row draws the hints in its free middle instead
-- (`Dock.row`) and the dock keeps only a notice, so a new focus never
-- unfolds a line under the row and the row never moves. A narrow window's
-- row (640 px or less) has no free middle and shows none. A touch screen
-- (520 px wide or less, or 500 px high or less) has no dock: each verb is
-- on the card or the sheet, and the bar shows only while a notice lasts
-- (`has-notice`).

local C = require("./contracts")
local Hints = require("./hints")
local Keys = require("./keys")
local Route = require("./route")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Dock = {}

-- The KEYS rows whose `when` holds for `ctx`, for the focus under any open
-- sheet (the keys sheet marks them): Tern's own chords always, and Edit
-- spheres' keys alone while it owns the input.
function Dock.valid(ctx: C.ViewCtx): { Keys.Key }
	local editing = require("./v_spheres_edit").mode.get(ctx.ui) ~= nil
	local out: { Keys.Key } = {}
	for _, row in Keys do
		if row.scope == "global" or (editing and row.scope == "Edit spheres") then
			table.insert(out, row)
		end
	end
	if not editing then
		for _, row in Route.rows(Route.state(ctx), true) do
			table.insert(out, row)
		end
	end
	return out
end

-- The notice (`ui.notice`, a few seconds long), or nil when there is none.
local function live_notice(ctx: C.ViewCtx): string?
	local notice = ctx.ui.notice
	if notice ~= nil and notice.expires > ctx.now then
		return notice.text
	end
	return nil
end

-- The dock keeps its hints short: "lane (also ← →)" shows as "lane".
local function short(label: string): string
	local stripped = string.gsub(label, " %b()", "")
	return stripped
end

-- The hints that stay when the row is narrow; every other hint is `is-low` and
-- CSS hides it at 1100 px or less.
local HIGH: { [string]: boolean } = {
	send = true, jump = true, resume = true, reply = true, dismiss = true, unpark = true, ["leave-editor"] = true,
	["sheet-confirm"] = true, ["sheet-cancel"] = true, ["sheet-change"] = true, ["close-card"] = true,
	["sheet-keys"] = true, -- the header has no keys icon: `?` stays until it is learned
	["search-keep"] = true, ["search-clear"] = true,
	["new-next"] = true, ["new-back"] = true,
	["page-close"] = true, ["page-title"] = true, ["page-field-done"] = true, ["page-edit-close"] = true,
}

-- Whether CSS hides the row's hint at 1100 px or less (`is-low`).
local function is_low(row: Keys.Key): boolean
	return not (row.scope == "focus" or row.scope == "new agent sheet" or (row.act ~= nil and HIGH[row.act]))
end

-- `caps` false: no key cap (the send button outside the editor: ⌘⏎ only works
-- in the editor). `save`: a quick reply is being edited, so "change it" saves it.
local function hint(row: Keys.Key, index: number, caps: boolean, save: boolean): any
	local label = if save then "Save" else short(row.label)
	local children: { any } = {}
	if row.scope == "focus" and row.act == nil then
		local act = if row.keys[1] == "↑" then "fc-move" else "fc-lens"
		for n, cap in row.keys do
			local single = table.clone(row)
			single.keys = { cap }
			table.insert(children, U.el("button", {
				class = "ar-hint is-tap", actions = { click = act .. "=" .. (if n == 1 then "-1" else "1") },
			}, { U.keycap(single) }))
		end
		table.insert(children, U.text("ar-hint-t", label))
		return U.div("ar-hint", children, "h" .. index)
	end
	if caps then
		table.insert(children, U.keycap(row))
	end
	table.insert(children, U.text("ar-hint-t", label))
	local low = if is_low(row) then " is-low" else ""
	if row.act ~= nil then
		return U.el("button", { class = "ar-hint is-tap" .. low, key = "h" .. index, actions = { click = row.act } }, children)
	end
	return U.el("div", { class = "ar-hint" .. low, key = "h" .. index }, children)
end

-- `caps`: the hint shows its key (not the send button outside the editor,
-- where ⌘⏎ does not work, nor `?` from the spheres panel, where it types).
type Entry = { row: Keys.Key, index: number, caps: boolean }

-- The hints the dock draws for `ctx`, in order, and whether the views' own
-- hints are quiet (Hints.quiet: the Mac draws them in the foot row).
local function entries(ctx: C.ViewCtx, state: any): ({ Entry }, boolean)
	local out: { Entry } = {}
	local sheet = ctx.ui.sheet
	local mode = ctx.settings.key_hints
	local counts = Hints.counts(tern)
	-- Each fact once: the dock leaves out the keys an open sheet's own foot
	-- buttons already show with their caps (esc, ⏎).
	local dedupe = sheet ~= nil and sheet.kind ~= "new"
	for index, row in Route.rows(state) do
		if dedupe and sheet then
			if row.act == "sheet-cancel" then continue end
			if row.act == "sheet-change" and (sheet.kind == "sessions" or state.field ~= nil) then continue end
			if row.act == "sheet-confirm" and (sheet.kind ~= "restart" or #(Route.extra(sheet).targets or {}) > 0) then continue end
		end
		if Hints.keep(row, mode, counts) then
			table.insert(out, { row = row, index = index, caps = not (row.act == "send" and not state.editing) })
		end
	end
	if Route.holds(state, "focus-panel") then
		-- `?` types into search from the panel. Keep help reachable by click,
		-- without advertising a keyboard binding the panel does not have.
		for index, row in Keys do
			if row.act == "sheet-keys" then
				if Hints.keep(row, mode, counts) then
					table.insert(out, { row = row, index = index, caps = false })
				end
				break
			end
		end
	end
	return out, Hints.quiet(mode, counts)
end

-- The KEYS rows whose hint the dock shows now with its key cap, in sight
-- (not `is-low` in a pane of 1100 px or less): the ones a key press teaches
-- (lib/hints.luau `learn`).
function Dock.shown(ctx: C.ViewCtx): { Keys.Key }
	local out: { Keys.Key } = {}
	local small = string.find(C.pane_class((C.desk(ctx.ui))), "pw-1100", 1, true) ~= nil
	local list = entries(ctx, Route.state(ctx))
	for _, e in list do
		if e.caps and not (small and is_low(e.row)) then
			table.insert(out, e.row)
		end
	end
	return out
end

-- What an open sheet's layer adds to its class so that it ends above the foot
-- row, which stands on a dock with hints or a notice (top.css): `over-dock`,
-- and `over-low` when only `is-low` hints hold the dock up.
function Dock.under(ctx: C.ViewCtx): string
	-- Edit spheres draws no dock.
	if require("./v_spheres_edit").mode.get(ctx.ui) ~= nil then
		return ""
	end
	local list, quiet = entries(ctx, Route.state(ctx))
	if live_notice(ctx) ~= nil then
		return " over-dock"
	elseif quiet or #list == 0 then
		return ""
	end
	for _, e in list do
		if not is_low(e.row) then
			return " over-dock"
		end
	end
	return " over-dock over-low"
end

-- The hint nodes for `list`, and whether one stays at 1100 px or less.
local function nodes(state: any, list: { Entry }): ({ any }, boolean)
	local hints: { any } = {}
	local high = false
	for _, e in list do
		local row = e.row
		local save = row.act == "sheet-change" and state.field == "quick"
		table.insert(hints, hint(row, e.index, e.caps, save))
		high = high or not is_low(row)
	end
	return hints, high
end

-- The foot row's hints (lib/v_row.luau, in its fill) while the views' own
-- are quiet, else nil (the dock has them).
function Dock.row(ctx: C.ViewCtx): any?
	local state = Route.state(ctx)
	local list, quiet = entries(ctx, state)
	if not quiet or #list == 0 then
		return nil
	end
	return U.div("ar-hints", (nodes(state, list)), "hints")
end

-- The dock node.
function Dock.render(ctx: C.ViewCtx): any
	local state = Route.state(ctx)
	local list, quiet = entries(ctx, state)
	local kit = (ctx.ui :: any).arena_kit == true and ctx.ui.view == "projects" and ctx.ui.page == nil and ctx.ui.sheet == nil
	local hints, high = nodes(state, if quiet or kit then {} else list)
	local notice = live_notice(ctx)
	local children: { any } = {}
	if notice ~= nil then
		table.insert(children, U.div("ar-dock-summary is-notice", { U.el("span", { class = "ar-dock-notice", text = notice, title = notice }) }, "summary"))
	end
	table.insert(children, U.div("ar-fill", nil, "fill"))
	table.insert(children, U.div("ar-hints", hints, "hints"))
	-- No hint and no notice: the dock folds away; with only `is-low` hints
	-- (`is-low-only`) it folds where CSS hides them (sheets.css, 1100 px).
	local class = (if notice ~= nil then "ar-dock has-notice" else "ar-dock") .. C.pane_class((C.desk(ctx.ui)))
		.. (if notice ~= nil then "" elseif #hints == 0 then " is-folded" elseif not high then " is-low-only" else "")
		.. (if require("./tour").dims(ctx.ui) then " is-toured" else "")
	local bar = U.div(class, children, "bar")
	return U.node("col", nil, { bar })
end

return Dock
