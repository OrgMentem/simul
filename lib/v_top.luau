--!strict
-- Lane counts and labels, the projects view's layers and the other-window
-- note (key `note`; CSS in top.css). The header itself is the one row
-- (lib/v_row.luau): since 0.93.0 the Mac and the phone draw the same row,
-- on top of a wide window and at the foot of a narrow one.

local C = require("./contracts")
local Facts = require("./facts")
local U = require("./ui")

local Top = {}


-- Lane names as the bar, the lane toggle and the lane headers show them.
Top.LABEL = { needs = "Needs you", working = "Working", idle = "Idle" } :: { [string]: string }

-- The lane of a closed window's agent (0.133.0).
function Top.background_lane(row: C.Background): C.Lane
	return if row.needs then "needs" elseif row.working then "working" else "idle"
end

-- The agents of closed windows the lanes show: another window's agents, so
-- all of them with `all_windows` on (user, 2026-11-16: the same rule as an
-- open window's), else only those a search found (`list` is the search's
-- then); the note counts the others.
function Top.background(ctx: C.ViewCtx, list: C.List?): { C.Background }
	if list == nil or (not ctx.settings.all_windows and ctx.matched_projects == nil) then
		return {}
	end
	return list.background or {}
end

-- Cards per lane: an agent with no crew and a crew card each count once, in
-- the lane they sit in, and so does each closed window's row the lanes show.
-- A crew member whose own lane differs from its card's lane is Top.spill.
function Top.counts(list: C.List?, background: { C.Background }?): { [string]: number }
	local out: { [string]: number } = { needs = 0, working = 0, idle = 0 }
	if list ~= nil then
		for _, agent in list.agents do
			if not agent.hidden_in_crew then out[agent.lane] += 1 end
		end
	end
	for _, row in background or {} do
		local lane = Top.background_lane(row)
		out[lane] += 1
	end
	return out
end

-- The agents that work inside a crew card of another lane (a crew in needs
-- you): the working lane shows them as `+N in crews`, since no card there
-- stands for them (user, 2026-11-23).
function Top.spill(list: C.List?): number
	local in_crews = if list ~= nil then list.facts.in_crews else nil
	return if in_crews ~= nil then in_crews.working else 0
end

export type Layer = { name: string, label: string, icon: string, title: string, on: boolean }

-- Layers add project facts only; each roster remembers its own choices.
-- The chips follow the layers' order (Facts.sources): yours, else Agents
-- and History, git, the layer providers that answered in id order
-- (docs/reference/layer-providers.md), forge where this machine can read
-- one (gh, a Forgejo token or a provider that fills it). Agents and
-- History are on until turned off. The chips live behind the layers button
-- (Top.layers, and the phone's floating button, lib/v_layer_sheet.luau).
function Top.layer_list(ctx: C.ViewCtx): { Layer }
	local layers = ctx.layers
	local on = ctx.ui.layers or {}
	local off: { [string]: boolean } = ctx.ui.layers_off or {}
	local out: { Layer } = {}
	for _, src in Facts.sources(layers, ctx.ui) do
		if not src.shown(layers) then continue end
		local is_on = if src.default_on then off[src.id] ~= true else on[src.id] == true
		table.insert(out, { name = src.id, icon = src.icon, title = src.title, label = src.label, on = is_on })
	end
	return out
end

-- The pivot (dev/composable-projects-view.md): what a projects card stands
-- for, cards by project or cards by layer (`pivot=project|layer`). Both rows
-- show it as one toggle in the lane toggle's look (user, 2026-11-21: "on
-- desktop, the projects/layers is not a toggle. it should look more like
-- mobile"): two halves, the lit one with its word, the other its icon, and
-- a tap anywhere switches to the other. The words are "by Area" and "by
-- Layer" (user, 2026-11-21), so the lit half never reads as the Layers
-- button beside it.
Top.PIVOTS = {
	{ id = "project", icon = "folder", title = "Cards by project", label = "by Area" },
	{ id = "layer", icon = "columns", title = "Cards by layer", label = "by Layer" },
}

-- The toggle's halves, its tap and its name. `lit` false (the phone's row
-- in Agents): no half is lit and the tap opens Projects as it was left.
-- `half`: the halves' classes.
function Top.pivot_toggle(ctx: C.ViewCtx, lit: boolean, half: string): ({ any }, string, string)
	local current = require("./v_projects").pivot(ctx)
	local other = if current == "layer" then "project" else "layer"
	local kids: { any } = {}
	for _, p in Top.PIVOTS do
		local on = lit and current == p.id
		table.insert(kids, U.div(half .. (if on then " is-on" else ""), { if on then U.text("ar-row-l", p.label, "l") else U.icon(p.icon) }, p.id))
	end
	local act = "pivot=" .. (if lit then other else current)
	local title = if not lit then "Projects" elseif other == "layer" then "Cards by layer" else "Cards by project"
	return kids, act, title
end

function Top.layers(ctx: C.ViewCtx): any
	local kids, act, title = Top.pivot_toggle(ctx, true, "ar-row-half ar-row-tab")
	local toggle = U.el("button", {
		-- Upper case: no provider id can take this key (Layers.valid_id).
		key = "Pivot",
		class = "ar-row-lane ar-row-tabs ar-row-pivot",
		title = title,
		attrs = { ["aria-label"] = title },
		actions = { click = act },
	}, kids)
	local chips: { any } = { if ctx.ui.search_open then U.keep_tap(toggle, act) else toggle }
	-- The layers button (lib/v_layer_sheet.luau): its chips stand in a
	-- column on the right; a chip's pen opens that layer's sheet. A phone
	-- has the floating button instead (top.css hides this row's set there).
	local count = 0
	for _, layer in Top.layer_list(ctx) do
		if layer.on then count += 1 end
	end
	table.insert(chips, U.el("button", {
		-- Upper case: no provider id can take this key (Layers.valid_id).
		key = "Layers",
		class = "ar-lchip is-lbutton" .. (if ctx.ui.layers_open then " is-on" else ""),
		title = "Layers: turn them on or off; a pen sets one's place and card",
		attrs = { ["aria-label"] = "Layers, " .. tostring(count) .. " on" },
		actions = { click = "layers=toggle" },
	}, { U.icon("layers"), U.text("ar-lchip-t", "Layers", "t"), U.text("ar-lchip-n", tostring(count), "n") }))
	return U.div("ar-layers", chips, "layers")
end

local function need_words(needs: number): string
	if needs == 1 then
		return "1 needs you"
	end
	return string.format("%d need you", needs)
end

-- The windows the note names: each other open window that has an agent that
-- needs you (from `facts.others`), and, while the lanes leave them out
-- (`all_windows` off), each closed window whose agents need you (from the
-- list's background rows). `closed`: a tap finds its agents (`w2`).
export type NoteWindow = { window: string, needs: number, bar: boolean, closed: boolean }
function Top.note_windows(ctx: C.ViewCtx): { NoteWindow }
	local out: { NoteWindow } = {}
	local list = ctx.list
	if list == nil then
		return out
	end
	for _, other in ctx.focus_others or list.facts.others do
		if other.needs > 0 then
			table.insert(out, { window = other.window, needs = other.needs, bar = other.bar, closed = false })
		end
	end
	if not ctx.settings.all_windows then
		local by: { [string]: NoteWindow } = {}
		for _, row in list.background or {} do
			if row.needs then
				local found = by[row.window]
				if found == nil then
					found = { window = row.window, needs = 0, bar = false, closed = true }
					by[row.window] = found
					table.insert(out, found)
				end
				found.needs += 1
			end
		end
	end
	return out
end

-- A closed window's name in the note: Tern's first window has the key "".
function Top.window_name(key: string): string
	return if key == "" then "The first window" else "Window " .. key
end

-- The search that finds a closed window's agents: Search.matches reads a
-- background row's window as `window:<key>` (the first window's key is "",
-- so it is `window:first`).
function Top.window_query(key: string): string
	return "window:" .. (if key == "" then "first" else key)
end

-- The other-window note (key `note`): a line for each window of
-- Top.note_windows, `Window 2: 1 needs you · open the roster there`, or for a
-- closed one `Window 3 is closed: 1 needs you · find its agents` (a tap runs
-- that search). Each roster lists only its own window's agents unless
-- `all_windows` is on, so this is the one sign of them. A window with
-- nothing that needs you has no line (user, 2026-11-04: "not sure if I need
-- to know?"), and no bar follower line either: a window with an empty queue
-- holds the bar only while no window has a longer one. Nil when no window
-- has a line.
function Top.note(ctx: C.ViewCtx): any?
	local lines: { any } = {}
	for _, w in Top.note_windows(ctx) do
		if w.closed then
			table.insert(lines, U.el("button", {
				key = "c" .. (if w.window == "" then "first" else w.window),
				class = "ar-note-l is-closed",
				title = "Find its agents",
				actions = { click = "find-window=" .. w.window },
			}, { U.text("", string.format("%s is closed: %s · find its agents", Top.window_name(w.window), need_words(w.needs)), "t") }))
		else
			table.insert(lines, U.text("ar-note-l", string.format("Window %s: %s · open the roster there", w.window, need_words(w.needs)), "w" .. w.window))
			if w.bar then
				table.insert(lines, U.text("ar-note-l is-bar", "The bar follows window " .. w.window, "bar" .. w.window))
			end
		end
	end
	if #lines == 0 then
		return nil
	end
	return U.div("ar-note", lines, "note")
end
return Top
