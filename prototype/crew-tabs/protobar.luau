--!strict
-- PROTOTYPE BAR (template; skill://tern-plugins/prototype-bar.md). Copy this
-- file and protobar.css unchanged into a plugin's `prototype/<topic>/` folder.
--
-- A bar at the foot of a block for judging design prototypes in a sandbox:
--   left   a tag: the prototype's name, then this sandbox's NAME when the two
--          differ, so the windows of one prototype (a fork in a worktree)
--          read apart; a phone shows the NAME alone
--          the design switcher: ‹ letter name info ›   (keys [ and ])
--   right  the device switcher: phone · typing · side · narrow · mac · full
--          (keys { and }), the block's real room, and light/dark
-- Phone devices put the sandbox window in Tern's phone shell (`ctl phone on`:
-- the iOS app's top bar and home indicator, no status line); Mac devices take
-- it out. The window grows by the bar's own height, so the block gets the
-- room it would have on that device without the bar. The bar reads the
-- window's state back after every change and on every resize: the lit chip
-- and the readout are what the window IS, not what was asked (a screen too
-- small for `full` shows the clamped size in the warning colour).
--
-- Safety: the bar renders only in a tern-sandbox window (TERN_CONFIG_DIR under
-- /tmp/tern-sandbox), so a stray merge never shows it in a real Tern, and
-- every window call goes to that sandbox's own control socket.
--
-- A built-in Spotlight tour starts on first use, including design 0. It
-- explains the bar, the fixture block, and only the optional parts present.
-- → / ⏎ advance, ← goes back, and Esc ends the tour; the bar's normal keys
-- keep working. Done, Skip and Esc save {"version":1} with tern.fs at
-- ${XDG_STATE_HOME:-~/.local/state}/tern-plugin-kit/onboarding.json, outside
-- the disposable sandbox. The help button at the far right ("Show the tour
-- again") clears that stamp and restarts the tour. No extra plugin wiring:
-- the scrim and cards all render inside Bar.render's node. Keep the bar
-- outside body scrollers, as the last thing the block draws: the last child
-- of the root column, or, when the view returns a `dock`, under the dock
-- (Bar.dock). Tern draws the dock region below `main`, so a bar in `main`
-- would sit between the plugin's foot row and its dock hints.
--
-- Use (block half):
--   local Bar = require("./prototype/<topic>/protobar")
--   Bar.setup({ name = "new-agent", kv = "proto_newagent", default = "composer",
--     designs = { { key = "now", letter = "0", label = "today's form" }, … } })
--   view:   local bar = Bar.render(rerender); if bar then table.insert(root_children, bar) end  -- last child of the root column; nil outside a sandbox
--           a view with a dock region: view.dock = Bar.dock(view.dock, rerender) instead  -- the dock, then the bar
--   event:  if Bar.act(ev.act, ev.value, rerender) then … end                   -- acts start with "tpb-"
--   key:    if no field has the keys and Bar.key(key, rerender) then return true end
--   resize: Bar.resized(rerender)                                               -- in the block's resize hook
--   design: Bar.design() → the design key to draw
--   replay (optional): Bar.setup({ …, replay = function(rerender) … end }) adds a
--           ↺ button after the design switcher (key \) that starts the
--           prototype's scenario again, so a demo can be watched again
--   second (optional): Bar.setup({ …, second = { name = "radius", kv = "proto_x_radius",
--           default = "r0", designs = { … } } }) adds a second switcher after the
--           first (keys - and =; on the phone its letter alone, a tap cycles it)
--           for an axis that combines with every design (a radius scale beside
--           selection styles). Bar.second() → its key.
-- `rerender` is function() cx:render() end (keep the block's cx).
-- Window half (optional palette commands): Bar.commands().

local P = {}

export type Design = { key: string, letter: string?, label: string? }
export type Device = { id: string, label: string, icon: string, w: number, h: number, phone: boolean, home: number, turn: boolean? }
export type Axis = { name: string, kv: string, default: string?, designs: { Design } }

-- The bar's height in px; protobar.css `.tpb-bar` uses the same.
P.BAR_H = 34

-- The phone is the user's iPhone 17 (402 × 874 points; Tern's block region on it
-- is x 10-392). Typing keeps 464 so the window with the bar (498) still falls
-- under the plugins' `max-height: 500px` rules, as the phone's keyboard does.
P.DEVICES = {
	{ id = "phone", label = "phone", icon = "smartphone", w = 402, h = 874, phone = true, home = 34 },
	{ id = "typing", label = "phone, typing", icon = "keyboard", w = 402, h = 464, phone = true, home = 0 },
	{ id = "side", label = "phone on its side", icon = "smartphone", w = 874, h = 402, phone = true, home = 21, turn = true },
	{ id = "narrow", label = "split mac window", icon = "columns", w = 760, h = 900, phone = false, home = 0 },
	{ id = "mac", label = "mac", icon = "laptop", w = 1280, h = 860, phone = false, home = 0 },
	{ id = "full", label = "full-screen mac", icon = "monitor", w = 1728, h = 1050, phone = false, home = 0 },
} :: { Device }

local config = {
	name = "prototype",
	kv = "proto_design",
	default = nil :: string?,
	designs = {} :: { Design },
	replay = nil :: ((rerender: (() -> ())?) -> ())?,
	second = nil :: Axis?,
}

type TourStep = { id: string, title: string, target: string, copy: { any }, align: string? }
local TOUR_VERSION = 1
local tour = {
	loaded = false,
	running = false,
	step = 1,
	visited = {} :: { [number]: boolean },
	steps = {} :: { TourStep },
}

-- What the window reported last (`ctl state`), and how many reads are in flight.
local seen = {
	w = nil :: number?,
	h = nil :: number?,
	phone = nil :: boolean?,
	theme = nil :: string?,
	busy = 0,
	asked = false,
}

function P.setup(opts: { name: string?, kv: string?, default: string?, designs: { Design }, replay: ((rerender: (() -> ())?) -> ())?, second: Axis? })
	config.name = opts.name or config.name
	config.kv = opts.kv or config.kv
	config.default = opts.default
	config.designs = opts.designs
	config.replay = opts.replay
	config.second = opts.second
	tour.steps, tour.step, tour.visited = {}, 1, {}
end

-- The sandbox's base folder, or nil outside a tern-sandbox window.
local function sandbox(): string?
	local dir = tern.getenv("TERN_CONFIG_DIR")
	if type(dir) ~= "string" then
		return nil
	end
	return string.match(dir, "^(/tmp/tern%-sandbox/[^/]+/[^/]+)/config/?$")
		or string.match(dir, "^(/private/tmp/tern%-sandbox/[^/]+/[^/]+)/config/?$")
end

-- This window's sandbox NAME (`tern-sandbox NAME …`), or nil outside one.
local function instance(): string?
	local base = sandbox()
	return if base ~= nil then string.match(base, "([^/]+)$") else nil
end

function P.enabled(): boolean
	return sandbox() ~= nil
end

local function kv_get(key: string): any
	local ok, raw = pcall(tern.kv.get, key)
	return if ok then raw else nil
end

-- Designs ----------------------------------------------------------------------

local function axis_index(designs: { Design }, kv: string, default: string?): number
	local raw = kv_get(kv)
	for i, d in designs do
		if d.key == raw then
			return i
		end
	end
	for i, d in designs do
		if d.key == default then
			return i
		end
	end
	return 1
end

local function design_index(): number
	return axis_index(config.designs, config.kv, config.default)
end

function P.design(): string
	local d = config.designs[design_index()]
	return if d ~= nil then d.key else ""
end

local function cycle(designs: { Design }, kv: string, default: string?, step: number)
	local n = #designs
	if n == 0 then
		return
	end
	local i = ((axis_index(designs, kv, default) - 1 + step) % n + n) % n + 1
	pcall(tern.kv.set, kv, designs[i].key)
end

function P.cycle_design(step: number)
	cycle(config.designs, config.kv, config.default, step)
end

-- The second axis (setup's `second`): its key, or "" without one.
function P.second(): string
	local s = config.second
	if s == nil then
		return ""
	end
	local d = s.designs[axis_index(s.designs, s.kv, s.default)]
	return if d ~= nil then d.key else ""
end

function P.cycle_second(step: number)
	local s = config.second
	if s ~= nil then
		cycle(s.designs, s.kv, s.default, step)
	end
end

-- Devices ----------------------------------------------------------------------

local DEVICE_KV = "proto_device"

-- The device being switched to, while its commands run.
local pending: number? = nil

-- The device the window shows: the one being switched to, else the one whose
-- size and shell match what the window last reported, else nil (the window was
-- resized some other way: no chip lights up, the readout says the real size).
local function shown(): number?
	if pending ~= nil then
		return pending
	end
	local w, h = seen.w, seen.h
	if w == nil or h == nil then
		return nil
	end
	for i, d in P.DEVICES do
		if math.abs(w - d.w) < 1 and math.abs(h - d.h - P.BAR_H) < 1 and (seen.phone == nil or seen.phone == d.phone) then
			return i
		end
	end
	return nil
end

-- Where { and } count from: the device shown, else the last one chosen.
local function device_index(): number
	local at = shown()
	if at ~= nil then
		return at
	end
	local raw = kv_get(DEVICE_KV)
	for i, d in P.DEVICES do
		if d.id == raw then
			return i
		end
	end
	return 5 -- mac
end

local function tern_bin(): string
	local home = tern.getenv("HOME") or ""
	local local_bin = home .. "/.local/bin/tern"
	local ok, exists = pcall(tern.fs.exists, local_bin)
	return if ok and exists then local_bin else "/Applications/Tern.app/Contents/MacOS/tern"
end

-- Runs `ctl` commands on the sandbox (each a list of words, in order), then
-- reads its state back into `seen` and calls `rerender`. `done` runs first.
local function run(steps: { { string } }, rerender: (() -> ())?, done: (() -> ())?)
	local base = sandbox()
	if base == nil then
		return
	end
	local script = 't=$1; s=$2; shift 2; while [ $# -gt 0 ]; do set -f; "$t" ctl --control "$s" $1 >/dev/null || exit 1; shift; done; "$t" ctl --control "$s" state'
	local argv = { "/bin/sh", "-c", script, "protobar", tern_bin(), base .. "/control.sock" }
	for _, step in steps do
		table.insert(argv, table.concat(step, " "))
	end
	seen.busy += 1
	local function finish(result: any?)
		seen.busy = math.max(0, seen.busy - 1)
		if done ~= nil then
			done()
		end
		if result ~= nil and result.status == 0 then
			local decoded, state = pcall(tern.json.decode, result.stdout)
			if decoded and type(state) == "table" then
				local viewport = state.viewport
				if type(viewport) == "table" then
					seen.w, seen.h = tonumber(viewport[1]), tonumber(viewport[2])
				end
				-- `client`: the window is the phone client (`ctl phone on`); `on`
				-- is only whether it draws the phone shell (600 px wide or less).
				if type(state.phone) == "table" then
					seen.phone = state.phone.client == true
				end
				if type(state.theme) == "string" then
					seen.theme = state.theme
				end
			end
		end
		if rerender ~= nil then
			pcall(rerender)
		end
	end
	local ok = pcall(tern.process.run, argv, { timeout_ms = 8000 }, function(result: any)
		finish(result)
	end)
	if not ok then
		finish(nil)
	end
end

function P.set_device(i: number, rerender: (() -> ())?)
	local d = P.DEVICES[i]
	if d == nil then
		return
	end
	pcall(tern.kv.set, DEVICE_KV, d.id)
	pending = i
	run({
		{ "phone", if d.phone then "on" else "off" },
		{ "home-indicator", tostring(d.home) },
		{ "resize", tostring(d.w), tostring(d.h + P.BAR_H) },
	}, rerender, function()
		if pending == i then
			pending = nil
		end
	end)
end

function P.cycle_device(step: number, rerender: (() -> ())?)
	local n = #P.DEVICES
	P.set_device(((device_index() - 1 + step) % n + n) % n + 1, rerender)
end

function P.toggle_theme(rerender: (() -> ())?)
	-- No `ctl state` yet: read it first, so the toggle flips the real theme.
	if seen.theme == nil then
		run({}, function()
			if seen.theme ~= nil then
				P.toggle_theme(rerender)
			elseif rerender ~= nil then
				pcall(rerender)
			end
		end)
		return
	end
	run({ { "plugins", "run", "appearance:" .. (if seen.theme == "light" then "dark" else "light") } }, rerender)
end

-- The block's `resize` hook: the window changed size (a device switch, a
-- `tern-sandbox size`, a drag); read its real size again.
function P.resized(rerender: (() -> ())?)
	if P.enabled() then
		run({}, rerender)
	end
end

-- First-run tour ---------------------------------------------------------------

local function tour_stamp(): (string, string)
	local base = tern.getenv("XDG_STATE_HOME")
	if type(base) ~= "string" or base == "" then
		base = (tern.getenv("HOME") or "") .. "/.local/state"
	end
	local dir = base .. "/tern-plugin-kit"
	return dir .. "/onboarding.json", dir
end

local function tour_load()
	if not tour.loaded then
		tour.loaded = true
		local path = tour_stamp()
		local ok, raw = pcall(tern.fs.read, path, 4096)
		local decoded, stamp = false, nil :: any
		if ok then decoded, stamp = pcall(tern.json.decode, raw) end
		tour.running = not (decoded and type(stamp) == "table" and stamp.version == TOUR_VERSION)
	end
	if #tour.steps > 0 then return end
	local steps: { TourStep } = {
		{ id = "welcome", title = "Welcome", target = "tag", copy = { "This sandbox has its own settings, daemon and logs. Your own Tern stays untouched." } },
		{ id = "plugin", title = "Your plugin", target = "plugin", copy = { "Your plugin runs here on fixtures. Nothing real is sent or changed." } },
		{ id = "designs", title = "Designs", target = "design", copy = { "Use ", { key = "[" }, " and ", { key = "]" }, " to switch designs. 0 is today; letters are the designs your agent built." } },
	}
	if config.second ~= nil then
		table.insert(steps, { id = "second", title = "More design choices", target = "second", copy = { "Some prototypes add a second design choice. Use ", { key = "-" }, " and ", { key = "=" }, " to change " .. config.second.name .. " here." } })
	end
	if config.replay ~= nil then
		table.insert(steps, { id = "replay", title = "Replay the scenario", target = "replay", copy = { "Some prototypes add a replay button. Click it or press ", { key = "\\" }, " to play the prototype's scenario from the start." } })
	end
	table.insert(steps, { id = "devices", title = "Devices", target = "devs", align = "end", copy = { "Use ", { key = "{" }, " and ", { key = "}" }, " to try phone, side, split and Mac sizes. The window resizes itself." } })
	table.insert(steps, { id = "room", title = "Room readout", target = "size", align = "end", copy = { "This is the space your block has. Orange means the window matches no device." } })
	table.insert(steps, { id = "theme", title = "Theme", target = "theme", align = "end", copy = { "Switch between light and dark." } })
	table.insert(steps, { id = "next", title = "Next steps", target = "tag", copy = { "Tell your agent what to keep. Your agent uses:\n", { code = "tern-sandbox NAME shot" }, " for screenshots\n", { code = "stop" }, " to close this window." } })
	tour.steps = steps
end

local function tour_finish()
	local path, dir = tour_stamp()
	tern.fs.mkdir(dir)
	tern.fs.write(path, tern.json.encode({ version = TOUR_VERSION }))
	tour.running = false
end

local function tour_move(step: number)
	if step > #tour.steps then
		tour_finish()
		return
	end
	tour.visited[tour.step] = true
	tour.step = math.clamp(step, 1, #tour.steps)
end

local function tour_act(act: string?, value: string?): boolean
	if act == "tpb-tour-show" then
		local path = tour_stamp()
		if tern.fs.exists(path) then tern.fs.remove(path) end
		tour.step, tour.visited, tour.running = 1, {}, true
	elseif act == "tpb-tour-next" or act == "tpb-tour-back" or act == "tpb-tour-step" or act == "tpb-tour-end" then
		if tour.running then
			if act == "tpb-tour-end" then tour_finish()
			elseif act == "tpb-tour-next" then tour_move(tour.step + 1)
			elseif act == "tpb-tour-back" then tour_move(tour.step - 1)
			else tour_move(tonumber(value) or 1) end
		end
	else
		return false
	end
	return true
end

-- Block hooks --------------------------------------------------------------------

-- A click act from the bar ("tpb-…"). True when it was the bar's.
function P.act(act: string?, value: string?, rerender: (() -> ())?): boolean
	if not P.enabled() then return false end
	if tour_act(act, value) then return true end
	if act == "tpb-design" then
		P.cycle_design(tonumber(value) or 1)
	elseif act == "tpb-device" then
		P.set_device(tonumber(value) or 0, rerender)
	elseif act == "tpb-theme" then
		P.toggle_theme(rerender)
	elseif act == "tpb-second" then
		P.cycle_second(tonumber(value) or 1)
	elseif act == "tpb-replay" then
		if config.replay ~= nil then
			config.replay(rerender)
		end
	else
		return false
	end
	return true
end

-- A key while no field has the keys: [ ] designs, - = the second axis,
-- { } devices. True when used.
function P.key(key: any, rerender: (() -> ())?): boolean
	if not P.enabled() or type(key) ~= "table" or key.meta or key.ctrl or key.alt then
		return false
	end
	if tour.running and (key.name == "right" or key.name == "enter" or key.name == "left" or key.name == "escape") then
		if key.name == "right" or key.name == "enter" then tour_move(tour.step + 1)
		elseif key.name == "left" then tour_move(tour.step - 1)
		else tour_finish() end
		return true
	end
	local text = key.text or key.name
	if text == "[" and not key.shift then
		P.cycle_design(-1)
	elseif text == "]" and not key.shift then
		P.cycle_design(1)
	elseif text == "{" or (text == "[" and key.shift) then
		P.cycle_device(-1, rerender)
	elseif text == "}" or (text == "]" and key.shift) then
		P.cycle_device(1, rerender)
	elseif text == "-" and config.second ~= nil then
		P.cycle_second(-1)
	elseif text == "=" and config.second ~= nil then
		P.cycle_second(1)
	elseif text == "\\" and config.replay ~= nil then
		config.replay(rerender)
	else
		return false
	end
	return true
end

local function el(tag: string, props: any, kids: { any }?): any
	return tern.ui.el(tag, props, kids)
end

local function text(class: string, value: string, key: string?): any
	return el("span", { class = class, key = key, text = value })
end

local function icon(name: string): any
	return tern.ui.node("icon", { name = name })
end

local function tour_button(key: string, class: string, label: string?, act: string, kids: { any }?): any
	return el("button", { key = key, class = "tpb-tour-button " .. class, text = label, actions = { click = act } }, kids)
end

local function tour_card(mobile: boolean): any
	local step = tour.steps[tour.step]
	local spans: { any } = {}
	for _, part in step.copy do
		spans[#spans + 1] = if type(part) == "string" then tern.ui.span(part)
			elseif part.key then tern.ui.span(part.key, "key")
			else tern.ui.span(part.code, "mono")
	end
	local dots: { any } = {}
	for i = 1, #tour.steps do
		table.insert(dots, el("button", { key = "dot" .. i, class = "tpb-tour-dot" .. (if i == tour.step then " is-current" elseif tour.visited[i] then " is-seen" else ""), title = "Step " .. i, actions = { click = "tpb-tour-step=" .. i } }))
	end
	local last = tour.step == #tour.steps
	return el("div", { key = if mobile then "tour-mobile" else "tour-desktop", class = "tpb-tour-card tpb-tour-" .. (step.align or "start") .. (if mobile then " tpb-tour-mobile" else " tpb-tour-desktop") }, {
		el("div", { key = "head", class = "tpb-tour-head" }, {
			text("tpb-tour-title", step.title, "title"),
			tour_button("skip", "tpb-tour-skip", "Skip tour", "tpb-tour-end"),
		}),
		el("div", { key = "copy", class = "tpb-tour-copy" }, { tern.ui.text(spans) }),
		el("div", { key = "foot", class = "tpb-tour-foot" }, {
			el("div", { key = "progress", class = "tpb-tour-progress" }, {
				text("tpb-tour-count", tour.step .. " of " .. #tour.steps, "count"),
				el("div", { key = "dots", class = "tpb-tour-dots" }, dots),
			}),
			el("div", { key = "controls", class = "tpb-tour-controls" }, {
				tour_button("back", "tpb-tour-back" .. (if tour.step == 1 then " is-disabled" else ""), "Back", "tpb-tour-back"),
				tour_button("next", "tpb-tour-next", nil, "tpb-tour-next", { text("", if last then "Done" else "Next", "label"), icon(if last then "check" else "arrow-right") }),
			}),
		}),
	})
end

local function tour_target(node: any, key: string): any?
	if node.p and node.p.key == key then return node end
	if node.c then
		for _, child in node.c do
			local found = tour_target(child, key)
			if found then return found end
		end
	end
	return nil
end

local function tour_decorate(bar: any)
	if not tour.running then return end
	local step = tour.steps[tour.step]
	bar.p.class ..= " tpb-touring tpb-tour-step-" .. step.id
	table.insert(bar.c, el("div", { key = "tour-scrim", class = "tpb-tour-scrim" }))
	if step.target == "plugin" then
		table.insert(bar.c, tour_card(false))
	else
		local target = tour_target(bar, step.target)
		if target then
			target.p.class ..= " tpb-tour-target"
			if not target.c then target.c = {} end
			table.insert(target.c, tour_card(false))
			table.insert(target.c, el("span", { key = "tour-pointer", class = "tpb-tour-pointer" }))
		end
	end
	table.insert(bar.c, tour_card(true))
end

-- Names compare without case, spaces or punctuation ("areas UI" = areasui).
local function squash(s: string): string
	return string.lower((string.gsub(s, "[^%w]", "")))
end

-- The tag: the prototype's name, then this sandbox's NAME when the two differ.
local function tag(): any
	local name = instance() or ""
	local kids: { any } = { text("tpb-tag-name", config.name, "topic") }
	local own = name ~= "" and squash(name) ~= squash(config.name)
	if own then
		table.insert(kids, text("tpb-tag-inst", name, "inst"))
	end
	return el("span", { class = "tpb-tag" .. (if own then " has-inst" else ""), key = "tag", title = "tern-sandbox " .. name }, kids)
end

-- The bar, or nil outside a sandbox. `rerender` redraws the block (cx:render).
function P.render(rerender: (() -> ())?): any?
	if not P.enabled() then
		return nil
	end
	if not seen.asked then
		-- The first draw reads the window once, for the viewport and the theme.
		seen.asked = true
		run({}, rerender)
	end
	tour_load()
	local d = config.designs[design_index()]
	local design = el("div", { class = "tpb-design", key = "design" }, {
		el("button", { key = "prev", class = "tpb-arrow", title = "previous design  [", actions = { click = "tpb-design=-1" } }, { icon("arrow-left") }),
		el("button", { key = "name", class = "tpb-name", title = "next design  ]", actions = { click = "tpb-design=1" } }, {
			text("tpb-letter", if d ~= nil then d.letter or string.sub(d.key, 1, 1) else "?", "letter"),
			text("tpb-id", if d ~= nil then d.key else "no designs", "id"),
			text("tpb-info", if d ~= nil then d.label or "" else "", "info"),
		}),
		el("button", { key = "next", class = "tpb-arrow", title = "next design  ]", actions = { click = "tpb-design=1" } }, { icon("arrow-right") }),
		-- The scenario from the start again (setup's `replay`), so a demo plays again.
		if config.replay ~= nil then el("button", { key = "replay", class = "tpb-arrow tpb-replay", title = "play the scenario again  \\", actions = { click = "tpb-replay" } }, { icon("refresh") }) else nil,
	})
	-- The second axis (setup's `second`), drawn as the first.
	local second: any = nil
	local s = config.second
	if s ~= nil then
		local sd = s.designs[axis_index(s.designs, s.kv, s.default)]
		second = el("div", { class = "tpb-design tpb-second", key = "second" }, {
			el("button", { key = "prev", class = "tpb-arrow", title = "previous " .. s.name .. "  -", actions = { click = "tpb-second=-1" } }, { icon("arrow-left") }),
			el("button", { key = "name", class = "tpb-name", title = "next " .. s.name .. "  =", actions = { click = "tpb-second=1" } }, {
				text("tpb-letter", if sd ~= nil then sd.letter or string.sub(sd.key, 1, 1) else "?", "letter"),
				text("tpb-id", if sd ~= nil then sd.key else s.name, "id"),
				text("tpb-info", if sd ~= nil then sd.label or "" else "", "info"),
			}),
			el("button", { key = "next", class = "tpb-arrow", title = "next " .. s.name .. "  =", actions = { click = "tpb-second=1" } }, { icon("arrow-right") }),
		})
	end
	local current = shown()
	local chips: { any } = {}
	for i, dev in P.DEVICES do
		local on = i == current
		table.insert(chips, el("button", {
			key = dev.id,
			class = "tpb-dev" .. (if on then " is-on" else "") .. (if dev.turn then " is-turn" else ""),
			title = string.format("%s · %d × %d   { }", dev.label, dev.w, dev.h),
			actions = { click = "tpb-device=" .. i },
		}, { icon(dev.icon), text("tpb-dev-l", dev.id, "l") }))
	end
	-- The room the block has below the window's chrome, as the device would
	-- give it: the viewport less the bar. Off any device size (a clamped full
	-- screen, a hand resize) it shows in the warning colour.
	local readout = ""
	if seen.w ~= nil and seen.h ~= nil then
		readout = string.format("%d × %d", math.floor(seen.w + 0.5), math.floor(seen.h + 0.5) - P.BAR_H)
	end
	local odd = current == nil and readout ~= ""
	local light = seen.theme == "light"
	local kids: { any } = { tag(), design }
	if second ~= nil then
		table.insert(kids, second)
	end
	table.insert(kids, el("div", { class = "tpb-fill", key = "fill" }))
	table.insert(kids, el("div", { class = "tpb-devs", key = "devs" }, chips))
	table.insert(kids, el("span", {
		class = "tpb-size" .. (if odd then " is-odd" elseif seen.busy > 0 then " is-busy" else ""),
		key = "size",
		text = readout,
		title = if odd then "the window is at no device size (a screen too small, or a hand resize)" else "the room the block has",
	}))
	table.insert(kids, el("button", {
		key = "theme",
		class = "tpb-theme",
		title = if light then "dark" else "light",
		actions = { click = "tpb-theme" },
	}, { icon(if light then "moon" else "sun") }))
	table.insert(kids, el("button", { key = "tour-help", class = "tpb-arrow tpb-tour-help", title = "Show the tour again", actions = { click = "tpb-tour-show" } }, { icon("help") }))
	-- With both optional parts a phone has no room left for the tag (protobar.css).
	local full = config.second ~= nil and config.replay ~= nil
	local bar = el("div", { class = "tpb-bar" .. (if full then " is-full" else ""), key = "tpb" }, kids)
	tour_decorate(bar)
	return bar
end

-- The view's dock region with the bar under it, for a plugin that returns
-- `dock` (use it instead of Bar.render in `main`). With no dock the bar
-- alone is the dock; outside a sandbox the dock comes back as it was.
function P.dock(dock: any?, rerender: (() -> ())?): any?
	local bar = P.render(rerender)
	if bar == nil then
		return dock
	end
	return tern.ui.node("col", nil, if dock ~= nil then { dock, bar } else { bar })
end

-- Window half (optional) ---------------------------------------------------------

-- Palette commands: one per device, and light/dark. The block redraws on its
-- own after a resize; the bar's labels follow at its next draw.
function P.commands()
	if not P.enabled() then
		return
	end
	for i, dev in P.DEVICES do
		tern.command({
			id = "tpb-device-" .. dev.id,
			title = string.format("Prototype: view as %s (%d × %d)", dev.label, dev.w, dev.h),
			run = function()
				P.set_device(i, nil)
			end,
		})
	end
	tern.command({
		id = "tpb-theme",
		title = "Prototype: switch light and dark",
		run = function()
			P.toggle_theme(nil)
		end,
	})
end

return P
