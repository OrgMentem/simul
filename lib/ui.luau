--!strict
-- Shared view helpers for the roster block (frozen before wave 2). Every view
-- builds its nodes through this module and never calls `tern.ui` itself, so
-- the class names stay the ones base.css styles, and view tests can swap the
-- builders: the Luau CLI keeps `_G` read-only, so a test cannot install a
-- global `tern`; it calls `U.use(fake)` instead (tests/helpers/fake_ui.luau).

local C = require("./contracts")
local Model = require("./model")
local Palette = require("./palette")
local Mark = require("./project_mark")
local Code = require("./code")
local Directives = require("./md_directives")
local Steps = require("./steps")

local U = require("./view_ui")
local require = require("./once")(function(path: string): any return (require(path)) end)



-- Keep whitespace as supplied; the ellipsis takes the last character's place.
function U.clip(text: string, n: number): string
	if (utf8.len(text) or #text) <= n then
		return text
	end
	return string.sub(text, 1, (utf8.offset(text, n) or n) - 1) .. "…"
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

-- A hidden link to each picture file Markdown `text` names, beside its node.
-- A phone or a browser reads such a file from the Mac, but Tern 1.0.3 only
-- queues the read: the picture pulses until some other file answer from the
-- Mac arrives. Tern asks the Mac about each new link to a path as it draws
-- it, hidden or not, and that answer starts the queued reads. nil without one.
function U.picture_wake(text: string): any?
	local spans: { any } = {}
	for _, path in Code.pictures(text) do
		table.insert(spans, { t = ".", href = path })
	end
	return if #spans > 0 then U.div("ar-pw", { U.node("text", { key = "t", spans = spans }) }, "wake") else nil
end

-- Keep the text in one Markdown node so references, lists and fences share
-- one parser. Path spans resolve under the node's `cwd`, a cut text's too; link
-- and image destinations are written in full (Code.paths). Run never falls back
-- to the roster pane's folder and never runs a cut text. omp's `:::` blocks take
-- Tern's syntax (Directives.tern). `away`: `cwd` is a folder of another host,
-- so nothing runs here, and base.css hides each picture (Tern draws every one, an
-- `<img>` too, in a `.md-img`): its path names another file on this machine.
function U.md(text: string, key: string?, cwd: string?, cut: boolean?, away: boolean?): any
	local folder = if Code.folder(cwd) then cwd else nil
	local runs = folder ~= nil and not cut and not away
	local md = Code.paths(Directives.tern(text), cwd)
	local kids: { any } = { U.builders().md(if runs then Code.path_runs(md) else md, {
		cwd = folder,
		run = if runs then nil else false,
		icons = true,
		head = "always",
	}) }
	local wake = if away then nil else U.picture_wake(md)
	if wake ~= nil then
		table.insert(kids, wake)
	end
	return U.div(if away then "ar-md is-away" else "ar-md", kids, key)
end

-- What `agent` wrote or got. The paths of one on another host keep its own
-- folder: without one Tern would look in the roster pane's.
function U.agent_md(agent: C.Agent, text: string, key: string?, cut: boolean?): any
	return U.md(text, key, agent.cwd, cut, agent.remote ~= nil)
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


-- Colour belongs to the holder: the editor can preview its draft without changing settings.
function U.tile_color(name: string, settings: C.Settings?, base: number?): number
	local color = settings and settings.colors and settings.colors[name]
	return color or base or Model.color(name)
end

function U.mark(name: string, label: string?, kind: string, icon: string?, blob: string?): any?
	if name == "" then return nil end
	if kind == "file" or (kind == "auto" or kind == "sphere") and blob ~= nil then
		if blob ~= nil then return U.logo(blob) end
		return U.el("span", { class = "ar-ptile is-logo is-missing", key = "tile", title = "No image to display" }, { U.icon("image") })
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

-- The star of an agent's work (U.work): Tern's `starburst` spinner, or, while
-- the agent only waits, the same star held still (`ar-still`, cards.css).
function U.star(work: string): any
	return if work == "waits" then U.el("span", { class = "ar-still" }, { U.agent_spinner() }) else U.agent_spinner()
end

-- A state lamp. A working agent shows Tern's `starburst` spinner, as omp's
-- working row does; idle is a plain dot; parked and exited are rings.
function U.lamp(state: string): any
	if state == "working" then
		return U.agent_spinner()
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
-- agent in the working lane that only waits (U.waits) is `is-waits`: a ring,
-- not the filled dot (cards.css).
function U.lane_class(lane: string, agent: C.Agent, palette: string?): string
	if U.waits(lane, agent) then
		return "is-waits"
	elseif lane ~= "needs" then
		return "is-" .. lane
	end
	return "is-needs is-t-" .. Palette.mark(palette, agent.reason).tone
end

-- What an agent's program does: a parked one (its pane is in no tab) runs on.
function U.activity(agent: C.Agent): C.State
	return if agent.state == "parked" then agent.parked_state or "parked" else agent.state
end

-- Whether an agent in `lane` only waits: in the working lane, its turn runs a
-- `wait` call while no subagent of its own works, or its turn and handoff are
-- over and it waits on a working agent (lib/links.luau).
function U.waits(lane: string, agent: C.Agent): boolean
	if lane ~= "working" or agent.handing_off ~= nil then return false end
	if U.activity(agent) ~= "working" then return true end
	local waits = Steps.waiting(agent.step, agent.tool)
	return waits ~= nil and not Steps.helped(waits)
end

-- The state a dot that counts agents shows (crew lamps, project dots;
-- `is-<state>`, cards.css): the lane, except `waits` (U.waits) and, in needs
-- you, `done`: a finished turn that asks for nothing. A turn whose reason is
-- not known yet stays `needs`.
function U.dot_state(lane: string, agent: C.Agent): string
	if lane == "needs" and agent.reason ~= nil and agent.reason.kind == "done" then return "done" end
	return if U.waits(lane, agent) then "waits" else lane
end

-- What an agent's star says: "works" (it moves), "waits" (it stands still) or
-- nil (no star). A crew's root stands in its crew's lane, so its own counts.
function U.work(agent: C.Agent): string?
	if U.waits(agent.own_lane or agent.lane, agent) then return "waits" end
	return if U.activity(agent) == "working" or agent.handing_off ~= nil then "works" else nil
end

-- An agent's mark in a row of marks that each stand for one agent (crew tabs,
-- the new-agent form): the lane is a dot (U.lane_class: filled,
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
		local with = if cache ~= nil and cache.compacts_with ~= nil then require("./commands").method_label(cache.compacts_with) else "its idle compaction"
		title ..= string.format("; omp runs %s while idle at %s left, then keeps its full context cached until cold", with, line.compacts_left or "?")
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
