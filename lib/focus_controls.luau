--!strict
-- Design D controls. Decisions: focus_ui.luau header and dev/areas-focus-decisions.md.
-- Rendering reads only the roster projection and counts. The panel owns no view.
local U = require("./ui")
local C = require("./contracts")
local Identity = require("./focus_ui")
local Search = require("./search")
local NativeEdit = require("./native_edit")
local F = {}

function F.ready(ctx: any): boolean
	return ctx.settings.domain_focus == true and ctx.focus_view ~= nil and ctx.focus_counts ~= nil
end

function F.open(ctx: any): boolean
	return F.ready(ctx) and ctx.ui.search_open == true and ctx.ui.focus_panel == true and ctx.ui.sheet == nil and ctx.ui.page == nil
end

function F.unresolved(view: any): boolean
	return view.how == "unmapped" or (view.how == "domains" and view.file.view == nil and #(view.unknown or {}) > 0)
end

local function mode(view: any): any
	if view.file.mode ~= nil then return Identity.mode_of(view.file.mode, view.file) end
	local names = view.file.direct or view.file.view or {}
	local label = if #names > 3 then names[1] .. ", " .. names[2] .. " +" .. tostring(#names - 2) else table.concat(names, ", ")
	return { name = label, icon = Identity.GLYPH, tone = "neutral" }
end

local function follow_present(view: any): boolean
	return view.file.mode ~= nil or view.how == "domains"
end

function F.parts(view: any): ({ string }, string)
	return if follow_present(view) then { "follow", "all", "choose" } else { "all", "choose" },
		if view.kind == "follow" and not follow_present(view) then "all" else view.kind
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

function F.scope(ctx: any): any?
	if not F.ready(ctx) then return nil end
	local counts, view, ui = ctx.focus_counts, ctx.focus_view, ctx.ui
	if ui.search_open ~= true and counts.hidden == 0 then return nil end
	local label = words(view, counts)
	local all = view.kind == "all" or (view.kind == "follow" and not follow_present(view))
	local identity = mode(view)
	if view.kind == "choose" then identity.tone = "neutral" end
	local kids = {
		if all then U.div("ar-fc-eye", { U.icon("eye") }, "badge") else Identity.badge(identity),
		U.text("ar-fc-name", label, "name"),
	}
	if view.kind == "follow" and F.unresolved(view) then
		table.insert(kids, U.div("ar-fc-warning", { U.icon("warn") }, "warning"))
	elseif counts.need > 0 then
		table.insert(kids, U.div("ar-fc-need", { U.icon("eye-off"), U.text("", tostring(counts.need), "count") }, "need"))
	end
	table.insert(kids, U.icon(if F.open(ctx) then "chev-up" else "chev"))
	local button = U.el("button", {
		key = "scope", class = "ar-fc-scope" .. (if counts.need > 0 then " has-need" else "") .. (if F.open(ctx) then " is-on" else ""),
		title = "Areas: " .. label,
		attrs = { ["aria-label"] = "Areas: " .. label, ["aria-expanded"] = tostring(F.open(ctx)), ["aria-haspopup"] = "dialog" },
	}, kids)
	-- Even at rest the finger lands on a field: opening search raises the keyboard.
	return U.keep_tap(button, "fc-open")
end

local function control(key: string, class: string, label: string, act: string, kids: { any }, on: boolean?): any
	return U.keep_tap(U.el("button", {
		key = key, class = class, title = label,
		attrs = { ["aria-label"] = label, ["aria-pressed"] = if on ~= nil then tostring(on) else nil },
	}, kids), act)
end

local function info(view: any): string
	local reason = if view.how == "unmapped" then (view.file.mode or "Focus") .. " maps to no area. Every agent shows."
		elseif F.unresolved(view) then "The focus file names no known area. Every agent shows."
		elseif not follow_present(view) then "No Focus is set. \"All\" shows every agent."
		else "The checks show the areas that this roster shows."
	return reason .. " Agents in no area always show. With \"Choose\" you pick this roster's areas by hand. The choice ends when the Focus or the focus file's areas change, when you go back to \"Follow Focus\", when you turn off \"Show areas (experimental)\", or when Simul reloads. Add an area in Settings › Areas to get area rows."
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

function F.panel(ctx: any): any?
	if not F.open(ctx) then return nil end
	local view, counts, ui = ctx.focus_view, ctx.focus_counts, ctx.ui
	local cur = ui.focus_cursor
	local parts, lit = F.parts(view)
	local lens = {}
	for _, part in parts do
		local label = if part == "follow" then "Follow Focus" elseif part == "all" then "All" else "Choose"
		local kids = {}
		if part == "follow" then table.insert(kids, Identity.badge(mode(view))) end
		table.insert(kids, U.text("ar-fc-label", label, "label"))
		if part == "follow" and F.unresolved(view) then table.insert(kids, U.div("ar-fc-warning", { U.icon("warn") }, "warning")) end
		if part == "all" and counts.hidden > 0 then
			table.insert(kids, U.div("ar-fc-hidden", { U.icon("eye-off"), U.text("", tostring(counts.hidden), "count") }, "hidden"))
		end
		table.insert(lens, control(part, "ar-fc-seg" .. (if part == lit then " is-on" else "") .. (if cur == 0 and part == lit then " is-cur" else ""), label, "focus-" .. part, kids, part == lit))
	end
	local top = U.div("ar-fc-top", {
		U.div("ar-fc-lens", lens, "lens"),
		control("info", "ar-fc-info" .. (if ui.focus_info then " is-on" else ""), "About shown areas", "fc-info", { U.icon("info") }, ui.focus_info == true),
	}, "top")
	local rows = {}
	local function row(data: any, index: number, none: boolean)
		local name = if none then "No area" else data.name
		table.insert(rows, control("r" .. tostring(index), "ar-fc-row" .. (if data.in_view then " is-on" else "") .. (if none then " is-none" else "") .. (if cur == index then " is-cur" else ""), name,
			if none then "focus-toggle-all" else "focus-area=" .. name, {
				U.div("ar-fc-check", if data.in_view then { U.icon("check") } else {}, "check"),
				U.text("ar-fc-area", name, "name"), stack(data.projects, ctx),
				U.text("ar-fc-count", if data.once_need > 0 then tostring(data.once_need) else "", "count"),
			}, data.in_view))
	end
	for i, data in counts.areas do row(data, i, false) end
	if F.no_area(counts) then row(counts.no_area, #rows + 1, true) end
	local body = {}
	if ui.focus_info then table.insert(body, U.text("ar-fc-note", info(view), "info")) end
	for _, node in rows do table.insert(body, node) end
	return U.el("div", { key = "focus-panel", class = "ar-fc-panel", attrs = { role = "dialog", ["aria-label"] = "Areas" } }, {
		U.tap_field("ar-keep-back", "keep-stay"),
		top,
		U.keep_scroll("ar-fc-list", body, "list", true),
		control("foot", "ar-fc-foot" .. (if cur == #rows + 1 then " is-cur" else ""), "Settings › Focus", "fc-map", {
			U.icon("sliders"), U.text("ar-fc-area", "Edit mapping", "label"), U.icon("arrow-right"),
		}),
	})
end

function F.scrim(ctx: any): any?
	if not F.open(ctx) then return nil end
	return control("focus-scrim", "ar-fc-scrim", "Close areas", "fc-close", {})
end

-- The roster provides its existing action, field-focus and reveal paths.
-- No control mutates focus_override or focus_view.
function F.act(ctx: any, act: string, value: string?, n: number?, key: any, run: (string, string?, number?, any?) -> (), focus: (string?) -> ()): boolean
	if string.sub(act, 1, 3) ~= "fc-" then return false end
	if not F.ready(ctx) or ctx.ui.sheet ~= nil or ctx.ui.page ~= nil then return true end
	local ui = ctx.ui
	if act == "fc-open" then
		local was = F.open(ctx)
		run("search", nil, nil, nil)
		ui.focus_panel, ui.focus_cursor, ui.focus_info = not was, 0, nil
		return true
	end
	if not F.open(ctx) then return true end
	local counts = ctx.focus_counts
	local last = #counts.areas + (if F.no_area(counts) then 1 else 0) + 1
	local cur = math.clamp(ui.focus_cursor or 0, 0, last)
	local function close()
		ui.focus_panel, ui.focus_info, ui.focus_cursor = nil, nil, nil
		focus(nil)
	end
	if act == "fc-close" then close()
	elseif act == "fc-info" then ui.focus_info = not ui.focus_info
	elseif act == "fc-map" then
		close(); run("sheet-settings", nil, nil, nil); run("settings-page", "4", nil, nil)
	elseif act == "fc-move" then
		ui.focus_cursor = (cur + (n or tonumber(value) or 1)) % (last + 1)
		focus(if ui.focus_cursor > 0 and ui.focus_cursor < last then "main.app.row.find.focus-panel.list.inner.r" .. tostring(ui.focus_cursor) else nil)
	elseif act == "fc-lens" then
		local parts, lit = F.parts(ctx.focus_view)
		local at = table.find(parts, lit) or 1
		local to = math.clamp(at + (n or tonumber(value) or 1), 1, #parts)
		if to ~= at then run("focus-" .. parts[to], nil, nil, nil) end
	elseif act == "fc-activate" then
		if cur == last then
			close(); run("sheet-settings", nil, nil, nil); run("settings-page", "4", nil, nil)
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
