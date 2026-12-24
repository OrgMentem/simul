--!nonstrict
-- A window without its session daemon (lib/daemon_panes.luau): it lists no
-- panes, and later only those it runs itself, and no stored spell may go.
local Daemon = require("../lib/daemon_panes")
local simul = require("../lib/simul")

local failed = false
local function check(name, ok, detail)
	print((if ok then "ok   " else "FAIL ") .. name .. (if not ok and detail then ": " .. detail else ""))
	failed = failed or not ok
end

local BIG = 2 ^ 32
local store, writes = {}, 0
local api = { kv = { get = function(k) return store[k] end, set = function(k, v) store[k] = v; writes += 1 end }, json = { array = function(t) return t end } }
local A, B, SHELL = BIG + 7, BIG + 8, BIG + 9
Daemon.publish(api, { [A] = true, [B] = true, [SHELL] = true })
Daemon.publish(api, { [SHELL] = true, [B] = true, [A] = true })
check("the same panes are written once", writes == 1)

-- What window.luau's poll does with them.
local look, last_away = { raw = nil }, nil
local function poll(since, rows, others, now, unread)
	local shown = {}
	for _, row in rows do shown[row.pane] = row end
	for _, pane in others do shown[pane] = {} end
	local watched, away = Daemon.look(look, not unread, if unread then nil else store[Daemon.KEY], shown, now)
	last_away = away
	return (simul.track(since, rows, now, watched, away))
end

local start = {
	[tostring(A)] = { state = "idle", at = 900, seen = 1000, from = "working" },
	[tostring(B)] = { state = "idle", at = 800, seen = 1000, from = "working", dismissed = true, dismissed_at = 850 },
}
local since = start
for now = 1010, 1190, 3 do since = poll(since, {}, {}, now, now == 1160) end
check("a window that lists nothing for three minutes keeps the spells", since[tostring(A)] ~= nil and since[tostring(B)] ~= nil)
for now = 1193, 1600, 3 do since = poll(since, { { pane = 5, state = "idle" } }, { 4 }, now) end
check("so does one that runs its own programs", since[tostring(A)] ~= nil and since[tostring(B)] ~= nil and since["5"] ~= nil)
check("its recent agents stay too", last_away ~= nil and last_away[A] == true)
local own = since
for now = 1603, 1740, 3 do own = poll(own, {}, { 4, 5 }, now) end
check("an agent that ended in its own pane goes", own["5"] == nil and own[tostring(A)] ~= nil)
look.since = 1010
since = poll(since, {}, { SHELL }, 1603)
check("the panes listed late after the daemon is back keep theirs", since[tostring(A)] ~= nil)
since = poll(since, { { pane = A, state = "idle" }, { pane = B, state = "idle" } }, { SHELL }, 1606)
check("the finished turn is back as it was", since[tostring(A)].from == "working" and since[tostring(A)].at == 900)
check("and the dismissal", since[tostring(B)].dismissed == true)
for now = 1609, 1740, 3 do since = poll(since, { { pane = A, state = "idle" } }, { SHELL }, now) end
check("a pane that closed still goes", since[tostring(B)] == nil and since[tostring(A)] ~= nil)
check("without a list the window counts as attached", select(2, Daemon.look({ raw = nil }, true, nil, {}, 1)) == nil)
if failed then error("daemon panes: failed") end
print("all checks passed")
