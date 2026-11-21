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

-- Agents per lane, from the agents themselves (the lane counts of the facts add
-- up to the same numbers), and the closed windows' rows the lanes show.
function Top.counts(list: C.List?, background: { C.Background }?): { [string]: number }
	local out: { [string]: number } = { needs = 0, working = 0, idle = 0 }
	if list ~= nil then
		for _, agent in list.agents do
			out[agent.own_lane or agent.lane] += 1
		end
	end
	for _, row in background or {} do
		local lane = Top.background_lane(row)
		out[lane] += 1
	end
	return out
end

local LAYERS = {
	{ "git", "branch", "Branch, changed files, commits to push", "Git" },
	{ "forge", "merge", "Open pull requests and issues", "Forge" },
	{ "repos", "folder", "Repositories without a project card", "Repos" },
}

export type Layer = { name: string, label: string, icon: string, title: string, on: boolean }

-- Layers add project facts only; each roster remembers its own choices.
-- Agents and History come first, then git, the layer providers that
-- answered in id order (docs/reference/layer-providers.md), forge where
-- this machine can read one (gh, a Forgejo token or a provider that fills
-- it), repos. The chips live behind the layers button (Top.layers, and the
-- phone's floating button, lib/v_layer_sheet.luau).
function Top.layer_list(ctx: C.ViewCtx): { Layer }
	local layers = ctx.layers
	local on = ctx.ui.layers or {}
	local off: { [string]: boolean } = ctx.ui.layers_off or {}
	local out: { Layer } = {}
	-- Agents and History lead the chips, on until turned off.
	table.insert(out, { name = "agents", icon = Facts.AGENTS.icon, title = Facts.AGENTS.title, label = Facts.AGENTS.label, on = off.agents ~= true })
	table.insert(out, { name = "history", icon = Facts.HISTORY.icon, title = Facts.HISTORY.title, label = Facts.HISTORY.label, on = off.history ~= true })
	for _, spec in LAYERS do
		if spec[1] == "forge" then
			for _, p in if layers ~= nil then layers.providers else {} do
				table.insert(out, { name = p.id, icon = p.icon, title = p.title, label = p.label, on = on[p.id] == true })
			end
			if layers == nil or not layers.have.forge then
				continue
			end
		end
		table.insert(out, { name = spec[1], icon = spec[2], title = spec[3], label = spec[4], on = on[spec[1]] == true })
	end
	return out
end

-- The pivot (dev/composable-projects-view.md): what a projects card stands
-- for, cards by project or cards by layer (`pivot=project|layer`). Each is
-- an icon chip, the current one lit; the narrow row's lane toggle has the
-- same pair (lib/v_row.luau).
Top.PIVOTS = {
	{ id = "project", icon = "folder", title = "Cards by project", label = "Projects" },
	{ id = "layer", icon = "columns", title = "Cards by layer", label = "Layers" },
}

function Top.layers(ctx: C.ViewCtx): any
	local chips: { any } = {}
	local current = require("./v_projects").pivot(ctx)
	for _, p in Top.PIVOTS do
		local act = "pivot=" .. p.id
		local node = U.el("button", {
			-- Upper case: no provider id can take this key (Layers.valid_id).
			key = "Pivot-" .. p.id,
			class = "ar-lchip is-pivot" .. (if current == p.id then " is-on" else ""),
			title = p.title,
			attrs = { ["aria-label"] = p.title },
			actions = { click = act },
		}, { U.icon(p.icon) })
		table.insert(chips, if ctx.ui.search_open then U.keep_tap(node, act) else node)
	end
	-- The layers button (lib/v_layer_sheet.luau): its chips hang under it in
	-- a popover; a chip's pen opens that layer's sheet. A phone has the
	-- floating button instead (top.css hides this row's set there).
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
