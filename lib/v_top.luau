--!strict
-- Lane counts and labels, the projects view's layers and the other-window
-- note (key `note`; CSS in top.css). The header itself is the one row
-- (lib/v_row.luau): since 0.93.0 the Mac and the phone draw the same row,
-- on top of a wide window and at the foot of a narrow one.

local C = require("./contracts")
local Facts = require("./facts")
local Nav = require("./navrow")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Top = {}


-- Lane names as the bar, the lane toggle and the lane headers show them.
Top.LABEL = { needs = "Needs you", working = "Working", idle = "Idle" } :: { [string]: string }

-- Why a view is empty while agents run outside the shown spheres.
function Top.hidden_note(hidden: number): string
	return U.plural(hidden, "agent is", "agents are") .. " hidden. The eye beside Find shows them"
end

-- The lane of a closed window's agent (0.133.0).
function Top.background_lane(row: C.Background): C.Lane
	return if row.needs then "needs" elseif row.working then "working" else "idle"
end

-- The agents of closed windows the lanes show: another window's agents, so
-- all of them with `all_windows` on (user, 2026-11-16: the same rule as an
-- open window's), else only those a search found (`list` is the search's
-- then); the note counts the others. A row whose close waits for its undo
-- time (ctx.held, lib/close_undo.luau) is out, as a card leaves its lane.
function Top.background(ctx: C.ViewCtx, list: C.List?): { C.Background }
	if list == nil or (not ctx.settings.all_windows and ctx.matched_projects == nil) then
		return {}
	end
	local rows = list.background or {}
	local held = ctx.held
	if held == nil then return rows end
	local out = {}
	for _, row in rows do
		if held[row.pane] == nil then table.insert(out, row) end
	end
	return out
end

-- The closed windows' rows past LIMIT.background, by lane, where the lanes
-- show those rows: none under a search, which cannot look at them.
function Top.background_more(ctx: C.ViewCtx, list: C.List?): { [string]: number }?
	if list == nil or not ctx.settings.all_windows or ctx.matched_projects ~= nil then
		return nil
	end
	return list.background_more :: any
end

-- Cards per lane: an agent with no crew and a crew card each count once, in
-- the lane they sit in, and so does each closed window's row the lanes show.
-- A crew member whose own lane differs from its card's lane is Top.spill.
function Top.counts(list: C.List?, background: { C.Background }?, more: { [string]: number }?): { [string]: number }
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
	for lane, n in more or {} do
		out[lane] += n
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
-- The chips follow the layers' order (Facts.sources): yours, else Agents,
-- git, the layer providers that answered in id order
-- (docs/reference/layer-providers.md), Health, Context, forge where this
-- machine can read one (gh, a Forgejo token or a provider that fills it).
-- Agents is on until turned off. The chips live behind the layers button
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

-- The pivot selects cards by project or by layer (`pivot=project|layer`).
-- Both rows use a two-part toggle like the lane toggle. The active half
-- shows its word and the other half shows its icon. A tap anywhere
-- switches the pivot. "By project" and "By layer" distinguish this toggle
-- from the Layers button. A narrow phone row uses the `short` labels.
Top.PIVOTS = {
	{ id = "project", icon = "folder", title = "Cards by project", label = "By project", short = "Project" },
	{ id = "layer", icon = "columns", title = "Cards by layer", label = "By layer", short = "Layer" },
}

-- A lit half's words, or its icon when they have no room (top.css
-- `.ar-row-fit`; user, 2026-12-04: "omit text labels on the active toggle
-- when no space, and show active icon instead").
function Top.fit(words: { any }, icon: any): any
	local kids = table.clone(words)
	table.insert(kids, U.div("ar-row-fi", { icon }, "fi"))
	return U.div("ar-row-fit", kids, "fit")
end

-- The toggle's halves, its tap and its name. `lit` false (the phone's row
-- in Agents): no half is lit and the tap opens Projects as it was left.
-- `half`: the halves' classes; `pill`: the lit pill's name (U.pill), unique
-- among the three toggles that show the pivot.
function Top.pivot_toggle(ctx: C.ViewCtx, lit: boolean, half: string, pill: string): ({ any }, string, string)
	local current = require("./v_projects").pivot(ctx)
	local other = if current == "layer" then "project" else "layer"
	local kids: { any } = {}
	for _, p in Top.PIVOTS do
		local on = lit and current == p.id
		local words: { any } = if on
			then { Top.fit({ U.text("ar-row-l ar-row-wl", p.label, "l"), U.text("ar-row-l ar-pv-s", p.short, "s") }, U.icon(p.icon)) }
			else { U.icon(p.icon) }
		-- Unlit, the pill waits unseen on the pivot a tap opens (U.pill).
		if current == p.id then table.insert(words, 1, U.pill(pill, not lit)) end
		table.insert(kids, U.div(half .. (if on then " is-on" else ""), words, p.id))
	end
	local act = "pivot=" .. (if lit then other else current)
	local title = if not lit then "Projects" elseif other == "layer" then "Cards by layer" else "Cards by project"
	return kids, act, title
end

function Top.arena_act(page: string): string
	return "view-" .. page
end

function Top.layers(ctx: C.ViewCtx): any
	local toggle = Nav.arena_button(if (ctx.ui :: any).arena_kit then "kit" else "projects", true, false, Top.arena_act)
	-- The layers themselves live in the view menu behind find's layers
	-- button (lib/view_menu.luau), which has this toggle too.
	return U.div("ar-layers", { if ctx.ui.search_open then U.keep_tap(toggle, toggle.p.actions.click) else toggle }, "layers")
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
			if row.needs and (ctx.held == nil or ctx.held[row.pane] == nil) then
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
			table.insert(lines, U.text("ar-note-l", string.format("Window %s: %s · open Simul there", w.window, need_words(w.needs)), "w" .. w.window))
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
