--!strict
-- The new-agent form (0.64.0; CSS in new-agent.css). One column that rises
-- from the launcher and claims the block. There is no top row and no close
-- button: the foot is where the thumb works, so the way back is bottom-left in
-- both steps (esc still closes it on the Mac). Step 1 picks where the agent
-- runs: the projects, newest first (cards three across on the Mac, one list
-- on the phone with the newest right above the search), then the two other
-- ways to start, "new project" and "temp, no project", then the row at the
-- foot: back and the search. Step 2 shows the project's work above the
-- composer, whose bar leads with back and ends with send.
-- The closed launcher is a button, so opening the form leaves the phone's
-- keyboard down; the search, the name of a new project and the message are
-- one editor at `main.app.new.body.prompt.editor`, so the keyboard never
-- moves once it is up; every control that leads to typing carries a
-- transparent field.

local C = require("./contracts")
local U = require("./ui")
local Route = require("./route")
local Model = require("./model")
local Images = require("./images")
local New = require("./new_agent")
local TextEdit = require("./textedit")
local StartOptions = require("./start_options")
local NewFolder = require("./new_folder")
local StartLane = require("./start_lane")
local require = require("./once")(function(path: string): any return (require(path)) end)

local V = {}

-- Step 1 with its search in the one row: the panel ends above the row.
local function row_step(sheet: any): boolean
	local extra = Route.extra(sheet)
	return extra.row == true and (extra.step or 1) == 1
end

-- Whether the roster is what the form lies over: a form that opened over a
-- project page puts the page back after it leaves, so the roster under it
-- would only flash (it opens and leaves as before).
local function over_roster(sheet: any): boolean
	local origin = Route.extra(sheet).origin
	return origin == nil or origin.page == nil
end

-- The last page move (lib/new_agent.luau `turn`): its side, and the
-- parity that makes each move's animation a new one.
local function turn_class(extra: any, prefix: string, dir: boolean): string
	if extra.turn == nil then
		return ""
	end
	return (if dir then " " .. prefix .. extra.turn else "") .. " " .. prefix .. (if (extra.turns or 0) % 2 == 0 then "a" else "b")
end

-- Whether the form holds the screen (`has-new-form`: the roster hidden, the
-- row below the form). The roster keeps its own layout while the form rises
-- over it (`ui.opening`) and while it sinks away (`ui.leaving`), so it fades
-- out and back in under the form (0.292.0).
function V.has_form(ui: any): boolean
	local sheet = ui.sheet
	if sheet ~= nil and sheet.kind == "new" then
		return ui.opening ~= sheet
	end
	return ui.leaving ~= nil and not over_roster(ui.leaving)
end

-- `is-naf` marks the form's motion classes (new-agent.css): rising over the
-- roster, a step with its last page move, sinking away over the roster.
function V.app_class(ctx: C.ViewCtx): string
	local ui: any = ctx.ui
	local sheet: any = ui.sheet
	local open = sheet ~= nil and sheet.kind == "new"
	if open and ui.opening == sheet then
		return " is-naf is-new-opening" .. (if row_step(sheet) then " is-new-row" else "")
	end
	if open then
		return " is-naf is-new-step" .. (Route.extra(sheet).step or 1) .. turn_class(Route.extra(sheet), "is-nt-", false)
	end
	local leaving: any = ui.leaving
	if leaving == nil or leaving.kind ~= "new" then
		return ""
	end
	if over_roster(leaving) then
		return " is-naf is-new-leaving" .. (if row_step(leaving) then " is-new-row" else "")
	end
	return " is-new-step" .. (Route.extra(leaving).step or 1)
end

local function mark(ctx: C.ViewCtx, p: New.Project, class: string): any
	local tile = U.tile(p.name, ctx.logos, p.label, ctx.settings)
	return U.div(class .. " is-c" .. U.tile_color(p.name, ctx.settings, p.color), if tile then { tile } else { U.icon("folder") }, "mark")
end

-- The agents' lamps, at most six and a count: the lane's dot, or the kind's
-- icon of one that needs you (U.lane_mark).
local function lamps(ctx: C.ViewCtx, p: New.Project): any
	local out: { any } = {}
	for j, a in p.agents do
		if j > 6 then
			break
		end
		table.insert(out, U.lane_mark(a.lane, a, ctx.settings.palette, "ar-naf-dot", "d" .. j))
	end
	if #p.agents > 6 then
		table.insert(out, U.text("ar-naf-more", "+" .. (#p.agents - 6), "more"))
	end
	return U.div("ar-naf-lamps", out, "lamps")
end

-- Step 1 ------------------------------------------------------------------------

-- What a project was last about: the title of the agent whose state changed
-- last, else of the newest past session.
local function latest(p: New.Project): string?
	local best: C.Agent? = nil
	for _, a in p.agents do
		if best == nil or a.since > (best :: C.Agent).since then
			best = a
		end
	end
	if best ~= nil then
		return best.title
	end
	return if p.past[1] ~= nil then p.past[1].title else nil
end

-- A project: its tile, its name with the lamps of its agents, what needs you
-- and its age, then what it was last about. The card's own field keeps the
-- phone's keyboard (and does the pick: roster.luau `on_focus`).
-- `place` is its key (New.keep_order).
local function card(ctx: C.ViewCtx, p: New.Project, place: number, chosen: boolean, inert: boolean): any
	local top: { any } = { U.text("ar-naf-card-name", if p.custom then p.cwd else p.label or p.name, "name") }
	if not p.custom and #p.agents > 0 then
		table.insert(top, lamps(ctx, p))
	end
	if p.needs > 0 then
		table.insert(top, U.text("ar-naf-card-needs", p.needs .. " needs you", "needs"))
	end
	table.insert(top, U.div("ar-naf-fill", nil, "fill"))
	table.insert(top, U.text("ar-naf-age", if p.last > 0 then Model.age(ctx.now - p.last) else "", "age"))
	local text: { any } = { U.div("ar-naf-card-top", top, "top") }
	local last = if p.custom then "A folder with no agents yet" else latest(p)
	if last == nil and #p.agents == 0 then
		-- A sphere's folder is named by its folder alone (`Projects`): its path says which.
		last = if p.sphere_folder then require("./probe").short(p.cwd, "") else "Nothing yet"
	end
	if last ~= nil then
		table.insert(text, U.text("ar-naf-card-last", last, "last"))
	end
	local kids: { any } = {
		mark(ctx, p, "ar-naf-mark"),
		U.div("ar-naf-card-text", text, "text"),
	}
	local pick = "new-pick=" .. p.cwd
	if not inert then
		table.insert(kids, U.action_field("ar-naf-tap", pick))
	end
	return U.el("button", {
		key = "row" .. place,
		class = "ar-naf-card" .. (if chosen then " is-cursor" else "") .. (if p.custom then " is-custom" else ""),
		title = "New agent in " .. p.cwd,
		actions = if inert then nil else { click = pick },
	}, kids)
end

-- Step 2 ------------------------------------------------------------------------

local function agent_state(agent: C.Agent): string
	local reason = Model.reason_label(agent)
	if agent.lane == "needs" or (agent.reason ~= nil and agent.reason.kind == "awaits") then
		return reason or "Needs you"
	end
	local state = if agent.state ~= "parked" and U.work(agent) == "waits" then "Waiting" else U.sentence(agent.state)
	local p = agent.progress
	if agent.lane == "working" and p ~= nil and not p.unavailable then
		return Model.progress_text(p) or state
	end
	return state
end

-- An agent's lane for Agents' start slot: a parked agent goes with idle
-- (lib/v_projects.luau `lane_of`).
local function lane_of(agent: C.Agent): string
	if agent.state ~= "parked" and (agent.lane == "needs" or agent.lane == "working") then return agent.lane end
	return "idle"
end

-- Agents' sections: what runs there in `lanes` (a tap opens its card
-- instead of starting another) and, with `with_past`, the sessions to pick up.
local function agent_sections(ctx: C.ViewCtx, p: New.Project?, inert: boolean, lanes: { [string]: boolean }?, with_past: boolean): { any }
	local sections: { any } = {}
	local agents: { C.Agent } = {}
	if p ~= nil and lanes ~= nil then
		for _, a in p.agents do
			if lanes[lane_of(a)] then table.insert(agents, a) end
		end
	end
	if #agents > 0 then
		local rows: { any } = {}
		for i, a in agents do
			if i > 5 then
				break
			end
			-- The row's click opens the card (roster.luau `new-open`). Its
			-- field only keeps the phone's keyboard: a drag that scrolls the
			-- details sends no focus, and its focus gives the typing back to
			-- the message. The phone sends that focus for a touch and hold
			-- or a drag that scrolls nothing as well, but no click, so
			-- neither closes the form (user, 2026-11-29: "sometimes a hold
			-- or drag on the layer content is interpreted as a tap").
			local kids: { any } = {
				if a.state ~= "parked" and U.work(a) == "waits" then U.star("waits") else U.lamp(a.state),
				U.text("ar-naf-line-title", a.title, "title"),
				U.text("ar-naf-line-state", agent_state(a), "state"),
				U.text("ar-naf-age", Model.age(ctx.now - a.since), "age"),
			}
			if not inert then
				table.insert(kids, U.tap_field("ar-naf-tap", "tap"))
			end
			table.insert(rows, U.el("button", {
				key = "a" .. a.pane,
				class = "ar-naf-line " .. U.lane_class(a.lane, a, ctx.settings.palette),
				title = "Open " .. a.title .. " instead",
				actions = if inert then nil else { click = "new-open=" .. a.pane },
			}, kids))
		end
		table.insert(sections, U.div("ar-naf-section", {
			U.div("ar-naf-section-head", {
				U.text("ar-naf-section-name", "Running here", "name"),
				U.text("ar-naf-section-count", tostring(#agents), "count"),
			}, "head"),
			U.div("ar-naf-lines", rows, "lines"),
		}, "running"))
	end
	if with_past and p ~= nil and #p.past > 0 then
		local rows: { any } = {}
		for i, past in p.past do
			if i > 3 then
				break
			end
			local kids: { any } = {
				U.icon("history"),
				U.text("ar-naf-line-title", past.title, "title"),
				U.text("ar-naf-line-state", "Resume", "state"),
				U.text("ar-naf-age", Model.age(ctx.now - past.at), "age"),
			}
			if not inert then
				table.insert(kids, U.tap_field("ar-naf-tap", "tap"))
			end
			table.insert(rows, U.el("button", {
				key = "past" .. i,
				class = "ar-naf-line is-past",
				title = "Resume " .. past.title,
				-- As an agent's row: the click resumes, the field keeps the keyboard.
				actions = if inert then nil else { click = "new-resume=" .. past.file },
			}, kids))
		end
		-- More sessions than the three lines: `N older ›` opens the session
		-- explorer over the form (roster.luau `new-older`), as a project
		-- card's last line does; esc comes back to the form.
		local head: { any } = { U.text("ar-naf-section-name", "Pick up where you left off", "name") }
		if #p.past > 3 then
			-- Its field keeps the phone's keyboard, as a line's does: a drag
			-- that starts on it scrolls without closing the keyboard.
			local kids: { any } = { U.text("ar-pold-l", tostring(#p.past - 3) .. " older", "l"), U.icon("chev-r") }
			if not inert then
				table.insert(kids, U.tap_field("ar-naf-tap", "tap"))
			end
			table.insert(head, U.el("button", {
				key = "older",
				class = "ar-pold",
				title = "Explore the past sessions",
				actions = if inert then nil else { click = "new-older=3" },
			}, kids))
		end
		table.insert(sections, U.div("ar-naf-section", {
			U.div("ar-naf-section-head" .. (if #p.past > 3 then " has-older" else ""), head, "head"),
			U.div("ar-naf-lines", rows, "lines"),
		}, "past"))
	end
	return sections
end

-- The project's work, right above the composer. `proj` heads it (the
-- project's name, to read); `quiet` is what an empty place says. Each
-- layer's start slot says what shows, a panel per layer in the layers'
-- order (lib/start_lane.luau; `sheet` numbers its lines' acts); a new
-- folder has nothing to show.
local function work(ctx: C.ViewCtx, sheet: any, p: New.Project?, inert: boolean, proj: any, quiet: string?): any
	local sections: { any } = {}
	if p ~= nil then
		sections = StartLane.sections(ctx, sheet, p.cwd, inert, function(lanes: { [string]: boolean }?, with_past: boolean): { any }
			return agent_sections(ctx, p, inert, lanes, with_past)
		end)
	end
	-- A field behind the whole details (at least the scroller's height): a
	-- touch on a heading, a gap or the empty room lands on a field, so the
	-- phone's keyboard stays up while you scroll the details from anywhere
	-- (user, 2026-11-07: "scroll the content while keeping the keyboard
	-- open"). Its focus only gives the typing back to the message.
	local kids: { any } = {}
	if not inert then
		table.insert(kids, U.tap_field("ar-naf-tap is-back", "tap"))
	end
	table.insert(kids, proj)
	if #sections > 0 then
		table.insert(kids, U.div("ar-naf-sections is-layers", sections, "sections"))
	else
		table.insert(kids, U.text("ar-naf-quiet", quiet or (if p ~= nil and p.custom then "A new place: nothing has run here yet" else "Nothing runs here yet"), "quiet"))
	end
	return U.div("ar-naf-work", { U.div("ar-naf-work-in", kids, "inner") }, "context")
end

-- A start option in the composer's bar: a pill whose label is its state.
local function option(key: string, icon: string, label: string, title: string, on: boolean, inert: boolean): any
	local kids: { any } = { U.icon(icon), U.text("ar-naf-opt-l", label, "label") }
	if not inert then
		table.insert(kids, U.tap_field("ar-naf-tap", "tap"))
	end
	return U.el("button", {
		key = key,
		class = "ar-naf-opt is-" .. key .. (if on then " is-on" else ""),
		title = title,
		-- The overlay's focus owns the tap. A button click also follows it,
		-- so an action here would cycle twice before focus returns to the message.
	}, kids)
end

-- The model chip (0.161.0): Tern's effort glyph, then the role and the
-- model it runs as, then a chevron that opens the model picker
-- (lib/new_model_pick.luau). Three sibling buttons drawn as one outlined
-- pill, so each keeps its own tap field (roster.luau finds the tapped option
-- by the path `opts.<key>.tap`). Role first: a long model name grows the
-- chip to the right and the role never moves.
local function chip(o: { role: string, model: string?, selector: string?, thinking: string, thinking_title: string, model_title: string, inert: boolean }): { any }
	local state = (if o.role ~= "default" then " is-role" else "")
	-- A model from the picker, not a role: `model` and its short name.
	local picked = string.find(o.role, "/", 1, true) ~= nil
	local role = if picked then "model" else o.role
	local model = if picked then StartOptions.short_name(o.role) else o.model or "?"
	-- Auto runs at the role's own level (`slow = …:max`): the glyph shows
	-- that level faded, so auto says what it will run at.
	local level: string? = if o.thinking == "auto" then nil else o.thinking
	local inherit = false
	if level == nil and o.selector ~= nil then
		local _, own = require("./model_role").split(o.selector)
		if own ~= nil and own ~= "auto" then
			level, inherit = own, true
		end
	end
	local glyph: { any } = { U.node("effort", { level = level }) }
	local text: { any } = {
		U.text("ar-naf-mc-role", role, "role-" .. role),
		U.text("ar-naf-mc-model", model, "model-" .. model),
	}
	local chev: { any } = { U.icon("chev") }
	if not o.inert then
		table.insert(glyph, U.tap_field("ar-naf-tap", "tap"))
		table.insert(text, U.tap_field("ar-naf-tap", "tap"))
		table.insert(chev, U.tap_field("ar-naf-tap", "tap"))
	end
	return {
		U.el("button", { key = "thinking", class = "ar-naf-mc is-glyph" .. state .. (if inherit then " is-inherit" else ""),
			title = if inherit then "Thinking auto: " .. role .. " runs at " .. tostring(level) .. " · " .. o.thinking_title else o.thinking_title }, glyph),
		U.el("button", { key = "model", class = "ar-naf-mc is-text" .. state, title = o.model_title }, text),
		U.el("button", { key = "pick", class = "ar-naf-mc is-chev" .. state, title = "Choose a role or any model" }, chev),
	}
end

local function chord_text(state: Route.State, act: string): string
	for _, row in Route.rows(state) do
		if row.act == act then
			return table.concat(row.keys, "")
		end
	end
	return ""
end

local function options(ctx: C.ViewCtx, extra: any, inert: boolean): any
	local selected = extra.options or { worktree = false, model = "default", thinking = "auto" }
	local record = extra.model_roles or {}
	local role = selected.model or "default"
	local model = if type(record[role]) == "string" then StartOptions.short_name(record[role]) else nil
	local thinking = selected.thinking or "auto"
	local state = Route.state(ctx)
	local roles = table.concat(StartOptions.roles(record, extra.model_cycle), " · ")
	local fresh = if extra.form ~= nil then extra.form.fresh else nil
	local pills: { any } = {}
	if fresh ~= nil and fresh.kind == "project" then
		-- A new project's `git init`, on unless turned off; a temp folder has none.
		table.insert(pills, option("git", "commit", "git init",
			"Run git init in the new folder · " .. chord_text(state, "new-option=git"), fresh.git == true, inert))
	end
	if state.new_worktree then
		local cause = require("./new_worktree").cause(ctx.ui)
		local on = selected.worktree == true
		local pill = option("worktree", "branch", if cause == nil then "Worktree" elseif on then "Worktree: " .. string.lower(string.sub(cause, 1, 1)) .. string.sub(cause, 2) else cause,
			(if cause == nil then "New agent in a worktree that omp makes, if the folder is in a Git checkout with a commit"
				elseif on then "omp makes no worktree here. Turn Worktree off to start in the folder itself"
				else "omp makes no worktree here: the agent works in the folder itself") .. " · " .. chord_text(state, "new-option=worktree"), on, inert)
		if cause ~= nil then
			-- Without the class, the narrow bar keeps the label (new-agent.css).
			pill.p.class = "ar-naf-opt" .. (if on then " is-on" else "")
			if not on then pill.p.attrs = { ["aria-disabled"] = "true" } end
		end
		table.insert(pills, pill)
	end
	for _, button in chip({
		role = role, model = model, selector = if type(record[role]) == "string" then record[role] else nil, thinking = thinking, inert = inert,
		-- A level chosen here goes to omp's start level (SIMUL_START_THINKING,
		-- lib/start_options.luau), which a switch into a role with a level of
		-- its own replaces (omp 19.2.1, probed 2026-11-27: `--thinking low`,
		-- then Ctrl+P into slow, runs at max).
		thinking_title = "Thinking " .. thinking .. (if thinking ~= "auto" then " until a switch to a role with a level of its own" else "")
			.. ": auto · off · low · medium · high · xhigh · max · " .. chord_text(state, "new-option=thinking"),
		model_title = "Model role: " .. roles .. " · " .. chord_text(state, "new-option=model") .. " next · " .. chord_text(state, "new-model-prev") .. " previous",
	}) do
		table.insert(pills, button)
	end
	return U.div("ar-naf-opts", pills, "opts")
end

-- The form ---------------------------------------------------------------------

local function short(text: string, n: number): string
	local len = utf8.len(text)
	if len == nil or len <= n then
		return text
	end
	local cut = utf8.offset(text, n) or (#text + 1)
	return string.sub(text, 1, cut - 1) .. "…"
end

-- The line over the search while its text names no project: it is a message
-- typed early, and the pick takes it along. ⏎ before an arrow chose a project
-- shakes it (roster.luau `new-next`). A message that names one project as a
-- word has that project picked: ⏎ takes it there.
local function carry(ctx: C.ViewCtx, extra: any): any
	local nudged = extra.nudge ~= nil and U.fresh(ctx.now, extra.nudge_at)
	local named = New.named(ctx, extra.filter.text)
	local quote = "“" .. short(extra.filter.text, 24) .. "”"
	local line = if named ~= nil
		then quote .. " names " .. (named.label or named.name) .. ": ⏎ opens it there, the text goes with it"
		else quote .. " is no project: pick where it runs, the text goes with it"
	return U.div("ar-naf-carry" .. (if nudged then " is-nudge" else ""), {
		U.icon("arrow-up"),
		U.text("ar-naf-carry-t", line, "t"),
	}, if nudged then "carry" .. tostring(extra.nudge) else "carry")
end

-- The line on step 1's pages while the form holds a message.
local function goes_along(): any
	return U.div("ar-naf-carry", {
		U.icon("corner-down-right"),
		U.text("ar-naf-carry-t", "Your message goes with it", "t"),
	}, "along")
end

-- New project and temp, right above the search. Each carries a field, so a
-- tap keeps (or raises) the phone's keyboard (roster.luau `on_focus`).
local function also(inert: boolean, state: Route.State, root: string): any
	local function pill(key: string, icon: string, label: string, title: string): any
		local kids: { any } = { U.icon(icon), U.text("ar-naf-pill-t", label, "t") }
		if not inert then
			table.insert(kids, U.tap_field("ar-naf-tap", "tap"))
		end
		return U.el("button", { key = key, class = "ar-naf-pill", title = title }, kids)
	end
	return U.div("ar-naf-also", {
		pill("mk", "folder-plus", "New project", "A new folder in " .. root .. ", then the message · " .. chord_text(state, "new-project")),
		pill("tmp", "timer", "Temp, no project", "A throwaway folder in " .. NewFolder.TEMP .. ", no project · " .. chord_text(state, "new-temp")),
	}, "also")
end

-- Step 1 while naming a new project: the folder the name makes and what the
-- start does, over the search row whose field is the name.
local function making(ctx: C.ViewCtx, extra: any, root: string): any
	-- With spheres (Settings › Projects), their pills and the chosen projects folder's folder.
	local spheres = require("./spheres_editor").making(ctx, extra)
	if spheres ~= nil then
		return spheres
	end
	local cwd = NewFolder.resolve(extra.filter.text, root)
	-- A name that makes no folder shakes the line that shows it (keyed by the
	-- count, so each ⏎ plays it again).
	local nudged = extra.nudge ~= nil and U.fresh(ctx.now, extra.nudge_at)
	return U.div("ar-naf-making", {
		U.text("ar-naf-making-h", "New project", "h"),
		U.text("ar-naf-making-path" .. (if cwd == nil then " is-empty" else "") .. (if nudged then " is-nudge" else ""), cwd or (root .. "/name"), if nudged then "path" .. tostring(extra.nudge) else "path"),
		U.text("ar-naf-making-t", "A name goes under " .. root .. "; a path from / or ~ is used as typed", "t"),
	}, "making")
end

-- The row at the foot of step 1: back, then the search, which is the name of a
-- new project while `naming`. `active`: the typing is in it.
local function search_row(extra: any, active: boolean, inert: boolean, naming: boolean, root: string): any
	local kids: { any } = {
		U.el("button", {
			key = "back",
			class = "ar-naf-back",
			title = if naming then "Back to the projects (esc)" else "Close (esc)",
			attrs = { ["aria-label"] = if naming then "Back to the projects" else "Close" },
			actions = if inert then nil else { click = if naming then "new-name-off" else "sheet-cancel" },
		}, { U.icon("arrow-left") }),
		U.el("span", { key = "glass", class = "ar-naf-glass" }, { U.icon(if naming then "folder-plus" else "search") }),
		U.node("input", {
			key = "editor",
			text = extra.filter.text,
			cursor = TextEdit.cursor16(extra.filter),
			placeholder = if naming then (require("./spheres_editor").placeholder(extra) or "Name the new project") else "Find a project",
		}),
	}
	if naming then
		-- The next button carries a field, so its tap keeps the phone's keyboard up for the message.
		local next_kids: { any } = { U.icon("arrow-right") }
		if not inert then
			table.insert(next_kids, U.tap_field("ar-naf-tap", "tap"))
		end
		local named = NewFolder.resolve(extra.filter.text, root) ~= nil
		table.insert(kids, U.el("button", {
			key = "next",
			class = "ar-naf-next" .. (if named then " is-on" else ""),
			title = require("./spheres_editor").next_title(extra),
			attrs = { ["aria-label"] = "Next" },
		}, next_kids))
	else
		table.insert(kids, U.text("ar-naf-enter", "⏎", "enter"))
	end
	return U.div("ar-naf-field is-filter" .. (if active then " is-active" else "") .. (if naming then " is-naming" else ""), kids, "prompt")
end

function V.form(ctx: C.ViewCtx): any
	local leaving = ctx.ui.leaving
	local sheet: any = ctx.ui.sheet
	local open = sheet ~= nil and sheet.kind == "new"
	if not open and leaving ~= nil then
		sheet, open = leaving, true
	else
		leaving = nil
	end
	local inert = leaving ~= nil
	local extra: any = if open then Route.extra(sheet) else {}
	local form = extra.form or { cwd = "", prompt = { text = "", cursor = 0 } }
	local step = if open then extra.step or 1 else 0
	local active = open and not inert
	local root: string = extra.root or NewFolder.DEFAULT_ROOT
	-- The content fills the room above the foot row, from the top (the
	-- phone's list runs the other way, newest at the foot). On a narrow
	-- screen step 1's foot row is the one row (`row`, lib/v_row.luau).
	local body: { any } = {}
	local in_row = extra.row == true
	if step == 1 and extra.naming == true then
		table.insert(body, U.div("ar-naf-scroll", { making(ctx, extra, root) }, "cols"))
		if form.prompt.text ~= "" then
			table.insert(body, goes_along())
		end
		if not in_row then
			table.insert(body, search_row(extra, active, inert, true, root))
		end
	elseif step == 1 then
		local rows = New.rows(ctx, extra.filter.text)
		local places = New.keep_order(sheet, rows)
		local cursor = New.cursor(sheet, ctx, rows)
		local cards: { any } = {}
		for i, p in rows do
			table.insert(cards, card(ctx, p, places[i], i == cursor, inert))
		end
		local inner: { any } = {}
		if #rows == 0 then
			table.insert(inner, U.text("ar-naf-quiet", "No project matches. Type a full folder path to open the new agent there.", "empty"))
		end
		-- Each client chooses the scroller (new-agent.css). Only the phone's
		-- reversed list overflows the pinned box. The Mac scrolls the grid.
		table.insert(inner, U.div("ar-naf-grid", cards, "rail"))
		local key = "cols" .. (ctx.ui.new_list_id or "")
		table.insert(body, U.node("scroll", { key = key, role = "ar-naf-list", stick = "end" }, inner))
		-- Opening needs no reveal. Even one sent with the first cards can
		-- reach a remote viewer after it has started scrolling.
		local reveal = extra.project_reveal
		if active and #rows > 0 and (reveal == "first" or reveal == "pick") then
			ctx.new_project_path = "main.app.new.body." .. key .. ".rail.row" .. places[math.max(1, cursor)]
			extra.project_reveal = if reveal == "pick" then "follow" else nil
		end
		if New.carrying(ctx, extra.filter.text) then
			table.insert(body, carry(ctx, extra))
		end
		if form.prompt.text ~= "" then
			table.insert(body, goes_along())
		end
		table.insert(body, also(inert, Route.state(ctx), root))
		-- On a touch screen the pill looks idle until a tap searches: the
		-- keyboard is down until then. On the Mac it searches from the start.
		if not in_row then
			table.insert(body, search_row(extra, active and extra.searching == true, inert, false, root))
		end
	elseif step == 2 then
		local fresh = form.fresh
		local p = if fresh ~= nil then nil else New.project(ctx, form.cwd)
		local folder = string.match(form.cwd, "([^/]+)$") or form.cwd
		local name = if fresh ~= nil and fresh.kind == "temp" then "Temp" elseif fresh ~= nil then folder elseif p ~= nil then p.label or p.name else "A project"
		local mark_node: any
		if fresh ~= nil then
			mark_node = U.div("ar-naf-chip-mark ar-naf-made-mark", { U.icon(if fresh.kind == "temp" then "timer" else "folder-plus") }, "mark")
		elseif p ~= nil then
			mark_node = mark(ctx, p, "ar-naf-chip-mark")
		end
		-- The project heads its details, to read: nothing up there is a control.
		local head: { any } = {}
		if mark_node ~= nil then
			table.insert(head, mark_node)
		end
		table.insert(head, U.text("ar-naf-proj-name", name, "name"))
		if fresh ~= nil then
			table.insert(head, U.text("ar-naf-made", if fresh.kind == "temp" then "No project" else "New", "made"))
		elseif p ~= nil and p.needs > 0 then
			table.insert(head, U.text("ar-naf-head-needs", p.needs .. " needs you", "needs"))
		end
		table.insert(head, U.el("span", { key = "dir", class = "ar-naf-dir", text = form.cwd, title = form.cwd }))
		local quiet: string? = nil
		if fresh ~= nil then
			quiet = if fresh.kind == "temp"
				then "A throwaway folder: the agent belongs to no project, and the system clears the folder in time."
				elseif fresh.git then "Simul makes this folder, runs git init and opens the new agent there."
				else "Simul makes this folder and opens the new agent there."
		end
		table.insert(body, work(ctx, sheet, p, inert, U.div("ar-naf-proj", head, "proj"), quiet))
		local waiting = require("./new_kit_waiting").count(ctx.ui)
		if waiting > 0 then
			table.insert(body, U.div("ar-naf-updates", {
				U.icon("info"), U.text("ar-naf-updates-t", U.plural(waiting, "update", "updates") .. " waiting", "count"),
				U.button("review", "Review", if not inert and extra.pending == nil then "new-kit-review" else nil, { title = "Review" }),
			}, "updates"))
		end
		local ready = not inert and extra.pending == nil and Route.outcome(sheet, ctx.list) ~= nil
		-- `maxLines` enables the scroller; new-agent.css replaces the line cap
		-- with the form's share (55 %).
		local kids: { any } = {
			U.node("editor", {
				key = "editor",
				text = form.prompt.text,
				cursor = TextEdit.cursor16(form.prompt),
				followCursor = active and require("./composer_scroll").follow(ctx, form.prompt, nil, ctx.ui.settings_rows),
				decor = Images.decor(form.prompt.text, form.prompt),
				placeholder = "What should the agent do?",
				maxLines = 99,
			}),
		}
		local images = Images.strip(ctx, form.prompt, "f")
		if images ~= nil then
			table.insert(kids, U.div("ar-naf-images", { images }, "images"))
		end
		-- Back and the project's tile lead the bar, where step 1's back is.
		local lead: { any } = { U.icon("arrow-left") }
		if mark_node ~= nil then
			table.insert(lead, mark_node)
		end
		-- The × sits inside the message's left edge, as in a reply.
		local clears = not inert and extra.pending == nil and string.find(form.prompt.text, "%S") ~= nil
		if clears then
			table.insert(kids, require("./composer_mark").inset("clear", "ar-reply-clear", "new-clear", "Clear the message", { U.icon("x") }, true))
		end
		-- The inbox's chip sits inside the message's right edge, as in a reply:
		-- the bar has no room for it on a phone (lib/inbox_offer.luau).
		local inbox_chip = require("./inbox_offer").chip(ctx, "f")
		if inbox_chip ~= nil then
			table.insert(kids, inbox_chip)
		end
		table.insert(kids, U.div("ar-naf-bar" .. (if waiting > 0 then " has-updates" else ""), {
			U.el("button", {
				key = "back",
				class = "ar-naf-lead",
				title = New.back_label(sheet) .. " (⌫ on an empty message) · " .. form.cwd,
				attrs = { ["aria-label"] = New.back_label(sheet) },
				actions = if inert then nil else { click = "new-back" },
			}, lead),
			options(ctx, extra, inert),
			if waiting > 0 then U.button("send", "Start anyway", if ready then "sheet-do" else nil,
				{ class = "ar-naf-send is-labelled " .. (if extra.pending ~= nil then "is-primary is-flying" elseif ready then "is-primary" else "is-off"),
					title = if extra.pending ~= nil then "Opening the new agent" else "Start anyway" })
			else U.ibutton("send", "send", if extra.pending ~= nil then "Opening the new agent" else "Open the new agent", if ready then "sheet-do" else nil, "ar-naf-send " .. (if extra.pending ~= nil then "is-flying" elseif ready then "is-on" else "is-off")),
		}, "bar"))
		-- The cause of a failed start stays as a line right above the field,
		-- led by the failed glyph; nothing goes under the field.
		if extra.error ~= nil then
			table.insert(body, U.el("div", { key = "error", class = "ar-naf-error" }, {
				U.fail_glyph(U.fresh(ctx.now, extra.error_at), extra.error_at),
				U.text("ar-naf-error-t", if extra.resume_error then extra.error else "Could not open the new agent: " .. extra.error, "t"),
			}))
		end
		-- A new project's Kit (lib/new_kit.luau), over the message.
		local kit, listed = require("./v_new_kit").line(ctx, extra, inert, function() return chord_text(Route.state(ctx), "new-bundles") end)
		if kit ~= nil then
			table.insert(body, kit)
		end
		if listed then
			-- A tap in the message, which has the phone's caret already, only closes the open list.
			table.insert(kids, U.tap_field("ar-naf-tap", "keep-new-bundles"))
		end
		table.insert(body, U.div("ar-naf-field is-message" .. (if active then " is-active" else "") .. (if clears then " has-clear" else "") .. (if inbox_chip ~= nil then " has-inbox" else ""), kids, "prompt"))
	end
	-- Closed, the panel is empty and hidden (new-agent.css): the one row's
	-- ＋ opens the form (lib/v_row.luau, 0.93.0; the launcher bar went).
	-- While the agent starts the form's arrow breathes (cards.css), and the
	-- agent's card drops in where it lands (user, 2026-11-09, C11).
	local class = if inert then " is-open is-leaving" elseif open then " is-open" else " is-closed"
	if step > 0 then
		class ..= " is-step" .. step
	end
	if open then
		class ..= turn_class(extra, "is-turn-", true)
	end
	return U.div("ar-naf-panel" .. class, { U.div("ar-naf-body", body, "body") }, "new")
end

return V
