--!strict
-- The layer (CSS in sheets.css): one sheet at a time, each Tern's own
-- overlay over a scrim (`Sheets.panel`; Settings builds its own). Kinds
-- (Contracts SheetKind): settings, keys (rows from lib/keys.luau), restart,
-- close, interrupt, bring, new agent, the session explorer
-- (lib/v_sessions.luau).
--
-- Sheets use `layer.scrim.sheet.<child>`; settings inserts `content`
-- before `body` for its page tabs (Contracts.path_sheet_row). Close,
-- interrupt and restart name what they act on and start on their confirm
-- button (lib/route.luau `Route.sheet`). Clicks reach the sheet without
-- pointer-events overrides (Tern 0.9.6 and later).
--
-- A text field inside a sheet is an `editor` node under a keyed wrapper:
-- `body.inner.qa.row-<n>.r.label.editor` and `….r.prompt.editor` (a quick
-- reply's button text and prompt in settings; `qa` is the quick actions'
-- `drag` list, `bx` the areas'; the add line sits after the list, at
-- `body.inner.row-<n>`). The new-agent flow uses
-- `main.app.new.body.prompt.editor` for both its filter and message.
-- `Sheets.field_path` names the focus target; `parse_focus` reads its event.

local C = require("./contracts")
local Keys = require("./keys")
local Model = require("./model")
local Dock = require("./v_dock")
local New = require("./new_agent")
local Route = require("./route")
local Sessions = require("./v_sessions")
local U = require("./ui")
local VQuick = require("./v_quick")
local AreasEditor = require("./areas_editor")
local ModelPick = require("./model_pick")

local Sheets = {}

-- `page`: the tab that shows the row (Sheets.PAGES); `head`: a group heading
-- drawn over the row; `of`: the device a choice is for, named beside its
-- segments; `joined`: the row is the next device's line of the setting
-- above (label and hint drawn once, on that row; user, 2026-11-26: the
-- active card's desktop and phone rows "reunited under one").
export type Setting = { name: string, label: string, hint: string, default: boolean | string, page: number, head: string?, of: string?, joined: boolean? }

-- The tabs (0.244.0; user, 2026-11-25, on the settings refactor: "should
-- this item be in settings, or in the UI closer to the change it makes?",
-- then "consider a minimal set of tab groupings"). Each tab answers one
-- question: Alerts, how and when Simul calls you; Replies, how it reads a
-- turn and what happens when you answer; Display, what it shows and how it
-- looks on this screen; Projects, where projects live, which areas each
-- Focus shows and how large a start may be. Projects holds the areas
-- (lib/areas_editor.luau) and the Focus table (lib/focus_ui.luau), which
-- were tabs of their own.
Sheets.PAGES = { "Alerts", "Replies", "Display", "Projects" }
Sheets.ALERTS, Sheets.REPLIES, Sheets.DISPLAY, Sheets.PROJECTS = 1, 2, 3, 4

-- The settings rows. The values live in `tern.kv` `settings` (the window
-- writes them); the labels and hints live here with the sheet. A tab's rows
-- are next to each other, in the order the tab shows them, so the cursor
-- steps through them (Sheets.page_bounds). Replies comes last: its quick
-- actions are the rows after these (`#Sheets.SETTINGS + n`).
Sheets.SETTINGS = {
	{ name = "sound", label = "Sound when an agent needs you", hint = "Plays when an agent starts waiting, or ends a turn that Tern did not announce", default = false, page = 1 },
	{ name = "arrival_banner", label = "Simul's arrival banner", hint = "A banner on the needs-you lane names each agent that comes into it; off, the card's sheen, badge and rail pulse still show", default = true, page = 1 },
	{ name = "tern_banners", label = "Tern's agent banners on Simul", hint = "While you are on Simul. A bell and a failed shell command always show.", default = "hide", page = 1 },
	{ name = "snooze_alert", label = "Snooze alert", hint = "How long before its cache goes cold a snoozed card wakes back to needs you (a new snooze starts with this; each snoozed card sets its own under its header), and a dismissed card's rail pip and the idle count turn red", default = "5", page = 1 },
	{ name = "snooze_return", label = "Dismissed cards at the alert", hint = "A dismissed card whose cache reaches the alert time: it stays in the idle lane, or goes back to needs you (a snoozed card always wakes)", default = "stay", page = 1 },
	{ name = "palette", label = "Palette", hint = "The colours of the rail, the reason pill and the projects glyph: signal marks what is stuck and what needs your answer; multicolour gives each kind of request a hue; mono colours only what is stuck", default = "signal", page = 3 },
	{ name = "active_card", label = "Active card", hint = "How the card with the keys stands out: an accent ring around it, or every other card fades. A narrow desktop window uses the desktop's", default = "ring", page = 3, of = "Desktop" },
	{ name = "active_card_phone", label = "Active card on the phone", hint = "How the card with the keys stands out on the phone", default = "spot", page = 3, of = "Phone", joined = true },
	{ name = "quiet", label = "Headers only in other lanes while a card is open", hint = "The open card's lane is a carousel either way; with this on the cards of the other lanes also shrink to their headers and fade", default = false, page = 3 },
	{ name = "all_windows", label = "List the agents of every Tern window", hint = "Closed windows too, each with a tag. Off: a note names a window whose agents need you", default = false, page = 3 },
	{ name = "key_hints", label = "Key hints", hint = "The keys line at the Mac's foot: Learning hides a hint after three uses of its key, and the card hints once you move with h l and j k; ? lists every key; Start over restores every hint", default = "learn", page = 3, head = "Keys" },
	{ name = "thumb", label = "Phone controls side", hint = "On a phone, the side of the row of controls at the foot and of the lane rail: the lane toggle sits under that thumb", default = "right", page = 3, head = "Phone" },
	{ name = "bar_hide", label = "Hide Tern's top bar on the phone", hint = "Simul fills the screen, upright and on its side; upright, a swipe from the left edge opens Tern's menu (on its side there is none: turn the phone upright), and other tabs keep the bar", default = true, page = 3 },
	{ name = "start_budget", label = "Start budget", hint = "The tokens a new agent should start with at most: a project over it gets a failing check with a fix, and the Context layer marks it on every bar", default = "32000", page = 4 },
	{ name = "classify_model", label = "Classifier model", hint = "Each finished turn that ended by itself, with no question open and no blocked to-do, is sent to this model through omp as a request, on your omp account's quota: the prompt that started the turn (up to 2,000 characters) and the agent's visible text (up to 20,000). A turn the model did not answer is tried again, up to twice; an answer that folds a list into one pick is asked once more. Choose one of omp's roles (the default, @smol, is whichever model your omp gives that role) or any model omp can reach. Off sends nothing and uses the phrase rules only, which lowers the reasons' quality and turns off the auto dismiss and ask marks", default = C.CLASSIFY.model, page = 2 },
	{ name = "ask_marks", label = "Mark what the agent asks", hint = "The open card marks each request where the agent wrote it; a tap answers it with a line in the reply field, which goes when you send it; needs the classifier", default = true, page = 2 },
	{ name = "auto_dismiss", label = "Dismiss reports by themselves (experimental)", hint = "A finished turn in which the classifier finds no request moves to idle with an auto mark; it may take a turn that needed you; needs the classifier", default = false, page = 2 },
	{ name = "return_key", label = "Return key", hint = "Auto: ⏎ sends in a large pane, adds a line on the phone or in a small pane", default = "auto", page = 2 },
} :: { Setting }

local SCOPE_NAMES: { [string]: string } = {
	views = "Both views",
	agents = "Agents view",
	projects = "Projects view",
	cards = "An open card (both views)",
	answer = "A dialog with the keys (⇥ on its card)",
	editor = "Reply editor",
	page = "A project's page",
	focus = "Areas",
}

-- The settings rows: the toggles, then one per quick action and the line
-- that adds one (lib/v_quick.luau). `count`: the quick actions.
function Sheets.last_row(count: number): number
	return #Sheets.SETTINGS + count + (if count < C.LIMIT.actions then 1 else 0)
end

-- The node path of the sheet's cursor row: a quick action's row sits in the
-- `qa` drag list, the add line after it does not (lib/v_quick.luau, which
-- counts the list's rows in `qa_count` at each render).
function Sheets.row_path(sheet: C.Sheet): string
	local count = Route.extra(sheet).qa_count or C.LIMIT.actions
	local quick = sheet.kind == "settings" and sheet.sel > #Sheets.SETTINGS and sheet.sel <= #Sheets.SETTINGS + count
	return C.path_sheet_row(sheet.sel, sheet.kind, if quick then "qa" else nil)
end

-- A drop in one of the settings lists (Tern's `drag`: `{act, item = <row
-- path>, value = <0-based index>}`) as the list's own act: `qa-place` or
-- `bx-place`, valued `<from>:<to>` (1-based places in the list), or nil.
function Sheets.dragged(ev: any): (string?, string?)
	if (ev.act ~= "qa-drag" and ev.act ~= "bx-drag") or type(ev.value) ~= "number" or type(ev.item) ~= "string" then return nil, nil end
	local row = tonumber(string.match(ev.item, "row%-(%d+)$"))
	if row == nil then return nil, nil end
	local first = if ev.act == "qa-drag" then #Sheets.SETTINGS else AreasEditor.LIST_ROW
	local from = row - first
	if from < 1 then return nil, nil end
	return (if ev.act == "qa-drag" then "qa-place" else "bx-place"), from .. ":" .. (math.floor(ev.value) + 1)
end

-- The settings rows' layout: each row's setting and tab, in row order. An
-- open sheet saved under another layout does not come back
-- (lib/view_state.luau): its row number would name another setting, maybe
-- on another tab (0.244.0 moved rows between tabs and kept their count).
function Sheets.layout(): string
	local parts: { string } = {}
	for _, field in Sheets.SETTINGS do
		table.insert(parts, field.name .. ":" .. tostring(field.page))
	end
	return table.concat(parts, ",")
end

function Sheets.page(sheet: C.Sheet): number
	return Route.extra(sheet).page or 1
end

-- A tab's number by its name in lower case ("replies"), or nil.
function Sheets.page_named(name: string): number?
	for i, title in Sheets.PAGES do
		if string.lower(title) == name then return i end
	end
	return nil
end

-- The open tab's cursor rows: its settings rows, then on Replies the quick
-- actions. The areas and the Focus table on Projects have no row cursor:
-- their controls take taps and fields.
function Sheets.page_bounds(ctx: C.ViewCtx): (number, number)
	local sheet = ctx.ui.sheet
	local page = if sheet ~= nil then Sheets.page(sheet) else 1
	local first: number?, last: number? = nil, nil
	for i, field in Sheets.SETTINGS do
		if field.page == page then
			first, last = first or i, i
		end
	end
	if page == Sheets.REPLIES then last = Sheets.last_row(#(ctx.settings.actions or {})) end
	return first or 1, last or 1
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
		-- The model picker (lib/new_model_pick.luau) has the keys: no field.
		if extra.mpick ~= nil then return nil end
		-- One path for the search, the name and the message keeps the
		-- keyboard up between the steps; on a narrow screen step 1's field is
		-- the one row's instead (`row`).
		return if extra.row == true and (extra.step or 1) == 1 then New.ROW else "main.app.new.body.prompt.editor"
	end
	local field = extra.field
	if field == "quick" then
		return Sheets.row_path(sheet) .. ".r." .. (extra.part or "label") .. ".editor"
	elseif sheet.kind == "settings" and Sheets.page(sheet) == Sheets.PROJECTS then
		return AreasEditor.active_path(sheet)
	end
	return ModelPick.field_path(sheet)
end

-- A focus event's node id: which sheet field it names ("quick" with its
-- action and its part, "label" or "prompt"; or the new-agent "prompt"), or nil
-- for any other node. The roster checks the action against the list.
function Sheets.parse_focus(id: string): (string?, number?, string?)
	local row, part = string.match(id, "%.body%.inner%.qa%.row%-(%d+)%.r%.(%a+)%.editor$")
	if row == nil then
		row, part = string.match(id, "%.body%.inner%.row%-(%d+)%.r%.(%a+)%.editor$")
	end
	if row ~= nil and (part == "label" or part == "prompt") then
		local n = (tonumber(row) :: number) - #Sheets.SETTINGS
		return if n >= 1 then "quick" else nil, n, part
	elseif string.match(id, "%.body%.prompt%.editor$") ~= nil then
		return "prompt", nil, nil
	end
	return nil, nil, nil
end

-- A change event's node id: the settings row (an index into Sheets.SETTINGS)
-- whose switch it names, or nil for any other node. The switch's id is
-- `….row-<i>.r.t.sw`: Tern names an unkeyed node by its place among its
-- parent's children, so every level down to the switch is keyed.
function Sheets.parse_switch(id: string): number?
	local row = tonumber(string.match(id, "%.body%.inner%.row%-(%d+)%.r%.t%.sw$"))
	if row ~= nil and Sheets.SETTINGS[row] ~= nil and type(Sheets.SETTINGS[row].default) == "boolean" then
		return row
	end
	return nil
end

-- Parts ---------------------------------------------------------------------------------

function Sheets.foot(buttons: { any }, note: string?): any
	local children = table.clone(buttons)
	if note ~= nil then
		table.insert(children, U.text("ar-sheet-note", note, "note"))
	end
	return U.div("ar-sheet-f", children, "foot")
end

local function touch(ctx: C.ViewCtx): boolean
	return (ctx.ui.settings_cols or 100) <= 60 or (ctx.ui.settings_rows or 40) <= 22
end

-- Every blocking sheet but Settings (user, 2026-11-25, popups prototype):
-- Tern's own overlay over the layer's scrim, centred on the Mac, a bottom
-- drawer on a touch screen (the settings rule), its buttons in the foot.
function Sheets.panel(ctx: C.ViewCtx, kind: string, icon: string, title: string, sub: string, body: any, foot: any): any
	local bottom = touch(ctx)
	local large = kind == "keys" or kind == "sessions"
	return U.node("overlay", {
		key = "sheet", role = "ar." .. kind, head = title, meta = sub, icon = icon,
		anchor = if bottom then nil else "center", side = if bottom then "bottom" else nil,
		size = if bottom and large then 0.85 elseif large then "lg" else "sm",
		foot = "layer.scrim.sheet.foot",
	}, { body, foot })
end

local function agent_line(ctx: C.ViewCtx, agent: C.Agent?, fallback: string): any
	if agent == nil then
		return U.div("ar-sheet-agent", { U.text("ar-sheet-agent-t", fallback, "t") }, "agent")
	end
	local children = { U.lamp(agent.state), U.text("ar-sheet-agent-t", agent.title) }
	if agent.project ~= "" then
		table.insert(children, U.text("ar-faint", C.project_label(ctx.settings, agent.project)))
	end
	return U.div("ar-sheet-agent", children, "agent")
end

local function chosen(sheet: C.Sheet): string
	return if sheet.cancel then " is-cursor" else ""
end

-- Cancel, then the confirm button; `cancel` (the sheet's) says which one
-- has the cursor (the confirm button when the sheet opens).
local function confirm_foot(sheet: C.Sheet, label: string, danger: boolean, can_confirm: boolean): any
	local buttons = {
		U.button("cancel", "Cancel", "sheet-cancel", { class = chosen(sheet), caps = row_for("sheet-cancel", "sheet:confirm") }),
	}
	if can_confirm then
		-- A tap confirms whatever the cursor chose (`sheet-do`; ⏎ is `sheet-confirm`).
		table.insert(buttons, U.button("confirm", label, "sheet-do", {
			class = (if danger then "is-danger" else "is-primary") .. (if sheet.cancel then "" else " is-cursor"),
			caps = row_for("sheet-confirm", "sheet:confirm"),
		}))
	end
	return Sheets.foot(buttons, nil)
end

-- Settings ------------------------------------------------------------------------------

-- One settings row (Sheets.SETTINGS[i]): a switch, a choice's segments, or
-- the classifier's model field.
local function setting_row(ctx: C.ViewCtx, sheet: C.Sheet, i: number, field: Setting): any
	-- The classifier's model is a field over omp's roles and models.
	if field.name == "classify_model" then
		return ModelPick.row(ctx, sheet, i, field.label, field.hint)
	end
	local values: any = ctx.settings
	local options = C.CHOICES[field.name]
	local choice = options ~= nil
	local on = values[field.name] == true
	local right: { any } = {}
	if options ~= nil then
		local current = C.read_choice(field.name, values[field.name])
		local segments: { any } = {}
		for _, option in options do
			local button = U.button(option[1], option[2], "choice=" .. field.name .. ":" .. option[1], {
				class = "ar-choice" .. (if current == option[1] then " is-on" else ""),
			})
			-- "(default)" sits under the chosen button itself, only when the
			-- chosen one is the default: under the group it read as naming
			-- the last button (user, 2026-11-16).
			table.insert(segments, U.div("ar-set-sw", if current == option[1] and option[1] == options[1][1]
				then { button, U.text("ar-set-d", "(default)", "d") }
				else { button }))
		end
		if field.of ~= nil then
			table.insert(right, U.text("ar-set-of", field.of, "of"))
		end
		table.insert(right, U.div("ar-choice-segments", segments, "segments"))
		if field.name == "key_hints" then
			-- Every hint again (roster.luau `hints-reset`).
			table.insert(right, U.button("over", "Start over", "hints-reset", { title = "Restore all key hints" }))
		end
	else
		-- The switch sits at the right edge; at its default a quiet marker
		-- names it so, as on the choices. Off its default the marker stays,
		-- empty, with its line's height (sheets.css `.is-toggle`): a marker
		-- that came and went moved the switch 6 px about 70 ms into its
		-- knob's slide, and the rows under it with it. The wrapper is keyed
		-- (`t`): an unkeyed one put its place (`.r.0.sw`) into the switch's
		-- change id, which Sheets.parse_switch did not read, so a tap on the
		-- switch only flipped Tern's own drawing (0.129.0 to 0.168.0).
		-- Backspace restores a row's default.
		local toggle = U.node("switch", { key = "sw", on = on, aria = field.label })
		table.insert(right, U.div("ar-set-sw is-toggle", {
			toggle,
			U.text("ar-set-d", if on == field.default then "(default)" else "", "d"),
		}, "t"))
	end
	local next_field = Sheets.SETTINGS[i + 1]
	local joins = next_field ~= nil and next_field.joined == true
	-- One setting over two rows: the label beside the first device's line,
	-- the hint beside the next one's (its own hint is never drawn), so the
	-- text and the lines each read as one column. The first row keeps the
	-- hint too, for the phone's stacked rows (sheets.css shows one of them).
	local text: { any } = if field.joined then { U.text("ar-set-h", Sheets.SETTINGS[i - 1].hint) }
		else { U.text("ar-set-l", field.label), U.text("ar-set-h", field.hint) }
	local kids: { any } = { U.div("ar-set-b", text, "b"), U.div("ar-set-r", right, "r") }
	return U.el("div", {
		key = "row-" .. i,
		class = "ar-set" .. (if choice then " ar-choice-setting" else "") .. (if sheet.sel == i then " is-cur" else "")
			.. (if field.joined then " is-joined" else "") .. (if joins then " has-joined" else ""),
		actions = if choice then nil else { click = "set=" .. field.name },
	}, kids)
end

-- A group's heading inside a tab, in the keys sheet's style. Its key
-- (`g-<name>`, "Cold cache" gives `g-cold-cache`) is where
-- `settings-page=<tab>.<name>` opens the tab (roster.luau).
local function group(title: string): any
	return U.text("ar-sheet-group", title, "g-" .. (string.gsub(string.lower(title), "%s+", "-")))
end

local function settings_sheet(ctx: C.ViewCtx, sheet: C.Sheet): any
	local extra = Route.extra(sheet)
	local page = Sheets.page(sheet)
	local body: { any } = {}
	for i, field in Sheets.SETTINGS do
		if field.page == page then
			if field.head ~= nil then table.insert(body, group(field.head)) end
			table.insert(body, setting_row(ctx, sheet, i, field))
		end
	end
	if page == Sheets.REPLIES then
		-- A send to an agent whose cache went cold, and what omp does to an
		-- idle agent (read only, lib/v_idle.luau); then the quick actions,
		-- whose rows follow the settings rows (lib/v_quick.luau).
		table.insert(body, group("Cold cache"))
		for _, node in require("./v_cold").settings_rows(ctx) do table.insert(body, node) end
		table.insert(body, require("./v_idle").settings_row(ctx))
		table.insert(body, group("Quick actions"))
		for _, node in VQuick.settings_page(ctx, sheet, extra, #Sheets.SETTINGS) do table.insert(body, node) end
	elseif page == Sheets.PROJECTS then
		table.insert(body, group("Areas"))
		for _, node in AreasEditor.settings_page(ctx) do table.insert(body, node) end
		table.insert(body, group("Focus"))
		for _, node in require("./focus_ui").settings_page(ctx) do table.insert(body, node) end
	end
	-- While a quick action is edited the footer stops or saves the edit, so a
	-- touch screen needs no ⏎; otherwise it closes the sheet.
	local areas_field = page == Sheets.PROJECTS and AreasEditor.state(ctx.ui).field ~= nil
	local areas_saving = page == Sheets.PROJECTS and AreasEditor.state(ctx.ui).saving.field ~= nil
	local model_field = ModelPick.editing(sheet)
	local editing_field = extra.field == "quick" or areas_field or model_field
	local buttons: { any } = if editing_field
		then {
			U.button("cancel", "Cancel", "sheet-cancel", { caps = row_for("sheet-cancel", "sheet:settings") }),
			U.button("save", "Save", "sheet-change", { class = "is-primary", caps = row_for("sheet-change", "sheet:settings") }),
			U.button("close", "Close", "settings-close", { class = "ar-pref-close" }),
		}
		else { U.button("close", "Close", "settings-close", { class = "ar-pref-close", caps = row_for("sheet-cancel", "sheet:settings") }) }
	if areas_saving then
		local save = U.button("save", "Save", nil, { class = "is-primary", title = "Saving the areas" })
		table.insert(save.c, 1, U.wait_spinner("Saving the areas"))
		if editing_field then buttons[2] = save else table.insert(buttons, 1, save) end
	end
	-- Only an open field says its keys (what esc does to the text you typed
	-- is not visible). Browsing needs no words: the rows, tabs and Close say it.
	local note = if extra.field == "quick"
		then "⏎ saves · ⇥ next field · esc stops editing"
		elseif areas_field then "⏎ saves · esc stops editing"
		elseif model_field then "↑↓ choose · ⏎ picks · esc stops"
		else nil
	if note ~= nil then table.insert(buttons, 1, U.text("ar-sheet-note", note, "note")) end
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
	-- A second copy of the tabs in the foot row: shown only on a phone on
	-- its side, where it sits left of Close (sheets.css, kit C12 R3).
	table.insert(buttons, 1, U.div("ar-pref-tabs ar-pref-foot-tabs", tabs, "tabs"))
	local side = if touch(ctx) then "bottom" else "right"
	return U.node("overlay", {
		key = "sheet", role = "ar.settings", side = side, size = if side == "bottom" then (if page == Sheets.PROJECTS then 1 else 0.85) else "lg",
		head = "Settings", icon = "sliders",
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
			table.insert(body, U.text("ar-sheet-group", SCOPE_NAMES[row.scope] or U.sentence(row.scope), "g-" .. index))
		end
		local now = valid[row.scope .. ":" .. row.label] == true
		local children = { U.keycap(Route.binding(row, state.return_sends ~= false)), U.text("ar-key-l", row.label) }
		table.insert(body, U.div("ar-key-row" .. (if now then " is-now" else ""), children, "k-" .. index))
	end
	-- The first-run tour again (lib/tour.luau), where the keys are explained:
	-- the Mac only, as the tour.
	local buttons: { any } = {}
	if ctx.ui.return_touch ~= true then
		table.insert(buttons, U.button("tour", "Show the tour", "show-tour", { title = "Replay the six-step tour of lanes, cards, the cache line, Find, and keys" }))
	end
	table.insert(buttons, U.button("close", "Close", "sheet-cancel", { caps = row_for("sheet-cancel", "sheet:keys") }))
	return Sheets.panel(ctx, "keys", "keyboard", "Keys", "Bright keys work now",
		U.div("ar-sheet-b", body, "body"),
		Sheets.foot(buttons, nil))
end

-- Confirmations ----------------------------------------------------------------------------

local function title_of(list: C.List?, sheet: C.Sheet): string
	local agent = Model.by_pane(if list ~= nil then list.agents else nil, sheet.pane)
	return if agent ~= nil then agent.title else (Route.extra(sheet).title or "This agent")
end

-- Why the agent a card's menu (or its restart, for an agent Tern no
-- longer draws) named is not in its restart review (the review keeps the
-- targets of the moment it opened).
local function not_now(agent: C.Agent?): string
	if agent == nil then
		return "That agent is gone"
	elseif agent.state == "parked" then
		return "It is parked: bring it back first"
	elseif agent.state == "exited" then
		return "It has exited"
	elseif agent.undrawn == true and agent.omp == nil then
		return "Simul has not found its omp process: quit it in its pane and start it again"
	elseif agent.omp == nil or not agent.omp.outdated then
		return "It runs the newest omp"
	elseif agent.state == "working" then
		return "It is working: it can restart once it is idle"
	elseif agent.state == "waiting_input" then
		return "It waits for an answer: it can restart once it is idle"
	end
	return "It can restart once it is idle"
end

-- What stops with a target Tern no longer draws, which restarts in any live
-- state: nil for an idle one.
local function stops_with(target: Route.Target): string?
	if target.undrawn ~= true then
		return nil
	elseif target.identity.state == "working" then
		return "It is working: its turn stops"
	elseif target.identity.state == "waiting_input" then
		return "It waits for an answer: its question closes"
	end
	return nil
end

-- The restart review: every idle agent on an older omp (`r`, the view
-- switch's hold on a phone), the one agent a card's menu named, or the one
-- Tern no longer draws (its card's restart).
local function restart_sheet(ctx: C.ViewCtx, sheet: C.Sheet): any
	local extra = Route.extra(sheet)
	local targets = extra.targets or {}
	local one = sheet.pane ~= nil
	local body: { any } = {}
	if #targets == 0 and one then
		local agent = Model.by_pane(if ctx.list ~= nil then ctx.list.agents else nil, sheet.pane)
		if agent ~= nil then
			table.insert(body, U.div("ar-sheet-agent", {
				U.lamp(agent.state),
				U.text("ar-sheet-agent-t", agent.title),
				U.text("ar-faint", Route.versions(agent)),
			}, "agent"))
		end
		table.insert(body, U.text("ar-sheet-p", not_now(agent), "none"))
	elseif #targets == 0 then
		table.insert(body, U.text("ar-sheet-p", "No idle agents run an older omp right now", "none"))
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
		then (if #targets > 0 then "Restart this agent?" else "Restart this agent")
		elseif #targets == 0 then "Restart idle agents"
		else string.format("Restart %d idle agent%s?", #targets, if #targets == 1 then "" else "s")
	local note = if one and undrawn
		then "Tern stopped drawing it: it resumes its session in its pane, on the newest omp, and Tern draws it again"
		elseif one then "It resumes its session in its pane, on the newest omp"
		else "Each agent resumes its session in its pane; working and waiting agents stay unchanged"
	return Sheets.panel(ctx, "restart", "app-omp", title, note,
		U.div("ar-sheet-b", body, "body"),
		confirm_foot(sheet, "Restart", false, #targets > 0))
end

-- Where a background agent runs, as its sheets name it ("window 2" with a
-- no-break space, so a narrow sheet never leaves the number alone on a line).
local function window_of(key: string): string
	return if key == "" then "the first window" else "window\u{00A0}" .. key
end

-- A background agent's line in its sheets: lamp, title, project and window.
local function background_line(ctx: C.ViewCtx, row: C.Background): any
	local where = window_of(row.window)
	return U.div("ar-sheet-agent", {
		U.lamp(if row.working then "working" else "idle"),
		U.text("ar-sheet-agent-t", row.title),
		U.text("ar-faint", if row.project ~= "" then C.project_label(ctx.settings, row.project) .. " · " .. where else where),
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
		table.insert(body, background_line(ctx, row))
		if row.working then
			table.insert(body, U.text("ar-sheet-p", "It is working: its turn stops", "working"))
		end
		table.insert(body, U.text("ar-sheet-p", "To keep it as it is, restart Tern instead: closed windows open again", "restart"))
	end
	return Sheets.panel(ctx, "bring", "log-in", "Bring " .. title_of(ctx.list, sheet) .. " here?",
		"It closes in " .. where .. " and resumes its session in a new tab here",
		U.div("ar-sheet-b", body, "body"),
		confirm_foot(sheet, "Bring here", false, row ~= nil))
end

local function close_sheet(ctx: C.ViewCtx, sheet: C.Sheet): any
	local row = Route.extra(sheet).background
	if row ~= nil then
		local body: { any } = { background_line(ctx, row) }
		if row.working then
			table.insert(body, U.text("ar-sheet-p", "It is working now; its turn stops with it", "working"))
		end
		return Sheets.panel(ctx, "close", "x", "Close " .. row.title .. "?", "This ends its program in " .. window_of(row.window) .. ".",
			U.div("ar-sheet-b", body, "body"),
			confirm_foot(sheet, "Close agent", true, true))
	end
	local agent = Model.by_pane(if ctx.list ~= nil then ctx.list.agents else nil, sheet.pane)
	local title = title_of(ctx.list, sheet)
	local body: { any } = { agent_line(ctx, agent, title) }
	if agent ~= nil and agent.state == "working" then
		table.insert(body, U.text("ar-sheet-p", "It is working now; its turn stops with it", "working"))
	end
	local draft = if sheet.pane ~= nil then ctx.ui.drafts[tostring(sheet.pane)] else nil
	if draft ~= nil and string.find(draft.buf.text, "%S") ~= nil then
		table.insert(body, U.text("ar-sheet-p", string.format("Its draft (%d characters) is deleted with it", utf8.len(draft.buf.text) or #draft.buf.text), "draft"))
	end
	return Sheets.panel(ctx, "close", "x", "Close " .. title .. "?", "This ends its program.",
		U.div("ar-sheet-b", body, "body"),
		confirm_foot(sheet, "Close agent", true, true))
end

local function interrupt_sheet(ctx: C.ViewCtx, sheet: C.Sheet): any
	local title = title_of(ctx.list, sheet)
	return Sheets.panel(ctx, "interrupt", "warning", "Interrupt " .. title .. "?", "This stops the turn. The agent stays open.",
		U.div("ar-sheet-b", {
			agent_line(ctx, Model.by_pane(if ctx.list ~= nil then ctx.list.agents else nil, sheet.pane), title),
			U.text("ar-sheet-p", "The agent keeps its partial output and waits for your next prompt", "keeps"),
		}, "body"),
		confirm_foot(sheet, "Interrupt", true, true))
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
		class = "ar-sheet-bg",
		attrs = { ["aria-label"] = "Close" },
		actions = { click = if sheet.kind == "settings" then "settings-close" else "sheet-cancel" },
	})
	-- "layer" is the region's name in the path; the col carries no key.
	local layer = "ar-sheet-layer is-" .. sheet.kind .. (if sheet.kind == "sessions" and Route.extra(sheet).detail then " is-detail" else "")
	return U.node("col", nil, { U.div(layer .. C.pane_class((C.desk(ctx.ui))), { backdrop, content }, "scrim") })
end

return Sheets
