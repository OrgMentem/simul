--!strict
-- Focus structure decisions (brief 2b2a, 2026-11-14).
-- 1. Roster badges and the matrix read list.focus.known/looks, never files.
--    Before the first poll they show areas file modes with the neutral
--    compass fallback. The next list supplies the looks. known_present records
--    whether the usable focus file has a modes array (including an empty one).
-- 2. Columns: known modes in writer order; current mode if absent; areas file
--    modes in first-appearance order. A areas file name missing from a present
--    modes array has a dim fallback badge and a quiet alert mark. Only info
--    explains it. An absent array never implies that a name became stale.
-- 3. Without a focus file, show areas file modes. With no mode names, retain
--    area rows, no columns, one quiet state line and info. One quiet line
--    says where the Focus comes from: this Mac (lib/mac_focus.luau), a
--    written focus file (it wins), or nothing yet; then info leads with the
--    how-to (F.howto): Full Disk Access for Tern on a Mac, a script
--    elsewhere (user, 2026-11-25: Simul follows the Mac's Focus itself;
--    Hammerspoon keeps the hotkeys only). With no areas file,
--    match Areas' pending-file state, not its pending seed areas as real data.
-- 4. Named C13 exception: Apple's moon identity stays INSIDE its filled tinted
--    mode badge. Simul snooze remains a bare outline moon, never a filled badge.
--    Compare both in one sandbox shot before accepting the distinction.
-- 5. Every project card appears once, under the first matching areas file area
--    in the resolved roster view (all areas when nil). A past-only card uses its folder.
--    Each group has its own repos card AFTER its project cards, containing only
--    its repos. Unmatched cards use no area; no card means no header.
--    Keep the engaged-target rule: a retained out-of-view card needs a group
--    until its editor/sheet releases the keys; do not drop it during grouping.
-- Brief 2b2b supplies the roster's resolved view; the matrix still describes the file.
-- CSS measured before edits: 228471 loaded bytes. Reserve 12171 loaded bytes
-- for 2b2b: prototype b.css 11-65,93-120 (6204); c.css 2-45,101-125 (5340);
-- d.css 1-24 (627), stripped with tern-plugin-kit's css-strip. This conservative
-- envelope includes C's unused menu rules and B's shared settings selectors.
-- Under the 253952-byte gate, 2b2a may add at most 13310 bytes. No style removed.
--
-- Focus controls decisions (brief 2b2c).
-- Q1. Unmapped modes and direct names with no known area show everything.
-- The scope stays absent at rest; open search shows the mode (neutral Focus
-- for direct names), a muted warn mark and no count. The follow lens has the
-- same mark; all area rows are checked. Only info explains the reason.
-- Q2. On touch layouts the scope drops its name when the needs count shows.
-- The badge preserves identity without squeezing the find field. The panel
-- is a bottom sheet, calc(100% - 12px), above the foot row; no keyboard notes.
-- Its bounded list scrolls in portrait, landscape and keyboard-height panes.
-- All controls and scroll gaps keep typing through U.keep_tap/keep_scroll;
-- the final queued frame returns focus to Search.ROW. Close/reopen and text
-- after taps need phone-shell proof; physical keyboard behaviour needs iPhone.
-- Q3. Keep the 18px radius, with an opaque popup token and no backdrop blur.
-- modal-bg is absent in the roster region; pop-bg prevents card bleed.
-- Q4. Sheets and project pages keep priority. The panel owns all its keys
-- before search; closed-panel Tab applies only to search, never to a reply
-- or card. Closed-panel e is a view key only: search and every editor type it.
-- Arrow, space, Enter, Escape and Tab panel keys never reach card routing.
-- Other text closes the panel and edits search, as prototype Areas.key does.
-- ui holds only panel open/cursor/info. The roster owns the view and every
-- override transition; Choose initialization belongs in focus_view, not UI.

local U = require("./ui")
local C = require("./contracts")
local Areas = require("./areas")
local AreasEditor = require("./areas_editor")

local F = {}

-- Apple's tint names map to theme colours, not a palette. Apple's symbols
-- draw as themselves (lib/focus_symbols.luau); a symbol without an image
-- shows the neutral compass.
F.TINTS = {
	systemTealColor = "ansi6", systemCyanColor = "ansi14", systemMintColor = "ansi14",
	systemIndigoColor = "ansi4", systemBlueColor = "ansi12", systemPurpleColor = "ansi5",
	systemPinkColor = "ansi13", systemRedColor = "ansi1", systemOrangeColor = "ansi3",
	systemYellowColor = "ansi11", systemGreenColor = "ansi2", systemBrownColor = "ansi3",
	systemGrayColor = "neutral",
} :: { [string]: string }
F.GLYPH = "compass"

-- What to do while Simul has no Focus to follow, or nil once it has a
-- source (or before the first poll). The Areas menu (lib/focus_controls.luau)
-- and Settings › Focus say the same steps.
F.FDA = "In System Settings › Privacy & Security › Full Disk Access, switch on Tern."
F.SCRIPT = "a script write ~/.local/state/simul/focus.json; the guide's Shown areas and Focus page gives its format."
function F.howto(focus: C.Focus?): { string }?
	if focus == nil or focus.source ~= nil then return nil end
	if focus.blocked == "denied" then return { F.FDA, "Or have " .. F.SCRIPT } end
	return { "Have " .. F.SCRIPT }
end

export type Mode = { name: string, symbol: string?, tone: string }

function F.mode_of(name: string, focus: C.Focus?): Mode
	local look = if focus ~= nil and focus.looks ~= nil then focus.looks[name] else nil
	return {
		name = name,
		symbol = if look ~= nil then look.symbol else nil,
		tone = (if look ~= nil and look.tint ~= nil then F.TINTS[look.tint] else nil) or "neutral",
	}
end

-- Every mode badge uses this one node. Callers gate the entire surface.
-- `symbols`: the roster's blob ids by SF Symbol name (ctx.focus_symbols).
function F.badge(mode: Mode, class: string?, symbols: { [string]: string }?): any
	local blob = if mode.symbol ~= nil and symbols ~= nil then symbols[mode.symbol] else nil
	return U.el("span", {
		key = "badge", class = "ar-fbadge ar-ft-" .. mode.tone .. (if class ~= nil then " " .. class else ""),
		title = mode.name,
	}, { if blob ~= nil then U.node("image", { blob = blob }) else U.icon(F.GLYPH) })
end

export type Column = { mode: Mode, areas: { [string]: boolean }, missing: boolean, empty: boolean, current: boolean }

-- Areas file order is display order. The file's optional modes array is not
-- interchangeable with an empty array: only the latter can mark old names.
function F.columns(reg: Areas.AreasFile, focus: C.Focus?): { Column }
	local out: { Column } = {}
	local by: { [string]: Column } = {}
	local known: { [string]: boolean } = {}
	local function add(name: string)
		if by[name] ~= nil then return end
		local col = { mode = F.mode_of(name, focus), areas = {}, missing = false, empty = true, current = focus ~= nil and focus.mode == name }
		by[name] = col
		table.insert(out, col)
	end
	for _, name in if focus ~= nil then focus.known or {} else {} do
		known[name] = true
		add(name)
	end
	if focus ~= nil and focus.mode ~= nil then add(focus.mode) end
	for _, name in Areas.modes(reg) do add(name) end
	for _, area in reg.areas do
		for _, name in area.modes do
			local col = by[name]
			col.areas[area.name], col.empty = true, false
			col.missing = focus ~= nil and focus.known_present == true and known[name] ~= true
		end
	end
	return out
end

-- All state is sheet-local. A closed/reopened sheet starts without a note.
local function extra(ctx: C.ViewCtx): any
	return ctx.ui.sheet :: any
end

function F.settings_page(ctx: C.ViewCtx): { any }
	local list = ctx.raw_list or ctx.list
	local focus = if list ~= nil then list.focus else nil
	local view = AreasEditor.view(ctx)
	-- The editor's pending seeds are not areas file areas yet.
	local reg = if view.exists then view.reg else Areas.read(nil)
	local columns = F.columns(reg, focus)
	local state = AreasEditor.state(ctx.ui)
	local ex = extra(ctx)
	-- Before the first poll nothing is known, so nothing is said.
	local howto = F.howto(focus)
	local status = if not view.writable then "Read only"
		elseif not view.exists then "No file yet: your first change makes it"
		elseif #columns == 0 and howto == nil then "No Focus yet" else ""
	-- With no source the how-to leads: the callout scrolls past 320 px.
	local info: { string } = table.clone(howto or {})
	if focus ~= nil and focus.source == "file" then
		table.insert(info, "A focus file wins over the Mac's Focus. Delete ~/.local/state/simul/focus.json to follow the Mac.")
	end
	table.insert(info, "A check maps a Focus to an area. The active Focus has a tint wash. An eye means that Focus shows everything.")
	if #columns > 0 then
		table.insert(info, "A dim badge with an alert names a Focus that is gone; it may have been renamed or deleted.")
	end
	if not view.writable then table.insert(info, 'Edit the areas file yourself, or give it "owner": "tools" to let Simul change it.')
	elseif not view.exists then table.insert(info, "Add an area in Settings › Areas to create the areas file.")
	elseif #columns == 0 and howto == nil then table.insert(info, "No Focus exists yet, and no area lists one.") end
	local body: { any } = {}
	-- The follow_focus switch leads the page (user, 2026-11-25, design A of
	-- prototype/follow-focus): it is the setting these checks feed. The row
	-- is General's row (sheets.css `.ar-set`); a tap on it sends `set=`, the
	-- switch sends a change event that roster.luau reads (F.is_switch).
	local following = ctx.settings.follow_focus ~= false
	table.insert(body, U.el("div", { key = "follow", class = "ar-set ar-fmap-follow", actions = { click = "set=follow_focus" } }, {
		U.div("ar-set-b", { U.text("ar-set-l", "Follow Focus", "l"), U.text("ar-set-h", "Show only the areas mapped to your current Focus.", "h") }, "b"),
		U.div("ar-set-r", { U.div("ar-set-sw", { U.node("switch", { key = "sw", on = following, aria = "Follow Focus" }) }, "t") }, "r"),
	}))
	if status ~= "" then table.insert(body, U.text("ar-fmap-status", status, "status")) end
	if not view.writable then
		table.insert(body, U.text("ar-fmap-status", U.sentence(view.readonly or view.off or "The areas file is read only"), "readonly-reason"))
	end
	local verb = if following then "Follows" else "Reads"
	local from = if focus == nil then nil
		elseif focus.source == "mac" then verb .. " this Mac's Focus"
		elseif focus.source == "file" then verb .. " the focus file" .. (if focus.by ~= nil then " from " .. focus.by else "")
		elseif focus.blocked == "denied" then "Simul cannot read your Mac's Focus; info says how to fix it"
		else "No program reports your Focus yet; info says how to add one"
	if from ~= nil then table.insert(body, U.text("ar-fmap-status", from, "source")) end
	-- ⓘ's text hangs from it (lib/info.luau), over the matrix.
	local names: { any } = { U.div("ar-fmap-corner", {
		require("./info").mark(ctx.ui, "focus-map", "About this table", info, { align = "start" }),
	}, "corner") }
	for _, area in reg.areas do
		table.insert(names, U.text("ar-fmap-name", area.name, "d-" .. area.name))
	end
	local cols: { any } = {}
	for i, col in columns do
		local badge = if col.missing then F.mode_of(col.mode.name, nil) else col.mode
		local marks: { any } = {}
		if col.missing then table.insert(marks, U.icon("warn")) end
		if col.empty then table.insert(marks, U.icon("eye")) end
		local cells: { any } = { U.div("ar-fmap-head", {
			F.badge(badge, if col.missing then "is-missing" else nil, ctx.focus_symbols),
			U.text("ar-fmap-mode", col.mode.name, "name"),
			U.div("ar-fmap-marks", marks, "marks"),
		}, "head") }
		for _, area in reg.areas do
			local on = col.areas[area.name] == true
			local pending = ex.focus_pending == area.name .. "|" .. col.mode.name and state.saving
			local failed = ex.focus_target == area.name .. "|" .. col.mode.name and state.error ~= nil and state.error.row == 1000
			local label = (if on then "Stop " else "Start ") .. col.mode.name .. " showing " .. area.name
			table.insert(cells, U.el("button", {
				key = "d-" .. area.name,
				class = "ar-fmap-cell" .. (if on then " is-on" else "") .. (if not view.writable then " is-readonly" else "") .. (if pending then " is-pending" else "") .. (if failed then " is-failed" else ""),
				title = label,
				attrs = { ["aria-label"] = label, ["aria-pressed"] = tostring(on), ["aria-disabled"] = tostring(not view.writable or state.saving) },
				actions = if not view.writable or state.saving then nil else { click = "focus-map=" .. area.name .. "|" .. col.mode.name },
			}, { U.div("ar-fmap-check", if failed then { U.icon("x-circle") } elseif on then { U.icon("check") } else {}, "check") }))
		end
		table.insert(cols, U.div("ar-fmap-col ar-ft-" .. col.mode.tone .. (if col.current then " is-current" else "") .. (if col.missing then " is-missing" else ""), cells, "m" .. tostring(i)))
	end
	table.insert(body, U.div("ar-fmap", {
		U.div("ar-fmap-names", names, "names"),
		U.div("ar-fmap-scroll", { U.div("ar-fmap-cols", cols, "cols") }, "scroll"),
	}, "matrix"))
	if state.error ~= nil and state.error.row == 1000 then
		-- A cause is necessary feedback, not success prose (C11).
		table.insert(body, U.text("ar-fmap-error", U.sentence(state.error.why), "error"))
	end
	return { U.div("ar-focus-settings", body, "focus") }
end

-- Whether a change event's id is the follow_focus switch atop this page.
function F.is_switch(id: string): boolean
	return string.match(id, "%.focus%.follow%.r%.t%.sw$") ~= nil
end

function F.act(ctx: C.ViewCtx, act: string, value: string?): boolean
	if act ~= "focus-map" then return false end
	local sheet = ctx.ui.sheet
	if sheet == nil or sheet.kind ~= "settings" or (sheet :: any).page ~= 4 then return true end
	local ex = extra(ctx)
	local area, mode = string.match(value or "", "^([^|]+)|(.+)$")
	if area == nil or mode == nil then return true end
	local view = AreasEditor.view(ctx)
	if not view.exists or not view.writable or AreasEditor.state(ctx.ui).saving then return true end
	local list = ctx.raw_list or ctx.list
	local found = false
	for _, col in F.columns(view.reg, if list ~= nil then list.focus else nil) do
		if col.mode.name == mode then found = true; break end
	end
	if not found then return true end
	ex.focus_pending, ex.focus_target = value, value
	AreasEditor.write(ctx, 1000, function(tree: any): string?
		return Areas.toggle_mode(tree, area, mode)
	end, function()
		ex.focus_pending = nil
	end)
	return true
end

return F
