--!strict
-- Shared view helpers for the roster block (frozen before wave 2). Every view
-- builds its nodes through this module and never calls `tern.ui` itself, so
-- the class names stay the ones base.css styles, and view tests can swap the
-- builders: the Luau CLI keeps `_G` read-only, so a test cannot install a
-- global `tern`; it calls `U.use(fake)` instead (tests/helpers/fake_ui.luau).

local C = require("./contracts")
local Keys = require("./keys")
local Model = require("./model")
local Palette = require("./palette")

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

-- Machine errors can also follow a colon; keep their stored spelling and only
-- capitalise a standalone display. Never use this for paths or user text.
function U.sentence(value: string): string
	if string.match(value, "^omp[%s:’']") ~= nil or string.match(value, "^[a-z]") == nil then
		return value
	end
	return string.upper(string.sub(value, 1, 1)) .. string.sub(value, 2)
end

function U.plural_word(n: number, one: string, many: string): string
	return if n == 1 then one else many
end

function U.plural(n: number, one: string, many: string): string
	return tostring(n) .. " " .. U.plural_word(n, one, many)
end

-- Keep whitespace as supplied; the ellipsis takes the last character's place.
function U.clip(text: string, n: number): string
	if (utf8.len(text) or #text) <= n then
		return text
	end
	return string.sub(text, 1, (utf8.offset(text, n) or n) - 1) .. "…"
end


function U.icon(name: string): any
	return U.node("icon", { name = name })
end

function U.rec_star(): any
	return U.el("span", { key = "rec", class = "ar-ao-star" }, { U.icon("star") })
end

-- Whether a node holds a text field (`editor` or `input`).
local function holds_field(node: any): boolean
	if type(node) ~= "table" then
		return false
	end
	if node.k == "editor" or node.k == "input" or (node.k == "el" and node.p ~= nil and node.p.tag == "input") then
		return true
	end
	for _, child in node.c or {} do
		if holds_field(child) then
			return true
		end
	end
	return false
end

-- Gives `menu` (a right-click and touch-and-hold menu) to each of `children`
-- that holds no text field and has no menu of its own, in place of their
-- parent: Tern opens the innermost menu, so a menu on a field's ancestor
-- replaces the field's own (Paste) on the Mac, and on the iPhone a hold in
-- the field opened only that menu (user, 2026-11-04: "this broken copy
-- pop-up no paste option"). Returns `children`.
function U.menu_around_fields(children: { any }, menu: any): { any }
	for _, child in children do
		if type(child) == "table" and not holds_field(child) then
			local props = child.p or {}
			local actions = props.actions
			if actions == nil or actions.menu == nil then
				local merged = if actions ~= nil then table.clone(actions) else {}
				merged.menu = menu
				props.actions = merged
				child.p = props
			end
		end
	end
	return children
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

-- Feedback glyphs (user, 2026-11-09, C11: motion and icons, not words). The
-- words go to the title and accessible name; cards.css animates the classes.
-- A glyph that breathes while its act is on its way.
function U.wait_glyph(name: string, label: string, key: string?): any
	return U.el("span", { key = key or "g", class = "ar-wait", title = label, attrs = { ["aria-label"] = label } }, { U.icon(name) })
end

-- The failed glyph beside a failure line; `shake` while the failure is new.
function U.fail_glyph(shake: boolean, stamp: number?): any
	-- Keyed by the failure's stamp: a new failure is a new node, so its shake plays.
	return U.el("span", { key = "fail" .. (if stamp ~= nil then tostring(math.floor(stamp)) else ""), class = if shake then "ar-fail is-shake" else "ar-fail" }, { U.icon("x-circle") })
end

-- Whether something happened a moment ago (epoch s): the one-shot classes
-- play only for what changed within this window, so a reload plays nothing.
function U.fresh(now: number, at: number?): boolean
	return at ~= nil and now - at >= 0 and now - at <= 3
end

-- A check that pops on the row a copy came from, then fades by itself
-- (cards.css `ar-copied`); the roster drops the node a moment later.
function U.copied_mark(stamp: number): any
	-- Keyed by the copy's stamp: a second copy is a new node, so the pop plays again.
	return U.el("span", { key = "copied" .. tostring(math.floor(stamp)), class = "ar-copied", title = "Copied", attrs = { ["aria-label"] = "Copied" } }, { U.icon("check") })
end

-- An empty editor over a tap target. Both keys belong to focus routes, so
-- callers keep their existing wrapper key and the editor stays `editor`.
function U.tap_field(class: string, key: string): any
	return U.div(class, { U.node("editor", { key = "editor", text = "", placeholder = "" }) }, key)
end

-- A field owns a keep-typing tap. The focus handler dispatches its action;
-- there is deliberately no click action, which would also fire on the Mac.
-- Escape punctuation in values so each action stays one keyed path segment.
function U.keep_tap(node: any, act: string): any
	local key = string.gsub(act, "[^%w%-_=|:]", function(ch) return string.format("%%%02X", string.byte(ch)) end)
	node.p.class = (node.p.class or "") .. " ar-keep-control"
	if node.p.actions ~= nil then node.p.actions.click = nil end
	node.c = node.c or {}
	table.insert(node.c, U.tap_field("ar-keep-tap", "keep-" .. key))
	return node
end

-- One field behind the content catches drags from text and gaps. Existing
-- children keep their keys; callers include the permanent `inner` in paths.
function U.keep_scroll(class: string, children: { any }, key: string, active: boolean?): any
	local inner = {}
	for _, child in children do table.insert(inner, child) end
	table.insert(inner, U.tap_field("ar-keep-back", "keep-stay"))
	return U.div(class .. (if active then " ar-keep-active" else ""), { U.div("ar-keep-inner", inner, "inner") }, key)
end

-- A project's mark (user, 2026-11-01: "would be nice if it showed the logo of
-- each project"): its logo, the PNG whose path the settings give for the
-- project (`logos` holds the blob ids the roster made, ctx.logos), else the
-- first letter or digit of its name as written, on a 20 px tile whose colour
-- the parent's `is-c<n>` gives. Never a dot: a dot is an agent's lamp. The
-- unknown project ("") has none. The projects view's card headers, the
-- new-agent form's project cards and the agents view's card headers use it.
function U.tile(name: string, logos: { [string]: string }?): any?
	if name == "" then
		return nil
	end
	local blob = if logos ~= nil then logos[name] else nil
	if blob ~= nil then
		return U.el("span", { class = "ar-ptile is-logo", key = "tile" }, { U.node("image", { blob = blob }) })
	end
	return U.text("ar-ptile", string.match(name, "%w") or string.sub(name, 1, 1), "tile")
end

export type Tone = "warn" | "bad" | "ok"

-- The tag of an agent of another Tern window (the `all_windows` setting): the
-- window's number, or `main`. Nil for an agent of this window.
function U.window_tag(window: string?): any?
	if window == nil then
		return nil
	end
	return U.el("span", {
		class = "ar-chip ar-card-win",
		key = "window",
		text = if string.match(window, "^%d+$") ~= nil then "w" .. window else window,
		title = "This agent is in window " .. window,
	})
end

function U.chip(label: string, tone: Tone?, key: string?): any
	return U.el("span", { class = "ar-chip" .. (if tone then " is-" .. tone else ""), key = key, text = label })
end

-- A state lamp. A working agent shows Tern's own spinner, as omp's working
-- row does (`starburst` in the accent colour); idle is a plain dot; parked and
-- exited are rings.
function U.lamp(state: string): any
	if state == "working" then
		return U.node("spinner", { style = "starburst", tone = "accent" })
	end
	return U.el("span", { class = "ar-lamp is-" .. state })
end

-- A reason's mark (Palette.mark's `icon`): the icon in a span of `class`, or
-- a plain dot (`is-dot`) when it has none.
function U.mark_icon(name: string?, class: string, key: string?): any
	if name == nil then
		return U.el("span", { class = class .. " is-dot", key = key })
	end
	return U.el("span", { class = class, key = key }, { U.icon(name) })
end

-- Why an agent is where it is: an icon and Model.reason_label, in the tone
-- and icon of the palette (lib/palette.luau). nil when the agent has no
-- reason.
function U.reason(agent: C.Agent, palette: string?): any?
	local label = Model.reason_label(agent)
	if label == nil then
		return nil
	end
	local mark = Palette.mark(palette, agent.reason)
	return U.el("span", { class = "ar-reason is-t-" .. mark.tone }, {
		U.mark_icon(mark.icon, "ar-reason-i"),
		U.text("ar-reason-l", label),
	})
end

-- The cache line, a needs-you card's top edge (user, 2026-10-31 and
-- 2026-11-01): the context line's look for the prompt cache, its rail in place
-- of the card's top border. It fills to the share of the lifetime left, with
-- the time left under the end of the fill and the lifetime at the right
-- ("46m", "1h"), red in the last quarter, dimmer once the agent was seen (the
-- bar's rule). Tern's `meter` node draws it, in a wrapper that carries the
-- state (cards.css); from FULL_LINE on, the time left sits where the lifetime
-- would, so the lifetime gives way (`is-full`), as the context line's window
-- does at its bad level. Nil while the cache is unknown or cold
-- (`Model.cache_line`). `act` makes the line part of its card's tap area (the
-- header's act), so a tap on a card's top edge is never lost.
--
-- omp's idle compaction (lib/idle.luau) splits the fill in the meter's own
-- parts: the stretch from its compaction point to cold is dashed (cards.css),
-- the rest solid, and the meter's mark stands at the point. The colour stays
-- the line's: it says how close cold is, which is still what a reply costs
-- (until cold, Radar restores the full context at the cache-read price); the
-- dashes say which context a reply finds there, the full context cached
-- behind a summary. After the compaction the dashed stretch goes on alone
-- until cold (U.undo_line), and `moment` (Idle.moment) makes omp's
-- compaction icon spring from the mark once.
local FULL_LINE = 0.85

-- The moment omp compacts: its icon springs from the mark once; `key` names
-- that compaction, so a later render does not play it again.
local function spark(at: number, key: string): any
	return U.div("ar-spark-at " .. Model.width_class(at), { U.div("ar-spark", { U.icon("context.compaction") }, "s") }, "spark-" .. key)
end

function U.cache_line(cache: C.Cache?, now: number, act: string?, moment: string?): any?
	local line = Model.cache_line(cache, now)
	if line == nil then
		return U.undo_line(cache, now, act, moment)
	end
	local class = "ar-card-cache"
	if line.tone == "expiring" then
		class ..= " is-expiring"
	end
	if line.value >= FULL_LINE then
		class ..= " is-full"
	end
	if cache ~= nil and cache.seen then
		class ..= " is-seen"
	end
	local title = if line.lifetime ~= nil
		then string.format("Prompt cache: %s left of %s", line.left, line.lifetime)
		else string.format("Prompt cache: %s left", line.left)
	local props: { [string]: any } = { key = "line", role = "ar.cache", style = "bar", value = line.value, label = line.left, total = line.lifetime }
	local c = line.compacts
	if c ~= nil then
		title ..= string.format("; omp compacts it while idle at %s left, then keeps its full context cached until cold", line.compacts_left or "?")
		props.parts = if line.value > c then { { value = c, hatch = true }, { value = line.value - c } } else { { value = line.value, hatch = true } }
		props.marks = { { at = c } }
	end
	props.title = title
	return U.el("div", { class = class, key = "cache", actions = if act ~= nil then { click = act } else nil }, { U.node("meter", props) })
end

-- After omp's idle compaction, while the full context is still cached
-- (cache.State `undo_until`): the dashed stretch alone, running to cold, with
-- the mark where the compaction fell (Idle.lead: a 1-hour line's 365 s); nil
-- otherwise.
function U.undo_line(cache: C.Cache?, now: number, act: string?, moment: string?): any?
	if cache == nil or cache.undo_until == nil then
		return nil
	end
	local left = (cache.undo_until :: number) - now
	local ttl = cache.ttl
	if left <= 0 or ttl == nil or ttl <= 0 then
		return nil
	end
	local value = math.clamp(left / ttl, 0, 1)
	local lead = require("./idle").lead(ttl)
	local at = if lead ~= nil then lead / (ttl :: number) else nil
	local props: { [string]: any } = { key = "line", role = "ar.cache", style = "bar", value = value, label = Model.age(left),
		parts = { { value = value, hatch = true } }, marks = if at ~= nil then { { at = at } } else nil,
		title = "Compacted while idle: its full context stays cached for " .. Model.age(left) .. "; a reply in Radar restores it first" }
	local kids = { U.node("meter", props) }
	if at ~= nil and moment ~= nil then
		table.insert(kids, spark(at, moment))
	end
	local class = "ar-card-cache is-undo" .. (if left <= (ttl :: number) / 4 then " is-expiring" else "") .. (if cache.seen then " is-seen" else "")
	return U.el("div", { class = class, key = "cache", actions = if act ~= nil then { click = act } else nil }, kids)
end

-- A progress bar for done of total.
function U.meter(done: number, total: number): any
	local fill = if total > 0 then math.clamp(done / total, 0, 1) else 0
	return U.el("div", { class = "ar-meter" }, { U.el("div", { class = "ar-meter-fill " .. Model.width_class(fill) }) })
end

-- The window in tokens from omp's short form of it ("100K", "1M", "1.5M":
-- Feed.compact, omp's formatNumber; the fixture writes "200k"); nil for
-- anything else.
function U.window_tokens(total: string?): number?
	if total == nil then
		return nil
	end
	local n, unit = string.match(string.upper(total), "^(%d+%.?%d*)([KMB]?)$")
	local x = tonumber(n)
	if x == nil then
		return nil
	end
	return x * (if unit == "K" then 1e3 elseif unit == "M" then 1e6 elseif unit == "B" then 1e9 else 1)
end

-- omp's own colour steps for its composer meter (omp tui
-- `chrome/context-thresholds.ts`, `getContextMeterThresholds`): warning from
-- 50 % or 150K tokens, error from 90 % or 500K tokens, whichever comes first.
-- Radar used fixed 70 % and 85 % until 0.106.0, so a 1M window stayed calm at
-- 40 % (400K tokens) while omp's own line was already orange (user,
-- 2026-11-13: "make sure radar shows accurate ctx indicator").
function U.context_thresholds(total: string?): { warn: number, bad: number }
	local window = U.window_tokens(total)
	local function share(percent: number, tokens: number): number
		if window == nil or window <= 0 then
			return percent
		end
		return math.min(percent, tokens / window)
	end
	return { warn = share(0.5, 150000), bad = share(0.9, 500000) }
end

-- The context line (user, 2026-10-31 and 2026-11-01): the open card's
-- context meter, between its text and its answer area, drawn the way omp
-- draws the line along its composer. It fills to the share of the context
-- window in use, with the percent above the end of the fill and the window at
-- the right ("41%", "1M"), and changes colour at omp's own steps
-- (U.context_thresholds). Tern's own `meter` node (style `bar`) draws it and
-- cards.css gives it omp's look; with no context it is a plain rule. `model`
-- (ModelRole.label) goes before the window at the right end
-- (`claude-opus-5-5 · slow · 1M`).
function U.context_line(context: number?, total: string?, model: string?): any
	local shown = total
	if model ~= nil then
		shown = if total ~= nil and total ~= "" then model .. " · " .. total else model
	end
	local props: { [string]: any } = {
		key = "ctx",
		role = "ar.context",
		style = "bar",
		thresholds = U.context_thresholds(total),
		total = shown,
	}
	if context ~= nil then
		local value = math.clamp(context, 0, 1)
		local percent = math.floor(value * 100 + 0.5)
		props.value = value
		props.label = tostring(percent) .. "%"
		props.title = string.format("%d%% of its context window", percent)
		-- A meter takes no class, so the role tells cards.css where the model
		-- goes: the room right of the percent, or left of it past half.
		if model ~= nil then props.role = if value > 0.5 then "ar.context.model.left" else "ar.context.model" end
	end
	return U.node("meter", props)
end

return U
