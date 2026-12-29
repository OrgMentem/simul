--!strict
-- Wire-shape builders shared by the Simul and Spheres views.

local LogoImage = require("./logo_image")

local U = {}

local builders: any = nil

-- Tests pass a fake with the same `el`, `node` and `md` functions.
function U.use(fake: any)
	builders = fake
end

function U.builders(): any
	return builders or (tern :: any).ui
end

-- Elements and nodes are built in Tern's wire shape (`{ k, p, c }`; an `el`
-- takes its tag in `p.tag`), the shape `tern.ui.el` and `tern.ui.node`
-- return, without those builders: a builder checks the whole subtree it is
-- given, so every level of the tree checked all of its nodes again, and on a
-- busy roster that was about half of each render. Tern still reads the view
-- the block returns. Tests' fake builders (`U.use`) keep building.

-- Tern takes `c` only as a list. Views write `{ a, if x then b else nil, c }`,
-- and that hole made the wire encoder send `c` as an object, which failed the
-- whole view ("`c` must be a list", 0.347.2 to 0.361.2: the model picker in
-- Settings). Returns `children`, or a copy without the holes.
local function list(children: { any }?): { any }?
	if children == nil then return nil end
	local count, top = 0, 0
	for i in children do
		count += 1
		if i > top then top = i end
	end
	if count == top then return children end
	local out = table.create(count)
	for i = 1, top do
		local child = children[i]
		if child ~= nil then table.insert(out, child) end
	end
	return out
end

-- A generic element: `props` takes `class`, `key`, `text`, `title`, `attrs`
-- and `actions = { click = "<act>" }` (an act of the form "name=value" arrives
-- in the block's event as `act` and `value`).
function U.el(tag: string, props: { [string]: any }?, children: { any }?): any
	local c = list(children)
	if builders ~= nil then return builders.el(tag, props, c) end
	local p: { [string]: any } = if props ~= nil then table.clone(props) else {}
	p.tag = tag
	return { k = "el", p = p, c = c }
end

-- A Tern node (`icon`, `kbd`, `editor`, …).
function U.node(kind: string, props: { [string]: any }?, children: { any }?): any
	local c = list(children)
	if builders ~= nil then return builders.node(kind, props, c) end
	return { k = kind, p = props or {}, c = c }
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

function U.icon(name: string): any
	return U.node("icon", { name = name })
end

-- An image as a mark: a project's tile or a sphere's logo.
function U.logo(blob: string): any
	return U.el("span", { class = "ar-ptile is-logo", key = "tile" }, { U.node("image", { blob = LogoImage.shown(blob) }) })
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

-- The caps of one KEYS row: one cap per key; a shift+letter row keeps its one
-- capital cap (role key-upper, C9).
function U.keycap(row: { keys: { string }, upper: boolean? }): any
	return U.node("kbd", { keys = row.keys, role = if row.upper then "key-upper" else nil })
end

export type ButtonOpts = { class: string?, caps: { keys: { string }, upper: boolean? }?, title: string? }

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

-- What Edit spheres and Kit show before the first sphere; no `act`: read only.
function U.first_sphere(act: string?): any
	return U.node("empty", { key = "first", role = "ar.native-empty", icon = "globe", title = "No spheres yet",
		text = "Group projects and choose what their agents load", variant = "center" },
		if act ~= nil then { U.button("new-sphere", "New sphere", act, { class = "is-primary" }) } else nil)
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

-- `starburst` marks an agent's turn. `braille` uses the accent while Simul
-- waits for a read, a save, a check or a reply on its way. Pass `pending`
-- when it marks an agent's work, in the same colour as the starburst.
function U.agent_spinner(key: string?): any
	return U.node("spinner", { key = key, style = "starburst", tone = "pending" })
end

function U.busy_spinner(tone: string?): any
	return U.node("spinner", { style = "braille", tone = tone or "accent" })
end

function U.wait_spinner(label: string, key: string?): any
	return U.el("span", { key = key or "wait", class = "ar-wait-spinner", title = label, attrs = { ["aria-label"] = label } }, {
		U.busy_spinner(),
	})
end

-- The failed glyph beside a failure line; `shake` while the failure is new.
function U.fail_glyph(shake: boolean, stamp: number?): any
	-- Keyed by the failure's stamp: a new failure is a new node, so its shake plays.
	return U.el("span", { key = "fail" .. (if stamp ~= nil then tostring(math.floor(stamp)) else ""), class = if shake then "ar-fail is-shake" else "ar-fail" }, { U.icon("x-circle") })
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

-- A step's copy (see `Step`), also the Edit spheres tour's. An icon before
-- a stop or comma sits close to it (tour.css `.ar-tour-ic.is-tight`).
function U.tour_body(parts: { any }, key: string?): any
	local kids: { any } = {}
	for i, part in parts do
		if type(part) == "string" then
			table.insert(kids, U.text("", part, "w" .. i))
		elseif part.icon ~= nil then
			local after = parts[i + 1]
			local tight = type(after) == "string" and string.match(after, "^[%.,;:]") ~= nil
			table.insert(kids, U.el("span", { key = "i" .. i, class = "ar-tour-ic" .. (if tight then " is-tight" else "") }, { U.icon(part.icon) }))
		else
			table.insert(kids, U.node("kbd", { key = "k" .. i, keys = part }))
		end
	end
	return U.div("ar-tour-b", kids, key or "body")
end

return U

