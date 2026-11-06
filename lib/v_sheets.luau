--!strict
-- The layer (CSS in sheets.css): one sheet at a time over a scrim. Kinds
-- (Contracts SheetKind): settings, keys (rows from lib/keys.luau), restart,
-- close, interrupt, new agent, the session explorer (lib/v_sessions.luau).
--
-- Custom sheets use `layer.scrim.sheet.body`; settings inserts `content`
-- before `body` for its page tabs (Contracts.path_sheet_row). Close,
-- interrupt and restart name what they act on and start on Cancel. Clicks
-- reach the sheet without pointer-events overrides (Tern 0.9.6 and later).
--
-- A text field inside a sheet is an `editor` node under a keyed wrapper:
-- `body.row-<n>.r.label.editor` and `body.row-<n>.r.prompt.editor` (a quick
-- reply's button text and prompt in settings), `body.row-<n>.r.logo.editor`
-- (a project's logo path in settings). The inline new-agent form uses
-- `main.app.new.body.path.editor` and `main.app.new.body.prompt.editor`.
-- `Sheets.field_path` names the focus target; `parse_focus` reads its event.

local C = require("./contracts")
local Keys = require("./keys")
local Dock = require("./v_dock")
local Images = require("./images")
local Model = require("./model")
local Projects = require("./v_projects")
local Route = require("./route")
local Sessions = require("./v_sessions")
local TextEdit = require("./textedit")
local U = require("./ui")

local Sheets = {}

export type Setting = { name: string, label: string, hint: string, default: boolean | string }

-- The settings rows. The values live in `tern.kv` `settings` (the window
-- writes them); the labels and hints live here with the sheet.
Sheets.SETTINGS = {
	{ name = "toast_waiting", label = "toast when an agent waits for input", hint = "names the agent and its project; never for the pane you are looking at", default = true },
	{ name = "toast_finished", label = "toast when an agent finishes or fails a turn", hint = "only when Tern did not announce the turn itself", default = true },
	{ name = "show_idle", label = "show the idle count in the status line", hint = "the needs you and working counts always show while an agent is open", default = true },
	{ name = "sound", label = "sound when an agent needs you", hint = "plays with each notice: Glass on macOS, pw-play or paplay on Linux; one window plays it", default = false },
	{ name = "export", label = "write attention.json for the SketchyBar item and the hotkey", hint = "one window writes the agent to go to first and when its cache dies; the bar item and the Hammerspoon hotkey read it", default = false },
	{ name = "stack", label = "stack idle above fleet in one column", hint = "on a wide window, so the other lanes get more width; a narrower window always stacks them", default = true },
	{ name = "all_windows", label = "list the agents of every Tern window", hint = "each window has its own sessions; with this on every roster lists the agents of all windows (a tag names the other window) and acts on them", default = false },
	{ name = "quiet", label = "quiet carousel: other lanes show headers only while a card is open", hint = "the open card's lane is a carousel either way; with this on the cards of the other lanes also shrink to their headers and fade", default = false },
	{ name = "return_key", label = "Return key", hint = "Auto: ⏎ sends on the Mac, adds a line on the phone", default = "auto" },
	{ name = "card_style", label = "Working card", hint = "an open working card. Tabs: one part at a time; Stream: folded lines, as Tern folds tool calls; Rows: a label and one line each", default = "tabs" },
} :: { Setting }

local SCOPE_NAMES: { [string]: string } = {
	views = "both views",
	agents = "agents view",
	projects = "projects view",
	cards = "an open card (both views)",
	editor = "reply editor",
}

-- Lookups ---------------------------------------------------------------------------

local function find_agent(list: C.List?, pane: number?): C.Agent?
	if list == nil or pane == nil then
		return nil
	end
	for _, agent in list.agents do
		if agent.pane == pane then
			return agent
		end
	end
	return nil
end

local function basename(path: string): string
	return string.match(path, "([^/]+)/*$") or path
end

-- The projects the settings sheet offers a logo path for (user, 2026-11-01:
-- "a path per project in settings"): each named project with agents now and
-- each one with a path saved, by name, at most LIMIT.logos. Their rows come
-- after the quick replies (Sheets.LOGO_ROW + k).
function Sheets.logo_names(ctx: C.ViewCtx): { string }
	local seen: { [string]: boolean } = {}
	local out: { string } = {}
	if ctx.list ~= nil then
		for _, project in Model.projects(ctx.list, ctx.now) do
			if project.name ~= "" and not seen[project.name] then
				seen[project.name] = true
				table.insert(out, project.name)
			end
		end
	end
	for name in ctx.settings.logos or {} do
		if not seen[name] then
			seen[name] = true
			table.insert(out, name)
		end
	end
	table.sort(out, function(a: string, b: string): boolean
		local la, lb = string.lower(a), string.lower(b)
		return if la == lb then a < b else la < lb
	end)
	while #out > C.LIMIT.logos do
		table.remove(out)
	end
	return out
end

-- The settings rows before the first logo row: the toggles and the quick replies.
Sheets.LOGO_ROW = #Sheets.SETTINGS + C.LIMIT.quick + C.LIMIT.steer

Sheets.PAGES = { "General", "Replies", "Logos" }

function Sheets.page(sheet: C.Sheet): number
	return Route.extra(sheet).page or 1
end

function Sheets.page_bounds(ctx: C.ViewCtx): (number, number)
	local sheet = ctx.ui.sheet
	local page = if sheet ~= nil then Sheets.page(sheet) else 1
	if page == 2 then return #Sheets.SETTINGS + 1, Sheets.LOGO_ROW end
	if page == 3 then return Sheets.LOGO_ROW + 1, Sheets.LOGO_ROW + #Sheets.logo_names(ctx) end
	return 1, #Sheets.SETTINGS
end

function Sheets.select_page(ctx: C.ViewCtx, page: number)
	local sheet = ctx.ui.sheet
	if sheet == nil or sheet.kind ~= "settings" then return end
	Route.extra(sheet).page = (page - 1) % #Sheets.PAGES + 1
	sheet.sel = Sheets.page_bounds(ctx)
end

local function row_for(act: string, when: string): Keys.Key?
	for _, row in Keys do
		if row.act == act and row.when == when then
			return row
		end
	end
	return nil
end

export type Dir = { cwd: string, project: string, count: number, agents: { C.Agent } }

-- The project directories of the list's agents, most agents first.
function Sheets.dirs(list: C.List?): { Dir }
	local out: { Dir } = {}
	if list == nil then
		return out
	end
	local by_cwd: { [string]: Dir } = {}
	for _, agent in list.agents do
		if agent.cwd ~= "" then
			local entry = by_cwd[agent.cwd]
			if entry == nil then
				local created: Dir = { cwd = agent.cwd, project = if agent.project ~= "" then agent.project else basename(agent.cwd), count = 1, agents = { agent } }
				by_cwd[agent.cwd] = created
				table.insert(out, created)
			else
				entry.count += 1
				table.insert(entry.agents, agent)
			end
		end
	end
	table.sort(out, function(a: Dir, b: Dir): boolean
		if a.count ~= b.count then
			return a.count > b.count
		end
		local la, lb = string.lower(a.project), string.lower(b.project)
		if la ~= lb then
			return la < lb
		end
		return a.cwd < b.cwd
	end)
	return out
end

-- The new-agent sheet. With a directory it starts on the prompt; else on the
-- project rows, or on the directory field when the list has no project.
function Sheets.new_sheet(list: C.List?, cwd: string?): C.Sheet
	local sheet = Route.sheet("new")
	local extra = Route.extra(sheet)
	local path: any = { text = "", cursor = 0 }
	local prompt: any = { text = "", cursor = 0 }
	local dirs = Sheets.dirs(list)
	if cwd ~= nil and cwd ~= "" then
		TextEdit.set(path, cwd)
		for i, dir in dirs do
			if dir.cwd == cwd then
				sheet.sel = i
			end
		end
		extra.field = "prompt"
	elseif #dirs == 0 then
		extra.field = "path"
	end
	extra.form = { path = path, prompt = prompt }
	return sheet
end

-- How many rows the open sheet's cursor moves over (0 when none is open).
function Sheets.rows(ctx: C.ViewCtx): number
	local sheet = ctx.ui.sheet
	if sheet == nil then
		return 0
	elseif sheet.kind == "settings" then
		return Sheets.LOGO_ROW + #Sheets.logo_names(ctx)
	elseif sheet.kind == "new" then
		return #Sheets.dirs(ctx.list)
	elseif sheet.kind == "sessions" then
		return Sessions.rows(ctx, sheet)
	end
	return 0
end

-- The node to focus for the sheet's active text field, or nil.
function Sheets.field_path(sheet: C.Sheet): string?
	local extra = Route.extra(sheet)
	local field = extra.field
	if field == "quick" then
		return C.path_sheet_row(sheet.sel, sheet.kind) .. ".r." .. (extra.part or "label") .. ".editor"
	elseif field == "logo" then
		return C.path_sheet_row(sheet.sel, sheet.kind) .. ".r.logo.editor"
	elseif field == "path" then
		return "main.app.new.body.path.editor"
	elseif field == "prompt" then
		return "main.app.new.body.prompt.editor"
	end
	return nil
end

-- A focus event's node id: which sheet field it names ("quick" with its slot
-- and its part, "label" or "prompt"; "logo" with its row; "path" or
-- "prompt"), or nil for any other node.
function Sheets.parse_focus(id: string): (string?, number?, string?)
	local row, part = string.match(id, "%.body%.row%-(%d+)%.r%.(%a+)%.editor$")
	if row ~= nil and (part == "label" or part == "prompt") then
		local n = (tonumber(row) :: number) - #Sheets.SETTINGS
		return if n >= 1 and n <= C.LIMIT.quick + C.LIMIT.steer then "quick" else nil, n, part
	elseif row ~= nil and part == "logo" then
		return "logo", tonumber(row), nil
	elseif string.match(id, "%.body%.path%.editor$") ~= nil then
		return "path", nil, nil
	elseif string.match(id, "%.body%.prompt%.editor$") ~= nil then
		return "prompt", nil, nil
	end
	return nil, nil, nil
end

-- A change event's node id: the settings row (an index into Sheets.SETTINGS)
-- whose switch it names, or nil for any other node.
function Sheets.parse_switch(id: string): number?
	local row = tonumber(string.match(id, "%.body%.row%-(%d+)%.r%.sw$"))
	if row ~= nil and Sheets.SETTINGS[row] ~= nil and type(Sheets.SETTINGS[row].default) == "boolean" then
		return row
	end
	return nil
end

-- Parts ---------------------------------------------------------------------------------

local function head(icon: string, title: string, sub: string): any
	return U.div("ar-sheet-h", {
		U.icon(icon),
		U.div("ar-sheet-t", { U.text("ar-sheet-title", title, "title"), U.text("ar-sheet-sub", sub, "sub") }, "t"),
	}, "head")
end

local function foot(buttons: { any }, note: string?): any
	local children = table.clone(buttons)
	if note ~= nil then
		table.insert(children, U.text("ar-sheet-note", note, "note"))
	end
	return U.div("ar-sheet-f", children, "foot")
end

local function sheet_node(kind: string, parts: { any }): any
	return U.div("ar-sheet is-" .. kind, parts, "sheet")
end

local function agent_line(agent: C.Agent?, fallback: string): any
	if agent == nil then
		return U.div("ar-sheet-agent", { U.text("ar-sheet-agent-t", fallback, "t") }, "agent")
	end
	local children = { U.lamp(agent.state), U.text("ar-sheet-agent-t", agent.title) }
	if agent.project ~= "" then
		table.insert(children, U.text("ar-faint", agent.project))
	end
	return U.div("ar-sheet-agent", children, "agent")
end

local function chosen(sheet: C.Sheet): string
	return if sheet.cancel then " is-cursor" else ""
end

-- Cancel first, then the confirm button; `cancel` (the sheet's) says which one
-- has the cursor.
local function confirm_foot(sheet: C.Sheet, label: string, danger: boolean, can_confirm: boolean): any
	local buttons = {
		U.button("cancel", "cancel", "sheet-cancel", { class = chosen(sheet), caps = row_for("sheet-cancel", "sheet:confirm") }),
	}
	if can_confirm then
		-- A tap confirms whatever the cursor chose (`sheet-do`; ⏎ is `sheet-confirm`).
		table.insert(buttons, U.button("confirm", label, "sheet-do", {
			class = (if danger then "is-danger" else "is-primary") .. (if sheet.cancel then "" else " is-cursor"),
			caps = row_for("sheet-confirm", "sheet:confirm"),
		}))
	end
	return foot(buttons, nil)
end

-- Settings ------------------------------------------------------------------------------

local function reset_button(changed: boolean, row: number): any?
	return if changed then U.el("button", {
		key = "reset", class = "ar-btn ar-set-reset", actions = { click = "settings-reset=" .. row },
	}, { U.icon("refresh"), U.text("ar-btn-l", "Reset") }) else nil
end

-- Quick-reply and logo fields stay tappable before editing. The active field
-- alone shows its caret; its stable wrapper survives cancel and save.
local function quick_field(part: string, label: string, buf: any, active: boolean, placeholder: string): any
	return U.div("ar-field ar-pref-field" .. (if active then " is-active" else ""), {
		U.text("ar-field-l", label),
		U.text("ar-set-preview" .. (if buf.text == "" then " is-empty" else ""), if buf.text == "" then placeholder else buf.text, "preview"),
		U.node("editor", { key = "editor", class = "ar-set-input is-" .. part, text = buf.text, cursor = buf.cursor, placeholder = placeholder }),
	}, part)
end

local function settings_sheet(ctx: C.ViewCtx, sheet: C.Sheet): any
	local extra = Route.extra(sheet)
	local values: any = ctx.settings
	local page = Sheets.page(sheet)
	local body: { any } = {}
	if page == 1 then
	for i, field in Sheets.SETTINGS do
		local options = C.CHOICES[field.name]
		local choice = options ~= nil
		local on = values[field.name] == true
		local right: { any } = {}
		if options ~= nil then
			local current = C.read_choice(field.name, values[field.name])
			local segments: { any } = {}
			for _, option in options do
				table.insert(segments, U.button(option[1], option[2], "choice=" .. field.name .. ":" .. option[1], {
					class = "ar-choice" .. (if current == option[1] then " is-primary" else ""),
				}))
			end
			table.insert(right, U.div("ar-choice-segments", segments, "segments"))
			if current ~= options[1][1] then
				table.insert(right, reset_button(true, i))
			end
		else
			table.insert(right, U.node("switch", { key = "sw", on = on, aria = field.label }))
			local reset = reset_button(on ~= field.default, i)
			if reset ~= nil then table.insert(right, reset) end
		end
		table.insert(body, U.el("div", {
			key = "row-" .. i,
			class = "ar-set" .. (if choice then " ar-choice-setting" else "") .. (if sheet.sel == i then " is-cur" else ""),
			actions = if choice then nil else { click = "set=" .. field.name },
		}, {
			U.div("ar-set-b", { U.text("ar-set-l", field.label), U.text("ar-set-h", field.hint) }, "b"),
			U.div("ar-set-r", right, "r"),
		}))
	end
	end
	if page == 2 then
	table.insert(body, U.text("ar-sheet-group", "quick replies", "g-quick"))
	for n = 1, C.LIMIT.quick + C.LIMIT.steer do
		local i = #Sheets.SETTINGS + n
		local kind, index, base = C.chip_of(n)
		if kind == "steers" and index == 1 then
			table.insert(body, U.text("ar-sheet-group", "steer chips", "g-steer"))
		end
		local slot = (if kind == "quick" then ctx.settings.quick[index] else ctx.settings.steers[index]) or base or { label = "", prompt = "" }
		local editing = extra.field == "quick" and sheet.sel == i and extra.edit ~= nil
		local part = extra.part or "label"
		local edit = if editing then extra.edit else {
			label = { text = slot.label, cursor = 0 },
			prompt = { text = slot.prompt, cursor = 0 },
		}
		local right: { any } = {
			quick_field("label", "button", edit.label, editing and part == "label", "button text"),
			quick_field("prompt", "sends", edit.prompt, editing and part == "prompt", "the prompt it sends"),
		}
		local reset = reset_button(not editing and base ~= nil and (slot.label ~= base.label or slot.prompt ~= base.prompt), i)
		if reset ~= nil then table.insert(right, reset) end
		table.insert(body, U.el("div", {
			key = "row-" .. i,
			class = "ar-set ar-set-text" .. (if sheet.sel == i then " is-cur" else "") .. (if editing then " is-editing" else ""),
		}, {
			U.div("ar-set-b", {
				U.text("ar-set-l", if kind == "quick" then "quick reply " .. n else "steer chip " .. index),
				U.text("ar-set-h", if editing then "empty both fields to remove the button"
					elseif kind == "quick" then "sends its prompt at once"
					else "a working agent's chip sends it as a steer"),
			}, "b"),
			U.div("ar-set-r is-wide is-fields", right, "r"),
		}))
	end
	end
	if page == 3 then
	-- Project logos: a PNG path per project, shown as the mark on its card in
	-- the projects view; without one the card shows its first letter.
	local names = Sheets.logo_names(ctx)
	if #names == 0 then
		table.insert(body, U.node("empty", { key = "empty", icon = "folder", title = "no projects yet", text = "Projects with agents or saved logos appear here." }))
	end
	local logos = ctx.settings.logos or {}
	for k, name in names do
		local i = Sheets.LOGO_ROW + k
		local editing = extra.field == "logo" and extra.logo == name and extra.edit ~= nil
		local path = logos[name]
		local edit = if editing then extra.edit else { text = path or "", cursor = 0 }
		local right: { any } = { quick_field("logo", "png", edit, editing, "the path of a png file") }
		local reset = reset_button(not editing and path ~= nil and path ~= "", i)
		if reset ~= nil then table.insert(right, reset) end
		table.insert(body, U.el("div", {
			key = "row-" .. i,
			class = "ar-set ar-set-text" .. (if sheet.sel == i then " is-cur" else "") .. (if editing then " is-editing" else ""),
		}, {
			U.div("ar-set-b", {
				U.text("ar-set-l", name),
				U.text("ar-set-h", if editing then "empty the field to show its first letter again" else "a png shown on its card in the projects view"),
			}, "b"),
			U.div("ar-set-r is-wide is-fields", right, "r"),
		}))
	end
	end
	-- While a quick reply or a logo path is edited the footer stops or saves
	-- the edit, so a touch screen needs no ⏎; otherwise it closes the sheet.
	local editing_field = extra.field == "quick" or extra.field == "logo"
	local buttons: { any } = if editing_field
		then {
			U.button("cancel", "cancel", "sheet-cancel", { caps = row_for("sheet-cancel", "sheet:settings") }),
			U.button("save", "save", "sheet-change", { class = "is-primary", caps = row_for("sheet-change", "sheet:settings") }),
			U.button("close", "close", "settings-close", { class = "ar-pref-close" }),
		}
		else { U.button("close", "close", "settings-close", { class = "ar-pref-close", caps = row_for("sheet-cancel", "sheet:settings") }) }
	local note = if extra.field == "quick"
		then "⏎ saves · ⇥ next field · esc stops editing"
		elseif extra.field == "logo" then "⏎ saves · ⇥ next page · esc stops editing"
		else "↑↓ choose · ⏎ changes · esc closes"
	table.insert(buttons, 1, U.text("ar-sheet-note", note, "note"))
	local tabs = {}
	for i, title in Sheets.PAGES do
		local children = {}
		local caps = row_for("settings-page-" .. i, "sheet:settings-pages")
		if caps ~= nil then table.insert(children, U.keycap(caps)) end
		table.insert(children, U.text("ar-btn-l", title))
		table.insert(tabs, U.el("button", {
			key = "page-" .. i,
			class = "ar-btn ar-pref-tab" .. (if page == i then " is-on" else ""),
			actions = { click = "settings-page=" .. i },
		}, children))
	end
	local side = if (ctx.ui.settings_cols or 100) <= 60 or (ctx.ui.settings_rows or 40) <= 22 then "bottom" else "right"
	return U.node("overlay", {
		key = "sheet", role = "ar.settings", side = side, size = if side == "bottom" then 0.85 else "lg",
		head = "settings", icon = "sliders", meta = "shared by every window; a change applies within a few seconds",
		foot = "layer.scrim.sheet.foot",
	}, {
		U.div("ar-pref-content", {
			U.div("ar-pref-tabs", tabs, "tabs"),
			U.div("ar-sheet-b ar-pref-scroll", body, "body"),
		}, "content"),
		U.div("ar-sheet-f", buttons, "foot"),
	})
end

-- Keys ----------------------------------------------------------------------------------

local function keys_sheet(ctx: C.ViewCtx): any
	local state = Route.state(ctx)
	local valid: { [string]: boolean } = {}
	for _, row in Dock.valid(ctx) do
		valid[row.scope .. ":" .. row.label] = true
	end
	local body: { any } = {}
	local last: string? = nil
	for index, row in Keys do
		if row.scope ~= last then
			last = row.scope
			table.insert(body, U.text("ar-sheet-group", SCOPE_NAMES[row.scope] or row.scope, "g-" .. index))
		end
		local now = valid[row.scope .. ":" .. row.label] == true
		local children = { U.keycap(Route.binding(row, state.return_sends ~= false)), U.text("ar-key-l", row.label) }
		if now then
			table.insert(children, U.text("ar-key-now", "now"))
		end
		table.insert(body, U.div("ar-key-row" .. (if now then " is-now" else ""), children, "k-" .. index))
	end
	return sheet_node("keys", {
		head("keyboard", "keys", "the keys that work in your current focus are marked now"),
		U.div("ar-sheet-b", body, "body"),
		foot({ U.button("close", "close", "sheet-cancel", { caps = row_for("sheet-cancel", "sheet:keys") }) }, nil),
	})
end

-- Confirmations ----------------------------------------------------------------------------

local function title_of(list: C.List?, sheet: C.Sheet): string
	local agent = find_agent(list, sheet.pane)
	return if agent ~= nil then agent.title else (Route.extra(sheet).title or "this agent")
end

-- Why the agent a card's older omp pill (or its restart, for an agent Tern no
-- longer draws) named is not in its restart review (the review keeps the
-- targets of the moment it opened).
local function not_now(agent: C.Agent?): string
	if agent == nil then
		return "that agent is gone"
	elseif agent.state == "parked" then
		return "it is parked: bring it back first"
	elseif agent.state == "exited" then
		return "it has exited"
	elseif agent.undrawn == true and agent.omp == nil then
		return "Agent Radar has not found its omp process: quit it in its pane and start it again"
	elseif agent.omp == nil or not agent.omp.outdated then
		return "it runs the newest omp"
	elseif agent.state == "working" then
		return "it is working: it can restart once it is idle"
	elseif agent.state == "waiting_input" then
		return "it waits for an answer: it can restart once it is idle"
	end
	return "it can restart once it is idle"
end

-- What stops with a target Tern no longer draws, which restarts in any live
-- state: nil for an idle one.
local function stops_with(target: Route.Target): string?
	if target.undrawn ~= true then
		return nil
	elseif target.identity.state == "working" then
		return "it is working: its turn stops"
	elseif target.identity.state == "waiting_input" then
		return "it waits for an answer: its question closes"
	end
	return nil
end

-- The restart review: every idle agent on an older omp (`r`, the fleet lane's
-- older omp card), the one agent whose older omp pill was tapped, the one Tern
-- no longer draws (its card's restart), or a project card's agents with a
-- cold cache (its header pill, `extra.project`).
local function restart_sheet(ctx: C.ViewCtx, sheet: C.Sheet): any
	local extra = Route.extra(sheet)
	local targets = extra.targets or {}
	local one = sheet.pane ~= nil
	local body: { any } = {}
	if #targets == 0 and one then
		local agent = find_agent(ctx.list, sheet.pane)
		if agent ~= nil then
			table.insert(body, U.div("ar-sheet-agent", {
				U.lamp(agent.state),
				U.text("ar-sheet-agent-t", agent.title),
				U.text("ar-faint", Route.versions(agent)),
			}, "agent"))
		end
		table.insert(body, U.text("ar-sheet-p", not_now(agent), "none"))
	elseif #targets == 0 and extra.project ~= nil then
		table.insert(body, U.text("ar-sheet-p", "none of its agents is idle with a cold cache right now", "none"))
	elseif #targets == 0 then
		table.insert(body, U.text("ar-sheet-p", "no idle agents run an older omp right now", "none"))
	end
	local undrawn = false
	for i, target in targets do
		undrawn = undrawn or target.undrawn == true
		table.insert(body, U.div("ar-sheet-agent", {
			-- An older omp's targets are idle; one Tern no longer draws may work or wait.
			U.lamp(if target.undrawn == true then target.identity.state else "idle"),
			U.text("ar-sheet-agent-t", target.title),
			U.text("ar-faint", target.versions),
		}, "row-" .. i))
		local stops = stops_with(target)
		if stops ~= nil then
			table.insert(body, U.text("ar-sheet-p", stops, "stops-" .. i))
		end
	end
	local project = extra.project
	local where = if project == nil then "" elseif project == "" then " in unknown project" else " in " .. project
	local title = if one
		then (if #targets > 0 then "restart this agent?" else "restart this agent")
		elseif #targets == 0 then (if project ~= nil then "restart agents" .. where else "restart idle agents")
		else string.format("restart %d idle agent%s%s?", #targets, if #targets == 1 then "" else "s", where)
	local note = if one and undrawn
		then "Tern stopped drawing it: it resumes its session in its pane, on the newest omp, and Tern draws it again"
		elseif one then "it resumes its session in its pane, on the newest omp"
		else "each agent resumes its session in its pane; working and waiting agents stay unchanged"
	return sheet_node("restart", {
		head("app-omp", title, note),
		U.div("ar-sheet-b", body, "body"),
		confirm_foot(sheet, "restart", false, #targets > 0),
	})
end

-- Where a background agent runs, as its sheets name it ("window 2" with a
-- no-break space, so a narrow sheet never leaves the number alone on a line).
local function window_of(key: string): string
	return if key == "" then "the first window" else "window\u{00A0}" .. key
end

-- A background agent's line in its sheets: lamp, title, project and window.
local function background_line(row: C.Background): any
	local where = window_of(row.window)
	return U.div("ar-sheet-agent", {
		U.lamp(if row.working then "working" else "idle"),
		U.text("ar-sheet-agent-t", row.title),
		U.text("ar-faint", if row.project ~= "" then row.project .. " · " .. where else where),
	}, "agent")
end

-- Brings a background agent here (`bring`, its row's arrow or a tap on it):
-- its pane in the closed window closes, and omp resumes its session in a new
-- tab here. A restart of Tern keeps it as it is instead.
local function bring_sheet(ctx: C.ViewCtx, sheet: C.Sheet): any
	local row = Route.extra(sheet).background
	local body: { any } = {}
	local where = "its window"
	if row ~= nil then
		where = window_of(row.window)
		table.insert(body, background_line(row))
		if row.working then
			table.insert(body, U.text("ar-sheet-p", "it is working: its turn stops", "working"))
		end
		table.insert(body, U.text("ar-sheet-p", "to keep it as it is, restart Tern instead: closed windows open again", "restart"))
	end
	return sheet_node("bring", {
		head("log-in", "bring " .. title_of(ctx.list, sheet) .. " here?", "it closes in " .. where .. " and resumes its session in a new tab here"),
		U.div("ar-sheet-b", body, "body"),
		confirm_foot(sheet, "bring here", false, row ~= nil),
	})
end

local function close_sheet(ctx: C.ViewCtx, sheet: C.Sheet): any
	local row = Route.extra(sheet).background
	if row ~= nil then
		local body: { any } = { background_line(row) }
		if row.working then
			table.insert(body, U.text("ar-sheet-p", "it is working now; its turn stops with it", "working"))
		end
		return sheet_node("close", {
			head("x", "close " .. row.title .. "?", "this ends its program in " .. window_of(row.window) .. "."),
			U.div("ar-sheet-b", body, "body"),
			confirm_foot(sheet, "close agent", true, true),
		})
	end
	local agent = find_agent(ctx.list, sheet.pane)
	local title = title_of(ctx.list, sheet)
	local body: { any } = { agent_line(agent, title) }
	if agent ~= nil and agent.state == "working" then
		table.insert(body, U.text("ar-sheet-p", "it is working now; its turn stops with it", "working"))
	end
	local draft = if sheet.pane ~= nil then ctx.ui.drafts[tostring(sheet.pane)] else nil
	if draft ~= nil and string.find(draft.buf.text, "%S") ~= nil then
		table.insert(body, U.text("ar-sheet-p", string.format("its draft (%d characters) is deleted with it", utf8.len(draft.buf.text) or #draft.buf.text), "draft"))
	end
	return sheet_node("close", {
		head("x", "close " .. title .. "?", "this ends its program."),
		U.div("ar-sheet-b", body, "body"),
		confirm_foot(sheet, "close agent", true, true),
	})
end

local function interrupt_sheet(ctx: C.ViewCtx, sheet: C.Sheet): any
	local title = title_of(ctx.list, sheet)
	return sheet_node("interrupt", {
		head("warning", "interrupt " .. title .. "?", "this sends ctrl-c to its turn."),
		U.div("ar-sheet-b", {
			agent_line(find_agent(ctx.list, sheet.pane), title),
			U.text("ar-sheet-p", "the agent keeps its partial output and waits for your next prompt", "keeps"),
		}, "body"),
		confirm_foot(sheet, "interrupt", true, true),
	})
end

-- New agent --------------------------------------------------------------------------------

local function field_node(key: string, label: string, buf: any, placeholder: string, active: boolean, extra: { any }?): any
	local kids: { any } = {
		U.text("ar-field-l", label),
		U.node("editor", { key = "editor", text = buf.text, cursor = buf.cursor, decor = Images.decor(buf.text), placeholder = placeholder }),
	}
	for _, node in extra or {} do
		table.insert(kids, node)
	end
	return U.div("ar-field ar-new-form is-" .. key .. (if active then " is-active" else ""), kids, key)
end

-- A project to start in, as a folded project card of the projects view: the
-- mark in the project's colour, the name, its agents and how many need you,
-- and the directory under them.
local function pick_card(ctx: C.ViewCtx, dir: Dir, i: number, class: string): any
	local head: { any } = {}
	local mark = U.tile(dir.project, ctx.logos)
	if mark ~= nil then
		table.insert(head, mark)
	end
	table.insert(head, U.text("ar-pick-n", dir.project, "name"))
	local summary = Projects.summary(dir.agents)
	if summary ~= nil then
		table.insert(head, summary)
	end
	return U.el("div", { key = "row-" .. i, class = class .. " is-c" .. Model.color(dir.project), title = "start in " .. dir.cwd, actions = { click = "pick=" .. i } }, {
		U.div("ar-pick-h", head, "head"),
		U.text("ar-pick-p", dir.cwd, "path"),
	})
end

-- The launcher and the open form share this prompt node. Moving it into the
-- layer would lose the phone's tap focus, so the form expands inline. The
-- open prompt holds its × (cancel) inside its left border and the start, a
-- round accent arrow, inside its right border, as a card's reply does
-- (0.44.0; user, 2026-11-04: "the start is an in-composer button like the
-- recent addition to the card replies"), so the form has no button row.
--
-- The open form slides up from the launcher, and a grab bar over it closes
-- it as its × does (0.45.0; user, 2026-11-04: "collapse on a downward swipe
-- on ios, with animation": Tern gives a block no swipe, so the bar is the
-- tap that stands in for one). A closed form stays drawn for
-- C.TIME.leave_ms as `is-leaving` (ctx.ui.leaving), sliding down, with no
-- active field and no clicks.
function Sheets.new_form(ctx: C.ViewCtx): any
	local leaving = ctx.ui.leaving
	local sheet = ctx.ui.sheet
	local open = sheet ~= nil and sheet.kind == "new"
	if not open and leaving ~= nil then
		sheet, open = leaving, true
	else
		leaving = nil
	end
	local extra = if open then Route.extra(sheet :: C.Sheet) else {}
	local field = if leaving == nil then extra.field else nil
	local form: Route.Form = extra.form or { path = { text = "", cursor = 0 }, prompt = { text = "", cursor = 0 } }
	local body: { any } = {}
	local buttons: { any }? = nil
	if open then
		table.insert(body, U.text("ar-sheet-group", "project", "g-project"))
		for i, dir in Sheets.dirs(ctx.list) do
			local class = "ar-pick" .. (if field == nil and leaving == nil and (sheet :: C.Sheet).sel == i then " is-cur" else "") .. (if form.path.text == dir.cwd then " is-chosen" else "")
			table.insert(body, pick_card(ctx, dir, i, class))
		end
		table.insert(body, field_node("path", "directory", form.path, "/path/to/project", field == "path"))
		local ready = extra.pending == nil and Route.outcome(sheet :: C.Sheet, ctx.list) ~= nil
		buttons = {
			U.ibutton("cancel", "x", "cancel (esc)", "sheet-cancel", "ar-reply-clear"),
			U.ibutton("send", "arrow-up", if extra.pending ~= nil then "starting…" else "start the agent · " .. Route.editor_hint(ctx), if ready then "sheet-do" else nil, "ar-reply-send " .. (if ready then "is-on" else "is-off")),
		}
	end
	table.insert(body, field_node("prompt", if open then "prompt" else "new agent", form.prompt, if open then "what should it do?" else "start an agent…", field == "prompt", buttons))
	if open then table.insert(body, U.text("ar-return-hint", Route.editor_hint(ctx), "return-hint")) end
	local images = Images.strip(ctx, form.prompt, "f")
	if images ~= nil then
		table.insert(body, images)
	end
	if extra.pending ~= nil then
		table.insert(body, U.text("ar-new-state", "starting…", "state"))
	end
	if extra.error ~= nil then
		table.insert(body, U.text("ar-sheet-err", "could not start: " .. extra.error, "error"))
	end
	local kids: { any } = {}
	if open then
		table.insert(kids, U.el("button", {
			key = "grab",
			class = "ar-new-grab",
			title = "close (esc)",
			attrs = { ["aria-label"] = "close" },
			actions = { click = "sheet-cancel" },
		}, { U.div("ar-new-grab-bar") }))
	end
	table.insert(kids, U.div("ar-new-body", body, "body"))
	local class = if leaving ~= nil then " is-open is-leaving" elseif open then " is-open" else " is-closed"
	return U.div("ar-new-panel" .. class, kids, "new")
end

-- The layer ---------------------------------------------------------------------------------

-- The layer node; nil when no sheet is open.
function Sheets.render(ctx: C.ViewCtx): any?
	local sheet = ctx.ui.sheet
	if sheet == nil or sheet.kind == "new" then
		return nil
	end
	local content: any
	if sheet.kind == "settings" then
		content = settings_sheet(ctx, sheet)
	elseif sheet.kind == "keys" then
		content = keys_sheet(ctx)
	elseif sheet.kind == "restart" then
		content = restart_sheet(ctx, sheet)
	elseif sheet.kind == "close" then
		content = close_sheet(ctx, sheet)
	elseif sheet.kind == "bring" then
		content = bring_sheet(ctx, sheet)
	elseif sheet.kind == "interrupt" then
		content = interrupt_sheet(ctx, sheet)
	elseif sheet.kind == "sessions" then
		content = Sessions.render(ctx, sheet)
	else
		return nil
	end
	-- The inline new-agent form has its own cancel button, not a scrim.
	local backdrop = U.el("button", {
		key = "backdrop",
		class = if sheet.kind == "settings" then "ar-sheet-bg" else "ar-backdrop",
		attrs = { ["aria-label"] = "close" },
		actions = { click = if sheet.kind == "settings" then "settings-close" else "sheet-cancel" },
	})
	-- "layer" is the region's name in the path; the col carries no key.
	return U.node("col", nil, { U.div(if sheet.kind == "settings" then "ar-sheet-layer" else "ar-scrim is-" .. sheet.kind, { backdrop, content }, "scrim") })
end

return Sheets
