--!strict
-- Run with: luau tests/widget.test.luau
-- The queue widget's view (lib/widget.luau): text, tone, ring value, tooltip
-- and click for an empty queue, a warm head, a cooling head, a cold or unknown
-- cache and failed turns.
local W = require("../lib/widget")
local radar = require("../radar")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local NOW = 100000
local COMMANDS = { head = "plugin.simul.attention-head", open = "plugin.simul.open" }
local COUNTS = { working = 3, idle = 10 }

local function agent(pane: number, name: string, extra: { [string]: any }?): radar.Agent
	local a: radar.Agent = {
		pane = pane, state = "idle", name = name, project = "", cwd = "", since = NOW - 60,
		focused = false, alert = false,
	}
	for key, value in extra or {} do
		(a :: any)[key] = value
	end
	return a
end

-- A cache of `ttl` seconds that has `left` seconds to go at NOW.
local function warm(ttl: number, left: number): any
	return { last = NOW - (ttl - left), ttl = ttl, source = "measured" }
end

local function has(text: string?, part: string): boolean
	return text ~= nil and string.find(text, part, 1, true) ~= nil
end

-- Empty queue: all clear, muted, an empty ring, a click opens Simul.
do
	local v = W.view({}, COUNTS, NOW, COMMANDS)
	check("empty: all clear", v.text == "All clear", v.text)
	check("empty: muted", v.tone == "muted", v.tone)
	check("empty: ring empty", v.value == 0, tostring(v.value))
	check("empty: click opens Simul", v.command == COMMANDS.open, v.command)
	check("empty: tooltip counts the rest", has(v.title, "Also: 3 working · 10 idle"), v.title)
end

-- A warm head: count, tag, reason, minutes; warn; ring = life left.
do
	local queue = {
		agent(1, "W3: Fix the build", { reason_kind = "dialog", cache = warm(300, 225) }),
		agent(2, "W2: Docs", { reason_kind = "asks", cache = warm(3600, 720) }),
		agent(3, "Plain title", { state = "waiting_input" }),
		agent(4, "W5: More", { reason_kind = "offers" }),
	}
	local v = W.view(queue, COUNTS, NOW, COMMANDS)
	check("warm: text", v.text == "4 need you · W3 dialog · 4m", v.text)
	check("warm: warn while anything needs you", v.tone == "warn", v.tone)
	check("warm: ring is the head's life left", v.value == 0.75, tostring(v.value))
	check("warm: click goes to the head", v.command == COMMANDS.head, v.command)
	check("warm: tooltip head row", has(v.title, "Head: W3 · dialog"), v.title)
	check("warm: tooltip head cache", has(v.title, "Cache: warm, 4 min left of 5 min"), v.title)
	check("warm: tooltip lifetime", has(v.title, "Lifetime: measured in its transcript"), v.title)
	check("warm: tooltip queue rows", has(v.title, "2. W2: asks · cache 12 min left") and has(v.title, "3. Plain title: waits"), v.title)
	check("warm: tooltip click row", has(v.title, "Click: go to W3"), v.title)
end

-- One agent, in the last quarter of its cache: singular, warn, small ring.
do
	local v = W.view({ agent(1, "W3: x", { reason_kind = "asks", cache = warm(300, 30) }) }, COUNTS, NOW, COMMANDS)
	check("expiring: singular text", v.text == "1 needs you · W3 asks · 1m", v.text)
	check("expiring: warn", v.tone == "warn", v.tone)
	check("expiring: ring value", v.value == 0.1, tostring(v.value))
	check("expiring: tooltip says expiring", has(v.title, "Cache: expiring, 1 min left of 5 min"), v.title)
end

-- A cold head and a head with no cache facts: no minutes, empty ring.
do
	local cold = { last = NOW - 400, ttl = 300, source = "measured" }
	local v = W.view({ agent(1, "W3: x", { reason_kind = "done", cache = cold }) }, COUNTS, NOW, COMMANDS)
	check("cold: no minutes", v.text == "1 needs you · W3 done", v.text)
	check("cold: ring empty", v.value == 0, tostring(v.value))
	check("cold: tooltip", has(v.title, "Cache: cold: expired") and not has(v.title, "Cold: W3"), v.title)
	local u = W.view({ agent(1, "W3: x") }, COUNTS, NOW, COMMANDS)
	check("unknown: finished, no minutes", u.text == "1 needs you · W3 finished", u.text)
	check("unknown: ring empty", u.value == 0, tostring(u.value))
	check("unknown: tooltip", has(u.title, "Cache: unknown") and not has(u.title, "Lifetime:"), u.title)
end

-- Failed turns: error tone; failed turns behind the head are counted.
do
	local queue = {
		agent(1, "W3: x", { reason_kind = "dialog", cache = warm(300, 225) }),
		agent(2, "W2: y", { reason_kind = "failed" }),
		agent(3, "W4: z", { result = "failed" }),
	}
	local v = W.view(queue, COUNTS, NOW, COMMANDS)
	check("failed behind: text", v.text == "3 need you · W3 dialog · 4m · 2 failed", v.text)
	check("failed behind: error", v.tone == "error", v.tone)
	local h = W.view({ agent(1, "W3: x", { reason_kind = "failed" }) }, COUNTS, NOW, COMMANDS)
	check("failed head: named by its reason, not counted again", h.text == "1 needs you · W3 failed", h.text)
	check("failed head: error", h.tone == "error", h.tone)
end

-- A long queue: the tooltip lists TOOLTIP_ROWS agents and counts the rest.
do
	local queue = {}
	for i = 1, W.TOOLTIP_ROWS + 2 do
		table.insert(queue, agent(i, string.format("A%d: x", i)))
	end
	local v = W.view(queue, COUNTS, NOW, COMMANDS)
	check("long: more row", has(v.title, "More: 2") and not has(v.title, string.format("%d. A", W.TOOLTIP_ROWS + 1)), v.title)
end

-- An untagged long title is clipped.
do
	local v = W.view({ agent(1, "A very long agent title here") }, COUNTS, NOW, COMMANDS)
	check("short name clipped", has(v.text, "A very long a…"), v.text)
end

do
	local title = "note: fix the build"
	check("short name keeps a lowercase colon prefix", W.short(agent(1, title)) == "note: fix the…")
	check("short name drops an icon without losing the title", W.short(agent(1, "\u{2605} " .. title)) == "note: fix the…")
end

-- rename transition (Agent Radar → Simul): remove in phase 3
do
	local protected = { __metatable = false }
	local left = setmetatable({ id = "cwd", style = "text" }, protected)
	local old = setmetatable({ id = "agent-radar/queue", style = "ring", options = { size = 2 } }, protected)
	local right = setmetatable({ id = "agents", style = "text" }, protected)
	local original = setmetatable({ left, old, right }, protected)
	local widgets: { any } = original
	local writes = 0
	local warnings: { string } = {}
	local function warn(message: string) table.insert(warnings, message) end
	local cx = { settings = {
		get = function(_, key: string)
			assert(key == "widgets")
			return widgets
		end,
		set = function(_, key: string, value: any)
			assert(key == "widgets")
			assert(getmetatable(value) == nil and getmetatable(value[2]) == nil)
			writes += 1
			widgets = value
		end,
	} }
	W.migrate_settings(cx, warn)
	check("migration replaces the old id in place", writes == 1 and #warnings == 0 and #widgets == 3 and widgets[2].id == "simul/queue")
	check("migration keeps the other fields and leaves the original entry alone",
		widgets[2].style == old.style and widgets[2].options == old.options and original[2] == old and old.id == "agent-radar/queue")
	check("migration keeps the other widgets unchanged", widgets[1] == left and widgets[3] == right)
	W.migrate_settings(cx, warn)
	check("migration does not write if the old id is absent", writes == 1 and #warnings == 0)
	W.migrate_settings({ settings = { get = function() error("settings unavailable") end } }, warn)
	check("migration logs access failures", #warnings == 1 and has(warnings[1], "settings unavailable"))
end

if failures > 0 then
	error(string.format("%d check(s) failed", failures))
end
print("all checks passed")
