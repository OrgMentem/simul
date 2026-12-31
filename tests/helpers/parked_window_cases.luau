--!nonstrict
-- Run by tests/parked_window.test.sh, which loads the production window chunk.
-- window.luau `parked_agents`: the host half stores the omp panes that
-- `tern inspect` lists in no tab (kv `parked`). With the Mac's screen locked,
-- Tern 0.9.40 listed there a pane that the window held in a tab (the user's Mac,
-- 2026-12-01): the card showed "Parked" with a Bring back that could not move
-- it. The window's own pane list decides for the agents it lists.
local T = { store = {} }
local noop = function() end
local polls, reads
T.tern = {
	runtime = { os = "macos" }, plugin = { id = "simul", dir = "/tmp/parked-window" },
	getenv = function() return nil end, now = function() return T.ms or 10000 end,
	kv = { get = function(k) return T.store[k] end, set = function(k, v) T.store[k] = v end },
	json = { null = newproxy(), array = function(t) return t or {} end, encode = function() return "{}" end },
	command = noop, bind = noop, on = noop, route = { link = noop, open = noop }, chrome = { status = noop, widget = noop, refresh = noop },
	timer = function() return { cancel = noop } end, sleep = function() return { next = noop } end,
	process = { run = noop }, log = { warn = noop, info = noop },
	fs = { exists = function() return false end },
}

-- Writes `key` as another window does, with a stamp of its own: lib/kv.luau
-- would put this window's last write back over a bare change.
local writes_of_others = 0
local function other_wrote(key, value)
	writes_of_others += 1
	T.store[key], T.store[key .. "~w"] = value, { w = "other", n = writes_of_others }
end

local function check(name, ok)
	assert(ok, name)
	print("ok parked window: " .. name)
end

local function entry(pane)
	return { cwd = "/work/p", file = "/s/" .. pane .. ".jsonl", working = false, since = 100, title = "AGENT " .. pane }
end

-- A window whose `cx.session:pane` answers from `infos`, or raises.
local function cx_of(infos, raises)
	return { session = { pane = function(_, pane)
		if raises then error("pane read failed") end
		return infos[pane]
	end } }
end

-- Each window half stores its own omp panes (window.luau `report_omp`), so one
-- window's report never drops another's.
local function reports(half)
	local encode = T.tern.json.encode
	T.tern.json.encode = function(t)
		local out = {}
		for k, v in t do table.insert(out, tostring(k) .. "=" .. tostring(v)) end
		table.sort(out)
		return "{" .. table.concat(out, ",") .. "}"
	end
	local function agent(pane)
		return { pane = pane, program = "omp", state = "idle", cwd = "/work/" .. pane, omp_session_file = "/s/" .. pane .. ".jsonl" }
	end
	T.store.omp = { ["3"] = "/work/old" }
	half().report_omp("", { agent(1) })
	half().report_omp("2", { agent(2) })
	local first, second = T.store["omp_v1:main"], T.store["omp_v1:2"]
	check("two windows keep their omp panes side by side", first ~= nil and first["1"] == "/work/1" and second ~= nil and second["2"] == "/work/2")
	check("and their session files", T.store["omp_files_v1:main"]["1"] == "/s/1.jsonl" and T.store["omp_files_v1:2"]["2"] == "/s/2.jsonl")
	check("the older shared map is emptied", next(T.store.omp) == nil)
	T.tern.json.encode = encode
end

-- A hibernated agent's row names no model and no reply: its command line or
-- its omp session file says what it is (window.luau `agent_rows`).
local function hibernated(api)
	T.store["hibernate_v1:main"] = { ["2"] = "asleep" }
	local rows = api.rows({ window_key = function() return "" end, agents = { list = function()
		return {
			{ pane = 1, state = "idle", program = "env SIMUL_SPAWN=ab12 omp" },
			{ pane = 2, state = "idle", program = "o", omp_session_file = "/s/2.jsonl" },
			{ pane = 3, state = "idle", program = "htop" },
			{ pane = 4, state = "idle", program = "zsh" },
			-- omp crashed in this shell: Tern still names its file.
			{ pane = 5, state = "idle", program = "zsh", omp_session_file = "/s/5.jsonl" },
		}
	end } }, { [4] = { pane = 4, program = "zsh", running = { line = "cd /work && env SIMUL_SPAWN=cd34 omp --resume x" } } })
	local panes = {}
	for _, row in rows do table.insert(panes, row.pane) end
	check("spawned and aliased agents stay listed while they sleep", table.concat(panes, " ") == "1 2 4", table.concat(panes, " "))
	T.store["hibernate_v1:main"] = nil
end

-- A window that runs whole polls: `panes` in its tabs, `rows` listed.
local function full_cx(panes, rows, surface)
	return {
		window_key = function() return "" end, toast = noop,
		session = {
			panes = function() local out = {} for _, p in panes do table.insert(out, p) end return out end,
			pane = function(_, id) return panes[id] end,
			sessions = function() return {} end, focused = function() return nil end,
			surface = function(_, pane) return surface and surface(pane) end,
			event = noop, tab_of = function() return nil end,
		},
		sessions = { current = function() return { id = 1 } end },
		hosts = { list = function()
			local ids = {}
			for id in panes do table.insert(ids, id) end
			return { { kind = "local", panes = ids, current = true } }
		end },
		agents = { list = function() return rows end },
		layout = {},
	}
end

-- Advance only the event timers, never a periodic beat. Every row read
-- takes long enough to yield, including the read in the requested poll.
local function continuations(half)
	local on, timer = T.tern.on, T.tern.timer
	local events, pending = {}, {}
	T.tern.on = function(name, fn) events[name] = fn end
	local api = half()
	T.tern.on = on
	T.store, T.ms = {}, (T.ms or 10000) + 3000
	T.tern.timer = function(ms, fn)
		table.insert(pending, { at = T.ms + ms, fn = fn })
		return { cancel = noop }
	end
	local state, looks = "idle", 0
	local cx = full_cx({ [21] = { pane = 21, tab = 1, kind = "agent" } }, {})
	local clock = 0
	api.Cross.slice.clock = function() return clock end
	cx.agents.list = function()
		looks += 1
		clock += api.Cross.Slice.MS
		return { { pane = 21, program = "codex", state = state } }
	end
	local function drain()
		for _ = 1, 10 do
			local next_timer = pending[1]
			if next_timer == nil or next_timer.at > T.ms then return end
			table.remove(pending, 1).fn(cx)
		end
		error("the poll kept scheduling itself")
	end
	api.safe_poll(cx)
	assert(api.Cross.Slice.waiting(api.Cross.slice))
	state = "waiting_input"
	events.agent_state({ pane = 21, new = state }, cx)
	events.agent_state({ pane = 21, new = state }, cx)
	drain()
	check("a wait between slices gets one fresh poll before a periodic beat",
		looks == 2 and api.agents()[1].state == state and not api.Cross.Slice.waiting(api.Cross.slice))

	state = "idle"
	api.safe_poll(cx)
	events.title({}, cx)
	state = "working"
	api.safe_poll(cx) -- a driver finishes the old poll ahead of its timer
	drain()
	check("the old continuation does not rush a paced refresh", looks == 3 and api.agents()[1].state == "idle")
	T.ms = assert(pending[1], "no paced refresh").at
	drain()
	check("the paced refresh still sees the new state", looks == 4 and api.agents()[1].state == state)
	T.tern.timer, T.store = timer, {}
end

-- One host list for the rows and their folder checks, never a cached
-- answer from another build. Pane 23 just opened on the current host.
local function host_snapshot(api)
	local rows, panes = {}, {}
	for pane = 21, 23 do
		panes[pane] = { pane = pane, tab = 1, kind = "agent" }
		table.insert(rows, { pane = pane, program = "codex", state = "idle", cwd = "/work/" .. pane })
	end
	local cx = full_cx(panes, rows)
	local calls, here = 0, false
	cx.hosts.list = function()
		calls += 1
		return { { kind = "local", panes = { 21 }, current = here },
			{ kind = "remote", name = "server", panes = { 22 }, current = not here } }
	end
	local published, missing = api.Cross.publish, {}
	api.Cross.publish = function(list)
		for _, row in list.agents do missing[row.pane] = row.cwd_gone == true end
	end
	api.poll(cx)
	check("one host list keeps remote folders out of local checks",
		calls == 1 and missing[21] and missing[22] == false and missing[23] == false)
	here = true
	api.publish(cx)
	check("a separate build uses its own current host for a new pane",
		calls == 2 and missing[21] and missing[22] == false and missing[23])
	cx.hosts.list = function() calls += 1; error("host list unavailable") end
	api.poll(cx)
	check("one failed host read keeps the local fallback for the whole poll",
		calls == 3 and missing[21] and missing[22] and missing[23])
	api.Cross.publish, T.store = published, {}
end

-- The host sees a detached pane while its owner still has it in a tab.
-- Another window shows a parked copy and the owner's note side by side.
local function overlapping_windows(half)
	local C = require("../../lib/contracts")
	local cached = entry(31)
	cached.needs = true
	T.store = { parked = { panes = { ["31"] = cached } } }
	other_wrote("since", {})
	other_wrote("background_done", {})
	local owner, viewer = half(), half()
	local here = full_cx({
		[31] = { pane = 31, kind = "agent", tab = 1 },
		[32] = { pane = 32, kind = "agent", tab = 2 },
	}, {
		{ pane = 31, program = "omp", state = "waiting_input" },
		{ pane = 32, program = "omp", state = "waiting_input" },
	})
	here.window_key = function() return "2" end
	local there, shown = full_cx({}, {}), nil
	viewer.Cross.publish = function(list) shown = list end
	local function poll()
		T.ms = (T.ms or 10000) + 6000
		owner.poll(here)
		viewer.poll(there)
		return T.store[C.win_key("2")], shown.facts.others[1]
	end
	local summary, note = poll()
	check("both live tabs count for their owner", summary.needs == 2 and not owner.agents()[1].parked)
	check("the other window counts one parked card here and only the distinct tab in the note",
		shown.facts.counts.needs == 1 and shown.agents[1].pane == 31 and note.needs == 1)
	T.store.parked.panes = {}
	summary, note = poll()
	check("without overlap both tabs count in the note and need no per-pane summary",
		shown.facts.counts.needs == 0 and note.needs == 2 and summary.focus_agents == nil)
	T.store = {}
end

-- Snoozes and dismissals of a parked pane Tern does not list, across polls.
function polls(api)
	local Background = require("../../lib/background")
	local t = os.time()
	local needs = { cwd = "/work/p", file = "/s/10.jsonl", working = false, needs = true, since = t - 30, seen = t - 60, title = "PARKED TEN" }
	T.store = { parked = { panes = { ["10"] = needs } } }
	local cx = full_cx({}, {})
	local function card()
		for _, agent in api.agents() do
			if agent.pane == 10 then return agent end
		end
		error("no card for pane 10")
	end
	local function poll()
		T.ms = (T.ms or 10000) + 3000
		api.poll(cx)
		return card()
	end

	poll()
	api.dismiss(cx, 10, "snooze", "5")
	local snoozed = poll()
	check("a snooze of an unlisted card stays a snooze at the next poll, with its alert",
		snoozed.dismissed == true and snoozed.snoozed == true and snoozed.snooze_alert == "5" and type(snoozed.snoozed_at) == "number")
	api.dismiss(cx, 10, "alert", "10")
	check("its new wake time stays", poll().snooze_alert == "10")
	-- The host half reads the numbers only: a snooze must not move `seen`.
	check("a snooze leaves no done mark for the host half", Background.done_at(T.store.background_done, 10, nil) == nil)
	needs.since = os.time() + 10
	local turned = poll()
	check("a turn that ends after the snooze ends it", turned.dismissed == nil and turned.snoozed == nil and turned.placed_lane == "needs")
	needs.since = t - 30
	check("without that turn the snooze holds", poll().snoozed == true)
	api.dismiss(cx, 10, "wake")
	local woken = poll()
	check("a woken card needs you again", woken.dismissed == nil and woken.snoozed == nil and woken.placed_lane == "needs")

	-- Another window lists the pane, so `since` holds its spell, not dismissed.
	-- One poll in one piece, one that waits at a safe point.
	local function sliced()
		T.ms += 3000
		local state, step = api.Cross.slice, 0
		local clock = state.clock
		state.clock = function() step += 20; return step end
		local waits = 0
		while api.Cross.Slice.step(state, cx, api.poll) == "waiting" do waits += 1 end
		state.clock = clock
		assert(waits > 0, "the poll did not wait")
		return card()
	end
	T.store.background_done = { ["10"] = os.time() }
	T.store.since = { ["10"] = { state = "idle", at = t - 30, seen = t, from = "working" } }
	check("a dismissed unlisted card stays dismissed", poll().dismissed == true)
	T.store.since = { ["10"] = { state = "idle", at = t - 30, seen = t, from = "working" } }
	check("also at a poll that waits at a safe point", sliced().dismissed == true)
	-- The host published a new quiet time before applying the done mark.
	other_wrote("background_done", { ["10"] = t - 20 })
	needs.since = t - 18
	check("a dismissal still covers the same quiet spell", poll().dismissed == true)
	needs.since = t - 17
	local later = poll()
	check("a later quiet turn needs you even before the host applies the dismissal",
		later.dismissed == nil and later.placed_lane == "needs")
	needs.since = t - 30
	-- That window's snooze counts here, at every poll.
	T.store.background_done = nil
	T.store.since = { ["10"] = { state = "idle", at = t - 30, seen = os.time(), from = "working", dismissed = true, dismissed_at = os.time(), snoozed = true } }
	check("another window's snooze of the pane shows at a poll that does not wait", poll().snoozed == true)
	-- A later dismissal here is the newer word.
	T.store.since["10"].dismissed_at, T.store.since["10"].seen = os.time() - 20, os.time()
	T.store.background_done = { ["10"] = os.time() }
	local newer = poll()
	check("a newer dismissal here outlasts that window's older snooze", newer.dismissed == true and newer.snoozed == nil)
	-- A turn that ended after that window's dismissal is newer than it.
	T.store.background_done = nil
	T.store.since = { ["10"] = { state = "idle", at = t - 120, seen = os.time(), dismissed = true, dismissed_at = t - 60 } }
	needs.since, needs.seen = t - 5, t - 50
	local ended = poll()
	check("an older dismissal in since does not hide a turn that ended after it", ended.dismissed == nil and ended.placed_lane == "needs")
	T.store = {}
end

-- `/clear` or `/new` from outside while Tern's alert of the old turn stands.
local function emptied(api)
	local t = os.time()
	local row = { pane = 1, program = "omp", state = "idle", alert = true }
	T.store = { since = { ["1"] = { state = "idle", at = t - 30, seen = t, from = "working", session = "a" } } }
	local cx = full_cx({ [1] = { pane = 1, tab = 1, kind = "agent" } }, { row })
	-- What the host read in the feed: `cleared`, an empty conversation; else a
	-- turn whose last message was written at `turn_at`.
	local function poll(session, cleared, turn_at)
		T.turns = { panes = { ["1"] = { at = t + 5, omp_session = session, cleared = cleared, turn_at = turn_at,
			turn = if turn_at then "r" else nil, feed = { pane = 1, session_id = session, state = "idle", updated_at = t, turn = {} } } } }
		T.ms = (T.ms or 10000) + 3000
		api.poll(cx)
		for _, agent in api.agents() do
			if agent.pane == 1 then return agent end
		end
		error("no card for pane 1")
	end
	check("the alert's finished turn needs you", poll("a", nil, t - 31).placed_lane == "needs")
	local cleared = poll("a", "")
	check("after /clear the old turn's alert keeps no card", cleared.placed_lane == "idle" and cleared.alert == false, cleared.placed_lane)
	local new = poll("b", "")
	check("nor after /new", new.placed_lane == "idle" and new.alert == false, new.placed_lane)
	-- A turn no poll saw work, too soon to date a new spell: its alert is all.
	local short = poll("b", nil, T.store.since["1"].at)
	check("a short turn after it needs you by its alert", short.placed_lane == "needs" and short.alert == true, short.placed_lane)
	T.turns, T.store = nil, {}
end

-- A parked pane's dismissal, snooze and read stay when Tern lists it again.
local function relisted(api)
	local t = os.time()
	local parked = { cwd = "/work/p", file = "/s/10.jsonl", working = false, needs = true, since = t - 30, seen = t - 60, title = "PARKED TEN" }
	local row = { pane = 10, program = "omp", state = "idle" }
	local hidden, shown = full_cx({}, {}), full_cx({ [10] = { pane = 10, tab = 1, kind = "agent" } }, { row })
	local function poll(cx)
		T.ms = (T.ms or 10000) + 3000
		api.poll(cx)
		for _, agent in api.agents() do
			if agent.pane == 10 then return agent end
		end
		error("no card for pane 10")
	end
	-- Listed at work, then parked, where its turn ends and you act on its card.
	local function park(mode, turn_at)
		T.store = { parked = { panes = { ["10"] = parked } } }
		other_wrote("since", { ["10"] = { state = "working", at = t - 90, seen = t - 60 } })
		other_wrote("background_done", {})
		T.turns = nil
		poll(hidden)
		if mode == "read" then
			assert(api.ctx(hidden, 1).mark_read(hidden, 10, parked.since, "parked"))
		else
			api.dismiss(hidden, 10, mode, if mode == "snooze" then "5" else nil)
		end
		if turn_at then T.turns = { panes = { ["10"] = { at = os.time(), turn_at = turn_at, turn = "r" } } } end
		return poll(shown)
	end

	local done = park(nil, t - 30)
	check("a dismissal stays when Tern lists the pane again", done.dismissed == true and done.placed_lane ~= "needs")
	check("it moves to since, so no mark is left to apply again", T.store.since["10"].dismissed == true and T.store.background_done["10"] == nil)
	local wrote, set = 0, T.tern.kv.set
	T.tern.kv.set = function(k, v) if k == "background_done" or k == "since" then wrote += 1 end set(k, v) end
	check("and stays at the next poll, with no write", poll(shown).dismissed == true and wrote == 0, wrote)
	T.tern.kv.set = set
	api.dismiss(shown, 10, "wake")
	check("a Return made then holds", poll(shown).dismissed == nil)
	check("also once Tern lists it no longer", poll(hidden).dismissed == nil)

	local snoozed = park("snooze", t - 30)
	check("a snooze stays, with its wake time", snoozed.snoozed == true and snoozed.snooze_alert == "5" and type(snoozed.snoozed_at) == "number")
	check("and on the card once the pane is unlisted again", poll(hidden).snoozed == true)

	local read = park("read", t - 30)
	check("a read stays", read.read == true and read.dismissed == nil)

	local early = park("read", nil)
	check("a read transfers before the transcript arrives", early.read == true)
	local facts = { at = t, turn_at = t - 5, turn = "r", guessed = true }
	T.turns = { panes = { ["10"] = facts } }
	check("a folder guess cannot undo the parked read", poll(shown).read == true)
	facts.guessed, facts.turn_at = nil, parked.since + 2
	check("a small quiet-time difference still names the same turn", poll(shown).read == true)
	facts.turn_at = t - 5
	local saved = T.store.background_done
	other_wrote("background_done", {})
	local later = poll(shown)
	check("a newer exact turn before relisting clears only the transferred read",
		later.read == nil and later.since == early.since and later.placed_lane == "needs")
	T.turns = nil
	other_wrote("background_done", saved)
	check("a window still showing the old parked row cannot revive a rejected read", poll(hidden).read == nil)
	check("a missing transcript cannot bring back the old read", poll(shown).read == nil)
	assert(api.ctx(shown, 1).mark_read(shown, 10, later.since, "idle"))
	T.turns = { panes = { ["10"] = facts } }
	check("reading the listed card survives those same facts", poll(shown).read == true)

	-- Tern first lists this pane after the read, then reuses its id.
	parked.file = "/s/t_alpha.jsonl"
	other_wrote("since", {})
	other_wrote("background_done", {})
	T.turns = nil
	local unlisted = poll(hidden)
	assert(api.ctx(hidden, 1).mark_read(hidden, 10, unlisted.since, "parked"))
	row.omp_session_file = parked.file
	T.turns = { panes = { ["10"] = { at = t, turn_at = parked.since, turn = "r" } } }
	check("an exact file and turn restore a read made before the first listing", poll(shown).read == true)
	parked.file = "/s/t_beta.jsonl"
	check("the next session in that parked pane is unread", poll(hidden).read == nil)
	row.omp_session_file, parked.file = nil, "/s/10.jsonl"

	local newer = park(nil, os.time() + 10)
	check("a turn that ended after the dismissal needs you", newer.dismissed == nil and newer.placed_lane == "needs")
	T.turns = nil
	local still = poll(shown)
	check("a missing transcript cannot revive the earlier dismissal", still.dismissed == nil and still.placed_lane == "needs")

	-- A dismissal from before the work a window saw is not of this turn.
	T.store = {}
	other_wrote("since", { ["10"] = { state = "working", at = t - 90, seen = t } })
	other_wrote("background_done", { ["10"] = t - 100 })
	check("a mark older than the turn's work does not hide it", poll(shown).dismissed == nil)

	-- Its only cards are parked ones: this window still writes the queue.
	T.store = { parked = { panes = { ["10"] = parked } } }
	other_wrote("since", {})
	other_wrote("background_done", {})
	poll(hidden)
	check("a window with parked cards only takes the export lease", T.store.export_lease ~= nil)
	T.turns, T.store = nil, {}
end

-- Surface reads within the poll's budget, and the meter of a hibernated agent.
function reads(api)
	local n = 20
	local panes, list = {}, {}
	for i = 1, n do
		panes[i] = { pane = i, tab = 1, kind = "agent" }
	end
	local function agent(pane, sleep)
		return { pane = pane, program = "omp", state = "idle", model = "m", sleep = sleep }
	end
	-- Each read takes a millisecond, so one poll's budget reaches 8 panes.
	local read = {}
	local cx = full_cx(panes, {}, function(pane)
		read[pane] = true
		T.ms += 1
		return { dock = { p = {}, c = {
			{ p = { role = "omp.composer.line" }, c = { { k = "editor", id = "ed", p = { text = "" } } } },
			{ p = { role = "omp.composer.context", value = 0.42 }, c = {} },
		} } }
	end)
	for _ = 1, 3 do
		T.ms += 3000
		list = {}
		for i = 1, n do table.insert(list, agent(i)) end
		api.contexts(cx, list, nil)
	end
	local without = 0
	for _, row in list do
		if row.context == nil then without += 1 end
	end
	check("every pane gets a surface read within three polls", without == 0)
	-- An Edit & resend waits for its prompt in pane 1's composer: the pane is
	-- read at every poll, however lately it was read.
	local Rewound = require("../../lib/rewound")
	Rewound.arm(1, nil, os.time())
	local every = true
	for _ = 1, 4 do
		T.ms += 3000
		read = {}
		list = {}
		for i = 1, n do table.insert(list, agent(i)) end
		api.contexts(cx, list, nil)
		every = every and read[1] == true
	end
	check("a pane that waits for its rewound prompt is read at every poll", every)
	Rewound.forget(1)
	-- An older extension's feed does not poll usage: omp's own meter, read some
	-- rounds ago, still beats it.
	local turns = { panes = { ["2"] = { feed = { updated_at = os.time(), context = { percent = 72, window = 200000 } } } } }
	local steady = true
	for _ = 1, 6 do
		T.ms += 3000
		list = {}
		for i = 1, n do table.insert(list, agent(i)) end
		api.contexts(cx, list, turns)
		steady = steady and list[2].context ~= nil and list[2].context.value == 0.42
	end
	check("an old feed writer does not make the meter change between two values", steady)
	T.ms += 3000
	local asleep = agent(1, "asleep")
	api.contexts(cx, { asleep }, nil)
	check("a hibernated agent keeps its context meter", asleep.context ~= nil and asleep.context.value == 0.42)
end

function T.run(api, half)
	reports(half)
	hibernated(api)
	-- A pane whose omp quit for another agent keeps the host's stored launch
	-- until its next look: only an omp card (or one that names no program) takes it.
	local launch = { pid = 111, argv = { "omp" }, cwd = "/work/p", version = "19.8.0" }
	T.versions = { v = 1, latest = "19.9.0", panes = { ["1"] = launch, ["2"] = launch, ["3"] = launch, ["4"] = launch, ["5"] = launch, ["6"] = launch } }
	local cards = { { pane = 1, state = "idle", program = "claude" }, { pane = 2, state = "idle", program = "codex" },
		{ pane = 3, state = "idle", program = "omp" }, { pane = 4, state = "idle" },
		-- An omp that `fg` or a wrapper started: the command line names neither.
		{ pane = 5, state = "idle", program = "fg" }, { pane = 6, state = "idle", program = "sandbox" } }
	api.versions(cards)
	check("a claude or codex card takes no omp launch", cards[1].launch == nil and cards[2].launch == nil)
	check("an omp card and one with no program take it", cards[3].launch ~= nil and cards[4].launch ~= nil)
	check("an omp behind another command keeps its launch", cards[5].launch ~= nil and cards[6].launch ~= nil)
	T.versions = nil
	do
		local Model = require("../../lib/model")
		local fresh = require("../../lib/mount_fs").FRESH_MS
		local exists, read, ms = T.tern.fs.exists, T.tern.fs.read, T.ms
		local present, looks = false, 0
		T.tern.fs.exists = function(path)
			if path == "/work/app/src/." then
				looks += 1
				return present
			end
			return path == "/wt/topic/.git" or path == "/work/app/."
		end
		T.tern.fs.read = function(path)
			if path == "/wt/topic/.git" then return "gitdir: /work/app/.git/worktrees/topic\n" end
		end
		local pane = entry(11)
		pane.cwd = "/wt/topic/src"
		T.store.parked = { panes = { ["11"] = pane } }
		local function folder()
			local agents = api.parked(cx_of({}), {})
			return Model.projects({ agents = agents }, 100)[1].cwd
		end
		check("the worktree card starts at the nearest main folder", folder() == "/work/app")
		present = true
		local before = looks
		T.ms = T.tern.now() + fresh - 1
		check("polls reuse the fallback without another look", folder() == "/work/app" and looks == before)
		T.ms += 1
		check("the same agent's card follows the new main folder", folder() == "/work/app/src")
		before = looks
		T.ms += fresh
		check("the exact main folder needs no refresh", folder() == "/work/app/src" and looks == before)
		T.tern.fs.exists, T.tern.fs.read, T.ms = exists, read, ms
	end
	T.store.parked = { panes = { ["7"] = entry(7), ["8"] = entry(8), ["9"] = entry(9), ["10"] = entry(10) } }
	-- 7 to 9 are agents this window lists; 10 is not.
	local rows = { { pane = 7 }, { pane = 8 }, { pane = 9 } }
	local infos = {
		[7] = { pane = 7, title = "AGENT 7", tab = 3, parked = false },
		[8] = { pane = 8, title = "AGENT 8", parked = true },
		[10] = { pane = 10, title = "AGENT 10", tab = 4, parked = false },
	}
	local out, ids = api.parked(cx_of(infos), rows)
	check("a listed pane this window holds in a tab is not parked, whatever inspect says", ids[7] == nil)
	check("a pane this window parked stays parked", ids[8] == true)
	check("a listed pane the window cannot place stays parked", ids[9] == true)
	check("a stored pane the window does not list keeps its parked row", ids[10] == true and #out == 1 and out[1].pane == 10 and out[1].state == "parked")
	-- A done mark after the host half's `seen` dismisses the card at the
	-- mark's time, so a dismissal inside the alert time stays dismissed
	-- (lib/snooze.luau `dismissed_before_wake`) instead of returning each poll.
	T.store.parked.panes["10"].seen = 120
	other_wrote("background_done", { ["10"] = 150 })
	local marked = api.parked(cx_of(infos), rows)
	check("a done mark dismisses an unlisted pane at the mark's time", marked[1].dismissed == true and marked[1].dismissed_at == 150)
	other_wrote("background_done", { ["10"] = 110 })
	local spent = api.parked(cx_of(infos), rows)
	check("a mark from before seen leaves it undismissed", spent[1].dismissed == nil and spent[1].dismissed_at == nil)
	T.store.background_done = nil
	-- A Return (`snooze_return` at `back`) takes an unlisted card's mark back,
	-- or the next poll reads it done again and the roster wakes it again.
	-- One judged on an earlier dismissal leaves a newer mark alone. The
	-- window's export after the wake needs a real window: only the stored
	-- marks are checked.
	local t = os.time()
	local card = { pane = 10, state = "parked", parked = true, unlisted = true, dismissed = true, dismissed_at = t - 20, since = 100 }
	api.set_agents({ card })
	other_wrote("background_done", { ["10"] = t - 20, ["11"] = t - 30 })
	-- A window that lists the pane snoozed it in `since`; polls here copy that.
	other_wrote("since", { ["10"] = { state = "idle", at = 100, dismissed = true, dismissed_at = t - 20, snoozed = true } })
	pcall(api.dismiss, cx_of(infos), 10, "wake", nil, nil, t - 20)
	check("a Return takes the unlisted card's mark back and keeps the others", T.store.background_done["10"] == nil and T.store.background_done["11"] == t - 30)
	check("a Return also wakes the pane's since entry", T.store.since["10"] ~= nil and T.store.since["10"].dismissed == nil and T.store.since["10"].snoozed == nil)
	T.store.since = nil
	card.dismissed, card.dismissed_at = true, t - 20
	other_wrote("background_done", { ["10"] = t - 5 })
	pcall(api.dismiss, cx_of(infos), 10, "wake", nil, nil, t - 20)
	check("a Return judged on an earlier dismissal keeps a newer mark", T.store.background_done["10"] == t - 5 and card.dismissed == true)
	-- A snooze from `since` (another window lists the pane) is judged on
	-- `since`: a newer mark does not hold its wake up, and stays.
	other_wrote("since", { ["10"] = { state = "idle", at = 100, dismissed = true, dismissed_at = t - 20, snoozed = true } })
	pcall(api.dismiss, cx_of(infos), 10, "wake", nil, nil, t - 20)
	check("a wake of a since snooze runs past a newer mark and keeps it", T.store.since["10"].dismissed == nil and T.store.background_done["10"] == t - 5)
	T.store.since, T.store.background_done = nil, nil
	-- A wake sent for one turn's dismissal arrives after another window
	-- stored the next turn: that turn can still be dismissed automatically.
	local simul, Kv = require("../../lib/simul"), require("../../lib/kv")
	local function late_wake()
		api.set_agents({ { pane = 10, state = "idle", dismissed = true, dismissed_at = t - 20, since = 100 } })
		pcall(api.dismiss, cx_of(infos), 10, "wake", nil, nil, t - 20)
		return simul.since(T.store.since)
	end
	other_wrote("since", { ["10"] = { state = "idle", at = t - 5, seen = t, from = "working", from_at = t - 10 } })
	local next_turn = late_wake()
	check("a late wake leaves the next turn open to automatic dismissal",
		next_turn["10"].woke == nil and simul.dismiss(next_turn, 10, true)["10"].dismissed == true)
	-- This window dismissed the next turn, and another process put the old
	-- file back: the wake is judged on the dismissal that write restores.
	other_wrote("since", { ["10"] = { state = "idle", at = 100, seen = t, dismissed = true, dismissed_at = t - 20 } })
	local old, stamp = T.store.since, T.store[Kv.stamp_key("since")]
	assert(Kv.change(T.tern, "since", function()
		return { ["10"] = { state = "idle", at = t - 10, seen = t, from = "working", from_at = t - 15, dismissed = true, dismissed_at = t - 5, auto = true } }
	end))
	T.store.since, T.store[Kv.stamp_key("since")] = old, stamp
	local restored = late_wake()["10"]
	check("a late wake keeps a newer dismissal whose write was lost",
		restored.at == t - 10 and restored.dismissed == true and restored.dismissed_at == t - 5 and restored.woke == nil)
	api.set_agents({ card })
	other_wrote("since", nil)
	-- A read of an unlisted card: Tern has no `since` spell for it, so it is
	-- kept beside the snooze and holds until a later turn ends.
	local stored_entry = T.store.parked.panes["10"]
	T.store.parked.panes["10"] = { cwd = "/work/p", file = "/s/10.jsonl", working = false, since = 100, needs = true, title = "AGENT 10" }
	local window = full_cx({}, {})
	local unread = api.parked(cx_of(infos), rows)[1]
	api.set_agents({ unread })
	check("a read of an unlisted card is taken", api.ctx(window, 1).mark_read(window, 10, unread.since, "parked") == true)
	check("and shows at the next poll", api.parked(cx_of(infos), rows)[1].read == true)
	T.store.parked.panes["10"].since = 200
	check("a later turn's end is unread", api.parked(cx_of(infos), rows)[1].read == nil)
	T.store.parked.panes["10"].since, T.store.parked.panes["10"].working = 100, true
	check("so is a pane that works again", api.parked(cx_of(infos), rows)[1].read == nil)
	T.store.parked.panes["10"], T.store.background_done = stored_entry, nil
	api.set_agents({ card })

	-- A Return with a failed read of `since` writes nothing and says why.
	local get = T.tern.kv.get
	card.dismissed, card.dismissed_at = true, t - 20
	other_wrote("background_done", { ["10"] = t - 20 })
	other_wrote("since", { ["10"] = { state = "idle", at = 100, dismissed = true, dismissed_at = t - 20, snoozed = true }, ["11"] = { state = "idle", at = 1 } })
	local stored = T.store.since
	T.tern.kv.get = function(k) if k == "since" then error("Too many open files") end return get(k) end
	local ok, why = pcall(api.dismiss, cx_of(infos), 10, "wake", nil, nil, nil)
	T.tern.kv.get = get
	check("a Return with a failed read keeps the stored times and raises", not ok and T.store.since == stored and string.find(tostring(why), "since") ~= nil)
	T.store.since, T.store.background_done = nil, nil
	-- A failed read of the remembered places is not an empty memory.
	local key = require("../../lib/contracts").places_key("main")
	T.store[key] = { kept = true }
	local held, sets = T.store[key], T.tern.kv.set
	local wrote = false
	T.tern.kv.get = function(k) if k == key then error("Too many open files") end return get(k) end
	T.tern.kv.set = function(k, v) if k == key then wrote = true end sets(k, v) end
	api.places({ window_key = function() return "main" end }, { { id = 1, cwds = { "/work/p" }, name = "p", host = "local" } })
	T.tern.kv.get, T.tern.kv.set = get, sets
	check("a failed read of the remembered places writes nothing", not wrote and T.store[key] == held)
	T.store[key] = nil
	local _, unread = api.parked(cx_of(infos, true), rows)
	check("when the window cannot read its panes, the stored list stands", unread[7] == true and unread[8] == true)

	polls(api)
	emptied(api)
	relisted(api)
	overlapping_windows(half)
	continuations(half)
	host_snapshot(api)
	reads(api)

	-- `wake` for an act on an agent that may sleep, before the host half found
	-- Tern's CLI: only an omp that still runs is awake.
	local function wake(running, sleep)
		T.tern.fs.read = function(path)
			assert(path == "/feeds/s1.json")
			return "feed"
		end
		T.tern.getenv = function(name) return if name == "SIMUL_FEED_DIR" then "/feeds" else nil end
		T.tern.json.decode = function(text) return if text == "feed" then { pid = 42, pane = 7 } else nil end
		T.tern.process.run = function(argv, _, done)
			assert(argv[1] == "/bin/ps")
			done({ status = if running then 0 else 1, stdout = "" })
		end
		api.set_agents({ { pane = 7, state = "idle", omp_session = "s1", sleep = sleep } })
		local state, status, why = {}, nil, nil
		for at = 10000, 10014 do
			if state.ran ~= nil then state.ran -= 1 end
			status, why = api.wake({ window_key = function() return "main" end }, 7, state, at)
			if status ~= nil then break end
		end
		return status, why
	end
	-- A closed window's row: the close script's `idle` argument and its answers.
	T.store.cli = { path = "/bin/tern" }
	local ran, done, toast
	local ended = {}
	T.tern.process.run = function(argv, options, callback)
		ran, done = { argv = argv, timeout = options.timeout_ms }, callback
	end
	local cx = { toast = function(_, _, title, body) toast = title .. " | " .. body end }
	local function close(idle)
		T.store.background_request, T.store["background_request~w"], toast = nil, nil, nil
		ended = {}
		local review = if idle then nil else { pid = 42, turn = 95 }
		assert(api.close_background(cx, 9, "2", "/s/9.jsonl", idle, review, function(ok, why) table.insert(ended, { ok = ok, why = why }) end))
	end
	local function look(at)
		return { at = at, panes = { ["9"] = { window = "2", file = "/s/9.jsonl", cwd = "/work/p", working = false, needs = true } } }
	end
	local stored = os.time() - 1
	close(false)
	check("even a confirmed close checks the file and working state", ran.argv[#ran.argv] == "working" and table.find(ran.argv, "/s/9.jsonl") and ran.timeout == 20000)
	check("a close that only started says nothing to the roster", #ended == 0)
	done({ status = 1, stdout = "", stderr = "boom" }, cx)
	check("its failure is the close's end, with why", #ended == 1 and ended[1].ok == false and ended[1].why == "boom")
	check("a failed close says why and marks nothing", toast == "Simul could not close it in window 2 | boom" and api.read_background("", os.time(), look(stored))[1].working == false)
	close(true)
	check("a conditional close asks for the look and has more time", ran.argv[#ran.argv] == "idle" and ran.timeout == 20000)
	done({ status = -1, stdout = "", stderr = "", timed_out = true }, cx)
	check("a timeout names Tern and asks for a new look", toast == "Simul could not close it in window 2 | Tern took longer than 20 s" and T.store.background_request ~= nil)
	close(true)
	done({ status = 5, stdout = "", stderr = "it started working" }, cx)
	check("a refusal says that Simul kept it", toast == "Simul did not close it in window 2 | it started working" and T.store.background_request ~= nil)
	local row = api.read_background("", os.time(), look(stored))[1]
	check("a poll of the look from before the refusal keeps the row working", row.working == true and row.needs == false)
	row = api.read_background("", os.time(), look(os.time() + 1))[1]
	check("a newer look decides again", row.working == false)
	-- A row the host kept while its window gives no answer (`stale`): a refusal
	-- says that Simul could not check it, not that it works, and no look can
	-- correct the row, however new the value it is stored in.
	local silent = look(os.time() + 1)
	silent.panes["9"].stale = stored
	api.set_background(api.read_background("", os.time(), silent))
	close(true)
	done({ status = 5, stdout = "", stderr = "Simul cannot check whether it is still idle" }, cx)
	row = api.background()[1]
	check("a refused close does not show a silent window's row as working", row.working == false and row.needs == true, tostring(row.working))
	row = api.read_background("", os.time(), silent)[1]
	check("nor does the next poll of the same look", row.working == false and row.needs == true and row.stale == stored, tostring(row.working))
	close(true)
	done({ status = 5, stdout = "", stderr = "it started working" }, cx)
	row = api.read_background("", os.time(), silent)[1]
	check("a silent window's row that the script saw working does show it", row.working == true and row.needs == false, tostring(row.working))
	check("no refusal or timeout counts as a close", T.store.background_closed_v1 == nil)
	T.store.background_closed_v1 = { ["8"] = 1 }
	close(true)
	done({ status = 0, stdout = "", stderr = "" }, cx)
	check("a close that ran is told to the rosters", type(T.store.background_closed_v1["9"]) == "number")
	check("and an old mark goes", T.store.background_closed_v1["8"] == nil)
	check("a close that ended well ends it done", #ended == 1 and ended[1].ok == true)

	-- Layout recovery fails. The first inspect still sees the detached pane
	-- idle, but the script sees a new turn (tests/restart.test.sh).
	do
		local lost = full_cx({}, {})
		local exists, decode = T.tern.fs.exists, T.tern.json.decode
		local file = "/s/17.jsonl"
		T.store.parked = { panes = { ["17"] = entry(17) } }
		T.tern.fs.exists = function(path) return path == file or path == "/work/p/." end
		T.tern.json.decode = function()
			return { sessions = {}, panes = { { pane = 17, omp_session_file = file, working = false } } }
		end
		local opened = false
		lost.layout.new_tab = function() opened = true end
		local restore = api.ctx(lost, 1).unpark
		check("a lost tab that changed session stays where it is", not pcall(restore, lost, 17, "/s/old.jsonl"))
		assert(restore(lost, 17, file))
		check("lost tab recovery first inspects its window", ran.argv[2] == "inspect")
		done({ status = 0, stdout = "idle" }, lost)
		check("the last look still requires the same detached idle pane", ran.argv[#ran.argv] == "idle"
			and table.find(ran.argv, "lost") and table.find(ran.argv, file))
		done({ status = 5, stderr = "it started working", stdout = "" }, lost)
		local visible = api.parked(lost, {})
		check("a new turn leaves the parked card and never resumes a duplicate", not opened and visible[1].pane == 17)
		T.tern.fs.exists, T.tern.json.decode = exists, decode
	end
	T.tern.process.run, T.store.cli = function() end, nil
	-- Open in git block beside a parked pane (in no tab): Tern's focus would
	-- unpark it, so the block opens in a new tab.
	local exists, focused, how = T.tern.fs.exists, nil, nil
	T.tern.fs.exists = function(path) return path == "/work/p/.git" end
	local parked_cx = {
		session = { panes = function() return { { pane = 9 } } end, tab_of = function() return nil end },
		layout = { focus = function(_, pane) focused = pane end },
		hosts = { list = function() return {} end },
		git = { open = function(_, _, opts) how = opts.how; return { next = function() end } end },
	}
	assert(api.git(parked_cx, "/work/p", 9))
	check("the git block of a parked agent leaves it parked", focused == nil and how == "tab")
	T.tern.fs.exists = exists
	-- Two hosts can list one pane number: the local one wins.
	local hosts = { { kind = "remote", panes = { 3, 4 } }, { kind = "local", panes = { 3 } } }
	local hosted = { hosts = { list = function() return hosts end } }
	check("a pane this machine lists is not remote", api.remote(hosted, 3) == false)
	check("a pane only another host lists is remote, one no host lists is not", api.remote(hosted, 4) == true and api.remote(hosted, 5) == false)
	check("a missing CLI does not stop an act on an omp that runs", wake(true) == "ready")
	for _, sleep in { "", "asleep" } do
		local status, why = wake(false, if sleep ~= "" then sleep else nil)
		check("a missing CLI stops an act on an omp that does not run, list " .. sleep, status == "failed" and why == "the agent did not wake: the host half has not found the Tern CLI")
	end
end

return T
