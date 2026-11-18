--!strict
-- Run with: luau tests/widget.test.luau
-- The queue widget's view (lib/widget.luau): text, tone, ring value, tooltip
-- and click for an empty queue, a warm head, a cooling head, a cold or unknown
-- cache and failed turns.
local W = require("../lib/widget")
local simul = require("../simul")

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

local function agent(pane: number, name: string, extra: { [string]: any }?): simul.Agent
	local a: simul.Agent = {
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

-- The hover card: one row per agent, the pane id as the row id, a Go to
-- button, error for failed agents, muted meta rows, and a cap.
do
	local function rows(v: any): { any }
		return v.card :: { any }
	end
	local queue = {
		agent(11, "W3: Fix the build", { reason_kind = "dialog", cache = warm(300, 225) }),
		agent(22, "W2: Docs", { reason_kind = "failed" }),
		agent(13, "Plain title", { state = "waiting_input" }),
	}
	local v = W.view(queue, COUNTS, NOW, COMMANDS)
	local card = rows(v)
	check("card: one row per agent plus meta rows", #card == 8, tostring(#card))
	check("card: label #1", card[1].label == "#1", card[1].label)
	check("card: row id is the pane id", card[1].id == "11" and card[2].id == "22" and card[3].id == "13", (card[1] :: any).id)
	check("card: agent row has one Go to button", #(card[1].actions or {}) == 1 and card[1].actions[1].id == "go", "no go button")
	check("card: name leads the agent text", string.find(card[1].text, "W3", 1, true) ~= nil, card[1].text)
	check("card: warn for a queued agent", card[1].tone == "warn", card[1].tone)
	check("card: error for a failed agent", card[2].tone == "error", card[2].tone)
	check("card: agent cache is compact", string.find(card[1].text, "4m", 1, true) ~= nil, card[1].text)
	local label_len = utf8.len(card[1].label) or 0
	check("card: label plus text fits with the button", label_len + (utf8.len(card[1].text) or 0) <= 28, card[1].label .. " " .. card[1].text)
	check("card: head row fits the popover", (utf8.len((card[4] :: any).text) or 0) <= 38, (card[4] :: any).text)
	check("card: meta rows have no button and full width", card[7].actions == nil and card[7].label == nil, "meta row")
	check("card: meta rows are muted", card[7].tone == "muted" and card[8].tone == "muted", "meta tone")
	check("card: click hint has no period", (card[8] :: any).text == "Click to go to the head", (card[8] :: any).text)
	check("card: title unchanged", has(v.title, "Head: W3 · dialog"), v.title)
	check("card: empty queue has a card", #(rows(W.view({}, COUNTS, NOW, COMMANDS)) :: { any }) == 3, "empty card")
	local long = {}
	for i = 1, W.TOOLTIP_ROWS + 2 do
		table.insert(long, agent(i, string.format("A%d: x", i)))
	end
	local lv = W.view(long, COUNTS, NOW, COMMANDS)
	check("card: more row when the queue is long", has((rows(lv)[W.TOOLTIP_ROWS + 1] :: any).text, "more need you"), "no more row")
	check("card: capped at TOOLTIP_ROWS agent rows", #(rows(lv) :: { any }) == W.TOOLTIP_ROWS + 5, tostring(#(rows(lv) :: { any })))
	check("card: UTF-8 text clips on a boundary", string.find(W.card({ agent(1, "W3: x", { reason_kind = "Waits‑—long‑—reason‑—words‑—here‑—today", cache = warm(300, 225) }) }, COUNTS, NOW)[1].text, "�") == nil, "bad clip")
	check("card: redraws when only the card changes", (function()
		local warm_cache: { [string]: any } = warm(300, 225)
		local a = W.view({ agent(1, "W3: x", { reason_kind = "dialog", cache = warm_cache }) }, COUNTS, NOW, COMMANDS)
		local b = W.view({ agent(1, "W3: x", { reason_kind = "asks", cache = warm_cache }) }, COUNTS, NOW, COMMANDS)
		return (a.title ~= b.title) and ((a.card :: { any })[1].text ~= (b.card :: { any })[1].text)
	end)(), "view key misses the card")
	check("action: go maps to the pane", W.action_pane({ widget = "queue", row = "22", act = "go" }) == 22, "action pane")
	check("action: other widgets ignored", W.action_pane({ widget = "other", row = "22", act = "go" }) == nil, "widget leak")
	check("action: other buttons ignored", W.action_pane({ widget = "queue", row = "22", act = "no" }) == nil, "act leak")
	check("action: a missing row is quiet", W.action_pane({ widget = "queue", act = "go" }) == nil, "missing row")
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
