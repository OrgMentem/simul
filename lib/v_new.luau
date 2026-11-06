--!strict
-- Two steps share one editor path, preserving the phone keyboard.

local C = require("./contracts")
local U = require("./ui")
local Route = require("./route")
local Model = require("./model")
local Images = require("./images")
local New = require("./new_agent")
local StartOptions = require("./start_options")

local V = {}

local function ago(now: number, at: number): string
	local seconds = math.max(0, now - at)
	if seconds < 60 then return "now" end
	if seconds < 3600 then return string.format("%dm", seconds // 60) end
	if seconds < 86400 then return string.format("%dh", seconds // 3600) end
	return string.format("%dd", seconds // 86400)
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

-- Project cards and details ----------------------------------------------------

local function agent_state(agent: C.Agent): string
	local reason = Model.reason_label(agent)
	if agent.lane == "needs" or (agent.loop ~= nil and not agent.loop.holds) then
		return reason or "needs you"
	end
	local p = agent.progress
	if agent.lane == "working" and p ~= nil then
		if p.unavailable then
			return "progress unavailable"
		end
		local counts = if p.total > 0 then string.format("%d/%d", p.done, p.total) else "working"
		if p.phase_i ~= nil and p.phase_n ~= nil and p.phase_n > 1 then
			return string.format("phase %d of %d · %s", p.phase_i, p.phase_n, counts)
		end
		return counts
	end
	return agent.state
end

local function rail_row(ctx: C.ViewCtx, p: any, i: number, cursor: number, inert: boolean): any
	local lamps: { any } = {}
	for j, a in p.agents do
		if j > 6 then
			break
		end
		table.insert(lamps, U.div("ar-naf-dot is-" .. a.lane, nil, "d" .. j))
	end
	if #p.agents > 6 then
		table.insert(lamps, U.text("ar-naf-more", "+" .. (#p.agents - 6), "more"))
	end
	local tile = U.tile(p.name, ctx.logos)
	local status: { any } = {}
	if p.needs > 0 then
		table.insert(status, U.text("ar-naf-needs", string.format("%d needs you", p.needs), "needs"))
	end
	table.insert(status, U.div("ar-naf-fill", nil, "fill"))
	table.insert(status, U.text("ar-naf-age", if p.last > 0 then ago(ctx.now, p.last) else "", "age"))
	local kids: { any } = {
		U.div("ar-naf-row-head", {
			U.div("ar-naf-mark", if tile then { tile } else { U.icon("folder") }, "mark"),
			U.text("ar-naf-row-name", if p.custom then "start in " .. p.cwd else p.name, "name"),
		}, "head"),
		if p.custom then U.text("ar-naf-row-sub", "a folder with no agents yet", "sub") else U.div("ar-naf-lamps", lamps, "lamps"),
		U.div("ar-naf-row-status", status, "status"),
	}
	if not inert then
		table.insert(kids, tap_field())
	end
	return U.el("button", {
		key = "row" .. i,
		class = "ar-naf-row is-c" .. p.color .. (if i == cursor then " is-cursor" else ""),
		title = "new agent in " .. p.cwd,
		actions = if inert then nil else { click = "new-pick=" .. p.cwd },
	}, kids)
end

local function context(ctx: C.ViewCtx, p: New.Project?, inert: boolean): any
	if p == nil then
		return U.div("ar-naf-context", { U.text("ar-naf-empty", "no project matches. type a full folder path to start somewhere new.", "empty") }, "context")
	end
	local kids: { any } = {}
	local summary = string.format("%d agent%s", #p.agents, if #p.agents == 1 then "" else "s")
	kids[#kids + 1] = U.div("ar-naf-heading", {
		U.el("span", { key = "dir", class = "ar-naf-dir", text = p.cwd, title = p.cwd }),
		U.div("ar-naf-summary", {
			U.text("ar-naf-count", summary, "count"),
			if p.needs > 0 then U.text("ar-naf-needs-t", string.format("· %d needs you", p.needs), "needs") else U.text("ar-naf-count", "", "needs"),
		}, "summary"),
	}, "heading")
	if #p.agents > 0 then
		table.insert(kids, U.text("ar-naf-section", "running here · open one instead", "running"))
		for i, a in p.agents do
			if i > 5 then
				break
			end
			table.insert(kids, U.el("button", {
				key = "a" .. a.pane,
				class = "ar-naf-agent is-" .. a.lane,
				title = "open " .. a.title,
				actions = if inert then nil else { click = "new-card=" .. a.pane },
			}, {
				U.lamp(a.state),
				U.div("ar-naf-agent-text", { U.text("ar-naf-agent-title", a.title, "title"), U.text("ar-naf-agent-state", agent_state(a), "state") }, "text"),
				U.text("ar-naf-age", ago(ctx.now, a.since), "age"),
			}))
		end
	end
	if #p.past > 0 then
		table.insert(kids, U.text("ar-naf-section is-past", "pick up where you left off", "past"))
		for i, past in p.past do
			if i > 3 then
				break
			end
			table.insert(kids, U.el("button", {
				key = "past" .. i,
				class = "ar-naf-past",
				title = "resume " .. past.title,
				actions = if inert then nil else { click = "new-resume=" .. past.file },
			}, { U.icon("history"), U.text("ar-naf-agent-title", past.title, "title"), U.text("ar-naf-age", ago(ctx.now, past.at), "age") }))
		end
	end
	if #p.agents == 0 and #p.past == 0 then
		table.insert(kids, U.text("ar-naf-quiet", "nothing runs here yet.", "quiet"))
	end
	return U.div("ar-naf-context", kids, "context")
end

local function option_chip(key: string, label: string, value: string, title: string, icon: string, on: boolean, inert: boolean): any
	local kids: { any } = {
		U.icon(icon),
		U.div("ar-naf-option-text", {
			U.text("ar-naf-option-label", label, "label"),
			U.text("ar-naf-option-value", value, "value"),
		}, "text"),
	}
	if not inert then
		table.insert(kids, tap_field())
	end
	return U.el("button", {
		key = key,
		class = "ar-naf-option is-" .. key .. (if on then " is-on" else ""),
		title = title,
		-- The overlay's focus owns the tap. A button click also follows it,
		-- so an action here would cycle twice before focus returns to prompt.
	}, kids)
end

local function options(extra: any, inert: boolean): any
	local selected = extra.options or { worktree = false, model = "default", thinking = "auto" }
	local record = extra.model_roles or {}
	local roles = StartOptions.roles(record)
	local role = selected.model or "default"
	local model = if type(record[role]) == "string" then StartOptions.short_name(record[role]) else "omp default"
	local thinking = selected.thinking or "auto"
	return U.div("ar-naf-options", {
		option_chip("worktree", "worktree", if selected.worktree then "on" else "off",
			"omp-managed worktree · ⌃⌥w toggle", "branch", selected.worktree == true, inert),
		option_chip("model", role, model,
			"model: " .. table.concat(roles, " · ") .. " · ⌃⌥m next · ⇧⌃⌥m previous", "layers", role ~= "default", inert),
		option_chip("thinking", "thinking", thinking,
			"thinking: auto · off · low · medium · high · xhigh · max · ⌃⌥t next", "sliders", thinking ~= "auto", inert),
	}, "options")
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
	local f = if open then extra else nil
	local step = if f ~= nil then f.step else 0
	local active = open and not inert
	local body: { any } = {}
	local field: any
	if step == 1 then
		local rows = New.rows(ctx, f.filter.text)
		local cursor = New.clamp(sheet.sel, #rows)
		table.insert(body, U.div("ar-naf-head", {
			U.div("ar-naf-steps", {
				U.text("ar-naf-step is-on", "1  where", "s1"),
				U.icon("arrow-right"),
				U.text("ar-naf-step", "2  what", "s2"),
			}, "steps"),
			U.ibutton("cancel", "x", "close (esc)", if inert then nil else "sheet-cancel", "ar-naf-x"),
		}, "head"))
		local rail: { any } = {}
		for i, p in rows do
			table.insert(rail, rail_row(ctx, p, i, cursor, inert))
		end
		if #rows == 0 then
			table.insert(rail, U.text("ar-naf-empty", "no project matches. type a full folder path to start somewhere new.", "empty"))
		end
		table.insert(body, U.div("ar-naf-cols", { U.div("ar-naf-rail", rail, "rail") }, "cols"))
		field = U.div("ar-naf-field is-filter" .. (if active then " is-active" else ""), {
			U.icon("search"),
			U.node("editor", { key = "editor", text = f.filter.text, cursor = f.filter.cursor, placeholder = "which project? type to filter, or a folder path" }),
		}, "prompt")
	elseif step == 2 then
		local p = New.project(ctx, form.cwd)
		local name = if p ~= nil then p.name else "a project"
		local tile = if p ~= nil then U.tile(p.name, ctx.logos) else nil
		local chip: { any } = { U.icon("arrow-left") }
		if tile ~= nil then
			table.insert(chip, U.div("ar-naf-chip-mark", { tile }, "mark"))
		end
		table.insert(chip, U.text("ar-naf-chip-name", name, "name"))
		if not inert then
			table.insert(chip, tap_field())
		end
		table.insert(body, U.div("ar-naf-top", {
			U.el("button", {
				key = "back",
				class = "ar-naf-back" .. (if p ~= nil then " is-c" .. p.color else ""),
				title = "another project (fresh ⌫ on an empty message) · " .. form.cwd,
				actions = if inert then nil else { click = "new-back" },
			}, chip),
			U.div("ar-naf-fill", nil, "fill"),
			U.ibutton("cancel", "x", "close (esc)", if inert then nil else "sheet-cancel", "ar-naf-x"),
		}, "top"))
		table.insert(body, context(ctx, p, inert))
		table.insert(body, options(extra, inert))
		field = U.div("ar-naf-field is-message" .. (if active then " is-active" else ""), {
			U.node("editor", { key = "editor", text = form.prompt.text, cursor = form.prompt.cursor, decor = Images.decor(form.prompt.text), placeholder = "what should the agent in " .. name .. " do?" }),
		}, "prompt")
	else
		field = U.div("ar-naf-field is-launcher", {
			U.node("editor", { key = "editor", text = form.prompt.text, cursor = form.prompt.cursor, decor = Images.decor(form.prompt.text), placeholder = "start an agent…" }),
		}, "prompt")
	end
	table.insert(body, field)
	if step == 1 then
		table.insert(body, U.text("ar-naf-hint", "↑↓ ←→ choose · ⏎ next · esc close", "hint"))
	elseif step == 2 then
		local images = Images.strip(ctx, form.prompt, "f")
		if images ~= nil then
			table.insert(body, U.div("ar-naf-images", { images }, "images"))
		end
		local ready = not inert and extra.pending == nil and Route.outcome(sheet, ctx.list) ~= nil
		local foot: { any } = {
			U.div("ar-naf-fill", nil, "fill"),
			U.text("ar-naf-hint", Route.editor_hint(ctx) .. " · fresh ⌫ back", "hint"),
			U.ibutton("send", "arrow-up", if extra.pending ~= nil then "starting…" else "start the agent", if ready then "sheet-do" else nil, "ar-naf-send " .. (if ready then "is-on" else "is-off")),
		}
		table.insert(body, U.div("ar-naf-foot", foot, "foot"))
		if extra.pending ~= nil then
			table.insert(body, U.text("ar-naf-state", "starting…", "state"))
		end
		if extra.error ~= nil then
			table.insert(body, U.text("ar-naf-error", "could not start: " .. extra.error, "error"))
		end
	end
	local class = if inert then " is-open is-leaving" elseif open then " is-open" else " is-closed"
	if step > 0 then
		class ..= " is-step" .. step
	end
	return U.div("ar-new-panel ar-naf-panel" .. class, { U.div("ar-naf-body", body, "body") }, "new")
end

return V