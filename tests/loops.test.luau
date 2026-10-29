-- Run with: luau tests/loops.test.luau
-- Replays the synthetic ping-pong pair (tests/samples/transcripts/pingpong_*)
-- in time order through Transcript.parse, radar.pairs and radar.attention, the
-- way the host and the window feed them, and checks the loop rule (plan 3.10,
-- acceptance 14): a member that waits on a partner that works or holds the turn
-- is never in the queue; a turn that ends without a handoff puts that agent in
-- it with the partner waiting on it; crossed idle members are `loop_stopped`
-- (in the queue) only after TIME.loop_stall_s.
local C = require("../lib/contracts")
local Transcript = require("../lib/transcript")
local radar = require("../radar")
local json = require("./helpers/json")

local driver_sample = require("./samples/transcripts/pingpong_driver")
local worker_sample = require("./samples/transcripts/pingpong_worker")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

-- 2026-10-29T00:00:00Z
local BASE = 1793232000
local function at(h: number, m: number, s: number): number
	return BASE + h * 3600 + m * 60 + s
end

local DRIVER, WORKER = 41, 42
local NAMES: { [number]: string } = { [DRIVER] = "PLAN: ledger-app planner", [WORKER] = "BUILD: ledger-app worker" }

type Event = { t: number, pane: number, order: number, entry: any }

-- The entries of both transcripts in time order (the time is the entry's own
-- ISO time; ties go to the driver).
local function events(): { Event }
	local out: { Event } = {}
	for pane, text in { [DRIVER] = driver_sample, [WORKER] = worker_sample } do
		local order = 0
		for line in string.gmatch(text, "[^\n]+") do
			local entry = json.decode(line)
			local h, m, s = string.match(entry.timestamp, "T(%d+):(%d+):(%d+)")
			order += 1
			table.insert(out, { t = at(tonumber(h) :: number, tonumber(m) :: number, tonumber(s) :: number), pane = pane, order = order, entry = entry })
		end
	end
	table.sort(out, function(a: Event, b: Event): boolean
		if a.t ~= b.t then
			return a.t < b.t
		end
		if a.pane ~= b.pane then
			return a.pane < b.pane
		end
		return a.order < b.order
	end)
	return out
end

type Model = {
	facts: { [number]: C.TurnFacts },
	state: { [number]: string },
	since: { [number]: number },
	from: { [number]: string? },
}

local function new_model(): Model
	return {
		facts = {},
		state = { [DRIVER] = "idle", [WORKER] = "idle" },
		since = { [DRIVER] = at(8, 0, 0), [WORKER] = at(8, 0, 0) },
		from = {},
	}
end

-- What the host and the window do with one new entry: the host folds it into
-- the pane's facts; the window sees a prompt as the agent working and a turn
-- end as it going idle.
local function apply(model: Model, event: Event)
	local pane = event.pane
	local before = if model.facts[pane] ~= nil then model.facts[pane].turn else nil
	model.facts[pane] = Transcript.parse(pane, { event.entry }, model.facts[pane], event.t)
	local message = event.entry.message
	if message.role == "user" and message.synthetic ~= true and message.attribution ~= "agent" then
		if model.state[pane] ~= "working" then
			model.from[pane] = model.state[pane]
			model.state[pane] = "working"
			model.since[pane] = event.t
		end
	elseif model.facts[pane].turn ~= before then
		model.from[pane] = "working"
		model.state[pane] = "idle"
		model.since[pane] = event.t
	end
end

-- `blind` leaves out the handoffs, as when the transcripts cannot be read: the
-- prompt prefix and the titles are all the window has.
local function agents(model: Model, blind: boolean): { radar.Agent }
	local out: { radar.Agent } = {}
	for _, pane in { DRIVER, WORKER } do
		local facts = model.facts[pane]
		table.insert(out, {
			pane = pane,
			state = model.state[pane],
			name = NAMES[pane],
			project = "ledger-app",
			cwd = "/Users/sam/dev/ledger-app",
			since = model.since[pane],
			from = model.from[pane],
			focused = false,
			alert = false,
			handoff = if facts ~= nil and not blind then facts.handoff else nil,
			handoffs = if facts ~= nil and not blind then facts.handoffs else nil,
			prompt_from = if facts ~= nil then facts.prompt_from else nil,
		})
	end
	return out
end

type Snapshot = { by_pane: { [number]: radar.Agent }, queue: { number } }

local function snapshot(model: Model, now: number, blind: boolean): Snapshot
	local list = agents(model, blind)
	radar.pairs(list, now)
	local queue: { number } = {}
	for _, agent in radar.attention(list, now) do
		table.insert(queue, agent.pane)
	end
	local by_pane: { [number]: radar.Agent } = {}
	for _, agent in list do
		by_pane[agent.pane] = agent
	end
	return { by_pane = by_pane, queue = queue }
end

local function in_queue(snap: Snapshot, pane: number): boolean
	return table.find(snap.queue, pane) ~= nil
end

-- What must hold at every step, whatever the time.
local function invariants(snap: Snapshot, now: number, label: string): string?
	for _, pane in snap.queue do
		local agent = snap.by_pane[pane]
		if agent.waiting_on ~= nil then
			return label .. ": a waiting agent is in the queue (" .. pane .. ")"
		end
	end
	for pane, agent in snap.by_pane do
		local handoff = agent.handoff
		local partner = if handoff ~= nil then snap.by_pane[handoff.to] else nil
		if agent.state == "idle" and partner ~= nil and partner ~= agent and (partner.state == "working" or partner.state == "waiting_input") and in_queue(snap, pane) then
			return label .. ": " .. pane .. " is in the queue while its partner works"
		end
		if agent.loop_stopped == true and not in_queue(snap, pane) then
			return label .. ": a loop-stopped agent is not in the queue (" .. pane .. ")"
		end
	end
	return nil
end

type Checkpoint = { t: number, name: string, check: (Snapshot) -> (boolean, string?) }

local function queue_is(snap: Snapshot, want: { number }): (boolean, string?)
	local got = table.clone(snap.queue)
	table.sort(got)
	local expected = table.clone(want)
	table.sort(expected)
	return table.concat(got, ",") == table.concat(expected, ","), "queue " .. table.concat(snap.queue, ",")
end

local STALL = C.TIME.loop_stall_s
local CROSSED_AT = at(9, 20, 35) -- the newest of the two crossed handoffs

local checkpoints: { Checkpoint } = {
	{
		t = at(9, 0, 10),
		name = "the planner works on the user's prompt; the worker never worked",
		check = function(snap)
			return queue_is(snap, {})
		end,
	},
	{
		t = at(9, 0, 30),
		name = "the planner handed work and ended its turn; the worker works: the planner waits on it",
		check = function(snap)
			local ok, detail = queue_is(snap, {})
			return ok and snap.by_pane[DRIVER].waiting_on == WORKER and snap.by_pane[WORKER].state == "working", detail
		end,
	},
	{
		t = at(9, 2, 3),
		name = "both work",
		check = function(snap)
			return queue_is(snap, {})
		end,
	},
	{
		t = at(9, 2, 10),
		name = "the worker replied and ended its turn; the planner works: the worker waits on it",
		check = function(snap)
			local ok, detail = queue_is(snap, {})
			return ok and snap.by_pane[WORKER].waiting_on == DRIVER and snap.by_pane[DRIVER].prompt_from == "BUILD", detail
		end,
	},
	{
		t = at(9, 4, 15),
		name = "the planner's turn ended three seconds before the worker's prompt: it still waits",
		check = function(snap)
			local ok, detail = queue_is(snap, {})
			return ok and snap.by_pane[DRIVER].waiting_on == WORKER and snap.by_pane[DRIVER].loop_stopped == nil, detail
		end,
	},
	{
		t = at(9, 4, 20),
		name = "the worker took the prompt",
		check = function(snap)
			local ok, detail = queue_is(snap, {})
			return ok and snap.by_pane[DRIVER].waiting_on == WORKER and snap.by_pane[WORKER].state == "working", detail
		end,
	},
	{
		t = at(9, 5, 10),
		name = "the worker replied again: it waits on the working planner",
		check = function(snap)
			local ok, detail = queue_is(snap, {})
			return ok and snap.by_pane[WORKER].waiting_on == DRIVER, detail
		end,
	},
	{
		t = at(9, 5, 41),
		name = "the planner's turn ended without a handoff: it needs the user, the worker waits on it",
		check = function(snap)
			local ok, detail = queue_is(snap, { DRIVER })
			local driver, worker = snap.by_pane[DRIVER], snap.by_pane[WORKER]
			return ok and driver.waiting_on == nil and driver.handoff == nil and worker.waiting_on == DRIVER and worker.state == "idle", detail
		end,
	},
	{
		t = at(9, 19, 59),
		name = "still so after fourteen minutes: the worker never enters the queue on its own",
		check = function(snap)
			local ok, detail = queue_is(snap, { DRIVER })
			return ok and snap.by_pane[WORKER].waiting_on == DRIVER and snap.by_pane[WORKER].loop_stopped == nil, detail
		end,
	},
	{
		t = at(9, 20, 10),
		name = "The user answered the planner: it works, the worker waits",
		check = function(snap)
			local ok, detail = queue_is(snap, {})
			return ok and snap.by_pane[WORKER].waiting_on == DRIVER and snap.by_pane[DRIVER].prompt_from == nil, detail
		end,
	},
	{
		t = at(9, 20, 44),
		name = "the worker replied and ended while the planner still works",
		check = function(snap)
			local ok, detail = queue_is(snap, {})
			return ok and snap.by_pane[WORKER].waiting_on == DRIVER and snap.by_pane[WORKER].handoff ~= nil and snap.by_pane[WORKER].handoff.to == DRIVER, detail
		end,
	},
	{
		t = at(9, 20, 46),
		name = "crossed stop: both idle with handoffs to each other, younger than the stall time: both wait",
		check = function(snap)
			local ok, detail = queue_is(snap, {})
			local driver, worker = snap.by_pane[DRIVER], snap.by_pane[WORKER]
			return ok and driver.waiting_on == WORKER and worker.waiting_on == DRIVER and driver.loop_stopped == nil and worker.loop_stopped == nil, detail
		end,
	},
	{
		t = CROSSED_AT + STALL - 1,
		name = "one second before the stall time the crossed members still wait",
		check = function(snap)
			return queue_is(snap, {})
		end,
	},
	{
		t = CROSSED_AT + STALL,
		name = "at the stall time both are loop-stopped and in the queue",
		check = function(snap)
			local ok, detail = queue_is(snap, { DRIVER, WORKER })
			local driver, worker = snap.by_pane[DRIVER], snap.by_pane[WORKER]
			return ok and driver.loop_stopped == true and worker.loop_stopped == true and driver.waiting_on == nil and worker.waiting_on == nil, detail
		end,
	},
	{
		t = CROSSED_AT + STALL + 600,
		name = "and they stay in the queue",
		check = function(snap)
			return queue_is(snap, { DRIVER, WORKER })
		end,
	},
}

local function replay(blind: boolean, list: { Checkpoint }, label: string): Model
	local model = new_model()
	local next_checkpoint = 1
	local function run_until(limit: number)
		while next_checkpoint <= #list and list[next_checkpoint].t < limit do
			local cp = list[next_checkpoint]
			next_checkpoint += 1
			local snap = snapshot(model, cp.t, blind)
			local ok, detail = cp.check(snap)
			check(label .. ": " .. cp.name, ok, detail)
			local broken = invariants(snap, cp.t, cp.name)
			check(label .. ": invariants at " .. cp.name, broken == nil, broken)
		end
	end
	local broken_steps = 0
	local first_broken: string? = nil
	for _, event in events() do
		run_until(event.t)
		apply(model, event)
		local broken = invariants(snapshot(model, event.t, blind), event.t, label .. " after entry at " .. event.t)
		if broken ~= nil then
			broken_steps += 1
			first_broken = first_broken or broken
		end
	end
	run_until(math.huge)
	check(label .. ": the invariants hold after every entry", broken_steps == 0, first_broken)
	return model
end

local model = replay(false, checkpoints, "replay")

-- What the host's facts hold at the end of the replay.
do
	local driver, worker = model.facts[DRIVER], model.facts[WORKER]
	check("facts: the planner's handoffs of the hour, newest last", driver.handoffs ~= nil and #driver.handoffs == 4 and driver.handoffs[1] == at(9, 0, 20) and driver.handoffs[4] == at(9, 20, 30), tostring(driver.handoffs and #driver.handoffs))
	check("facts: the planner's last handoff goes to the worker", driver.handoff ~= nil and driver.handoff.to == WORKER and driver.handoff.at == at(9, 20, 30))
	check("facts: the worker's last handoff goes to the planner", worker.handoff ~= nil and worker.handoff.to == DRIVER and worker.handoff.at == at(9, 20, 35))
	check("facts: the worker's prompts name the planner's tag", worker.prompt_from == "PLAN")
	check("facts: the turns ended", driver.turn == "d020" and worker.turn == "w024")
end

-- Without handoffs (transcripts unreadable) the prompt prefix and the titles
-- still hold the waiting member out of the queue while the driver works.
do
	local blind_checks: { Checkpoint } = {
		{
			t = at(9, 2, 10),
			name = "the worker's prompts name PLAN and the planner works: it waits on the planner",
			check = function(snap)
				local ok, detail = queue_is(snap, {})
				return ok and snap.by_pane[WORKER].waiting_on == DRIVER, detail
			end,
		},
		{
			t = at(9, 20, 44),
			name = "the planner works again: the worker still waits",
			check = function(snap)
				local ok, detail = queue_is(snap, {})
				return ok and snap.by_pane[WORKER].waiting_on == DRIVER, detail
			end,
		},
	}
	replay(true, blind_checks, "prefix only")
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
