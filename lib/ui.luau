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
local Mark = require("./project_mark")
local Code = require("./code")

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

-- Where a text's code blocks belong: the agent's pane (0 for none), which
-- leads each icon's value so a double tap that lands on one still jumps
-- (Route.second_tap), and the folder a run uses.
export type CodeAt = { pane: number?, cwd: string? }

-- One closed fence as its own block (lib/code.luau): Tern draws the code, and
-- a head over it holds the language and the icon buttons. Copy is on every
-- block; run on a shell block of a usable folder. A copy pops a check in place
-- of its glyph (C11); a run's glyph breathes until the window acks it.
local function code_block(part: any, key: string, ctx: C.ViewCtx, at: CodeAt): any
	local id = Code.note(ctx.code_reg :: any, part, at.cwd)
	local value = tostring(at.pane or 0) .. ":" .. id
	local head: { any } = {}
	if part.lang ~= nil then
		table.insert(head, U.text("ar-code-lang", part.lang, "lang"))
	end
	local stamp = if ctx.copied ~= nil then ctx.copied["c" .. id] else nil
	local copy = U.ibutton("copy", "copy", "Copy the code", "code-copy=" .. value)
	if stamp ~= nil then
		-- Keyed by the stamp: a second copy pops again.
		copy.c = { U.el("span", { key = "ok" .. tostring(math.floor(stamp)), class = "ar-code-ok" }, { U.icon("check") }) }
		copy.p.title, copy.p.attrs = "Copied", { ["aria-label"] = "Copied" }
	end
	table.insert(head, copy)
	if Code.runs(part.lang, part.code, at.cwd) then
		local label = "Run in a new terminal tab in " .. (at.cwd :: string)
		local run = U.ibutton("run", "play", label, "code-run=" .. value)
		if ctx.code_runs ~= nil and ctx.code_runs[id] == true then
			-- On its way to the window: no click, the glyph breathes.
			run.p.actions = nil
			run.c = { U.wait_glyph("play", label) }
		end
		table.insert(head, run)
	end
	return U.el("div", { key = key, class = "ar-code" }, {
		U.el("div", { key = "h", class = "ar-code-head" }, head),
		U.el("div", { key = "b" }, { ui().md(part.fence) }),
	})
end

-- Agent text as Markdown. With `at`, each closed code fence is drawn by
-- `code_block` with copy and run icons (`ctx` gives their ids and feedback).
-- A text known to be cut (`cut`: its start or end is gone, or a fold shows
-- only its top) keeps Tern's own blocks: a fence there may be half of one,
-- or its close may be the cut. Otherwise the text is one Markdown node.
function U.md(text: string, key: string?, ctx: C.ViewCtx?, at: CodeAt?, cut: boolean?): any
	local parts = if ctx ~= nil and ctx.code_reg ~= nil and at ~= nil and not cut then Code.parts(text) else nil
	if parts == nil then
		return U.el("div", { class = "ar-md", key = key }, { ui().md(text) })
	end
	local kids: { any } = {}
	for i, part in parts do
		if part.code ~= nil then
			table.insert(kids, code_block(part, "c" .. i, ctx :: C.ViewCtx, at :: CodeAt))
		elseif string.find(part.md :: string, "%S") then
			table.insert(kids, U.el("div", { key = "m" .. i, class = "ar-md-part" }, { ui().md(part.md :: string) }))
		end
	end
	return U.el("div", { class = "ar-md", key = key }, kids)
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

-- A row's drag handle in a list with Tern's `drag` (the eye menu's layers,
-- the settings lists): Tern's `grip` icon in a span, since a drag starts
-- from neither a button nor a field (view-menu.css `.ar-grip`).
function U.grip(): any
	return U.el("span", { key = "grip", class = "ar-grip", attrs = { ["aria-hidden"] = "true" } }, { U.icon("grip") })
end

-- Feedback glyphs (user, 2026-11-09, C11: motion and icons, not words). The
-- words go to the title and accessible name; cards.css animates the classes.
-- Only a `send` rises while its act is on its way. Every other glyph waits in
-- place and only fades (`is-held`, the user 2026-11-19): a held `clock`, a
-- `stop` until the turn ends, a `revert` or `shrink` while the context changes.
function U.wait_glyph(name: string, label: string, key: string?): any
	local class = if name == "send" then "ar-wait" else "ar-wait is-held"
	return U.el("span", { key = key or "g", class = class, title = label, attrs = { ["aria-label"] = label } }, { U.icon(name) })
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

-- Encode the action in one focus-path segment, including any folder punctuation.
function U.action_field(class: string, act: string): any
	local key = string.gsub(act, "[^%w%-_=|:]", function(ch) return string.format("%%%02X", string.byte(ch)) end)
	return U.tap_field(class, "keep-" .. key)
end

-- A field owns a keep-typing tap. The focus handler dispatches its action;
-- there is deliberately no click action, which would also fire on the Mac.
function U.keep_tap(node: any, act: string): any
	node.p.class = (node.p.class or "") .. " ar-keep-control"
	if node.p.actions ~= nil then node.p.actions.click = nil end
	node.c = node.c or {}
	table.insert(node.c, U.action_field("ar-keep-tap", act))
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

function U.initial(label: string): string
	local start = string.find(label, "[%w\128-\255]") or 1
	return string.sub(label, start, (utf8.offset(label, 2, start) or (#label + 1)) - 1)
end

-- Colour belongs to the holder: the editor can preview its draft without changing settings.
function U.tile_color(name: string, settings: C.Settings?, base: number?): number
	local color = settings and settings.colors and settings.colors[name]
	return color or base or Model.color(name)
end

function U.mark(name: string, label: string?, kind: string, icon: string?, blob: string?): any?
	if name == "" then return nil end
	if kind == "file" then
		if blob ~= nil then
			return U.el("span", { class = "ar-ptile is-logo", key = "tile" }, { U.node("image", { blob = blob }) })
		end
		return U.el("span", { class = "ar-ptile is-logo is-missing", key = "tile", title = "No PNG to display" }, { U.icon("image") })
	elseif kind == "icon" then
		return U.el("span", { class = "ar-ptile is-symbol", key = "tile" }, { Mark.glyph(U, icon) })
	end
	local initial = U.initial(if label and label ~= "" then label else name)
	return U.el("span", { class = "ar-ptile", key = "tile" }, { U.text("ar-ptile-letter", initial) })
end

function U.tile(name: string, logos: { [string]: string }?, label: string?, settings: C.Settings?): any?
	local blob = logos and logos[name]
	local kind = Mark.kind(settings, name, blob)
	local icon = settings and settings.mark_icons and settings.mark_icons[name]
	return U.mark(name, label or C.project_label(settings, name), kind, icon, blob)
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

-- A lamp's lane class (`is-<lane>`), and for one agent that needs you its
-- reason's palette tone too (`is-t-<tone>`, rail.css): a mark that stands for
-- one agent says its kind; totals of the lane keep the warning colour.
function U.lane_class(lane: string, agent: C.Agent, palette: string?): string
	if lane ~= "needs" then
		return "is-" .. lane
	end
	return "is-needs is-t-" .. Palette.mark(palette, agent.reason).tone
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
-- (until cold, Simul restores the full context at the cache-read price); the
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
-- (C.Cache `undo_until`, which the window keeps only behind omp's idle
-- summary): the dashed stretch alone, running to cold, with the mark where
-- the compaction fell (`compacted_at`), so the dashes never pass it; nil
-- otherwise.
function U.undo_line(cache: C.Cache?, now: number, act: string?, moment: string?): any?
	if cache == nil or cache.undo_until == nil or cache.compacted_at == nil then
		return nil
	end
	local until_at = cache.undo_until :: number
	local left = until_at - now
	local ttl = cache.ttl
	if left <= 0 or ttl == nil or ttl <= 0 then
		return nil
	end
	local value = math.clamp(left / ttl, 0, 1)
	local at = math.clamp((until_at - (cache.compacted_at :: number)) / ttl, 0, 1)
	local props: { [string]: any } = { key = "line", role = "ar.cache", style = "bar", value = value, label = Model.age(left),
		parts = { { value = value, hatch = true } }, marks = { { at = at } },
		title = "Compacted while idle: its full context stays cached for " .. Model.age(left) .. "; a reply in Simul restores it first" }
	local kids = { U.node("meter", props) }
	if moment ~= nil then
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

-- The context line (user, 2026-10-31 and 2026-11-01): the open card's
-- context meter, between its text and its answer area, drawn the way omp
-- draws the line along its composer. It fills to the share of the context
-- window in use, with the percent above the end of the fill and the window at
-- the right ("41%", "1M"), and changes colour at the resolved steps from
-- its omp feed. Tern's own `meter` node (style `bar`) draws it and cards.css
-- gives it omp's look; with no context it is a plain rule. `model`
-- (ModelRole.label) goes before the window at the right end.
-- A neutral role suppresses Tern's own colour levels, including at 100%.
function U.context_line(context: number?, total: string?, model: string?, thresholds: C.ContextThresholds?): any
	local resolved = C.read_context_thresholds(thresholds)
	local shown = total
	if model ~= nil then
		shown = if total ~= nil and total ~= "" then model .. " · " .. total else model
	end
	local props: { [string]: any } = {
		key = "ctx",
		role = if resolved == nil then "ar.context.neutral" else "ar.context",
		style = "bar",
		thresholds = resolved or { warn = 1, bad = 1 },
		total = shown,
	}
	if context ~= nil then
		local value = math.clamp(context, 0, 1)
		local percent = math.floor(value * 100 + 0.5)
		props.value = value
		props.label = tostring(percent) .. "%"
		props.title = string.format("%d%% of its context window", percent)
		-- CSS uses the rendered text width to move the model before it collides.
		if model ~= nil then props.role = if resolved == nil then "ar.context.model.neutral" else "ar.context.model" end
	end
	return U.node("meter", props)
end

return U
