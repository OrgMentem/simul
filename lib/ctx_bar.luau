--!strict
-- The open card's context line as two tap areas (user, 2026-12-30, design B of
-- the context-bar prototype): a tap opens what the words under it are about.
--   Context, the left half   what the agent holds: size, cache, compaction.
--   Model, the right half    what it runs on: quota, role, effort.
-- Each opens a panel over the line, on a phone a bottom sheet. Every pick closes
-- it, the current role and level too, and the line shows the pick at once
-- (RoleSwitch.shown). The compaction sheet (lib/compact_sheet.luau) explains the
-- choices: from the panel's ⓘ, the card's menu and a send that Simul holds to
-- ask. Its rows, prices and acts are the Context panel's too.
local AfterDialog = require("./after_dialog")
local Cold = require("./cold")
local Estimate = require("./compact_estimate")
local Menus = require("./menus")
local ModelRole = require("./model_role")
local OmpKeys = require("./omp_keys")
local RoleSwitch = require("./role_switch")
local U = require("./ui")
local VCold = require("./v_cold")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Bar = {}

-- `side`: ctx or run.
type Open = { pane: number, side: string }
local open: { [any]: Open } = setmetatable({}, { __mode = "k" }) :: any

local function sheet(): any return require("./compact_sheet") end
local function quota(): any return require("./quota") end

-- `node` (lib/v_cold.luau V.line, compact_sheet.luau M.line) with what the agent
-- holds at the left end and what it runs on at the right. A note on the cache
-- took the model's place there; here it goes to the left.
function Bar.line(ctx: any, agent: any, node: any): any
	local p = node.p
	if p.label == nil then return node end
	local function named(a: any): string?
		return ModelRole.identity(ctx.model_roles, a.role_overrides, a.current_model, a.model_role, a.effort, a.effort_configured, ctx.model_cycle)
	end
	local model = named(agent)
	local size = if agent.context_total ~= nil and agent.context_total ~= "" then agent.context_total else nil
	local plain = if model ~= nil and size ~= nil then model .. " · " .. size else model or size
	p.label = p.label .. (if size ~= nil then " of " .. size else "")
		.. (if p.total ~= nil and p.total ~= "" and p.total ~= plain then " · " .. p.total else "")
	local picked = RoleSwitch.shown(agent, agent.pane)
	if picked ~= agent then agent, model = picked, named(picked) end
	-- The line says of the model only what the config does not; the tap area
	-- still needs a word.
	p.total = model or ModelRole.word(ctx.model_roles, agent.current_model, agent.model_role, ctx.model_cycle)
		or (if Menus.takes_compact(agent) then "model" else nil)
	p.role = "ar.context.bar" .. (if string.sub(p.role, -8) == ".neutral" then ".neutral" else "")
	return node
end

-- The tap areas, in one anchor after the line, which the history puts under its
-- pill (lib/v_history.luau V.card), and the Model panel's own anchor: Tern puts
-- a panel at the left edge of the node it hangs from.
function Bar.decorate(agent: any, out: { any })
	local holds = Menus.takes_compact(agent)
	local runs = holds or quota().available()
	for i, node in out do
		if type(node) == "table" and node.p ~= nil and node.p.key == "ctx" then
			local hits: { any } = {}
			local function hit(side: string, title: string)
				table.insert(hits, U.el("button", { key = side, class = "ar-cold-hit is-" .. side, title = title, actions = { click = "bar-open=" .. agent.pane .. ":" .. side } }))
			end
			if holds then hit("ctx", "Context") end
			if runs then hit("run", "Model") end
			if #hits > 0 then
				table.insert(out, i + 1, U.div("ar-cxr", nil, "ctxr"))
				table.insert(out, i + 2, U.div("ar-cold-anchor", hits, "cold"))
			end
			return
		end
	end
end

local function span(s: number): string
	return if s >= 3600 then string.format("%dh %dm", s // 3600, s % 3600 // 60) else string.format("%dm", math.max(1, s // 60))
end

-- A row that opens one of omp's own screens in the agent's pane. None while the
-- agent asks: the command would go to its question.
local function screen(agent: any, kids: { any }, name: string, label: string)
	if AfterDialog.waits(agent, "cmd") then return end
	table.insert(kids, U.el("button", { key = name, class = "cxp-row is-screen", title = "Opens /" .. name .. " in the agent's pane", actions = { click = "bar-screen=" .. agent.pane .. ":" .. name } },
		{ U.text("cxp-name", label, "t"), U.text("cxp-sub", "omp's /" .. name, "s") }))
end

local function holds(ctx: any, agent: any): { any }
	local ui = ctx.ui_root or ctx.ui
	local v, f = sheet().view(ctx, agent, "auto")
	if v == nil then return { U.text("cxp-sub", "No context to show", "none") } end
	local send, rows = nil, {}
	for _, r in v.rows do
		if r.base then send = r.cost end
		-- A tap outside leaves it as it is.
		if v.mode == "send" or not r.base then table.insert(rows, r) end
	end
	v.rows = rows
	local window = f.window or 1e6
	local kids: { any } = {
		U.div("cxp-top", { U.text("cxp-big", Cold.short(f.tokens) .. " of " .. Cold.short(window), "a"),
			U.text("cxp-big", if send ~= nil then "next send " .. Cold.money(send) else "", "b") }, "top"),
		U.meter(f.tokens, window),
	}
	if f.left ~= nil or f.cold then
		table.insert(kids, U.text("cxp-sub", if f.left ~= nil then "Cache warm for " .. span(f.left) else "Cache cold: the next send pays for all of it", "cache"))
	end
	if v.mode == "send" then
		-- The prices on the screen are those a pick runs at (V.drew).
		VCold.drew(ui, agent.pane, v.rows, true)
		local refused = VCold.refused(ui, agent.pane)
		if refused ~= nil then table.insert(v.notes, 1, refused) end
	end
	for i, note in v.notes do table.insert(kids, U.text("cxp-sub is-note", note, "n" .. i)) end
	local parts = sheet().rows(v)
	-- The sheet explains the choices.
	table.insert(parts[1].c, 1, U.el("button", { key = "info", class = "ar-info-b cxp-info", title = "About these choices", attrs = { ["aria-label"] = "About these choices" },
		actions = { click = "compact-open=" .. agent.pane .. ":auto" } }, { U.icon("info") }))
	for _, node in parts do table.insert(kids, node) end
	if v.mode == "now" and not v.pick.base then
		table.insert(kids, U.el("button", { key = "go", class = "cpx-go is-primary", actions = { click = v.pick.act } }, { U.text("cpx-go-t", "Compact with " .. v.pick.label, "t") }))
	end
	screen(agent, kids, "context", "What fills it…")
	return kids
end

-- One line for each role of omp's cycle: its model, what its provider has left
-- and what the next send costs there. The cache is one model's, so every other
-- role reads the whole context again. A session on a model that no role of the
-- cycle has (`/model`, `/switch`) leads the list with a line of its own.
local function roles(ctx: any, agent: any, moves: boolean): { any }
	local own = ModelRole.session_roles(ctx.model_roles, agent.role_overrides)
	local _, f = sheet().view(ctx, agent, "auto")
	if own == nil or f == nil then return {} end
	local pane = tostring(agent.pane)
	local now_on = ModelRole.current(own, agent.current_model, agent.model_role, ctx.model_cycle)
	local levels = agent.picks == true or OmpKeys.typeable(OmpKeys.read(agent.omp_keys or ctx.omp_keys).thinking) ~= nil
	local models = if type(f.d.catalog) == "table" and type(f.d.catalog.models) == "table" then f.d.catalog.models else {}
	-- An OpenAI summary only its own provider's models can read, and not on
	-- every API (the catalogue's `native`). Another model gets what it
	-- replaced, so a switch across that line changes the size: the current one
	-- is then a floor, or a ceiling on the way back.
	local c = Cold.compaction(agent.compaction)
	local reader, unread = if c ~= nil then c.reader else nil, c ~= nil and c.unread == true
	local now_key = Cold.model_key(agent.current_model) or f.key
	local now_model = models[now_key]
	-- The sign of `model`'s size against the current one: "" is the same size,
	-- nil is not known. With summaries of two providers (`mixed`) a model can
	-- read an older one, so only one that reads what the current does is known.
	local function sign(key: string, model: any): string?
		if reader == nil or (key == now_key and not moves) then return "" end
		local provider = string.match(key, "^[^/]+")
		if (c :: Cold.Compaction).mixed then
			if moves or type(now_model) ~= "table" or model.native == nil or model.native ~= now_model.native then return nil end
			return if model.native == false or provider == string.match(now_key, "^[^/]+") then "" else nil
		end
		local reads: boolean? = if provider == reader then model.native else false
		if reads == nil then return nil end
		return if reads ~= unread then "" elseif unread then "≤" else "≥"
	end
	local rows: { any } = {}
	local cycle = ModelRole.cycle(own, nil, nil, ctx.model_cycle)
	local NOW = ""
	if agent.current_model ~= nil and (now_on == nil or table.find(cycle, now_on) == nil) then table.insert(cycle, 1, NOW) end
	for _, role in cycle do
		local selector = if role == NOW then agent.current_model else own[role]
		local key, on = Cold.model_key(selector) or "", role == NOW or role == now_on
		local model = models[key]
		local bound: string? = if (on and not moves) or type(model) ~= "table" then "" else sign(key, model)
		local cost: number? = nil
		if on and f.warm and not moves then
			cost = Estimate.of("none", f.est).send
		elseif f.sized and bound ~= nil and type(model) == "table" and type(model.cost) == "table" then
			local rate = Estimate.miss(model, key, f.tokens, if string.match(key, "^anthropic/") then f.est.ttl else nil)
			cost = if rate ~= nil then rate * f.tokens else nil
		end
		-- A context that is smaller there, or of a size not known, can still fit.
		local small = not on and bound ~= nil and bound ~= "≤" and type(model) == "table" and type(model.window) == "number" and f.tokens > model.window
		local gap = on and role ~= NOW and levels and RoleSwitch.level_gap(own, role, agent.effort_configured) ~= nil
		local act: string? = if gap then "role-level=" .. pane .. ":" .. role elseif on then "bar-close"
			elseif small or string.match(selector, "^[%w%._:/%-]+$") == nil then nil else "role-switch=" .. pane .. ":" .. role
		local left, tone = quota().left(string.match(key, "^[^/]+"))
		local name = ModelRole.name(selector)
		local level = if role == NOW then ModelRole.level(agent.effort, agent.effort_configured) else select(2, ModelRole.split(selector))
		table.insert(rows, U.el("button", { key = if role == NOW then "now" else "role-" .. role, disabled = act == nil,
			class = "cxp-row" .. (if on then " is-on" else "") .. (if small then " is-off" else ""),
			title = if gap then "Put back " .. role .. "'s effort" elseif on then "Keep " .. name
				elseif bound == "≥" then name .. " · cannot read the last summary, so omp sends what it replaced"
				elseif bound == "≤" then name .. " · reads the last summary, so its context is smaller"
				elseif bound == nil then name .. " · the size of its context is not known"
				else name, attrs = { ["aria-pressed"] = tostring(on) },
			actions = if act ~= nil then { click = act } else nil }, {
			U.div("cxp-tick", if on then { U.icon("check") } else {}, "i"),
			U.text("cxp-name", if role == NOW then now_on or "now" else role, "r"),
			U.text("cxp-sub", string.gsub(name, "^claude%-", "") .. (if level ~= nil and string.find(name, ":", 1, true) == nil then ":" .. level else ""), "m"),
			U.text("cxp-left is-" .. (tone or "none"), if left ~= nil and not small then left .. "%" else "", "q"),
			U.text("cxp-cost" .. (if small then " is-word" else ""), if small then "too small" elseif cost ~= nil then (bound or "") .. Cold.money(cost) else "–", "c"),
		}))
	end
	return rows
end

local function runs(ctx: any, agent: any): { any }
	local ui = ctx.ui_root or ctx.ui
	local kids: { any } = quota().rows(ui, agent)
	if not Menus.takes_compact(agent) then return kids end
	-- A switch on its way to another model, whose cache is not this one's.
	local before = agent.current_model
	agent = RoleSwitch.shown(agent, agent.pane)
	local moves = agent.current_model ~= before
	local rows = roles(ctx, agent, moves)
	if #rows > 0 then
		table.insert(kids, U.div("cxp-cols", { U.text("", "role", "r"), U.text("cxp-left", "left", "q"), U.text("cxp-cost", "next send", "c") }, "cols"))
		table.insert(kids, U.div("cxp-rows", rows, "roles"))
	end
	screen(agent, kids, "model", "All models…")
	if Menus.takes_effort(agent, OmpKeys.read(agent.omp_keys or ctx.omp_keys)) then
		local set, levels = agent.effort_configured, {}
		for _, level in Menus.EFFORTS do
			table.insert(levels, U.el("button", { key = "level-" .. level, title = "Effort: " .. level,
				class = "cxp-level" .. (if level == set then " is-on" else ""),
				attrs = { ["aria-pressed"] = tostring(level == set) }, actions = { click = if level ~= set then "effort-set=" .. agent.pane .. ":" .. level else "bar-close" } },
				{ U.text("", if level == "medium" then "med" else level, "t") }))
		end
		table.insert(kids, U.div("cxp-levels", levels, "levels"))
	end
	local refused, held = ui.role_refused, AfterDialog.of(ui, agent.pane)
	if refused ~= nil and refused.pane == agent.pane then
		table.insert(kids, U.text("cxp-sub is-note is-bad", refused.text, "refused"))
	elseif held ~= nil then
		table.insert(kids, U.text("cxp-sub is-note", held.label .. " after you answer", "held"))
	elseif AfterDialog.waits(agent, "cmd") then
		table.insert(kids, U.text("cxp-sub is-note", "A pick runs after you answer the question", "waits"))
	end
	return kids
end

-- Rows that fit a small phone. A longer panel must scroll.
local PULL_ROWS = 7

-- `kids` for the head of the phone's sheet, or nil when they are too long. Tern
-- pulls a sheet only from its grabber and its head, where nothing scrolls, and
-- never from a button there (Tern 1.0.8, phone_sheet.rs `on_button`): so the
-- whole panel is the head, and each button another control.
local function pullable(kids: { any }): { any }?
	local rows, rings = 0, 0
	local function copy(node: any): any
		if type(node) ~= "table" or node.p == nil then return node end
		local out = table.clone(node)
		local p = node.p
		local class, role = p.class or "", if p.attrs ~= nil then p.attrs.role else nil
		if p.tag == "button" or role == "button" then
			if string.find(class, "^%w+%-row") ~= nil or string.find(class, "^%w+%-go") ~= nil then rows += 1 end
			if role == "button" then rings += 1 end
			p = table.clone(p)
			local attrs = if p.attrs ~= nil then table.clone(p.attrs) else {}
			local pressed = attrs["aria-pressed"]
			attrs.role = if pressed ~= nil then "option" else "menuitem"
			attrs["aria-selected"], attrs["aria-pressed"] = pressed, nil
			if p.disabled then attrs["aria-disabled"] = "true" end
			p.tag, p.attrs, p.disabled = "div", attrs, nil
			out.p = p
		end
		if node.c ~= nil then
			out.c = table.create(#node.c)
			for i, kid in node.c do out.c[i] = copy(kid) end
		end
		return out
	end
	local out = table.create(#kids)
	for i, kid in kids do out[i] = copy(kid) end
	-- A line holds five rings, and is as high as two rows.
	return if rows + 2 * (math.max(0, rings - 1) // 5) <= PULL_ROWS then out else nil
end

function Bar.close(ui: any)
	open[ui] = nil
end

-- The open panel. It closes with its card. `path`: the open card's node.
function Bar.layer(ctx: any, agent: any, path: string?): any?
	local ui = ctx.ui_root or ctx.ui
	local at = open[ui]
	if at == nil then return nil end
	if agent == nil or agent.pane ~= at.pane or path == nil or (at.side == "ctx" and not Menus.takes_compact(agent)) then
		open[ui] = nil
		return nil
	end
	local ctx_side = at.side == "ctx"
	local kids = if ctx_side then holds(ctx, agent) else runs(ctx, agent)
	local class = "cxp-side" .. (if ctx_side then " cpx-pop cpx-scroll" else if Menus.takes_compact(agent) then "" else " is-rings")
	local function frame(key: string, anchor: any, head: { any }?): any
		return U.node("overlay", { key = key, role = "ar.bar", anchor = anchor, size = "sm", head = "", ["end"] = if head ~= nil then "layer." .. key .. "." .. at.side else nil,
			modal = true, actions = { outside = "bar-close" } }, { U.div(class, head or kids, at.side) })
	end
	-- Over the line it nearly filled a phone, with no sign of how to close it
	-- (user, 2026-12-31). There it is Tern's bottom sheet, as the compaction
	-- sheet is, over a dimmed roster, and a pull from anywhere on it closes it.
	-- The Mac and the phone draw one tree, so it has both frames and each
	-- client's CSS hides one (cold.css); Tern gives a hidden modal no input.
	return U.node("col", nil, { frame("bar", { node = path .. (if ctx_side then ".ctx" else ".ctxr"), side = "above" }), frame("sheet", "center", pullable(kids)) })
end

-- `bar-open=<pane>:<ctx|run>`, `bar-close` and `bar-screen=<pane>:<command>`
-- (through the roster's `run`). It sees a role's, a level's and a compaction's
-- act too, and leaves them to the roster: true when the act was the bar's.
function Bar.act(roster: any, act: string, value: string?, run: (string, string?) -> ()): boolean
	local ui = roster.ui
	local pane_text, rest = string.match(value or "", "^(%d+):(.+)$")
	local pane = tonumber(pane_text)
	if act == "bar-open" then
		if pane ~= nil then
			open[ui] = { pane = pane, side = rest :: string }
			if rest == "run" then quota().open(ui, function() roster.cx:render() end) end
		end
	elseif act == "bar-close" then
		open[ui] = nil
	elseif act == "bar-screen" then
		open[ui] = nil
		if pane ~= nil and (rest == "context" or rest == "model") then
			run("cmd", value)
			run("jump", pane_text)
		end
	else
		local at = open[ui]
		if at ~= nil and at.pane == pane then
			if act == "compact-go" or act == "compact-pick" or act == "compact-open" or act == "role-switch" or act == "role-level" or act == "effort-set" then
				open[ui] = nil
			end
		end
		return false
	end
	return true
end

-- Esc closes the panel. True when it did.
function Bar.key(ui: any, key: any): boolean
	if open[ui] == nil or type(key) ~= "table" or key.name ~= "escape" then return false end
	open[ui] = nil
	return true
end

return Bar
