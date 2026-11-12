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
-- reply's button text and prompt in settings). The new-agent flow uses
-- `main.app.new.body.prompt.editor` for both its filter and message.
-- `Sheets.field_path` names the focus target; `parse_focus` reads its event.

local C = require("./contracts")
local Keys = require("./keys")
local Dock = require("./v_dock")
local New = require("./new_agent")
local Route = require("./route")
local Sessions = require("./v_sessions")
local U = require("./ui")
local VQuick = require("./v_quick")
local NewFolder = require("./new_folder")
local TextEdit = require("./textedit")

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
	{ name = "auto_dismiss", label = "dismiss reports by themselves (experimental)", hint = "a finished turn in which the classifier finds no request moves to idle with an auto mark; it may take a turn that needed you", default = false },
	{ name = "ask_marks", label = "mark what a reply asks", hint = "the open card marks each request where the agent wrote it; a tap answers it with a line in the reply field, which goes when you send it. Needs the classifier", default = true },
	{ name = "classify_model", label = "classifier model", hint = "the model omp asks to copy out what a finished turn asks of you; off uses the phrase rules only", default = C.CLASSIFY.model },
	{ name = "return_key", label = "Return key", hint = "Auto: ⏎ sends on the Mac, adds a line on the phone", default = "auto" },
	{ name = "palette", label = "Palette", hint = "the colours of the rail, the reason pill and the projects glyph: signal marks what is stuck and what needs your answer; multicolour gives each kind of request a hue; mono colours only what is stuck", default = "signal" },
	{ name = "cache_line", label = "Cache line", hint = "where a card shows how long its prompt cache stays warm: under the title row with the time left, or along the card's top edge with no time", default = "header" },
	{ name = "snooze_alert", label = "Snooze alert", hint = "how long before its cache goes cold a snoozed card wakes back to needs you (a new snooze starts with this; each snoozed card sets its own under its header), and a done card's rail pip and the idle count turn red", default = "5" },
	{ name = "snooze_return", label = "Done cards at the alert", hint = "a card marked done whose cache reaches the alert time: it stays in the idle lane, or goes back to needs you (a snoozed card always wakes)", default = "stay" },
	{ name = "thumb", label = "Thumb", hint = "on a phone, the side of the row of controls at the foot and of the lane rail: the lane toggle sits under that thumb", default = "right" },
	{ name = "active_card", label = "Active card", hint = "how the card with the keys stands out: an accent ring around it, or every other card fades", default = "ring" },
	{ name = "project_root", label = "New projects folder", hint = "where a name typed in the new agent form's new project goes, and the folder the projects view's repos layer reads: ~, ~/… or a full path", default = "" },
} :: { Setting }

-- The new projects folder's row (0.92.0): a text field, not a switch.
Sheets.ROOT_ROW = #Sheets.SETTINGS

local SCOPE_NAMES: { [string]: string } = {
	views = "both views",
	agents = "agents view",
	projects = "projects view",
	cards = "an open card (both views)",
	editor = "reply editor",
	page = "a project's page",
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

-- The settings rows: the toggles, then one per quick action and the line
-- that adds one (lib/v_quick.luau). `count`: the quick actions.
function Sheets.last_row(count: number): number
	return #Sheets.SETTINGS + count + (if count < C.LIMIT.actions then 1 else 0)
end

Sheets.PAGES = { "General", "Replies" }

function Sheets.page(sheet: C.Sheet): number
	return Route.extra(sheet).page or 1
end

function Sheets.page_bounds(ctx: C.ViewCtx): (number, number)
	local sheet = ctx.ui.sheet
	local page = if sheet ~= nil then Sheets.page(sheet) else 1
	if page == 2 then return #Sheets.SETTINGS + 1, Sheets.last_row(#(ctx.settings.actions or {})) end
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

-- How many rows the open sheet's cursor moves over (0 when none is open).
function Sheets.rows(ctx: C.ViewCtx): number
	local sheet = ctx.ui.sheet
	if sheet == nil then
		return 0
	elseif sheet.kind == "settings" then
		return Sheets.last_row(#(ctx.settings.actions or {}))
	elseif sheet.kind == "new" then
		return #New.rows(ctx, Route.extra(sheet).filter.text)
	elseif sheet.kind == "sessions" then
		return Sessions.rows(ctx, sheet)
	end
	return 0
end

-- The node to focus for the sheet's active text field, or nil.
function Sheets.field_path(sheet: C.Sheet): string?
	local extra = Route.extra(sheet)
	if sheet.kind == "new" then
		-- One path for the search, the name and the message keeps the
		-- keyboard up between the steps; on a narrow screen step 1's field is
		-- the one row's instead (`row`).
		return if extra.row == true and (extra.step or 1) == 1 then New.ROW else "main.app.new.body.prompt.editor"
	end
	local field = extra.field
	if field == "quick" then
		return C.path_sheet_row(sheet.sel, sheet.kind) .. ".r." .. (extra.part or "label") .. ".editor"
	elseif field == "root" then
		return C.path_sheet_row(Sheets.ROOT_ROW, sheet.kind) .. ".r.f.editor"
	end
	return nil
end

-- A focus event's node id: which sheet field it names ("quick" with its
-- action and its part, "label" or "prompt"; or the new-agent "prompt"), or nil
-- for any other node. The roster checks the action against the list.
function Sheets.parse_focus(id: string): (string?, number?, string?)
	local row, part = string.match(id, "%.body%.inner%.row%-(%d+)%.r%.(%a+)%.editor$")
	if row ~= nil and part == "f" and tonumber(row) == Sheets.ROOT_ROW then
		return "root", nil, nil
	elseif row ~= nil and (part == "label" or part == "prompt") then
		local n = (tonumber(row) :: number) - #Sheets.SETTINGS
		return if n >= 1 then "quick" else nil, n, part
	elseif string.match(id, "%.body%.prompt%.editor$") ~= nil then
		return "prompt", nil, nil
	end
	return nil, nil, nil
end

-- A change event's node id: the settings row (an index into Sheets.SETTINGS)
-- whose switch it names, or nil for any other node.
function Sheets.parse_switch(id: string): number?
	local row = tonumber(string.match(id, "%.body%.inner%.row%-(%d+)%.r%.sw$"))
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

-- The new projects folder's row: the folder in effect and where it comes
-- from, a field (always in the tree, so a phone tap lands on it), a change
-- button, and why a typed value was refused.
local function root_row(ctx: C.ViewCtx, sheet: C.Sheet, extra: any, i: number, field: Setting): any
	local editing = extra.field == "root"
	local saved = ctx.settings.project_root
	local now, source = NewFolder.effective(saved, ctx.roots_env)
	local from = if source == "setting" then "set here" elseif source == "AGENT_RADAR_ROOTS" then "from AGENT_RADAR_ROOTS" else "the home folder"
	local buf = if editing and extra.root_edit ~= nil then extra.root_edit else { text = saved or "", cursor = 0 }
	local input = U.div("ar-field ar-pref-field ar-set-root-f" .. (if editing then " is-active" else ""), {
		U.text("ar-set-preview" .. (if buf.text == "" then " is-empty" else ""), if buf.text == "" then now else buf.text, "preview"),
		U.node("editor", { key = "editor", class = "ar-set-input", text = buf.text, cursor = TextEdit.cursor16(buf), placeholder = now, maxLines = 1 }),
	}, "f")
	local right: { any } = { input }
	if not editing then
		table.insert(right, U.button("edit", if saved ~= nil then "change" else "set", "set=project_root"))
		local reset = reset_button(saved ~= nil, i)
		if reset ~= nil then table.insert(right, reset) end
	end
	local left: { any } = { U.text("ar-set-l", field.label), U.text("ar-set-h", field.hint), U.text("ar-set-h ar-set-now", "now: " .. now .. " (" .. from .. ")", "now") }
	if extra.root_error ~= nil then
		table.insert(left, U.text("ar-set-h ar-set-err", extra.root_error, "err"))
	end
	return U.el("div", {
		key = "row-" .. i,
		class = "ar-set ar-set-root" .. (if sheet.sel == i then " is-cur" else ""),
	}, {
		U.div("ar-set-b", left, "b"),
		U.div("ar-set-r", right, "r"),
	})
end

local function settings_sheet(ctx: C.ViewCtx, sheet: C.Sheet): any
	local extra = Route.extra(sheet)
	local values: any = ctx.settings
	local page = Sheets.page(sheet)
	local body: { any } = {}
	if page == 1 then
	for i, field in Sheets.SETTINGS do
		if field.name == "project_root" then
			table.insert(body, root_row(ctx, sheet, extra, i, field))
			continue
		end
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
		for _, node in VQuick.settings_page(ctx, sheet, extra, #Sheets.SETTINGS) do
			table.insert(body, node)
		end
	end
	-- While a quick action is edited the footer stops or saves the edit, so a
	-- touch screen needs no ⏎; otherwise it closes the sheet.
	local editing_field = extra.field == "quick" or extra.field == "root"
	local buttons: { any } = if editing_field
		then {
			U.button("cancel", "cancel", "sheet-cancel", { caps = row_for("sheet-cancel", "sheet:settings") }),
			U.button("save", "save", "sheet-change", { class = "is-primary", caps = row_for("sheet-change", "sheet:settings") }),
			U.button("close", "close", "settings-close", { class = "ar-pref-close" }),
		}
		else { U.button("close", "close", "settings-close", { class = "ar-pref-close", caps = row_for("sheet-cancel", "sheet:settings") }) }
	local note = if extra.field == "quick"
		then "⏎ saves · ⇥ next field · esc stops editing"
		elseif extra.field == "root" then "⏎ saves · esc stops editing · empty resets"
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
			U.keep_scroll("ar-sheet-b ar-pref-scroll", body, "body", editing_field),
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

-- Why the agent a card's menu (or its restart, for an agent Tern no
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
-- older omp card), the one agent a card's menu named, or the one Tern no
-- longer draws (its card's restart).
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
	local title = if one
		then (if #targets > 0 then "restart this agent?" else "restart this agent")
		elseif #targets == 0 then "restart idle agents"
		else string.format("restart %d idle agent%s?", #targets, if #targets == 1 then "" else "s")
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
