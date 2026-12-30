--!strict
-- The layer (CSS in sheets.css): one sheet at a time, each Tern's own
-- overlay over a scrim (`Sheets.panel`; Settings builds its own). Kinds
-- (Contracts SheetKind): settings, keys (rows from lib/keys.luau), restart,
-- close, bring, new agent, the session explorer (lib/v_sessions.luau).
--
-- Sheets use `layer.scrim.sheet.<child>`; settings inserts `content`
-- before `body` for its page tabs (Contracts.path_sheet_row). Close,
-- restart and bring name what they act on and start on their confirm
-- button (lib/route.luau `Route.sheet`); each opens only for a surprise
-- (dev/kit-decisions.md decision 35): a turn that stops, a crew, several
-- agents. A stop interrupts at once, and one idle agent restarts or comes
-- here at once (roster.luau). Clicks reach the sheet without
-- pointer-events overrides (Tern 0.9.6 and later).
--
-- A text field inside a sheet is an `editor` node under a keyed wrapper:
-- `body.inner.qa.row-<n>.r.label.editor` and `….r.prompt.editor` (a quick
-- reply's button text and prompt in settings; `qa` is the quick actions'
-- `drag` list, `bx` the spheres'; the add line sits after the list, at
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
local SpheresEditor = require("./spheres_editor")
local ModelPick = require("./model_pick")
local FormDrafts = require("./form_drafts")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Sheets = {}

-- `page`: the tab that shows the row (Sheets.PAGES); `head`: a group heading
-- drawn over the row.
export type Setting = { name: string, label: string, hint: string, default: boolean | string, page: number, head: string? }

-- The tabs (0.244.0; user, 2026-11-25, on the settings refactor: "should
-- this item be in settings, or in the UI closer to the change it makes?",
-- then "consider a minimal set of tab groupings"). Each tab answers one
-- question: Alerts, how and when Simul calls you; Replies, how it reads a
-- turn and what happens when you answer; Display, what it shows and how it
-- looks on this screen; Projects, where projects live, which spheres each
-- Focus shows and how large a start may be. Projects holds the spheres
-- (lib/spheres_editor.luau) and the Focus table (lib/focus_ui.luau), which
-- were tabs of their own.
Sheets.PAGES = { "Alerts", "Replies", "Display", "Projects" }
Sheets.ALERTS, Sheets.REPLIES, Sheets.DISPLAY, Sheets.PROJECTS = 1, 2, 3, 4

-- The settings rows. The values live in `tern.kv` `settings` (the window
-- writes them); the labels and hints live here with the sheet. A tab's rows
-- are next to each other, in the order the tab shows them, so the cursor
-- steps through them (Sheets.page_bounds). Replies comes last: its quick
-- actions are the rows after these (`#Sheets.SETTINGS + n`).
Sheets.SETTINGS = {
	{ name = "sound", label = "Arrival sound", hint = "Plays when an agent starts waiting or finishes without a Tern alert", default = false, page = 1 },
	{ name = "arrival_banner", label = "Arrival banner", hint = "Names each agent that enters Needs you; Everywhere also shows it over Arena, Kit and the other lanes", default = "everywhere", page = 1 },
	{ name = "snooze_alert", label = "Snooze alert", hint = "Wakes snoozed cards this long before their cache goes cold", default = "5", page = 1 },
	{ name = "snooze_return", label = "Dismissed cards", hint = "Return puts dismissed cards back in Needs you at the snooze alert", default = "stay", page = 1 },
	{ name = "tern_banners", label = "Agent banners", hint = "Tern's banners and cards for agents while Simul has focus", default = "hide", page = 1, head = "Tern" },
	{ name = "keep_awake", label = "Keep Needs you awake", hint = "Stops Tern from hibernating agents in Needs you; each one stays in memory", default = true, page = 1 },
	{ name = "update_check", label = "Check for updates", hint = "Asks GitHub once a day for the newest Simul version; sends no data about you", default = true, page = 1, head = "Updates" },
	{ name = "update_auto", label = "Install updates automatically", hint = "Installs newer minor and patch versions when update checks are on; a new major version waits for you", default = false, page = 1 },
	{ name = "palette", label = "Palette", hint = "Changes the colours of the lane rail, reason pills and project icons", default = "signal", page = 3 },
	{ name = "other_lanes", label = "Other lanes", hint = "On desktop, dim other lanes while a card is open; Compact shows only dimmed headers", default = "normal", page = 3 },
	{ name = "all_windows", label = "All windows", hint = "Includes agents from other Tern windows, even closed ones", default = false, page = 3 },
	{ name = "key_hints", label = "Key hints", hint = "Learning hides key hints as you use the keys", default = "learn", page = 3, head = "Keys" },
	{ name = "bar_hide", label = "Hide Tern top bar", hint = "Gives Simul the full screen on your phone", default = true, page = 3, head = "Phone" },
	{ name = "phone_return", label = "Return after a message", hint = "On the phone, your first message in a pane you opened from Simul brings you back to Simul", default = true, page = 3 },
	{ name = "start_budget", label = "Start budget", hint = "Flags projects whose new agents would start above this many tokens", default = "32000", page = 4 },
	{ name = "discovery", label = "Discovery", hint = "Shows repositories with a recent Git commit or omp session; a sphere can choose None or Folders. Off stops them all", default = "off", page = 4 },
	{ name = "return_key", label = "Return key", hint = "Auto sends on the Mac; on a phone, or in a small pane while a phone is connected, it adds a line", default = "auto", page = 2 },
	{ name = "classify_model", label = "Classifier model", hint = "Reads finished turns for requests; sends prompt and visible text on your omp quota; Off sends nothing", default = C.CLASSIFY.model, page = 2, head = "Classifier" },
	{ name = "ask_marks", label = "Ask marks", hint = "Tap request marks to draft replies", default = true, page = 2 },
	{ name = "auto_dismiss", label = "Auto-dismiss reports (experimental)", hint = "Moves turns with no request to idle; it can miss one", default = false, page = 2 },
	{ name = "remote_messages", label = "Messages between hosts", hint = "Lets agents here and on the other hosts in your windows find and message each other; a message can start a turn", default = false, page = 2, head = "Agents" },
} :: { Setting }
Route.settings_count = #Sheets.SETTINGS

local SCOPE_NAMES: { [string]: string } = {
	views = "Both views",
	agents = "Agents view",
	projects = "Arena: Projects",
	kit = "Kit",
	cards = "An open card (both views)",
	answer = "A dialog with the keys (⇥ on its card)",
	editor = "Reply editor",
	page = "A project's page",
	focus = "Spheres",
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
	return C.path_sheet_row(sheet.sel, sheet.kind, if Route.quick_row(sheet) then "qa" else nil)
end

-- A drop in the quick actions list (Tern's `drag`: `{act, item = <row
-- path>, value = <0-based index>}`) as `qa-place`, valued `<from>:<to>`
-- (1-based places in the list), or nil.
function Sheets.dragged(ev: any): (string?, string?)
	if ev.act ~= "qa-drag" or type(ev.value) ~= "number" or type(ev.item) ~= "string" then return nil, nil end
	local row = tonumber(string.match(ev.item, "row%-(%d+)$"))
	if row == nil then return nil, nil end
	local from = row - #Sheets.SETTINGS
	if from < 1 then return nil, nil end
	return "qa-place", from .. ":" .. (math.floor(ev.value) + 1)
end

-- The settings rows' layout: each row's setting and tab, in row order. An
-- open Settings sheet saved under another layout still comes back
-- (lib/view_state.luau): it follows the selected setting by name, not by row
-- number, and drops edits that refer to rows by number.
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
-- actions. The spheres and the Focus table on Projects have no row cursor:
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

-- The settings sheet's open field saves when its typing ends (decision 35:
-- a gesture that names its result applies): ⏎ (roster.luau `sheet_change`),
-- and here a tap on another tab and the sheet's close (esc, `,`, the
-- phone's pull, a tap outside, another sheet). The roster passes
-- `commit_quick`, which saves the quick action being edited. A value that
-- cannot be saved stays as that field's draft (lib/form_drafts.luau: a
-- quick action by what it holds, the classifier model row; the spheres pattern
-- in its own `draft`) and opens again with its error. Returns why something
-- was not saved, for the notice, else nil.
function Sheets.leave(ctx: C.ViewCtx, sheet: C.Sheet, api: any, commit_quick: () -> boolean): string?
	local extra = Route.extra(sheet)
	local missed: { string } = {}
	if extra.field == "quick" and extra.edit ~= nil and not commit_quick() then
		local edit = extra.edit
		local why = extra.qa_error or "try again"
		-- The draft goes with the action as listed now.
		local a = FormDrafts.quick_target(ctx.settings.actions, edit.was)
		FormDrafts.put(ctx.ui, FormDrafts.quick_key(a), {
			label = edit.label.text, prompt = edit.prompt.text, when = table.clone(edit.when), mode = edit.mode, error = why,
		}, FormDrafts.quick_key(edit.was))
		extra.edit, extra.part, extra.field, extra.qa_error = nil, nil, nil, nil
		table.insert(missed, "Quick action not saved: " .. why)
	end
	local model = ModelPick.leave(sheet, api)
	if model ~= nil then table.insert(missed, "Classifier model not saved: " .. model) end
	local pattern = SpheresEditor.leave(ctx)
	if pattern ~= nil then table.insert(missed, "Regex not saved: " .. pattern) end
	return if #missed > 0 then table.concat(missed, "; ") else nil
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
	end
	return 0
end

-- The node to focus for the sheet's active text field, or nil.
function Sheets.field_path(sheet: C.Sheet): string?
	local extra = Route.extra(sheet)
	if sheet.kind == "new" then
		-- The model picker (lib/new_model_pick.luau) or the list of bundles
		-- (lib/new_kit.luau) has the keys: no field.
		if extra.mpick ~= nil or (extra.kit_list ~= nil and extra.kit_list.quiet == true) then return nil end
		-- One path for the search, the name and the message keeps the
		-- keyboard up between the steps; on a narrow screen step 1's field is
		-- the one row's instead (`row`).
		return if extra.row == true and (extra.step or 1) == 1 then New.ROW else "main.app.new.body.prompt.editor"
	end
	local field = extra.field
	if field == "quick" then
		return if extra.part == nil then nil else Sheets.row_path(sheet) .. ".r." .. extra.part .. ".editor"
	elseif sheet.kind == "settings" and Sheets.page(sheet) == Sheets.PROJECTS then
		return SpheresEditor.active_path(sheet)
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
-- Tern's modal overlay, with its buttons in the foot (none: no foot; a tap
-- outside, esc and the phone's pull close it). Every sheet is a centred card
-- on every client. One view serves them all, and the pane has the size of the
-- client that used it last, so a drawer chosen from that size stretched over
-- the Mac's window while the phone held the pane (user, 2026-12-23). Tern
-- itself draws every overlay on the phone as a bottom sheet
-- (`.sf-overlay.ph`), at its large detent for the size `lg`: no sheet here
-- asks for that. The restart review lists agent titles, so it takes Tern's
-- middle width; Keys and the past sessions have their own (sheets.css).
function Sheets.panel(ctx: C.ViewCtx, kind: string, icon: string, title: string, sub: string, body: any, foot: any?): any
	return U.node("overlay", {
		key = "sheet", role = "ar." .. kind, head = title, meta = sub, icon = icon,
		modal = true, actions = { outside = "sheet-cancel" },
		anchor = "center", size = if kind == "keys" or kind == "sessions" or kind == "restart" then "md" else "sm",
		foot = if foot ~= nil then "layer.scrim.sheet.foot" else nil,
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
-- has the cursor, so what ⏎ does (the confirm button when the sheet opens, but
-- Cancel for one that the ⏎ of `m`'s menu opened).
local function confirm_foot(sheet: C.Sheet, label: string, danger: boolean, can_confirm: boolean): any
	local enter = row_for("sheet-confirm", "sheet:confirm")
	local cancel = U.button("cancel", "Cancel", "sheet-cancel", { class = "ar-press" .. chosen(sheet), caps = row_for("sheet-cancel", "sheet:confirm") })
	if sheet.cancel and enter ~= nil then
		-- Separate caps: Esc and Return are alternatives, not a chord.
		table.insert(cancel.c, U.keycap(enter))
	end
	local buttons = { cancel }
	if can_confirm then
		-- A tap confirms whatever the cursor chose (`sheet-do`; ⏎ is `sheet-confirm`).
		table.insert(buttons, U.button("confirm", label, "sheet-do", {
			class = (if danger then "is-danger" else "is-primary") .. " ar-press" .. (if sheet.cancel then "" else " is-cursor"),
			caps = if sheet.cancel then nil else enter,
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
	-- Both act on what the classifier read (lib/asks.luau, lib/wmodel.luau).
	if (field.name == "ask_marks" or field.name == "auto_dismiss") and values.classify_model == "off" then
		field = table.clone(field)
		field.hint = "Needs a classifier model; it is off"
	end
	local options = C.CHOICES[field.name]
	local choice = options ~= nil
	local on = values[field.name] == true
	local right: { any } = {}
	if options ~= nil then
		local current = C.read_choice(field.name, values[field.name] or field.default)
		local segments: { any } = {}
		for _, option in options do
			local button = U.button(option[1], option[2], "choice=" .. field.name .. ":" .. option[1], {
				class = "ar-choice" .. (if current == option[1] then " is-on" else ""),
			})
			-- "(default)" sits under the chosen button itself, only when the
			-- chosen one is the default: under the group it read as naming
			-- the last button (user, 2026-11-16).
			table.insert(segments, U.div("ar-set-sw", if current == option[1] and option[1] == field.default
				then { button, U.text("ar-set-d", "(default)", "d") }
				else { button }))
		end
		table.insert(right, U.div("ar-choice-segments", segments, "segments"))
		if field.name == "key_hints" then
			-- Every hint again (roster.luau `hints-reset`).
			table.insert(right, U.button("over", "Reset hints", "hints-reset", { class = "ar-press", title = "Show all key hints again" }))
		end
	else
		-- The switch sits at the right edge; at its default a quiet marker
		-- names it so, as on the choices. Off its default the marker stays,
		-- empty, with its line's height (sheets.css `.is-toggle`): a marker
		-- that came and went moved the switch 6 px about 70 ms into its
		-- knob's slide, and the rows under it with it. The wrapper is keyed
		-- (`t`). The switch takes no pointer (sheets.css): a click or tap
		-- reaches the row's `set=` action, so the setting flips once.
		-- Backspace restores a row's default.
		local toggle = U.node("switch", { key = "sw", on = on, aria = field.label })
		table.insert(right, U.div("ar-set-sw is-toggle", {
			toggle,
			U.text("ar-set-d", if on == field.default then "(default)" else "", "d"),
		}, "t"))
	end
	local text = { U.text("ar-set-l", field.label), U.text("ar-set-h", field.hint) }
	local kids: { any } = { U.div("ar-set-b", text, "b"), U.div("ar-set-r", right, "r") }
	return U.el("div", {
		key = "row-" .. i,
		class = "ar-set" .. (if choice then " ar-choice-setting" else " ar-press") .. (if sheet.sel == i then " is-cur" else ""),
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
	local discovery: any = nil
	for i, field in Sheets.SETTINGS do
		if field.page == page then
			if field.name == "discovery" then
				local discovery_field = field
				if ctx.layers ~= nil and ctx.layers.repos_partial and (ctx.settings.discovery or field.default) ~= "off" then
					discovery_field = table.clone(field)
					discovery_field.hint ..= "; some repositories may be missing"
				end
				discovery = setting_row(ctx, sheet, i, discovery_field)
			else
				if field.head ~= nil then table.insert(body, group(field.head)) end
				table.insert(body, setting_row(ctx, sheet, i, field))
				if field.name == "tern_banners" then
					-- Tern settings that conflict with Simul, while they are on
					-- (lib/tern_prefs.luau).
					for _, node in require("./tern_prefs").rows(ctx.tern_prefs) do table.insert(body, node) end
				end
				if field.name == "update_auto" and ctx.update ~= nil then
					-- What the last check found, and Update (lib/update.luau).
					local sessions: { string } = {}
					for _, agent in (if ctx.list ~= nil then ctx.list.agents else {}) :: { C.Agent } do
						if agent.omp ~= nil and agent.state ~= "exited" and agent.state ~= "parked" then table.insert(sessions, agent.title) end
					end
					table.insert(body, require("./update").settings_row(ctx.update, sessions, ctx.now))
				end
				if field.name == "update_auto" then
					-- The omps that run without Simul's extension.
					local row = require("./bare_omp").settings_row(ctx.list)
					if row ~= nil then table.insert(body, row) end
				end
			end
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
		for _, node in VQuick.settings_page(ctx, sheet, extra, #Sheets.SETTINGS, touch(ctx)) do table.insert(body, node) end
	elseif page == Sheets.PROJECTS then
		for _, node in SpheresEditor.settings_page(ctx, discovery) do table.insert(body, node) end
		table.insert(body, group("Kit"))
		for _, node in require("./kit_settings").settings_page(ctx) do table.insert(body, node) end
		table.insert(body, group("Focus"))
		for _, node in require("./focus_ui").settings_page(ctx) do table.insert(body, node) end
	end
	-- No Save, no Close and no Cancel: a field saves when its typing ends
	-- (⏎, a tap elsewhere, another tab, and the sheet's close: a tap outside,
	-- esc, `,` and the phone's pull; Sheets.leave).
	local spheres_field = page == Sheets.PROJECTS and SpheresEditor.state(ctx.ui).field ~= nil
	local model_field = ModelPick.editing(sheet)
	local editing_field = extra.field == "quick" or spheres_field or model_field
	local buttons: { any } = {}
	-- Only an open field says its keys (that esc saves is not visible), on
	-- the Mac: the phone hides the note (sheets.css). Browsing needs no
	-- words: the rows and tabs say it.
	local note = if extra.field == "quick"
		then "⏎ save · ⇥ next field · esc save and close"
		elseif spheres_field then "⏎ save · esc save and close"
		elseif model_field then "↑↓ choose · ⏎ select · esc select and close"
		else nil
	if note ~= nil then table.insert(buttons, U.text("ar-sheet-note", note, "note")) end
	local tabs = {}
	for i, title in Sheets.PAGES do
		local children = {}
		local caps = row_for("settings-page-" .. i, "sheet:settings-pages")
		-- A field with the caret types the digits.
		if caps ~= nil and not editing_field then table.insert(children, U.keycap(caps)) end
		table.insert(children, U.text("ar-btn-l", title))
		table.insert(tabs, U.el("button", {
			key = "page-" .. i,
			class = "ar-btn ar-pref-tab ar-press" .. (if page == i then " is-on" else ""),
			actions = { click = "settings-page=" .. i },
		}, children))
	end
	-- A second copy of the tabs in the foot row: shown only on a phone,
	-- upright or on its side (sheets.css, kit C12 R3), where the keys note
	-- beside it is hidden. A foot that holds only the copy (`is-tabs`) goes
	-- where the copy is hidden; with the note it stays, for the Mac's note.
	local tabs_only = note == nil
	table.insert(buttons, 1, U.div("ar-pref-tabs ar-pref-foot-tabs", tabs, "tabs"))
	local side = if touch(ctx) then "bottom" else "right"
	return U.node("overlay", {
		key = "sheet", role = "ar.settings", side = side, size = if side == "bottom" then (if page == Sheets.PROJECTS then 1 else 0.85) else "lg",
		head = "Settings", icon = "sliders",
		modal = true, actions = { outside = "settings-close" },
		foot = "layer.scrim.sheet.foot",
	}, {
		U.div("ar-pref-content", {
			U.div("ar-pref-tabs", tabs, "tabs"),
			U.keep_scroll("ar-sheet-b ar-pref-scroll", body, "body", editing_field),
		}, "content"),
		U.div("ar-sheet-f" .. (if tabs_only then " is-tabs" else ""), buttons, "foot"),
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
	-- the Mac only, as the tour. The phone's sheet has no foot. The tour
	-- leaves Edit spheres, so not while that holds a draft, picks or a write.
	local spheres = require("./v_spheres_edit").mode.get(ctx.ui)
	local held = spheres ~= nil and (spheres.draft ~= nil or spheres.busy or #(spheres.picks or {}) > 0)
	local foot = if ctx.ui.return_touch ~= true and not held
		then Sheets.foot({ U.button("tour", "Show the tour", "show-tour", { class = "ar-press", title = "Restart the tour from the first step" }) }, nil)
		else nil
	return Sheets.panel(ctx, "keys", "keyboard", "Keys", "Bright keys work now",
		U.div("ar-sheet-b", body, "body"), foot)
end

-- Confirmations ----------------------------------------------------------------------------

local function title_of(list: C.List?, sheet: C.Sheet): string
	local agent = Model.by_pane(if list ~= nil then list.agents else nil, sheet.pane)
	return if agent ~= nil then agent.title else (Route.extra(sheet).title or "This agent")
end

-- Why the agent a card's menu (or its restart, for an agent Tern no
-- longer draws) named is not in its restart review (the review keeps the
-- targets of the moment it opened).
local function not_now(agent: C.Agent?, extension: boolean?): string
	if agent == nil then
		return "That agent is gone"
	elseif agent.state == "parked" then
		return "It is parked: bring it back first"
	elseif agent.state == "exited" then
		return "It has exited"
	elseif agent.undrawn == true and agent.omp == nil then
		return "Simul has not found its omp process: quit it in its pane and start it again"
	elseif agent.omp == nil or not (agent.omp.outdated or agent.omp.bare) then
		return "It runs the newest omp"
	elseif agent.omp.bare and agent.omp.no_extension and (extension or not agent.omp.outdated) then
		return "Install or enable Simul's extension in this omp profile first"
	elseif agent.state == "working" then
		return "It is working: it can restart once it is idle"
	elseif agent.state == "waiting_input" then
		return "It waits for an answer: it can restart once it is idle"
	elseif agent.state == "idle" then
		return "It is idle now: open this again to restart it"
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

-- An omp without Simul's extension names no background work (Target.unchecked).
local UNCHECKED = "Simul cannot check for background jobs or subagents: a restart stops them"

-- The restart review: every idle agent on an older omp (`r` off such a
-- card, the view switch's hold on a phone), or the one agent a gesture named
-- when it cannot restart at once (Route.restart_at_once): one Tern no longer
-- draws that works or waits, or one that cannot restart now (`not_now`).
-- Below its targets the review of all names the other agents on an older omp
-- and why each stays, so it accounts for every agent its entry's count holds.
local function restart_sheet(ctx: C.ViewCtx, sheet: C.Sheet): any
	local extra = Route.extra(sheet)
	local feed = extra.restart_reason == "feed"
	local extension = extra.restart_reason == "extension"
	local targets = extra.targets or {}
	local one = sheet.pane ~= nil
	local body: { any } = {}
	local later: { C.Agent } = {}
	if not one and not feed and ctx.list ~= nil then
		local listed: { [number]: boolean } = {}
		for _, target in targets do
			listed[target.pane] = true
		end
		for _, agent in ctx.list.agents do
			if agent.omp ~= nil and not listed[agent.pane] and (if extension then agent.omp.bare == true else agent.omp.outdated) then
				table.insert(later, agent)
			end
		end
	end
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
	elseif #targets == 0 and #later == 0 then
		table.insert(body, U.text("ar-sheet-p", if feed then "No omp agents can restart in this window right now"
			elseif extension then "Every omp agent has Simul's extension now" else "No agents run an older omp right now", "none"))
	end
	local undrawn = false
	local latest = if #targets > 0 then targets[1].latest else nil
	if latest ~= nil and not feed and not extension then
		table.insert(body, U.text("ar-sheet-p", "Target: omp " .. latest, "latest"))
	end
	-- Every agent of this review: said once, over them.
	if extension and #targets > 0 then table.insert(body, U.text("ar-sheet-p", UNCHECKED, "work")) end
	for i, target in targets do
		undrawn = undrawn or target.undrawn == true
		local row: { any } = {}
		-- An older omp's targets are idle and need no lamp; one Tern no longer
		-- draws may work or wait, and its lamp says so.
		if target.undrawn == true and target.identity.state ~= "idle" then
			table.insert(row, U.lamp(target.identity.state))
		end
		table.insert(row, U.text("ar-sheet-agent-t", target.title))
		table.insert(row, U.text("ar-faint", target.versions))
		table.insert(body, U.div("ar-sheet-agent", row, "row-" .. i))
		local stops = stops_with(target)
		if stops ~= nil then
			table.insert(body, U.text("ar-sheet-p", stops, "stops-" .. i))
		end
		-- Its background jobs and subagents, frozen with the target: a confirm
		-- agrees to stop these and no others (window.luau `restart_agents`).
		if target.stops ~= nil then
			table.insert(body, U.text("ar-sheet-p", target.stops, "work-" .. i))
		elseif target.unchecked and not extension then
			table.insert(body, U.text("ar-sheet-p", UNCHECKED, "work-" .. i))
		end
	end
	if #later > 0 then
		table.insert(body, U.text("ar-sheet-group", "Cannot restart now", "g-later"))
	end
	for _, agent in later do
		table.insert(body, U.div("ar-sheet-agent", {
			U.lamp(agent.state),
			U.text("ar-sheet-agent-t", agent.title),
			U.text("ar-faint", Route.versions(agent)),
		}, "later-" .. agent.pane))
		table.insert(body, U.text("ar-sheet-p", not_now(agent, extension), "why-" .. agent.pane))
	end
	local elsewhere = extra.restart_elsewhere or 0
	if feed and elsewhere > 0 then
		local where = if elsewhere == 1 then "another window: restart it from there" else "other windows: restart them from there"
		table.insert(body, U.text("ar-sheet-p", string.format("%d more in %s", elsewhere, where), "elsewhere"))
	end
	local title = if feed then "Restart for the new Simul feed"
		elseif one
		then (if #targets > 0 then "Restart this agent?" else "Restart this agent")
		elseif #targets == 0 then "Restart idle agents"
		else string.format("Restart %d idle agent%s?", #targets, if #targets == 1 then "" else "s")
	local bare = one and #targets > 0 and targets[1].bare == true and not undrawn
	local note = if extension or bare then (if one then "It resumes its session in its pane. It loads Simul's extension if its omp profile has it"
			else "Each agent resumes its session in its pane. It loads Simul's extension if its omp profile has it")
		elseif feed then "Each listed agent resumes its session and loads the new Simul feed"
		elseif one and undrawn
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

-- Brings a background agent here whose turn, question, jobs or subagents
-- stop with it (its row's arrow or a tap on it; one with none of these
-- comes at once, roster.luau `bg-here`): its
-- pane in the closed window closes, and omp resumes its session in a new tab
-- here. A restart of Tern keeps it as it is instead.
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
		local stops = Route.extra(sheet).stops
		if stops ~= nil then table.insert(body, U.text("ar-sheet-p", stops, "stops")) end
		table.insert(body, U.text("ar-sheet-p", "To keep it as it is, restart Tern instead: closed windows open again", "restart"))
	end
	return Sheets.panel(ctx, "bring", "log-in", "Bring " .. title_of(ctx.list, sheet) .. " here?",
		"It closes in " .. where .. " and resumes its session in a new tab here",
		U.div("ar-sheet-b", body, "body"),
		confirm_foot(sheet, "Bring here", false, row ~= nil))
end

local function close_sheet(ctx: C.ViewCtx, sheet: C.Sheet): any
	local members = Route.extra(sheet).members
	if members ~= nil then
		local body = {}
		for _, member in members do
			local pane = member.identity.pane
			local draft = ctx.ui.drafts[tostring(pane)]
			local row = { U.lamp(member.identity.state), U.text("ar-sheet-agent-t", member.title) }
			if (draft ~= nil and string.find(require("./reply").typed(draft), "%S") ~= nil) or require("./field").typed(ctx.ui, pane) ~= "" then
				table.insert(row, U.text("ar-faint", "Draft"))
			end
			local waiting = if draft ~= nil and draft.flights ~= nil then #draft.flights else 0
			if waiting > 0 then
				table.insert(row, U.text("ar-faint", string.format("%d waiting %s", waiting, if waiting == 1 then "message" else "messages"), "rows"))
			end
			table.insert(body, U.div("ar-sheet-agent", row, "member-" .. pane))
			if member.stops ~= nil then table.insert(body, U.text("ar-sheet-p", member.stops, "stops-" .. pane)) end
		end
		return Sheets.panel(ctx, "close", "x", "Close the crew?",
			"This stops the listed agents and deletes their drafts and waiting messages.",
			U.div("ar-sheet-b", body, "body"),
			confirm_foot(sheet, "Close " .. #members .. (if #members == 1 then " agent" else " agents"), true, true))
	end
	local row = Route.extra(sheet).background
	if row ~= nil then
		local body: { any } = { background_line(ctx, row) }
		if row.working then
			table.insert(body, U.text("ar-sheet-p", "It is working now; its turn stops with it", "working"))
		end
		local stops = Route.extra(sheet).stops
		if stops ~= nil then table.insert(body, U.text("ar-sheet-p", stops, "stops")) end
		return Sheets.panel(ctx, "close", "x", "Close " .. row.title .. "?", "This ends its program in " .. window_of(row.window) .. ".",
			U.div("ar-sheet-b", body, "body"),
			confirm_foot(sheet, "Close agent", true, true))
	end
	local agent = Model.by_pane(if ctx.list ~= nil then ctx.list.agents else nil, sheet.pane)
	local title = title_of(ctx.list, sheet)
	local body: { any } = { agent_line(ctx, agent, title) }
	local identity = Route.extra(sheet).identity
	if (agent ~= nil and agent.state == "working") or (identity ~= nil and identity.parked_working) then
		table.insert(body, U.text("ar-sheet-p", "It is working now; its turn stops with it", "working"))
	end
	local stops = Route.extra(sheet).stops
	if stops ~= nil then table.insert(body, U.text("ar-sheet-p", stops, "stops")) end
	-- A crew's lead (lib/close_undo.luau keeps its sheet): its workers stay.
	for _, crew in (if ctx.list ~= nil then ctx.list.crews else nil) or {} do
		if agent ~= nil and crew.root == agent.pane and #crew.members > 1 then
			local n = #crew.members - 1
			table.insert(body, U.text("ar-sheet-p", string.format("Its crew breaks up: %d %s open", n, if n == 1 then "worker stays" else "workers stay"), "crew"))
		end
	end
	local draft = if sheet.pane ~= nil then ctx.ui.drafts[tostring(sheet.pane)] else nil
	if draft ~= nil and string.find(require("./reply").typed(draft), "%S") ~= nil then
		table.insert(body, U.text("ar-sheet-p", string.format("Its draft (%d characters) is deleted with it", utf8.len(draft.buf.text) or #draft.buf.text), "draft"))
	end
	local answer = if sheet.pane ~= nil then require("./field").typed(ctx.ui, sheet.pane) else ""
	if answer ~= "" then
		table.insert(body, U.text("ar-sheet-p", string.format("Its answer (%d characters) is deleted with it", utf8.len(answer) or #answer), "answer"))
	end
	local rows = if draft ~= nil and draft.flights ~= nil then #draft.flights else 0
	if rows > 0 then
		table.insert(body, U.text("ar-sheet-p", string.format("%d waiting %s deleted with it", rows, if rows == 1 then "message is" else "messages are"), "rows"))
	end
	return Sheets.panel(ctx, "close", "x", "Close " .. title .. "?", "This ends its program.",
		U.div("ar-sheet-b", body, "body"),
		confirm_foot(sheet, "Close agent", true, true))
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
	elseif sheet.kind == "sessions" then
		content = Sessions.render(ctx, sheet)
	elseif sheet.kind == "rewind" then
		-- The rewind page holds the body's place (lib/rewind_page.luau `takeover`).
		return nil
	else
		return nil
	end
	-- "layer" is the region's name in the path; the col carries no key.
	local layer = "ar-sheet-layer is-" .. sheet.kind .. (if sheet.kind == "sessions" and Route.extra(sheet).detail then " is-detail" else "")
		.. Dock.under(ctx)
	return U.node("col", nil, { U.div(layer .. C.pane_class((C.desk(ctx.ui))), { content }, "scrim") })
end

return Sheets
