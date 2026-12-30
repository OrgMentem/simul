--!strict
-- A project's page (0.76.0; user, 2026-11-09: "a new per project config UI,
-- not in settings", "i want to avoid reconstructing omp's own surfaces"; CSS
-- in page.css). It holds what omp cannot show on its own, because omp shows
-- its screens inside one running session while Simul sees every project,
-- with no agent running, and from the phone:
--   checks       problems that need several sources together, with fixes
--   the start    what a new agent starts with, its parts, what changed
--   in Simul     pin to the top; the header (at the foot) edits the name and mark
--   folders      the primary one is where the plus on the card starts omp
--   kit          extra bundles for new agents in the primary folder
--   in omp       buttons that open omp's own screens in a card over Simul
-- Two columns on a wide window (3:2, capped), one under 900 px.
--
-- The probe (host.luau, lib/probe.luau) fills `ctx.probes` by folder; the
-- checks come from lib/checks.luau. Opening the page asks the host for a
-- probe of the project's primary folder when there is none or it is a day
-- old; the probe button always asks. Nothing in the page writes a file.
-- The page also changes project settings, requests worktree removals through
-- `probe_actions` and asks the window to open an omp screen or a file.
--
-- Node keys: `pg` > `head`, `scroll` > `cols` > `main` (`checks`, `start`)
-- and `side` (`look`, `folders`, `kit`, `commands`, `omp`).

local C = require("./contracts")
local Checks = require("./checks")
local Model = require("./model")
local Appearance = require("./page_appearance")
local Probe = require("./probe")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Page = {}

-- The runtime the page reads and writes kv through: `tern`, or a test's fake.
Page.api = nil :: any
Page.wake_probes = nil :: (() -> ())?

-- Both tap targets are native fields with the same key paths before and during typing.
Page.PATH = Appearance.PATH
Page.TITLE = Appearance.TITLE
Page.STALE_S = 86400 -- a probe older than this is asked for again
Page.RETRY_S = 600 -- a failed probe older than this is asked for again
Page.WAIT_S = 120 -- how long the page waits for a probe after an ask

-- Whether the folder of `probe` needs a new probe: none yet, a failed one
-- older than RETRY_S, or any one older than STALE_S. Nothing asks by hand
-- (user, 2026-12-15): the page and the Health and Context layers ask when due.
function Page.due(probe: any, now: number): boolean
	if type(probe) ~= "table" then
		return true
	elseif probe.busy == true then
		return false
	elseif type(probe.at) ~= "number" then
		return true
	end
	local age = now - probe.at
	return age > Page.STALE_S or (probe.ok ~= true and age > Page.RETRY_S)
end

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
	for _, project in Model.projects(ctx.list, ctx.now, ctx.repo_projects) do
		if project.name == name then
			return project
		end
	end
	return nil
end

-- The project whose card stands for folder `cwd` (a layer's facts are by
-- folder), or nil.
function Page.name_of(ctx: C.ViewCtx, cwd: string): string?
	if ctx.list == nil then
		return nil
	end
	for _, project in Model.projects(ctx.list, ctx.now, ctx.repo_projects) do
		if project.name ~= "" and project.cwd == cwd then
			return project.name
		end
	end
	return nil
end

local function open_project(ctx: C.ViewCtx, page: C.PageUi, move: any): Model.Project?
	local to: string? = move.destination(page)
	if to and ctx.list then
		for _, project in Model.projects(ctx.list, ctx.now, ctx.repo_projects) do
			local root = move.project_root(nil, project, project.cwd)
			if root and Probe.canon(root) == to then
				page.name = project.name
				return project
			end
		end
	end
	return Page.project(ctx, page.name)
end

local function knows_move_folder(ctx: C.ViewCtx, project: Model.Project, page: C.PageUi?, move: any, reg: any, target: string): boolean
	for _, folder in known(ctx, project) do
		local root = move.project_root(reg, project, folder)
		if page then root = move.page_path(page, root) end
		if root and Probe.canon(root) == target then return true end
		local offer = move.eligible(reg, root)
		if offer and offer.from == target then return true end
	end
	return false
end

-- Parts -----------------------------------------------------------------------------

local function signed(n: number): string
	return (if n >= 0 then "+" else "−") .. Probe.k(n)
end

local function checked(now: number, at: number): string
	return "Checked " .. Model.age(now - at, true)
end

local FIX_ICONS: { [string]: string } = {
	agent = "sparkle", ["remove-worktree"] = "trash", ["open-file"] = "file", omp = "terminal", settings = "sliders",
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
	return page.asked_cwd == page.cwd and page.asked ~= nil and at < page.asked and now - page.asked < Page.WAIT_S
end

-- Checks ----------------------------------------------------------------------------

-- A failing check: what is wrong, then its fixes beside it (under it on the
-- phone). A fix's act is `page-fix=<check>.<fix>`; the roster finds the fix in
-- the checks again, so no brief travels in an act. A worktree removal's act
-- also carries the path its button shows (`page-fix=<check>.<fix>:<path>`): a
-- tap on a button that the page has not drawn again since a probe moved
-- another leftover into its place must not act on that one. The removal asks
-- for a second tap first, on the same folder: the ask is bound to the
-- project's folder and the leftover's path (`page.confirm`), not to the fix's
-- place in the list, and the button names the leftover. While it asks, the
-- row says which work the removal deletes (`fix.warn`).
local function check_row(page: C.PageUi, check: any, i: number, cwd: string?, copy_stamp: number?): any
	local acts: { any } = {}
	local warn: string? = nil
	for j, fix in check.fixes do
		if fix.kind == "copy-release" then
			table.insert(acts, U.div("ar-mv-clipboard", {
				U.ibutton("f" .. j, "copy", fix.label, fix.action),
				if copy_stamp then U.copied_mark(copy_stamp) else nil,
			}, "copy"))
			continue
		end
		local id = tostring(i) .. "." .. tostring(j)
		local confirm = fix.kind == "remove-worktree" and page.confirm ~= nil and page.confirm.cwd == cwd and page.confirm.path == fix.path and page.confirm.stamp == fix.stamp
		if confirm and type(fix.warn) == "string" then
			warn = fix.warn
		end
		table.insert(acts, button(
			"f" .. j,
			if confirm then fix.label .. "? tap again" else fix.label,
			if check.move then fix.action else "page-fix=" .. id .. (if fix.kind == "remove-worktree" then ":" .. tostring(fix.path) else ""),
			if confirm then "is-danger" elseif check.move and not fix.action then "is-off" else nil,
			FIX_ICONS[fix.kind]
		))
	end
	return U.div("ar-pg-fix" .. (if check.move then " ar-mv-check" else ""), {
		U.el("span", { class = "ar-pg-x", key = "x" }, { U.icon(check.icon or "x-circle") }),
		U.div("ar-pg-sb", {
			U.text("ar-pg-ft", check.text, "t"),
			if warn ~= nil then U.text("ar-pg-sh", warn, "s") elseif check.sub ~= nil then U.text("ar-pg-sh", check.sub, "s") else nil,
			if check.command then U.text("ar-pg-sh ar-mv-command", check.command, "command") else nil,
		}, "b"),
		if #acts > 0 then U.div("ar-pg-fa", acts, "acts") else nil,
	}, if check.move then "mv-" .. check.id else "c" .. i)
end

-- Checks.of(probe, cwd, budget) for the probe of the primary folder; `none`
-- says why there are none. `budget`: Contracts.budget of the settings.
function Page.checks(probe: any, cwd: string?, budget: number?): { any }
	if type(probe) ~= "table" or probe.ok ~= true or cwd == nil then
		return {}
	end
	return Checks.of(probe, cwd, budget)
end

local function checks_card(page: C.PageUi, probe: any, cwd: string?, budget: number?, moves: { any }, move_info: any, copies: { [string]: number }?): any
	local rows: { any } = {}
	local passes = 0
	local shown: { any } = {}
	for _, check in moves do
		check.move = true
		if check.ok then
			passes += 1
			table.insert(shown, U.div("ar-pg-pass", { U.icon("check"), U.text("ar-pg-ft", check.text, "t") }, "move-pass"))
		else
			table.insert(rows, check_row(page, check, 0, cwd, if copies then copies[check.id] else nil))
		end
	end
	if type(probe) ~= "table" then
		if #rows == 0 then table.insert(rows, U.text("ar-pg-m", "Not checked yet", "none")) end
	elseif probe.ok ~= true then
		table.insert(rows, U.text("ar-pg-m", "Check failed: " .. tostring(probe.error or "no reason given"), "none"))
	else
		for i, check in Page.checks(probe, cwd, budget) do
			if check.ok then
				passes += 1
				table.insert(shown, U.div("ar-pg-pass", { U.icon("check"), U.text("ar-pg-ft", check.text, "t") }, "p" .. i))
			else
				table.insert(rows, check_row(page, check, i, cwd))
			end
		end
		if #rows == 0 then table.insert(rows, U.text("ar-pg-m", "Every check passes", "none")) end
	end
	if page.passing then
		for _, row in shown do table.insert(rows, row) end
	end
	if type(probe) == "table" and type(probe.note) == "string" and probe.note ~= "" then
		table.insert(rows, U.text("ar-pg-m", probe.note, "note")) -- c11-ok: a removal refusal or consequence.
	end
	local right: { any }? = nil
	if passes > 0 then
		right = { button("pass", string.format("%s %d passing", if page.passing then "Hide" else "Show", passes), "page-pass") }
	end
	if move_info then
		right = right or {}
		table.insert(right, move_info)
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
					key = part.id, class = "ar-pg-seg is-c" .. look.colour .. " ar-pg-g" .. C.digits(weight), title = look.label .. " · " .. Probe.k(part.tokens),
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
		table.insert(rows, U.text("ar-pg-m", "The last check failed", "failed"))
	else
		table.insert(rows, U.text("ar-pg-m", "Not checked yet", "none"))
	end
	if not busy and type(probe) == "table" and type(probe.at) == "number" then
		table.insert(rows, U.text("ar-pg-m", checked(now, probe.at), "when"))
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
	return block("start", "The start of a new agent", rows, if busy then { U.wait_glyph("refresh", "Checking this folder", "g", true) } else nil)
end

-- In Simul -------------------------------------------------------------------------------

local function look_card(ctx: C.ViewCtx, page: C.PageUi): any
	local name = page.name
	local pinned = ctx.settings.pins ~= nil and ctx.settings.pins[name] == true
	return block("look", "In Simul", {
		setting("pin", "Pin to the top", "A pinned project's card comes first in Arena's Projects page", { U.node("switch", { key = "sw", on = pinned, aria = "Pin" }) }, "page-pin"),
	})
end

-- Folders and omp ------------------------------------------------------------------------------

local function folders_card(folders: { string }): any
	local rows: { any } = {}
	for i, folder in folders do
		table.insert(rows, setting(
			"f" .. i, folder, if i == 1 then "New agents from this card open here" else nil,
			{ if i == 1 then U.el("span", { class = "ar-pg-chip", key = "p", text = "Primary" }) else button("p", "Make primary", "page-primary=" .. folder) }
		))
	end
	if #folders == 0 then
		table.insert(rows, U.text("ar-pg-m", "No folder known yet", "none"))
	end
	return block("folders", "Folders", rows)
end

-- Only the policy decides which rows exist. Use the last Kit inventory for
-- counts, once per page; opening a project never starts a Kit scan.
local function kit_counts(ui: C.Ui): { [string]: string }
	local data = require("./kit_state").snapshot(ui, Page.api or tern)
	local counts: { [string]: string } = {}
	if not data then return counts end
	local groups: { [string]: { [string]: number } } = {}
	for _, item in data.items do
		if not item.bundle then continue end
		local path = Probe.canon(item.bundle)
		local group = groups[path] or {}
		local kind = if item.kind == "skill" or item.kind == "mcp" then item.kind else "other"
		group[kind] = (group[kind] or 0) + 1
		groups[path] = group
	end
	for path, group in groups do
		local parts = {}
		if group.skill then table.insert(parts, U.plural(group.skill, "skill", "skills")) end
		if group.mcp then table.insert(parts, U.plural(group.mcp, "MCP server", "MCP servers")) end
		if group.other then table.insert(parts, U.plural(group.other, "other item", "other items")) end
		counts[path] = table.concat(parts, " · ")
	end
	return counts
end

local function kit_card(ctx: C.ViewCtx, page: C.PageUi, view: any, cwd: string): any
	local rows, seen = {}, {}
	local why = require("./spheres_mode").reason(view)
	local folder = Probe.canon(cwd)
	for _, entry in view.reg.projects do
		-- Never offer to detach an assignment from a parent or a sphere.
		if not entry.bundles or Probe.canon(entry.folder) ~= folder then continue end
		for _, path in entry.bundles do
			local key = Probe.canon(path)
			if seen[key] then continue end
			seen[key] = true
			local label = string.match(path, "/([^/]+)/%.agents$") or string.match(path, "([^/]+)$") or path
			local counts = page.kit_counts or kit_counts(ctx.ui)
			page.kit_counts = counts
			local short = require("./spheres").short(path, view.reg.home)
			local controls = {}
			if not why then
				table.insert(controls, U.button("detach", "Stop using", "page-kit-detach=" .. cwd .. ":" .. path,
					{ class = "ar-pg-detach", title = "Stop using " .. short .. " in this folder" }))
			end
			table.insert(rows, setting("bundle" .. (#rows + 1), label, counts[key] or short, controls))
		end
	end
	table.insert(rows, U.text("ar-pg-m", why or "For new agents in this folder", "scope"))
	return block("kit", "Kit", rows, if why then nil else {
		button("attach", "Use bundle…", "page-kit-attach=" .. cwd, "ar-pg-attach", "plus"),
	})
end

local function omp_card(cwd: string?): any
	local rows: { any } = {}
	for i, screen in Page.SCREENS do
		table.insert(rows, setting(
			"s" .. i, "/" .. screen.cmd, screen.hint,
			{ button("open", "Open", if cwd ~= nil then "omp-screen=" .. screen.cmd .. ":" .. cwd else nil, if cwd == nil then "is-off" else nil, "terminal") }
		))
	end
	return block("omp", "In omp", rows)
end

-- The page ----------------------------------------------------------------------------------------

function Page.render(ctx: C.ViewCtx): any?
	local page = ctx.ui.page
	if page == nil then
		return nil
	end
	-- Only a drawn page asks for its folder again (Page.poll).
	page.cwd = nil
	-- The host imports Page for probe checks, not its roster views.
	local Move = require("./v_move")
	local project = open_project(ctx, page, Move)
	if project == nil and ctx.focus_view ~= nil and ctx.focus_view.spheres ~= nil then return nil end
	local view = if project then require("./spheres_editor").view(ctx) else nil
	local reg = if view then view.reg else nil
	local folders = if project ~= nil then Page.folders(ctx, project) else {}
	local move_root = if project then Move.project_root(reg, project, project.cwd or folders[1]) else nil
	if move_root then Move.bind(page, move_root) end
	for i, folder in folders do folders[i] = Move.page_path(page, folder) end
	local cwd = Move.target(page) or folders[1]
	page.cwd = cwd
	local probe: any = if cwd ~= nil and ctx.probes ~= nil then ctx.probes[cwd] else nil
	local side = { look_card(ctx, page), folders_card(folders) }
	if cwd and view and (view.reg.present or view.writable) then
		table.insert(side, kit_card(ctx, page, view, cwd))
	end
	-- The Run layer's commands of the card's own folder, where its Run row
	-- reads them (lib/run_layer.luau), else the primary one.
	local run_cwd = if project ~= nil and project.cwd ~= nil then Move.page_path(page, Probe.canon(project.cwd)) else cwd
	if run_cwd ~= nil then
		table.insert(side, require("./run_layer").page_card(run_cwd, { block = block, setting = setting, button = button,
			folders = folders, window = if ctx.list ~= nil then ctx.list.window else nil, now = ctx.now }))
	end
	table.insert(side, omp_card(cwd))
	local moves, move_info = Move.checks(reg, Move.target(page) or Move.page_path(page, move_root), project, ctx.ui)
	local body = U.div("ar-pg-cols", {
		U.div("ar-pg-main", { checks_card(page, probe, cwd, C.budget(ctx.settings), moves, move_info, ctx.copied), start_card(page, probe, ctx.now) }, "main"),
		U.div("ar-pg-side", side, "side"),
	}, "cols")
	-- A tap outside the open palette cancels the edit (lib/pop.luau `outside`).
	return U.div("ar-pg", { U.div("ar-pg-scroll", { body }, "scroll"), Appearance.head(ctx, page, cwd) }, "pg")
end

-- Acts --------------------------------------------------------------------------------------------

-- What the roster hands in (roster.luau is at Luau's local limit):
--   ctx() the view context · commit(name, value) queues one settings change ·
--   logo_image(path) resolves the image for Save · look(folder) starts the search for logo images there ·
--   find_logo(name) looks again for the logo that Auto shows ·
--   action(act, payload) asks the window ·
--   open_new(cwd, brief) opens step 2 · focus(path) selects an editor · notice(text) ·
--   reveal(path) scrolls a node of the page into view, at the top
export type Hooks = {
	ctx: () -> C.ViewCtx,
	commit: (name: string, value: any) -> boolean?,
	logo_image: (path: string) -> string?,
	look: (folder: string) -> any, -- lib/logo_files.luau Search
	find_logo: (name: string) -> (), -- lib/auto_logos.luau
	action: (act: string, payload: { [string]: any }) -> (),
	open_new: (cwd: string, brief: string?) -> (),
	focus: (path: string?) -> (),
	notice: (text: string) -> (),
	-- Opens a Settings tab by name (a "settings" fix, lib/checks.luau).
	settings: (tab: string) -> (),
	reveal: (path: string) -> (),
}

-- Writes a kv map the host reads (several windows' blocks write it, so through
-- Kv.shared): `put` gets the map now and returns the one to write.
local function append(key: string, put: (current: any) -> any)
	local api = Page.api or tern
	local written, err = require("./kv").change(api, key, put)
	if not written then
		api.log.warn("simul page: cannot write " .. key, tostring(err))
	end
end

-- The page and the Health and Context layers run in the host VM. Record the
-- batch before waking it so the next host can still take it after a reload.
function Page.ask(cwds: { string })
	if #cwds == 0 then
		return
	end
	append("probe_requests", function(current: any): any
		local out: { [string]: number } = {}
		if type(current) == "table" then
			for folder, at in current do
				if type(folder) == "string" and type(at) == "number" then
					out[folder] = at
				end
			end
		end
		for _, cwd in cwds do
			out[cwd] = os.time()
		end
		return out
	end)
	if Page.wake_probes then Page.wake_probes() end
end

-- Asks the host to probe `cwd` for the open page.
function Page.request(roster: any, cwd: string)
	Page.ask({ cwd })
	local page = roster.ui.page
	if page ~= nil then
		page.asked, page.asked_cwd = os.time(), cwd
	end
end

-- Whether the probe of `cwd` in `probes` offers to remove the leftover at `path`.
-- What the first tap showed must be the same too (`stamp`, Probe.shown).
local function offers_removal(probes: any, cwd: string, path: string, stamp: string?): boolean
	local probe: any = if type(probes) == "table" then probes[cwd] else nil
	for _, check in Page.checks(probe, cwd) do
		for _, fix in check.fixes do
			if fix.kind == "remove-worktree" and fix.path == path and fix.stamp == stamp then
				return true
			end
		end
	end
	return false
end

-- Reads the host's probes (the roster calls it while a page is open or the
-- Health or Context layer is on), and asks again for the open page's folder
-- when it is due; true when a probe changed, or an ask for a removal was
-- dropped (the view draws again).
function Page.poll(roster: any): boolean
	local ok, raw = pcall(require("./packed").cached, Page.api or tern, "probes_v1")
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
				-- The leftovers too: a probe that changes them with the same
				-- time and note still draws the buttons again.
				local leftovers: { string } = {}
				for _, orphan in if type(probe.orphans) == "table" then probe.orphans else {} do
					table.insert(leftovers, if type(orphan) == "table" then tostring(orphan.path) .. "@" .. tostring(Probe.shown(orphan)) else "")
				end
				table.insert(parts, string.format("%s:%s:%s:%s:%s:%s", cwd, tostring(probe.at), tostring(probe.busy), tostring(probe.note), tostring(probe.ok), table.concat(leftovers, ",")))
			end
		end
	end
	local sig = table.concat(parts, "|")
	roster.probes = map
	-- The display signature omits probe details the layer can use for stops.
	-- Give each acquired snapshot a new version for that cache.
	roster.probes_rev = (roster.probes_rev or 0) + 1
	-- A new ask draws the page again: its wait mark shows at once.
	local redraw = false
	local page = roster.ui.page
	if page ~= nil and page.cwd ~= nil then
		local now = os.time()
		if Page.due(if map ~= nil then map[page.cwd] else nil, now)
			and (page.asked == nil or page.asked_cwd ~= page.cwd or now - page.asked > Page.WAIT_S) then
			Page.request(roster, page.cwd)
			redraw = true
		end
	end
	-- A removal's ask holds only while the probe still offers that leftover: a
	-- later probe that lists the path again is a leftover to ask about anew,
	-- not the one the first tap was for.
	local armed = if page ~= nil then page.confirm else nil
	if armed ~= nil and not offers_removal(map, armed.cwd, armed.path, armed.stamp) then
		page.confirm = nil
		redraw = true
	end
	if sig == roster.probes_sig then
		return redraw
	end
	roster.probes_sig = sig
	return true
end

-- Opens the page of project `name`; asks for a probe when it is due (Page.due).
function Page.open(roster: any, name: string, hooks: Hooks, target: string?)
	if name == "" then
		return
	end
	roster.ui.page = { name = name } :: C.PageUi
	roster.probes_sig = nil
	Page.poll(roster)
	local ctx = hooks.ctx()
	local project = Page.project(ctx, name)
	local cwd = target or (if project ~= nil then Page.primary(ctx, project) else nil)
	if cwd == nil then
		return
	end
	if Page.due(if roster.probes ~= nil then roster.probes[cwd] else nil, os.time()) then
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

-- The page's sections a layer can open it at (`page-at=<section>:<folder>`:
-- Health's row the checks, Context's the start, a table row's menu its top;
-- lib/health_layers.luau, lib/v_layer_shapes.luau).
local SECTIONS: { [string]: boolean } = { checks = true, start = true, top = true }

-- The page's acts. True when `act` was one of them. `page-runs=<name>` opens
-- it at its Commands card, whose first lines are the runs that go
-- (lib/run_layer.luau, a small pane's "All runs…").
function Page.act(roster: any, act: string, value: string?, hooks: Hooks): boolean
	local ui = roster.ui
	if act == "page-open" or act == "page-runs" or act == "page-at" or act == "page-move-at" then
		local name, section = value or "", nil
		local target: string? = nil
		if act == "page-move-at" then
			-- The bulb names a project and one of its folders. Use its
			-- byte-length so a colon in either name stays unambiguous.
			local size, rest = string.match(value or "", "^(%d+):(.*)$")
			local n = tonumber(size)
			if not n or not rest or n < 1 or n >= #rest then return true end
			name, target, section = string.sub(rest, 1, n), Probe.canon(string.sub(rest, n + 1)), "checks"
			local ctx = hooks.ctx()
			local project = Page.project(ctx, name)
			local reg = if project then require("./spheres_editor").view(ctx).reg else nil
			if not project or not knows_move_folder(ctx, project, nil, require("./v_move"), reg, target :: string) then return true end
		elseif act == "page-at" then
			local at, cwd = string.match(value or "", "^(%a+):(/.*)$")
			if at == nil or not SECTIONS[at] then return true end
			name, section = Page.name_of(hooks.ctx(), cwd :: string) or "", at
			if name == "" then return true end
		end
		Appearance.flush(ui.page, hooks.ctx().settings, hooks)
		Page.open(roster, name, hooks, target)
		if target and ui.page then require("./v_move").bind(ui.page, target, true) end
		if section ~= nil and section ~= "top" and ui.page ~= nil then
			hooks.reveal("main.app.body.pg.scroll.cols.main." .. section)
		elseif act == "page-runs" and ui.page ~= nil then
			hooks.reveal("main.app.body.pg.scroll.cols.side.run")
		end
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
	if Appearance.act(page, act, value, ctx, hooks) then return true end
	-- The appearance menu blocks nothing: another act keeps it open and
	-- first saves a name or path typed in it.
	Appearance.flush(page, ctx.settings, hooks)
	local Move = require("./v_move")
	local project = open_project(ctx, page, Move)
	local cwd = Move.target(page) or (if project ~= nil then Page.primary(ctx, project) else nil)
	local settings = ctx.settings
	if string.sub(act, 1, 8) == "page-mv-" then
		local reg = if project then require("./spheres_editor").view(ctx).reg else nil
		local root = if project then Move.project_root(reg, project, project.cwd or cwd) else nil
		local fallback = Move.page_path(page, root)
		local target = Move.target(page)
		-- The open action binds to the offer the page drew. The move
		-- coordinator rechecks it before planning.
		if act ~= "page-mv-open" and target and project and target ~= fallback
			and not knows_move_folder(ctx, project, page, Move, reg, target) then return true end
		local command, origin = Move.page_act(ctx, reg, target or fallback, project, act, value, hooks.open_new, Move.owner(roster))
		if command then
			roster.cx:copy(command)
			require("./fx").copied(roster, origin)
		end
	elseif act == "page-close" then
		if page.edit then hooks.focus(nil) end
		ui.page = nil
	elseif act == "page-pass" then
		page.passing = not page.passing
	elseif act == "page-pin" then
		-- A tap on the row flips the pin; the switch's `change` event names the
		-- state it drew (`true` or `false`), taken only when it differs.
		local was = settings.pins ~= nil and settings.pins[page.name] == true
		if value == nil or (value == "true") ~= was then
			hooks.commit("pins", map_with(settings.pins, page.name, if was then nil else true))
		end
	elseif act == "page-primary" then
		if project ~= nil and value ~= nil and table.find(Page.folders(ctx, project), value) ~= nil then
			hooks.commit("primary", map_with(settings.primary, page.name, value))
		end
	elseif act == "page-fix" then
		local i, j, shown = string.match(value or "", "^(%d+)%.(%d+):?(.*)$")
		local probe: any = if cwd ~= nil and roster.probes ~= nil then roster.probes[cwd] else nil
		local check = Page.checks(probe, cwd, C.budget(settings))[tonumber(i) or 0]
		local fix = if check ~= nil then check.fixes[tonumber(j) or 0] else nil
		if fix == nil or cwd == nil then
			return true
		end
		-- A removal acts only on the leftover its button showed.
		if fix.kind == "remove-worktree" and shown ~= fix.path then
			return true
		end
		if fix.kind == "agent" then
			page.back_at = "checks"
			hooks.open_new(cwd, fix.brief)
		elseif fix.kind == "remove-worktree" then
			-- The second tap must be on the folder the first one asked about: a
			-- new probe can put another leftover at the same place in the list.
			-- A leftover that a new look changed asks again: the second tap
			-- confirms only the files the first one listed.
			local armed = page.confirm
			if armed == nil or armed.cwd ~= cwd or armed.path ~= fix.path or armed.stamp ~= fix.stamp then
				page.confirm = { cwd = cwd, path = fix.path, stamp = fix.stamp }
			else
				page.confirm = nil
				append("probe_actions", function(current: any): any
					local out: { any } = {}
					for _, entry in if type(current) == "table" then current else {} do
						table.insert(out, entry)
					end
					table.insert(out, { cwd = cwd, op = "remove-worktree", path = fix.path, stamp = fix.stamp, at = os.time() })
					return out
				end)
				page.asked, page.asked_cwd = os.time(), cwd
			end
		elseif fix.kind == "open-file" then
			hooks.action("open-file", { path = fix.path })
		elseif fix.kind == "settings" and fix.tab ~= nil then
			hooks.settings(fix.tab)
		end
	elseif act == "page-new" then
		if cwd ~= nil then
			page.back_at = nil
			hooks.open_new(cwd, nil)
		end
	end
	return true
end

return Page
