--!strict
-- A project's page (0.76.0; user, 2026-11-09: "a new per project config UI,
-- not in settings", "i want to avoid reconstructing omp's own surfaces"; CSS
-- in page.css). It holds what omp cannot show on its own, because omp shows
-- its screens inside one running session while Simul sees every project,
-- with no agent running, and from the phone:
--   checks       problems that need several sources together, with fixes
--   the start    what a new agent starts with, its parts, what changed
--   in Simul     pin to the top, the logo path, the colour
--   folders      the primary one is where the plus on the card starts omp
--   in omp       buttons that open omp's own screens in a new tab
-- Two columns on a wide window (3:2, capped), one under 900 px.
--
-- The probe (host.luau, lib/probe.luau) fills `ctx.probes` by folder; the
-- checks come from lib/checks.luau. Opening the page asks the host for a
-- probe of the project's primary folder when there is none or it is a day
-- old (kv `probe_requests`); the probe button always asks. Nothing in the
-- page writes a file: its writes are the settings maps (colors, pins,
-- primary, logos), kv `probe_requests` and `probe_actions`, and the actions
-- the window runs (a new tab with omp's screen, a file opened).
--
-- Node keys: `pg` > `head`, `scroll` > `cols` > `main` (`checks`, `start`)
-- and `side` (`look`, `folders`, `omp`).

local C = require("./contracts")
local Checks = require("./checks")
local Model = require("./model")
local TextEdit = require("./textedit")
local Probe = require("./probe")
local U = require("./ui")

local Page = {}

-- The runtime the page reads and writes kv through: `tern`, or a test's fake.
Page.api = nil :: any

-- The logo path's field (an editor, so a phone tap raises the keyboard).
Page.PATH = "main.app.body.pg.scroll.cols.side.look.logo.c.f.editor"
Page.TITLE = "main.app.body.pg.head.title.field.editor"
Page.STALE_S = 86400 -- a probe older than this is asked for again on open
Page.WAIT_S = 120 -- "probing…" shows at most this long after an ask

-- omp's own screens, in the order the page lists them.
Page.SCREENS = {
	{ cmd = "extensions", hint = "Skills, rules, MCP servers, hooks: on and off" },
	{ cmd = "context", hint = "What a session loads, item by item" },
	{ cmd = "model", hint = "Model roles, for this project or every project" },
	{ cmd = "settings", hint = "Thinking, worktrees and the rest" },
}

-- The parts of the start, in the order the probe names them: the colour of
-- the bar's segment and its label.
local PARTS: { [string]: { colour: number, label: string } } = {
	main = { colour = 1, label = "Main prompt" },
	skills = { colour = 3, label = "Skills" },
	tools = { colour = 4, label = "Tools" },
	files = { colour = 2, label = "Context files" },
	other = { colour = 7, label = "Other" },
}

-- Folders ---------------------------------------------------------------------------

-- The distinct folders a project knows, most used first: where its agents run
-- (a linked worktree counts as its main checkout), its card's folder, and the
-- folders of the Tern sessions named for it. The unordered projects folder of
-- `Page.folders`. One spelling per folder (`Probe.canon`): Tern gives a shell's
-- folder as `/private/tmp/…` and omp's as `/tmp/…` (seen 2026-11-09).
local function known(ctx: C.ViewCtx, project: Model.Project): { string }
	local seen: { [string]: boolean } = {}
	local out: { string } = {}
	local counts: { [string]: number } = {}
	local order: { string } = {}
	local function add(cwd: any)
		if type(cwd) ~= "string" or string.sub(cwd, 1, 1) ~= "/" then
			return
		end
		cwd = Probe.canon(cwd)
		if not seen[cwd] then
			seen[cwd] = true
			table.insert(out, cwd)
		end
	end
	add(project.cwd)
	for _, agent in project.agents do
		local cwd = agent.home or agent.cwd
		if cwd ~= "" then
			cwd = Probe.canon(cwd)
			if counts[cwd] == nil then
				table.insert(order, cwd)
			end
			counts[cwd] = (counts[cwd] or 0) + 1
		end
	end
	table.sort(order, function(a: string, b: string): boolean
		if counts[a] ~= counts[b] then
			return counts[a] > counts[b]
		end
		return a < b
	end)
	for _, cwd in order do
		add(cwd)
	end
	if ctx.list ~= nil then
		for _, place in ctx.list.places or {} do
			if place.name == project.name then
				add(place.cwd)
			end
		end
	end
	return out
end

-- The project's primary folder: the one its settings name while it is still
-- one of its folders, else its card's folder (nil with none).
function Page.primary(ctx: C.ViewCtx, project: Model.Project): string?
	local settings = ctx.settings
	local chosen = if settings ~= nil and settings.primary ~= nil then settings.primary[project.name] else nil
	local own = if project.cwd ~= nil then Probe.canon(project.cwd) else nil
	if chosen ~= nil and chosen ~= own and table.find(known(ctx, project), Probe.canon(chosen)) ~= nil then
		return Probe.canon(chosen)
	end
	return own
end

-- The project's folders, the primary one first.
function Page.folders(ctx: C.ViewCtx, project: Model.Project): { string }
	local out = known(ctx, project)
	local first = Page.primary(ctx, project)
	local at = if first ~= nil then table.find(out, first) else nil
	if at ~= nil and at > 1 then
		table.remove(out, at)
		table.insert(out, 1, first :: string)
	end
	return out
end

-- The project of `name` in the list now, or nil.
function Page.project(ctx: C.ViewCtx, name: string): Model.Project?
	if ctx.list == nil then
		return nil
	end
	for _, project in Model.projects(ctx.list, ctx.now) do
		if project.name == name then
			return project
		end
	end
	return nil
end

-- Parts -----------------------------------------------------------------------------

local function signed(n: number): string
	return (if n >= 0 then "+" else "−") .. Probe.k(n)
end

local function probed(now: number, at: number): string
	return "Probed " .. Model.age(now - at, true)
end

local FIX_ICONS: { [string]: string } = {
	agent = "sparkle", ["remove-worktree"] = "trash", ["open-file"] = "file", omp = "terminal", probe = "refresh",
}

local function button(key: string, label: string, act: string?, class: string?, icon: string?): any
	local kids: { any } = {}
	if icon ~= nil then
		table.insert(kids, U.icon(icon))
	end
	table.insert(kids, U.text("ar-btn-l", label))
	return U.el("button", { key = key, class = "ar-btn" .. (if class ~= nil then " " .. class else ""), actions = if act ~= nil then { click = act } else nil }, kids)
end

local function block(key: string, title: string, children: { any }, right: { any }?): any
	local head: { any } = { U.text("ar-pg-bt", title, "t") }
	if right ~= nil then
		table.insert(head, U.div("ar-pg-br", right, "r"))
	end
	local kids: { any } = { U.div("ar-pg-bh", head, "h") }
	for _, child in children do
		table.insert(kids, child)
	end
	return U.div("ar-pg-card", kids, key)
end

-- A setting: its name and one line of help, the control after it.
local function setting(key: string, label: string, hint: string?, right: { any }, act: string?): any
	return U.el("div", { class = "ar-pg-set", key = key, actions = if act ~= nil then { click = act } else nil }, {
		U.div("ar-pg-sb", { U.text("ar-pg-sn", label, "n"), if hint ~= nil then U.text("ar-pg-sh", hint, "h") else nil }, "b"),
		U.div("ar-pg-sc", right, "c"),
	})
end

-- Whether a probe is on its way: the host says so, or the page asked a moment
-- ago and no newer probe has come back.
local function probing(page: C.PageUi, probe: any, now: number): boolean
	if type(probe) == "table" and probe.busy == true then
		return true
	end
	local at = if type(probe) == "table" and type(probe.at) == "number" then probe.at else 0
	return page.asked ~= nil and at < page.asked and now - page.asked < Page.WAIT_S
end

-- Checks ----------------------------------------------------------------------------

-- A failing check: what is wrong, then its fixes beside it (under it on the
-- phone). A fix's act is `page-fix=<check>.<fix>`; the roster finds the fix in
-- the checks again, so no brief or path travels in an act. A worktree removal
-- asks for a second tap first.
local function check_row(page: C.PageUi, check: any, i: number): any
	local acts: { any } = {}
	for j, fix in check.fixes do
		local id = tostring(i) .. "." .. tostring(j)
		local confirm = fix.kind == "remove-worktree" and page.confirm == id
		table.insert(acts, button(
			"f" .. j,
			if confirm then "Remove? tap again" else fix.label,
			"page-fix=" .. id,
			if confirm then "is-danger" else nil,
			FIX_ICONS[fix.kind]
		))
	end
	return U.div("ar-pg-fix", {
		U.el("span", { class = "ar-pg-x", key = "x" }, { U.icon("x-circle") }),
		U.div("ar-pg-sb", { U.text("ar-pg-ft", check.text, "t"), if check.sub ~= nil then U.text("ar-pg-sh", check.sub, "s") else nil }, "b"),
		if #acts > 0 then U.div("ar-pg-fa", acts, "acts") else nil,
	}, "c" .. i)
end

-- Checks.of(probe, cwd) for the probe of the primary folder; `none` says why
-- there are none.
function Page.checks(probe: any, cwd: string?): { any }
	if type(probe) ~= "table" or probe.ok ~= true or cwd == nil then
		return {}
	end
	return Checks.of(probe, cwd)
end

local function checks_card(page: C.PageUi, probe: any, cwd: string?): any
	local rows: { any } = {}
	local passes = 0
	local shown: { any } = {}
	if type(probe) ~= "table" then
		table.insert(rows, U.text("ar-pg-m", "Not probed yet", "none"))
	elseif probe.ok ~= true then
		table.insert(rows, U.text("ar-pg-m", "The probe failed: " .. tostring(probe.error or "no reason given"), "none"))
	else
		local checks = Page.checks(probe, cwd)
		local failing = 0
		for i, check in checks do
			if check.ok then
				passes += 1
				table.insert(shown, U.div("ar-pg-pass", { U.icon("check"), U.text("ar-pg-ft", check.text, "t") }, "p" .. i))
			else
				failing += 1
				table.insert(rows, check_row(page, check, i))
			end
		end
		if failing == 0 then
			table.insert(rows, U.text("ar-pg-m", "Every check passes", "none"))
		end
		if page.passing then
			for _, row in shown do
				table.insert(rows, row)
			end
		end
	end
	if type(probe) == "table" and type(probe.note) == "string" and probe.note ~= "" then
		table.insert(rows, U.text("ar-pg-m", probe.note, "note"))
	end
	local right: { any }? = nil
	if passes > 0 then
		right = { button("pass", string.format("%s %d passing", if page.passing then "Hide" else "Show", passes), "page-pass") }
	end
	return block("checks", "Checks", rows, right)
end

-- The start --------------------------------------------------------------------------

local function start_card(page: C.PageUi, probe: any, now: number): any
	local rows: { any } = {}
	local busy = probing(page, probe, now)
	local ready = type(probe) == "table" and probe.ok == true and type(probe.total) == "number"
	if ready then
		local total = probe.total :: number
		local window = if type(probe.window) == "number" and probe.window > 0 then probe.window :: number else nil
		local label = "Tokens"
		if window ~= nil then
			label = string.format("Tokens · %.1f%% of %s's %s", total / window * 100, tostring(probe.model or "the model"), Probe.k(window))
		end
		table.insert(rows, U.div("ar-pg-big", { U.text("ar-pg-bv", Probe.k(total), "v"), U.text("ar-pg-bl", label, "l") }, "big"))
		if type(probe.parts) == "table" and total > 0 then
			local segs: { any } = {}
			local names: { string } = {}
			for _, part in probe.parts do
				local look = PARTS[part.id] or PARTS.other
				local weight = math.clamp(math.floor(part.tokens / total * 50 + 0.5), 1, 50)
				table.insert(segs, U.el("span", {
					key = part.id, class = "ar-pg-seg is-c" .. look.colour .. " ar-pg-g" .. weight, title = look.label .. " · " .. Probe.k(part.tokens),
				}))
				table.insert(names, look.label .. " " .. Probe.k(part.tokens))
			end
			table.insert(rows, U.div("ar-pg-comp", segs, "comp"))
			table.insert(rows, U.text("ar-pg-m", table.concat(names, " · "), "legend"))
		end
		local largest: { string } = {}
		for _, item in probe.largest or {} do
			table.insert(largest, item.name .. " " .. Probe.k(item.tokens))
		end
		if #largest > 0 then
			table.insert(rows, U.text("ar-pg-m", "Largest: " .. table.concat(largest, " · "), "largest"))
		end
	elseif type(probe) == "table" and probe.ok ~= true then
		table.insert(rows, U.text("ar-pg-m", "The last probe failed", "failed"))
	else
		table.insert(rows, U.text("ar-pg-m", "Not probed yet", "none"))
	end
	local when = if busy then "probing…" elseif type(probe) == "table" and type(probe.at) == "number" then probed(now, probe.at) else nil
	if when ~= nil then
		table.insert(rows, U.text("ar-pg-m", when, "when"))
	end
	if ready and type(probe.changes) == "table" and #probe.changes > 0 then
		table.insert(rows, U.text("ar-pg-sub", "What changed", "ch"))
		local changes: { any } = {}
		for i, change in probe.changes do
			table.insert(changes, U.div("ar-pg-chg", {
				U.text("ar-pg-cw", os.date("%b %d", change.at), "w"),
				U.text("ar-pg-ct", U.sentence(change.text), "t"),
				U.text("ar-pg-cd", signed(change.tokens), "d"),
			}, "c" .. i))
		end
		table.insert(rows, U.div("ar-pg-chgs", changes, "chgs"))
	end
	return block("start", "The start of a new agent", rows, { button("probe", "Probe", "page-probe", if busy then "is-off" else nil, "refresh") })
end

-- In Simul -------------------------------------------------------------------------------

local function look_card(ctx: C.ViewCtx, page: C.PageUi, project: Model.Project?): any
	local name = page.name
	local pinned = ctx.settings.pins ~= nil and ctx.settings.pins[name] == true
	local path = if ctx.settings.logos ~= nil then ctx.settings.logos[name] else nil
	local editing = page.edit ~= nil and page.edit.kind ~= "title"
	local buf = if editing then page.edit else { text = path or "", cursor = 0 }
	local field = U.div("ar-field ar-pref-field ar-pg-f" .. (if editing then " is-active" else ""), {
		U.text("ar-set-preview" .. (if buf.text == "" then " is-empty" else ""), if buf.text == "" then "None" else buf.text, "preview"),
		U.node("editor", {
			key = "editor", class = "ar-set-input", text = buf.text, cursor = TextEdit.cursor16(buf), anchor = TextEdit.anchor16(buf), placeholder = "The path of a png file", maxLines = 4,
		}),
	}, "f")
	local logo_right: { any } = { field }
	if editing then
		table.insert(logo_right, button("save", "Save", "page-edit-save", "is-primary"))
		table.insert(logo_right, button("cancel", "Cancel", "page-edit-cancel"))
	else
		table.insert(logo_right, button("edit", if path ~= nil then "Change" else "Set", "page-logo"))
	end
	local current = Model.color(name)
	local initial = U.initial(C.project_label(ctx.settings, name))
	local swatches: { any } = {}
	for n = 1, 8 do
		table.insert(swatches, U.el("button", {
			key = "c" .. n, class = "ar-pg-sw is-c" .. n .. (if current == n then " is-on" else ""), title = "Colour " .. n,
			actions = { click = "page-colour=" .. n },
		}, { U.text("ar-ptile", initial, "t") }))
	end
	return block("look", "In Simul", {
		setting("pin", "Pin to the top", "A pinned project's card comes first in the projects view", { U.node("switch", { key = "sw", on = pinned, aria = "Pin" }) }, "page-pin"),
		setting("logo", "Logo", "A png; none shows the letter", logo_right),
		setting("colour", "Colour", nil, { U.div("ar-pg-sws", swatches, "sws") }),
	})
end

-- Folders and omp ------------------------------------------------------------------------------

local function folders_card(folders: { string }): any
	local rows: { any } = {}
	for i, folder in folders do
		table.insert(rows, setting(
			"f" .. i, folder, if i == 1 then "The + on this project's card starts omp here" else nil,
			{ if i == 1 then U.el("span", { class = "ar-pg-chip", key = "p", text = "Primary" }) else button("p", "Make primary", "page-primary=" .. folder) }
		))
	end
	if #folders == 0 then
		table.insert(rows, U.text("ar-pg-m", "No folder known yet", "none"))
	end
	return block("folders", "Folders", rows)
end

local function omp_card(cwd: string?): any
	-- A phone-sized window only (page.css): a tap on the iPhone opens the tab
	-- on the Mac, and the iPhone shows it in its sidebar without switching
	-- (the user's iPhone, 2026-11-09; Tern cannot move the phone's view: issue
	-- 24 of tern-bug-notes.md).
	local rows: { any } = {
		U.div("ar-pg-phone", { U.icon("info"), U.text("ar-pg-phone-t", "Each opens in a new omp tab; on the phone, pick it in the sidebar", "t") }, "phone"),
	}
	for i, screen in Page.SCREENS do
		table.insert(rows, setting(
			"s" .. i, "/" .. screen.cmd, screen.hint,
			{ button("open", "Open", if cwd ~= nil then "omp-screen=" .. screen.cmd .. ":" .. cwd else nil, if cwd == nil then "is-off" else nil, "terminal") }
		))
	end
	return block("omp", "In omp", rows)
end

-- The page ----------------------------------------------------------------------------------------

local function title_controls(page: C.PageUi, label: string, alias: string?): any
	local edit = page.edit
	local active = edit ~= nil and edit.kind == "title"
	local text = if active then edit.text else alias or ""
	local field = {
		U.text("ar-set-preview ar-pg-name", if active and text ~= "" then text else label, "preview"),
	}
	if not active then table.insert(field, U.icon("pen")) end
	table.insert(field, U.node("editor", {
		key = "editor", class = "ar-set-input", aria = "Display name", title = "Edit display name",
		text = text, placeholder = page.name, maxLines = 1,
		cursor = if active then TextEdit.cursor16(edit) else 0,
		anchor = if active then TextEdit.anchor16(edit) else nil,
	}))
	local controls = {
		U.div("ar-field ar-pref-field ar-pg-f ar-pg-title-field" .. (if active then " is-active" else ""), field, "field"),
	}
	if active then
		table.insert(controls, U.ibutton("save", "check", "Save display name", "page-edit-save", "ar-pg-title-save"))
		table.insert(controls, U.ibutton("cancel", "x", "Cancel edit", "page-edit-cancel"))
	elseif alias ~= nil then
		table.insert(controls, U.ibutton("reset", "revert", "Use folder name", "page-title-reset"))
	end
	return U.div("ar-pg-title", controls, "title")
end

function Page.render(ctx: C.ViewCtx): any?
	local page = ctx.ui.page
	if page == nil then
		return nil
	end
	local project = Page.project(ctx, page.name)
	if project == nil and ctx.focus_view ~= nil and ctx.focus_view.areas ~= nil then return nil end
	local folders = if project ~= nil then Page.folders(ctx, project) else {}
	local cwd = folders[1]
	local probe: any = if cwd ~= nil and ctx.probes ~= nil then ctx.probes[cwd] else nil
	local name = page.name
	local label = C.project_label(ctx.settings, name)
	local head = U.div("ar-pg-head", {
		U.ibutton("back", "arrow-left", "Back to the projects", "page-close", "ar-pg-back"),
		U.el("span", { class = "ar-pg-mark is-c" .. Model.color(name), key = "mark", title = cwd }, { U.tile(name, ctx.logos, label) }),
		title_controls(page, label, if ctx.settings.display_names ~= nil then ctx.settings.display_names[name] else nil),
		U.div("ar-pg-fill", nil, "fill"),
		if cwd ~= nil then U.ibutton("new", "plus", "New agent in " .. label, "new-here=" .. cwd, "ar-pg-back") else nil,
	}, "head")
	local body = U.div("ar-pg-cols", {
		U.div("ar-pg-main", { checks_card(page, probe, cwd), start_card(page, probe, ctx.now) }, "main"),
		U.div("ar-pg-side", { look_card(ctx, page, project), folders_card(folders), omp_card(cwd) }, "side"),
	}, "cols")
	return U.div("ar-pg", { head, U.div("ar-pg-scroll", { body }, "scroll") }, "pg")
end

-- Acts --------------------------------------------------------------------------------------------

-- What the roster hands in (roster.luau is at Luau's local limit):
--   ctx() the view context · commit(name, value) saves a settings map ·
--   action(act, payload) asks the window · open_new(cwd, brief) the new-agent
--   form at step 2 · focus(path) the editor to type in · notice(text)
export type Hooks = {
	ctx: () -> C.ViewCtx,
	commit: (name: string, value: any) -> (),
	action: (act: string, payload: { [string]: any }) -> (),
	open_new: (cwd: string, brief: string?) -> (),
	focus: (path: string?) -> (),
	notice: (text: string) -> (),
}

-- Writes a kv map the host reads (several windows' blocks write it, so through
-- Kv.shared): `put` gets the map now and returns the one to write.
local function append(key: string, put: (current: any) -> any)
	local api = Page.api or tern
	local ok, current = pcall(api.kv.get, key)
	local next_value = put(if ok then current else nil)
	local written, err = pcall(require("./kv").shared, api, key, next_value)
	if not written then
		api.log.warn("simul page: cannot write " .. key, tostring(err))
	end
end

-- Asks the host to probe `cwd`.
function Page.request(roster: any, cwd: string)
	append("probe_requests", function(current: any): any
		local out: { [string]: number } = {}
		if type(current) == "table" then
			for folder, at in current do
				if type(folder) == "string" and type(at) == "number" then
					out[folder] = at
				end
			end
		end
		out[cwd] = os.time()
		return out
	end)
	local page = roster.ui.page
	if page ~= nil then
		page.asked = os.time()
	end
end

-- Reads the host's probes while the page is open; true when the probe of the
-- page's folder changed (the page draws again).
function Page.poll(roster: any): boolean
	local page = roster.ui.page
	if page == nil then
		return false
	end
	local ok, raw = pcall((Page.api or tern).kv.get, "probes_v1")
	local map: any = if ok and type(raw) == "table" and raw.schema == 1 and type(raw.projects) == "table" then raw.projects else nil
	local parts: { string } = {}
	if map ~= nil then
		local cwds: { string } = {}
		for cwd in map do
			table.insert(cwds, cwd)
		end
		table.sort(cwds)
		for _, cwd in cwds do
			local probe = map[cwd]
			if type(probe) == "table" then
				table.insert(parts, string.format("%s:%s:%s:%s:%s", cwd, tostring(probe.at), tostring(probe.busy), tostring(probe.note), tostring(probe.ok)))
			end
		end
	end
	local sig = table.concat(parts, "|")
	roster.probes = map
	if sig == roster.probes_sig then
		return false
	end
	roster.probes_sig = sig
	return true
end

-- Opens the page of project `name`; asks for a probe when the folder has none
-- or a day-old one.
function Page.open(roster: any, name: string, hooks: Hooks)
	if name == "" then
		return
	end
	roster.ui.page = { name = name } :: C.PageUi
	roster.probes_sig = nil
	Page.poll(roster)
	local ctx = hooks.ctx()
	local project = Page.project(ctx, name)
	local cwd = if project ~= nil then Page.primary(ctx, project) else nil
	if cwd == nil then
		return
	end
	local probe: any = if roster.probes ~= nil then roster.probes[cwd] else nil
	if type(probe) ~= "table" or type(probe.at) ~= "number" or os.time() - probe.at > Page.STALE_S then
		Page.request(roster, cwd)
	end
end

local function map_with(current: any, name: string, value: any): { [string]: any }
	local out: { [string]: any } = {}
	for k, v in (current or {}) :: { [string]: any } do
		out[k] = v
	end
	out[name] = value
	return out
end

-- The page's acts. True when `act` was one of them.
function Page.act(roster: any, act: string, value: string?, hooks: Hooks): boolean
	local ui = roster.ui
	if act == "page-open" then
		Page.open(roster, value or "", hooks)
		return true
	elseif string.sub(act, 1, 5) ~= "page-" then
		return false
	end
	local page: C.PageUi? = ui.page
	if page == nil then
		return true
	end
	if act ~= "page-fix" then
		page.confirm = nil
	end
	local ctx = hooks.ctx()
	local project = Page.project(ctx, page.name)
	local cwd = if project ~= nil then Page.primary(ctx, project) else nil
	local settings = ctx.settings
	if act == "page-close" then
		ui.page = nil
		if page.edit ~= nil then
			hooks.focus(nil)
		end
	elseif act == "page-pass" then
		page.passing = not page.passing
	elseif act == "page-probe" then
		if cwd ~= nil then
			Page.request(roster, cwd)
		end
	elseif act == "page-pin" then
		-- A tap on the row flips the pin; the switch's `change` event names the
		-- state it drew (`true` or `false`), taken only when it differs.
		local was = settings.pins ~= nil and settings.pins[page.name] == true
		if value == nil or (value == "true") ~= was then
			hooks.commit("pins", map_with(settings.pins, page.name, if was then nil else true))
		end
	elseif act == "page-colour" then
		local n = tonumber(value)
		if n ~= nil and n >= 1 and n <= 8 then
			hooks.commit("colors", map_with(settings.colors, page.name, math.floor(n)))
		end
	elseif act == "page-primary" then
		if project ~= nil and value ~= nil and table.find(Page.folders(ctx, project), value) ~= nil then
			hooks.commit("primary", map_with(settings.primary, page.name, value))
		end
	elseif act == "page-logo" or act == "page-title" then
		local title = act == "page-title"
		if page.edit ~= nil then
			local editing_title = page.edit.kind == "title"
			if title ~= editing_title then
				hooks.notice(if editing_title then "Save or cancel the display name first." else "Save or cancel the logo path first.")
			end
			hooks.focus(if editing_title then Page.TITLE else Page.PATH)
			return true
		end
		local map = if title then settings.display_names else settings.logos
		local text = if map ~= nil then map[page.name] or "" else ""
		page.edit = { kind = if title then "title" else "logo", text = text, cursor = utf8.len(text) or 0 }
		hooks.focus(if title then Page.TITLE else Page.PATH)
	elseif act == "page-title-reset" then
		if settings.display_names ~= nil and settings.display_names[page.name] ~= nil then
			hooks.commit("display_names", map_with(settings.display_names, page.name, nil))
		end
	elseif act == "page-edit-save" and page.edit ~= nil then
		local edit = page.edit
		local title = edit.kind == "title"
		local map = if title then settings.display_names else settings.logos
		local text = string.match(edit.text, "^%s*(.-)%s*$") or ""
		if title and text ~= "" then
			local label = C.display_name(edit.text)
			if label == nil then
				hooks.notice("Use one line of up to " .. C.LIMIT.display_name .. " characters")
				hooks.focus(Page.TITLE)
				return true
			end
			text = label
		end
		local next_value = if text == "" or (title and text == page.name) then nil else text
		if title and next_value ~= nil and map ~= nil and map[page.name] == nil then
			local count = 0
			for _ in map do count += 1 end
			if count >= C.LIMIT.marks then
				hooks.notice("Remove another display name first. The limit is " .. C.LIMIT.marks .. " names.")
				hooks.focus(Page.TITLE)
				return true
			end
		end
		page.edit = nil
		hooks.focus(nil)
		if (if map ~= nil then map[page.name] else nil) ~= next_value then
			hooks.commit(if title then "display_names" else "logos", map_with(map, page.name, next_value))
		end
	elseif act == "page-edit-cancel" then
		page.edit = nil
		hooks.focus(nil)
	elseif act == "page-fix" then
		local i, j = string.match(value or "", "^(%d+)%.(%d+)$")
		local probe: any = if cwd ~= nil and roster.probes ~= nil then roster.probes[cwd] else nil
		local check = Page.checks(probe, cwd)[tonumber(i) or 0]
		local fix = if check ~= nil then check.fixes[tonumber(j) or 0] else nil
		if fix == nil or cwd == nil then
			return true
		end
		if fix.kind == "agent" then
			hooks.open_new(cwd, fix.brief)
		elseif fix.kind == "remove-worktree" then
			if page.confirm ~= value then
				page.confirm = value
			else
				page.confirm = nil
				append("probe_actions", function(current: any): any
					local out: { any } = {}
					for _, entry in if type(current) == "table" then current else {} do
						table.insert(out, entry)
					end
					table.insert(out, { cwd = cwd, op = "remove-worktree", path = fix.path, at = os.time() })
					return out
				end)
				page.asked = os.time()
			end
		elseif fix.kind == "open-file" then
			hooks.action("open-file", { path = fix.path })
		elseif fix.kind == "omp" then
			hooks.action("omp-screen", { cwd = cwd, screen = fix.screen })
		elseif fix.kind == "probe" then
			Page.request(roster, cwd)
		end
	elseif act == "page-new" then
		if cwd ~= nil then
			hooks.open_new(cwd, nil)
		end
	end
	return true
end

return Page
