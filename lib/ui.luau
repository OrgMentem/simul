--!strict
-- Shared view helpers for the roster block (frozen before wave 2). Every view
-- builds its nodes through this module and never calls `tern.ui` itself, so
-- the class names stay the ones base.css styles, and view tests can swap the
-- builders: the Luau CLI keeps `_G` read-only, so a test cannot install a
-- global `tern`; it calls `U.use(fake)` instead (tests/helpers/fake_ui.luau).

local C = require("./contracts")
local Keys = require("./keys")
local Model = require("./model")

local U = {}

local builders: any = nil

-- Tests pass a fake with the same `el`, `node` and `md` functions.
function U.use(fake: any)
	builders = fake
end

local function ui(): any
	return builders or (tern :: any).ui
end

-- A generic element: `props` takes `class`, `key`, `text`, `title`, `attrs`
-- and `actions = { click = "<act>" }` (an act of the form "name=value" arrives
-- in the block's event as `act` and `value`).
function U.el(tag: string, props: { [string]: any }?, children: { any }?): any
	return ui().el(tag, props, children)
end

-- A Tern node (`icon`, `kbd`, `editor`, …).
function U.node(kind: string, props: { [string]: any }?, children: { any }?): any
	return ui().node(kind, props, children)
end

function U.div(class: string, children: { any }?, key: string?): any
	return U.el("div", { class = class, key = key }, children)
end

function U.text(class: string, value: string, key: string?): any
	return U.el("span", { class = class, key = key, text = value })
end

function U.icon(name: string): any
	return U.node("icon", { name = name })
end

-- Agent text as Markdown. base.css hides the Run button of its code blocks:
-- agent text must never run a command with one click.
function U.md(text: string, key: string?): any
	return U.el("div", { class = "ar-md", key = key }, { ui().md(text) })
end

-- The caps of one KEYS row: one cap per key; a shift+letter row keeps its one
-- capital cap (role key-upper, C9).
function U.keycap(row: Keys.Key): any
	return U.node("kbd", { keys = row.keys, role = if row.upper then "key-upper" else nil })
end

export type ButtonOpts = { class: string?, caps: Keys.Key?, title: string? }

-- A text button. `act` nil leaves it inert (it keeps its place). `opts.class`
-- adds `is-primary`, `is-danger` or `is-off`; `opts.caps` shows the KEYS row
-- that also triggers it.
function U.button(key: string, label: string, act: string?, opts: ButtonOpts?): any
	local o: ButtonOpts = opts or {}
	local children = { U.text("ar-btn-l", label) }
	local caps = o.caps
	if caps ~= nil then
		table.insert(children, U.keycap(caps))
	end
	local extra = o.class
	return U.el("button", {
		key = key,
		class = if extra ~= nil then "ar-btn " .. extra else "ar-btn",
		title = o.title,
		actions = if act then { click = act } else nil,
	}, children)
end

-- An icon-only button; `label` is its title and accessible name.
function U.ibutton(key: string, icon: string, label: string, act: string?, class: string?): any
	return U.el("button", {
		key = key,
		class = "ar-ibtn" .. (if class then " " .. class else ""),
		title = label,
		attrs = { ["aria-label"] = label },
		actions = if act then { click = act } else nil,
	}, { U.icon(icon) })
end

export type Tone = "warn" | "bad" | "ok"

function U.chip(label: string, tone: Tone?, key: string?): any
	return U.el("span", { class = "ar-chip" .. (if tone then " is-" .. tone else ""), key = key, text = label })
end

-- A state lamp (working is the accent colour; parked and exited are rings).
function U.lamp(state: string): any
	return U.el("span", { class = "ar-lamp is-" .. state })
end

-- A project's colour dot (Model.color).
function U.dot(color: number): any
	return U.el("span", { class = "ar-dot is-c" .. tostring(color) })
end

-- The reason glyphs of plan 3.1.
U.GLYPH = {
	dialog = "◇",
	waiting = "⏸",
	failed = "✕",
	blocked = "◷",
	asks = "?",
	offers = "→",
	done = "✓",
	unsure = "?",
	finished = "•",
	loop_stopped = "⇄",
	loop = "⇄",
} :: { [string]: string }

-- Why an agent is where it is: a glyph and Model.reason_label. nil when the
-- agent has no reason and no loop.
function U.reason(agent: C.Agent): any?
	local label = Model.reason_label(agent)
	if label == nil then
		return nil
	end
	local kind = if agent.reason then agent.reason.kind else "loop"
	local class = "ar-reason"
	if kind == "failed" then
		class ..= " is-failed"
	elseif kind == "unsure" or kind == "finished" then
		class ..= " is-unsure"
	end
	return U.el("span", { class = class }, {
		U.text("ar-reason-i", U.GLYPH[kind] or "•"),
		U.text("ar-reason-l", label),
	})
end

-- The cache clock with the bar's rule (Model.clock): its fill drains with the
-- time left; expiring is red and a seen agent's clock is faded. Nil once the
-- cache is cold: there is nothing left to save.
function U.clock(cache: C.Cache?, now: number): any?
	local fill, tone = Model.clock(cache, now)
	if tone == "cold" then
		return nil
	end
	local class = "ar-clock"
	if tone == "expiring" then
		class ..= " is-expiring"
	end
	if cache ~= nil and cache.seen then
		class ..= " is-seen"
	end
	return U.el("div", { class = class }, { U.el("div", { class = "ar-clock-fill " .. Model.width_class(fill) }) })
end

-- A progress bar for done of total.
function U.meter(done: number, total: number): any
	local fill = if total > 0 then math.clamp(done / total, 0, 1) else 0
	return U.el("div", { class = "ar-meter" }, { U.el("div", { class = "ar-meter-fill " .. Model.width_class(fill) }) })
end

-- The context chip: hidden below THRESHOLD.context_warn, muted from it, red
-- from context_bad (omp auto-compacts there). The warning colour stays for needs-you only.
function U.context(context: number?): any?
	if context == nil or context < C.THRESHOLD.context_warn then
		return nil
	end
	local label = string.format("%d%% context", math.floor(context * 100 + 0.5))
	return U.chip(label, if context >= C.THRESHOLD.context_bad then "bad" else nil)
end

return U
