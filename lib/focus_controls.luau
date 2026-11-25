--!strict
-- Design D controls. Decisions: focus_ui.luau header and dev/areas-focus-decisions.md.
-- Rendering reads only the roster projection and counts. The areas live in
-- the view menu's Areas tab (lib/view_menu.luau): find's eye opens it with
-- plain buttons; ⇥ in find opens it with keep-typing fields and a cursor
-- (`ui.focus_panel`), so the keys below drive it while find keeps the keyboard.
local U = require("./ui")
local C = require("./contracts")
local Identity = require("./focus_ui")
local Search = require("./search")
local NativeEdit = require("./native_edit")
local F = {}

function F.ready(ctx: any): boolean
	return ctx.focus_view ~= nil and ctx.focus_counts ~= nil
end

-- Whether ⇥ opened the menu's areas from find: its keys drive them.
function F.open(ctx: any): boolean
	return F.ready(ctx) and ctx.ui.search_open == true and ctx.ui.focus_panel == true and ctx.ui.layers_open == true
		and ctx.ui.sheet == nil and ctx.ui.page == nil
end

-- The focus file names areas, and none is known: a real fault (a rename or
-- a typo). A Focus mapped to no area is not one: it shows every agent by
-- design (dev/areas-focus-decisions.md 1; user, 2026-11-25: Sleep and Do
-- Not Disturb are left out on purpose).
function F.unresolved(view: any): boolean
	return view.follow ~= false and view.how == "domains" and (view.file.mapped or view.file.view) == nil and #(view.unknown or {}) > 0
end

local function mode(view: any): any
	if view.file.mode ~= nil then return Identity.mode_of(view.file.mode, view.file) end
	local names = view.file.direct or view.file.mapped or view.file.view or {}
	local label = if #names > 3 then names[1] .. ", " .. names[2] .. " +" .. tostring(#names - 2) else table.concat(names, ", ")
	return { name = label, tone = "neutral" }
end

local function follow_present(view: any): boolean
	return view.file.mode ~= nil or view.how == "domains"
end

-- Follow Focus always shows; with no Focus on it is dimmed (user,
-- 2026-11-24: "yes show it dimmed when no focus is on"), and while it is
-- the choice every agent shows until a Focus comes on. With follow_focus
-- off it is still a choice: picking it turns following back on (roster.luau;
-- 0.244.0, when Settings lost its switch).
function F.parts(view: any): ({ string }, string)
	return { "follow", "all", "choose" }, view.kind
end

function F.no_area(counts: any): boolean
	return counts.no_area.agents > 0 or #counts.no_area.projects > 0
end

local function words(view: any, counts: any): string
	if view.kind == "all" or (view.kind == "follow" and not follow_present(view)) then return "All" end
	if view.kind == "follow" then return mode(view).name end
	local names = {}
	for _, row in counts.areas do if row.in_view then table.insert(names, row.name) end end
	if #names == 0 then return "Choose" end
	if #names > 3 then return names[1] .. ", " .. names[2] .. " +" .. tostring(#names - 2) end
	return table.concat(names, ", ")
end
F.words = words

-- The eye's mark after its words: agents out of view that need you (their
-- count). A Focus that maps to no area gets no mark here: every agent shows,
-- so it is low risk (user, 2026-11-25: "i dont think it should be shown on
-- the navbar at all"); a line atop the menu's area list says it.
function F.marks(ctx: any): { any }
	if not F.ready(ctx) then return {} end
	if ctx.focus_counts.need > 0 then
		return { U.div("ar-fc-need", { U.icon("eye-off"), U.text("", tostring(ctx.focus_counts.need), "count") }, "need") }
	end
	return {}
end

-- `plain`: a button with its own tap (the menu opened from the eye, with no
-- keyboard); else a keep-typing field (⇥ from find).
local function control(key: string, class: string, label: string, act: string, kids: { any }, on: boolean?, plain: boolean?): any
	local node = U.el("button", {
		key = key, class = class, title = label,
		attrs = { ["aria-label"] = label, ["aria-pressed"] = if on ~= nil then tostring(on) else nil },
		actions = if plain then { click = act } else nil,
	}, kids)
	return if plain then node else U.keep_tap(node, act)
end

-- Why "Follow Focus" is dimmed, or nil. While it is the choice this stands
-- in place of the area rows, so the reason is seen at once (user,
-- 2026-11-25: "the hint text should be in place of the area list so users
-- know immediately why it's greyed"), with the how-to itself, not a pointer
-- to Settings (the user: "there's space there").
local function dim_reason(view: any): string?
	if follow_present(view) then return nil end
	if view.file.source ~= nil then return "No Focus is on, so every agent shows until one comes on." end
	if view.file.blocked == "denied" then
		return "Simul cannot read your Mac's Focus, so every agent shows. " .. Identity.FDA
	end
	return "No program reports your Focus yet, so every agent shows. Have " .. Identity.SCRIPT
end

local function info(view: any, counts: any): { string }
	local follow = view.follow ~= false
	local reason = if not follow then nil
		elseif view.how == "unmapped" then (view.file.mode or "Focus") .. " is mapped to no area, so every agent shows."
		elseif F.unresolved(view) then "The focus file names no known area. Every agent shows."
		else nil
	local out = {
		(if reason then reason .. " " else "") .. "Agents in no area always show.",
		if follow then "With \"Choose\" you pick areas by hand until the Focus changes or you pick \"Follow Focus\". A reload keeps them."
			else "You stopped following Focus, so \"All\" and \"Choose\" stay, also when Simul reloads. \"Follow Focus\" follows it again.",
	}
	if #counts.areas == 0 then table.insert(out, "Add an area in Settings › Projects to get area rows.") end
	return out
end

local function stack(projects: { any }, ctx: C.ViewCtx): any
	local kids = {}
	for i, project in projects do
		if i > 3 then break end
		local label = C.project_label(ctx.settings, project.name)
		local color = U.tile_color(project.name, ctx.settings, project.color)
		table.insert(kids, U.el("span", {
			key = "p" .. tostring(i), class = "ar-fc-tile is-c" .. tostring(color), title = label,
		}, { U.tile(project.name, ctx.logos, label, ctx.settings) }))
	end
	if #projects > 3 then table.insert(kids, U.text("ar-fc-more", "+" .. tostring(#projects - 3), "more")) end
	return U.div("ar-fc-stack", kids, "stack")
end

-- The areas' parts in the menu: the lens row (with ⓘ and Edit mapping at
-- its end) and the area rows in their scroller. `plain`: buttons with their
-- own taps; else keep-typing fields, with the cursor (`ui.focus_cursor`: 0
-- the lens, 1..n the rows, n + 1 Edit mapping).
function F.body(ctx: any, plain: boolean?): (any, any)
	local view, counts, ui = ctx.focus_view, ctx.focus_counts, ctx.ui
	local cur = if plain then nil else ui.focus_cursor
	local parts, lit = F.parts(view)
	local lens = {}
	for _, part in parts do
		local label = if part == "follow" then "Follow Focus" elseif part == "all" then "All" else "Choose"
		local kids = {}
		if part == "follow" then table.insert(kids, Identity.badge(mode(view), nil, ctx.focus_symbols)) end
		table.insert(kids, U.text("ar-fc-label", label, "label"))
		local dim = part == "follow" and not follow_present(view)
		table.insert(lens, control(part, "ar-fc-seg" .. (if part == lit then " is-on" else "") .. (if dim then " is-dim" else "") .. (if cur == 0 and part == lit then " is-cur" else ""),
			if dim then label .. " (no Focus is on)" else label, "focus-" .. part, kids, part == lit, plain))
	end
	local rows = {}
	local function row(data: any, index: number, none: boolean)
		local name = if none then "No area" else data.name
		table.insert(rows, control("r" .. tostring(index), "ar-fc-row" .. (if data.in_view then " is-on" else "") .. (if none then " is-none" else "") .. (if cur == index then " is-cur" else ""), name,
			if none then "focus-toggle-all" else "focus-area=" .. name, {
				U.div("ar-fc-check", if data.in_view then { U.icon("check") } else {}, "check"),
				U.text("ar-fc-area", name, "name"), stack(data.projects, ctx),
				U.text("ar-fc-count", if data.once_need > 0 then tostring(data.once_need) else "", "count"),
			}, data.in_view, plain))
	end
	local hint = if view.kind == "follow" then dim_reason(view) else nil
	if hint ~= nil then
		table.insert(rows, U.div("ar-fc-hint", { U.text("", hint, "t") }, "hint"))
	else
		for i, data in counts.areas do row(data, i, false) end
		if F.no_area(counts) then row(counts.no_area, #rows + 1, true) end
	end
	-- One quiet line atop the rows (user, 2026-11-25: "a simple text line
	-- at the top of the area list"): a focus file whose areas are all
	-- unknown, else what is out of view. It lies over the gap under the tabs
	-- and takes no height, so the menu keeps its size from tab to tab (user,
	-- 2026-11-25: "no new row of height"); in "All" the count squeezed the
	-- tabs on a phone.
	local note = if F.unresolved(view) then "Focus file names no known area: showing all areas"
		elseif counts.hidden > 0 then tostring(counts.hidden) .. (if counts.hidden == 1 then " agent" else " agents") .. " hidden"
			.. (if counts.need > 0 then " · " .. tostring(counts.need) .. (if counts.need == 1 then " needs" else " need") .. " you" else "")
		else nil
	local top_kids: { any } = {
		U.div("ar-fc-lens", lens, "lens"),
		-- ⓘ's text hangs from it (lib/info.luau), over the rows however far they scroll.
		require("./info").mark(ui, "areas", "About shown areas", info(view, counts), { keep = not plain }),
		control("map", "ar-fc-info ar-vm-map" .. (if cur == (if hint ~= nil then 0 else #rows) + 1 then " is-cur" else ""), "Edit mapping (Settings › Projects)", "fc-map", { U.icon("sliders") }, nil, plain),
	}
	if note then table.insert(top_kids, U.text("ar-fc-note", note, "note")) end
	-- Where following bites, the way out (user, 2026-11-25, design E of
	-- prototype/follow-focus): under the dimmed reason, and atop the rows
	-- when a Focus change ended your All or Choose (its button gives that
	-- view back). Both turn follow_focus off; Follow Focus turns it back on.
	-- Since 0.244.0 also as soon as an All or Choose is picked while
	-- following, quieter: it lasts only until the Focus changes, and the
	-- button keeps it (user, 2026-11-25: "do the small focus fix").
	-- Taps only: the keyboard cursor stays on the rows and Edit mapping.
	local stop = "Stop following Focus"
	if hint ~= nil then
		table.insert(rows, control("stop", "ar-btn ar-fc-stop", stop, "focus-stop", { U.icon("eye-off"), U.text("", stop, "t") }, nil, plain))
	elseif ctx.focus_ended ~= nil and view.kind == "follow" then
		local mode = ctx.focus_ended.mode
		table.insert(rows, 1, U.div("ar-fc-ended", {
			U.text("ar-fc-et", if mode ~= nil then mode .. " came on, so the view follows it." else "Your Focus ended, so the view follows Focus again.", "t"),
			control("stop", "ar-btn is-primary ar-fc-stop", stop, "focus-stop", { U.text("", stop, "t") }, nil, plain),
		}, "ended"))
	elseif view.follow ~= false and view.kind ~= "follow" then
		table.insert(rows, 1, U.div("ar-fc-ended", {
			U.text("ar-fc-et", (if view.kind == "all" then "Every agent shows" else "Your areas show") .. " until your Focus changes.", "t"),
			control("stop", "ar-btn ar-fc-stop", stop, "focus-stop", { U.text("", stop, "t") }, nil, plain),
		}, "keep"))
	end
	local top = U.div("ar-fc-top", top_kids, "top")
	local list = if plain then U.div("ar-fc-list", rows, "list") else U.keep_scroll("ar-fc-list", rows, "list", true)
	return top, list
end

-- The roster provides its existing action, field-focus and reveal paths.
-- No control mutates focus_override or focus_view.
function F.act(ctx: any, act: string, value: string?, n: number?, key: any, run: (string, string?, number?, any?) -> (), focus: (string?) -> ()): boolean
	if string.sub(act, 1, 3) ~= "fc-" then return false end
	if not F.ready(ctx) or ctx.ui.sheet ~= nil or ctx.ui.page ~= nil then return true end
	local ui = ctx.ui
	if act == "fc-open" then
		if F.open(ctx) then
			ui.focus_panel, ui.focus_cursor, ui.layers_open = nil, nil, nil
			focus(nil)
			return true
		end
		run("search", nil, nil, nil)
		ui.focus_panel, ui.focus_cursor = true, 0
		ui.layers_open, ui.vm_tab, ui.layer_edit, ui.vm_sort_open = true, "areas", nil, nil
		return true
	end
	-- The menu opened from the eye (no keyboard): only Edit mapping is a `fc-` act.
	if not F.open(ctx) and ui.layers_open == true then
		if act == "fc-map" then
			ui.layers_open = nil
			run("sheet-settings", "projects.focus", nil, nil)
		end
		return true
	end
	if not F.open(ctx) then return true end
	local counts = ctx.focus_counts
	local hinted = ctx.focus_view.kind == "follow" and dim_reason(ctx.focus_view) ~= nil
	local last = (if hinted then 0 else #counts.areas + (if F.no_area(counts) then 1 else 0)) + 1
	local cur = math.clamp(ui.focus_cursor or 0, 0, last)
	local function close()
		ui.focus_panel, ui.focus_cursor, ui.layers_open = nil, nil, nil
		focus(nil)
	end
	if act == "fc-close" then close()
	elseif act == "fc-map" then
		close(); run("sheet-settings", "projects.focus", nil, nil)
	elseif act == "fc-move" then
		ui.focus_cursor = (cur + (n or tonumber(value) or 1)) % (last + 1)
		focus(if ui.focus_cursor > 0 and ui.focus_cursor < last then require("./view_menu").areas_path(ui) .. ".r" .. tostring(ui.focus_cursor) else nil)
	elseif act == "fc-lens" then
		local parts, lit = F.parts(ctx.focus_view)
		local at = table.find(parts, lit) or 1
		local to = math.clamp(at + (n or tonumber(value) or 1), 1, #parts)
		if to ~= at then run("focus-" .. parts[to], nil, nil, nil) end
	elseif act == "fc-activate" then
		if cur == last then
			close(); run("sheet-settings", "projects.focus", nil, nil)
			return true
		elseif cur > #counts.areas then run("focus-toggle-all", nil, nil, nil)
		elseif cur > 0 then run("focus-area", counts.areas[cur].name, nil, nil) end
		if value == "close" then close() end
	elseif act == "fc-type" then
		close(); run("search-edit", nil, nil, key)
	end
	return true
end
-- Tern can send replacement text as a native edit instead of a key when
-- find has a selection. The panel owns that path too. Only ordinary text
-- closes the panel first and then reaches Native.event's search branch.
function F.native(ctx: any, ev: any, run: (string, string?, number?, any?) -> (), focus: (string?) -> ()): boolean
	if not F.open(ctx) then return false end
	if ev.id ~= Search.ROW then focus(nil); return true end
	if NativeEdit.apply(Search.buffer(ctx.ui).text, ev, true) == nil then return true end
	local text = ev.text or ""
	if text == "" and ev.from == ev.to then
		return true -- Leave Tern's selection intact for the next replacement.
	elseif text == " " then
		run("fc-activate", nil, nil, nil)
	elseif text == "e" then
		run("focus-toggle-all", nil, nil, nil)
	elseif text == "\n" or text == "\r" then
		run("fc-activate", "close", nil, nil)
	else
		run("fc-close", nil, nil, nil)
		return false
	end
	return true
end

return F
