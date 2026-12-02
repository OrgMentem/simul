--!strict
-- Run with: luau tests/model.test.luau
local C = require("../lib/contracts")
local Model = require("../lib/model")
local sample = require("./samples/model")

local T = require("./helpers/check")
local check = T.check

local NOW: number = sample.now
-- What a kv value holds for JSON null: a truthy value that is not nil.
local NULL: any = newproxy(false)

local function clone(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out: { [any]: any } = {}
	for k, v in value do
		out[k] = clone(v)
	end
	return out
end

local function agent(pane: number, lane: C.Lane, state: C.State, since: number, extra: { [string]: any }?): C.Agent
	local a: C.Agent = {
		pane = pane, lane = lane, state = state, since = since, title = "agent " .. pane, project = "p", cwd = "/w",
		seen = false, dismissed = false, alert = false,
	}
	for key, value in extra or {} do
		(a :: any)[key] = value
	end
	return a
end

local function list_of(agents: { C.Agent }): C.List
	local copy: C.List = clone(sample.list)
	copy.agents = agents
	return copy
end

local function panes(agents: { C.Agent }): string
	local out = {}
	for _, a in agents do
		table.insert(out, tostring(a.pane))
	end
	return table.concat(out, ",")
end

-- read ---------------------------------------------------------------------------

do
	local list = Model.read(clone(sample.list))
	check("read: the sample list is valid", list ~= nil)
	if list ~= nil then
		check("read: every sample agent stays", #list.agents == #sample.list.agents, tostring(#list.agents))
		check("read: the counts add up to the agents", list.facts.counts.needs + list.facts.counts.working + list.facts.counts.idle == #list.agents)
		local first = list.agents[2]
		check(
			"read: reason, cache and ids survive",
			first.pane == 101 and first.reason ~= nil and first.reason.need == "Which do you want: migrate now, or keep both readers for a week?"
				and first.cache ~= nil and first.cache.deadline == NOW + 240 and first.queue == 2
		)
		local tagged: any = clone(sample.list)
		tagged.agents[1].window = "2"
		tagged.agents[2].window = 7
		local read = Model.read(tagged)
		check("read: an agent of another window keeps its window name, a wrong type drops it", read ~= nil and read.agents[1].window == "2" and read.agents[2].window == nil and list.agents[1].window == nil)
		tagged.agents[1].start_irc = { id = "note:42", from = "412/Helper", label = "Helper" }
		tagged.agents[2].start_irc = { id = "broken", from = "" }
		local irc = Model.read(tagged)
		check("read: valid IRC origin survives across windows and malformed origin drops",
			irc ~= nil and irc.agents[1].start_irc ~= nil and irc.agents[1].start_irc.label == "Helper" and irc.agents[2].start_irc == nil)
		local dialog = list.agents[1].dialog
		check("read: a dialog keeps its options", dialog ~= nil and #dialog.options == 2)
		local outdated = list.agents[8].omp
		check("read: an omp version survives", outdated ~= nil and outdated.outdated == true)
		check("read: facts keep their numbers and others", list.facts.context_warm == 1 and list.facts.latest == "0.70.0" and #list.facts.others == 1 and list.facts.others[1].window == "2")
		check("read: window, gen, rev and at survive", list.window == "main" and list.gen == "6ae2c000.0.1a2b3c" and list.rev == 42 and list.at == NOW)
	end
end

do
	local raw: any = clone(sample.list)
	raw.facts.commands = { "a-ext", "b-skill", "c-prompt" }
	local list = Model.read(raw)
	check("read: commands carry through", list ~= nil and list.facts.commands ~= nil
		and table.concat(list.facts.commands, ",") == "a-ext,b-skill,c-prompt")
	raw.facts.commands = { "a-ext", "bad name", "", {}, "a-ext", string.rep("x", 65), "z.prompt" }
	list = Model.read(raw)
	check("read: malformed command names drop, the rest stay",
		list ~= nil and table.concat(list.facts.commands or {}, ",") == "a-ext,z.prompt")
	raw.facts.commands = NULL
	list = Model.read(raw)
	check("read: a null catalog is absent", list ~= nil and list.facts.commands == nil)
	raw.facts.commands = "commands"
	list = Model.read(raw)
	check("read: a non-array catalog is absent", list ~= nil and list.facts.commands == nil)
	raw.facts.commands = {}
	list = Model.read(raw)
	check("read: an empty catalog stays empty", list ~= nil and list.facts.commands ~= nil and #list.facts.commands == 0)
	for i = 1, 250 do table.insert(raw.facts.commands, "c" .. i) end
	list = Model.read(raw)
	check("read: at most 200 commands", list ~= nil and #list.facts.commands == 200)
end

do
	local raw: any = clone(sample.list)
	raw.agents[1].prompt_env = { id = "h1", from_pane = 9, from_title = "Sender", expects_reply = false, reply_to = "h0" }
	raw.agents[1].hands = { { to = 9, at = NOW, id = "h2", expects_reply = false, reply_to = "h1" } }
	local parsed = Model.read(raw)
	check("read: envelope identity and false reply flags survive",
		parsed ~= nil and parsed.agents[1].prompt_env ~= nil and parsed.agents[1].prompt_env.from_pane == 9
		and parsed.agents[1].prompt_env.expects_reply == false and parsed.agents[1].hands ~= nil
		and parsed.agents[1].hands[1].id == "h2" and parsed.agents[1].hands[1].expects_reply == false
		and parsed.agents[1].hands[1].reply_to == "h1")
	raw.agents[1].prompt_env.from_pane = "9"
	parsed = Model.read(raw)
	check("read: malformed envelope drops without dropping agent", parsed ~= nil and parsed.agents[1].prompt_env == nil)
end

do
	local raw: any = clone(sample.list)
	for _, a in raw.agents do
		a.text = NULL
		a.reason = NULL
		a.dialog = NULL
		a.cache = NULL
		a.context = NULL
		a.progress = NULL
		a.tool = NULL
		a.crew = NULL
		a.omp = NULL
		a.queue = NULL
		a.session = NULL
		a.model = NULL
		a.seen = NULL
	end
	raw.facts.latest = NULL
	raw.facts.next_cold_s = NULL
	raw.facts.others = NULL
	local list = Model.read(raw)
	check("read: null optional values read as absent", list ~= nil and #list.agents == #sample.list.agents)
	if list ~= nil then
		local a = list.agents[1]
		check(
			"read: absent fields are nil and seen falls back to false",
			a.text == nil and a.reason == nil and a.cache == nil and a.context == nil and a.queue == nil and a.seen == false
				and #list.facts.others == 0
		)
	end
end

do
	local required = { "window", "gen", "rev", "at", "agents", "facts", "schema" }
	for _, key in required do
		local missing: any = clone(sample.list)
		missing[key] = nil
		local nulled: any = clone(sample.list)
		nulled[key] = NULL
		check("read: a list without " .. key .. " is refused", Model.read(missing) == nil)
		check("read: a list with null " .. key .. " is refused", Model.read(nulled) == nil)
	end
	local wrong: any = clone(sample.list)
	wrong.schema = 1
	check("read: schema 1 is refused", Model.read(wrong) == nil)
	wrong.schema = C.SCHEMA + 1
	check("read: a newer schema is refused", Model.read(wrong) == nil)
	wrong.schema = tostring(C.SCHEMA)
	check("read: a schema written as text is refused", Model.read(wrong) == nil)
	local bad_facts: any = clone(sample.list)
	bad_facts.facts = "nope"
	check("read: facts that are not a table are refused", Model.read(bad_facts) == nil)
	bad_facts = clone(sample.list)
	bad_facts.agents = { pane = 1 }
	local kept = Model.read(bad_facts)
	check("read: agents that are not a list leave an empty roster", kept ~= nil and #kept.agents == 0)
end

do
	local junk: { any } = { NULL, "", "text", 0, 7, true, false, {}, { schema = C.SCHEMA }, { schema = NULL }, { 1, 2, 3 } }
	local ok = true
	local nothing = true
	for _, value in junk do
		local pass, result = pcall(Model.read, value)
		ok = ok and pass
		nothing = nothing and result == nil
	end
	check("read: junk never errors and never reads as a list", ok and nothing)
	check("read: nil reads as nil", Model.read(nil) == nil)
end

do
	local raw: any = clone(sample.list)
	local good = clone(raw.agents[1])
	raw.agents = {
		good,
		"agent",
		NULL,
		{},
		{ pane = "7", lane = "idle", state = "idle", since = NOW, title = "t", project = "p", cwd = "/w" },
		{ pane = 8, lane = "bogus", state = "idle", since = NOW, title = "t", project = "p", cwd = "/w" },
		{ pane = 9, lane = "idle", state = "weird", since = NOW, title = "t", project = "p", cwd = "/w" },
		{ pane = 10, lane = "idle", state = "idle", since = "now", title = "t", project = "p", cwd = "/w" },
		{ pane = 11, lane = "idle", state = "idle", since = NOW, title = NULL, project = "p", cwd = "/w" },
		{ pane = 12, lane = "idle", state = "idle", since = NOW, title = "t", project = 5, cwd = "/w" },
		{ pane = 13, lane = "idle", state = "idle", since = NOW, title = "t", project = "p", cwd = NULL },
		{ pane = 0 / 0, lane = "idle", state = "idle", since = NOW, title = "t", project = "p", cwd = "/w" },
		{ pane = 14, lane = "idle", state = "idle", since = NOW, title = "t", project = "p", cwd = "/w" },
	}
	local list = Model.read(raw)
	check("read: agents with an invalid required field are dropped", list ~= nil and panes(list.agents) == "102,14", if list then panes(list.agents) else "nil")
	check("read: the counts follow the agents that stay", list ~= nil and list.facts.counts.needs == 1 and list.facts.counts.idle == 1 and list.facts.counts.working == 0)
end

do
	local raw: any = clone(sample.list)
	local bad = {
		pane = 20, lane = "needs", state = "idle", since = NOW, title = "t", project = "p", cwd = "/w",
		reason = { kind = "gossip", source = "classifier" },
		dialog = { question = "q", options = { "yes", 3, NULL, "no" } },
		cache = { tone = "lukewarm", deadline = NOW },
		context = "0.5",
		context_total = 5,
		progress = { done = 1 },
		tool = { target = "x" },
		crew = "bad",
		omp = { version = "1" },
		queue = NULL,
		seen = "yes",
	}
	raw.agents = { bad }
	local list = Model.read(raw)
	local a = if list ~= nil then list.agents[1] else nil
	check("read: an agent with only bad optional fields stays", a ~= nil and a.pane == 20)
	if a ~= nil then
		check(
			"read: invalid optional fields are dropped",
			a.reason == nil and a.cache == nil and a.context == nil and a.context_total == nil and a.progress == nil and a.tool == nil and a.crew == nil
				and a.omp == nil and a.queue == nil and a.seen == false
		)
		check("read: a dialog keeps only its string options", a.dialog ~= nil and #a.dialog.options == 2 and a.dialog.options[2] == "no")
	end
	-- A dialog read from the pane keeps its live part; a broken one loses only that.
	local live: any = clone(sample.list)
	live.agents = {
		{
			pane = 22, lane = "needs", state = "waiting_input", since = NOW, title = "t", project = "p", cwd = "/w",
			dialog = {
				question = "q", options = { "a", "b" },
				live = { step = "question", multi = true, picked = { true, NULL }, other = true, recommended = 2, submit = "Next", at = 1, of = 2, tab = "one" },
			},
		},
		{
			pane = 23, lane = "needs", state = "waiting_input", since = NOW, title = "t", project = "p", cwd = "/w",
			dialog = { question = "q", options = { "a" }, live = { step = "elsewhere", multi = false, other = false } },
		},
		{
			pane = 24, lane = "needs", state = "waiting_input", since = NOW, title = "t", project = "p", cwd = "/w",
			dialog = { question = "q", options = {}, live = { step = "review", multi = false, other = false, answers = { { k = "one", v = "a" }, { k = 5 } } } },
		},
	}
	local read = Model.read(live)
	local d22 = if read ~= nil then read.agents[1].dialog else nil
	local l22 = if d22 ~= nil then d22.live else nil
	check(
		"read: a dialog keeps what its pane shows",
		l22 ~= nil and l22.step == "question" and l22.multi and l22.picked[1] == true and l22.picked[2] == false and l22.recommended == 2 and l22.submit == "Next" and l22.at == 1 and l22.of == 2 and l22.tab == "one"
	)
	local d23 = if read ~= nil then read.agents[2].dialog else nil
	check("read: an unknown step drops only the live part", d23 ~= nil and d23.live == nil and #d23.options == 1)
	local d24 = if read ~= nil then read.agents[3].dialog else nil
	check("read: a review keeps only whole answers", d24 ~= nil and d24.live ~= nil and d24.live.answers ~= nil and #d24.live.answers == 1)
	-- A form option's notes reach the card (user, 2026-11-13: saved notes
	-- did not show).
	local noted: any = clone(sample.list)
	noted.agents = {
		{
			pane = 25, lane = "needs", state = "waiting_input", since = NOW, title = "t", project = "p", cwd = "/w",
			dialog = { question = "q", options = {}, live = { step = "question", multi = false, other = false, form = true,
				fields = { { label = "f", kind = "one", options = { "a", "b" }, picked = { false, true }, other = false, open = false, notes = { ["2"] = "test 2" } } } } },
		},
	}
	local nread = Model.read(noted)
	local nf = if nread ~= nil and nread.agents[1].dialog ~= nil and nread.agents[1].dialog.live ~= nil then (nread.agents[1].dialog.live.fields or {})[1] else nil
	check("read: a form option's note stays, by its option number", nf ~= nil and nf.notes ~= nil and nf.notes["2"] == "test 2" and nf.notes["1"] == nil)
	local valid: any = clone(sample.list)
	valid.agents = {
		{
			pane = 21, lane = "needs", state = "idle", since = NOW, title = "t", project = "p", cwd = "/w",
			reason = { kind = "asks", source = "classifier", need = 5, confidence = "high", open_todos = 2 },
			cache = { tone = "warm", left_s = NULL, deadline = NOW + 5, ttl = NULL },
			progress = { done = 2, total = 4, tasks = { { text = "a", status = "done" }, { text = 5, status = "x" }, "b" } },
		},
	}
	local second = Model.read(valid)
	local b = if second ~= nil then second.agents[1] else nil
	local reason = if b ~= nil then b.reason else nil
	local cache = if b ~= nil then b.cache else nil
	local progress = if b ~= nil then b.progress else nil
	local tasks = if progress ~= nil then progress.tasks else nil
	check(
		"read: a valid reason, cache and progress keep their valid parts",
		reason ~= nil and reason.need == nil and reason.confidence == nil and reason.open_todos == 2
			and cache ~= nil and cache.left_s == nil and cache.ttl == nil
			and tasks ~= nil and #tasks == 1
	)
end

-- The classifier's requests on a list's reason, and the source `judge` that no
-- longer exists.
do
	local function reason_of(reason: any): C.Reason?
		local raw: any = clone(sample.list)
		raw.agents = { { pane = 30, lane = "needs", state = "idle", since = NOW, title = "t", project = "p", cwd = "/w", reason = reason } }
		local list = Model.read(raw)
		return if list ~= nil and list.agents[1] ~= nil then list.agents[1].reason else nil
	end
	local long = string.rep("q", C.LIMIT.need + 40)
	local read = reason_of({
		kind = "asks", source = "classifier", need = "Which one?",
		requests = {
			{ quote = "Which one?", kind = "decide" }, { quote = "", kind = "run" }, { quote = long, kind = "inform" },
			{ quote = "x", kind = "gossip" }, { quote = 5, kind = "decide" }, "text", { kind = "wait" },
		},
	})
	local requests = if read ~= nil then read.requests else nil
	check("read: a classifier reason keeps its sound requests in order", read ~= nil and read.source == "classifier" and requests ~= nil and #requests == 3
		and requests[1].kind == "decide" and requests[1].quote == "Which one?" and requests[2].kind == "run" and requests[2].quote == "" and requests[3].kind == "inform")
	check("read: a request's quote is cut at LIMIT.need", requests ~= nil and utf8.len(requests[3].quote) == C.LIMIT.need)
	local flagged = reason_of({ kind = "asks", source = "classifier", requests = {
		{ quote = "q", kind = "decide", need = "pick one", required = false, only_user = true, answer = "choice" },
		{ quote = "r", kind = "decide", need = long, required = "yes", only_user = 1, answer = "maybe" },
	} })
	local f = if flagged ~= nil then flagged.requests else nil
	check("read: a request keeps the classifier's need, required, only_user and answer; a need over LIMIT.need, a flag of another type or an unknown answer goes",
		f ~= nil and f[1].need == "pick one" and f[1].required == false and f[1].only_user == true and f[1].answer == "choice"
			and f[2].need == nil and f[2].required == nil and f[2].only_user == nil and f[2].answer == nil)
	local many: { any } = {}
	for i = 1, C.LIMIT.requests + 3 do
		table.insert(many, { quote = "r" .. i, kind = "decide" })
	end
	local capped = reason_of({ kind = "asks", source = "classifier", requests = many })
	check("read: at most LIMIT.requests requests", capped ~= nil and capped.requests ~= nil and #capped.requests == C.LIMIT.requests and capped.requests[C.LIMIT.requests].quote == "r" .. C.LIMIT.requests)
	check("read: no sound request leaves none", (reason_of({ kind = "asks", source = "classifier", requests = { { quote = "a", kind = "gossip" } } }) :: C.Reason).requests == nil
		and (reason_of({ kind = "done", source = "classifier", requests = "none" }) :: C.Reason).requests == nil and (reason_of({ kind = "done", source = "classifier" }) :: C.Reason).requests == nil)
	check("read: every kind of the contract is a sound request", (function(): boolean
		local list: { any } = {}
		for _, entry in C.REQUEST_KINDS do
			table.insert(list, { quote = entry.id, kind = entry.id })
		end
		local got = reason_of({ kind = "asks", source = "classifier", requests = list })
		return got ~= nil and got.requests ~= nil and #got.requests == math.min(#C.REQUEST_KINDS, C.LIMIT.requests)
	end)())
	check("read: the three sources are signal, classifier and rules; the judge's is gone",
		reason_of({ kind = "asks", source = "signal" }) ~= nil and reason_of({ kind = "asks", source = "classifier" }) ~= nil and reason_of({ kind = "asks", source = "rules" }) ~= nil
			and reason_of({ kind = "asks", source = "judge" }) == nil)
end

-- stale ----------------------------------------------------------------------------

do
	local list = sample.list
	check("stale: no list is stale", Model.stale(nil, NOW))
	check("stale: a fresh list is not", not Model.stale(list, NOW))
	check("stale: at the limit it is not", not Model.stale(list, list.at + C.TIME.list_stale_s))
	check("stale: one second later it is", Model.stale(list, list.at + C.TIME.list_stale_s + 1))
end

-- revive: a window half that stopped writing the list ------------------------------

do
	local list = sample.list
	local at = list.at
	local T = C.TIME
	local late = at + T.revive_after_s
	local watched = late - T.revive_watch_s
	check("revive: a list the window still writes is no reason", Model.revive_next(list, nil, nil, at + 5) == nil)
	local first = Model.revive_next(list, watched, nil, late)
	check("revive: a list revive_after_s old, watched revive_watch_s, reloads once", first ~= nil and first.at == late and first.list_at == at and first.tries == 1)
	check("revive: one second younger, or watched one second less, does not", Model.revive_next(list, watched, nil, late - 1) == nil and Model.revive_next(list, watched + 1, nil, late) == nil)
	check("revive: no list, nothing to revive", Model.revive_next(nil, watched, nil, late) == nil)
	-- The same stale spell (a reload after the list was written): a few
	-- reloads, each wait four times the one before, then none.
	local one = { at = late, list_at = at, tries = 1 }
	check("revive: a second reload in the spell waits revive_gap_s", Model.revive_next(list, watched, one, late + T.revive_gap_s - 1) == nil and (Model.revive_next(list, watched, one, late + T.revive_gap_s) :: any).tries == 2)
	local two = { at = late + T.revive_gap_s, list_at = at, tries = 2 }
	check("revive: the third waits four times as long", Model.revive_next(list, watched, two, two.at + 4 * T.revive_gap_s - 1) == nil and (Model.revive_next(list, watched, two, two.at + 4 * T.revive_gap_s) :: any).tries == 3)
	local spent = { at = late + 5 * T.revive_gap_s, list_at = at, tries = C.LIMIT.revive_tries }
	check("revive: after LIMIT.revive_tries reloads the spell gets no more", Model.revive_next(list, watched, spent, spent.at + 86400) == nil)
	-- A new spell: a list was written after the last reload.
	local earlier = { at = at - T.revive_gap_s, list_at = at - T.revive_gap_s - 40, tries = C.LIMIT.revive_tries }
	check("revive: a new spell starts over at one reload", (Model.revive_next(list, watched, earlier, late) :: any).tries == 1)
	local recent = { at = at - 1, list_at = at - 60, tries = 1 }
	check("revive: never two reloads within revive_gap_s", Model.revive_next(list, watched, recent, late) == nil and Model.revive_next(list, watched, recent, at - 1 + T.revive_gap_s) ~= nil)
	check("revive: kv values are checked", (Model.read_revive({ schema = C.SCHEMA, at = 5, list_at = 2 }) :: any).tries == 1 and Model.read_revive({ schema = C.SCHEMA, at = "5", list_at = 2 }) == nil and Model.read_revive({ at = 5, list_at = 2 }) == nil and Model.read_revive(nil) == nil)
end

-- revive: a paused hook of the home window holds the reload off ------------------

do
	local list = sample.list
	local at = list.at
	local T = C.TIME
	local late = at + T.revive_after_s
	local watched = late - T.revive_watch_s
	check("revive: the first reload waits past the relay's 2-minute takeover, as a paused timer leaves the list stale that long", T.revive_after_s > 120)
	check("revive: a hold in the future stops a reload that is due", Model.revive_next(list, watched, nil, late, late + 1) == nil)
	check("revive: a hold that has passed does not", (Model.revive_next(list, watched, nil, late, late) :: any).tries == 1 and (Model.revive_next(list, watched, nil, late, 0) :: any).tries == 1)
	local paused = Model.read_pause({ schema = C.SCHEMA, gen = "g1", hook = "timer", paused_until = late + 40, at = late - 5 })
	check("revive: a paused hook holds until its pause ends and pause_grace_s after", paused ~= nil and Model.revive_hold(paused) == late + 40 + T.pause_grace_s)
	check(
		"revive: so a pause of the home window stops the reload, and one that ended long ago does not",
		Model.revive_next(list, watched, nil, late, Model.revive_hold(paused)) == nil
			and Model.revive_next(list, watched, nil, late + 40 + T.pause_grace_s, Model.revive_hold(paused)) ~= nil
	)
	local load = Model.read_pause({ schema = C.SCHEMA, gen = "g1", hook = "load", paused_until = late + 5, at = late })
	check("revive: a load pause holds revive_gap_s from when it was stored", load ~= nil and Model.revive_hold(load) == late + T.revive_gap_s)
	check("revive: no pause holds nothing", Model.revive_hold(nil) == 0)
	check(
		"revive: pause values are checked",
		Model.read_pause({ schema = C.SCHEMA, hook = "timer", paused_until = "5", at = 1 }) == nil
			and Model.read_pause({ hook = "timer", paused_until = 5, at = 1 }) == nil
			and Model.read_pause(nil) == nil
			and (Model.read_pause({ schema = C.SCHEMA, hook = "timer", paused_until = 5, at = 1 }) :: any).gen == ""
	)
end

-- beat: the list's age from its window's summary -----------------------------------

do
	local list = sample.list
	local summary = { schema = C.SCHEMA, window = list.window, gen = list.gen, at = list.at + 25, needs = 0, working = 0, idle = 0, lists = { ["7"] = list.rev, ["9"] = list.rev + 1 } }
	local beat, current = Model.beat(list, summary, 7)
	check("beat: a summary of the same window half gives its time and names the list's rev", beat == list.at + 25 and current)
	local _, newer = Model.beat(list, summary, 9)
	check("beat: a rev the roster does not hold yet means a read of the list", not newer)
	local _, unnamed = Model.beat(list, summary, 8)
	check("beat: a roster the summary does not name reads its list", not unnamed)
	local other = clone(summary)
	other.gen = list.gen .. "x"
	local other_beat, other_current = Model.beat(list, other, 7)
	check("beat: another window half's summary neither beats nor vouches for the list", other_beat == nil and not other_current)
	local old = clone(summary)
	old.lists = nil
	local old_beat, old_current = Model.beat(list, old, 7)
	check("beat: a summary without revs (a window before 0.49) beats, and the list is read", old_beat == list.at + 25 and not old_current)
	check("beat: no list or a broken summary gives nothing", Model.beat(nil, summary, 7) == nil and Model.beat(list, { schema = C.SCHEMA, gen = list.gen }, 7) == nil and Model.beat(list, "x", 7) == nil)
	local quiet = clone(list)
	quiet.at = list.at - C.TIME.list_stale_s - 10
	local fresh = Model.beat(quiet, summary, 7)
	quiet.at = math.max(quiet.at, fresh :: number)
	check("beat: a list stored long ago is fresh while its window beats", not Model.stale(quiet, list.at + 25))
end

-- lane -----------------------------------------------------------------------------

do
	check("lane: needs follow the queue", panes(Model.lane(sample.list, "needs")) == "102,101,104,103", panes(Model.lane(sample.list, "needs")))
	local list = list_of({
		agent(1, "needs", "idle", NOW, {}),
		agent(2, "needs", "idle", NOW, { queue = 3 }),
		agent(3, "needs", "idle", NOW, { queue = 1 }),
		agent(4, "needs", "idle", NOW, {}),
		agent(5, "needs", "idle", NOW, { queue = 2 }),
		agent(6, "idle", "idle", NOW, { queue = 1 }),
	})
	check("lane: a needs agent without a queue place goes last, ties keep pane order", panes(Model.lane(list, "needs")) == "3,5,2,1,4", panes(Model.lane(list, "needs")))
	check("lane: other lanes' agents stay out", #Model.lane(list, "working") == 0)
end

-- A handoff's card in working is ordered from its send, not from when it went idle.
do
	local list = list_of({
		agent(1, "working", "working", NOW - 600, {}),
		agent(2, "working", "idle", NOW - 3600, { handing_off = NOW - 60 }),
		agent(3, "working", "working", NOW - 30, {}),
	})
	check("lane: a handoff's card sorts by its send time", panes(Model.lane(list, "working")) == "1,2,3", panes(Model.lane(list, "working")))
end

do
	local list = list_of({
		agent(1, "working", "working", NOW - 100, {}),
		agent(2, "working", "working", NOW - 5000, { crew = 3, hidden_in_crew = true }),
		agent(3, "working", "working", NOW - 50, { crew = 3 }),
		agent(4, "working", "working", NOW - 300, {}),
		agent(7, "working", "working", NOW - 100, {}),
	})
	check("lane: longest working cards first, hidden members skipped", panes(Model.lane(list, "working")) == "4,1,7,3", panes(Model.lane(list, "working")))
end

do
	check("lane: idle includes parked agents, most recent first", panes(Model.lane(sample.list, "idle")) == "108,110,109", panes(Model.lane(sample.list, "idle")))
	local list = list_of({
		agent(1, "idle", "idle", NOW - 500, {}),
		agent(2, "idle", "idle", NOW - 100, {}),
		agent(3, "idle", "idle", NOW - 500, {}),
		agent(4, "idle", "idle", NOW - 100, {}),
	})
	check("lane: idle ties keep pane order", panes(Model.lane(list, "idle")) == "2,4,1,3", panes(Model.lane(list, "idle")))
end


-- The warm tier: warm and snoozed cards first, the soonest to go cold first,
-- a cold snoozed card last of them; then cold, including parked agents.
do
	local now = os.time()
	local list = list_of({
		agent(1, "idle", "idle", NOW - 10, {}),
		agent(2, "idle", "idle", NOW - 900, { cache = { deadline = now + 1800, ttl = 3600 } }),
		agent(3, "idle", "parked", NOW - 5, { parked = true }),
		agent(4, "idle", "idle", NOW - 900, { snoozed = true, dismissed = true }),
		agent(5, "idle", "idle", NOW - 900, { cache = { deadline = now + 120, ttl = 3600 } }),
		agent(6, "idle", "idle", NOW - 900, { cache = { deadline = now - 60, ttl = 3600 } }),
	})
	check("lane: warm first by time left, a cold snoozed card last of them, then cold", panes(Model.lane(list, "idle")) == "5,2,4,3,1,6", panes(Model.lane(list, "idle")))
	check("idle_tier: warm or snoozed 0, cold 1", Model.idle_tier(list.agents[2], now) == 0 and Model.idle_tier(list.agents[4], now) == 0 and Model.idle_tier(list.agents[6], now) == 1)
	-- J / K (0.82.0, lib/snooze.luau): the next tier's first card; this tier's
	-- first card, or on it, the tier before's.
	local Snooze = require("../lib/snooze")
	local idle = Model.lane(list, "idle")
	local tiers = Snooze.tiers(list, now)
	if #tiers >= 2 then
		local second = tiers[2].agents[1].pane
		check("J from a tier's card goes to the next tier's first", Snooze.jump(list, now, tiers[1].agents[#tiers[1].agents].pane, true) == second)
		check("K on a tier's first card goes to the tier before's first", Snooze.jump(list, now, second, false) == tiers[1].agents[1].pane)
		check("J on the last tier stays", Snooze.jump(list, now, tiers[#tiers].agents[1].pane, true) == nil)
	end
	check("the tiers hold the idle lane in its order", #idle > 0 and tiers[1].agents[1] == idle[1])
end

-- dismissed_note: only a report auto_dismiss took out of the queue gets a note.
do
	local before = list_of({
		agent(1, "needs", "idle", NOW - 60, { queue = 1 }),
		agent(2, "needs", "waiting_input", NOW - 30, { queue = 2 }),
		agent(3, "needs", "waiting_input", NOW - 20, { queue = 3 }),
		agent(4, "idle", "idle", NOW - 900, { dismissed = true }),
	})
	local function after(changes: { [number]: { [string]: any } }): C.List
		local copy: C.List = clone(before)
		for _, a in copy.agents do
			for key, value in changes[a.pane] or {} do
				(a :: any)[key] = value
			end
		end
		return copy
	end
	local idle1 = { lane = "idle", dismissed = true }
	check("dismissed_note: a card you dismiss gets no note", Model.dismissed_note(before, after({ [1] = idle1 })) == nil)
	check("dismissed_note: a card you snooze gets no note", Model.dismissed_note(before, after({ [1] = { lane = "idle", dismissed = true, snoozed = true } })) == nil)
	check("dismissed_note: an answered agent that starts working is no dismissal", Model.dismissed_note(before, after({ [1] = { lane = "working", state = "working" } })) == nil)
	check("dismissed_note: an agent dismissed before says nothing again", Model.dismissed_note(before, after({ [4] = { since = NOW } })) == nil)
	check("dismissed_note: no note for the first list", Model.dismissed_note(nil, before) == nil)
	local auto1 = { lane = "idle", dismissed = true, auto_dismissed = true }
	check("dismissed_note: a report that left by itself says so", Model.dismissed_note(before, after({ [1] = auto1 })) == "A report moved to idle by itself")
	check("dismissed_note: two that left by themselves are counted", Model.dismissed_note(before, after({ [1] = auto1, [3] = auto1 })) == "2 reports moved to idle by themselves")
	check("dismissed_note: one by hand and one by itself counts the report alone", Model.dismissed_note(before, after({ [1] = idle1, [3] = auto1 })) == "A report moved to idle by itself")
end

-- age ------------------------------------------------------------------------------

do
	local cases: { { number | string } } = {
		{ -5, "now" }, { 0, "now" }, { 59, "now" }, { 60, "1m" }, { 119, "1m" }, { 120, "2m" }, { 3599, "59m" },
		{ 3600, "1h" }, { 7199, "1h" }, { 86399, "23h" }, { 86400, "1d" }, { 172800, "2d" }, { 604799, "6d" },
		{ 604800, "1w" }, { 1209600, "2w" }, { 2591999, "4w" }, { 2592000, "1mo" }, { 31535999, "12mo" },
		{ 31536000, "1y" }, { 63072000, "2y" },
	}
	for _, case in cases do
		local got = Model.age(case[1] :: number)
		check("age: " .. tostring(case[1]) .. " s is " .. tostring(case[2]), got == case[2], got)
	end
	check("age: the long form says ago, and under a minute stays plain now",
		Model.age(60, true) == "1m ago" and Model.age(31536000, true) == "1y ago"
			and Model.age(59, true) == "now" and Model.age(-5, true) == "now")
end

do
	-- progress_text: one wording for every view; one phase never shows.
	local function p(done: number, total: number, i: number?, n: number?): any
		return { done = done, total = total, phase_i = i, phase_n = n }
	end
	check("progress: phase and counts", Model.progress_text(p(4, 9, 2, 3)) == "Phase 2 of 3 · 4/9")
	check("progress: one phase shows only the counts", Model.progress_text(p(1, 2, 1, 1)) == "1/2")
	check("progress: phases with no to-dos", Model.progress_text(p(0, 0, 2, 3)) == "Phase 2 of 3")
	check("progress: nothing to count is nil", Model.progress_text(p(0, 0, 1, 1)) == nil)
end

do
	-- cache_line: the time left on the line and the lifetime at its end.
	local function line(left: number?, ttl: number?, extra: { [string]: any }?): Model.CacheLine?
		local cache: any = { tone = "warm", deadline = if left ~= nil then NOW + left else nil, ttl = ttl }
		for key, value in extra or {} do
			cache[key] = value
		end
		return Model.cache_line(cache, NOW)
	end
	local warm = line(2400, 3600)
	check("cache_line: 40 of 60 minutes left", warm ~= nil and warm.left == "40m" and warm.lifetime == "1h" and math.abs(warm.value - 2400 / 3600) < 1e-9 and warm.tone == "warm")
	local last = line(60, 300)
	check("cache_line: the last quarter is expiring, the lifetime in minutes", last ~= nil and last.tone == "expiring" and last.left == "1m" and last.lifetime == "5m")
	check("cache_line: seconds count as a whole minute", (line(30, 300) :: Model.CacheLine).left == "1m")
	check("cache_line: below an hour reads in minutes", (line(3599, 7200) :: Model.CacheLine).left == "59m")
	check("cache_line: an hour and more reads in hours", (line(3600, 7200) :: Model.CacheLine).left == "1h" and (line(7199, 7200) :: Model.CacheLine).left == "1h" and (line(7199, 7200) :: Model.CacheLine).lifetime == "2h")
	local unsure = line(600, nil)
	check("cache_line: without a lifetime the line is full and has no end label", unsure ~= nil and unsure.value == 1 and unsure.lifetime == nil and unsure.left == "10m")
	check("cache_line: an unknown cache has no line", line(nil, 3600) == nil and Model.cache_line(nil, NOW) == nil)
	check("cache_line: a cold cache has no line", line(0, 3600) == nil and line(-5, 3600) == nil and line(nil, nil, { tone = "cold" }) == nil)
end

-- width classes ----------------------------------------------------------------------

do
	check("width_class: empty and full", Model.width_class(0) == "ar-w-0" and Model.width_class(1) == "ar-w-100")
	check("width_class: halves and quarters", Model.width_class(0.5) == "ar-w-50" and Model.width_class(0.25) == "ar-w-25" and Model.width_class(0.75) == "ar-w-75")
	check("width_class: rounds to 5 %", Model.width_class(0.24) == "ar-w-25" and Model.width_class(0.26) == "ar-w-25" and Model.width_class(0.28) == "ar-w-30")
	check("width_class: out of range and NaN clamp", Model.width_class(-1) == "ar-w-0" and Model.width_class(7) == "ar-w-100" and Model.width_class(0 / 0) == "ar-w-0")
	local allowed: { [string]: boolean } = {}
	for step = 0, 100, 5 do
		allowed["ar-w-" .. step] = true
	end
	local all = true
	for i = 0, 1000 do
		all = all and allowed[Model.width_class(i / 1000)] == true
	end
	check("width_class: only the 21 base.css classes", all)
end

-- projects and colours -----------------------------------------------------------------

local function names(projects: { Model.Project }): string
	local out = {}
	for _, p in projects do
		table.insert(out, if p.name == "" then "(unknown)" else p.name)
	end
	return table.concat(out, ",")
end

do
	local projects = Model.projects(sample.list, NOW)
	check("projects: needs first by earliest deadline, then count, then name", names(projects) == "ledger-app,papyrus,raven-kit,browser-kit,homebase", names(projects))
	local by: { [string]: Model.Project } = {}
	for _, p in projects do
		by[p.name] = p
	end
	check("projects: the earliest needs deadline", by["ledger-app"].deadline == NOW - 600 and by["papyrus"].deadline == NOW + 60 and by["raven-kit"].deadline == nil and by["browser-kit"].deadline == nil)
	local papyrus, raven_kit, browser_kit, homebase = by["papyrus"], by["raven-kit"], by["browser-kit"], by["homebase"]
	check("projects: lane counts", papyrus.needs == 1 and raven_kit.needs == 1 and raven_kit.working == 1 and browser_kit.working == 2 and homebase.idle == 2)
	check("projects: a named project has a directory", by["ledger-app"].cwd == "/work/ledger-app")
end

do
	local list = list_of({
		agent(1, "idle", "idle", NOW, { project = "alpha" }),
		agent(2, "idle", "idle", NOW, { project = "alpha" }),
		agent(3, "idle", "idle", NOW, { project = "delta" }),
		agent(4, "idle", "idle", NOW, { project = "delta" }),
		agent(5, "idle", "idle", NOW, { project = "delta" }),
		agent(6, "needs", "idle", NOW, { project = "beta", cache = { tone = "warm", deadline = NOW + 500, ttl = 600 } }),
		agent(7, "needs", "idle", NOW, { project = "gamma", cache = { tone = "warm", deadline = NOW + 100, ttl = 600 } }),
		agent(8, "needs", "idle", NOW, { project = "omega" }),
		agent(9, "idle", "idle", NOW, { project = "" }),
		agent(10, "idle", "idle", NOW, { project = "" }),
		agent(11, "idle", "idle", NOW, { project = "" }),
		agent(12, "needs", "idle", NOW, { project = "" }),
		agent(13, "idle", "idle", NOW, { project = "zeta" }),
		agent(14, "idle", "idle", NOW, { project = "Epsilon" }),
		agent(15, "working", "working", NOW, { project = "gamma", cache = { tone = "warm", deadline = NOW + 5, ttl = 600 } }),
	})
	check("projects: deadline order, no deadline after those with one, counts, names, the unknown last whatever it holds", names(Model.projects(list, NOW)) == "gamma,beta,omega,delta,alpha,Epsilon,zeta,(unknown)", names(Model.projects(list, NOW)))
	local gamma = Model.projects(list, NOW)[1]
	check("projects: only a needs-you agent sets the deadline", gamma.name == "gamma" and gamma.deadline == NOW + 100)
end

do
	local list = list_of({
		agent(1, "idle", "idle", NOW, { project = "a", cwd = "/x" }),
		agent(2, "idle", "idle", NOW, { project = "a", cwd = "/y" }),
		agent(3, "idle", "idle", NOW, { project = "a", cwd = "/y" }),
		agent(4, "idle", "idle", NOW, { project = "b", cwd = "/p" }),
		agent(5, "idle", "idle", NOW, { project = "b", cwd = "/q" }),
		agent(6, "idle", "idle", NOW, { project = "c", cwd = "" }),
		-- Agents in linked worktrees (omp's `worktree.onStart`) only: the card keeps the main checkout.
		agent(11, "working", "working", NOW, { project = "e", cwd = "/wt/wt-1", home = "/e" }),
		agent(12, "idle", "idle", NOW, { project = "e", cwd = "/wt/wt-2", home = "/e" }),
	})
	local by: { [string]: Model.Project } = {}
	for _, p in Model.projects(list, NOW) do
		by[p.name] = p
	end
	check("projects: the most common directory wins", by["a"].cwd == "/y")
	check("projects: a tie takes the first directory seen", by["b"].cwd == "/p")
	check("projects: agents without a directory leave none", by["c"].cwd == nil)
	check("projects: worktree agents count as their main checkout", by["e"].cwd == "/e", tostring(by["e"].cwd))
end

-- places: the projects of Tern sessions (lib/places.luau) as the list carries them
do
	local raw = clone(sample.list)
	raw.places = {
		{ name = "zeta-site", cwd = "/work/zeta-site", session = 6 },
		{ name = "ledger-app", cwd = "/elsewhere/ledger-app", session = 7 },
		{ name = "alpha-tools", cwd = "/work/alpha-tools", session = 8 },
		{ name = "", cwd = "/work/x", session = 9 },
		{ name = "no-session", cwd = "/work/y", session = NULL },
		{ name = "no-cwd", session = 10 },
		"junk",
	}
	local list = Model.read(raw) :: C.List
	local places = list.places or {}
	check(
		"read: places keep the named ones with a directory and a session, in order",
		#places == 3 and places[1].name == "zeta-site" and places[2].cwd == "/elsewhere/ledger-app" and places[3].session == 8,
		tostring(#places)
	)
	local projects = Model.projects(list, NOW)
	check(
		"projects: a place no agent's project names comes after projects with agents, by name",
		names(projects) == "ledger-app,papyrus,raven-kit,browser-kit,homebase,alpha-tools,zeta-site",
		names(projects)
	)
	local by: { [string]: Model.Project } = {}
	for _, p in projects do
		by[p.name] = p
	end
	local zeta = by["zeta-site"]
	check("projects: a place is a project with no agent, at its directory", zeta.cwd == "/work/zeta-site" and #zeta.agents == 0 and zeta.needs == 0 and zeta.deadline == nil)
	local before: Model.Project? = nil
	for _, p in Model.projects(sample.list, NOW) do
		if p.name == "ledger-app" then
			before = p
		end
	end
	check(
		"projects: a place named like an agents' project changes nothing in it",
		before ~= nil and by["ledger-app"].cwd == before.cwd and #by["ledger-app"].agents == #before.agents
	)
	local old = clone(sample.list)
	old.places = nil
	local old_list = Model.read(old) :: C.List
	local junk = clone(sample.list)
	junk.places = "x"
	local junk_list = Model.read(junk) :: C.List
	check("read: a list without places, or with something else there, has none", #(old_list.places or {}) == 0 and #(junk_list.places or {}) == 0)
	local only = list_of({})
	only.places = { { name = "solo", cwd = "/work/solo", session = 3 } }
	check("projects: places alone make projects", names(Model.projects(only, NOW)) == "solo")
	local chosen = Model.projects(only, NOW, Model.named_repos(only, {
		{ n = "solo", c = "/elsewhere/solo", t = 0 },
		{ n = "alias", c = "/work/solo", t = 0 },
		{ n = "alpha", c = "/work/alpha", t = 0 },
		{ n = "alpha", c = "/elsewhere/alpha", t = 0 },
		{ n = "zeta", c = "/work/zeta", t = 0 },
	}))
	check("projects: a place keeps its folder; repositories with the same basename keep their own cards",
		names(chosen) == "alpha,alpha (work),solo,solo (elsewhere),zeta" and chosen[3].cwd == "/work/solo")
	check("projects: only the chosen repositories carry the marker",
		chosen[1].repo == true and #chosen[1].agents == 0 and chosen[3].repo == nil and chosen[4].repo == true)
end

do
	local list = list_of({ agent(1, "idle", "idle", NOW, { project = "app", cwd = "/wt/app", home = "/src/app" }) })
	local repos: { C.LayerRepo } = {
		{ n = "app", c = "/z/tools/app", t = 11 },
		{ n = "app", c = "/a/tools/app", t = 22, s = 3, l = "2026-11-21" },
		{ n = "app (tools)", c = "/real/app (tools)", t = 0 },
		{ n = "app", c = "/wt/app", t = 0 },
		{ n = "app", c = "/src/app", t = 0 },
		{ n = "app", c = "/a/tools/app", t = 22, s = 3, l = "2026-11-21" },
	}
	local function keys(input: { C.LayerRepo }): string
		local rows: { string } = {}
		for _, p in Model.projects(list, NOW, Model.named_repos(list, input)) do
			table.insert(rows, p.name .. "=" .. (p.cwd or ""))
		end
		return table.concat(rows, ",")
	end
	local expected = "app=/src/app,app (tools)=/real/app (tools),app (tools) 2=/a/tools/app,app (tools) 3=/z/tools/app"
	check("projects: names avoid existing projects, original repo basenames and other generated names", keys(repos) == expected)
	local reversed: { C.LayerRepo } = {}
	for i = #repos, 1, -1 do table.insert(reversed, repos[i]) end
	check("projects: reversing discovery order keeps the same names for the same folders", keys(reversed) == expected)
	local by_name: { [string]: C.LayerRepo } = {}
	for _, repo in Model.named_repos(list, repos) do by_name[repo.n] = repo end
	local copy = by_name["app (tools) 2"]
	check("projects: assigning a card name preserves repository facts and leaves discovery unchanged",
		copy ~= nil and copy.t == 22 and copy.s == 3 and copy.l == "2026-11-21" and repos[2].n == "app")
	check("projects: the project with an agent does not carry the repository marker", Model.projects(list, NOW)[1].repo == nil)
end

-- read: background rows keep a pane, a window key and a session file; the
-- rest gets defaults, and a list from before 0.36.0 has none.
do
	local raw: any = clone(sample.list)
	raw.background = {
		{ pane = 9, window = "2", title = "SHIP", project = "papyrus", cwd = "/work/papyrus", file = "/s9.jsonl", working = true, since = NOW - 60 },
		{ pane = 10, window = "", file = "/s10.jsonl" },
		{ pane = 11, window = "2", file = "" },
		{ window = "2", file = "/s12.jsonl" },
		"junk",
	}
	local list = Model.read(raw) :: C.List
	local rows = list.background or {}
	check("read: background rows need a pane, a window and a session file", #rows == 2 and rows[1].pane == 9 and rows[2].pane == 10, tostring(#rows))
	check("read: a full background row stays as it was", rows[1].working == true and rows[1].title == "SHIP" and rows[1].since == NOW - 60 and rows[1].cwd == "/work/papyrus")
	check("read: a sparse background row gets defaults", rows[2].window == "" and rows[2].title == "omp" and rows[2].project == "" and rows[2].working == false)
	local old: any = clone(sample.list)
	old.background = nil
	check("read: a list from before 0.36.0 has no background rows", #((Model.read(old) :: C.List).background or {}) == 0)
end

do
	local stable, in_range, never_slate, seen = true, true, true, {}
	local count = 0
	for i = 1, 500 do
		local name = "project-" .. i
		local color = Model.color(name)
		stable = stable and color == Model.color(name)
		in_range = in_range and color >= 1 and color <= 8 and color == math.floor(color)
		never_slate = never_slate and color ~= 7 and color ~= 10
		if not seen[color] then
			seen[color] = true
			count += 1
		end
	end
	check("color: stable for a name", stable)
	check("color: always 1 to 8", in_range)
	check("color: slate (10) is only for the unknown project; 7 is never a default", never_slate and Model.color("") == 10)
	check("color: names spread over the seven colours", count == 7, tostring(count))
	check("color: case does not change it", Model.color("Ledger-App") == Model.color("ledger-app"))
end

-- reason labels and can_send ------------------------------------------------------------

do
	local kinds: { { string } } = {
		{ "dialog", "dialog" }, { "waiting", "waiting" }, { "failed", "failed" }, { "blocked", "blocked" }, { "asks", "asks" },
		{ "offers", "offers" }, { "done", "done" }, { "unsure", "unsure" }, { "finished", "finished" }, { "awaits", "awaits" }, { "not_taken", "not started" }, { "unanswered", "unanswered" },
	}
	for _, pair in kinds do
		local a = agent(1, "needs", "idle", NOW, { reason = { kind = pair[1], source = "rules" } })
		check("reason_label: " .. pair[1], Model.reason_label(a) == pair[2], tostring(Model.reason_label(a)))
	end
	local plain = agent(1, "idle", "idle", NOW, {})
	check("reason_label: no reason gives nil", Model.reason_label(plain) == nil)

	local with_progress = agent(5, "needs", "idle", NOW, {
		reason = { kind = "asks", source = "classifier", open_todos = 4 },
		progress = { done = 2, total = 6 },
	})
	check("reason_label: open to-dos with known progress", Model.reason_label(with_progress) == "asks · 4 of 6 to-dos open", tostring(Model.reason_label(with_progress)))
	local no_progress = agent(6, "needs", "idle", NOW, { reason = { kind = "offers", source = "classifier", open_todos = 2 } })
	check("reason_label: open to-dos without progress", Model.reason_label(no_progress) == "offers · 2 to-dos open", tostring(Model.reason_label(no_progress)))
	local one = agent(7, "needs", "idle", NOW, { reason = { kind = "done", source = "classifier", open_todos = 1 } })
	check("reason_label: one open to-do", Model.reason_label(one) == "done · 1 to-do open", tostring(Model.reason_label(one)))
	local none = agent(8, "needs", "idle", NOW, { reason = { kind = "done", source = "classifier", open_todos = 0 }, progress = { done = 3, total = 3 } })
	check("reason_label: no open to-dos adds nothing", Model.reason_label(none) == "done")
	local stale_progress = agent(9, "needs", "idle", NOW, { reason = { kind = "blocked", source = "classifier", open_todos = 5 }, progress = { done = 0, total = 3 } })
	check("reason_label: progress smaller than the open count is not used", Model.reason_label(stale_progress) == "blocked · 5 to-dos open", tostring(Model.reason_label(stale_progress)))
end

do
	local lanes: { C.Lane } = { "needs", "working", "idle" }
	local states: { C.State } = { "idle", "working", "waiting_input", "parked", "exited" }
	for _, lane in lanes do
		for _, state in states do
			-- An idle agent in the working lane is a crew member: it takes a reply too.
			local want = state == "working" or state == "idle"
			local a = agent(1, lane, state, NOW, {})
			check("can_send: " .. state .. " in " .. lane, Model.can_send(a) == want)
		end
	end
	local queued = agent(2, "needs", "idle", NOW, { reason = { kind = "asks", source = "classifier" } })
	check("can_send: a finished turn in the queue takes a reply", Model.can_send(queued))
	local member = agent(3, "working", "idle", NOW, { crew = 4, hidden_in_crew = true })
	check("can_send: a selected idle crew member takes a reply", Model.can_send(member))
	check("steers: only a working agent's reply needs a delivery mode", Model.steers(agent(4, "working", "working", NOW, {})) and not Model.steers(queued))
end

-- The quick actions in the settings (Contracts.read_actions, Contracts.action).
do
	local function shown(list: { C.QuickAction }): string
		local parts = {}
		for _, a in list do
			table.insert(parts, a.label .. "=" .. a.prompt .. "@" .. table.concat(a.when, ",") .. (if a.mode ~= nil then "/" .. a.mode else ""))
		end
		return table.concat(parts, "|")
	end
	local defaults = C.read_actions(nil)
	check("actions: no settings give the defaults", shown(defaults) == shown(C.ACTIONS) and #defaults == 18)
	defaults[1].label = "changed"
	check("actions: every read gives fresh tables", C.read_actions(nil)[1].label == "yes" and C.ACTIONS[1].label == "yes")
	local old_defaults = {
		quick = { { label = "yes", prompt = "yes" }, { label = "continue", prompt = "." }, { label = "explain", prompt = "/btw give a concise plain language explanation" }, { label = "", prompt = "" } },
		steers = { { label = "status?", prompt = "Give me a one-line status: what you are doing now and what is left." }, { label = "wrap up", prompt = "Wrap up: finish the step you are on, then stop and summarise what you did." }, { label = "", prompt = "" } },
	}
	check("actions: 0.90.0's slots left at their defaults give the new defaults", shown(C.read_actions(old_defaults)) == shown(C.ACTIONS))
	local custom = C.read_actions({
		quick = { { label = "yes", prompt = "yes" }, { label = "ship it", prompt = "Ship it." }, { label = "", prompt = "" }, { label = "continue", prompt = "go on" } },
		steers = { { label = "pause", prompt = "Pause after this step." }, { label = "wrap up", prompt = "Wrap up: finish the step you are on, then stop and summarise what you did." }, { label = "", prompt = "" } },
	})
	check("actions: a changed slot follows the defaults, a quick reply on any turn and a steer chip while it works; a default's label is not taken twice",
		shown(custom) == shown(C.ACTIONS) .. "|ship it=Ship it.@turn|pause=Pause after this step.@working", shown(custom))
	local list = C.read_actions({ actions = {
		{ label = " ok ", prompt = "", when = { "working", "nope", "asks", "asks" } },
		{ label = "", prompt = " go on ", when = {}, mode = "after" },
		{ label = "", prompt = "" },
		{ label = 7, prompt = "x" },
		{ label = "later", prompt = "Then test.", when = { "working" }, mode = "soon" },
	}, actions_rev = C.ACTIONS_REV })
	check("actions: a list is read as typed: trimmed, a label alone sends itself, a prompt alone labels itself, states known and in the settings' order, an empty or broken entry left out, a mode only `after`",
		shown(list) == "ok=ok@asks,working|go on=go on@/after|later=Then test.@working", shown(list))
	check("actions: an empty list stays empty (the user removed them all)", #C.read_actions({ actions = {}, actions_rev = C.ACTIONS_REV, quick = old_defaults.quick }) == 0)
	local long = C.action(string.rep("é", 40), string.rep("x", 700)) :: C.QuickAction
	check("actions: label and prompt are cut to their limits", utf8.len(long.label) == C.LIMIT.action_label and #long.prompt == C.LIMIT.action_prompt)
	check("actions: two empty texts make no action", C.action(" ", "\n") == nil)
	local many = {}
	for i = 1, C.LIMIT.actions + 5 do
		table.insert(many, { label = "a" .. i, prompt = "p", when = { "turn" } })
	end
	check("actions: at most LIMIT.actions are read", #C.read_actions({ actions = many }) == C.LIMIT.actions)
	local function labels(l: { C.QuickAction }): string
		local out = {}
		for _, a in l do table.insert(out, a.label) end
		return table.concat(out, "|")
	end
	local saved_095 = { actions = {
		{ label = "Yes", prompt = "yes", when = { "asks" } },
		{ label = "nope", prompt = "No, do not do that. Tell me in two sentences what you would do instead.", when = { "asks" } },
		{ label = "ship it", prompt = "Ship it.", when = { "turn" } },
	} }
	check("actions: a list saved before revision 2 gets the pick buttons once, after its no (found by its prompt), its own lines kept",
		labels(C.read_actions(saved_095)) == "Yes|nope|decide|advise|review|show|ship|next?|ship it", labels(C.read_actions(saved_095)))
	check("actions: a list without the defaults before them gets them at the end", labels(C.read_actions({ actions = { { label = "go", prompt = "go" } } })) == "go|decide|advise|review|show|ship|next?")
	check("actions: a list at this revision keeps a removed default removed",
		labels(C.read_actions({ actions = saved_095.actions, actions_rev = C.ACTIONS_REV })) == "Yes|nope|ship it")
	check("actions: a list that has a new default's button text already gets no second one",
		labels(C.read_actions({ actions = { { label = "Decide", prompt = "pick for me" } } })) == "Decide|advise|review|show|ship|next?")
	-- Revision 3: unedited defaults take their new button text, prompt and
	-- states, unedited continue and recap go last, review comes after keep
	-- going; edits stay. `rev2` builds a revision 2 default by its old text.
	local NOW: { [string]: string } = { ["you decide"] = "decide", ["advise me"] = "advise", ["work through it"] = "unblock", simplify = "explain", ["then test"] = "test" }
	local function rev2(label: string, when: { string }?, prompt: string?): C.QuickAction
		for _, d in C.ACTIONS do
			if d.label == (NOW[label] or label) then
				return { label = label, prompt = prompt or d.prompt, when = when or table.clone(d.when), mode = d.mode }
			end
		end
		error(label)
	end
	local saved_rev2 = { actions_rev = 2, actions = {
		rev2("yes"),
		rev2("you decide", { "choice" }, "You decide: pick the option you recommend and go ahead."),
		rev2("keep going"),
		rev2("continue"),
		rev2("retry"),
		rev2("simplify", { "asks", "long" }, "/btw explain it plainly."),
		rev2("recap", { "turn", "working" }),
		{ label = "ship it", prompt = "Ship it.", when = { "turn" } },
	} }
	local migrated = C.read_actions(saved_rev2)
	local by: { [string]: C.QuickAction } = {}
	for _, a in migrated do by[a.label] = a end
	check("actions: a revision 2 list moves its unedited fallbacks last and gets the report actions after keep going",
		labels(migrated) == "yes|decide|keep going|review|show|ship|next?|retry|simplify|ship it|continue|recap", labels(migrated))
	check("actions: a revision 2 list's unedited defaults take the new text and states, an edited one stays as it was",
		by.decide.prompt == C.ACTIONS[3].prompt and table.concat(by.decide.when, ",") == "choice,open"
		and table.concat(by.recap.when, ",") == "turn"
		and by.simplify.prompt == "/btw explain it plainly." and table.concat(by.simplify.when, ",") == "asks,long")
	local renamed = C.read_actions({ actions_rev = 2, actions = { rev2("advise me"), rev2("work through it", { "blocked", "failed" }), rev2("then test") } })
	check("actions: unedited revision 2 defaults take their shorter button text, a mode included",
		labels(renamed) == "advise|unblock|review|show|ship|next?|test" and renamed[7].mode == "after", labels(renamed))
	local clash = C.read_actions({ actions_rev = 2, actions = { rev2("then test"), { label = "test", prompt = "Run the tests.", when = { "working" } } } })
	check("actions: a default whose new button text your own action has keeps its old text, so no two buttons share a name",
		labels(clash) == "review|show|ship|next?|then test|test", labels(clash))
	local edited_continue = C.read_actions({ actions_rev = 2, actions = { { label = "continue", prompt = "go on", when = { "turn" } }, rev2("yes") } })
	check("actions: an edited continue keeps its place", labels(edited_continue) == "continue|yes|review|show|ship|next?", labels(edited_continue))
	local custom_recap = C.read_actions({ actions_rev = 2, actions = { { label = "recap", prompt = rev2("recap").prompt, when = { "turn" } }, rev2("yes") } })
	check("actions: a recap already edited to any turn alone keeps its place", labels(custom_recap) == "recap|yes|review|show|ship|next?", labels(custom_recap))
	local own_ship = C.read_actions({ actions_rev = 2, actions = { { label = "SHIP", prompt = "Ship.", when = { "done" } }, rev2("yes"), rev2("keep going") } })
	check("actions: a list with its own ship higher up keeps the new report actions in their order", labels(own_ship) == "SHIP|yes|keep going|review|show|next?", labels(own_ship))
	local only_continue = C.read_actions({ actions_rev = 2, actions = { { label = "mine", prompt = "Mine.", when = { "turn" } }, rev2("continue") } })
	check("actions: with no default before them, the new actions go before an unedited continue, so ⌃1 is not continue",
		labels(only_continue) == "mine|review|show|ship|next?|continue", labels(only_continue))
end

-- A classified reason (0.71.0): requests read with their limits, the label of its
-- main request's group and the quiet count.
do
	local function reason_of(requests: any): any
		local raw: any = clone(sample.list)
		raw.agents[1].reason = { kind = "asks", source = "classifier", need = "Which?", requests = requests }
		local parsed = Model.read(raw)
		return parsed ~= nil and parsed.agents[1] or nil
	end
	local agent = reason_of({ { quote = "Run it.", kind = "run" }, { quote = "Which?", kind = "decide" }, { quote = "Name it.", kind = "inform" } })
	check("read: a classified reason keeps its requests in the agent's order", agent ~= nil and agent.reason ~= nil and agent.reason.source == "classifier" and #agent.reason.requests == 3 and agent.reason.requests[1].quote == "Run it." and agent.reason.requests[2].kind == "decide")
	check("label: the main request's group, not asks", Model.reason_label(agent) == "decide")
	check("more: the other asks besides the main request; a step never counts", Model.more_requests(agent) == 1)
	check("more: an ask with no words is no other ask, and the main request never counts, whatever its words",
		Model.more_requests(reason_of({ { quote = "", kind = "decide" }, { quote = "Name it.", kind = "inform" } })) == 1
			and Model.more_requests(reason_of({ { quote = "Which?", kind = "decide" }, { quote = "", kind = "inform" } })) == 0)
	agent = reason_of({ { quote = "Run it.", kind = "run" } })
	check("one request: nothing more", Model.more_requests(agent) == 0 and Model.reason_label(agent) == "do")
	check("an unknown kind or a bad entry is dropped", #reason_of({ { quote = "x", kind = "magic" }, { quote = 5, kind = "run" }, "nope", { quote = "Fine.", kind = "run" } }).reason.requests == 1)
	check("requests of no use leave a plain asks reason", reason_of({ { quote = "x", kind = "magic" } }).reason.requests == nil and Model.reason_label(reason_of({})) == "asks" and Model.more_requests(reason_of({})) == 0)
	local many = {}
	for i = 1, C.LIMIT.requests + 4 do
		table.insert(many, { quote = "Step " .. i, kind = "run" })
	end
	check("at most LIMIT.requests are kept", #reason_of(many).reason.requests == C.LIMIT.requests)
	local long = reason_of({ { quote = string.rep("é", C.LIMIT.need + 40), kind = "decide" } })
	check("a quote is cut at LIMIT.need characters, not in the middle of one", utf8.len(long.reason.requests[1].quote) == C.LIMIT.need)
	local rules = clone(sample.list)
	local plain = Model.read(rules)
	check("a reason from the rules or a signal keeps today's label", plain ~= nil and Model.reason_label(plain.agents[1]) == "dialog" and Model.more_requests(plain.agents[1]) == 0)
	local back: any = clone(sample.list)
	back.agents[1].reason = { kind = "asks", source = "classifier", need = "See my last message.", requests = { { quote = "See my last message.", kind = "decide" } },
		earlier = { at = 50, requests = { { quote = "Write the ADR?", kind = "decide" }, { quote = "x", kind = "magic" }, { quote = "Push it?", kind = "change" } } } }
	local reminded = Model.read(back)
	local earlier = if reminded ~= nil then Model.earlier_requests(reminded.agents[1]) else {}
	check("read: a reminder keeps the earlier requests, unknown kinds dropped, each with its group", #earlier == 2 and earlier[1].group == "decide" and earlier[1].quote == "Write the ADR?" and earlier[2].group == "step"
		and reminded ~= nil and reminded.agents[1].reason.earlier.at == 50)
	back.agents[1].reason.earlier = { at = 50, requests = { { quote = "x", kind = "magic" } } }
	local none = Model.read(back)
	check("read: earlier requests of no use are dropped", none ~= nil and none.agents[1].reason.earlier == nil and #Model.earlier_requests(none.agents[1]) == 0)
end

-- The projects' logo paths in the settings (Contracts.read_logos).
do
	local function shown(logos: { [string]: string }): string
		local parts = {}
		for name, path in logos do
			table.insert(parts, name .. "=" .. path)
		end
		table.sort(parts)
		return table.concat(parts, "|")
	end
	check("logos: no value gives none", next(C.read_logos(nil)) == nil and next(C.read_logos("x")) == nil)
	check("logos: names and paths are kept, the paths trimmed", shown(C.read_logos({ rumen = " ~/r.png ", ["orbit-maps"] = "/i.png" })) == "orbit-maps=/i.png|rumen=~/r.png")
	check("logos: an empty path, a name that is not a string or a path that is not one is dropped", shown(C.read_logos({ a = "  ", [1] = "/x.png", b = 7, c = "/c.png" })) == "c=/c.png")
	check("logos: a path over the limit is dropped", next(C.read_logos({ a = "/" .. string.rep("x", C.LIMIT.logo_path) })) == nil)
	local many = {}
	for i = 1, C.LIMIT.logos + 3 do
		many[string.format("p%03d", i)] = "/x.png"
	end
	local kept = C.read_logos(many)
	local count = 0
	for _ in kept do
		count += 1
	end
	check("logos: at most the limit, the same ones by name", count == C.LIMIT.logos and kept.p001 ~= nil and kept[string.format("p%03d", C.LIMIT.logos + 1)] == nil)
end

do
	local names = C.read_display_names({ one = "  First  ", two = "Deux", blank = " ", bad = 42 })
	local settings: any = { display_names = names }
	check("display names: valid names survive independently", C.project_label(settings, "one") == "First" and C.project_label(settings, "two") == "Deux")
	check("display names: missing or invalid labels use the canonical name", C.project_label(nil, "one") == "one" and C.project_label(settings, "blank") == "blank" and names.bad == nil)
	local full = string.rep("é", C.LIMIT.display_name)
	check("display names: limit counts Unicode code points", C.display_name(full) == full and C.display_name(full .. "é") == nil)
	check("display names: reject embedded controls and invalid UTF-8", C.display_name("a\nb") == nil and C.display_name("\255") == nil)
	names.one = nil
	settings.display_names = C.read_display_names(names)
	check("display names: a reset preserves the other project on reload", C.project_label(settings, "one") == "one" and C.project_label(settings, "two") == "Deux")
end

do
	local Mark = require("../lib/project_mark")
	local settings: any = {}
	C.read_appearance_maps(settings, {
		logos = { legacy = " ~/legacy ", chosen = "relative/asset", bad = "one\ntwo" },
		mark_kinds = { chosen = "initial", invalid = "image", array = {} },
		mark_icons = { chosen = "terminal", invalid = "Terminal", number = 7 },
	})
	check("appearance: a legacy path means File; missing paths mean Initial",
		Mark.kind(settings, "legacy") == "file" and Mark.kind(settings, "new") == "initial")
	check("appearance: an explicit Initial keeps an inactive icon and path",
		Mark.kind(settings, "chosen") == "initial" and settings.mark_icons.chosen == "terminal" and settings.logos.chosen == "relative/asset")
	check("appearance: invalid stored values do not become mark choices",
		settings.mark_kinds.invalid == nil and settings.mark_kinds.array == nil
		and settings.mark_icons.invalid == nil and settings.mark_icons.number == nil and settings.logos.bad == nil)

	local edit: any = { project = "chosen", label = "  🐦 New  ", kind = "icon", icon = "flask", path = "  ~/remember  ", color = 8 }
	local change = assert(C.appearance(settings, edit))
	check("appearance: validation normalizes a copy without editing the settings",
		change.label == "🐦 New" and change.path == "~/remember" and edit.path == "  ~/remember  " and not C.has_appearance(settings, change))
	C.apply_appearance(settings, change)
	check("appearance: effective settings retain inactive fields and the other project",
		C.has_appearance(settings, change) and settings.logos.legacy == "~/legacy" and Mark.kind(settings, "chosen") == "icon")
	check("appearance: no project key refuses an edit", C.appearance(settings, { label = "New" }) == nil)
	local rename = assert(C.appearance(settings, { project = "chosen", label = "Title only" }))
	C.apply_appearance(settings, rename)
	check("appearance: omitted fields neither change nor participate in confirmation", rename.kind == nil and rename.color == nil
		and settings.mark_kinds.chosen == "icon" and settings.logos.chosen == "~/remember" and settings.colors.chosen == 8
		and C.has_appearance({ display_names = { chosen = "Title only" } }, rename))
	check("appearance: a new File choice must identify the previewed path, even when it was remembered",
		C.appearance(settings, { project = "chosen", kind = "file" }) == nil)
	local file = assert(C.appearance(settings, { project = "chosen", kind = "file", path = "~/remember" }))
	C.apply_appearance(settings, file)
	check("appearance: File can reuse a stored path but cannot clear it without changing kind",
		settings.logos.chosen == "~/remember" and C.appearance(settings, { project = "chosen", path = "" }) == nil)
	check("appearance: cannot activate File without a saved path", C.appearance(settings, { project = "new", kind = "file" }) == nil)
	check("appearance: a title edit need not repair an unrelated missing file",
		C.appearance({ mark_kinds = { chosen = "file" } }, { project = "chosen", label = "Other" }) ~= nil)
	local invalid: { { any } } = {
		{ "project", "" }, { "project", "a\0b" }, { "project", string.rep("x", C.LIMIT.project_key + 1) },
		{ "label", "a\nb" }, { "label", "\255" }, { "label", string.rep("é", C.LIMIT.display_name + 1) },
		{ "kind", "Icon" }, { "icon", "made-up" }, { "color", 0 }, { "color", 13 }, { "color", 1.5 },
		{ "path", "x\0y" }, { "path", "\255" }, { "path", string.rep("é", C.LIMIT.logo_path // 2 + 1) },
	}
	for _, test in invalid do
		local bad = table.clone(edit)
		bad[test[1]] = test[2]
		check("appearance: invalid " .. test[1] .. " refuses the edit", C.appearance(settings, bad) == nil)
	end
	edit.kind, edit.path = "file", ""
	check("appearance: File needs a path", C.appearance(settings, edit) == nil)
	edit.kind, edit.label = "initial", "chosen"
	local reset = assert(C.appearance(settings, edit))
	C.apply_appearance(settings, reset)
	check("appearance: the canonical title and empty path remove only those overrides",
		settings.display_names.chosen == nil and settings.logos.chosen == nil and settings.mark_icons.chosen == "flask" and settings.colors.chosen == 8)

	-- Every map enforces its own bound, including legacy maps with no kinds.
	edit.project, edit.label, edit.path = "new", "New title", "/new.png"
	local values: { [string]: any } = { display_names = "Other", mark_kinds = "file", mark_icons = "book", colors = 1, logos = "/old.png" }
	for key, value in values do
		local limit = if key == "logos" then C.LIMIT.logos else C.LIMIT.marks
		local many = {}
		for i = 1, limit + 1 do many[string.format("p%03d", i)] = value end
		C.read_appearance_maps(settings, { [key] = many })
		local last = string.format("p%03d", limit + 1)
		check("appearance: " .. key .. " reads only the first valid keys by name", settings[key].p001 == value and settings[key][last] == nil)
		edit.project = "new"
		check("appearance: a full " .. key .. " cannot evict another project", C.appearance(settings, edit) == nil)
		local unrelated: any = { project = "new" }
		if key == "display_names" then unrelated.color = 2 else unrelated.label = "New" end
		check("appearance: a full " .. key .. " permits independent changes", C.appearance(settings, unrelated) ~= nil)
		edit.project = "p001"
		check("appearance: a full " .. key .. " still accepts edits to its existing project", C.appearance(settings, edit) ~= nil)
	end
end

T.done()
