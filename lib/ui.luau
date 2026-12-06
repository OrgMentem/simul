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

-- Elements and nodes are built in Tern's wire shape (`{ k, p, c }`; an `el`
-- takes its tag in `p.tag`), the shape `tern.ui.el` and `tern.ui.node`
-- return, without those builders: a builder checks the whole subtree it is
-- given, so every level of the tree checked all of its nodes again, and on a
-- busy roster that was about half of each render. Tern still reads the view
-- the block returns. Tests' fake builders (`U.use`) keep building.

-- A generic element: `props` takes `class`, `key`, `text`, `title`, `attrs`
-- and `actions = { click = "<act>" }` (an act of the form "name=value" arrives
-- in the block's event as `act` and `value`).
function U.el(tag: string, props: { [string]: any }?, children: { any }?): any
	if builders ~= nil then return builders.el(tag, props, children) end
	local p: { [string]: any } = if props ~= nil then table.clone(props) else {}
	p.tag = tag
	return { k = "el", p = p, c = children }
end

-- A Tern node (`icon`, `kbd`, `editor`, …).
function U.node(kind: string, props: { [string]: any }?, children: { any }?): any
	if builders ~= nil then return builders.node(kind, props, children) end
	return { k = kind, p = props or {}, c = children }
end

function U.div(class: string, children: { any }?, key: string?): any
	return U.el("div", { class = class, key = key }, children)
end

function U.text(class: string, value: string, key: string?): any
	return U.el("span", { class = class, key = key, text = value })
end

-- A toggle's lit pill (base.css `.ar-pill`): the lit segment's first child.
-- Its motionKey stays the same whichever segment is lit, so the toggle's
-- layout transition (`U.slide`) glides it from the old segment's box to
-- the new one's. `toggle` names the toggle, so two toggles under one
-- transition never share a key. `off`: a toggle with nothing lit (the
-- phone's lane toggle in Projects, its projects toggle in Agents) keeps
-- its pill, see-through (`is-off`), so the pill fades out and back in by
-- CSS: as a node that came and went, Tern drew it at once on the phone.
function U.pill(toggle: string, off: boolean?): any
	return U.el("div", { key = "pill", class = "ar-pill" .. (if off then " is-off" else ""), motionKey = "pill:" .. toggle })
end

-- Turns a toggle's props into a layout transition that glides its pill, in
-- the lanes' 220 ms (v_lanes.luau GLIDE_MS). Tern skips the glide under
-- reduced motion and on a first render.
function U.slide(props: { [string]: any }): { [string]: any }
	props.transition, props.transitionMs = "layout", 220
	return props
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

-- The feed and transcript cap a prompt or stream message with a final ellipsis,
-- which leaves exactly `limit` code points: a longer text (a stream reply made
-- whole) is no cut. At the cap a literal ellipsis is indistinguishable from a cut.
function U.clipped(text: string, limit: number): boolean
	return #text >= limit and string.sub(text, -#"…") == "…" and utf8.len(text) == limit
end

-- Keep the text in one Markdown node so references, lists and fences share
-- one parser. Never let Run fall back to the roster pane's folder.
function U.md(text: string, key: string?, cwd: string?, cut: boolean?): any
	local folder = if not cut and Code.folder(cwd) then cwd else nil
	return U.div("ar-md", { ui().md(text, {
		cwd = folder,
		run = if folder == nil then false else nil,
		icons = true,
		head = "always",
	}) }, key)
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
-- A held glyph can fade in place; `rise` uses the send control's motion.
function U.wait_glyph(name: string, label: string, key: string?, rise: boolean?): any
	local class = if name == "send" or rise == true then "ar-wait" else "ar-wait is-held"
	return U.el("span", { key = key or "g", class = class, title = label, attrs = { ["aria-label"] = label } }, { U.icon(name) })
end

function U.wait_spinner(label: string, key: string?): any
	return U.el("span", { key = key or "wait", class = "ar-wait-spinner", title = label, attrs = { ["aria-label"] = label } }, {
		U.node("spinner", { style = "starburst", tone = "accent" }),
	})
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
	local kind = Mark.kind(settings, name)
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
-- one agent says its kind; totals of the lane keep the warning colour. An
-- agent in the working lane that does not work itself (it waits on an agent
-- that does, lib/links.luau) is `is-waits`: a ring, not the filled dot
-- (cards.css; user, 2026-11-30: the idle SPHERES lead showed the working dot).
function U.lane_class(lane: string, agent: C.Agent, palette: string?): string
	if U.waits(lane, agent) then
		return "is-waits"
	elseif lane ~= "needs" then
		return "is-" .. lane
	end
	return "is-needs is-t-" .. Palette.mark(palette, agent.reason).tone
end

-- Whether an agent in `lane` is there only because it waits on a working
-- agent: the working lane, while its own turn and handoff are over.
function U.waits(lane: string, agent: C.Agent): boolean
	return lane == "working" and agent.state ~= "working" and agent.handing_off == nil
end

-- An agent's mark in a row of marks that each stand for one agent (crew tabs
-- and lamps, the new-agent form): the lane is a dot (U.lane_class: filled,
-- ring, grey), and one that needs you shows its kind instead, the reason's
-- icon in its palette tone (Palette.mark; `hand` for a reason without one).
-- Dots say the lane, icons the kind, never both (user, 2026-11-30).
function U.lane_mark(lane: string, agent: C.Agent, palette: string?, class: string, key: string, title: string?): any
	if lane ~= "needs" then
		return U.el("span", { key = key, class = class .. " " .. U.lane_class(lane, agent, palette), title = title })
	end
	local mark = Palette.mark(palette, agent.reason)
	return U.el("span", { key = key, class = class .. " is-kind is-t-" .. mark.tone, title = title }, { U.icon(mark.icon or "hand") })
end

-- The cache line, a needs-you card's top edge (user, 2026-10-31 and
-- 2026-11-01): the context line's look for the prompt cache, its rail in place
-- of the card's top border. It fills to the share of the lifetime left. The
-- meter holds the time left under the end of the fill and the lifetime at the
-- right ("46m", "1h"), but lanes.css hides both on a card, so the line shows
-- no time; its title says it. Red in the last quarter, dimmer once the agent was seen (the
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
	local class = "ar-card-cache is-undo" .. (if left <= (ttl :: number) / 4 then " is-expiring" else "")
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
-- (ModelRole.identity) goes before the window at the right end.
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
