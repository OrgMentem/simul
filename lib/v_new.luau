--!strict
-- The new-agent form (0.64.0; CSS in new-agent.css). One column that rises
-- from the launcher and claims the block: step 1 picks the project from a
-- grid of cards that sits right above the filter, step 2 shows the project's
-- work above the composer, whose own bar holds the start options and send.
-- The launcher, the filter and the message are one editor at
-- `main.app.new.body.prompt.editor`, so on the iPhone the keyboard never
-- moves; every control that leads to typing carries a transparent field.

local C = require("./contracts")
local U = require("./ui")
local Route = require("./route")
local Model = require("./model")
local Images = require("./images")
local New = require("./new_agent")
local TextEdit = require("./textedit")
local StartOptions = require("./start_options")

local V = {}

local function ago(now: number, at: number): string
	local seconds = math.max(0, now - at)
	if seconds < 60 then return "now" end
	if seconds < 3600 then return string.format("%dm", seconds // 60) end
	if seconds < 86400 then return string.format("%dh", seconds // 3600) end
	return string.format("%dd", seconds // 86400)
end

local function plural(n: number, one: string): string
	return string.format("%d %s%s", n, one, if n == 1 then "" else "s")
end

local function tap_field(): any
	return U.div("ar-naf-tap", { U.node("editor", { key = "editor", text = "", placeholder = "" }) }, "tap")
end

function V.app_class(ctx: C.ViewCtx): string
	local sheet: any = ctx.ui.sheet
	if sheet == nil or sheet.kind ~= "new" then
		sheet = ctx.ui.leaving
	end
	if sheet == nil or sheet.kind ~= "new" then
		return ""
	end
	return " is-new-step" .. (Route.extra(sheet).step or 1)
end

local function mark(ctx: C.ViewCtx, p: New.Project, class: string): any
	local tile = U.tile(p.name, ctx.logos)
	return U.div(class .. " is-c" .. p.color, if tile then { tile } else { U.icon("folder") }, "mark")
end

-- The agents' lamps, at most six and a count.
local function lamps(p: New.Project): any
	local out: { any } = {}
	for j, a in p.agents do
		if j > 6 then
			break
		end
		table.insert(out, U.div("ar-naf-dot is-" .. a.lane, nil, "d" .. j))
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

local function card(ctx: C.ViewCtx, p: New.Project, i: number, cursor: number, inert: boolean): any
	local facts: { any } = {}
	if p.custom then
		table.insert(facts, U.text("ar-naf-fact", "a folder with no agents yet", "fact"))
	else
		if #p.agents > 0 then
			table.insert(facts, lamps(p))
		end
		local words = if #p.agents > 0 then plural(#p.agents, "agent") elseif #p.past > 0 then "no agent running" else "nothing yet"
		-- The phone's narrow card keeps the lamps and the needs count only.
		table.insert(facts, U.text("ar-naf-fact" .. (if #p.agents > 0 then " is-count" else ""), words, "fact"))
		if p.needs > 0 then
			table.insert(facts, U.text("ar-naf-fact is-sep", "·", "sep"))
			table.insert(facts, U.text("ar-naf-fact is-needs", p.needs .. " needs you", "needs"))
		end
	end
	local text: { any } = {
		U.div("ar-naf-card-top", {
			U.text("ar-naf-card-name", if p.custom then p.cwd else p.name, "name"),
			U.text("ar-naf-age", if p.last > 0 then ago(ctx.now, p.last) else "", "age"),
		}, "top"),
		U.div("ar-naf-card-facts", facts, "facts"),
	}
	local last = if p.custom then nil else latest(p)
	if last ~= nil then
		table.insert(text, U.text("ar-naf-card-last", last, "last"))
	end
	local kids: { any } = {
		mark(ctx, p, "ar-naf-mark"),
		U.div("ar-naf-card-text", text, "text"),
	}
	if not inert then
		table.insert(kids, tap_field())
	end
	return U.el("button", {
		key = "row" .. i,
		class = "ar-naf-card" .. (if i == cursor then " is-cursor" else "") .. (if p.custom then " is-custom" else ""),
		title = (if p.custom then "start in " else "new agent in ") .. p.cwd,
		actions = if inert then nil else { click = "new-pick=" .. p.cwd },
	}, kids)
end

local function head(inert: boolean, title: { any }): any
	local kids: { any } = title
	table.insert(kids, U.div("ar-naf-fill", nil, "fill"))
	table.insert(kids, U.ibutton("cancel", "x", "close (esc)", if inert then nil else "sheet-cancel", "ar-naf-x"))
	return U.div("ar-naf-head", kids, "head")
end

local function steps(on: number): any
	return U.div("ar-naf-steps", {
		U.text("ar-naf-step" .. (if on == 1 then " is-on" else ""), "where", "s1"),
		U.div("ar-naf-step-rule", nil, "rule"),
		U.text("ar-naf-step" .. (if on == 2 then " is-on" else ""), "what", "s2"),
	}, "steps")
end

-- Step 2 ------------------------------------------------------------------------

local function agent_state(agent: C.Agent): string
	local reason = Model.reason_label(agent)
	if agent.lane == "needs" or (agent.reason ~= nil and agent.reason.kind == "awaits") then
		return reason or "needs you"
	end
	local p = agent.progress
	if agent.lane == "working" and p ~= nil then
		if p.unavailable then
			return "working"
		end
		local counts = if p.total > 0 then string.format("%d/%d", p.done, p.total) else "working"
		if p.phase_i ~= nil and p.phase_n ~= nil and p.phase_n > 1 then
			return string.format("phase %d/%d · %s", p.phase_i, p.phase_n, counts)
		end
		return counts
	end
	return agent.state
end

-- The project's work, right above the composer: what runs there (a tap opens
-- its card instead of starting another) and the sessions to pick up.
local function work(ctx: C.ViewCtx, p: New.Project?, inert: boolean): any
	local sections: { any } = {}
	if p ~= nil and #p.agents > 0 then
		local rows: { any } = {}
		for i, a in p.agents do
			if i > 5 then
				break
			end
			-- The row's own field does its job (roster.luau on_focus), as an
			-- option pill's does: a tap keeps the phone's keyboard, a drag
			-- that scrolls the details sends no focus, and a mouse click
			-- acts once (a click action as well would open the card twice).
			local kids: { any } = {
				U.lamp(a.state),
				U.text("ar-naf-line-title", a.title, "title"),
				U.text("ar-naf-line-state", agent_state(a), "state"),
				U.text("ar-naf-age", ago(ctx.now, a.since), "age"),
			}
			if not inert then
				table.insert(kids, tap_field())
			end
			table.insert(rows, U.el("button", {
				key = "a" .. a.pane,
				class = "ar-naf-line is-" .. a.lane,
				title = "open " .. a.title .. " instead",
			}, kids))
		end
		table.insert(sections, U.div("ar-naf-section", {
			U.div("ar-naf-section-head", {
				U.text("ar-naf-section-name", "running here", "name"),
				U.text("ar-naf-section-count", tostring(#p.agents), "count"),
			}, "head"),
			U.div("ar-naf-lines", rows, "lines"),
		}, "running"))
	end
	if p ~= nil and #p.past > 0 then
		local rows: { any } = {}
		for i, past in p.past do
			if i > 3 then
				break
			end
			local kids: { any } = {
				U.icon("history"),
				U.text("ar-naf-line-title", past.title, "title"),
				U.text("ar-naf-line-state", "resume", "state"),
				U.text("ar-naf-age", ago(ctx.now, past.at), "age"),
			}
			if not inert then
				table.insert(kids, tap_field())
			end
			table.insert(rows, U.el("button", {
				key = "past" .. i,
				class = "ar-naf-line is-past",
				title = "resume " .. past.title,
			}, kids))
		end
		table.insert(sections, U.div("ar-naf-section", {
			U.div("ar-naf-section-head", {
				U.text("ar-naf-section-name", "pick up where you left off", "name"),
			}, "head"),
			U.div("ar-naf-lines", rows, "lines"),
		}, "past"))
	end
	-- A field behind the whole details (at least the scroller's height): a
	-- touch on a heading, a gap or the empty room lands on a field, so the
	-- phone's keyboard stays up while you scroll the details from anywhere
	-- (user, 2026-11-07: "scroll the content while keeping the keyboard
	-- open"). Its focus only gives the typing back to the message.
	local kids: { any } = {}
	if not inert then
		table.insert(kids, U.div("ar-naf-tap is-back", { U.node("editor", { key = "editor", text = "", placeholder = "" }) }, "tap"))
	end
	if #sections > 0 then
		table.insert(kids, U.div("ar-naf-sections", sections, "sections"))
	else
		table.insert(kids, U.text("ar-naf-quiet", if p ~= nil and p.custom then "a new place: nothing has run here yet." else "nothing runs here yet.", "quiet"))
	end
	return U.div("ar-naf-work", { U.div("ar-naf-work-in", kids, "inner") }, "context")
end

-- A start option in the composer's bar: a pill whose label is its state.
-- `detail` follows the label where there is room (not on the phone).
local function option(key: string, icon: string, label: string, detail: string?, title: string, on: boolean, inert: boolean): any
	local kids: { any } = { U.icon(icon), U.text("ar-naf-opt-l", label, "label") }
	if detail ~= nil then
		table.insert(kids, U.text("ar-naf-opt-d", detail, "detail"))
	end
	if not inert then
		table.insert(kids, tap_field())
	end
	return U.el("button", {
		key = key,
		class = "ar-naf-opt is-" .. key .. (if on then " is-on" else ""),
		title = title,
		-- The overlay's focus owns the tap. A button click also follows it,
		-- so an action here would cycle twice before focus returns to the message.
	}, kids)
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
	local roles = table.concat(StartOptions.roles(record), " · ")
	return U.div("ar-naf-opts", {
		option("worktree", "branch", "worktree", nil,
			"start in a new worktree, which omp makes · " .. chord_text(state, "new-option=worktree"), selected.worktree == true, inert),
		option("model", "layers", role, if model ~= nil then "· " .. model else nil,
			"model role: " .. roles .. " · " .. chord_text(state, "new-option=model") .. " next · " .. chord_text(state, "new-model-prev") .. " previous", role ~= "default", inert),
		option("thinking", "sliders", if thinking == "auto" then "thinking" else "thinking " .. thinking, nil,
			"thinking: auto · off · low · medium · high · xhigh · max · " .. chord_text(state, "new-option=thinking"), thinking ~= "auto", inert),
	}, "opts")
end

-- The form ---------------------------------------------------------------------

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
	-- The head stays at the top and the field at the foot; the content takes the
	-- room between them from its top, so nothing moves as it grows or shrinks.
	local body: { any } = {}
	local field: any
	if step == 1 then
		local rows = New.rows(ctx, extra.filter.text)
		local cursor = New.clamp(sheet.sel, #rows)
		table.insert(body, head(inert, { U.text("ar-naf-title", "new agent", "title"), steps(1) }))
		local cards: { any } = {}
		for i, p in rows do
			table.insert(cards, card(ctx, p, i, cursor, inert))
		end
		local grid: { any } = {}
		if #rows == 0 then
			table.insert(grid, U.text("ar-naf-quiet", "no project matches. type a full folder path to start somewhere new.", "empty"))
		end
		table.insert(grid, U.div("ar-naf-grid", cards, "rail"))
		table.insert(body, U.div("ar-naf-scroll", grid, "cols"))
		field = U.div("ar-naf-field is-filter" .. (if active then " is-active" else ""), {
			U.icon("search"),
			U.node("input", { key = "editor", text = extra.filter.text, cursor = TextEdit.cursor16(extra.filter), placeholder = "type a project, or a folder path" }),
			U.text("ar-naf-enter", "⏎", "enter"),
		}, "prompt")
	elseif step == 2 then
		local p = New.project(ctx, form.cwd)
		local name = if p ~= nil then p.name else "a project"
		local chip: { any } = { U.icon("arrow-left") }
		if p ~= nil then
			table.insert(chip, mark(ctx, p, "ar-naf-chip-mark"))
		end
		table.insert(chip, U.text("ar-naf-chip-name", name, "name"))
		if not inert then
			table.insert(chip, tap_field())
		end
		local facts: { any } = { U.el("span", { key = "dir", class = "ar-naf-dir", text = form.cwd, title = form.cwd }) }
		if p ~= nil and p.needs > 0 then
			table.insert(facts, U.text("ar-naf-head-needs", p.needs .. " needs you", "needs"))
		end
		table.insert(body, head(inert, {
			U.el("button", {
				key = "back",
				class = "ar-naf-back",
				title = "another project (⌫ on an empty message) · " .. form.cwd,
				actions = if inert then nil else { click = "new-back" },
			}, chip),
			U.div("ar-naf-head-facts", facts, "facts"),
		}))
		table.insert(body, work(ctx, p, inert))
		local ready = not inert and extra.pending == nil and Route.outcome(sheet, ctx.list) ~= nil
		-- `maxLines` is only the switch for Tern's caret follow: new-agent.css takes
		-- the line cap off and bounds the box by the form's share instead (55 %).
		local kids: { any } = {
			U.node("editor", { key = "editor", text = form.prompt.text, cursor = TextEdit.cursor16(form.prompt), decor = Images.decor(form.prompt.text), placeholder = "what should the agent in " .. name .. " do?", maxLines = 99 }),
		}
		local images = Images.strip(ctx, form.prompt, "f")
		if images ~= nil then
			table.insert(kids, U.div("ar-naf-images", { images }, "images"))
		end
		table.insert(kids, U.div("ar-naf-bar", {
			options(ctx, extra, inert),
			U.ibutton("send", "arrow-up", if extra.pending ~= nil then "starting the agent" else "start the agent", if ready then "sheet-do" else nil, "ar-naf-send " .. (if extra.pending ~= nil then "is-flying" elseif ready then "is-on" else "is-off")),
		}, "bar"))
		field = U.div("ar-naf-field is-message" .. (if active then " is-active" else ""), kids, "prompt")
	else
		field = U.div("ar-naf-field is-launcher", {
			U.node("input", { key = "editor", text = form.prompt.text, cursor = TextEdit.cursor16(form.prompt), placeholder = "start an agent…" }),
		}, "prompt")
	end
	table.insert(body, field)
	-- While the agent starts the form's arrow breathes (cards.css), and the
	-- agent's card drops in where it lands (user, 2026-11-09, C11); the
	-- cause of a failed start stays as a line, led by the failed glyph.
	if step == 2 and extra.error ~= nil then
		table.insert(body, U.el("div", { key = "error", class = "ar-naf-error" }, {
			U.fail_glyph(U.fresh(ctx.now, extra.error_at), extra.error_at),
			U.text("ar-naf-error-t", "could not start: " .. extra.error, "t"),
		}))
	end
	local class = if inert then " is-open is-leaving" elseif open then " is-open" else " is-closed"
	if step > 0 then
		class ..= " is-step" .. step
	end
	return U.div("ar-new-panel ar-naf-panel" .. class, { U.div("ar-naf-body", body, "body") }, "new")
end

return V
