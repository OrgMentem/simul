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
	local watched, away, held = Daemon.look(look, not unread, if unread then nil else store[Daemon.KEY], shown, now)
	last_away = away
	return (simul.track(since, rows, now, watched, held, away ~= nil))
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
Daemon.publish(api, { [A] = true, [SHELL] = true })
for now = 1609, 1740, 3 do since = poll(since, { { pane = A, state = "idle" } }, { SHELL }, now) end
check("a pane that closed still goes", since[tostring(B)] == nil and since[tostring(A)] ~= nil)
check("without a list the window counts as attached", select(2, Daemon.look({ raw = nil }, true, nil, {}, 1)) == nil)

-- Two windows on one daemon, each with its own look over one `since`. The
-- second one, which shows B and the shell, is closed.
Daemon.reset()
Daemon.publish(api, { [A] = true, [B] = true, [SHELL] = true })
local looks = { { raw = nil }, { raw = nil } }
local function window(at, since, rows, others, now)
	look = looks[at]
	return poll(since, rows, others, now)
end
local mine = { { pane = A, state = "idle" } }
since = start
for now = 2000, 2600, 3 do since = window(1, since, mine, {}, now) end
local kept = since[tostring(B)]
check("a closed window's agent keeps its spell", kept ~= nil and kept.dismissed == true and kept.at == 800,
	if kept == nil then "dropped" else nil)
-- The daemon restarts and lists nothing yet.
Daemon.publish(api, {})
since = window(1, since, mine, {}, 2603)
check("a daemon's short empty list drops nothing", since[tostring(B)] ~= nil)
Daemon.publish(api, { [A] = true, [B] = true, [SHELL] = true })
for now = 2606, 2900, 3 do since = window(1, since, mine, {}, now) end
looks[2] = { raw = nil }
since = window(2, since, { { pane = B, state = "idle" } }, {}, 2903)
check("and finds it again when it reopens", since[tostring(B)].dismissed == true and since[tostring(B)].at == 800)
-- Its omp quits to the shell: the window that shows the pane drops the spell,
-- while the other one still finds the pane in the daemon.
for now = 2906, 3200, 3 do
	since = window(1, since, mine, {}, now)
	since = window(2, since, {}, { B }, now)
end
check("a pane shown without its agent loses the spell", since[tostring(B)] == nil)
since = start
for now = 4000, 4300, 3 do since = window(1, since, mine, {}, now) end
Daemon.publish(api, { [A] = true, [SHELL] = true })
for now = 4303, 4423, 3 do since = window(1, since, mine, {}, now) end
check("a closed window's pane that ended goes", since[tostring(B)] == nil)

-- A spell no window saw for minutes may stand for another question or turn:
-- only the feed's `state_since` says that it is the same one.
local function reopened(state, state_since, now, seen)
	local spell = { state = state, at = 1000, seen = seen or 1000, kept = now - 30, dismissed = true, dismissed_at = 1000 }
	return simul.track({ ["5"] = spell }, { { pane = 5, state = state, state_since = state_since } }, now)["5"]
end
local same = reopened("waiting_input", 1000.6, 1300)
check("the same question stays dismissed", same.dismissed == true and same.at == 1000)
local other = reopened("waiting_input", 1090.2, 1300)
check("another question shows", other.dismissed == nil and other.at == 1090 and other.from == nil, tostring(other.dismissed))
local soon = reopened("waiting_input", 1001.2, 1300)
check("so does one asked just after the last look", soon.dismissed == nil and soon.at == 1001)
local turn = reopened("working", 4990.5, 5030)
check("a newer turn counts its age from its start", turn.at == 4990, tostring(turn.at))
-- The host has no facts of a closed window's panes: the first polls after the
-- reopen come before the feed.
local function polls(state_since, act)
	local since = { ["5"] = { state = "waiting_input", at = 1000, seen = 1000, kept = 1270, dismissed = true, dismissed_at = 1000 } }
	local early
	for now = 1300, 1342, 3 do
		since = simul.track(since, { { pane = 5, state = "waiting_input", state_since = if now >= 1318 then state_since else nil } }, now)
		if now == 1306 and act ~= nil then since = act(since) end
		if now == 1312 then early = since["5"].dismissed end
	end
	return since["5"], early
end
local late, early = polls(1000.4)
check("the same question stays dismissed while its feed comes late", early == true and late.dismissed == true and late.at == 1000
	and late.seen > 1300 and late.unsure == nil, tostring(late.dismissed) .. " at " .. late.at)
late = polls(1200.4)
check("another question shows once its feed comes", late.dismissed == nil and late.at == 1200, tostring(late.dismissed))
late = polls(nil)
check("without a feed the question shows after half a minute", late.dismissed == nil and late.at == 1330, tostring(late.dismissed) .. " at " .. late.at)
for _, after in { false, true } do
	-- `after`: the other window marks the entry as kept right after it.
	getfenv(simul.dismiss).os = { time = function() return 1306 end }
	late = polls(nil, function(since)
		local next_since = simul.dismiss(since, 5, nil, nil, true)
		if after then next_since["5"].kept = 1307 end
		return next_since
	end)
	getfenv(simul.dismiss).os = os
	check("one you snooze meanwhile stays snoozed" .. (if after then ", also after the other window's write" else ""), late.dismissed == true and late.snoozed == true)
end
local request = simul.track({ ["5"] = { state = "working", at = 1000, seen = 1000, kept = 1270, unsure = 1300, request_dismissed = 1290, request_read = 1290 } },
	{ { pane = 5, state = "working" } }, 1331)["5"]
check("a request you dismissed meanwhile stays dismissed", request.at == 1331 and request.request_dismissed == 1290 and request.request_read == 1290)
-- Closed again before the feed came: the wait begins anew.
local again = simul.track({ ["5"] = { state = "waiting_input", at = 1000, seen = 1000, unsure = 1300, kept = 1500, dismissed = true, dismissed_at = 1000 } },
	{ { pane = 5, state = "waiting_input" } }, 1520)["5"]
check("a second reopen waits again", again.dismissed == true and again.unsure == 1520)
check("a short absence needs no feed", reopened("waiting_input", nil, 1100, 1040).dismissed == true)

-- No window polled, or none could list: nothing was closed, so a feed that is
-- stale or absent at the first poll after it changes nothing.
Daemon.reset()
Daemon.publish(api, { [A] = true, [B] = true })
local asleep = {
	["question"] = { state = "waiting_input", at = 900, seen = 1000, dismissed = true, dismissed_at = 950 },
	["snoozed question"] = { state = "waiting_input", at = 900, seen = 1000, dismissed = true, dismissed_at = 950, snoozed = true },
	["mid-turn request"] = { state = "working", at = 900, seen = 1000, request_dismissed = 950 },
}
local function unchanged(what, spell, got)
	check(what, got ~= nil and got.at == 900 and got.dismissed == spell.dismissed and got.snoozed == spell.snoozed
		and got.request_dismissed == spell.request_dismissed, if got == nil then "dropped" else "at " .. got.at)
end
local key = tostring(A)
for name, spell in asleep do
	local row = { { pane = A, state = spell.state } }
	looks[1] = { raw = nil }
	local since = window(1, { [key] = spell }, row, {}, 1003)
	since = window(1, since, row, {}, 1603)
	unchanged("a Mac sleep keeps a dismissed " .. name, spell, since[key])
	looks[1] = { raw = nil }
	since = window(1, { [key] = spell }, row, {}, 1003)
	for now = 1006, 1306, 3 do since = window(1, since, {}, {}, now) end
	since = window(1, since, row, {}, 1309)
	unchanged("so does a daemon silent for five minutes: " .. name, spell, since[key])
end
-- The daemon restarts while this window sleeps. The first poll sees no
-- panes on either side, and even the latest spell predates the usual grace.
do
	local function slept()
		Daemon.publish(api, { [A] = true, [B] = true })
		looks[1] = { raw = nil }
		return window(1, start, mine, {}, 1000)
	end
	local before = slept()
	Daemon.publish(api, {})
	local blank = window(1, before, {}, {}, 1600)
	Daemon.publish(api, { [A] = true, [B] = true })
	local back = window(1, blank, { { pane = A, state = "idle" }, { pane = B, state = "idle" } }, {}, 1603)
	check("a restart keeps the unread turn and the dismissal", back[key].from == "working" and back[key].at == 900
		and back[tostring(B)].dismissed and back[tostring(B)].at == 800)

	before = slept()
	Daemon.publish(api, {})
	blank = window(1, before, {}, {}, 1600)
	local still = window(1, blank, {}, {}, 1719)
	check("the first empty poll after sleep gives old spells time to return", still[key] ~= nil and still[tostring(B)] ~= nil)
	local gone = window(1, still, {}, {}, 1720)
	check("repeated empty polls do not renew that grace", gone[key] == nil and gone[tostring(B)] == nil)

	before = slept()
	Daemon.publish(api, { [A] = true })
	local closed = window(1, before, mine, {}, 1600)
	check("a closed pane goes when the daemon still lists its neighbour", closed[tostring(B)] == nil)
	Daemon.publish(api, {})
	local ended = window(1, closed, {}, { A }, 1720)
	check("a tab that now shows a shell gets no restart grace", ended[key] == nil)
	Daemon.publish(api, { [A] = true, [B] = true })
end
-- The app relaunches: the first window polls well before the second one.
local spell = asleep["question"]
looks[1], looks[2] = { raw = nil }, { raw = nil }
local since = { [tostring(B)] = spell }
for now = 1603, 1609, 3 do since = window(1, since, { { pane = A, state = "idle" } }, {}, now) end
since = window(2, since, { { pane = B, state = "waiting_input" } }, {}, 1612)
unchanged("a window that opens second after a relaunch keeps a dismissed question", spell, since[tostring(B)])
looks[1], looks[2] = { raw = nil }, { raw = nil }
since = { [tostring(B)] = spell }
for now = 1603, 1708, 3 do since = window(1, since, { { pane = A, state = "idle" } }, {}, now) end
since = window(2, since, { { pane = B, state = "waiting_input" } }, {}, 1711)
unchanged("also one that opens almost two minutes later", spell, since[tostring(B)])
if failed then error("daemon panes: failed") end
print("all checks passed")
