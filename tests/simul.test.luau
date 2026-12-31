-- Run with: luau tests/simul.test.luau
local simul = require("../lib/simul")
local cache = require("../lib/cache")

local T = require("./helpers/check")
local check = T.check

local function agent(pane: number, state: string, since: number, extra: { [string]: any }?): simul.Agent
	local a: simul.Agent = {
		pane = pane, state = state, name = "a" .. pane, project = "", cwd = "", since = since,
		focused = false, alert = false,
	}
	for key, value in extra or {} do
		(a :: any)[key] = value
	end
	return a
end

-- newly_waiting: only known, unfocused agents that changed to waiting, and
-- none Tern already alerted.
do
	local prev = { [1] = "working", [2] = "working", [3] = "waiting_input", [4] = "idle", [5] = "working", [7] = "working", [8] = "working", [9] = "idle" }
	local now = {
		agent(1, "idle", 0), -- turn ended: the finished event handles it, not the poll
		agent(2, "waiting_input", 0), -- waiting
		agent(3, "waiting_input", 0), -- still waiting: unchanged
		agent(4, "idle", 0), -- unchanged
		agent(5, "exited", 0), -- exit: no toast
		agent(6, "waiting_input", 0), -- new pane: no toast
		agent(7, "waiting_input", 0, { focused = true }), -- the user is looking at it
		agent(8, "working", 0), -- unchanged
		agent(9, "waiting_input", 0, { alert = true }), -- idle to waiting: Tern announced it, so no toast
	}
	local got = {}
	for _, a in simul.newly_waiting(prev, now) do
		table.insert(got, a.pane)
	end
	local text = table.concat(got, ",")
	check("only a known, unfocused pane that began waiting counts", text == "2", text)

	-- Several in one poll: only the waits Tern did not announce are counted.
	local prev3 = { [11] = "working", [12] = "working", [13] = "working" }
	local now3 = {
		agent(11, "waiting_input", 0),
		agent(12, "waiting_input", 0, { alert = true }),
		agent(13, "waiting_input", 0, { alert = true }),
	}
	local kept = simul.newly_waiting(prev3, now3)
	check("a poll leaves Tern's alerted waits out", #kept == 1 and kept[1].pane == 11)
end

-- finish_kind: done and failed notify unless the pane is focused or Tern alerted.
do
	check("done notifies finished", simul.finish_kind("done", agent(1, "idle", 0)) == "finished")
	check("failed notifies failed", simul.finish_kind("failed", agent(1, "idle", 0)) == "failed")
	check("exited is not a finished turn", simul.finish_kind("exited", agent(1, "idle", 0)) == nil)
	check("closed is not a finished turn", simul.finish_kind("closed", agent(1, "idle", 0)) == nil)
	check("the focused pane does not notify", simul.finish_kind("done", agent(1, "idle", 0, { focused = true })) == nil)
	check("a finish Tern announced does not notify", simul.finish_kind("failed", agent(1, "idle", 0, { alert = true })) == nil)
end

-- track: keeps times of unchanged states, stamps changed and new ones, keeps
-- panes another window may list for a while, then drops them.
-- You dismiss a question, answer it in the pane, and the next one opens before
-- a look sees the agent work (parallel approvals).
do
	local function waiting(ids, at, now, since)
		return (simul.track(since, { { pane = 1, state = "waiting_input", waits = ids, waits_at = at } }, now))
	end
	local clock = os.time()
	local first = waiting({ "a1" }, clock, clock, {})
	local dismissed = simul.dismiss(first, 1, nil, nil, nil, nil, { "a1" }, clock)
	check("waits: a dismissal keeps what it covered", dismissed["1"].dismissed == true and dismissed["1"].dismissed_waits[1] == "a1")
	check("waits: the same question stays dismissed", waiting({ "a1" }, clock + 2, clock + 2, dismissed)["1"].dismissed == true)
	check("waits: a further one behind it does not bring it back", waiting({ "a1", "b2" }, clock + 2, clock + 2, dismissed)["1"].dismissed == true)
	local next_one = waiting({ "b2" }, clock + 2, clock + 2, dismissed)["1"]
	check("waits: the next question is a new spell in Needs you", next_one.dismissed == nil and next_one.at == clock + 2 and next_one.from == "working")
	check("waits: an old writer's feed ends nothing", waiting(nil, nil, clock + 2, dismissed)["1"].dismissed == true)
	check("waits: a feed from before the card ends nothing", waiting({ "z9" }, clock - 3, clock + 2, dismissed)["1"].dismissed == true)
	local both = simul.dismiss(waiting({ "a1", "b2" }, clock, clock, {}), 1, nil, nil, nil, nil, { "a1", "b2" }, clock)
	check("waits: of two that you dismissed, one answered brings the card back", waiting({ "b2" }, clock + 2, clock + 2, both)["1"].dismissed == nil)
	-- The next question's feed can be older than your press on the first one's card.
	local late = simul.dismiss(first, 1, nil, nil, nil, nil, { "a1" }, clock - 5)
	check("waits: a press on a card that was behind hides nothing", waiting({ "b2" }, clock - 1, clock + 2, late)["1"].dismissed == nil)
	check("waits: kv keeps them", simul.since(both)["1"].dismissed_waits[2] == "b2")
end

do
	local since = {
		["1"] = { state = "working", at = 100, seen = 190 },
		["2"] = { state = "working", at = 100, seen = 190 },
		["8"] = { state = "idle", at = 50, seen = 100 },
		["9"] = { state = "idle", at = 50, seen = 50 },
	}
	local out, changed = simul.track(since, { { pane = 1, state = "working" }, { pane = 2, state = "idle" }, { pane = 3, state = "idle" } }, 200)
	check("track keeps unchanged time", out["1"].at == 100)
	check("track stamps changed state", out["2"].at == 200 and out["2"].state == "idle")
	check("track stamps new pane", out["3"].at == 200)
	check("track keeps a recently seen unlisted pane", out["8"] ~= nil and out["8"].at == 50)
	check("track drops a pane no window listed for long", out["9"] == nil)
	check("track reports change", changed)
	local _, again = simul.track(out, { { pane = 1, state = "working" }, { pane = 2, state = "idle" }, { pane = 3, state = "idle" } }, 210)
	check("track reports no change when nothing moved", not again)
	local later, renewed = simul.track(out, { { pane = 1, state = "working" }, { pane = 2, state = "idle" }, { pane = 3, state = "idle" } }, 250)
	check("track renews seen of a listed pane", renewed and later["1"].seen == 250 and later["1"].at == 100)
	local mixed: simul.Since = {
		["1"] = { state = "idle", at = 100, seen = 190 },
		["2"] = { state = "idle", at = 100, seen = 215 },
		["3"] = { state = "idle", at = 100, seen = 230 },
	}
	local listed = { { pane = 1, state = "idle" }, { pane = 2, state = "idle" }, { pane = 3, state = "idle" } }
	local together, wrote = simul.track(mixed, listed, 250)
	check("one due renewal takes the ones due soon with it", wrote and together["1"].seen == 250 and together["2"].seen == 250 and together["3"].seen == 230)
	local quiet, idle_wrote = simul.track(mixed, listed, 249)
	check("none due: nothing is written", not idle_wrote and quiet["2"].seen == 215)
	check("track drops the unlisted pane once stale", later["8"] == nil)
end

-- An automatic dismissal (the experimental `auto_dismiss` setting) is a
-- dismissal with `auto`: it holds with the spell, across a renewal of `seen`,
-- and goes with it when the state changes, as the dismissal does.
do
	local since: simul.Since = { ["1"] = { state = "idle", at = 100, seen = 100, from = "working" } }
	local auto = simul.dismiss(since, 1, true)
	local manual = simul.dismiss(since, 1)
	check("an automatic dismissal is a dismissal marked auto", auto["1"].dismissed == true and auto["1"].auto == true and since["1"].dismissed == nil)
	check("a dismissal by hand is not marked auto", manual["1"].dismissed == true and manual["1"].auto == nil)
	local renewed = simul.track(auto, { { pane = 1, state = "idle" } }, 100 + 61)
	check("the auto mark holds while the spell does, also when seen renews", renewed["1"].auto == true and renewed["1"].dismissed == true and renewed["1"].seen == 161)
	local working = simul.track(renewed, { { pane = 1, state = "working" } }, 170)
	check("a new state ends the dismissal and its auto mark", working["1"].dismissed == nil and working["1"].auto == nil)
	local read = simul.since({ ["1"] = { state = "idle", at = 1, auto = true }, ["2"] = { state = "idle", at = 1, dismissed = true, auto = true } })
	check("a stored auto mark counts only with its dismissal", read["1"].auto == nil and read["2"].auto == true)
	-- A dismissal keeps its time and the `snooze_alert` setting (0.378.3), read
	-- back only with the dismissal: `snooze_return` at `back` returns only a
	-- card dismissed before its wake time.
	local t0 = os.time()
	local timed = simul.dismiss(since, 1, nil, nil, nil, "10")["1"]
	check("a dismissal keeps when it was made and the alert setting then", timed.dismissed_at ~= nil and timed.dismissed_at >= t0
		and timed.dismissed_at <= os.time() and timed.dismissed_alert == "10")
	local stored = simul.since({
		["1"] = { state = "idle", at = 1, dismissed_at = 5, dismissed_alert = "10" },
		["2"] = { state = "idle", at = 1, dismissed = true, dismissed_at = 5, dismissed_alert = "10" },
		["3"] = { state = "idle", at = 1, dismissed = true, dismissed_alert = "7" },
	})
	check("a stored dismissal time and alert count only with their dismissal, the alert only as a choice",
		stored["1"].dismissed_at == nil and stored["1"].dismissed_alert == nil
			and stored["2"].dismissed_at == 5 and stored["2"].dismissed_alert == "10" and stored["3"].dismissed_alert == nil)
	-- A poll that waited may hold an agent of an older spell: its dismissal
	-- names that spell, and a newer one another window stored stays as it is.
	local newer: simul.Since = { ["1"] = { state = "waiting_input", at = 130, seen = 130, from = "idle" } }
	check("a dismissal for a spell that has moved on changes nothing", simul.dismiss(newer, 1, true, { state = "idle", at = 100 }) == newer)
	check("a dismissal for the stored spell goes through", simul.dismiss(since, 1, true, { state = "idle", at = 100 })["1"].dismissed == true)
	-- Another idle spell in the same second (work and idle again within it):
	-- the state before began at another time, so it is another spell.
	local same_second: simul.Since = { ["1"] = { state = "idle", at = 100, seen = 100, from = "working", from_at = 100 } }
	check("a new spell in the same second is still another spell", simul.dismiss(same_second, 1, true, { state = "idle", at = 100, from_at = 40 }) == same_second)
end

-- A card you read in Simul (0.388.0, lib/read.luau): `mark_read` marks the
-- spell it names, which then counts as seen despite Tern's alert, until a
-- new spell; a late read of an older spell changes nothing.
do
	local since: simul.Since = { ["1"] = { state = "idle", at = 100, seen = 100, from = "working", from_at = 40 } }
	local read = simul.mark_read(since, 1, 100)
	check("a read marks the current spell", read["1"].read == true and read["1"].at == 100 and since["1"].read == nil)
	check("a read of another spell changes nothing", simul.mark_read(since, 1, 90) == since and simul.mark_read(since, 1, 130) == since)
	check("a read of a pane with no entry changes nothing", simul.mark_read(since, 2, 100) == since)
	local again, again_ok = simul.mark_read(read, 1, 100)
	check("a second read changes nothing and says the spell is read", again == read and again_ok)
	local other_state, other_ok = simul.mark_read(since, 1, 100, "waiting_input")
	check("a read of the same second in another state changes nothing", other_state == since and not other_ok)
	local _, idle_ok = simul.mark_read(since, 1, 100, "idle")
	check("a read that names the spell's state marks it", idle_ok)
	check("the mark is stored and read back", simul.since(read)["1"].read == true and simul.since({ ["1"] = { state = "idle", at = 1, read = "yes" } })["1"].read == nil)
	local renewed = simul.track(read, { { pane = 1, state = "idle", alert = true } }, 100 + 61)
	check("the mark holds while the spell does", renewed["1"].read == true)
	local working = simul.track(renewed, { { pane = 1, state = "working" } }, 170)
	check("a new state is a new spell, unread", working["1"].read == nil)
	-- The first spell a window recorded (no `from`) can show an earlier start
	-- on its card (the transcript's, simul.state_began): its read matches.
	local first: simul.Since = { ["1"] = { state = "idle", at = 100, seen = 100 } }
	check("the first spell takes a read of its card's earlier start", simul.mark_read(first, 1, 80)["1"].read == true
		and simul.mark_read(first, 1, 120) == first)
	-- During an exit the held idle spell is the card's.
	local exited: simul.Since = { ["1"] = { state = "exited", at = 150, seen = 150, from = "idle", from_at = 100, held = since["1"] } }
	local marked = simul.mark_read(exited, 1, 100)
	check("during an exit the held spell is marked", marked["1"].held ~= nil and (marked["1"].held :: any).read == true and marked["1"].state == "exited")
	check("a card read in Simul is seen though Tern's alert stays",
		simul.seen(agent(1, "idle", 100, { from = "working", read = true, alert = true }))
			and not simul.seen(agent(1, "idle", 100, { from = "working", alert = true })))
end

-- Snooze (0.79.0): a dismissal marked snoozed; it holds with the spell, goes
-- with it when the state changes, and wake takes it back.
do
	local since: simul.Since = { ["1"] = { state = "waiting_input", at = 100, seen = 100, from = "working" } }
	local snoozed = simul.dismiss(since, 1, nil, nil, true)
	check("a snooze is a dismissal marked snoozed", snoozed["1"].dismissed == true and snoozed["1"].snoozed == true and since["1"].snoozed == nil)
	local renewed = simul.track(snoozed, { { pane = 1, state = "waiting_input" } }, 100 + 61)
	check("the snooze holds while the spell does", renewed["1"].snoozed == true and renewed["1"].dismissed == true)
	check("a new state ends the snooze", simul.track(renewed, { { pane = 1, state = "working" } }, 170)["1"].snoozed == nil)
	local woken = simul.wake(renewed, 1)
	check("wake takes the snooze and the dismissal back, the spell stays", woken["1"].dismissed == nil and woken["1"].snoozed == nil and woken["1"].at == 100)
	check("wake leaves an agent that is not dismissed as it is", simul.wake(since, 1) == since)
	local read = simul.since({ ["1"] = { state = "idle", at = 1, snoozed = true }, ["2"] = { state = "idle", at = 1, dismissed = true, snoozed = true } })
	check("a stored snooze counts only with its dismissal", read["1"].snoozed == nil and read["2"].snoozed == true)
	-- A snoozed card's own wake time (0.82.0): only on a snooze, kept with the
	-- spell, gone with a wake or a new snooze.
	local own = simul.snooze_alert(renewed, 1, "10")
	check("a snoozed pane takes its own wake time", own["1"].snooze_alert == "10" and renewed["1"].snooze_alert == nil)
	check("a pane that is not snoozed takes none", simul.snooze_alert(since, 1, "10") == since)
	check("the wake time holds with the spell", simul.track(own, { { pane = 1, state = "waiting_input" } }, 200)["1"].snooze_alert == "10")
	check("wake and a new snooze drop it", simul.wake(own, 1)["1"].snooze_alert == nil and simul.dismiss(own, 1, nil, nil, true)["1"].snooze_alert == nil)
	check("a stored wake time counts only with its snooze", simul.since({ ["1"] = { state = "idle", at = 1, dismissed = true, snooze_alert = "2" }, ["2"] = { state = "idle", at = 1, dismissed = true, snoozed = true, snooze_alert = "2" } })["2"].snooze_alert == "2" and simul.since({ ["1"] = { state = "idle", at = 1, dismissed = true, snooze_alert = "2" } })["1"].snooze_alert == nil)
	-- A crew snooze's group (0.353.0): kept with the snooze, read back, and on
	-- a wake kept as the group the pane woke with, until its spell ends.
	local grouped = simul.snooze_group(renewed, 1, "g", { 1, 2 })
	check("a snoozed pane takes its group", grouped["1"].snooze_group == "g" and grouped["1"].snooze_panes[2] == 2 and simul.snooze_group(since, 1, "g", { 1 }) == since)
	local stored = simul.since(simul.track(grouped, { { pane = 1, state = "waiting_input" } }, 200))
	check("the group holds with the spell and reads back", stored["1"].snooze_group == "g" and stored["1"].snooze_panes[1] == 1)
	local up = simul.wake(grouped, 1)
	check("a wake keeps the group it woke with", up["1"].woke_group == "g" and up["1"].snooze_group == nil and up["1"].snooze_panes == nil)
	check("a new state drops it", simul.track(up, { { pane = 1, state = "working" } }, 300)["1"].woke_group == nil)
	local marks = simul.woke_mark({ old = 100, keep = 950, bad = "x" }, "g", 1000)
	check("a group's wake mark lasts while its snoozes can still land", marks.g == 1000 and marks.keep == 950 and marks.old == nil and marks.bad == nil and simul.woke(marks, "g") and not simul.woke(marks, "h") and not simul.woke(nil, "g"))
end

-- track records when the state before this one began (`from_at`), keeps it
-- while the state holds, and reads it back only as a number.
do
	local working = simul.track({}, { { pane = 1, state = "working" } }, 100)
	local idle = simul.track(working, { { pane = 1, state = "idle" } }, 160)
	check("a new spell records when the one before it began", idle["1"].from == "working" and idle["1"].from_at == 100 and idle["1"].at == 160)
	local renewed = simul.track(idle, { { pane = 1, state = "idle" } }, 160 + 61)
	check("the working start holds while the spell does", renewed["1"].from_at == 100)
	check("a stored working start reads back only as a number", simul.since({ ["1"] = { state = "idle", at = 1, from_at = "x" } })["1"].from_at == nil)
end

-- track: a window that opens after none ran finds every `seen` old, and Tern
-- lists some agents only after its first polls. Their spells stay until the
-- window has watched as long as an unlisted pane is kept, so a finished turn
-- (from, a restart's turn, a dismissal) survives the relaunch.
do
	local since: simul.Since = {
		["1"] = { state = "idle", at = 900, seen = 1000, from = "working" },
		["2"] = { state = "idle", at = 800, seen = 1000, from = "working", restarted = true, turn = true },
		["3"] = { state = "idle", at = 700, seen = 1000, from = "working", dismissed = true },
	}
	local first = simul.track(since, { { pane = 1, state = "idle" } }, 3600, 3600)
	check("a window's first poll keeps the spells of agents it does not list yet", first["2"] == since["2"] and first["3"] == since["3"])
	local second = simul.track(first, { { pane = 1, state = "idle" }, { pane = 2, state = "idle" }, { pane = 3, state = "idle" } }, 3601, 3600)
	local late = second["2"]
	check(
		"an agent listed late keeps its finished turn",
		late.at == 800 and simul.needs_you(agent(2, "idle", late.at, { from = late.from, restarted = late.restarted, turn = late.turn }))
	)
	check("an agent listed late keeps its dismissal", second["3"].dismissed == true and second["3"].at == 700)
	check("a spell the window never lists stays two minutes past its start", simul.track(first, { { pane = 1, state = "idle" } }, 3719, 3600)["2"] ~= nil)
	local gone = simul.track(first, { { pane = 1, state = "idle" } }, 3720, 3600)
	check("then it goes", gone["2"] == nil and gone["3"] == nil)
end

-- track: `/clear` after a finished turn leaves nothing that needs you.
do
	local function idle(since, now: number, cleared_at: number?)
		return simul.track(since, { { pane = 1, state = "idle", omp_session = "a", cleared_at = cleared_at } }, now, 100)
	end
	local function needs(since): boolean
		local s = since["1"]
		return simul.needs_you(agent(1, "idle", s.at, { from = s.from, alerted = s.alerted, dismissed = s.dismissed, turn = s.turn, restarted = s.restarted }))
	end
	local worked = simul.track({}, { { pane = 1, state = "working", omp_session = "a" } }, 1000, 100)
	local ended = idle(worked, 1100)
	check("a finished turn needs you", needs(ended))
	local cleared = idle(ended, 1160, 1150)
	check("after /clear it does not", not needs(cleared) and cleared["1"].from == nil and cleared["1"].at == 1160)
	check("and the plain spell stays", idle(cleared, 1163, 1150)["1"].at == 1160)
	local function reply(at: number)
		return simul.track(simul.since(cleared), { { pane = 1, state = "idle", omp_session = "a", alert = true, turn_at = at } }, 1161)
	end
	check("an old reply cannot revive the alert after /clear", not simul.spell_alert(reply(1159)["1"], true))
	local short = reply(1160)
	check("a same-second reply after /clear keeps its alert across a reload", simul.spell_alert(short["1"], true) and needs(simul.since(short)))
	local first = simul.track({}, { { pane = 1, state = "idle", omp_session = "a", alert = true, cleared_at = 1160 } }, 1160)
	check("an empty conversation on the first poll ignores a standing alert", not needs(first) and not simul.spell_alert(first["1"], true))
	-- A short turn after the clear: the facts from before it say "cleared" still.
	local again = idle(simul.track(cleared, { { pane = 1, state = "working", omp_session = "a" } }, 1200, 100), 1203, 1150)
	check("a turn after the clear needs you", needs(again) and needs(idle(again, 1206, 1150)))
	check("a snoozed one goes too", not needs(idle(simul.dismiss(ended, 1, nil, nil, true), 1160, 1150)) and idle(simul.dismiss(ended, 1, nil, nil, true), 1160, 1150)["1"].snoozed == nil)
end

-- Tern names the new session before the feed or transcript arrives, but
-- its alert for the unread turn of the old session still stands.
do
	local function poll(since, state, session, at, turn)
		return simul.track(since, { { pane = 1, state = state, program = "omp", omp_session = session,
			alert = state == "idle", turn_at = turn } }, at)
	end
	local function needs(times)
		local e = times["1"]
		return simul.needs_you(agent(1, e.state, e.at, { from = e.from, alerted = e.alerted, alert = simul.spell_alert(e, true) }))
	end
	local old = poll(poll({}, "working", "old", 100), "idle", "old", 120)
	check("the unread turn needs you", needs(old))
	local switched = poll(old, "idle", "new", 121)
	check("a new session drops the old raw alert without a feed", not needs(switched) and switched["1"].session == "new")
	check("the stale alert stays out after a reload", not needs(poll(simul.since(switched), "idle", "new", 125)))
	local quick = poll(switched, "idle", "new", 132, 131)
	check("a new turn between polls keeps its alert", needs(quick) and simul.spell_alert(quick["1"], true))
	local working = poll(old, "working", "old", 140)
	local done = poll(working, "idle", "new", 151, 150)
	check("a turn that names its session on completion keeps its alert", needs(done) and simul.spell_alert(done["1"], true))
	local plain = simul.track({}, { { pane = 1, state = "idle", program = "omp", omp_session = "old" } }, 160)
	local unseen = poll(plain, "idle", "new", 171, 170)
	check("a new alert and a new reply on a session switch count even without a working poll",
		needs(unseen) and simul.spell_alert(unseen["1"], true))
end

-- track: a daemon that stands still for minutes. A running window shows its
-- idle panes as exited, then idle again with the same omp session.
do
	local since: simul.Since = {
		["1"] = { state = "idle", at = 900, seen = 1000, from = "working", session = "a" },
	}
	local out = simul.track(since, { { pane = 1, state = "exited" } }, 1010, 100)
	local back = simul.track(out, { { pane = 1, state = "idle", omp_session = "a" } }, 1600, 100)
	check("a finished turn comes back after a long daemon stop", back["1"].from == "working" and back["1"].at == 900, tostring(back["1"].from))
	local other = simul.track(out, { { pane = 1, state = "idle", omp_session = "b" } }, 1600, 100)
	check("another session does not bring it back", other["1"].from ~= "working")
	local unnamed = simul.track(out, { { pane = 1, state = "idle" } }, 1600, 100)
	check("nor does one that is not known", unnamed["1"].from ~= "working")
end

-- track: the Mac was off for hours. The window's first poll comes before the
-- host half has published any session, or knows only a folder match.
do
	local function step(spell: simul.Spell, now: number, row: any): simul.Spell
		row.pane, row.state, row.program = 1, row.state or "idle", row.program or "omp"
		return simul.track(simul.since({ ["1"] = spell }), { row }, now, 9600)["1"]
	end
	local function boot(spell: simul.Spell, row: any): simul.Spell
		return step(step(spell, 1010, { state = "exited", omp_session = "a" }), 9600, row)
	end
	local done: simul.Spell = { state = "idle", at = 900, seen = 1000, from = "working", from_at = 800, alerted = true, session = "a", program = "omp" }
	for what, row in { ["no session"] = {}, ["a folder match"] = { omp_session = "b", guessed = true } } :: { [string]: any } do
		local early = boot(done, table.clone(row))
		check("with " .. what .. " a turn is not back before its session is known", early.from == "exited" and early.at == 9600 and early.alerted == nil)
		early = step(early, 9670, table.clone(row))
		local back = step(early, 9680, { omp_session = "a", turn_at = 899 })
		check("and is back whole once it is, after " .. what,
			back.from == "working" and back.at == 900 and back.from_at == 800 and back.alerted == true and back.returned == true and back.held == nil, tostring(back.from))
		-- Its last reply can be from before or during the held turn's work.
		for _, turn_at in { 0, 850, 950 } do
			local other = step(early, 9680, { omp_session = "b", turn_at = if turn_at > 0 then turn_at else nil })
			other = step(other, 9684, { omp_session = "b", turn_at = if turn_at > 0 then turn_at else nil })
			check(`another session drops it after {what} ({turn_at})`, other.from == nil and other.alerted == nil and other.held == nil and other.session == "b", tostring(other.from))
		end
	end
	local early = boot(done, {})
	check("another program drops it", step(early, 9612, { program = "claude" }).held == nil)
	local snoozed = table.clone(done)
	snoozed.dismissed, snoozed.dismissed_at, snoozed.snoozed = true, 950, true
	local kept = step(boot(snoozed, {}), 9612, { omp_session = "a", turn_at = 899 })
	check("a snooze comes back too", kept.dismissed == true and kept.snoozed == true and kept.dismissed_at == 950 and kept.at == 900)
	check("and passes to no other session", step(boot(snoozed, {}), 9612, { omp_session = "b", turn_at = 850 }).dismissed == nil)
	local put_away = step(simul.dismiss({ ["1"] = early }, 1)["1"], 9612, { omp_session = "a", turn_at = 899 })
	check("what you dismiss meanwhile stays dismissed", put_away.dismissed == true and put_away.dismissed_at ~= nil and put_away.at == 900)
	local slept = simul.dismiss({ ["1"] = boot(snoozed, {}) }, 1, nil, nil, true)
	local woken = simul.wake(slept, 1)["1"]
	for what, spell in { ["at once"] = woken, ["after a second exit"] = step(step(woken, 9603, { state = "exited" }), 9605, {}) } do
		local up = step(spell, 9612, { omp_session = "a", turn_at = 899 })
		check("what you wake meanwhile stays awake " .. what, up.at == 900 and up.dismissed == nil and up.snoozed == nil and up.dismissed_at == nil and up.woke == true)
	end
	local cleared = step(early, 9612, { omp_session = "a", cleared_at = 9600 })
	check("a turn that /clear took away does not come back", cleared.from ~= "working" and cleared.alerted == nil and cleared.held == nil)
	local restarted = simul.settle_restarts({ ["1"] = early }, { ["1"] = { began = 9600 } }, 9601, 120, 30)["1"]
	restarted = step(step(restarted, 9603, { state = "exited" }), 9605, {})
	check("nor does one from before a restart", step(restarted, 9612, { omp_session = "a" }).from ~= "working")
	local failed = simul.dismiss({ ["1"] = early }, 1)
	failed = step(simul.finish(failed, 1, "failed", (failed["1"].dismissed_at :: number) + 1)["1"], 9612, { omp_session = "a" })
	check("a result that comes meanwhile stays", failed.result == "failed" and failed.dismissed == true and failed.held == nil)
	-- A turn that ends before the session is known is the newer one.
	local ended = simul.finish({ ["1"] = early }, 1, "done", 9601)["1"]
	check("a turn that ends meanwhile replaces it", ended.at == 9601 and ended.from == "working" and ended.held == nil)
	check("and passes to no other session", step(ended, 9612, { omp_session = "b" }).from == nil)
	-- The daemon restarts once more before the session is known.
	local again = step(step(early, 9603, { state = "exited" }), 9605, {})
	check("a second exit neither brings it back unproven nor loses it", again.from == "exited" and step(again, 9612, { omp_session = "a" }).at == 900)
	local far = step(step(early, 9603, { state = "exited" }), 9900, {})
	check("nor does a long second exit", far.from == "exited" and far.at == 9900 and step(far, 9912, { omp_session = "a" }).at == 900)
	-- What you did on the card before a second exit is the card's, whichever
	-- session the pane then turns out to run.
	local marked = simul.mark_read(simul.dismiss({ ["1"] = early }, 1, nil, nil, true), 1, early.at)["1"]
	marked = step(step(marked, 9603, { state = "exited" }), 9605, {})
	check("a second exit keeps the snooze and the read", marked.snoozed == true and marked.read == true and marked.at == early.at)
	check("also for another session", step(marked, 9612, { omp_session = "b", turn_at = 850 }).snoozed == true)
	local own = step(marked, 9612, { omp_session = "a", turn_at = 899 })
	check("and for its own", own.snoozed == true and own.read == true and own.at == 900)
	local plain: simul.Spell = { state = "idle", at = 900, seen = 1000, session = "a", program = "omp" }
	local alerted = boot(plain, { alert = true })
	check("a spell with no turn is not held, and an alert shows", alerted.held == nil and simul.spell_alert(alerted, true))
end

-- Track through a Tern update: the app starts again,
-- which clears every Tern alert, and the session daemon starts again, which
-- runs each omp again in its pane. The window listed idle panes as exited
-- for 2 to 3 s, then idle, and their finished turns left the queue.
do
	local function card(pane: number, s: simul.Spell, extra: { [string]: any }?): simul.Agent
		local a = agent(pane, s.state, s.at, { from = s.from, looked = s.looked, dismissed = s.dismissed, restarted = s.restarted, turn = s.turn, alerted = s.alerted })
		for key, value in extra or {} do
			(a :: any)[key] = value
		end
		return a
	end
	local since: simul.Since = {
		["1"] = { state = "idle", at = 900, seen = 990, from = "working", from_at = 800, looked = true, result = "done" },
		["2"] = { state = "idle", at = 900, seen = 990, from = "working", from_at = 800, dismissed = true },
		["3"] = { state = "idle", at = 900, seen = 990 }, -- never in the queue
		["4"] = { state = "working", at = 950, seen = 990, from = "idle" },
	}
	local exited = simul.track(since, {
		{ pane = 1, state = "exited" }, { pane = 2, state = "exited" }, { pane = 3, state = "exited" }, { pane = 4, state = "exited" },
	}, 1001)
	check("an exit holds the idle spell it cuts short", exited["1"].held ~= nil and exited["1"].held.at == 900 and exited["1"].held.held == nil and exited["4"].held == nil)
	local gone = simul.track(simul.since(exited), {}, 1002)
	local back = simul.track(gone, {
		{ pane = 1, state = "idle" }, { pane = 2, state = "idle" }, { pane = 3, state = "idle" }, { pane = 4, state = "idle" },
	}, 1004)
	local one = back["1"]
	check(
		"a finished turn comes back whole when its omp runs again in place",
		one.at == 900 and one.from == "working" and one.from_at == 800 and one.looked == true and one.result == "done" and one.held == nil
			and simul.needs_you(card(1, one))
	)
	check("a dismissed turn stays dismissed", back["2"].dismissed == true and back["2"].at == 900 and not simul.needs_you(card(2, back["2"])))
	check("an idle agent that did not need you still does not", back["3"].at == 900 and not simul.needs_you(card(3, back["3"])))
	check("a turn cut short by the exit is a new spell", back["4"].from == "exited" and back["4"].at == 1004 and not simul.needs_you(card(4, back["4"])))
	local late = simul.track(exited, { { pane = 1, state = "idle" } }, 1001 + 120)
	check("an exit longer than an unlisted pane is kept ends the spell", late["1"].from == "exited" and late["1"].at == 1121 and not simul.finished(card(1, late["1"])))

	-- Tern's alert outlasts the app: a turn that only the alert marked (its
	-- spell began while no window watched) stays in the queue.
	local alerted = simul.track({ ["5"] = { state = "idle", at = 900, seen = 990 } }, { { pane = 5, state = "idle", alert = true } }, 1000)
	check("an alert on an idle spell is kept on it", alerted["5"].alerted == true and alerted["5"].at == 900)
	local relaunched = simul.track(simul.since(alerted), { { pane = 5, state = "idle", alert = false } }, 1100)
	local five = relaunched["5"]
	check("the turn stays in the queue and unlooked after Tern clears its alerts", five.alerted == true and five.looked ~= true and simul.needs_you(card(5, five)))
	local looked = simul.track(relaunched, { { pane = 5, state = "idle", focused = true } }, 1110)
	check("once looked at it stays, as a finished turn does", looked["5"].looked == true and simul.needs_you(card(5, looked["5"])))
	check("a new state ends it", simul.track(looked, { { pane = 5, state = "working" } }, 1120)["5"].alerted == nil)
	local exit_alert = simul.track({ ["6"] = { state = "exited", at = 900, seen = 990 } }, { { pane = 6, state = "idle", alert = true } }, 1200)
	local kept_exit = simul.track(exit_alert, { { pane = 6, state = "idle", alert = true } }, 1210)
	check("Tern's alert for an omp's exit is kept on no spell", exit_alert["6"].alerted == nil and kept_exit["6"].alerted == nil)
	local restarted = card(7, { state = "idle", at = 900, seen = 990, restarted = true, alerted = true })
	check("a restart's spell counts only the turn it carries", not simul.finished(restarted))

	-- An alert during a spell that came back after an exit is the exit's: it
	-- marks nothing, before or after the focus clears it, and a window that
	-- read the alert before another saw it clear marks nothing either.
	local plain: simul.Since = { ["8"] = { state = "idle", at = 900, seen = 990 } }
	local out8 = simul.track(plain, { { pane = 8, state = "exited", alert = true } }, 1000)
	local back8 = simul.track(out8, { { pane = 8, state = "idle", alert = true } }, 1002)
	local still8 = simul.track(back8, { { pane = 8, state = "idle", alert = true } }, 1005)
	local seen8 = simul.track(still8, { { pane = 8, state = "idle", focused = true } }, 1010)
	local stale8 = simul.track(simul.since(seen8), { { pane = 8, state = "idle", alert = true } }, 1011)
	check(
		"the exit's alert on a spell that comes back is kept on nothing",
		back8["8"].at == 900 and back8["8"].returned == true and still8["8"].alerted == nil and seen8["8"].alerted == nil
			and stale8["8"].alerted == nil and not simul.needs_you(card(8, stale8["8"]))
	)
	check("a new turn's spell is no longer returned", simul.track(stale8, { { pane = 8, state = "working" } }, 1020)["8"].returned == nil)
	local quick = simul.finish(stale8, 8, "done", 1030)
	check(
		"a turn no poll saw work ends the spell that came back, and its alert is kept",
		quick["8"].returned == nil and quick["8"].at == 1030 and quick["8"].from == "working" and simul.needs_you(card(8, quick["8"]))
			and simul.track(quick, { { pane = 8, state = "idle", alert = true } }, 1031)["8"].alerted == true
			and simul.finish(stale8, 8, "exited", 1030)["8"].returned == true
	)
	local dismissed8 = simul.dismiss(stale8, 8, nil, nil)
	local renewed8 = simul.finish(dismissed8, 8, "failed", 1040)["8"]
	check("it ends the dismissal that came back too", renewed8.dismissed == nil and simul.needs_you(card(8, renewed8)))
	local quick_exit = simul.finish(out8, 8, "done", 1001)
	local after_exit = simul.track(quick_exit, { { pane = 8, state = "idle", alert = true } }, 1002)
	check(
		"a turn that ends before a poll sees the pane idle again ends the held spell",
		quick_exit["8"].state == "working" and quick_exit["8"].held == nil and after_exit["8"].from == "working" and after_exit["8"].returned == nil
			and after_exit["8"].alerted == true and simul.needs_you(card(8, after_exit["8"])) and after_exit["8"].result == "done"
	)
	check("an exit result keeps the hold", simul.finish(out8, 8, "exited", 1001)["8"].held ~= nil)
	local alerted9 = simul.track({ ["9"] = { state = "idle", at = 900, seen = 990, alerted = true } }, { { pane = 9, state = "exited" } }, 1000)
	check("an alert from before the exit comes back with the spell", simul.track(alerted9, { { pane = 9, state = "idle", alert = true } }, 1002)["9"].alerted == true)

	-- A card acted on while the exit lasts acts on the spell the exit holds.
	local held: simul.Since = simul.track({ ["10"] = { state = "idle", at = 900, seen = 990, from = "working", from_at = 800 } }, { { pane = 10, state = "exited" } }, 1000)
	local dismissed = simul.dismiss(held, 10, nil, nil)
	local back10 = simul.track(dismissed, { { pane = 10, state = "idle" } }, 1002)
	check("a dismissal made during the exit comes back with the spell", back10["10"].dismissed == true and not simul.needs_you(card(10, back10["10"])))
	local auto = simul.dismiss(held, 10, true, { state = "idle", at = 900, from_at = 800 })
	check("an automatic dismissal of the held spell's card is kept", auto["10"].held.dismissed == true and auto["10"].held.auto == true)
	check("a dismissal of another spell changes nothing", simul.dismiss(held, 10, true, { state = "idle", at = 950, from_at = 800 }) == held)
	local woke = simul.track(simul.wake(simul.dismiss(held, 10, nil, nil, true), 10), { { pane = 10, state = "idle" } }, 1002)
	check("a wake during the exit comes back too", woke["10"].dismissed == nil and woke["10"].snoozed == nil and simul.needs_you(card(10, woke["10"])))
	local snoozed = simul.since(simul.dismiss(held, 10, nil, nil, true))["10"]
	check("a poll that reads the stored state again sees the held spell's snooze", simul.acted(snoozed).snoozed == true and simul.acted(snoozed).at == 900 and simul.acted(back10["10"]) == back10["10"])
	local deep = simul.since({ ["1"] = { state = "exited", at = 1, held = { state = "idle", at = 0, held = { state = "idle", at = 0, held = { state = "idle", at = 0 } } } } })["1"] :: any
	check("since reads held back, two levels at most", deep.held.held ~= nil and deep.held.held.held == nil)
	-- A cancelled ask aborts omp's turn: the wait ends in idle with no work
	-- between. The card stays in the queue at once, not after Tern's alert.
	local waiting = simul.track({}, { { pane = 11, state = "waiting_input" } }, 1000)
	local cancelled = simul.track(waiting, { { pane = 11, state = "idle" } }, 1010)
	check("a wait that ends in idle is a finished turn before any alert",
		cancelled["11"].from == "waiting_input" and cancelled["11"].alerted == nil and simul.needs_you(card(11, cancelled["11"])))
end

-- track: remembers the state a pane left, and that a window had it focused.
do
	local first = simul.track({}, { { pane = 1, state = "working" } }, 100)
	check("track gives a new pane no previous state", first["1"].from == nil and first["1"].looked == nil)
	local idle = simul.track(first, { { pane = 1, state = "idle" } }, 110)
	check("track records the state a pane left", idle["1"].from == "working" and idle["1"].at == 110 and idle["1"].looked == nil)
	local still = simul.track(idle, { { pane = 1, state = "idle" } }, 115)
	check("track keeps from while the state holds", still["1"].from == "working" and still["1"].at == 110)
	local looked, changed = simul.track(idle, { { pane = 1, state = "idle", focused = true } }, 120)
	check("track marks a pane looked once it is focused", looked["1"].looked == true and looked["1"].from == "working" and looked["1"].at == 110 and changed)
	local again, changed_again = simul.track(looked, { { pane = 1, state = "idle", focused = true } }, 121)
	check("track writes the focus mark once", again["1"].looked == true and not changed_again)
	local after = simul.track(looked, { { pane = 1, state = "idle" } }, 130)
	check("track keeps looked when the pane loses focus", after["1"].looked == true)
	local next_turn = simul.track(looked, { { pane = 1, state = "working" } }, 140)
	check("track clears looked on a new state", next_turn["1"].looked == nil and next_turn["1"].from == "idle")
	local seen_focused = simul.track({}, { { pane = 2, state = "idle", focused = true } }, 150)
	check("track marks a new pane looked when it is focused", seen_focused["2"].looked == true)
	local renewed = simul.track(looked, { { pane = 1, state = "idle" } }, 200)
	check("track keeps from and looked when renewing seen", renewed["1"].seen == 200 and renewed["1"].from == "working" and renewed["1"].looked == true)
end

-- since: keeps known keys of the right type from the stored map.
do
	local s = simul.since({
		["1"] = { state = "idle", at = 5, seen = 9, from = "working", looked = true },
		["2"] = { state = "idle", at = 5 },
		["3"] = { state = 4, at = 5 },
		["4"] = { state = "idle", at = 5, from = 7, looked = "yes" },
		[5] = { state = "idle", at = 5 },
	})
	check("since keeps a complete entry", s["1"].state == "idle" and s["1"].seen == 9 and s["1"].from == "working" and s["1"].looked == true)
	check("since takes seen from at when absent", s["2"].seen == 5 and s["2"].from == nil and s["2"].looked == nil)
	check("since drops entries of the wrong type", s["3"] == nil and s["5"] == nil)
	check("since drops fields of the wrong type", s["4"].from == nil and s["4"].looked == nil)
	check("since of nothing is empty", next(simul.since(nil)) == nil and next(simul.since("x")) == nil)
end

-- began: when the transition into a state began, for a claim.
do
	local since = { ["7"] = { state = "idle", at = 300, seen = 301 } }
	check("began is the time the pane entered the state", simul.began(since, 7, "idle", 400) == 300)
	check("began is now while the shared map still has the old state", simul.began(since, 7, "working", 400) == 400)
	check("began is now for an unknown pane", simul.began(since, 8, "idle", 400) == 400)
end

-- claim: two windows share one claim per transition.
do
	-- Windows A and B both see pane 3 start waiting at t = 100.
	local won_a, after_a = simul.claim({}, 3, "waiting", 100, 101, "A")
	check("the first window to claim a transition wins", won_a and after_a["3:waiting"].owner == "A")
	-- B reads what A stored, then tries the same transition.
	local won_b, after_b = simul.claim(after_a, 3, "waiting", 100, 101, "B")
	check("a second window claiming the same transition loses", not won_b and after_b == after_a)
	local close_b = simul.claim(after_a, 3, "waiting", 101, 102, "B")
	check("a began a second apart is the same transition", not close_b)
	local far_b = simul.claim(after_a, 3, "waiting", 103, 103, "B")
	check("a began more than the slack apart is a new transition", far_b)
	local again_a = simul.claim(after_a, 3, "waiting", 100, 102, "A")
	check("a window does not claim its own transition twice", not again_a)
	-- The same pane waits again later: a new transition, claimed by whoever is first.
	local won_next, after_next = simul.claim(after_a, 3, "waiting", 500, 501, "B")
	check("a new wait of the same pane is a new claim", won_next and after_next["3:waiting"].owner == "B" and after_next["3:waiting"].began == 500)
	local lost_late = simul.claim(after_next, 3, "waiting", 500, 502, "A")
	check("the other window loses the new wait too", not lost_late)
	-- Other panes and other kinds are separate transitions.
	local won_other_pane = simul.claim(after_a, 4, "waiting", 100, 101, "B")
	local won_finished_other, after_other = simul.claim(after_a, 3, "failed", 100, 101, "B")
	local won_finished = simul.claim(after_other, 3, "finished", 100, 101, "A")
	check("another pane claims separately", won_other_pane)
	check("a failure claims separately from the wait", won_finished_other and after_other["3:waiting"].owner == "A" and after_other["3:failed"].owner == "B")
	check("a finish claims separately from a wait", won_finished)
	-- Claims older than the keep time are dropped when a new one is stored.
	local old = { ["9:waiting"] = { began = 1, at = 1, owner = "A" }, ["3:waiting"] = { began = 90, at = 100, owner = "A" } }
	local _, pruned = simul.claim(old, 5, "finished", 1000, 1000, "B")
	check("claim drops stale claims", pruned["9:waiting"] == nil and pruned["3:waiting"] == nil and pruned["5:finished"] ~= nil)
	-- A claim read back decides a race: whoever wrote last holds it.
	local _, a_wrote = simul.claim({}, 6, "finished", 50, 50, "A")
	local _, b_wrote = simul.claim({}, 6, "finished", 50, 50, "B") -- B read before A stored, then overwrote it
	check("holds is true for the window whose claim is stored", simul.holds(b_wrote, 6, "finished", 50, "B"))
	check("holds is false for the window that was overwritten", not simul.holds(b_wrote, 6, "finished", 50, "A"))
	check("holds is false for another transition", not simul.holds(a_wrote, 6, "finished", 80, "A"))
	check("holds is false with no claim", not simul.holds({}, 6, "finished", 50, "A"))
	-- Stored claims come back through tern.kv as JSON.
	local read = simul.claims({ ["3:waiting"] = { began = 1, at = 2, owner = "A" }, bad = { began = "x" }, [4] = {} })
	check("claims keeps well formed entries", read["3:waiting"].owner == "A" and read.bad == nil and next(simul.claims(nil)) == nil)
end

-- unseen and attention: the agents that need the user, in queue order; cycles;
-- empty means clear. Without cache facts every agent is "unknown": a waiting
-- agent comes before one that only finished, longest wait first.
do
	local list = {
		agent(1, "working", 0),
		agent(2, "waiting_input", 50), -- waited since 50
		agent(3, "idle", 70, { from = "working" }), -- finished at 70, unseen
		agent(4, "waiting_input", 20), -- waited since 20: longest
		agent(5, "idle", 90, { from = "working" }), -- finished at 90, unseen
		agent(6, "idle", 80, { from = "working", looked = true }), -- finished and looked at: still queued
		agent(7, "idle", 60), -- idle since it started: never finished a turn
		agent(8, "idle", 85, { from = "waiting_input" }), -- a wait that ended in idle (a cancelled ask): finished
		agent(9, "idle", 95, { from = "working", focused = true }), -- the user is looking at it: still queued
		agent(10, "idle", 40, { alert = true }), -- Tern's alert still stands
		agent(11, "exited", 99, { from = "working" }),
	}
	local order = {}
	for _, a in simul.attention(list, 200) do
		table.insert(order, a.pane)
	end
	local text = table.concat(order, ",")
	check("with no cache facts, waiting comes first, then finished, longest wait first", text == "4,2,10,3,6,8,5,9", text)
	check("a finished turn stays queued while the user looks at it, and after", simul.needs_you(list[9]) and simul.needs_you(list[6]))
	check("a finished turn leaves the queue once the agent is prompted again", not simul.needs_you(agent(9, "working", 96, { from = "idle" })))
	check("a finished turn leaves the queue once the agent exits", not simul.needs_you(list[11]))
	check("a wait that ended in idle is queued as a finished turn; an agent idle since it started is not", simul.needs_you(list[8]) and not simul.needs_you(list[7]))
	check("an agent the user is on is seen", simul.seen(agent(9, "idle", 95, { from = "working", focused = true })))
	check("a finish looked at during its spell is seen", simul.seen(agent(6, "idle", 80, { from = "working", looked = true })))
	check("a finish nobody has looked at is not seen", not simul.seen(agent(5, "idle", 90, { from = "working" })))
	check("a turn that ended in the focused pane of a window behind another app is not seen while Tern's alert stands",
		not simul.seen(agent(9, "idle", 95, { from = "working", focused = true, looked = true, alert = true })))
	check("a waiting agent looked at during its wait is seen; one not looked at is not",
		simul.seen(agent(2, "waiting_input", 50, { looked = true })) and not simul.seen(agent(2, "waiting_input", 50)))
	check("after a restart, a seen turn stays seen despite Tern's alert for the old omp's exit; an unseen one stays unseen",
		simul.seen(agent(1, "idle", 90, { restarted = true, turn = true, looked = true, alert = true }))
			and not simul.seen(agent(1, "idle", 90, { restarted = true, turn = true, alert = true })))

	local function walk(focused: number?, steps: number): string
		local visited = {}
		for _ = 1, steps do
			local target = simul.next_attention(list, focused, 200)
			if target == nil then
				table.insert(visited, "none")
				break
			end
			table.insert(visited, target.pane)
			focused = target.pane
		end
		return table.concat(visited, ",")
	end
	local from_working = walk(1, 6)
	check("next attention starts with the head and cycles", from_working == "4,2,10,3,6,8", from_working)
	local from_last = walk(9, 2)
	check("next attention wraps from the last to the first", from_last == "4,2", from_last)
	local from_unlisted = walk(nil, 1)
	check("next attention with no focus is the head", from_unlisted == "4", from_unlisted)
	check("next attention from a waiting agent is the next one", simul.next_attention(list, 4, 200).pane == 2)
	check("head is the first of the queue", simul.head(list, 200).pane == 4)

	local clear = { agent(1, "working", 0), agent(2, "idle", 5), agent(3, "idle", 6, { from = "exited" }), agent(4, "exited", 7, { from = "working" }) }
	check("nothing needs the user: attention is empty", #simul.attention(clear, 200) == 0)
	check("nothing needs the user: next attention is nil", simul.next_attention(clear, 1, 200) == nil)
	check("nothing needs the user: no head", simul.head(clear, 200) == nil)
	check("no agents: next attention is nil", simul.next_attention({}, nil, 200) == nil)

	local only = { agent(8, "waiting_input", 5), agent(9, "working", 1) }
	local self_target = simul.next_attention(only, 8, 200)
	check("the only agent that needs the user is itself", self_target ~= nil and self_target.pane == 8)
	check("previous attention goes back one place and wraps", simul.next_attention(list, 2, 200, -1).pane == 4 and simul.next_attention(list, 4, 200, -1).pane == 9)
	check("previous attention from outside the queue is its last", simul.next_attention(list, 1, 200, -1).pane == 9)

	-- dismiss: out of the queue until the state changes.
	local since = { ["4"] = { state = "waiting_input", at = 20, seen = 20 } }
	local dismissed = simul.dismiss(since, 4)
	check("dismiss marks the spell and leaves the input alone", dismissed["4"].dismissed == true and since["4"].dismissed == nil)
	local kept = simul.track(dismissed, { { pane = 4, state = "waiting_input" } }, 100)
	check("a dismissal holds while the state holds", kept["4"].dismissed == true)
	local changed = simul.track(dismissed, { { pane = 4, state = "working" } }, 100)
	check("a dismissal ends when the state changes", changed["4"].dismissed == nil)
	check("a dismissed agent is not queued", not simul.needs_you(agent(4, "waiting_input", 20, { dismissed = true })))
	check("dismissing an unknown pane changes nothing", simul.dismiss(since, 99) == since)

	-- remember / previous_agent: the most recent agent other than this one.
	local alive = { [1] = true, [2] = true, [3] = true }
	local r = simul.remember({}, 1, alive, 8)
	r = simul.remember(r, 2, alive, 8)
	r = simul.remember(r, 2, alive, 8)
	check("remember moves the focused agent to the front once", table.concat(r, ",") == "2,1")
	check("previous agent is the one before", simul.previous_agent(r, 2) == 1)
	r = simul.remember(r, 1, alive, 8)
	check("pressed again it goes back", simul.previous_agent(r, 1) == 2)
	check("from a pane that is not an agent, the last agent", simul.previous_agent(r, 77) == 1)
	check("an agent this window does not list is skipped", simul.previous_agent({ 3, 1, 2 }, 3, function(pane) return pane ~= 1 end) == 2)
	check("closed agents drop out and the list is capped", table.concat(simul.remember({ 3, 2, 1 }, nil, { [3] = true, [1] = true }, 1), ",") == "3")
end

-- Where the cache does not decide (cold or unknown), the reason does: a
-- question open in the pane, then asks, offers, blocked or failed, a failed
-- message or a wait on someone else, then done or finished; longest wait first within each.
-- A warm cache still goes first, by its deadline, whatever its reason.
do
	local now = 10000
	local cold = { last = 1000, ttl = 300, source = "measured" }
	local function ended(pane: number, since: number, kind: string?): simul.Agent
		return agent(pane, "idle", since, { from = "working", cache = cold, reason_kind = kind })
	end
	local list = {
		ended(1, 100, "done"),
		ended(2, 200, "asks"),
		ended(3, 300, "offers"),
		ended(4, 400, "blocked"),
		ended(5, 50, "finished"),
		agent(6, "waiting_input", 600, { cache = cold, reason_kind = "dialog" }),
		ended(7, 700, "asks"),
		ended(8, 800, "awaits"),
		ended(9, 900, "failed"),
		ended(10, 150, nil),
		agent(11, "idle", 990, { from = "working", cache = { last = 9900, ttl = 300, source = "measured" }, reason_kind = "done" }),
	}
	-- A classified `asks` weighs by its main request (`queue_kind`): decide, tell
	-- and sign in as asks (2), do and wait as offers (3); the queue's order
	-- agrees with the weights.
	local function classified(kind: string): string?
		return simul.queue_kind({ kind = "asks", source = "classifier", requests = { { quote = "x", kind = kind :: any } } })
	end
	local weights = {}
	for _, kind in { "decide", "inform", "sign_in", "check", "run", "change", "use", "contact", "wait" } do
		table.insert(weights, simul.reason_weight(classified(kind), "idle"))
	end
	check("the queue weighs a classified asks 2 for decide, tell and sign in and 3 for do and wait", table.concat(weights, ",") == "2,2,2,3,3,3,3,3,3", table.concat(weights, ","))
	check("a classified asks of a step sits with offers, after a decision, before blocked",
		simul.reason_weight("asks", "idle") == 2 and simul.reason_weight("offers", "idle") == 3 and simul.reason_weight("blocked", "idle") == 4)
	local steps = {
		agent(1, "idle", 100, { from = "working", cache = cold, reason_kind = "asks", queue_kind = "offers" }),
		agent(2, "idle", 200, { from = "working", cache = cold, reason_kind = "asks", queue_kind = "asks" }),
		agent(3, "idle", 50, { from = "working", cache = cold, reason_kind = "blocked" }),
	}
	local step_order = {}
	for _, a in simul.attention(steps, now) do
		table.insert(step_order, a.pane)
	end
	check("attention reads queue_kind before reason_kind: a step waits behind a decision whatever its wait", table.concat(step_order, ",") == "2,1,3", table.concat(step_order, ","))
	local order = {}
	for _, a in simul.attention(list, now) do
		table.insert(order, a.pane)
	end
	local text = table.concat(order, ",")
	check("cold agents go by importance, then the longest wait; a warm one first", text == "11,6,2,7,3,4,9,8,5,1,10", text)
	local unknown = {
		agent(1, "idle", 100, { from = "working", reason_kind = "done" }),
		agent(2, "idle", 300, { from = "working", reason_kind = "asks" }),
		agent(3, "waiting_input", 400),
	}
	local plain = {}
	for _, a in simul.attention(unknown, now) do
		table.insert(plain, a.pane)
	end
	check("an unknown lifetime goes by importance too; an unmarked wait counts as a dialog", table.concat(plain, ",") == "3,2,1", table.concat(plain, ","))
end

-- Queue order across all four cache states at one moment: expiring (the last
-- quarter of the lifetime) by earliest deadline, warm by earliest deadline,
-- unknown and cold by importance (a wait for input before a finished turn),
-- then the longest wait.
do
	local now = 10000
	local function facts(last: number, ttl: number, reset: string?): cache.Facts
		return { last = last, ttl = ttl, reset = reset, source = "measured" }
	end
	local list = {
		agent(1, "waiting_input", 5000, { cache = facts(9760, 300) }), -- 60 s left of 300: expiring, deadline 10060
		agent(2, "waiting_input", 5100, { cache = facts(9730, 300) }), -- 30 s left: expiring, deadline 10030
		agent(3, "waiting_input", 5200, { cache = facts(9900, 300) }), -- 200 s left: warm, deadline 10200
		agent(4, "waiting_input", 5300, { cache = facts(9800, 300) }), -- 100 s left: warm, deadline 10100
		agent(5, "idle", 100, { from = "working" }), -- finished, no facts: unknown
		agent(6, "waiting_input", 9000), -- waiting, no facts: unknown, before the finished one
		agent(7, "waiting_input", 9500, { cache = facts(9000, 300) }), -- expired: cold, waited 500
		agent(8, "waiting_input", 9400, { cache = facts(9990, 3600, "compaction") }), -- reset: cold, waited 600
		agent(9, "idle", 9300, { from = "working", cache = facts(9000, 300) }), -- cold, waited 700
		agent(10, "working", 1, { cache = facts(9999, 300) }), -- working: not in the queue
	}
	local order = {}
	for _, a in simul.attention(list, now) do
		table.insert(order, a.pane)
	end
	local text = table.concat(order, ",")
	check("queue order: expiring, warm, unknown, cold", text == "2,1,4,3,6,5,8,7,9", text)
	local tied = {
		agent(1, "waiting_input", 9950, { cache = facts(9900, 300) }),
		agent(2, "idle", 9900, { from = "working", reason_kind = "done", cache = facts(9900, 300) }),
	}
	check("equal warm deadlines put the longer wait ahead of the question", simul.attention(tied, now)[1].pane == 2)
	check("equal expiring deadlines still put the longer wait first", simul.attention(tied, 10150)[1].pane == 2)
	check("once both caches expire the question comes first", simul.attention(tied, 10201)[1].pane == 1)
	check("the roster keeps its own order", (function()
		local roster = table.clone(list)
		simul.sort(roster)
		local panes = {}
		for _, a in roster do
			table.insert(panes, a.pane)
		end
		return table.concat(panes, ",") == "1,2,3,4,6,8,7,10,9,5"
	end)())
	-- The same agents later: time moves agents from warm to expiring to cold.
	local later = {}
	for _, a in simul.attention(list, 10090) do
		table.insert(later, a.pane)
	end
	-- 1 and 2 are cold (deadlines 10060 and 10030); 4 has 10 s left: expiring; 3 has 110 s: warm.
	check("queue order moves with time", table.concat(later, ",") == "4,3,6,5,1,2,8,7,9", table.concat(later, ","))
	local queue = simul.queue_entries(list, now)
	local panes = {}
	for _, entry in queue do
		table.insert(panes, entry.pane)
	end
	check("the exported queue keeps the attention order", table.concat(panes, ",") == "2,1,4,3,6,5,8,7,9", table.concat(panes, ","))
	local head = queue[1]
	check("an entry carries the state, deadline, lifetime and wait", head.pane == 2 and head.state == "expiring" and head.deadline == 10030 and head.ttl == 300 and head.since == 5100 and head.project == "a2")
	check("a cold entry says so", queue[9].pane == 9 and queue[9].state == "cold")
	local unknown = simul.queue_entries({ agent(6, "waiting_input", 9000, { project = "web" }) }, now)[1]
	check("an agent with no cache facts exports no deadline and is unknown", unknown.state == "unknown" and unknown.deadline == nil and unknown.ttl == nil and unknown.project == "web")
	local titled = simul.queue_entries({
		agent(1, "waiting_input", 9000, { project = "web", name = "Fix the cache drain" }),
		agent(2, "waiting_input", 9100, { project = "web", name = "web" }),
		agent(3, "waiting_input", 9200, { project = "web", name = "omp", program = "omp" }),
		agent(4, "waiting_input", 9300, { name = "Untitled" }),
	}, now)
	check("an entry carries the session title of its own", titled[1].title == "Fix the cache drain")
	check("a name that repeats the project or the program is no title", titled[2].title == nil and titled[3].title == nil)
	check("with no project, the name is the project and no title", titled[4].project == "Untitled" and titled[4].title == nil)
	local renamed = table.clone(titled)
	renamed[1] = table.clone(titled[1])
	renamed[1].title = "Ship it"
	check("the queue key changes with a title", simul.queue_key(titled) ~= simul.queue_key(renamed))
	check("nothing needs the user: the queue is empty", #simul.queue_entries({ agent(1, "working", 0), agent(2, "idle", 5) }, now) == 0 and simul.queue_key({}) == "-")
	check("the queue key holds as time passes, until a deadline turns a state", simul.queue_key(queue) == simul.queue_key(simul.queue_entries(list, now + 1)) and simul.queue_key(queue) ~= simul.queue_key(simul.queue_entries(list, now + 40)))
	local fewer = table.clone(list)
	table.remove(fewer, 7)
	check("the queue key changes when an agent at the tail leaves", simul.queue_key(queue) ~= simul.queue_key(simul.queue_entries(fewer, now)))
	local finished = agent(1, "idle", 70, { from = "working" })
	local unseen_queue = simul.queue_entries({ finished }, now)
	finished.looked = true
	local seen_queue = simul.queue_entries({ finished }, now)
	check("an entry says whether the user has seen its agent", unseen_queue[1].seen == false and seen_queue[1].seen == true)
	check("the queue key changes when the user sees an agent, so the bar dims it at once", simul.queue_key(unseen_queue) ~= simul.queue_key(seen_queue))
	local file = simul.attention_file(queue, true, now)
	check("the file carries schema, live, time and queue", file.schema == 3 and file.live and file.at == now and file.queue == queue)
	local stale = simul.attention_file(queue, false, now)
	check("a stale file has no queue", not stale.live and stale.queue == nil)
end

-- name: pane title, else the program the command runs, else the project.
do
	check("a pane title names the agent", simul.name("Fix the build", "claude", "web", 4) == "Fix the build")
	check("no title falls back to the program", simul.name(nil, "claude --resume", "web", 4) == "claude")
	check("an empty title falls back to the program", simul.name("", "codex", "web", 4) == "codex")
	check("nor is the env that started it", simul.name("env", "env A=1 omp", "web", 4) == "omp"
		and simul.name("/usr/bin/env", "/usr/bin/env A=1 omp", "web", 4) == "omp")
	check("nor is a setting in front of it", simul.name("SIMUL_START_MODEL=a/b-5", "SIMUL_START_MODEL=a/b-5 omp", "web", 4) == "omp"
		and simul.name("FOO=1 in the build", "omp", "web", 4) == "FOO=1 in the build")
	check("the program's own path is not a title", simul.name("/usr/local/bin/codex", "/usr/local/bin/codex --full-auto", "web", 4) == "codex")
	check("a title that is the program's name stays", simul.name("claude", "claude", "web", 4) == "claude")
	check("a quoted program with spaces", simul.name(nil, '"/Applications/My Tools/bin/claude" --x', "web", 4) == "claude")
	check("environment settings are skipped", simul.name(nil, "FOO=1 BAR=two aider --model x", "web", 4) == "aider")
	check("a Windows program loses its path and extension", simul.name(nil, "C:\\Tools\\codex.exe --x", "web", 4) == "codex")
	check("no command falls back to the project", simul.name(nil, nil, "web", 4) == "web")
	check("a blank command falls back to the project", simul.name(nil, "   ", "web", 4) == "web")
	check("nothing at all falls back to the pane", simul.name(nil, nil, "", 4) == "Agent 4")
	check("program of a plain command", simul.program("omp") == "omp" and simul.program(nil) == nil and simul.program("") == nil)
	check("program after shell setup", simul.program("cd /tmp/a && export X=1; omp --resume x") == "omp"
		and simul.program("cd '/tmp/a && b' && SIMUL_FEED_DIR=/x/feed omp") == "omp"
		and simul.program("pushd ~/w || claude") == "claude")
	check("the program keeps a chain after it", simul.program("omp --x && echo done") == "omp"
		and simul.program("cd /tmp/a") == "cd")
	for command, want in {
		["env SIMUL_SPAWN=ab12 omp --model x"] = "omp",
		["env 'SIMUL_NOTE=two words' /opt/bin/omp"] = "omp",
		["/usr/bin/env -i -u FOO -C /work A=1 claude"] = "claude",
		["cd /work && A=1 env B=2 omp"] = "omp",
		["env -S 'A=1 omp --x'"] = "omp",
		["env env A=1 omp"] = "omp",
		["env -- omp"] = "omp",
		["env A=1 tern acp agy"] = "agy",
		["env"] = "env", ["env A=1"] = "env",
	} do
		check("program after env: " .. command, simul.program(command) == want, tostring(simul.program(command)))
	end
	check("an escaped separator is no chain", simul.program("/tmp/a\\;b/omp --x") == "omp")
	-- The answers are kept: many other lines and an empty one between two asks.
	local prompt = "cd /work && omp 'fix a; b && c \\' \"d ' e\" || claude; " .. string.rep("x y ", 2000)
	local before = simul.program(prompt)
	for i = 1, 600 do simul.program("cd /w && tool" .. i) end
	check("a kept answer stays the line's own", before == "omp" and simul.program(prompt) == "omp" and simul.program("cd /w && tool7") == "tool7"
		and simul.program(" ") == nil and simul.program(" ") == nil)
	check("any other title is kept as it is", simul.name("✳ Claude Code", "claude", "web", 4) == "✳ Claude Code")
end

-- context: omp's meter from its composer, wherever the surface tree holds it.
do
	-- The shape omp 18.10 sends: the composer root id is "0", not a letter.
	local tree = {
		surface = { id = "s:1", mode = "inline", role = "omp.session", title = "omp" },
		main = {
			id = "dock", k = "col",
			c = {
				{ id = "1", k = "row", p = { hidden = true, role = "omp.hud" } },
				{
					id = "c", k = "col",
					c = {
						{
							id = "0", k = "col", p = { role = "omp.editor" },
							c = {
								{
									id = "0.context", k = "meter",
									p = {
										role = "omp.composer.context", style = "bar", label = "63%", value = 0.6312, total = "1M",
										title = "Context 63% used\n630K of 1M tokens", thresholds = { bad = 0.5, warn = 0.15 },
									},
								},
								{ id = "0.line", k = "row", p = { role = "omp.composer.line" } },
							},
						},
					},
				},
			},
		},
	}
	local ctx = simul.context(tree)
	check("context reads the meter by its role", ctx ~= nil and math.abs(ctx.value - 0.6312) < 1e-9 and ctx.label == "63%")
	check("context keeps omp's tooltip", ctx ~= nil and ctx.title == "Context 63% used\n630K of 1M tokens")
	check("context keeps the window as omp writes it", ctx ~= nil and ctx.total == "1M")
	local in_dock = simul.context({ dock = { id = "dock", k = "col", c = { { id = "x", k = "meter", p = { role = "omp.composer.context", value = 0.2 } } } } })
	check("context finds it in the dock region too", in_dock ~= nil and in_dock.value == 0.2 and in_dock.label == nil and in_dock.total == nil and in_dock.title == nil)
	check("a tree without the meter shows nothing", simul.context({ main = { id = "main", k = "col", c = { { id = "1", k = "text", p = { role = "other" } } } } }) == nil)
	check("a meter without a number shows nothing", simul.context({ main = { id = "a", k = "meter", p = { role = "omp.composer.context", label = "?" } } }) == nil)
	check("a text answer shows nothing", simul.context("no surface") == nil and simul.context(nil) == nil)
	local clamped = simul.context({ main = { id = "a", k = "meter", p = { role = "omp.composer.context", value = 1.4 } } })
	check("context is clamped to 0..1", clamped ~= nil and clamped.value == 1)
	check("context percent rounds", simul.percent(0.6312) == 63 and simul.percent(0.005) == 1 and simul.percent(0.004) == 0 and simul.percent(1) == 100)
end

-- composer and prediction: omp's field in the dock, as omp 18.16 draws it
-- (probed 2026-11-04), and its ghost only as a guess for an idle agent.
do
	local function dock(props, extra)
		local line = { id = "j.line", k = "row", p = { role = "omp.composer.line" }, c = { { id = "j.line/mode", k = "text", p = {} }, { id = "j.line/input", k = "editor", p = props } } }
		local kids = { { id = "j", k = "col", p = { role = "omp.editor" }, c = { line } } }
		for _, node in extra or {} do
			table.insert(kids, 1, node)
		end
		return { main = { id = "dock", k = "col", c = { { id = "e", k = "col", c = kids } } } }
	end
	local empty = simul.composer(dock({ text = "", ghost = "Go with the first one.", sendable = true }))
	check("composer finds omp's field by its row's role", empty ~= nil and empty.id == "j.line/input" and empty.text == "" and empty.ghost == "Go with the first one.")
	check("an idle agent's empty field offers its ghost as the guess", simul.prediction(empty, "idle") == "Go with the first one.")
	check("a working agent's leftover ghost is no guess", simul.prediction(empty, "working") == nil and simul.prediction(empty, "waiting_input") == nil)
	local typed = simul.composer(dock({ text = "Go with", ghost = " the first one." }))
	check("a field with typed text offers no guess (the ghost is only its rest)", typed ~= nil and typed.text == "Go with" and simul.prediction(typed, "idle") == nil)
	local placeholder = simul.composer(dock({ text = "", placeholder = { { s = "em", t = "title" } } }))
	check("a placeholder is no guess", placeholder ~= nil and placeholder.ghost == nil and simul.prediction(placeholder, "idle") == nil)
	local dialog_editor = { id = "q", k = "col", p = { role = "omp.editor.ask" }, c = { { id = "q/field", k = "editor", p = { text = "dialog", ghost = "nope" } } } }
	local mixed = simul.composer(dock({ text = "" }, { dialog_editor }))
	check("another editor in the dock is not the composer", mixed ~= nil and mixed.id == "j.line/input" and mixed.ghost == nil)
	check("a guess needs both the feed and the screen to say the field is empty", simul.prediction(typed, "idle", true) == nil
		and simul.prediction(empty, "idle", false) == nil and simul.prediction(empty, "idle", true) == "Go with the first one.")
	check("no composer, no guess", simul.composer({ main = { id = "dock", k = "col", c = {} } }) == nil and simul.composer("text") == nil and simul.prediction(nil, "idle") == nil)
	-- omp 19.4 draws its subagent tray before the composer: 42 cards made
	-- 631 nodes there (2026-12-02), past the walk's old 500.
	local cards = {}
	for i = 1, 60 do
		local kids = {}
		for k = 1, 14 do
			table.insert(kids, { id = `tray/{i}/{k}`, k = "text", p = { text = "x" } })
		end
		table.insert(cards, { id = `tray/{i}`, k = "col", p = { role = "omp.tray.card" }, c = kids })
	end
	local tray = { id = "tray", k = "col", p = { role = "omp.tray" }, c = cards }
	local behind = simul.composer(dock({ text = "half" }, { tray }))
	check("composer is found behind a 900-node tray", behind ~= nil and behind.id == "j.line/input" and behind.text == "half")
	check("a whole read is not cut", not simul.cut(dock({ text = "" }, { tray })))
	local short = { id = "tray", k = "col", p = { role = "omp.tray" }, c = { cards[1] }, more = 840 }
	local cut = { main = { id = "dock", k = "col", c = { short }, more = 14 } }
	check("a read that ends in the tray is cut and has no composer", simul.cut(cut) and simul.composer(cut) == nil)
	check("a cut deep in the tree counts", simul.cut({ main = { id = "dock", k = "col", c = { short } } }))
	check("a tree-level more counts", simul.cut({ more = 3 }) and not simul.cut("text") and not simul.cut(nil))
end

-- has_attachment: omp's attachment markers and chips in its composer text
-- (omp 18.20.3 `composer-attachments.ts`, `symbols.ts`), which a send through
-- the composer would lose.
do
	local attached = require("../lib/omp_words").has_attachment
	check("has_attachment: omp's markers", attached("look [Image #1, 800x600] here") and attached("[Paste #2 +40 lines]") and attached("[Video #1]"))
	check("has_attachment: unicode, nerd and ASCII chips", attached("see \u{1F5BC} #1 now") and attached("\u{1F5BC}\u{FE0F} #2") and attached("\u{F03E} #3") and attached("img #1 then") and attached("a txt #2") and attached("vid #1"))
	check("has_attachment: omp 19's unicode chips", attached("see \u{1F4F7} #1") and attached("\u{1F3AC} #1"))
	check("has_attachment: plain text is not", not attached("fix issue #12 and #3") and not attached("check [Issue #12]") and not attached("[Paste] #1") and not attached("café #12") and not attached("→ #3") and not attached("img#1") and not attached("bigimg #1") and not attached(""))
end

-- btw_close: the Close of omp's BTW sheet in the layer region, as omp 18.19
-- draws it under Tern 0.9.18 (probed 2026-11-12); any other sheet is left.
do
	local function sheet(role)
		local actions = { id = "r.actions", k = "row", p = { role = "omp.actions" }, c = {
			{ id = "r.actions/copy-answer", k = "button", p = { role = "omp.btn", actions = { click = "copy-answer" } } },
			{ id = "r.actions/close", k = "button", p = { role = "omp.btn", actions = { click = "close" } } },
		} }
		local body = { id = "r.body", k = "row", p = { role = "omp.btw.body" }, c = {} }
		return { id = "layer.ov-r", k = "overlay", p = { role = role, modal = true }, c = { { id = "r", k = "col", c = { body, actions } } } }
	end
	local function layer(kids)
		return { layer = { id = "layer", k = "col", c = kids } }
	end
	check("an open BTW sheet gives its Close", simul.btw_close(layer({ sheet("omp.overlay.btwHistory") })) == "r.actions/close")
	check("another sheet's Close is left alone", simul.btw_close(layer({ sheet("omp.overlay.hotkeys") })) == nil)
	check("no sheet, no Close", simul.btw_close(layer({})) == nil and simul.btw_close({}) == nil and simul.btw_close("text") == nil and simul.btw_close(nil) == nil)
end

-- next_agent: waiting longest first, idle most recent first; cycles from the
-- focused agent and wraps.
do
	local list = { agent(10, "working", 0), agent(11, "waiting_input", 30), agent(12, "waiting_input", 10), agent(13, "waiting_input", 20) }
	local first = simul.next_agent(list, "waiting_input", 10)
	check("next from a non-waiting pane is the longest waiting", first ~= nil and first.pane == 12)
	local second = simul.next_agent(list, "waiting_input", 12)
	check("next from a waiting pane is the one after it", second ~= nil and second.pane == 13)
	local wrap = simul.next_agent(list, "waiting_input", 11)
	check("next wraps to the longest waiting", wrap ~= nil and wrap.pane == 12)
	check("no waiting agent gives nil", simul.next_agent({ agent(1, "idle", 0) }, "waiting_input", nil) == nil)
	local idle = { agent(1, "idle", 5), agent(2, "idle", 9), agent(3, "working", 1) }
	local recent = simul.next_agent(idle, "idle", 3)
	check("next idle starts with the most recently finished", recent ~= nil and recent.pane == 2)
	local older = simul.next_agent(idle, "idle", 2)
	check("next idle then goes to the older one", older ~= nil and older.pane == 1)
end

-- The export lease: one window writes at a time, the one with the longest queue,
-- and never a window that lists no agents of its own.
do
	local lease = { owner = "A", at = 100, dir = "/state", n = 0 }
	local renew, stale = simul.LEASE_RENEW, simul.LEASE_STALE
	check("no lease is taken", simul.lease_step(nil, "A", 100, 0, 1) == "take")
	check("a fresh lease of this window is kept", simul.lease_step(lease, "A", 101, 0, 1) == "keep" and simul.lease_step(lease, "A", 100 + renew - 1, 0, 1) == "keep")
	check("a lease of this window is renewed when due", simul.lease_step(lease, "A", 100 + renew, 0, 1) == "renew")
	check("a fresh lease of another window is yielded to", simul.lease_step(lease, "B", 101, 0, 1) == "yield" and simul.lease_step(lease, "B", 100 + stale, 0, 1) == "yield")
	check("a stale lease is taken by any window that lists agents", simul.lease_step(lease, "B", 101 + stale, 0, 1) == "take" and simul.lease_step(lease, "A", 101 + stale, 0, 1) == "take")
	check("stale means more than the limit since the last renewal", not simul.lease_stale(lease, 100 + stale) and simul.lease_stale(lease, 101 + stale) and simul.lease_stale(nil, 0))
	check("a renewal leaves room for a paused hook: stale is three renewals and more than a 10 s pause", stale >= 3 * renew and stale > 10 + renew)
	check("a window that lists no agents never takes a free or stale lease, so an empty window cannot blank the bar while the main window is away",
		simul.lease_step(nil, "B", 100, 0, 0) == "yield" and simul.lease_step(lease, "B", 101 + stale, 0, 0) == "yield" and simul.lease_step(lease, "A", 101 + stale, 0, 0) == "yield")
	check("a holder that lost its agents keeps its fresh lease, so it writes the empty queue",
		simul.lease_step(lease, "A", 101, 0, 0) == "keep" and simul.lease_step(lease, "A", 100 + renew, 0, 0) == "renew")
	local empty = { owner = "B", at = 100, dir = "/state", n = 0 }
	check("a window with agents that need the user takes a fresh lease from a window with none (an empty second window left the bar blank)",
		simul.lease_step(empty, "A", 101, 4, 6) == "take")
	local four = { owner = "A", at = 100, dir = "/state", n = 4 }
	check("a window with as many or fewer yields to the holder", simul.lease_step(four, "B", 101, 4, 9) == "yield" and simul.lease_step(four, "B", 101, 0, 0) == "yield")
	check("a lease without a count, from an older version, counts as empty",
		simul.lease_step({ owner = "B", at = 100, dir = "/state" }, "A", 101, 1, 1) == "take" and simul.lease_step({ owner = "B", at = 100, dir = "/state" }, "A", 101, 0, 1) == "yield")
	check("the holder renews at once when its count changes, so other windows compare with the current count",
		simul.lease_step(four, "A", 101, 3, 5) == "renew" and simul.lease_step(four, "A", 101, 4, 5) == "keep")
	local read = simul.lease({ owner = "A", at = 5, dir = "/s", n = 2 })
	check("lease reads a complete entry and its count", read ~= nil and read.owner == "A" and read.dir == "/s" and read.n == 2 and simul.lease({ owner = "A", at = 5, dir = "/s", n = "2" }).n == nil)
	check("lease drops an incomplete entry", simul.lease({ owner = "A", at = 5 }) == nil and simul.lease("x") == nil and simul.lease(nil) == nil)
end

-- settings: defaults, type checks and toggles.
do
	local d = simul.settings(nil)
	check("settings default", d.sound == false and not d.all_windows and not d.quiet)
	local s = simul.settings({ sound = true, quiet = "no", export = true, remind = 7, toast_waiting = false, show_idle = false })
	check("settings keep valid values and drop invalid and removed ones", s.sound and not s.quiet and (s :: any).export == nil and (s :: any).remind == nil and (s :: any).toast_waiting == nil and (s :: any).show_idle == nil)
	local t = simul.toggle(d, "sound")
	check("toggle flips one setting and leaves the input", t.sound and not d.sound)
	check("unknown setting changes nothing", simul.toggle(d, "bogus").sound == false and simul.toggle(d, "show_idle").sound == false and simul.toggle(d, "export").sound == false)
	check("sound toggles on and back off", simul.toggle(d, "sound").sound and not simul.toggle(simul.toggle(d, "sound"), "sound").sound)
	check("sound reads a stored boolean only", simul.settings({ sound = true }).sound and not simul.settings({ sound = "on" }).sound)
	check("all windows is off by default and toggles on and back", not d.all_windows and simul.toggle(d, "all_windows").all_windows and not simul.toggle(simul.toggle(d, "all_windows"), "all_windows").all_windows)
	check("all windows reads a stored boolean only", simul.settings({ all_windows = true }).all_windows and not simul.settings({ all_windows = 1 }).all_windows)
	check("only the old desktop Spotlight choice dims other lanes",
		simul.settings({ active_card = "spot" }).other_lanes == "dim"
			and simul.settings({ active_card_phone = "spot", quiet = "on" }).other_lanes == "normal")
	check("Compact takes priority over Spotlight until the user chooses another mode",
		simul.settings({ quiet = true, active_card = "spot" }).other_lanes == "compact"
			and simul.settings({ quiet = true, other_lanes = "normal" }).other_lanes == "normal"
			and simul.settings({ other_lanes = "dim" }).other_lanes == "dim"
			and simul.settings({ other_lanes = "compact" }).other_lanes == "compact"
			and simul.settings({ other_lanes = "invalid" }).other_lanes == "normal")
	check("the banner settings default to Simul's banner everywhere and Tern's hidden",
		d.arrival_banner == "everywhere" and d.tern_banners == "hide"
			and simul.settings({ tern_banners = "fallback" }).tern_banners == "hide"
			and simul.settings({ tern_banners = "loud" }).tern_banners == "hide")
	check("the arrival banner reads its old boolean and its three values",
		simul.settings({ arrival_banner = true }).arrival_banner == "everywhere"
			and simul.settings({ arrival_banner = false }).arrival_banner == "off"
			and simul.settings({ arrival_banner = "lane" }).arrival_banner == "lane"
			and simul.settings({ arrival_banner = "loud" }).arrival_banner == "everywhere")
	check("auto dismiss is off by default (reports stay), toggles on and back, and reads a stored boolean only",
		not d.auto_dismiss and simul.toggle(d, "auto_dismiss").auto_dismiss and not simul.toggle(simul.toggle(d, "auto_dismiss"), "auto_dismiss").auto_dismiss
			and simul.settings({ auto_dismiss = true }).auto_dismiss and not simul.settings({ auto_dismiss = "on" }).auto_dismiss)
	local C = require("../lib/contracts")
	check("the classifier model defaults to omp's smol role", d.classify_model == "@smol" and C.CLASSIFY.model == "@smol" and simul.settings({}).classify_model == "@smol")
	for _, value in { "@task", "@code-review", "off", "openai-codex/gpt-6.1-terra", "openrouter/~anthropic/claude-sonnet-latest", "anthropic/claude-opus-5-5:max", "sonnet" } do
		check("the classifier model keeps an omp role or model: " .. value, simul.settings({ classify_model = value }).classify_model == value)
	end
	check("the classifier model falls back to @smol for anything that is not a role or a model",
		simul.settings({ classify_model = "" }).classify_model == "@smol" and simul.settings({ classify_model = "two words" }).classify_model == "@smol"
			and simul.settings({ classify_model = "@" }).classify_model == "@smol" and simul.settings({ classify_model = "@a b" }).classify_model == "@smol"
			and simul.settings({ classify_model = "-p" }).classify_model == "@smol" and simul.settings({ classify_model = "a\nb" }).classify_model == "@smol"
			and simul.settings({ classify_model = string.rep("a", 161) }).classify_model == "@smol"
			and simul.settings({ classify_model = 7 }).classify_model == "@smol" and simul.settings({ classify_model = true }).classify_model == "@smol"
			and simul.settings({ classify_model = { "off" } }).classify_model == "@smol" and simul.settings("off").classify_model == "@smol")
	check("toggling the classifier model changes nothing (it is not a switch)", simul.toggle(d, "classify_model").classify_model == d.classify_model)
	check("the palette is signal by default and reads a stored choice only",
		d.palette == "signal" and simul.settings({ palette = "mono" }).palette == "mono" and simul.settings({ palette = "multicolour" }).palette == "multicolour"
			and simul.settings({ palette = "neon" }).palette == "signal" and simul.settings({ palette = true }).palette == "signal")
	check("toggle leaves the palette alone", simul.toggle(simul.settings({ palette = "mono" }), "sound").palette == "mono")
end

-- The queue and roster order as keys, for agents of several windows.
do
	local expiring = { rank = simul.queue_rank("expiring"), deadline = 100, weight = 6, since = 50, pane = 2 }
	local warm_soon = { rank = simul.queue_rank("warm"), deadline = 10, weight = 1, since = 40, pane = 3 }
	local warm_later = { rank = simul.queue_rank("warm"), deadline = 20, weight = 1, since = 40, pane = 4 }
	local cold_asks = { rank = simul.queue_rank("cold"), deadline = math.huge, weight = simul.reason_weight("asks", "idle"), since = 70, pane = 5 }
	local cold_done = { rank = simul.queue_rank("cold"), deadline = math.huge, weight = simul.reason_weight("done", "idle"), since = 10, pane = 6 }
	check("queue key: the cache near its end first, then the earliest deadline", simul.queue_before(expiring, warm_soon) and simul.queue_before(warm_soon, warm_later) and not simul.queue_before(warm_later, warm_soon))
	check("queue key: cold caches go by reason, then wait", simul.queue_before(cold_asks, cold_done) and simul.queue_before(warm_later, cold_done))
	check("queue key: a tone it does not know ranks as unknown", simul.queue_rank("zzz") == simul.queue_rank("unknown"))
	check("reason weight: a wait for input counts as one, another state as a finished turn", simul.reason_weight(nil, "waiting_input") == simul.reason_weight("waiting", "idle") and simul.reason_weight(nil, "idle") == simul.reason_weight("finished", "idle"))
	check("roster order key: waiting, working, idle; idle most recent first", simul.state_before({ state = "waiting_input", since = 1, pane = 1 }, { state = "working", since = 0, pane = 2 }) and simul.state_before({ state = "idle", since = 9, pane = 3 }, { state = "idle", since = 2, pane = 4 }))
end

-- sort: waiting, working, idle, exited, unknown; waiting and working longest
-- first, idle and exited most recent first.
do
	local list = {
		agent(1, "idle", 5), agent(2, "mystery", 0), agent(3, "exited", 0), agent(4, "working", 9),
		agent(5, "waiting_input", 7), agent(6, "idle", 1), agent(7, "waiting_input", 3), agent(8, "exited", 4),
	}
	simul.sort(list)
	local order = {}
	for _, a in list do
		table.insert(order, a.pane)
	end
	local text = table.concat(order, ",")
	check("roster order", text == "7,5,4,1,6,8,3,2", text)
end

-- count: exited and unknown states are not counted.
do
	local c = simul.count({ agent(1, "working", 0), agent(2, "waiting_input", 0), agent(3, "idle", 0), agent(4, "idle", 0), agent(5, "exited", 0), agent(6, "mystery", 0) })
	check("count", c.working == 1 and c.waiting == 1 and c.idle == 2)
end

-- project: nearest folder with .git, else the folder's own name.
do
	local repos = { ["/Users/fixture/Projects/raven-kit"] = true }
	local function has_git(dir: string): boolean
		return repos[dir] == true
	end
	check("project is the repo root", simul.project("/Users/fixture/Projects/raven-kit/src/lib", has_git) == "raven-kit")
	check("project at the root itself", simul.project("/Users/fixture/Projects/raven-kit", has_git) == "raven-kit")
	check("project outside a repo is the folder", simul.project("/Users/fixture/notes/work", has_git) == "work")
	check("project of unknown cwd is empty", simul.project("", has_git) == "")
	check("project of a remote cwd is its folder", simul.project("/Users/fixture/Projects/raven-kit/src", nil) == "src")
	-- A linked worktree (omp's `worktree.onStart: create`) is its main repo's project.
	local wt = { ["/Users/fixture/.omp/wt/wt-20000101-000000-abc1234"] = true, ["/Users/fixture/Projects/raven-kit"] = true }
	local files = { ["/Users/fixture/.omp/wt/wt-20000101-000000-abc1234"] = "gitdir: /Users/fixture/Projects/raven-kit/.git/worktrees/wt-20000101-000000-abc1234\n" }
	local function wt_git(dir: string): boolean
		return wt[dir] == true
	end
	local function git_file(dir: string): string?
		return files[dir]
	end
	check("a linked worktree is its repo's project", simul.project("/Users/fixture/.omp/wt/wt-20000101-000000-abc1234/src", wt_git, git_file) == "raven-kit")
	check("a repo whose .git is a folder keeps its name", simul.project("/Users/fixture/Projects/raven-kit", wt_git, git_file) == "raven-kit")
	local _, home = simul.repo("/Users/fixture/.omp/wt/wt-20000101-000000-abc1234/src", wt_git, git_file)
	check("a linked worktree's folder in the main checkout", home == "/Users/fixture/Projects/raven-kit/src", tostring(home))
	files["/Users/fixture/.omp/wt/rel"], wt["/Users/fixture/.omp/wt/rel"] = "gitdir: ../../../Projects/raven-kit/.git/worktrees/rel\n", true
	_, home = simul.repo("/Users/fixture/.omp/wt/rel/src", wt_git, git_file)
	check("a relative link gives a full path", home == "/Users/fixture/Projects/raven-kit/src", tostring(home))
	local _, none = simul.repo("/Users/fixture/Projects/raven-kit/src", wt_git, git_file)
	check("the main checkout has no home of its own", none == nil)
	files["/Users/fixture/.omp/wt/x"] = "gitdir: /Users/fixture/Projects/raven-kit/.git/modules/sub\n"
	wt["/Users/fixture/.omp/wt/x"] = true
	check("a submodule's .git file keeps its folder's name", simul.project("/Users/fixture/.omp/wt/x", wt_git, git_file) == "x")
	local win = { ["C:\\work\\repo"] = true }
	local function win_git(dir: string): boolean
		return win[dir] == true
	end
	check("project splits Windows paths", simul.project("C:\\work\\repo\\src", win_git) == "repo")
	check("project of a Windows folder outside a repo", simul.project("C:\\notes", win_git) == "notes")
end

-- clip: one line, ellipsis at the limit, multibyte safe.
do
	check("clip joins lines", simul.clip("a\n  b", 10) == "a b")
	check("clip cuts with ellipsis", simul.clip("abcdef", 4) == "abc…")
	check("clip counts characters", simul.clip("ééééé", 3) == "éé…")
end


-- A transcript entry for an assistant turn (the shape omp writes).
local function turn(at_ms: number?, provider: string, model: string, read: number, write: number, cttl: any, iso: string?): any
	return {
		type = "message",
		timestamp = iso,
		message = {
			role = "assistant", provider = provider, model = model, timestamp = at_ms,
			usage = { cacheRead = read, cacheWrite = write, cttl = cttl },
		},
	}
end

-- cache.observe: the last turn that used the cache, its measured lifetime, and
-- what reset the cache after it.
do
	local one = cache.observe({ turn(1e12, "anthropic", "claude-opus-5-5", 100, 20, { ephemeral1h = 20 }) })
	check("observe reads the request time of a turn, in seconds", one ~= nil and one.at == 1e9 and one.provider == "anthropic" and one.model == "claude-opus-5-5" and one.reset == nil)
	check("a one hour write measures 3600 seconds", one ~= nil and one.ttl == 3600)
	local short = cache.observe({ turn(1e12, "anthropic", "claude-opus-5", 100, 20, { ephemeral5m = 20 }) })
	check("a five minute write measures 300 seconds", short ~= nil and short.ttl == 300)
	check("a write of both lifetimes takes the shorter", cache.measured({ ephemeral1h = 5, ephemeral5m = 5 }) == 300)
	check("no tokens in a lifetime measures nothing", cache.measured({ ephemeral1h = 0 }) == nil and cache.measured({}) == nil and cache.measured("1h") == nil and cache.measured(nil) == nil)
	local remembered = cache.observe({
		turn(1e12, "anthropic", "claude-opus-5-5", 100, 20, { ephemeral1h = 20 }),
		turn(1e12 + 5000, "anthropic", "claude-opus-5-5", 120, 0, nil),
	})
	check("a turn with no measurement keeps the lifetime measured before", remembered ~= nil and remembered.ttl == 3600 and remembered.at == 1e9 + 5)
	local other = cache.observe({
		turn(1e12, "anthropic", "claude-opus-5-5", 100, 20, { ephemeral1h = 20 }),
		turn(1e12 + 5000, "openai-codex", "gpt-6-astra", 120, 0, nil),
	})
	check("a measurement of another provider does not carry over", other ~= nil and other.ttl == nil and other.provider == "openai-codex")
	local skipped = cache.observe({
		turn(1e12, "anthropic", "claude-opus-5-5", 100, 20, { ephemeral1h = 20 }),
		turn(1e12 + 9000, "anthropic", "claude-opus-5-5", 0, 0, nil),
	})
	check("a turn that used no cache is not a request that counts", skipped ~= nil and skipped.at == 1e9)
	check("no turn that used the cache gives nothing", cache.observe({ turn(1e12, "anthropic", "m", 0, 0, nil) }) == nil and cache.observe({}) == nil)
	local dated = cache.observe({ turn(nil, "anthropic", "m", 10, 0, nil, "2000-01-01T00:00:00.302Z") })
	check("without a message time the entry's own time is used", dated ~= nil and math.abs(dated.at - 946684800.302) < 0.001)
	check("iso reads UTC times", cache.iso("1970-01-01T00:00:01Z") == 1 and cache.iso("2000-02-29T12:00:00Z") == 951825600 and cache.iso("soon") == nil and cache.iso(5) == nil)
	check("an invalid clock cannot roll over into another cache deadline", cache.iso("2001-02-29T12:00:00Z") == nil
		and cache.iso("2000-01-01T24:00:00Z") == nil and cache.iso("2000-01-01T00:00:00302Z") == nil)
	local undated = turn(nil, "anthropic", "m", 0, 5, { ephemeral5m = 5 })
	local older = turn(1e12, "anthropic", "m", 10, 5, { ephemeral1h = 5 })
	check("a cache use with no clock cannot show the preceding hour-long deadline", cache.observe({ older, undated }) == nil)
	local next_dated = cache.observe({ older, undated, turn(1e12 + 10000, "anthropic", "m", 5, 0, nil) })
	check("the next request uses the latest measurement even without its clock", next_dated ~= nil and next_dated.ttl == 300)

	-- A reset after the last turn drops the cache.
	local base = turn(1e12, "anthropic", "claude-opus-5-5", 100, 20, { ephemeral1h = 20 })
	local compacted = cache.observe({ base, { type = "compaction" } })
	check("a compaction after the turn is a reset", compacted ~= nil and compacted.reset == "compaction")
	local switched = cache.observe({ base, { type = "model_change", model = "anthropic/claude-opus-5" } })
	check("a switch to another model after the turn is a reset", switched ~= nil and switched.reset == "model")
	local away = { type = "model_change", model = "anthropic/claude-opus-5" }
	local home = { type = "model_change", model = "anthropic/claude-opus-5-5" }
	local back = cache.observe({ base, away, home })
	check("a switch back finds the cache warm", back ~= nil and back.reset == nil)
	local meanwhile = cache.observe({ base, away, { type = "compaction" }, home })
	check("a compaction while switched away stays cold", meanwhile ~= nil and meanwhile.reset == "compaction")
	local same = cache.observe({ base, { type = "model_change", model = "anthropic/claude-opus-5-5" } })
	check("a switch to the same model is not", same ~= nil and same.reset == nil)
	local before = cache.observe({ { type = "compaction" }, { type = "model_change", model = "x/y" }, base })
	check("a reset before the turn is over", before ~= nil and before.reset == nil)
	local after_next = cache.observe({ base, { type = "compaction" }, turn(1e12 + 60000, "anthropic", "claude-opus-5-5", 5, 90, { ephemeral1h = 90 }) })
	check("a turn after the reset starts a cache again", after_next ~= nil and after_next.reset == nil and after_next.at == 1e9 + 60)
end

do
	local start = 1e12
	local base = turn(start, "anthropic", "m", 20, 10, { ephemeral5m = 10 }, "2001-09-09T01:46:40Z")
	base.id = "a"
	local function refresh(seconds: number, hit: boolean, write: number): any
		return { type = "model_usage", model = "m", provider = "anthropic",
			cacheRefresh = { sentAt = start + 1000 * seconds, hit = hit }, usage = { cacheWrite = write } }
	end
	local hit = refresh(270, true, 0)
	hit.timestamp = "2001-09-09T01:51:39Z"
	local obs = cache.observe({ base, hit })
	local function state(o: any): cache.State
		return cache.state({ last = o.at, ttl = o.ttl, reset = o.reset, source = "measured" }, start / 1000 + 310)
	end
	check("a +270s refresh of a five-minute cache leaves 260s at +310s", obs ~= nil and state(obs).left == 260)
	local live = cache.observe({ hit })
	check("a confirmed hit is usable before the first reply", live ~= nil and live.at == start / 1000 + 270)
	local answered = cache.observe({ hit, base })
	check("a reply that started before its refresh keeps the newer clock", answered ~= nil and state(answered).left == 260)
	local next_request = cache.observe({ hit, turn(start + 320000, "anthropic", "m", 20, 10, nil) })
	check("a new request does not inherit an earlier refresh clock", next_request ~= nil and next_request.at == start / 1000 + 320)
	check("refresh completion is not the end of a turn", cache.written({ base, hit }) == start / 1000)
	check("a refresh cannot revive the prompt from before /clear", cache.observe({ base, { type = "reset_boundary" }, hit }) == nil)
	local miss = refresh(280, false, 0)
	local late = cache.observe({ miss, base })
	check("a refresh miss before the first reply stays cold after that reply", late ~= nil and late.at == start / 1000 and late.reset == "miss")
	local another_model = cache.observe({ miss, turn(start, "anthropic", "other", 20, 10, nil) })
	check("a late reply from another model does not inherit the miss", another_model ~= nil and another_model.reset == nil)
	local empty = refresh(290, true, 200)
	empty.cacheRefresh = nil
	local wrong = refresh(295, true, 0)
	wrong.model = "other"
	local cold = cache.observe({ base, hit, miss, empty, wrong, hit, { type = "compaction" } })
	check("a no-write miss stays cold without a false undo deadline", cold ~= nil and cold.at == start / 1000 + 270
		and state(cold).state == "cold" and state(cold).reason == "miss" and state(cold).undo_until == nil)
	local wrote = cache.observe({ base, hit, miss, refresh(300, false, 20) })
	check("a miss that writes the cache starts a warm clock", wrote ~= nil and wrote.reset == nil and state(wrote).left == 290)
	local compact = cache.observe({ base, hit, { type = "compaction" }, refresh(300, false, 20) })
	check("a refresh cannot revive compacted context or extend its undo deadline", compact ~= nil and state(compact).state == "cold"
		and state(compact).undo_until == start / 1000 + 570)
	local switched = cache.observe({ base, { type = "model_change", model = "anthropic/other" }, hit })
	check("a refresh cannot undo a model switch", switched ~= nil and state(switched).reason == "model")

	-- Drive the host's real line filter. The decoder returns the matching
	-- fixture entry, as elsewhere in this suite. The tip is an off-leaf append.
	local sibling = turn(start, "anthropic", "m", 30, 10, { ephemeral1h = 10 })
	sibling.id = "sibling"
	hit.id, hit.parentId, hit.activeLeafId = "hit", "link", "tip"
	miss.id, miss.parentId, miss.activeLeafId = "miss", "sibling", "tip"
	local lines = {
		'{"type":"message","id":"a","parentId":null,"message":{"role":"assistant"}}',
		'{"type":"message","id":"link","parentId":"a","message":{"role":"toolResult"}}',
		'{"type":"message","id":"sibling","parentId":"a","message":{"role":"assistant"}}',
		'{"type":"custom","id":"tip","parentId":"link"}',
		'{"type":"model_usage","id":"hit","parentId":"link","cacheRefresh":{"hit":true},"activeLeafId":"tip"}',
		'{"type":"model_usage","id":"miss","parentId":"sibling","cacheRefresh":{"hit":false},"activeLeafId":"tip"}',
	}
	local by_line: { [string]: any } = { [lines[1]] = base, [lines[3]] = sibling, [lines[5]] = hit, [lines[6]] = miss }
	local records = cache.entries(table.concat(lines, "\n"), false, function(line) return by_line[line] end, 1)
	local selected = cache.observe(records)
	check("the transcript tail keeps off-leaf outcomes only for the selected prefix", #records == 2
		and selected ~= nil and state(selected).left == 260)
	-- The normal refresh was the leaf when written. Later navigation selects
	-- its parent; another append records that selected tip in the file.
	hit.activeLeafId = nil
	lines[5] = '{"type":"model_usage","id":"hit","parentId":"link","cacheRefresh":{"hit":true}}'
	by_line[lines[5]] = hit
	selected = cache.observe(cache.entries(table.concat(lines, "\n"), false, function(line) return by_line[line] end, 1))
	check("a normal refresh still belongs to its parent prefix after navigation", selected ~= nil and state(selected).left == 260)
	-- A different prompt now descends from link. The later sibling hit did
	-- not refresh that prompt, even though it shares an older ancestor.
	lines[4] = '{"type":"message","id":"tip","parentId":"link","message":{"role":"user"}}'
	selected = cache.observe(cache.entries(table.concat(lines, "\n"), false, function(line) return by_line[line] end, 1))
	check("a normal refresh from a different prompt does not warm the selected branch", selected ~= nil and selected.at == start / 1000)

	local early = refresh(270, true, 0)
	early.id, early.parentId = "early", "input"
	local finished = table.clone(base)
	finished.parentId = "early"
	local input = '{"type":"message","id":"input","parentId":null,"message":{"role":"user"}}'
	local warmed = '{"type":"model_usage","id":"early","parentId":"input","cacheRefresh":{"hit":true}}'
	local answer = '{"type":"message","id":"a","parentId":"early","message":{"role":"assistant"}}'
	local row: { [string]: any } = { [input] = { type = "message", id = "input", message = { role = "user" } }, [warmed] = early, [answer] = finished }
	local overlapping = cache.observe(cache.entries(table.concat({ input, warmed, answer }, "\n"), false, function(line) return row[line] end, 1))
	check("the bounded tail keeps a refresh that completed before its one retained reply", overlapping ~= nil and state(overlapping).left == 260)
	local empty_tip = '{"type":"model_usage","id":"early","parentId":"a","activeLeafId":null,"cacheRefresh":{"hit":true}}'
	local detached = table.clone(early)
	detached.parentId = "a"
	by_line[empty_tip] = detached
	check("an off-leaf hit on an empty branch cannot revive its old parent", cache.observe(cache.entries(
		lines[1] .. "\n" .. empty_tip, false, function(line) return by_line[line] end, 1)) == nil)
end

-- cache.rule: sourced lifetimes by provider and model.
do
	local anthropic = cache.rule("anthropic", "claude-opus-5-5")
	check("Anthropic has a sourced five minutes", anthropic ~= nil and anthropic.ttl == 300 and anthropic.confidence == "documented" and anthropic.source.retrieved == "2026-08-24" and string.find(anthropic.source.url, "anthropic") == nil and string.find(anthropic.source.url, "claude.com") ~= nil)
	check("OpenAI GPT-5.6 and later have 30 minutes", cache.rule("openai-codex", "gpt-5.6-sol").ttl == 1800 and cache.rule("openai", "gpt-6.1-sol").ttl == 1800 and cache.rule("openai-codex", "gpt-6-astra").ttl == 1800)
	check("older OpenAI models have five minutes", cache.rule("openai", "gpt-5.5").ttl == 300 and cache.rule("openai", "gpt-4o").ttl == 300)
	check("an OpenAI name that does not parse takes the shorter lifetime", cache.rule("openai", "codex-mini").ttl == 300 and cache.rule("openai", "o3").ttl == 300)
	check("a fragment of a GPT version does not buy a longer lifetime", cache.rule("openai", "other-gpt-6").ttl == 300
		and cache.rule("openai", "gpt-5.6x").ttl == 300 and cache.rule("openai", "gpt-6:high").ttl == 1800)
	check("Google has a reported three minutes", cache.rule("google", "gemini-3").ttl == 180 and cache.rule("google-vertex", "gemini-3").confidence == "reported")
	check("OpenRouter is the vendor in the model id", cache.rule("openrouter", "anthropic/claude-opus-5").ttl == 300 and cache.rule("openrouter", "openai/gpt-5.6-sol").ttl == 1800 and cache.rule("openrouter", "x-ai/grok-4") == nil and cache.rule("openrouter", "mystery") == nil)
	check("a provider with no documented lifetime has no rule", cache.rule("muse-code", "muse-spark-1.3") == nil and cache.rule("commandcode", "meta/x") == nil and cache.rule(nil, nil) == nil)
	check("a model alone names its vendor when no provider is known", cache.rule(nil, "claude-opus-5-5").ttl == 300 and cache.rule(nil, "gpt-5.6-sol").ttl == 1800 and cache.rule(nil, "gemini-3-pro").ttl == 180 and cache.rule(nil, "grok-4") == nil)
	check("a vendor prefix in the model names the vendor", cache.rule(nil, "anthropic/claude-opus-5-5").ttl == 300)
end

-- cache.facts: the lifetime comes from the transcript, else a sourced rule,
-- else nothing; the clock from the request.
do
	local omp = { program = "omp", model = "claude-opus-5-5", since = 5000 }
	local function link(extra: { [string]: any }?): cache.Link
		local l: cache.Link = { via = "exact", at = 4000, provider = "anthropic", model = "claude-opus-5-5", checked = 6000 }
		for key, value in extra or {} do
			(l :: any)[key] = value
		end
		return l
	end
	local by_rule = cache.facts(omp, link(), nil)
	check("with no measurement the sourced rule gives the lifetime", by_rule ~= nil and by_rule.ttl == 300 and by_rule.source == "rule" and by_rule.rule ~= nil and by_rule.rule.id == "anthropic" and by_rule.last == 4000)
	local measured = cache.facts(omp, link({ ttl = 3600 }), nil)
	check("a measured lifetime beats the rule", measured ~= nil and measured.ttl == 3600 and measured.source == "measured")
	local unmeasured_odd = cache.facts(omp, link({ provider = "muse-code", model = "muse-spark-1.3" }), nil)
	check("no measurement and no rule is unknown", unmeasured_odd == nil)
	local missed = cache.facts(omp, link({ provider = "muse-code", model = "muse-spark-1.3", reset = "miss" }), nil)
	local cold = cache.state(missed, 5000)
	check("a confirmed miss needs no lifetime and promises no deadline", missed ~= nil and cold.state == "cold" and cold.reason == "miss"
		and cold.ttl == nil and cold.deadline == nil and cold.undo_until == nil and cache.basis(missed) == "lifetime unknown")
	local measured_odd = cache.facts(omp, link({ provider = "muse-code", model = "muse-spark-1.3", ttl = 1800 }), nil)
	check("a measurement needs no rule", measured_odd ~= nil and measured_odd.ttl == 1800 and measured_odd.source == "measured")
	local codex = cache.facts(omp, link({ provider = "openai-codex", model = "gpt-6-astra" }), nil)
	check("the OpenAI rule follows the model", codex ~= nil and codex.ttl == 1800)
	local overridden = cache.facts(omp, link({ ttl = 3600 }), 20)
	check("the testing override beats the measurement", overridden ~= nil and overridden.ttl == 20 and overridden.source == "override")
	check("an override does not make an unmatched agent known", cache.facts(omp, link({ via = "ambiguous" }), 20) == nil and cache.facts(omp, nil, 20) == nil)
	check("a transcript read before the agent stopped is not trusted yet", cache.facts(omp, link({ checked = 5000 }), nil) == nil and cache.facts(omp, link({ checked = 5001 }), nil) ~= nil and cache.facts(omp, { via = "exact", at = 4000, provider = "anthropic" }, nil) == nil)
	check("no request in the transcript is unknown", cache.facts(omp, { via = "exact", checked = 6000 }, nil) == nil)
	check("a link by directory counts like an exact one", cache.facts(omp, link({ via = "cwd" }), nil) ~= nil)
	local reset = cache.facts(omp, link({ reset = "compaction" }), nil)
	check("a reset rides along", reset ~= nil and reset.reset == "compaction")
	local other = cache.facts({ program = "claude", model = "claude-opus-5-5", since = 5000 }, nil, nil)
	check("an agent that is not omp takes the rule for its model, clocked from when it stopped", other ~= nil and other.ttl == 300 and other.last == 5000 and other.source == "estimate")
	check("an agent that is not omp with an unknown model is unknown", cache.facts({ program = "claude", model = nil, since = 5000 }, nil, nil) == nil and cache.facts({ program = "aider", model = "grok-4", since = 5000 }, nil, nil) == nil)
	local piped = cache.facts({ program = "pi", model = "gpt-5.6-sol", since = 5000 }, link(), nil)
	check("an agent Tern names a transcript for is read from it, whatever its program", piped ~= nil and piped.ttl == 300 and piped.last == 4000 and piped.source == "rule")
	local by_dir = cache.facts({ program = "claude", model = "gpt-5.6-sol", since = 5000 }, link({ via = "cwd" }), nil)
	check("a directory match is not read for an agent that is not omp", by_dir ~= nil and by_dir.source == "estimate" and by_dir.last == 5000 and by_dir.ttl == 1800)
	check("an agent with no program and no link takes the rule for its model", cache.facts({ program = nil, model = "gpt-5.6-sol", since = 5000 }, nil, nil).ttl == 1800)
	local entry = { pane = 7, project = "web", state = "warm", deadline = 900, ttl = 300, since = 600 }
	local cold = { pane = 8, project = "api", state = "cold", since = 500 }
	local keyed = simul.file_key({ schema = 3, live = true, at = 5, queue = { entry, cold } })
	check("file_key reads the queue of a live file as queue_key spells it", keyed == simul.queue_key({ entry, cold }))
	check("file_key of a live file with no queue is the empty key", simul.file_key({ schema = 3, live = true, at = 5 }) == "-" and simul.file_key({ schema = 3, live = true, queue = {} }) == "-")
	check("file_key of a stale, foreign or broken file is nil", simul.file_key({ schema = 3, live = false }) == nil and simul.file_key({ schema = 1, live = true }) == nil and simul.file_key("x") == nil and simul.file_key({ schema = 3, live = true, queue = { { pane = "7" } } }) == nil)
	check("the active agent is the focused pane only when it is queued", simul.active({ entry, cold }, 8) == 8 and simul.active({ entry, cold }, 99) == nil and simul.active({ entry }, nil) == nil)
	check("the key changes with the active agent", simul.queue_key({ entry, cold }, 7) ~= simul.queue_key({ entry, cold }, 8) and simul.queue_key({ entry, cold }, 7) ~= simul.queue_key({ entry, cold }))
	check("file_key reads the active agent", simul.file_key({ schema = 3, live = true, queue = { entry, cold }, active = 8 }) == simul.queue_key({ entry, cold }, 8))
	local seen_entry = { pane = 9, project = "web", state = "warm", deadline = 900, ttl = 300, since = 700, seen = true }
	check("file_key reads seen, so a written file matches what the window meant to write", simul.file_key({ schema = 3, live = true, queue = { entry, seen_entry } }) == simul.queue_key({ entry, seen_entry }))
	check("an older file without seen reads as unseen", simul.file_key({ schema = 3, live = true, queue = { entry } }) == simul.queue_key({ { pane = 7, project = "web", state = "warm", deadline = 900, ttl = 300, since = 600, seen = false } }))
	local stale_active = simul.attention_file({ entry }, false, 5, 7)
	check("a stale file has no active agent", stale_active.active == nil and simul.attention_file({ entry }, true, 5, 7).active == 7)
end

-- cache.state: warm, expiring in the last quarter, cold; unknown is never red.
do
	local f: cache.Facts = { last = 1000, ttl = 300, source = "measured" }
	local early = cache.state(f, 1224)
	check("warm before the last quarter", early.state == "warm" and early.deadline == 1300 and early.ttl == 300 and early.left == 76)
	check("expiring from exactly a quarter before the deadline", cache.state(f, 1225).state == "expiring" and cache.state(f, 1225).left == 75)
	check("expiring until the deadline", cache.state(f, 1299).state == "expiring")
	local dead = cache.state(f, 1300)
	check("cold at the deadline", dead.state == "cold" and dead.reason == "expired" and dead.left == 0)
	check("cold long after", cache.state(f, 9000).state == "cold" and cache.state(f, 9000).left == -7700)
	local hour: cache.Facts = { last = 0, ttl = 3600, source = "measured" }
	check("the last quarter of an hour is its last 15 minutes", cache.state(hour, 2699).state == "warm" and cache.state(hour, 2700).state == "expiring" and cache.state(hour, 3599).state == "expiring" and cache.state(hour, 3600).state == "cold")
	local unknown = cache.state(nil, 1000)
	check("no facts is unknown, with no deadline to turn red", unknown.state == "unknown" and unknown.deadline == nil and unknown.left == nil and unknown.ttl == nil)
	local reset = cache.state({ last = 1000, ttl = 3600, reset = "compaction", source = "measured" }, 1100)
	check("a reset is cold with no deadline: the card, the bar and the snooze treat it as cold now", reset.state == "cold" and reset.reason == "compaction" and reset.deadline == nil and reset.left == nil)
	check("a compaction keeps the old context's deadline as the undo window", reset.undo_until == 4600 and cache.state({ last = 1000, ttl = 3600, reset = "compaction", source = "measured" }, 4600).undo_until == nil)
	check("a reset by a model switch is cold too, with no undo window", cache.state({ last = 1000, ttl = 3600, reset = "model", source = "measured" }, 1100).reason == "model" and cache.state({ last = 1000, ttl = 3600, reset = "model", source = "measured" }, 1100).undo_until == nil)
	check("describe says a reset is cold", cache.describe(reset) == "cache cold: compaction")
	check("minutes left round up, at least one", cache.minutes(130) == 3 and cache.minutes(120) == 2 and cache.minutes(61) == 2 and cache.minutes(60) == 1 and cache.minutes(1) == 1 and cache.minutes(0.2) == 1)
	check("describe says what the user needs", cache.describe(cache.state(f, 1100)) == "cache warm, 4 min left of 5 min" and cache.describe(cache.state(f, 1500)) == "cache cold: expired" and cache.describe(unknown) == "cache unknown")
end

-- An omp agent that shares its directory with another and has no exact link
-- cannot be matched: its cache is unknown. Matching by directory otherwise.
do
	local function newest(cwd: string): string?
		if cwd == "/a" then
			return "/s/a/2026-10-15T00-00-00-000Z_x.jsonl"
		elseif cwd == "/b" then
			return "/s/b/2026-10-15T00-00-00-000Z_y.jsonl"
		end
		return nil
	end
	local mac, linux = cache.session_path("macos"), cache.session_path("linux")
	local alone = cache.fallback({ { pane = 1, cwd = "/a" } }, {}, newest, mac)
	check("the only agent of a directory gets its newest transcript", alone[1] ~= nil and alone[1].via == "cwd" and alone[1].path == "/s/a/2026-10-15T00-00-00-000Z_x.jsonl")
	local pair = cache.fallback({ { pane = 1, cwd = "/a" }, { pane = 2, cwd = "/a" }, { pane = 3, cwd = "/b" } }, {}, newest, mac)
	check("two agents in one directory are ambiguous", pair[1].via == "ambiguous" and pair[2].via == "ambiguous" and pair[1].path == nil and pair[3].via == "cwd")
	local taken = cache.fallback({ { pane = 1, cwd = "/a" }, { pane = 2, cwd = "/a" } }, { [1] = "/s/a/2026-10-15T00-00-00-000Z_x.jsonl" }, newest, mac)
	check("an unlinked agent is ambiguous when the newest transcript is another agent's", taken[1] == nil and taken[2].via == "ambiguous")
	local older = cache.fallback({ { pane = 1, cwd = "/a" }, { pane = 2, cwd = "/a" } }, { [1] = "/s/a/older.jsonl" }, newest, mac)
	check("an unlinked agent whose directory's newest transcript is free gets it", older[2].via == "cwd" and older[2].path == "/s/a/2026-10-15T00-00-00-000Z_x.jsonl")
	-- A parked omp that no window reports (`window.luau` report_omp leaves it out) and that Tern
	-- still links exactly: its transcript is not the unlinked agent's.
	local parked = cache.fallback({ { pane = 1, cwd = "/a" } }, { [9] = "/s/a/2026-10-15T00-00-00-000Z_x.jsonl" }, newest, mac)
	check("an unlinked agent is ambiguous when the newest transcript is a pane's the windows did not report", parked[1].via == "ambiguous" and parked[1].path == nil)
	local parked_older = cache.fallback({ { pane = 1, cwd = "/a" } }, { [9] = "/s/a/older.jsonl" }, newest, mac)
	check("an exact link of a pane not reported, to another transcript, leaves the match alone", parked_older[1].via == "cwd" and parked_older[1].path == "/s/a/2026-10-15T00-00-00-000Z_x.jsonl")
	check("an exact link of a pane not reported does not count as an unlinked agent", parked_older[9] == nil)
	check("a directory with no transcript gives no entry", next(cache.fallback({ { pane = 1, cwd = "/nowhere" } }, {}, newest, mac)) == nil)
	local dirs = { { pane = 1, cwd = "/tmp/app" }, { pane = 2, cwd = "/private/tmp/app" } }
	local function file(cwd: string): string return cwd .. "/a.jsonl" end
	local spelled = cache.fallback(dirs, {}, file, mac)
	check("two spellings of one macOS folder are ambiguous", spelled[1].via == "ambiguous" and spelled[2].via == "ambiguous" and spelled[1].path == nil)
	local separate = cache.fallback(dirs, {}, file, linux)
	check("Linux keeps separate folders", separate[1].path == "/tmp/app/a.jsonl" and separate[2].path == "/private/tmp/app/a.jsonl")
	local exact = { [2] = "/private/tmp/app/a.jsonl" }
	local alias = cache.fallback(dirs, exact, file, mac)
	check("an exact link owns the transcript under either macOS spelling", alias[1].via == "ambiguous" and alias[1].path == nil)
	check("Linux keeps a distinct transcript despite the other pane's exact path", cache.fallback(dirs, exact, file, linux)[1].path == "/tmp/app/a.jsonl")
	-- What the window does with such a match: unknown, so amber and never red.
	local omp = { program = "omp", model = "claude-opus-5-5", since = 5000 }
	local links = cache.links({ panes = { ["1"] = { via = "ambiguous", checked = 6000 } } })
	check("an ambiguous match is an unknown cache state", cache.state(cache.facts(omp, links[1], nil), 5100).state == "unknown")
	check("slugs follow omp's folder names", table.concat(cache.slugs("/Users/fixture/Projects/example", "/Users/fixture", mac), ",") == "-Projects-example,--Users-fixture-Projects-example--" and cache.slugs("/Users/fixture", "/Users/fixture", mac)[1] == "-" and #cache.slugs("rel/path", "/Users/fixture", mac) == 0)
	check("only macOS resolves /tmp for absolute slugs", cache.slugs("/tmp/ompask", nil, mac)[1] == "--private-tmp-ompask--" and cache.slugs("/tmp/ompask", nil, linux)[1] == "--tmp-ompask--")
	check("slugs keep @ in folder names", table.concat(cache.slugs("/Users/fixture/@work/demo", "/Users/fixture", mac), ",") == "-@work-demo,--Users-fixture-@work-demo--")
	local transcript = "/Users/fixture/.omp/agent/sessions/-@work-demo/2000-01-01T00-00-00-000Z_00000001.jsonl"
	check("slugs: a colon or backslash is a dash, as omp writes it (simul-04bfd6d3a409ffb2)",
		table.concat(cache.slugs("/Users/me/a:b\\c", "/Users/me", mac), ",") == "-a-b-c,--Users-me-a-b-c--" and cache.slugs("/opt/x:y", nil, mac)[1] == "--opt-x-y--")
	do
		-- One session folder for /w/a:b and /w/a-b (simul-498a39643bab5378).
		local listed = cache.listed("/s/-w-a-b\t/s/-w-a-b/3.jsonl\t/w/q\\\"uo\\\\te\n/s/-w-a-b\t/s/-w-a-b/2.jsonl\t/w/a-b\n/s/-w-a-b\t/s/-w-a-b/1.jsonl\t/private/tmp/a:b\n/s/-w-a-b\t/s/-w-a-b/0.jsonl\t\n")
		local list = listed["/s/-w-a-b"]
		local canon = mac
		check("Linux does not match a different /private/tmp header", cache.newest_for(list, "/tmp/a:b", linux) == nil)
		check("transcripts: newest first, the header's folder unescaped", #list == 4 and list[1].cwd == "/w/q\"uo\\te" and list[4].cwd == nil)
		local u = cache.listed("/s\t/s/u.jsonl\t/w/\\u00e9t\\u00e9\\u0001\\ud83d\\ude00\\\\u0041\n")["/s"][1]
		check("transcripts: \\u escapes and surrogate pairs decode; an escaped backslash stays one", u.cwd == "/w/été\1😀\\u0041", u.cwd)
		check("transcripts: a pane links the newest whose header names its folder",
			cache.newest_for(list, "/w/a-b", canon) == "/s/-w-a-b/2.jsonl" and cache.newest_for(list, "/tmp/a:b", canon) == "/s/-w-a-b/1.jsonl")
		check("transcripts: one whose header names no folder is nobody's; none at all is no link",
			cache.newest_for(list, "/w/other", canon) == nil and cache.newest_for({ list[4], list[2] }, "/w/a-b", canon) == "/s/-w-a-b/2.jsonl"
			and cache.newest_for({ list[2] }, "/w/a:b", canon) == nil and cache.newest_for(nil, "/w/a-b", canon) == nil)
	end
	local links2 = cache.links({ panes = { ["12"] = { via = "exact", at = 5, ttl = 300, provider = "anthropic", checked = 9 }, x = { via = "exact" }, ["13"] = { at = 1 } } })
	check("links keeps well formed entries", links2[12] ~= nil and links2[12].ttl == 300 and links2[12].checked == 9 and links2[13] == nil and next(cache.links(nil)) == nil)
	local inspected = cache.sessions({
		panes = {
			{ pane = 4294967337, program = "/bin/zsh", omp_session_file = transcript, followed = false },
			{ pane = 5, program = "/bin/zsh", omp_session_file = 5 },
			{ pane = 6, program = "/bin/zsh" },
			{ pane = 7, omp_session_file = "" },
			{ pane = "8", omp_session_file = "/x.jsonl" },
		},
	})
	check("sessions reads the transcript Tern names for each pane", inspected[4294967337] == transcript and inspected[41] == nil and inspected[5] == nil and inspected[6] == nil and inspected[7] == nil and next(cache.sessions("x")) == nil and next(cache.sessions({})) == nil)
end

-- cache.entries: only the relevant lines of a tail, newest few, no partial first line.
do
	local assistant = '{"type":"message","message":{"role":"assistant","n":%d}}'
	local lines = {
		'{"type":"message","message":{"role":"toolResult"}}',
		string.format(assistant, 1),
		'{"type":"compaction","summary":"x"}',
		'{"type":"message","message":{"role":"toolResult","big":"..."}}',
		string.format(assistant, 2),
		'{"type":"message","message":{"role":"assistant","usage":', -- being written right now
	}
	local calls = 0
	local function decode(line: string): any
		calls += 1
		local n = string.match(line, '"n":(%d+)')
		if n then
			return { type = "message", n = tonumber(n) }
		elseif string.find(line, "compaction") then
			return { type = "compaction" }
		end
		return nil
	end
	local text = 'cut in the middle of a line"}}\n' .. table.concat(lines, "\n")
	local got = cache.entries(text, true, decode, 10)
	check("entries keeps assistant turns and compactions in order, skipping a half-written line", #got == 3 and got[1].n == 1 and got[2].type == "compaction" and got[3].n == 2)
	check("entries decodes only the relevant lines", calls == 4, tostring(calls))
	local newest_two = cache.entries(text, true, decode, 2)
	check("entries keeps only the newest few", #newest_two == 2 and newest_two[1].type == "compaction" and newest_two[2].n == 2)
	local whole = cache.entries(table.concat(lines, "\n"), false, decode, 10)
	check("an untruncated text keeps its first line", #whole == 3)
end

-- simul.is_agent: an omp agent and a Touch ID tab as Tern 0.9.5 reported them
-- (the tab is a script that printed OSC 9;4;4, then ran `exec sleep`), and a
-- build with a progress bar.
do
	check("an agent that reports a model is an agent", simul.is_agent("Opus 5.5", nil, "zsh"))
	check("an agent that replied is an agent, model or not", simul.is_agent(nil, "Done: the tests pass.", nil))
	check("omp, Claude Code, Codex and Copilot are agents before Tern reports a model", simul.is_agent(nil, nil, "omp") and simul.is_agent(nil, nil, "claude") and simul.is_agent(nil, nil, "codex") and simul.is_agent(nil, nil, "copilot"))
	check("an Antigravity pane is an agent before Tern reports a model", simul.program("agy --resume") == "agy"
		and simul.is_agent(nil, nil, simul.program("cd /work && /opt/bin/agy -c")))
	check("a Mistral Vibe pane is an agent before Tern reports a model", simul.program("vibe --resume x") == "vibe"
		and simul.is_agent(nil, nil, simul.program("cd /work && /opt/bin/vibe")))
	check("a chat from Tern's palette runs its agent, not tern", simul.program("tern acp agy") == "agy"
		and simul.program("'/Applications/My Apps/Tern.app/Contents/MacOS/tern' acp vibe --model x") == "vibe"
		and simul.is_agent(nil, nil, simul.program("tern acp claude")))
	check("a relaunched or wrapped chat names its agent too", simul.program("tern acp --resume codex:0199-abc") == "codex"
		and simul.program("tern acp --model 'a b' --resume=copilot:s1") == "copilot"
		and simul.program("tern acp --typed=claude --resume") == "claude")
	check("a value's words name no agent", simul.program('tern acp --prompt="ask omp today" vibe') == "vibe"
		and simul.program("FOO=1 tern acp agy") == "agy"
		and simul.program("tern plain sh -c 'sleep 60' tern acp omp") == "tern")
	check("another tern command stays tern", simul.program("tern inspect --json") == "tern" and simul.program("tern acp") == "tern")
	check("a pane that only reports progress is not an agent", not simul.is_agent(nil, nil, "sleep") and not simul.is_agent(nil, nil, "cargo") and not simul.is_agent(nil, nil, nil))
	check("an empty model or reply is none", not simul.is_agent("", "", "zsh"))
	-- Tern 0.9.10 lists other full-screen programs as agent panes too, with no
	-- model and no message: only the program the pane runs keeps a row, as
	-- for an omp whose surface Tern lost.
	check("a TUI Tern lists as an agent pane is not an agent", not simul.is_agent(nil, nil, "less"))
end

-- undrawn: an omp listed bare (no model, no surface) counts as
-- undrawn only after the grace; one that draws again, or leaves, is forgotten.
do
	local blank, out = simul.undrawn({}, { [7] = true }, 1000, 30)
	check("a pane first seen bare is not undrawn yet", blank[7] == 1000 and out[7] == nil)
	blank, out = simul.undrawn(blank, { [7] = true }, 1029, 30)
	check("it is not undrawn within the grace (a fresh omp before its first frame)", blank[7] == 1000 and out[7] == nil)
	blank, out = simul.undrawn(blank, { [7] = true, [8] = true }, 1030, 30)
	check("bare for the whole grace: undrawn; a newly bare pane starts its own clock", out[7] == true and out[8] == nil and blank[8] == 1030)
	blank, out = simul.undrawn(blank, { [8] = true }, 1031, 30)
	check("a pane that draws again is forgotten", blank[7] == nil and out[7] == nil)
	blank, out = simul.undrawn(blank, { [7] = true }, 1040, 30)
	check("bare again later: the clock starts over", blank[7] == 1040 and out[7] == nil and blank[8] == nil)

	local lost = agent(7, "working", 0, { undrawn = true })
	check("an undrawn agent needs the user even while Tern says it works", simul.needs_you(lost))
	check("an undrawn agent the user dismissed leaves the queue", not simul.needs_you(agent(7, "idle", 0, { undrawn = true, dismissed = true })))
	check("an idle undrawn agent with no finished turn is queued too", simul.needs_you(agent(8, "idle", 0, { undrawn = true })))
end

local function join(list: { string }): string
	return table.concat(list, " ")
end

-- Versions: Tern's managed omp names each build's process by its version; the
-- numbers compare as numbers, and a pre-release is older than its release.
do
	check("a build's process name is its version", simul.build_name("18.10.4") == "18.10.4" and simul.build_name("18.13.0-rc.1") == "18.13.0-rc.1")
	check("other process names give no version", simul.build_name("omp") == nil and simul.build_name("python3.12.1") == nil and simul.build_name(nil) == nil)
	check("omp --version gives the version", simul.version_line("omp/18.12.6\n") == "18.12.6" and simul.version_line("") == nil)
	check("versions compare by number", simul.version_compare("18.10.4", "18.12.6") == -1 and simul.version_compare("18.12.10", "18.12.9") == 1 and simul.version_compare("18.12.6", "18.12.6") == 0)
	check("a pre-release is older than its release", simul.version_compare("18.13.0-rc.1", "18.13.0") == -1 and simul.version_compare("18.13.0", "18.13.0-rc.1") == 1)
end

-- launch: synthetic `tern process --json` data for omp under zsh, a shell
-- whose omp exited, and omp as a pane's own program.
do
	local file = "/s/-work-orbit-maps/a.jsonl"
	local under_shell = {
		pane = 42,
		child = { pid = 101, name = "zsh", argv = { "/bin/zsh", "-l" }, cwd = "/work/orbit-maps" },
		group = 202,
		foreground = { pid = 202, name = "18.10.4", argv = { "omp" }, cwd = "/work/orbit-maps" },
	}
	local launch = simul.launch(under_shell, file, "18.12.6")
	check("an omp under a shell: its pid, its shell, and the version from its process before the transcript's",
		launch ~= nil and launch.pid == 202 and launch.shell == 101 and launch.version == "18.10.4" and launch.via == "process" and launch.file == file,
		launch and tostring(launch.version))
	local exited = { child = under_shell.child, foreground = under_shell.child }
	check("a shell whose omp exited has no launch", simul.launch(exited, file, nil) == nil)
	local own = { child = { pid = 5, name = "omp", argv = { "omp" }, cwd = "/p" }, foreground = { pid = 5, name = "omp", argv = { "omp" }, cwd = "/p" } }
	local alone = simul.launch(own, file, "18.12.6")
	check("omp as the pane's own program has no shell; the transcript names its version", alone ~= nil and alone.shell == nil and alone.version == "18.12.6" and alone.via == "transcript")
	check("an omp whose version nothing says has none", (simul.launch(own, nil, nil) :: any).version == nil)
end

-- restart_argv: flags stay with their values; the first prompt, the session
-- selectors and the start model and level go (a resumed session runs its
-- own).
do
	check("the first prompt after a flag without a value is not sent again", join(simul.restart_argv({ "--auto-approve", "In this plugin, merge two" })) == "--auto-approve")
	check("repeated value flags stay; the prompt goes", join(simul.restart_argv({ "--add-dir", "/a", "--add-dir", "/b", "Read the brief" })) == "--add-dir /a --add-dir /b")
	check("the session selectors go, with their values", join(simul.restart_argv({ "--resume", "/x.jsonl", "--add-dir", "/a", "-c" })) == "--add-dir /a")
	check("the start model and level go; a role's own model stays", join(simul.restart_argv({ "--model", "slow", "--thinking", "low", "--smol", "x/y", "--provider", "p", "--model=opus" })) == "--smol x/y")
	check("inline values stay; an inline selector goes", join(simul.restart_argv({ "--config=/a.yml", "--resume=/x" })) == "--config=/a.yml")
	check("an extension's flag keeps a value-like successor", join(simul.restart_argv({ "--my-flag", "val", "prompt" })) == "--my-flag val")
	check("a string flag takes even a flag-looking value", join(simul.restart_argv({ "--system-prompt", "--odd", "--yolo" })) == "--system-prompt --odd --yolo")
	check("--plan yields to a flag-looking successor", join(simul.restart_argv({ "--plan", "--yolo" })) == "--plan --yolo")
	check("everything after -- is prompt text", join(simul.restart_argv({ "--yolo", "--", "--model", "x" })) == "--yolo")
end

-- restart_line: the command typed at the shell's prompt.
do
	check("safe words stay bare; others are single-quoted", simul.shell_quote("omp") == "omp" and simul.shell_quote("/a b") == "'/a b'" and simul.shell_quote("it's") == "'it'\\''s'" and simul.shell_quote("") == "''")
	check("a backslash and a quote are written outside the single quotes, where fish and POSIX shells agree", simul.shell_quote("a\\b") == "'a'\\\\'b'" and simul.shell_quote("x\\'y") == "'x'\\\\''\\''y'", simul.shell_quote("x\\'y"))
	check("control characters are found", simul.has_control("a\rb") and simul.has_control("a\3b") and simul.has_control("a\nb") and simul.has_control("a\127") and not simul.has_control("a b/é\\'"))
	local launch: simul.Launch = { pid = 1, argv = { "omp", "--auto-approve", "Do X" }, cwd = "/p", shell = 2, shell_cwd = "/p", file = "/s/a b.jsonl" }
	check("a bare program is typed as launched, with the session to resume", simul.restart_line(launch, "/bin/new/omp") == "omp --auto-approve --resume '/s/a b.jsonl'", simul.restart_line(launch, nil))
	local by_path = table.clone(launch)
	by_path.argv = { "/T/omp/versions/18.12.5" }
	check("an old build started by its path is replaced by the newest omp", simul.restart_line(by_path, "/T/omp/bin/omp") == "/T/omp/bin/omp --resume '/s/a b.jsonl'")
	local moved = table.clone(launch)
	moved.cwd = "/q r"
	check("omp that moved directory starts again where it is", simul.restart_line(moved, nil) == "cd -- '/q r' && omp --auto-approve --resume '/s/a b.jsonl'")
	local no_shell = table.clone(launch)
	no_shell.shell = nil
	local no_file = table.clone(launch)
	no_file.file = nil
	check("no line without a shell or a session file", simul.restart_line(no_shell, nil) == nil and simul.restart_line(no_file, nil) == nil)
	check("a session file with a control character cannot be resumed; Bring Here asks this before it closes the pane", simul.resume_blocker("/s/a\rb.jsonl") ~= nil and simul.resume_blocker("/s/a\3b.jsonl") ~= nil and simul.resume_blocker("/s/a b.jsonl") == nil)
	local enter = table.clone(launch)
	enter.cwd = "/p\r"
	enter.shell_cwd = "/q"
	local ctrl_c = table.clone(launch)
	ctrl_c.file = "/s/a\3b.jsonl"
	local plan_out, plan_ready = simul.restart_plan({ { pane = 1, name = "a", state = "idle", launch = ctrl_c, latest = "99.0.0" } :: any })
	check("restart_blocker names a control character under a shell, so the plan skips it", simul.restart_blocker({ pane = 1, name = "a", state = "idle", launch = ctrl_c } :: any) ~= nil and #plan_ready == 0 and #plan_out <= 1)
	check("no line to type when a name holds a control character", simul.restart_line(enter, nil) == nil and simul.restart_line(ctrl_c, nil) == nil)
end

-- restart_plan: older omp agents; idle ones with a session file restart,
-- under a shell or as their pane's own program. A parked one does not.
do
	local function omp(pane: number, state: string, version: string?, shell: number?, file: string?): simul.Agent
		return agent(pane, state, 0, {
			name = "a" .. pane,
			latest = "18.12.6",
			launch = { pid = pane, version = version, argv = { "omp" }, cwd = "/p", shell = shell, shell_cwd = "/p", file = file },
		})
	end
	local list = {
		omp(1, "idle", "18.10.4", 9, "/f"), -- restarts in its shell
		omp(2, "working", "18.10.4", 9, "/f"), -- would lose its turn
		omp(3, "waiting_input", "18.12.1", 9, "/f"), -- would lose its question
		omp(4, "idle", "18.12.6", 9, "/f"), -- current
		omp(5, "idle", nil, 9, "/f"), -- version unknown: not called older
		omp(6, "idle", "18.12.5", nil, "/f"), -- its pane's own program: restarts in a new pane
		omp(7, "idle", "18.12.5", 9, nil), -- no session file
		agent(8, "idle", 0), -- not omp
		omp(9, "parked", "18.12.1", 9, "/f"), -- in no tab
	}
	local outdated, ready = simul.restart_plan(list)
	local function panes(l: { simul.Agent }): string
		local out = {}
		for _, a in l do
			table.insert(out, tostring(a.pane))
		end
		return table.concat(out, ",")
	end
	check("older omp agents are listed; an unknown version is not called older", panes(outdated) == "1,2,3,6,7,9", panes(outdated))
	check("idle ones with a session file restart, with or without a shell", panes(ready) == "1,6", panes(ready))
	check("each refusal names its reason", simul.restart_blocker(list[2]) == "working" and simul.restart_blocker(list[3]) == "waiting for input"
		and string.find(simul.restart_blocker(list[7]) or "", "session file", 1, true) ~= nil
		and string.find(simul.restart_blocker(list[9]) or "", "parked", 1, true) ~= nil
		and simul.restart_blocker(list[8]) == "not a local omp")
	-- An agent Tern no longer draws restarts working or waiting too; the
	-- older omp's bulk restart still takes idle ones only.
	local lost_working = omp(10, "working", "18.10.4", 9, "/f")
	lost_working.undrawn = true
	local lost_waiting = omp(11, "waiting_input", "18.12.6", 9, "/f")
	lost_waiting.undrawn = true
	local lost_parked = omp(12, "parked", "18.12.6", 9, "/f")
	lost_parked.undrawn = true
	local lost_bare = agent(13, "working", 0, { undrawn = true })
	check("an undrawn agent restarts while it works or waits", simul.restart_blocker(lost_working) == nil and simul.restart_blocker(lost_waiting) == nil)
	check("an undrawn agent still needs a tab and a local omp", string.find(simul.restart_blocker(lost_parked) or "", "parked", 1, true) ~= nil and simul.restart_blocker(lost_bare) == "not a local omp")
	local _, lost_ready = simul.restart_plan({ lost_working, list[1] })
	check("the older omp restart leaves a working undrawn agent to its own card", panes(lost_ready) == "1", panes(lost_ready))
	-- The FAULTS case: one blocked older omp was described as "None is idle".
	local lone = simul.restart_wait_hint({ list[7] })
	check("a lone blocked agent's hint names its real reason", string.find(lone, "session file", 1, true) ~= nil and string.find(lone, "None is idle", 1, true) == nil, lone)
	check("busy agents only: the hint says none is idle", simul.restart_wait_hint({ list[2], list[3] }) == "None is idle. Agents that work or wait for input are not restarted.")
	check("several with another reason point to the review that lists them", string.find(simul.restart_wait_hint({ list[2], list[7] }), "Restart older omp", 1, true) ~= nil)

	-- restart_command: the own-program relaunch keeps flags, drops the first
	-- prompt, and runs the newest omp by its path.
	local own: simul.Launch = { pid = 1, argv = { "omp", "--add-dir", "/a b", "Read the brief" }, cwd = "/p", file = "/s.jsonl" }
	local command = simul.restart_command(own, "/bin/omp-new")
	check("an own-program restart runs the newest omp with the flags and --resume", command ~= nil and table.concat(command, "|") == "/bin/omp-new|--add-dir|/a b|--resume|/s.jsonl", if command then table.concat(command, "|") else "nil")
	check("without the newest omp's path the program stays as it was", (simul.restart_command(own, nil) or {})[1] == "omp")
	check("no session file, no command", simul.restart_command({ pid = 1, argv = { "omp" }, cwd = "/p" }, "/bin/omp") == nil)
end

-- parked_panes: an omp pane no tab holds is parked; a pane in a tab, or a
-- parked pane with no omp session file (a shell, the roster), is not.
do
	local info = {
		sessions = {
			{ tabs = { { blocks = { { id = 1 }, { id = 2 } } } } },
			{ tabs = {} },
		},
		panes = {
			{ pane = 1, title = "in a tab", cwd = "/a", omp_session_file = "/s1" },
			{ pane = 3, title = "INBOX", cwd = "/pim", omp_session_file = "/s3" },
			{ pane = 4, title = "Simul", cwd = "/", omp_session_file = nil },
			{ pane = 5, title = "", cwd = "/b", omp_session_file = "" },
		},
	}
	local found = simul.parked_panes(info)
	local keys = {}
	for pane in found do
		table.insert(keys, pane)
	end
	check("only the omp pane in no tab is parked", #keys == 1 and found[3] ~= nil and found[3].file == "/s3" and found[3].cwd == "/pim", tostring(#keys))
	check("an answer without sessions finds nothing", next(simul.parked_panes({ panes = info.panes })) == nil)
end

-- background_panes: a closed window's omp agents are the panes Tern links to
-- an omp session file whose program runs on (a shell or an exited omp is
-- not); a working one has been quiet for 0 ms.
do
	-- A JSON null decodes to nil in Tern; Tern's own null value is a userdata.
	local null = newproxy(false)
	local info = {
		panes = {
			{ pane = 1, title = "omp", cwd = "/p", omp_session_file = "/s1.jsonl", working = true, quiet_ms = 40 },
			{ pane = 2, title = "SHIP: Publish", cwd = "/q", omp_session_file = "/s2.jsonl", working = false, quiet_ms = 125000, exited = null },
			{ pane = 3, title = "zsh", cwd = "/r", working = false, quiet_ms = 9000 },
			{ pane = 4, title = "omp", cwd = "/t", omp_session_file = "/s4.jsonl", working = false, quiet_ms = 10, exited = 0 },
			{ pane = 5, cwd = "/u", omp_session_file = "" },
		},
	}
	local rows = simul.background_panes(info)
	check("only running omp panes are background agents", #rows == 2 and rows[1].pane == 1 and rows[2].pane == 2, tostring(#rows))
	check("a working one has been quiet for 0 ms", rows[1].working and rows[1].quiet_ms == 0)
	check("an idle one keeps its quiet time and session file", not rows[2].working and rows[2].quiet_ms == 125000 and rows[2].file == "/s2.jsonl" and rows[2].title == "SHIP: Publish")
	check("an answer without panes finds none", #simul.background_panes({}) == 0 and #simul.background_panes(nil) == 0)
end

-- open_windows and background_keys: the keys probed for a closed window's
-- sessions are "" and 2..high, less the open windows (CLIs do not count).
do
	local open = simul.open_windows({ clients = { { kind = "window", window = "" }, { kind = "cli", window = "" }, { kind = "window", window = "3" } } })
	check("the open windows are the window clients' keys", open ~= nil and open[""] == true and open["3"] == true and open["2"] == nil)
	check("an answer without clients says nothing", simul.open_windows({}) == nil)
	local keys = simul.background_keys(open :: any, 5)
	check("the probe skips open windows", table.concat(keys, ",") == "2,4,5", table.concat(keys, ","))
	local first_closed = simul.background_keys({ ["2"] = true }, 3)
	check("a closed first window is probed as \"\"", first_closed[1] == "" and table.concat(first_closed, ",") == ",3", table.concat(first_closed, ","))
end

-- state_began: a first-seen idle or waiting agent's start comes from its
-- transcript; a known transition or a working agent keeps the windows' time.
do
	check("first seen idle: the transcript's time", simul.state_began(1000, nil, "idle", 400) == 400)
	check("first seen parked: the transcript's time", simul.state_began(1000, nil, "parked", 400) == 400)
	check("a seen transition keeps its time", simul.state_began(1000, "working", "idle", 400) == 1000)
	check("working keeps its time: the last turn is not its start", simul.state_began(1000, nil, "working", 400) == 1000)
	check("a turn written after the state began changes nothing", simul.state_began(1000, nil, "idle", 1200) == 1000)
end

-- plain: the preview loses markdown marks but keeps its words.
do
	local text = "## Summary\n**Warning first:** the `/` disk is full. See [the log](https://x.y/z).\n- item one\n> quoted\nkeep __init__ and a_b * c"
	local got = simul.plain(text)
	check("headings, bold, code, links, list and quote marks go", got == "Summary\nWarning first: the / disk is full. See the log.\nitem one\nquoted\nkeep init and a_b * c", got)
	local tabled = simul.plain("I updated it.\n\n| Plan | Old | New |\n|---|:--:|---:|\n| Basic | $10 | $12 |\n| **Pro** | $20 | $24 |\n\nReceipt saved.")
	check("a table is one line: rows by \"; \", cells by \" · \"", tabled == "I updated it.\n\nPlan · Old · New; Basic · $10 · $12; Pro · $20 · $24\n\nReceipt saved.", tabled)
	local fenced = simul.plain("Run:\n```bash\nmake test\n```\nDone.")
	check("code fences go, their lines stay", fenced == "Run:\nmake test\nDone.", fenced)
	check("a lone pipe or rule is no table", simul.plain("a | b\n---\nc") == "a | b\n---\nc")
end

-- written: the newest entry's own time, the end of the last turn.
do
	local entries = {
		{ type = "message", timestamp = "2026-10-26T01:00:00.000Z" },
		{ type = "message", timestamp = "2026-10-26T02:30:00.000Z" },
		{ type = "model_change" },
	}
	check("the newest entry with a time is the end of the last turn", cache.written(entries) == cache.iso("2026-10-26T02:30:00.000Z"))
	check("no times, nothing", cache.written({ { type = "message" } }) == nil)
end

-- restart_reason and bring_failure: what a failed restart or bring-here says.
do
	check("a restart's stderr is its reason", simul.restart_reason(11, false, "another restart held the pane layout for 30 s; omp still runs\n", 70) == "another restart held the pane layout for 30 s; omp still runs")
	local long_error = "cannot split: " .. string.rep("the Tern CLI explains at length. ", 20) .. "\nomp stopped but did not start in a new pane; resume it from its project's past sessions\n"
	check("exit 9 keeps the recovery words however long the CLI's error is", simul.restart_reason(9, false, long_error, 70) == "omp stopped but did not start in a new pane; resume it from its project's past sessions")
	check("no stderr, the exit code", simul.restart_reason(11, false, "", 70) == "exit 11")
	local timed = simul.restart_reason(-1, true, "", 70)
	check("a timeout names its length and says omp may be stopped", string.find(timed, "70 s", 1, true) ~= nil and string.find(timed, "omp may be stopped", 1, true) ~= nil, timed)
	local closed, title, detail = simul.bring_failure(4, false, "closed\n", "omp did not exit within 15 s\n", "window 2", 25)
	check("a bring-here that failed after the pane closed says so and where to resume", closed and title == "Simul closed it in window 2 but omp has not exited" and string.find(detail, "omp did not exit within 15 s", 1, true) ~= nil and string.find(detail, "Resume it from its project's past sessions", 1, true) ~= nil, title .. " / " .. detail)
	local timed_closed, _, timed_detail = simul.bring_failure(-1, true, "closed\n", "", "the first window", 25)
	check("a timeout after the close is the same", timed_closed and string.find(timed_detail, "25 s", 1, true) ~= nil)
	local open, open_title, open_detail = simul.bring_failure(3, false, "", "cannot close its pane: boom\n", "window 2", 25)
	check("a failure before the close is a plain failure", not open and open_title == "Simul could not bring it here" and open_detail == "cannot close its pane: boom")
	local gone_closed, gone_title = simul.bring_after_timeout(1, false, "tern process: no block is called `5`\n", "window 2", 25)
	check("a timed-out bring whose pane is gone says the pane closed and the row leaves", gone_closed and gone_title == "Simul closed it in window 2 but omp has not exited", gone_title)
	local still_closed, still_title = simul.bring_after_timeout(0, false, "", "window 2", 25)
	check("a timed-out bring whose pane still exists is a plain failure", not still_closed and still_title == "Simul could not bring it here")
	local conn_closed, conn_title = simul.bring_after_timeout(1, false, "tern: cannot connect to Tern\n", "window 2", 25)
	check("a probe that failed for another reason (no connection) does not prove the pane is gone", not conn_closed and string.find(conn_title, "could not tell", 1, true) ~= nil, conn_title)
	local unknown_closed, unknown_title, unknown_detail = simul.bring_after_timeout(-1, true, "", "window 2", 25)
	check("a look that fails to answer says the pane may be closed and how to resume", not unknown_closed and string.find(unknown_title, "could not tell", 1, true) ~= nil and string.find(unknown_detail, "Resume it", 1, true) ~= nil)
	local early_timeout, _, early_detail = simul.bring_failure(-1, true, "", "", "window 2", 25)
	check("a timeout before the close names the close", not early_timeout and early_detail == "closing its pane took longer than 25 s")
end

-- restart_notice: plain success only when the palette has no visible roster.
do
	check("the roster does not toast a successful restart", simul.restart_notice({ "Fix tests" }, {}, "18.12.6", false) == nil)
	local one = simul.restart_notice({ "Fix tests" }, {}, "18.12.6", true)
	check("one agent restarted is named", one == "Fix tests restarted on omp 18.12.6", one)
	local mixed, detail = simul.restart_notice({ "a" }, { { name = "b", reason = "omp did not exit within 15 s" } }, "18.12.6", false)
	check("a partial restart counts both and names the failure", mixed == "1 of 2 agents restarted on omp 18.12.6" and detail == "b: omp did not exit within 15 s", mixed)
end

-- cache.runtime_version: the newest build stamp in a transcript's tail.
do
	local entries = { { type = "message", runtime = { version = "18.12.4" } }, { type = "compaction" }, { type = "message", runtime = { version = "18.12.6" } }, { type = "model_change" } }
	check("the newest stamp wins", cache.runtime_version(entries) == "18.12.6")
	check("a transcript from before the stamps has none", cache.runtime_version({ { type = "message" } }) == nil)
end

-- settle_restarts: a restart is never a finished turn, whether omp's start
-- shows as work, or the pane stays idle throughout (Tern's alert for the old
-- omp's exit then stands); pending restarts settle or expire.
do
	local since: simul.Since = {
		["1"] = { state = "idle", at = 105, seen = 105, from = "working" }, -- the idle after its restart at 100
		["2"] = { state = "idle", at = 90, seen = 90 }, -- idle throughout its restart at 100
		["3"] = { state = "working", at = 101, seen = 101 }, -- omp still starting
		["5"] = { state = "idle", at = 90, seen = 90 }, -- idle throughout; its restart succeeded at 102
	}
	local restarts = { ["1"] = { began = 100 }, ["2"] = { began = 100 }, ["3"] = { began = 100 }, ["4"] = { began = 10 }, ["5"] = { began = 100, done = 102 } }
	local out, left, changed = simul.settle_restarts(since, restarts, 110, 60, 5)
	local agent1 = agent(1, "idle", 105, { from = "working", restarted = out["1"].restarted })
	check("the idle after a restart is not a finished turn", out["1"].restarted == true and not simul.finished(agent1) and not simul.needs_you(agent1))
	local agent2 = agent(2, "idle", 90, { alert = true, restarted = out["2"].restarted })
	check("Tern's alert for the old omp's exit is no finished turn either", out["2"].restarted == true and not simul.finished(agent2))
	check("a new idle spell settles a restart; one still starting stays", left["1"] == nil and left["3"] ~= nil and out["3"].restarted == nil)
	check("an idle-throughout restart stays until its grace after success ends", left["2"] ~= nil and left["5"] == nil and out["5"].restarted == true)
	check("an old restart is dropped", left["4"] == nil and changed)
	local tracked = simul.track(out, { { pane = 1, state = "working" } }, 120)
	check("the mark ends with the spell", tracked["1"].restarted == nil)
end

-- A restart that comes during a finished turn passes it on: the agent keeps
-- its place in the queue, and its badge only while nobody had seen the turn.
do
	local finished = agent(1, "idle", 90, { from = "working", looked = true })
	local mark = simul.restart_mark(finished, 100)
	check("a restart during a finished turn records the turn and that it was seen", mark.began == 100 and mark.turn == true and mark.looked == true)
	check("a restart of an agent with no finished turn records none", simul.restart_mark(agent(2, "idle", 90), 100).turn == nil)
	check("a dismissed turn is not passed on", simul.restart_mark(agent(3, "idle", 90, { from = "working", dismissed = true }), 100).turn == nil)
	check("the mark survives tern.kv", simul.restarts({ ["1"] = { began = 100, turn = true, looked = true, done = "x" } })["1"].turn == true and simul.restarts({ ["1"] = { began = 100, turn = "yes" } })["1"].turn == nil)

	local since: simul.Since = {
		["1"] = { state = "idle", at = 90, seen = 90, from = "working", looked = true }, -- idle throughout
		["2"] = { state = "idle", at = 105, seen = 105 }, -- the new pane of an own-program restart
		["3"] = { state = "idle", at = 90, seen = 90, from = "working" }, -- unseen, idle throughout
	}
	local out = simul.settle_restarts(since, {
		["1"] = { began = 100, turn = true, looked = true },
		["2"] = { began = 100, turn = true },
		["3"] = { began = 100, turn = true },
	}, 103, 60, 5)
	local kept = agent(1, "idle", 90, { from = "working", alert = true, looked = out["1"].looked, restarted = out["1"].restarted, turn = out["1"].turn })
	check("an idle-throughout restart keeps the finished turn in the queue", simul.finished(kept) and simul.needs_you(kept))
	check("a seen turn stays seen despite Tern's alert for the old omp's exit", simul.seen(kept))
	local moved = agent(2, "idle", 105, { restarted = out["2"].restarted, turn = out["2"].turn })
	check("the new pane of an own-program restart keeps the turn", simul.needs_you(moved) and not simul.seen(moved))
	local unseen = agent(3, "idle", 90, { from = "working", restarted = out["3"].restarted, turn = out["3"].turn })
	check("an unseen turn stays unseen through its restart", not simul.seen(unseen))
	local reread = simul.since(out)
	check("the passed-on turn survives tern.kv and the next poll", reread["1"].turn == true and simul.track(reread, { { pane = 1, state = "idle" } }, 200)["1"].turn == true)
	check("the turn ends with the spell", simul.track(reread, { { pane = 1, state = "working" } }, 200)["1"].turn == nil)
end

-- move_spell: a restart in a new pane takes the old pane's idle spell along,
-- so the card keeps its lane, its time and the user's dismissal there.
do
	local since: simul.Since = {
		["1"] = { state = "idle", at = 90, seen = 100, from = "working", from_at = 50, looked = true, result = "done" },
		["2"] = { state = "idle", at = 80, seen = 100, from = "working", dismissed = true },
		["3"] = { state = "exited", at = 99, seen = 100, from = "idle", held = { state = "idle", at = 70, seen = 98, from = "working" } },
		["11"] = { state = "idle", at = 104, seen = 104 }, -- omp's start in the new pane
		["12"] = { state = "working", at = 104, seen = 104 },
	}
	local out = simul.move_spell(since, 1, 11, { began = 100, turn = true, looked = true }, 105) :: simul.Since
	local moved = out["11"]
	check("the moved spell keeps its start, the state before it and its result", moved.at == 90 and moved.from == "working" and moved.from_at == 50 and moved.result == "done")
	check("the old pane's spell stays for a poll that still lists it", out["1"] ~= nil)
	local card = agent(11, "idle", moved.at, { from = moved.from, looked = moved.looked, restarted = moved.restarted, turn = moved.turn })
	check("the finished turn stays in the queue as a restart's idle", moved.restarted == true and simul.needs_you(card) and simul.seen(card))
	local dismissed = (simul.move_spell(since, 2, 11, { began = 100 }, 105) :: simul.Since)["11"]
	check("a dismissed card stays dismissed", dismissed.dismissed == true and dismissed.turn == nil)
	local held = (simul.move_spell(since, 3, 11, nil, 105) :: simul.Since)["11"]
	check("the idle spell an exit holds moves, and its finished turn with it", held.state == "idle" and held.at == 70 and held.held == nil and held.turn == true)
	check("a new pane whose agent already works keeps its own spell", simul.move_spell(since, 1, 12, nil, 105) == nil)
	check("a pane with no spell moves nothing", simul.move_spell(since, 7, 11, nil, 105) == nil)
	check("nothing moves onto a pane no poll has seen yet", simul.move_spell(since, 1, 13, nil, 105) == nil)
	local ran = table.clone(since)
	ran["11"] = { state = "idle", at = 104, seen = 104, from = "working", from_at = 103, result = "failed" }
	check("a turn that already ended in the new pane keeps its spell", simul.move_spell(ran, 1, 11, nil, 105) == nil)

	-- The new pane was not listed yet when the restart reported: its mark
	-- (`from`) moves the spell once a poll sees omp's idle start there.
	local early: simul.Since = { ["1"] = since["1"] }
	local _, waiting = simul.settle_restarts(early, { ["13"] = { began = 100, turn = true, from = 1 } }, 105, 120, 10)
	check("the mark waits for the new pane", waiting["13"] ~= nil)
	early["13"] = { state = "idle", at = 106, seen = 106 }
	local settled, left = simul.settle_restarts(early, { ["13"] = { began = 100, turn = true, from = 1 } }, 107, 120, 10)
	check("omp's idle start there takes the old spell and settles the mark", left["13"] == nil and settled["13"].at == 90 and settled["13"].turn == true)
	local looked = simul.move_spell({ ["2"] = since["2"], ["13"] = { state = "idle", at = 106, seen = 106, looked = true } }, 2, 13, { began = 100 }, 107) :: simul.Since
	check("a look at the new pane before the move stays", looked["13"].looked == true)
	check("the mark's old pane survives tern.kv", simul.restarts({ ["13"] = { began = 100, from = 1 } })["13"].from == 1)
end

-- State-chip taps use the same state-specific jump as the window commands.
do
	local rows = { agent(1, "waiting_input", 10), agent(2, "working", 20), agent(3, "idle", 30) }
	for i, state in { "waiting_input", "working", "idle" } do
		local target = simul.next_agent(rows, state, nil)
		check("state chip selects " .. state, target ~= nil and target.pane == i)
	end
	check("an empty state chip has no jump target", simul.next_agent({}, "working", nil) == nil)
end

-- After a reload: the first poll compares with the stored states, so only a
-- wait that began during the reload toasts; the jump history comes back.
do
	local stored = simul.stored_states(simul.since({
		["1"] = { state = "working", at = 10 },
		["2"] = { state = "waiting_input", at = 10 },
	}))
	local now = { agent(1, "waiting_input", 20), agent(2, "waiting_input", 10), agent(3, "waiting_input", 20) }
	local waiting = simul.newly_waiting(stored, now)
	check("a wait that began during a reload toasts; an old one and an unknown pane do not", #waiting == 1 and waiting[1].pane == 1)
	local h = simul.history({ recent = { 5, 4, 5, "x", 3 }, back = { pane = 4, session = 9 } }, 2)
	check("the stored history comes back, deduplicated and capped", #h.recent == 2 and h.recent[1] == 5 and h.recent[2] == 4 and h.back ~= nil and h.back.pane == 4 and h.back.session == 9)
	check("a damaged history is empty", #simul.history({ recent = "no", back = { pane = "4" } }, 8).recent == 0 and simul.history(nil, 8).back == nil)
end

-- Poll drivers relay: one polls, a later one takes over once Tern paused the
-- hooks of the ones before it, or after they have been silent for the whole
-- wait while it kept beating.
do
	local T = 120000
	-- Beats every second from 0 to `stop` (ms), the way a driver's loop runs.
	local function run(from: number, stop: number, period: number): simul.Beat
		local b: simul.Beat? = nil
		for t = from, stop, period do
			b = simul.beat(b, t, 3 * period)
		end
		return b :: simul.Beat
	end
	local beats = { run(0, 10000, 1000), run(500, 10500, 1000) }
	check("the second driver waits while the first beats", not simul.may_poll(beats, 2, 10500, T) and simul.may_poll(beats, 1, 10000, T))
	-- The first stops at 10 s; the second keeps beating.
	beats[2] = run(500, 129500, 1000)
	check("the second driver waits out the stall", not simul.may_poll(beats, 2, 129500, T))
	beats[2] = run(500, 130500, 1000)
	check("the second driver takes over once the first was silent for the whole wait", simul.may_poll(beats, 2, 130500, T))
	beats[1] = simul.beat(beats[1], 131000, 3000)
	check("a first driver that comes back takes its turn again", not simul.may_poll(beats, 2, 131500, T))
	-- A sleeping window: both drivers silent for 10 minutes, then both beat again.
	local asleep = { run(0, 10000, 1000), simul.beat(run(500, 10500, 1000), 610500, 3000) }
	check("a sleep breaks the second driver's run, so the first keeps its turn", not simul.may_poll(asleep, 2, 610500, T))
	local third = { run(0, 10000, 1000), run(500, 20500, 1000), run(0, 150000, 10000) }
	check("the third driver waits for every driver before it", not simul.may_poll(third, 3, 140000, T) and simul.may_poll(third, 3, 150000, T))
	check("a driver with no beats does not hold the turn", simul.may_poll({ [2] = run(0, 130000, 1000) }, 2, 130000, T))
	-- Tern pauses the timer hook at 10 s for 5 minutes (its `budget` event).
	local tripped = { run(0, 10000, 1000), run(500, 10500, 1000) }
	local timer_off = { timer = 10000 + 300000 }
	check("the second driver polls at once when Tern paused the first one's hook", simul.may_poll(tripped, 2, 10500, T, timer_off))
	check("a young run of the second driver still polls while the first is paused", simul.may_poll({ tripped[1], run(9000, 10500, 1000) }, 2, 10500, T, timer_off))
	-- The pause ends at 310 s (its stored end, before or without the resume event).
	check("a first driver whose pause ended takes its turn again",
		not simul.may_poll({ simul.beat(tripped[1], 310500, 3000), run(500, 311000, 1000) }, 2, 311000, T, timer_off))
	check("a pause of another driver's hook does not hand the turn on", not simul.may_poll(tripped, 2, 10500, T, { process = 400000 }))
	local both = { run(0, 10000, 1000), run(500, 20500, 1000), run(0, 30000, 10000) }
	check("the third driver waits while the second, not paused, holds its turn", not simul.may_poll(both, 3, 30000, T, timer_off))
	check("the third driver polls at once when Tern paused both hooks before it", simul.may_poll(both, 3, 30000, T, { timer = 310000, await = 25500 + 5000 }))
	local sleep_off = { await = 400000 }
	check("a driver before it that stopped with no pause holds the turn for the whole wait",
		not simul.may_poll(both, 3, 30000, T, sleep_off) and simul.may_poll({ both[1], both[2], run(0, 130000, 10000) }, 3, 130000, T, sleep_off))
end

-- A focused pane gets no alert, and a non-omp agent has no transcript fallback.
do
	local rows = { { pane = 3, state = "idle", program = "codex", focused = true } }
	for _, result in { "done", "failed" } do
		local before = simul.track({}, rows, 100)
		local ended = simul.finish(before, 3, result, 110)
		local after = simul.track(simul.since(ended), rows, 111)
		local spell = after["3"]
		local card = agent(3, "idle", spell.at, { from = spell.from, result = spell.result, focused = true, looked = spell.looked })
		check("an unseen " .. result .. " turn queues even in the focused pane", simul.needs_you(card) and card.result == result and card.since == 110)
		local duplicate = simul.finish(after, 3, result, 111)
		check("a second window's finish keeps the same spell", duplicate["3"].at == spell.at and duplicate["3"].looked == true)
	end
end

-- finish and track: the result of a finished turn stays on the spell.
do
	local working = simul.track({}, { { pane = 1, state = "working" } }, 100)
	local done = simul.finish(working, 1, "failed", 110)
	check("finish records the result on the pane's entry", done["1"].result == "failed" and done["1"].at == 100)
	check("finish leaves the old map alone", working["1"].result == nil)
	local idle = simul.track(done, { { pane = 1, state = "idle" } }, 111)
	check("the result follows the pane into idle", idle["1"].result == "failed" and idle["1"].state == "idle" and idle["1"].from == "working")
	local renewed = simul.track(idle, { { pane = 1, state = "idle" } }, 200)
	check("a renewed idle entry keeps the result", renewed["1"].result == "failed" and renewed["1"].seen == 200)
	local focused = simul.track(idle, { { pane = 1, state = "idle", focused = true } }, 112)
	check("a focused idle entry keeps the result", focused["1"].result == "failed" and focused["1"].looked == true)
	check("the next turn clears the result", simul.track(idle, { { pane = 1, state = "working" } }, 210)["1"].result == nil)
	check("a question clears the result", simul.track(idle, { { pane = 1, state = "waiting_input" } }, 210)["1"].result == nil)
	check("an exit keeps the result", simul.track(idle, { { pane = 1, state = "exited" } }, 210)["1"].result == "failed")
	check("an unlisted pane keeps its result for a while", simul.track(idle, {}, 150)["1"].result == "failed")
	local exited = simul.finish(idle, 1, "exited", 220)
	check("a later result replaces the earlier one", exited["1"].result == "exited")
	local unknown = simul.finish({}, 7, "done", 300)
	check("a result for a pane no window listed yet is kept", unknown["7"] ~= nil and unknown["7"].result == "done" and unknown["7"].at == 300)
	local closed = simul.finish({}, 8, "closed", 300)
	check("a closed pane's result is an exited entry", closed["8"].state == "exited")
	local still = simul.track(unknown, { { pane = 7, state = "working" } }, 301)
	check("a result guessed for an unlisted pane goes when the pane works", still["7"].result == nil)
	local read = simul.since({ ["1"] = { state = "idle", at = 5, result = "done" }, ["2"] = { state = "idle", at = 5, result = 3 } })
	check("since reads a string result back", read["1"].result == "done")
	check("since ignores a result of another type", read["2"].result == nil)
	local settled = simul.settle_restarts(idle, { ["1"] = { began = 120 } }, 130, 60, 5)
	check("a restart keeps the result", settled["1"].result == "failed")
	check("dismissing keeps the result", simul.dismiss(idle, 1)["1"].result == "failed")
end

-- title_parts: icon, tag and the rest of an omp session title.
do
	local Contracts = require("../lib/contracts")
	local function parts(title: string): string
		local icon, tag, rest = simul.title_parts(title)
		return string.format("[%s|%s|%s]", icon or "-", tag or "-", rest)
	end
	check("title_parts splits an icon, a tag and the rest", parts("\u{f0453} RELOAD: Improve Simul") == "[\u{f0453}|RELOAD|Improve Simul]", parts("\u{f0453} RELOAD: Improve Simul"))
	check("title_parts finds a tag with no icon", parts("LEDGER: Review inbox") == "[-|LEDGER|Review inbox]", parts("LEDGER: Review inbox"))
	check("title_parts finds an icon with no tag", parts("\u{2605} Fix the build") == "[\u{2605}|-|Fix the build]", parts("\u{2605} Fix the build"))
	check("title_parts leaves a plain title", parts("Fix the build") == "[-|-|Fix the build]")
	check("title_parts leaves an empty title", parts("") == "[-|-|]")
	check("a lowercase word before a colon is no tag", parts("note: text") == "[-|-|note: text]", parts("note: text"))
	check("a mixed-case word before a colon is no tag", parts("Plan: text") == "[-|-|Plan: text]")
	check("a tag of one character is no tag", parts("A: text") == "[-|-|A: text]")
	check("a tag of two characters is a tag", parts("QA: text") == "[-|QA|text]")
	local longest = string.rep("A", Contracts.LIMIT.tag)
	check("a tag of the limit's length is a tag", parts(longest .. ": x") == "[-|" .. longest .. "|x]")
	check("a tag past the limit is no tag", parts(longest .. "B: x") == "[-|-|" .. longest .. "B: x]")
	check("a tag takes digits, hyphens and underscores", parts("PILOT-2_B: go") == "[-|PILOT-2_B|go]")
	check("a tag needs a space after its colon", parts("PILOT:go") == "[-|-|PILOT:go]")
	check("an icon needs a space after it", parts("\u{2605}Fix") == "[-|-|\u{2605}Fix]")
	check("an icon alone is no icon", parts("\u{f0453}") == "[-|-|\u{f0453}]")
	check("a letter of another script is no icon", parts("\u{DC}ber alles") == "[-|-|\u{DC}ber alles]")
	check("an emoji with its selector is one icon", parts("\u{1F680}\u{FE0F} SHIP: now") == "[\u{1F680}\u{FE0F}|SHIP|now]")
	check("a title past the icon keeps its own colons", parts("\u{2713} PILOT: a: b") == "[\u{2713}|PILOT|a: b]")
	check("invalid UTF-8 is left whole", parts("\u{2605}\255 x") == "[-|-|\u{2605}\255 x]")
end

-- Short names use the title parser, not any word before a colon.
do
	for _, sample in {
		{ "LEDGER: Review inbox", "LEDGER" },
		{ "note: fix the build", "note: fix the…" },
		{ "\u{1F680}\u{FE0F} SHIP: now", "SHIP" },
		{ "\u{2605} Fix the build", "Fix the build" },
		{ "Über a long title", "Über a long t…" },
		{ "", "" },
	} do
		check("short title: " .. sample[1], simul.short_title(sample[1]) == sample[2], simul.short_title(sample[1]))
	end
end

-- Crew placement controls attention; a message alone does not imply waiting.
do
	local a = agent(1, "idle", 30, { from = "working", turn_started = 10, hands = { { to = 2, at = 20 } } })
	local b = agent(2, "working", 21, { turn_started = 21 })
	simul.place({ a, b }, 40)
	check("a one-way sender still needs review", simul.needs_you(a))
	a.intent_kind = "awaits"
	simul.place({ a, b }, 40)
	check("an explicit await leaves attention while its receiver works", not simul.needs_you(a) and a.placed_lane == "working")
	b.state = "waiting_input"
	simul.place({ a, b }, 40)
	check("a receiver question stays actionable", simul.needs_you(b) and a.placed_lane == "idle")
	b.dismissed = true
	simul.place({ a, b }, 40)
	check("marking a member done closes its links", simul.needs_you(a) and #a.crew_edges == 0)
end

-- The bar and the widget show a crew once, as the roster's card: at its
-- first member in queue order; the queue itself keeps every agent.
do
	local function worker(pane: number, since: number): simul.Agent
		return agent(pane, "waiting_input", since, { omp_session = "s" .. pane, reports_to = "parent",
			lineage = { parent_session = "s1", parent_pane = 1, reports_to = "parent", spawn_id = "w" .. pane, at = 1 } })
	end
	local lead = agent(1, "working", 5, { omp_session = "s1" })
	local agents = { lead, worker(2, 10), worker(3, 20), agent(4, "waiting_input", 30, { omp_session = "s4" }) }
	simul.place(agents, 40)
	check("place names each worker's lead", lead.crew_up == nil and agents[2].crew_up == 1 and agents[3].crew_up == 1 and agents[4].crew_up == nil)
	-- The lead's session, copied to another host and resumed there, or forked.
	local away = table.clone(lead) :: any
	away.pane, away.crew_up, away.remote = 90, nil, { host = "server", state = "ready" }
	check("a copy of the lead on another host does not stand for it",
		require("../lib/contracts").stands_for({ away, lead } :: any, "s1", function() return true end) == lead :: any)
	away.forked_from, away.omp_session = { "s1" }, "forked"
	simul.place({ away, agents[2], agents[3] }, 40)
	check("a fork there leads no worker of a closed lead", agents[2].crew_up ~= 90 and away.crew_up == nil)
	simul.place(agents, 40)
	check("the queue keeps both workers", #simul.attention(agents, 40) == 3)
	local panes = {}
	for _, entry in simul.queue_entries(agents, 40) do table.insert(panes, entry.pane) end
	check("the exported queue shows the crew once, at its first worker", table.concat(panes, ",") == "2,4", table.concat(panes, ","))
end

-- episode: a refresh failure toasts once per run of failures.
do
	local open, toast = simul.episode(false, true)
	check("the first failure starts a run and toasts", open and toast)
	local still_open, again = simul.episode(open, true)
	check("a failure while the run lasts does not toast", still_open and not again)
	local third_open, third = simul.episode(still_open, true)
	check("the retries stay silent however long the run lasts", third_open and not third)
	local closed, quiet = simul.episode(third_open, false)
	check("a success ends the run and does not toast", not closed and not quiet)
	local ok_open, ok_toast = simul.episode(closed, false)
	check("successes stay quiet", not ok_open and not ok_toast)
	local next_open, next_toast = simul.episode(closed, true)
	check("a failure after a success starts a new run and toasts again", next_open and next_toast)
	-- Two windows fail together: one claim, so one toast.
	local won_a, claims = simul.claim({}, 0, "refresh", 1000, 1000, "A")
	local won_b = simul.claim(claims, 0, "refresh", 1001, 1001, "B")
	check("two windows that fail at once toast once", won_a and not won_b)
	local won_later = simul.claim(claims, 0, "refresh", 1100, 1100, "B")
	check("a later run is a new claim", won_later)
end

-- drawn_marker: the agent behind bar marker n, from the markers line the bar
-- item wrote when it drew (`<at> <window> <pane>...`). It does not look at
-- deadlines or at the line's age: the line is what the bar drew, and the bar
-- removes the file when it hides.
do
	local line = "9995 2 32 33 31\n"
	local first = simul.drawn_marker(line, 1)
	check("drawn_marker 1 is the first pane drawn", first ~= nil and first.pane == 32)
	check("drawn_marker names the window that exported", first ~= nil and first.window == "2")
	local third = simul.drawn_marker(line, 3)
	check("drawn_marker 3 is the third pane drawn (a cold dot last)", third ~= nil and third.pane == 31)
	local none, why = simul.drawn_marker(line, 4)
	check("drawn_marker past the last marker is none", none == nil and why == "none")
	-- The turn-cold-before-redraw case: pane 32's cache has died since the bar
	-- drew it, so a queue worked out now would put pane 33 first. The bar still
	-- shows 32 at marker 1 until it redraws, and the key goes to what is shown.
	local shown = simul.drawn_marker("9995 main 32 33\n", 1)
	check("drawn_marker keeps pointing at what the bar drew", shown ~= nil and shown.pane == 32)
	local old = simul.drawn_marker("100 main 32 33\n", 1)
	check("drawn_marker of an old line is still the line: the bar hides and removes the file", old ~= nil and old.pane == 32)
	local dash = simul.drawn_marker("9995 - 7\n", 1)
	check("drawn_marker of a line that names no window", dash ~= nil and dash.pane == 7 and dash.window == nil)
	local _, missing = simul.drawn_marker(nil, 1)
	check("drawn_marker of no file is absent", missing == "absent")
	local _, junk = simul.drawn_marker("not a line", 1)
	check("drawn_marker of text that is not a marker line is unreadable", junk == "unreadable")
	local _, empty = simul.drawn_marker("9995 main\n", 1)
	check("drawn_marker of a line with no panes is none", empty == "none")
	local _, null = simul.drawn_marker("9995 main null\n", 1)
	check("drawn_marker of a pane that is not a number is unreadable", null == "unreadable")
end

-- The file names the window that wrote it, and the host's stale mark does not.
do
	local json = {
		null = {},
		array = function(items: any)
			return items or {}
		end,
	}
	local written = simul.attention_json(simul.attention_file({}, true, 5, nil, nil, nil, "2"), json)
	check("a live file carries the window that wrote it", written.window == "2")
	check("a named exporter advertises the bar handoff", written.bar_click == 1)
	local alone = simul.attention_json(simul.attention_file({}, true, 5), json)
	check("a live file written with no window names none", alone.window == nil)
	local mark = simul.attention_json(simul.attention_file({}, false, 5, nil, nil, nil, "2"), json)
	check("a stale file names no window", mark.window == nil)
end


-- A mid-turn request (simul.mid_turn): a working agent that waits for you to
-- act outside the chat is in needs you while its turn goes on; without the
-- request it works. A dismissal holds until a newer request.
do
	local request = { kind = "midturn", source = "classifier", need = "please approve with Touch ID", at = 100 }
	local asking = agent(1, "working", 50, { turn_started = 50, midturn = request })
	local plain = agent(2, "working", 50, { turn_started = 50 })
	simul.place({ asking, plain }, 120)
	check("midturn: a working agent with a request goes to needs you", asking.placed_lane == "needs" and simul.needs_you(asking))
	check("midturn: a working agent without one stays working", plain.placed_lane == "working" and not simul.needs_you(plain))
	check("midturn: it weighs as a wait for input, and it is no finished turn",
		simul.reason_weight("midturn", "working") == simul.reason_weight("waiting", "waiting_input") and not simul.finished(asking))
	asking.midturn = nil
	simul.place({ asking, plain }, 130)
	check("midturn: the request's end sends it back to working", asking.placed_lane == "working")
	asking.midturn, asking.request_dismissed = request, 100
	simul.place({ asking, plain }, 130)
	check("midturn: a dismissal of the request holds, and leaves the spell undismissed (crew links stay)",
		asking.placed_lane == "working" and asking.dismissed == nil)
	asking.midturn = { kind = "midturn", source = "signal", need = "Approve the sign-in on your phone", at = 100.4 }
	simul.place({ asking, plain }, 150)
	check("midturn: a newer request in the same second brings the card back", asking.placed_lane == "needs")
	asking.midturn.at = 140
	asking.state = "waiting_input"
	check("midturn: an agent that does not work has no mid-turn request", not simul.mid_turn(asking))
	asking.state = "working"
	asking.looked = true
	check("midturn: a look earlier in the spell does not see a new request", not simul.seen(asking))
	asking.request_read = 140
	check("midturn: reading the request's card sees it", simul.seen(asking))
	asking.looked, asking.request_read = nil, nil
	local since = { ["1"] = { state = "working", at = 50, seen = 50 } }
	local marked = simul.mark_request(since, 1, "request_dismissed", 140)
	check("mark_request: marks the working spell by the request, not its dismissal",
		marked["1"].request_dismissed == 140 and marked["1"].dismissed == nil and simul.since(marked)["1"].request_dismissed == 140)
	check("mark_request: nothing once the pane does not work", simul.mark_request({ ["1"] = { state = "idle", at = 50, seen = 50 } }, 1, "request_dismissed", 140)["1"].request_dismissed == nil)
	local claims = {}
	local won1, after1 = simul.claim(claims, 1, string.format("asking@%.3f", 140), 140, 200, "w")
	local won2 = simul.claim(after1, 1, string.format("asking@%.3f", 141.5), 141.5, 201, "w")
	check("midturn: two requests 1.5 s apart each win their own sound claim", won1 and won2)
	local before = simul.asking({ asking, plain })
	check("midturn: the poll keeps each request's time", before[1] == 140 and before[2] == nil)
	check("midturn: a request already seen sounds no more", #simul.newly_asking(before, simul.asking({ asking, plain }), { asking, plain }) == 0)
	asking.midturn = { kind = "midturn", source = "signal", need = "Touch the key", at = 160 }
	local due = simul.newly_asking(before, simul.asking({ asking, plain }), { asking, plain })
	check("midturn: a new request sounds once", #due == 1 and due[1].pane == 1)
	asking.focused = true
	check("midturn: not for the pane you look at", #simul.newly_asking(before, simul.asking({ asking }), { asking }) == 0)
end

-- A dismissed card and a turn no poll saw work: the turn's end ends the
-- dismissal, from `agent_finished` or from the turn's time.
do
	local function row(state: string, turn_at: number?)
		return { { pane = 1, state = state, turn_at = turn_at } }
	end
	local t = os.time()
	local idle: simul.Since = { ["1"] = { state = "idle", at = t - 100, seen = t, from = "working", from_at = t - 200 } }
	for _, snooze in { false, true } do
		local set = simul.dismiss(idle, 1, nil, nil, snooze)
		local what = if snooze then "snoozed" else "dismissed"
		local ended = simul.finish(set, 1, "failed", t + 5)["1"]
		check("a turn that ends unseen ends a " .. what .. " spell", ended.dismissed == nil and ended.snoozed == nil and ended.at == t + 5 and ended.from == "working" and ended.result == "failed",
			string.format("at %d dismissed %s result %s", ended.at - t, tostring(ended.dismissed), tostring(ended.result)))
		local missed = simul.track(set, row("idle", t + 50.5), t + 90)["1"]
		check("a turn that ran with no window ends a " .. what .. " spell", missed.dismissed == nil and missed.snoozed == nil and missed.at == t + 50 and missed.from == "working",
			string.format("at %d dismissed %s", missed.at - t, tostring(missed.dismissed)))
	end
	local set = simul.dismiss(idle, 1, true)
	check("a second window's event for the dismissed turn leaves it dismissed", simul.finish(set, 1, "done", t + 1)["1"].dismissed == true)
	check("an exit is no new turn", simul.finish(set, 1, "exited", t + 50)["1"].dismissed == true)
	-- Compaction, a resume (omp's empty aborted message is no turn) and a
	-- handoff's new session leave the turn's time or take it away; a rewind
	-- moves it back.
	for what, turn_at in { same = t - 100, rewind = t - 500, ["just before"] = t + 1 } do
		check("a turn time not after the dismissal (" .. what .. ") keeps it", simul.track(set, row("idle", turn_at), t + 90)["1"].dismissed == true)
	end
	check("no turn time keeps it", simul.track(set, row("idle"), t + 90)["1"].dismissed == true)
end

-- A spell belongs to its omp session and agent program. A session that does
-- not continue it (`forked_from`) begins a plain idle spell.
do
	local function row(session: string?, turn_at: number?, extra: { [string]: any }?)
		local r: any = { pane = 7, state = "idle", program = "omp", omp_session = session, turn_at = turn_at }
		for key, value in extra or {} do
			r[key] = value
		end
		return { r }
	end
	local function working(session: string?)
		return { { pane = 7, state = "working", program = "omp", omp_session = session } }
	end
	local t = os.time()
	local done = simul.track(simul.track({}, working("a"), t - 200), row("a", t - 101), t - 100)
	local snoozed = simul.dismiss(done, 7, nil, nil, true)

	-- omp quits, its pane leaves the list, and a new omp starts there.
	local gone = simul.track(snoozed, {}, t - 50)
	local fresh = simul.track(gone, row("b"), t)["7"]
	check("a new omp in the pane takes no finished turn, age or snooze", fresh.from == nil and fresh.at == t and fresh.dismissed == nil and fresh.snoozed == nil,
		string.format("at %d from %s snoozed %s", fresh.at - t, tostring(fresh.from), tostring(fresh.snoozed)))
	local alerted = simul.track({ ["7"] = fresh }, row("b", nil, { alert = true }), t + 2)["7"]
	check("the old omp's alert does not mark it", alerted.alerted == nil)
	local claude = simul.track(snoozed, { { pane = 7, state = "idle", program = "claude", omp_session = "a" } }, t)["7"]
	check("another agent program takes none of it", claude.from == nil and claude.dismissed == nil, tostring(claude.from))

	-- What is not known ends nothing.
	local unknown = simul.track(snoozed, { { pane = 7, state = "idle" } }, t)["7"]
	local back = simul.track(simul.since({ ["7"] = unknown }), row("a", t - 101), t + 61)["7"]
	check("a session lost for a poll keeps the spell", back.at == t - 100 and back.snoozed == true, tostring(back.at - t))
	for what, forked in { ["a fork"] = { "a" }, ["a later fork"] = { "c", "a" } } do
		local kept = simul.track(snoozed, row("b", t - 101, { forked_from = forked }), t)["7"]
		check(what .. " keeps the spell", kept.at == t - 100 and kept.snoozed == true, tostring(kept.at - t))
		local next_one = simul.track({ ["7"] = kept }, row("d", nil), t + 2)["7"]
		check(what .. " owns it afterwards", next_one.snoozed == nil, tostring(next_one.snoozed))
	end
	local older = simul.track(simul.since({ ["7"] = { state = "idle", at = t - 100, seen = t, from = "working" } }), row("a", t - 101), t)
	check("a spell stored with no session takes the first one seen", older["7"].at == t - 100 and simul.track(older, row("b"), t + 2)["7"].from == nil)
	-- omp without the feed names a new session at its first reply.
	local turned = simul.track(simul.track({}, working("a"), t - 30), row("b", t - 2), t)["7"]
	check("a session named by the turn that just ran keeps its finished spell", turned.from == "working", tostring(turned.from))

	-- omp run again in place, after an exit.
	local exited = simul.track(done, { { pane = 7, state = "exited", program = "omp", omp_session = "a" } }, t - 10)
	local again = simul.track(exited, row("b"), t)["7"]
	check("a new session does not bring back the spell the exit held", again.from == nil, tostring(again.from))

	-- /resume of another session: its own card, and a dismissal stays.
	for _, snooze in { false, true } do
		local what = if snooze then "snoozed" else "dismissed"
		local set = simul.since(simul.dismiss(done, 7, nil, nil, snooze))
		local resumed = simul.track(set, row("b", t + 50), t + 60)
		local kept = simul.track(resumed, row("b", t + 50), t + 62)["7"]
		check("a resume of another session keeps a card " .. what, kept.dismissed == true and kept.from == nil and (kept.snoozed == true) == snooze,
			string.format("dismissed %s from %s", tostring(kept.dismissed), tostring(kept.from)))
		check("a later turn of the resumed session ends it", simul.track(resumed, row("b", t + 100000), t + 100001)["7"].dismissed == nil)
	end
	local moved = simul.move_spell({ ["7"] = snoozed["7"], ["2"] = { state = "idle", at = t, seen = t } }, 7, 2, nil, t) :: simul.Since
	check("a restart in a new pane keeps the spell's session", simul.track(moved, { { pane = 2, state = "idle", program = "omp", omp_session = "b" } }, t + 2)["2"].dismissed == nil
		and simul.track(moved, { { pane = 2, state = "idle", program = "omp", omp_session = "a" } }, t + 2)["2"].dismissed == true)
end

-- A session you resume in the pane takes no turn that the one before it ran.
do
	local function step(spell: simul.Spell?, now: number, row: any): simul.Spell
		row.pane, row.state, row.program = 1, row.state or "idle", "omp"
		return simul.track(if spell ~= nil then simul.since({ ["1"] = spell }) else {}, { row }, now, 9600)["1"]
	end
	local ran = step(step(nil, 800, { state = "working", omp_session = "a" }), 900, { omp_session = "a", turn_at = 899 })
	ran = step(simul.finish({ ["1"] = ran }, 1, "failed", 900)["1"], 960, { omp_session = "a", turn_at = 899 })
	local returned = step(step(ran, 1010, { state = "exited", omp_session = "a" }), 9600, { omp_session = "a", turn_at = 899 })
	for what, spell in { ["a finished turn"] = ran, ["one that came back"] = returned } do
		check(what .. " is the session's own", spell.at == 900 and spell.from == "working" and spell.result == "failed" and spell.replied == 899)
		for _, turn_at in { 700, 850, 901 } do
			local other = step(spell, 9610, { omp_session = "b", turn_at = turn_at })
			other = step(other, 9614, { omp_session = "b", turn_at = turn_at })
			-- 901 is the turn's own end, named late.
			local own = turn_at == 901
			check(`{what} and another session that replied at {turn_at}`,
				(other.from == "working") == own and (other.result == "failed") == own, `{other.from} {other.result}`)
		end
		local newer = step(spell, 9610, { omp_session = "b", turn_at = 950 })
		check(what .. " gives a session with a newer reply that reply only", newer.at == 950 and newer.result == nil)
		check(what .. " stays with a fork", step(spell, 9610, { omp_session = "b", forked_from = { "a" }, turn_at = 850 }).result == "failed")
		local copy = step(spell, 9610, { omp_session = "b", turn_at = 899 })
		check(what .. " stays with a copy that ends in the same reply", copy.result == "failed")
		-- `/new` and a turn that no poll saw work.
		local quick = simul.finish({ ["1"] = spell }, 1, "done", 9605)["1"]
		quick = step(quick, 9606, { omp_session = "a", turn_at = 899 })
		-- The host can name a session before it has read its reply.
		if spell == returned then quick = step(quick, 9608, { omp_session = "b" }) end
		quick = step(quick, 9670, { omp_session = "b", turn_at = 9603.5 })
		check("a new session's own quick turn after " .. what .. " counts", quick.from == "working" and quick.at >= 9603 and quick.session == "b" and quick.before == nil, `{quick.from} {quick.at}`)
		local unseen = step(spell, 9700, { omp_session = "b", turn_at = 9690 })
		check("so does one that ended with no window open after " .. what, unseen.from == "working" and unseen.at == 9690, `{unseen.from} {unseen.at}`)
	end
	-- A short turn, then a resume before the poll has read its reply.
	local short = simul.finish({ ["1"] = returned }, 1, "failed", 9605)["1"]
	for _, turn_at in { 850, 950 } do
		local other = step(step(short, 9606, { omp_session = "b" }), 9609, { omp_session = "b", turn_at = turn_at })
		-- Its reply to the short turn can still be on the way.
		local claimed = step(other, 9612, { omp_session = "b", turn_at = 9604.2 })
		check(`a short turn passes to no session that replied at {turn_at}`, other.from == nil and other.result == nil and other.session == "b", `{other.from}`)
		check(`until its reply after {turn_at} is read`, claimed.at == 9605 and claimed.result == "failed" and claimed.session == "b" and claimed.held == nil)
		check("nor to a third session", step(other, 9612, { omp_session = "c", turn_at = turn_at }).held == nil)
		check("and what you dismiss meanwhile stays dismissed", step(simul.dismiss({ ["1"] = other }, 1)["1"], 9612, { omp_session = "b", turn_at = 9604.2 }).dismissed == true)
		local slow = step(step(other, 9700, { omp_session = "b", turn_at = turn_at }), 9703, { omp_session = "b", turn_at = 9604.2 })
		check("however late", slow.at == 9605 and slow.result == "failed")
	end
	-- The Mac slept between the reply and the event of the turn's end.
	local asleep = simul.finish({ ["1"] = returned }, 1, "failed", 9900)["1"]
	asleep = step(asleep, 9903, { omp_session = "b", turn_at = 9604.2 })
	check("a turn's end recorded late keeps the turn", asleep.from == "working" and asleep.result == "failed" and asleep.session == "b")
	local hidden = simul.dismiss({ ["1"] = step(short, 9606, { omp_session = "b", turn_at = 850 }) }, 1, nil, nil, true)["1"]
	for what, spell in { ["a snoozed card"] = hidden, ["a plain card"] = step(short, 9606, { omp_session = "b", turn_at = 850 }) } do
		local old = step(spell, 9609, { omp_session = "b", cleared_at = 9600 })
		local real = step(old, 9612, { omp_session = "b", turn_at = 9604.2 })
		check("/clear from before a turn hidden on " .. what .. " keeps it", old.held ~= nil and real.at == 9605 and real.result == "failed")
		check("/clear after it ends it on " .. what, step(spell, 9609, { omp_session = "b", cleared_at = 9608 }).held == nil)
	end
	local cleared = step(hidden, 9609, { omp_session = "b", cleared_at = 9608 })
	check("/clear after it ends it and the snooze", cleared.held == nil and cleared.dismissed == nil and cleared.snoozed == nil and cleared.session == "b")
	-- A long exit before its reply is read.
	local away = step(step(short, 9606, { omp_session = "b" }), 9610, { state = "exited" })
	local home = step(away, 20000, { omp_session = "b", turn_at = 9604.2 })
	check("a reply from its time brings a short turn back after a long exit", home.at == 9605 and home.result == "failed" and home.session == "b" and home.before == nil)
	home = step(step(step(away, 20000, {}), 20003, { omp_session = "b" }), 20006, { omp_session = "b", turn_at = 9604.2 })
	check("also when the reply is read later", home.at == 9605 and home.result == "failed" and home.session == "b" and home.before == nil)
	home = step(step(away, 20000, { omp_session = "b", turn_at = 850 }), 20003, { omp_session = "b", turn_at = 9604.2 })
	check("also after an older reply", home.at == 9605 and home.result == "failed" and home.session == "b" and home.before == nil)
	home = step(step(away, 20000, { omp_session = "b", turn_at = 9650 }), 20003, { omp_session = "b", turn_at = 9650 })
	check("a newer reply is a newer turn", home.at == 9650 and home.from == "working" and home.result == nil)
	local lost = step(step(away, 20000, {}), 20003, { omp_session = "c", turn_at = 850 })
	check("and no other session does", lost.from ~= "working"
		and step(away, 20000, { omp_session = "c", turn_at = 850 }).from ~= "working")
	local emptied = step(short, 9608, { omp_session = "a", cleared_at = 9608 })
	check("/clear after it keeps the session", emptied.from == nil and emptied.empty == true and emptied.session == "a")
	local kept = step(step(short, 9606, { omp_session = "a", turn_at = 899 }), 9609, { omp_session = "a", turn_at = 9604.2 })
	check("a short turn is its own session's once its reply is read", kept.at == 9605 and kept.result == "failed" and kept.session == "a" and kept.before == nil)
	check("and then passes to no other", step(kept, 9612, { omp_session = "b", turn_at = 9590 }).result == nil)
	local again = step(short, 9606, { state = "working", omp_session = "a", turn_at = 899 })
	check("the next turn of its session begins after it", again.from == "idle" and again.session == "a" and again.before == nil)
	local forked = step(short, 9606, { omp_session = "c", forked_from = { "a" }, turn_at = 899 })
	check("a fork with an older reply does not end it", forked.result == "failed")
	-- The host still names the session before `/new` when the work ends.
	local late = step(step(nil, 800, { state = "working", omp_session = "a" }), 861, { state = "working", omp_session = "a" })
	late = step(late, 900, { omp_session = "a", turn_at = 820 })
	late = step(late, 904, { omp_session = "b", turn_at = 899 })
	check("the session with the later reply ran the work", late.from == "working" and late.session == "b" and late.replied == 899)
	local put_away = simul.dismiss({ ["1"] = ran }, 1)["1"]
	local ended = simul.finish({ ["1"] = put_away }, 1, "done", (put_away.dismissed_at :: number) + 5)["1"]
	check("a turn after a dismissal passes to no session you resume", ended.dismissed == nil
		and step(ended, ended.at + 1, { omp_session = "b", turn_at = 850 }).from == nil)
	-- An old reply of the session before can start the spell early.
	local early = step(step(nil, 800, { state = "working", omp_session = "a" }), 861, { omp_session = "a", turn_at = 800.5 })
	early = step(early, 864, { omp_session = "b", turn_at = 860.2 })
	check("a reply read after the first idle poll still counts", early.from == "working" and early.session == "b")
end

-- A turn that ended with no window open, or between two polls.
do
	local t = os.time()
	local function row(state: string, turn_at: number?)
		return { { pane = 1, state = state, turn_at = turn_at, omp_session = "a" } }
	end
	local working = simul.track({}, row("working"), t - 10000)
	local ended = simul.track(working, row("idle", t - 9000.5), t)["1"]
	check("it keeps the age of its end", ended.at == t - 9001 and ended.from == "working" and ended.from_at == t - 10000, tostring(ended.at - t))
	check("a turn that just ended starts at the poll", simul.track(working, row("idle", t - 30), t)["1"].at == t)
	check("a turn from before the working spell does not date its end", simul.track(working, row("idle", t - 20000), t)["1"].at == t)
	local idle = simul.mark_read(simul.track(working, row("idle", t - 9000), t - 9000), 1, t - 9000, "idle")
	local newer = simul.track(idle, row("idle", t - 3600), t)["1"]
	check("a newer turn ends a read spell", newer.read == nil and newer.at == t - 3600 and newer.from == "working",
		string.format("read %s at %d", tostring(newer.read), newer.at - t))
end

-- A session can be named after its turn ended, a folder guess is no session of
-- the pane, and only a turn after the last poll dates an idle spell.
do
	local function go(since: simul.Since, now: number, state: string, session: string?, turn_at: number?, extra: { [string]: any }?): simul.Since
		local r: any = { pane = 7, state = state, program = "omp", omp_session = session, turn_at = turn_at }
		for key, value in extra or {} do
			r[key] = value
		end
		return (simul.track(simul.since(since), { r }, now, 0))
	end
	local function needs(since: simul.Since): boolean
		local e = since["7"]
		return simul.needs_you(agent(7, e.state, e.at, { from = e.from, dismissed = e.dismissed, alerted = e.alerted, program = "omp" }))
	end

	-- /new or a fresh omp: the facts of the new session come after the idle poll.
	local s = go({}, 900, "idle", "a", 800)
	s = go(s, 1100, "working", "a", 800)
	local idle = go(s, 1130, "idle", "a", 800)
	check("a turn named after its idle poll stays in needs you", needs(go(go(idle, 1132, "idle"), 1134, "idle", "b", 1129.5)))
	local asked = go(s, 1110, "waiting_input", "a", 800)
	check("so does one named with the idle row after a wait", needs(go(asked, 1130, "idle", "b", 1129.5)))
	check("a new session with no turn still starts plain", not needs(go(idle, 1134, "idle", "b")))

	local remote = go(go({}, 1000, "working", "a", 900), 1100, "idle", "a", 1099)
	local other = go(remote, 1101, "idle", nil, nil, { program = "claude", remote = true })
	check("a remote pane with the same id takes no card", needs(go(other, 1103, "idle", "a", 1099)))

	-- /resume in an omp that ran nothing: another pane's turn is no card here.
	local unused = go({}, 1000, "idle")
	local resumed = go(unused, 1200, "idle", "b", 1100)
	check("a resume in an unused omp makes no finished turn", not needs(resumed) and not needs(go(resumed, 1202, "idle", "b", 1100)))

	-- A folder guess gives no card and takes none.
	local guess = { guessed = true }
	local fresh = go(go({}, 1000, "idle"), 1110, "idle")
	check("a guessed transcript makes no finished turn", not needs(go(fresh, 1120, "idle", "y", 1100.4, guess)))
	local done = go(go({}, 1000, "working", "a", 900), 1100, "idle", "a", 1099)
	local flipped = go(done, 1210, "idle", "y", 1050, guess)
	check("a guess for one poll takes no card", needs(flipped) and needs(go(flipped, 1220, "idle", "a", 1099)))
	local t = os.time()
	local guessed = go(go({}, t - 300, "working", "y", t - 400, guess), t - 200, "idle", "y", t - 201, guess)
	local set = simul.dismiss(guessed, 7)
	check("a later turn of the guessed session ends a dismissal", go(set, t + 100, "idle", "y", t + 50, guess)["7"].dismissed == nil)
	check("another guess does not", go(set, t + 100, "idle", "z", t + 50, guess)["7"].dismissed == true)
	local exact = simul.dismiss(go(go({}, t - 300, "working", "a"), t - 200, "idle", "a", t - 201), 7)
	local moved_on = go(go(exact, t + 10, "idle", "y", t - 500, guess), t + 100, "idle", "y", t + 50, guess)
	check("nor a guess that is not the dismissed session", moved_on["7"].dismissed == true)

	-- A reply in the middle of a run is not the end of it.
	local run = go({}, 1000, "working", "a", 900)
	for at = 1060, 1780, 60 do
		run = go(run, at, "working", "a", if at > 1200 then 1200.2 else 900)
	end
	run = go(run, 1800, "idle", "a", 1200.2)
	check("an earlier reply of the run does not date its end", run["7"].at == 1800, tostring(run["7"].at))
	check("nor does the end's own message begin a second spell", go(run, 1802, "idle", "a", 1799.6)["7"].at == 1800)
end

-- A dismissal or snooze from a card names the spell the card showed, so a late
-- one does nothing to a newer spell or to a request the card did not show.
do
	local since: simul.Since = { ["1"] = { state = "waiting_input", at = 122, seen = 122, from = "working", from_at = 120 } }
	local waiting = agent(1, "waiting_input", 122)
	check("a card of an earlier spell is late", simul.card_late(since, waiting, { since = 110, state = "idle" }))
	check("a card of the same second in another state is late", simul.card_late(since, waiting, { since = 122, state = "idle" }))
	check("a card of this spell is not", not simul.card_late(since, waiting, { since = 122, state = "waiting_input" }))
	local first: simul.Since = { ["1"] = { state = "idle", at = 100, seen = 100 } }
	check("the first spell's card can show an earlier start", not simul.card_late(first, agent(1, "idle", 80), { since = 80, state = "idle" }))
	local parked: simul.Since = { ["1"] = { state = "idle", at = 100, seen = 100, from = "working" } }
	check("a parked card names Tern's state", not simul.card_late(parked, agent(1, "parked", 100, { parked_state = "idle" }), { since = 100, state = "parked" }))
	check("a parked card whose pane is back in a tab is not late", not simul.card_late(parked, agent(1, "idle", 100), { since = 100, state = "parked" }))
	check("nor with no stored spell", not simul.card_late({}, agent(1, "idle", 100), { since = 100, state = "parked" }))
	check("a parked card of an earlier spell stays late", simul.card_late(parked, agent(1, "idle", 100), { since = 90, state = "parked" }))
	local asking = agent(1, "working", 120, { midturn = { kind = "midturn", source = "signal", at = 140 } })
	local working: simul.Since = { ["1"] = { state = "working", at = 120, seen = 120, from = "idle" } }
	check("a request the card did not show makes it late", simul.card_late(working, asking, { since = 120, state = "working" }))
	check("the request it showed does not", not simul.card_late(working, asking, { since = 120, state = "working", request = 140 }))
	check("an unlisted agent has no spell to name", not simul.card_late({}, agent(1, "idle", 5, { unlisted = true }), { since = 1, state = "idle" }))
	check("with no stored spell the window's agent decides", not simul.card_late({}, agent(1, "idle", 5), { since = 5, state = "idle" })
		and simul.card_late({}, agent(1, "idle", 9), { since = 5, state = "idle" }))
end

-- A queued row's text (recall matches omp's newest row by it).
do
	local queued = require("../lib/omp_words").queue_text
	local cases = {
		{ "two spaces of an image token", "look at  @/tmp/a.png  now", "look at @/tmp/a.png now" },
		{ "a tab", "a\tb \t c", "a b c" },
		{ "blank lines", "one\n\ntwo \r\n  three\r", "one ↵ ↵ two ↵ three ↵" },
		{ "wide spaces", "a\u{A0}\u{3000}b – café", "a b – café" },
	}
	for _, case in cases do
		check("queue_text: " .. case[1], queued(case[2]) == case[3], queued(case[2]))
	end
end

T.done()
