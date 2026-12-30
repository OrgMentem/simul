--!strict
-- Open messages, placement, and crew projection. No Tern or fixture dependency.
local C = require("./contracts")
local Kv = require("./kv")
local Primary = require("./primary")
local Feed = require("./feed")
local L = { GRACE = 60, KEEP = 86400, SAME_TURN = 1 }
-- `delivered`: the sender's receipt says the receiver's turn took it (Hand.delivered).
-- `moved`: Links.move carried the edge to a pane an agent moved to.
-- `from_session`, `to_session`: the omp sessions that had the message.
export type SavedEdge = C.Edge & { from_turn: number?, to_turn: number?, queued_turn: number?, conversation: boolean?, root: number?, delivered: boolean?, moved: boolean?,
	from_session: string?, to_session: string? }
export type Placement = { lane: C.Lane, under: number?, kind: C.ReasonKind?, target: number? }
type Agents = { [number]: C.Agent }

local function live(a: C.Agent?): boolean
	return a ~= nil and a.state ~= "exited" and a.state ~= "parked"
end
local function busy(a: C.Agent): boolean
	return a.state == "working" or a.state == "waiting_input"
end
-- The open agent that stands for a child's parent `session`, never the pane
-- `but` itself. A parked one runs on, out of every tab: only an exited one is
-- closed.
function L.lead_of(agents: any, session: string, but: number): C.Agent?
	return C.stands_for(agents, session, function(o) return o.pane ~= but and o.state ~= "exited" end)
end
local function kind(a: C.Agent): string?
	return if a.reason then a.reason.kind else nil
end
local function tag(a: C.Agent): string?
	return string.match(a.title, "([A-Z0-9_%-]+): ")
end
local function returned(a: C.Agent, to: number, at: number, id: string?): boolean
	for _, hand in a.hands or {} do
		if hand.to == to and (if id then hand.reply_to == id else hand.at >= at) then return true end
	end
	return false
end

-- A prefix identifies a sender even after a queued message waited for a turn.
-- Without one, the most recent incoming message identifies the receiving turn.
local function origin(a: C.Agent, agents: Agents, edges: { SavedEdge }): number?
	if a.start_irc ~= nil then return nil end
	if a.prompt_env then return a.prompt_env.from_pane end
	if a.prompt_sender ~= nil then return a.prompt_sender end
	local best: SavedEdge? = nil
	for _, e in edges do
		local sender = agents[e.from]
		if e.id == nil and e.to == a.pane and sender and a.turn_started and e.at <= a.turn_started
			and (a.prompt_from == nil or (tag(sender) ~= nil and string.lower(tag(sender) :: string) == string.lower(a.prompt_from)))
			and (e.to_turn == nil or e.to_turn == a.turn_started)
			and (a.prompt_from ~= nil or e.to_turn == a.turn_started or a.turn_started - e.at <= 5
				or (e.queued_turn ~= nil and a.turn_started > e.queued_turn))
			and (best == nil or e.at > best.at) then best = e end
	end
	return if best then best.from else nil
end

-- `e` began `receiver`'s turn: the prompt's envelope names it. Only that makes
-- `e.from` the turn's sender (`origin`, the driver in `place_all`).
local function delivered(e: SavedEdge, receiver: C.Agent): boolean
	local env = receiver.prompt_env
	return env ~= nil and env.id == e.id and env.from_pane == e.from
end

-- The envelope of message `id` from pane `from` that `receiver` took: the
-- prompt that began its turn, or a message that turn took as a steer while it
-- ran (TurnFacts.steers). Nil when it took neither.
local function took(receiver: C.Agent, id: string?, from: number): C.PromptEnv?
	local env = receiver.prompt_env
	if env ~= nil and env.id == id and env.from_pane == from then return env end
	for _, steer in receiver.steers or {} do
		if steer.id == id and steer.from_pane == from then return steer end
	end
	return nil
end

-- The request a turn works on, and whether that is known: the writer's `task`
-- (the prompt's own request, the one that an answered question of the agent
-- was about, or a later one in the turn that its report answered), else the
-- prompt's own when it expects a reply. A prompt that expects no reply
-- carries no request (nil, known) when it answers nothing, or when it
-- answers a hand of the agent that asked nothing (`re_question` false: the
-- lead's follow-up to the agent's report). A turn that answers a question
-- with no `task` (that request had its reply, or a transcript read or an
-- older writer cannot say which hand the prompt answers) is unknown.
local function request_of(env: C.PromptEnv?, task: string?, re_question: boolean?): (string?, boolean)
	if env == nil then return nil, false end
	if task ~= nil then return task, true end
	if env.expects_reply then return env.id, true end
	return nil, env.reply_to == nil or re_question == false
end
local function request(a: C.Agent): (string?, boolean)
	local want, known = request_of(a.prompt_env, a.task, a.re_question)
	-- The answer to a question that came after the report (L.prepare).
	if not known and a.settled then return nil, true end
	return want, known
end

-- Whether `hand`, sent to the turn's sender, reports on request `want`: a
-- reply to it, or, when the turn works on no request, a reply or a message
-- that asks nothing (the automatic report of such a turn names no request,
-- omp/FEED.md §4.3). A question is no report there, even with a `re:`.
local function reports_on(hand: { reply_to: string?, expects_reply: boolean? }, want: string?): boolean
	if want ~= nil then return hand.reply_to == want end
	return hand.expects_reply ~= true and (hand.reply_to ~= nil or hand.expects_reply == false)
end

-- A replay can omit the automatic report from the worker's hands. Only a
-- retained report from this turn to its sender can stand in for that hand.
local function turn_report(e: SavedEdge, a: C.Agent, want: string?): boolean
	return e.id ~= nil and e.to == a.prompt_sender and not e.awaits
		and e.from_turn ~= nil and a.turn_started ~= nil and math.abs(e.from_turn - a.turn_started) < L.SAME_TURN
		and e.at >= a.turn_started and reports_on(e, want)
end

-- A shell message has no envelope. A later turn can be evidence
-- it arrived, except when omp names a native message as the opener.
local function shell_delivered(a: C.Agent, at: number): boolean
	return a.start_irc == nil and a.turn_started ~= nil and a.turn_started >= at
end

-- Whether the dismissal of `s` (an agent, or its stored spell) closes an edge
-- sent at `at`: only one that was there to dismiss. A message sent after it is
-- new work, also while the spell still says dismissed because no window has
-- recorded the turn it starts. `dismissed_at` is in whole seconds; a dismissal
-- with no time closes every edge.
local function dismissed_over(s: any, at: number): boolean
	return s ~= nil and s.dismissed == true and (type(s.dismissed_at) ~= "number" or at < s.dismissed_at + 1)
end

-- The session `a`'s pane runs, when its link to it is exact: a transcript
-- matched by the pane's folder alone (`guessed`) may be another pane's.
local function running(a: C.Agent | C.TurnFacts): string?
	return if a.guessed then nil else a.omp_session
end

local function continues(a: C.Agent | C.TurnFacts, session: string): boolean
	return a.forked_from ~= nil and table.find(a.forked_from :: { string }, session) ~= nil
end

-- Whether `a`'s pane went on from session `session` to another one that does
-- not continue it (`/new`, `/resume`). An unknown session says nothing.
local function left(a: C.Agent | C.TurnFacts, session: string?): boolean
	local now = running(a)
	return session ~= nil and now ~= nil and now ~= session and not continues(a, session)
end

-- The session an edge holds for the end that `a` is: the one that runs when it
-- holds none or that one continues it, else the one it holds.
local function bind(a: C.Agent?, session: string?): string?
	local now = if a ~= nil then running(a) else nil
	if now == nil or (session ~= nil and not continues(a :: C.Agent, session)) then return session end
	return now
end

-- The two tests of a message's age. They alone make a merge depend on the
-- time: lib/merged.luau builds again when one of them flips.
function L.fresh(at: number, now: number): boolean
	return now - at < L.GRACE
end
function L.expired(at: number, now: number): boolean
	return now - at > L.KEEP
end

function L.edge(e: SavedEdge, agents: Agents, now: number): string
	local a, r = agents[e.from], agents[e.to]
	if not live(a) or not live(r) or dismissed_over(a, e.at) or dismissed_over(r, e.at) or L.expired(e.at, now) then return "closed" end
	if a.cleared or left(a, e.from_session) then return "closed" end
	-- The receiver's conversation that took the message is gone. A message it
	-- did not take waits in that session's inbox, so another session never
	-- takes it. A shell message is typed into the pane, whatever runs there.
	-- The turn that names the message has it, whatever session was stored. A
	-- receipt is no such proof: a spawned omp's says only that it took the file.
	if e.id ~= nil and took(r, e.id, e.from) == nil then
		local other = left(r, e.to_session)
		if (other or r.cleared) and e.to_turn ~= nil then return "closed" end
		if other then return if L.fresh(e.at, now) then "pending" else "not_taken" end
		-- Delivered, and no turn read holds it: the receiver went on since. One
		-- at work can still be on it, when the turn that took it was never read.
		if e.delivered and e.to_turn == nil and not busy(r) and r.turn_started ~= nil and r.turn_started > e.at then return "closed" end
	end
	-- A prompt of yours whose own turn took the message ends no edge.
	if (a.user_prompt_at and a.user_prompt_at > e.at)
		or (r.user_prompt_at and r.user_prompt_at > e.at and (e.id == nil or (e.to_turn ~= nil and r.user_prompt_at > e.to_turn))) then return "closed" end
	if e.id then
		if e.to_turn and r.turn_started ~= e.to_turn and not e.awaits then return "closed" end
		if took(r, e.id, e.from) or (e.to_turn and e.to_turn == r.turn_started) then return "taken" end
		if e.to_turn then return "taken" end
		if busy(r) then return "queued" end
		return if L.fresh(e.at, now) then "pending" else "not_taken"
	end
	if r.start_irc ~= nil and e.to_turn ~= nil then return if e.awaits then "taken" else "closed" end
	if shell_delivered(r, e.at) then
		if e.to_turn and e.to_turn ~= r.turn_started and r.prompt_sender == nil then return "closed" end
		return "taken"
	end
	if busy(r) then return "queued" end
	return if L.fresh(e.at, now) then "pending" else "not_taken"
end

-- Reconcile the host-owned ledger. Turn provenance survives later replies, but
-- a new user prompt, dismissal, closed pane, or processed reply ends the edge.
function L.reconcile(agents: Agents, retained: { SavedEdge }?, now: number): { SavedEdge }
	local all: { SavedEdge } = {}
	local keys: { [string]: SavedEdge } = {}
	local function add(e: SavedEdge)
		local key = if e.id then "id:" .. e.id else e.from .. ":" .. e.to .. ":" .. e.at
		if keys[key] then
			if e.delivered then keys[key].delivered = true end
			if e.moved then keys[key].moved = true end
			if e.expects_reply ~= nil then
				keys[key].expects_reply, keys[key].awaits = e.expects_reply, e.expects_reply
			elseif e.id == nil and keys[key].expects_reply == nil and e.awaits then
				keys[key].awaits = true
			end
			return
		end
		local copy = Kv.shallow(e)
		keys[key] = copy; table.insert(all, copy)
	end
	for _, e in retained or {} do add(e) end
	for _, a in agents do
		for _, hand in a.hands or {} do
			if hand.id and a.closed_hands and a.closed_hands[hand.id] then continue end
			local r = agents[hand.to]
			-- `moved`: Moves.facts read the receiver's old pane as this one.
			add({ from = a.pane, to = hand.to, at = hand.at,
				id = hand.id, expects_reply = hand.expects_reply, reply_to = hand.reply_to, delivered = hand.delivered,
				awaits = if hand.expects_reply ~= nil then hand.expects_reply elseif hand.id then false else kind(a) == "awaits",
				from_turn = a.turn_started, moved = if (hand :: any).moved == true then true else nil,
				queued_turn = if r and r.turn_started and r.turn_started < hand.at then r.turn_started else nil })
		end
	end
	local answered: { [string]: boolean } = {}
	for _, reply in all do
		if reply.reply_to then
			local request = keys["id:" .. reply.reply_to]
			if request and request.from == reply.to and request.to == reply.from then answered[reply.reply_to] = true end
		end
	end
	local out: { SavedEdge } = {}
	for _, e in all do
		local a, r = agents[e.from], agents[e.to]
		e.from_session = bind(a, e.from_session)
		-- The session whose turn took the message is the one that has it.
		e.to_session = if r and e.id and took(r, e.id, e.from) then running(r) or e.to_session else bind(r, e.to_session)
		if e.from == e.to or L.edge(e, agents, now) == "closed" then continue end
		if L.cancelled(e, agents) then continue end
		if e.id then
			-- An exact reply closes only its request, never another message to this pane.
			local env = a.prompt_env
			local replied = env ~= nil and env.from_pane == e.to and env.reply_to == e.id
			for _, steer in a.steers or {} do
				if steer.from_pane == e.to and steer.reply_to == e.id then replied = true end
			end
			if answered[e.id] or replied then continue end
			local incoming = took(r, e.id, e.from)
			if incoming then
				e.to_turn, e.expects_reply, e.reply_to = r.turn_started, incoming.expects_reply, incoming.reply_to
			end
			e.awaits = e.expects_reply == true
			-- Delivery finishes a reply unless it explicitly asks another question.
			if e.reply_to and not e.awaits and (e.to_turn or incoming or e.delivered) then continue end
			if e.to_turn and r.turn_started ~= e.to_turn and not e.awaits then continue end
			if e.to_turn and not busy(r) and not e.awaits then continue end
			e.root = e.root or e.from
			table.insert(out, e)
			continue
		end
		local sender = origin(a, agents, all)
		if sender == e.to then e.conversation = true end
		if e.root == nil then
			e.root = e.from
			for _, incoming in all do
				if incoming.to == e.from and incoming.from == sender then e.root = incoming.root or incoming.from; break end
			end
		end
		if e.from_turn and a.turn_started and a.turn_started > e.from_turn and sender == nil and a.start_irc == nil then continue end
		if shell_delivered(r, e.at) then
			if e.to_turn == nil then
				if r.prompt_env ~= nil or origin(r, agents, all) ~= a.pane then continue end
				e.to_turn = r.turn_started
			elseif e.to_turn ~= r.turn_started and (not e.awaits or returned(r, a.pane, e.at, nil)) then
				continue
			end
		elseif r.start_irc ~= nil and e.to_turn ~= nil and returned(r, a.pane, e.at, nil) then
			continue
		end
		local driving = busy(a) and a.turn_started ~= nil and e.at >= a.turn_started
		local judging = e.expects_reply == nil and not e.conversation and a.state == "idle" and a.lane == "needs" and a.reason == nil
		if e.to_turn and not busy(r) and not driving and not judging and (not e.awaits or returned(r, a.pane, e.at, nil)) then continue end
		table.insert(out, e)
	end
	table.sort(out, function(a, b)
		if a.at ~= b.at then return a.at < b.at end
		if a.from ~= b.from then return a.from < b.from end
		if a.to ~= b.to then return a.to < b.to end
		return (a.id or "") < (b.id or "")
	end)
	return out
end

function L.place_all(agents: Agents, now: number, edges: { SavedEdge }): { [number]: Placement }
	local out: { [number]: Placement } = {}
	local visiting: { [number]: boolean } = {}
	local function place(pane: number): Placement
		if out[pane] then return out[pane] end
		if visiting[pane] then return { lane = "idle" } end
		visiting[pane] = true
		local a = agents[pane]
		local res: Placement? = nil
		-- A parked agent (no verbs reach it) keeps the lane simul.place gave it.
		if a == nil then res = { lane = "idle" }
		elseif not live(a) then res = { lane = a.lane }
		elseif a.dismissed and a.state ~= "working" then res = { lane = "idle" }
		elseif a.state == "waiting_input" or a.undrawn or a.cut_off then res = { lane = "needs" }
		-- A working agent that waits for you to act outside the chat (a
		-- mid-turn request, simul.mid_turn) needs you while its turn goes on.
		elseif a.state == "working" and a.reason ~= nil and a.reason.kind == "midturn" then res = { lane = "needs" }
		-- omp works on its /handoff (lib/handoffs.luau): no turn runs, but
		-- nothing waits for you either.
		elseif a.state == "working" or a.handing_off then res = { lane = "working" }
		else
			local taken, pending = {}, {}
			local driver: number? = nil
			local reply = false
			local open: { [string]: boolean } = {}
			local want, known = request(a)
			local queued_report = false
			local frm = origin(a, agents, edges)
			for _, e in edges do
				if e.from == pane then
					local state = L.edge(e, agents, now)
					if e.id then open[e.id] = true end
					if state == "not_taken" then res = { lane = "needs", kind = "not_taken", target = e.to }; break end
					if (known and turn_report(e, a, want)) or (e.id ~= nil and a.answers ~= nil and a.answers[e.id]) then queued_report = true end
					if e.awaits or (e.id == nil and e.expects_reply == nil and (e.conversation or frm == e.to)) then
						-- A receiver whose question you dismissed or snoozed takes nothing
						-- until you answer it, so what is queued there holds nobody.
						local r = agents[e.to]
						if state == "queued" and r.dismissed and r.state == "waiting_input" then continue end
						if state == "pending" or state == "queued" then table.insert(pending, e.to)
						elseif state == "taken" then table.insert(taken, e.to) end
					end
				elseif e.to == pane then
					local d = agents[e.from]
					if busy(d) and d.turn_started and e.at >= d.turn_started and a.turn_started
						and (if e.id then delivered(e, a) else shell_delivered(a, e.at)) then driver = e.from end
					if e.id == nil and a.turn_started and e.at > a.turn_started and L.fresh(e.at, now) then reply = true end
				end
			end
			-- A silent receiver is a failure even while a live driver could hide it.
			if res == nil and #taken == 0 and #pending == 0 then
				for _, e in edges do
					if e.to == pane and e.awaits and e.to_turn and not returned(a, e.from, e.at, e.id) then
						res = { lane = "needs", kind = "unanswered", target = pane }; break
					end
				end
			end
			if res == nil and reply then res = { lane = "working" } end
			if res == nil and driver then res = { lane = "working", under = driver } end
			if res == nil and #pending > 0 then res = { lane = "working", under = pending[1] } end
			if res == nil and #taken > 0 then
				local under: number? = nil
				for _, to in taken do
					local p = place(to)
					if p.lane == "working" then res = { lane = "working", under = to }; break end
					if p.lane == "needs" then under = under or to end
				end
				if res == nil then res = if under then { lane = "idle", under = under } else { lane = "needs", kind = "unanswered", target = taken[1] } end
			end
			-- A worker that replied to the agent that prompted its turn, or
			-- answered its lead's request in a turn another agent began,
			-- reported to that agent, not to you: it idles while the reply waits
			-- in the busy receiver's queue and after the receiver took it,
			-- whether or not the receiver still works or has started another
			-- turn (`reported`, Links.prepare). A reply nobody took needs you
			-- (`not_taken` above).
			if res == nil and a.prompt_sender then
				local receiver = agents[a.prompt_sender]
				if a.reported ~= nil or queued_report then res = { lane = "idle" } end
				for _, hand in a.hands or {} do
					if hand.to ~= a.prompt_sender then continue end
					-- Kept in the ledger, so also where this list lacks the sender
					-- (a window that shows only its own panes).
					if hand.id ~= nil and a.reported == hand.id then res = { lane = "idle" }; break end
					-- A reply, or in a turn on no request also its report without `re:`.
					if receiver and (if hand.id then
						(hand.reply_to ~= nil or (known and want == nil and reports_on(hand, nil)))
							and (open[hand.id] or took(receiver, hand.id, pane) ~= nil)
						else shell_delivered(receiver, hand.at)) then res = { lane = "idle" }; break end
				end
			end
			if res == nil then res = { lane = a.own_lane or a.lane } end
		end
		visiting[pane] = nil
		out[pane] = res :: Placement
		return res :: Placement
	end
	for pane in agents do place(pane) end
	return out
end

-- A crew is a lead that reports to you together with every agent below it
-- through reports-to (CONTEXT.md: crew, reports to, lead, worker). Spawn
-- lineage and your leave and join choices decide it (`Agent.reports_to`,
-- which the window and the host set from kv); messages and waits never make
-- or end one, they only place agents in lanes (place_all).
-- A parent is found by its omp session (Contracts.stands_for), so one that
-- resumed in another pane is still the parent, and so is one that went on in
-- a new session (an edit of its own prompt, a rewind, a fork, a handoff); a
-- pane that now runs another session is not.
-- A worker whose parent is gone is in no crew (a loose child).
-- Each worker's lead, by pane.
function L.parents(agents: any): { [number]: number }
	local parent: { [number]: number } = {}
	for _, a in agents do
		if live(a) and a.reports_to == "parent" and a.lineage ~= nil then
			local found = L.lead_of(agents, (a.lineage :: C.Lineage).parent_session, a.pane)
			if found ~= nil then parent[a.pane] = found.pane end
		end
	end
	return parent
end

function L.crews(agents: Agents, edges: { SavedEdge }): { C.Crew }
	local groups: { [number]: { number } } = {}
	for pane, root in C.crew_roots(L.parents(agents)) do
		groups[root] = groups[root] or { root }
		if pane ~= root then table.insert(groups[root], pane) end
	end
	local crews = {}
	for root, members in groups do
		local set: { [number]: boolean } = {}
		for _, member in members do set[member] = true end
		table.sort(members, function(a, b) return if a == b then false elseif a == root then true elseif b == root then false else a < b end)
		local own: { SavedEdge } = {}
		for _, e in edges do if set[e.from] and set[e.to] then table.insert(own, e) end end
		local lane: C.Lane = "idle"
		local needs = {}
		for _, member in members do
			local a = agents[member]
			if a.lane == "needs" then lane = "needs"; table.insert(needs, member)
			elseif a.lane == "working" and lane ~= "needs" then lane = "working" end
		end
		table.sort(needs, function(a, b)
			local aa, bb = agents[a], agents[b]
			local aq, bq = aa.queue or math.huge, bb.queue or math.huge
			return if aq == bq then a < b else aq < bq
		end)
		table.insert(crews, { root = root, members = members, edges = own, lane = lane, needs = needs,
			queue = if needs[1] ~= nil then agents[needs[1]].queue else nil })
	end
	table.sort(crews, function(a, b) return a.root < b.root end)
	return crews
end

-- Whose reply each agent in a `wait` call waits for (Waits.from): the listed
-- agents with an open message that expects one, in pane order. From every
-- edge of the list, so also between crews; a view that hides agents keeps the
-- panes and names those it shows. The step can be a row's of another list, so
-- a change goes into a copy.
function L.owed(list: C.List, edges: { SavedEdge })
	local asked: { [number]: { [number]: boolean } } = {}
	for _, a in list.agents do
		local waits = if a.step ~= nil then a.step.waits else nil
		if waits ~= nil and (waits.reply or waits.from ~= nil) then asked[a.pane] = {} end
	end
	if next(asked) == nil then return end
	local agents: Agents = {}
	for _, a in list.agents do agents[a.pane] = a end
	for _, e in edges do
		local to, r = asked[e.from], agents[e.to]
		if to ~= nil and e.awaits and r ~= nil and not returned(r, e.from, e.at, e.id) then to[e.to] = true end
	end
	for pane, to in asked do
		local step = agents[pane].step :: C.Step
		local waits = step.waits :: C.Waits
		local from: { number } = {}
		if waits.reply then
			for other in to do table.insert(from, other) end
			table.sort(from)
		end
		if table.concat(from, ",") == table.concat(waits.from or {}, ",") then continue end
		step, waits = table.clone(step), table.clone(waits)
		waits.from = if #from > 0 then from else nil
		step.waits, agents[pane].step = waits, step
	end
end

-- `sessions`: the omp sessions alive anywhere on this machine (the host's
-- turn facts, every window's panes), so a parent that only another window
-- lists is not taken for a closed one. Nil (a list merged again): an agent
-- whose parent this list does not hold keeps the released mark it came with.
-- A crew's root stands in its crew's lane and keeps its own lane as
-- `own_lane`; every other field of every member stays its own (the crew's
-- card finds the member it stands for itself, Model.face).
function L.project(list: C.List, edges: { SavedEdge }, sessions: { [string]: boolean }?)
	local agents: Agents = {}
	local was: { [number]: boolean } = {}
	for _, a in list.agents do
		if a.own_lane then a.lane = a.own_lane end
		was[a.pane] = a.released == true
		a.crew, a.hidden_in_crew, a.own_lane, a.released, a.unreported = nil, nil, nil, nil, nil
		agents[a.pane] = a
	end
	local crews = L.crews(agents, edges)
	for _, a in agents do
		if L.released(a, agents, edges, sessions, was[a.pane]) then
			a.released = true
			if L.unreported(a, agents) then a.unreported = true end
		end
	end
	local counts = { needs = 0, working = 0, idle = 0 }
	for _, crew in crews do
		for _, member in crew.members do
			local a = agents[member]
			a.crew, a.hidden_in_crew = crew.root, member ~= crew.root
			if a.lane ~= crew.lane then counts[a.lane] += 1 end
		end
		local root = agents[crew.root]
		root.own_lane, root.lane = root.lane, crew.lane
	end
	list.crews, list.facts.in_crews = crews, counts
	list.facts.counts = C.lane_counts(list.agents)
end

-- Whether every worker of `crew` is closing (`held`: `ui.close_held`,
-- lib/close_undo.luau), so only its lead is left.
function L.ending(crew: C.Crew, held: { [number]: boolean }): boolean
	for _, pane in crew.members do
		if pane ~= crew.root and not held[pane] then return false end
	end
	return true
end

-- The list without each crew whose workers are all closing: its lead has a
-- card of its own at once, in its own lane, as when the list drops the last
-- worker. The workers stay listed for an undo, and stand in no lane. The same
-- list when no crew ends; else a copy, so an undo brings the crew back, and
-- each ended crew's lead with that crew's lane.
function L.without_ending(list: C.List, held: { [number]: boolean }?): (C.List, { [number]: string }?)
	if held == nil then return list, nil end
	local ended: { [number]: string } = {}
	local crews = {}
	for _, crew in list.crews or {} do
		if L.ending(crew, held) then ended[crew.root] = crew.lane else table.insert(crews, crew) end
	end
	if next(ended) == nil then return list, nil end
	local out = table.clone(list)
	out.crews, out.agents, out.facts = crews, table.clone(list.agents), table.clone(list.facts)
	for i, a in out.agents do
		if a.crew == nil or not ended[a.crew] then continue end
		local own = table.clone(a)
		own.lane = a.own_lane or a.lane
		own.crew, own.own_lane = nil, nil
		out.agents[i] = own
	end
	out.facts.counts, out.facts.in_crews = C.lane_counts(out.agents), C.in_crews(out.agents)
	return out, ended
end

-- Whether the live parent `p` no longer waits on its idle worker `a`: it
-- neither works nor waits, ended its turn with a done report (no reason,
-- `done` or `finished`), and no message between them is open. A dismissed
-- parent has no reason on its row, so `turn_reason` says how its turn ended;
-- a row without one (an older version's) does not release.
local function finished(p: C.Agent, a: C.Agent, edges: { SavedEdge }): boolean
	-- A parked parent's program goes on: what it does there counts.
	if busy(p) or p.parked_state == "working" or p.parked_state == "waiting_input" then return false end
	local why = if p.reason ~= nil then p.reason.kind else p.turn_reason
	if why == nil and p.dismissed then return false end
	if why ~= nil and why ~= "done" and why ~= "finished" then return false end
	for _, e in edges do
		if (e.from == p.pane and e.to == a.pane) or (e.from == a.pane and e.to == p.pane) then return false end
	end
	return true
end

-- Every window's omp sessions and the sessions each one continues, from the
-- host's facts (they cover the machine): a parent only another window lists
-- is alive. One on another host leads nobody here (Contracts.stands_for).
function L.sessions(panes: { [string]: C.TurnFacts }): { [string]: boolean }
	local sessions: { [string]: boolean } = {}
	for _, facts in panes do
		if type(facts) == "table" and type(facts.omp_session) == "string" and facts.remote == nil then
			sessions[facts.omp_session] = true
			for _, old in C.read_forked_from(facts.forked_from) or {} do sessions[old] = true end
		end
	end
	return sessions
end

-- A released worker (CONTEXT.md): a live, idle worker that still reports to
-- its parent when the parent closed, or ended a turn with a done report (no
-- reason, `done` or `finished`) with no open message between them, whether
-- or not that turn used the worker. A message from you makes it report to
-- you (roster.luau do_send). A parent this list does not hold is closed only
-- when `sessions` does not name it either; without `sessions`, `was` (the
-- mark the agent came with) stands.
function L.released(a: C.Agent, agents: Agents, edges: { SavedEdge }, sessions: { [string]: boolean }?, was: boolean?): boolean
	if not live(a) or a.state ~= "idle" or a.reports_to ~= "parent" or a.lineage == nil then return false end
	local session = (a.lineage :: C.Lineage).parent_session
	local parent = L.lead_of(agents, session, a.pane)
	if parent == nil then
		local listed = false
		for _, other in agents do
			if other.remote ~= nil then continue end
			if other.omp_session == session or (other.forked_from ~= nil and table.find(other.forked_from :: { string }, session) ~= nil) then listed = true end
		end
		-- Listed but exited: closed. Else ask the machine's sessions
		-- (they hold the sessions each one continues, too).
		if listed then return true end
		if sessions == nil then return was == true end
		return sessions[session] ~= true
	end
	return finished(parent :: C.Agent, a, edges)
end

-- An unreported worker (CONTEXT.md): a released worker `a` whose live parent
-- never took its report (its last turn answered the parent's request:
-- `reported`, Links.prepare) and whose parent's last turn did not use it
-- either: the one worker the member list offers to land. The parent's last
-- turn alone is not enough: a worker merged two turns ago is not unreported.
function L.unreported(a: C.Agent, agents: Agents): boolean
	local parent = L.lead_of(agents, (a.lineage :: C.Lineage).parent_session, a.pane)
	if parent == nil then return false end
	local p = parent :: C.Agent
	if a.reported ~= nil then
		local to = a.reported_to
		if a.prompt_sender == p.pane or (to ~= nil and (p.omp_session == to or (p.forked_from ~= nil and table.find(p.forked_from :: { string }, to) ~= nil))) then return false end
	end
	for _, hand in p.hands or {} do
		if hand.to == a.pane then return false end
	end
	return true
end

-- The reply with which a crew member's finished turn answered its lead, or
-- nil: it reports to its parent (`choice`: your leave or join,
-- Contracts.reports_to), another agent's message began the turn, and the turn
-- handed a report on the turn's request back to that message's sender. The
-- request is the one placement keeps a report for (`request_of`, `reports_on`,
-- Links.prepare's `reported`): the writer's `task`, else the prompt's own
-- when it expects a reply, else none when that is known; a reply to a mere
-- answer of the lead does not count. Once the lead took it, place_all idles
-- the member for good, so the host gives the turn the phrase rules, not the
-- classifier, whose reading only the member's own tab would show.
-- A report that only the ledger can prove (Links.prepare's `answers` and
-- `settled`) is nil here: that turn is classified, and its card still idles.
function L.answered_lead(facts: C.TurnFacts, choice: C.Report?): C.Hand?
	local env = facts.prompt_env
	if env == nil or C.reports_to(facts.lineage, choice) ~= "parent" then return nil end
	local want, known = request_of(env, facts.task, facts.re_question)
	if not known then return nil end
	for _, hand in facts.handoffs or {} do
		if hand.id ~= nil and hand.to == env.from_pane and reports_on(hand, want) then return hand end
	end
	return nil
end

-- An edge's key in a leave's list of cancelled messages: its message id, else
-- its time for a shell message.
function L.edge_key(e: { id: string?, at: number }): string
	return if e.id ~= nil then "id:" .. e.id else "at:" .. tostring(e.at)
end

-- Leave crew cancels the lead's open messages to the worker (CONTEXT.md:
-- cancelled message): the ones the roster saw open when you tapped leave
-- (`Agent.cancelled`, kept after a join). Every reconciliation drops them, so
-- neither a known id nor a shell hand brings one back, and a message sent
-- after the tap stays.
function L.cancelled(e: SavedEdge, agents: Agents): boolean
	local receiver, sender = agents[e.to], agents[e.from]
	if receiver == nil or sender == nil or receiver.cancelled == nil or receiver.lineage == nil then return false end
	local lead = C.stands_for(agents, (receiver.lineage :: C.Lineage).parent_session, function(o) return o.pane ~= e.to and (o == sender or o.state ~= "exited") end)
	return lead == sender and table.find(receiver.cancelled :: { string }, L.edge_key(e)) ~= nil
end

function L.read(value: any): { SavedEdge }
	local out: { SavedEdge } = {}
	if type(value) ~= "table" or value.schema ~= 1 or type(value.panes) ~= "table" then return out end
	for _, rows in value.panes do
		if type(rows) ~= "table" then continue end
		for _, e in rows do
			if type(e) == "table" and type(e.from) == "number" and type(e.to) == "number" and type(e.at) == "number" and type(e.awaits) == "boolean" then table.insert(out, e) end
		end
	end
	return out
end

-- The last message of the turn that `facts` describes, which names that turn
-- wherever it is read from; nil while the turn has none.
function L.turn_id(facts: C.TurnFacts): string?
	return if facts.turn_started == nil or (facts.turn_at ~= nil and facts.turn_at >= facts.turn_started) then facts.turn else nil
end

-- Whether `prev`, the ledger's turn of `a`'s pane, is the turn `a` finished,
-- although `a`'s facts do not say where that turn began. Once omp ended, the
-- prompt of a long turn is out of the transcript reader's reach: the read has
-- no start, or takes a message that came into the turn for its prompt. Its
-- last message names the turn; until the first read of the session there is
-- none, and the exact session does. A busy agent may be in a later turn.
-- A live feed knows the start, except on replay: omp does not record which
-- native message began a run. Only the same session's same reply can restore it.
local function misread(a: C.Agent, prev: any): boolean
	if a.start_irc ~= nil or a.cleared or busy(a) then return false end
	if type(prev) ~= "table" or type(prev.started) ~= "number" or type(prev.session) ~= "string" or left(a, prev.session) then return false end
	if prev.irc ~= nil then
		return running(a) ~= nil and a.turn_id ~= nil and a.turn_id == prev.turn_id and C.read_start_irc(prev.irc) ~= nil
	end
	if a.turn_started ~= nil and not a.from_read then return false end
	if a.turn_id == nil then return a.turn_started == nil and running(a) ~= nil end
	return a.turn_id == prev.turn_id
end

-- Persist prompt provenance independently of open edges. A closed edge must
-- not reappear while its sender's current-turn hands still contain it.
function L.prepare(agents: Agents, ledger: any, pruned: { [string]: boolean }?): { [string]: any }
	local old = if type(ledger) == "table" and type(ledger.turns) == "table" then ledger.turns else {}
	local candidates = L.read(ledger)
	local open: { [string]: boolean } = {}
	local observed: { [number]: { [string]: SavedEdge } } = {}
	for _, e in candidates do
		if e.id then
			-- A hand still in the sender's feed must not recreate an edge
			-- the publisher just retired, even on the first poll after a move.
			open[e.id] = pruned == nil or not pruned[e.id]
			observed[e.from] = observed[e.from] or {}
			observed[e.from][e.id] = e
		end
	end
	local turns = {}
	for pane, a in agents do
		local key = tostring(pane)
		local prev = old[key]
		if misread(a, prev) then
			-- What the read says of a prompt that began no turn goes with it.
			if prev.irc ~= nil then
				a.start_irc = prev.irc
				-- Replay may take the first steer for the opener. Only the
				-- live turn says which messages it actually took, including
				-- requests whose senders have not published their hands yet.
				a.steers = prev.steers
				a.prompt_env, a.prompt_from, a.task, a.re_question = nil, nil, nil, nil
			elseif a.turn_started == nil or math.abs(a.turn_started - prev.started) >= L.SAME_TURN
				or (a.prompt_env ~= nil and type(prev.env) == "table" and prev.env.id ~= a.prompt_env.id) then
				a.prompt_env, a.prompt_from, a.task, a.re_question = prev.env, nil, prev.task, prev.re_question
			else
				-- A short read of the same reply may lack the report that
				-- named the request (for example, a later steer).
				if a.task == nil then a.task = prev.task end
				if a.re_question == nil then a.re_question = prev.re_question end
			end
			a.turn_started = prev.started
		end
		local known = if type(prev) == "table" and type(prev.known) == "table" then Kv.shallow(prev.known) else {}
		for id, e in observed[pane] or {} do known[id] = e.at end
		for id, at in known do
			if a.turn_started and a.turn_started - at > L.KEEP then known[id] = nil end
		end
		-- Keep the original hands for completion placement; suppress only edge creation.
		local closed: { [string]: boolean }? = nil
		for _, h in a.hands or {} do
			if h.id then
				-- A recalled one that this pane never sent is an old one: the session
				-- was resumed here, or Simul did not run when it went.
				if (known[h.id] ~= nil or h.recalled) and not open[h.id] then
					if closed == nil then closed = {} end
					closed[h.id] = true
					continue
				end
				-- A receiver with no facts yet (a pane `simul_spawn` just opened, whose
				-- omp has not written its feed) closes the edge in reconcile only
				-- until it shows up: knowing the id now would keep the edge shut for
				-- the sender's whole turn, and the waiting lead in needs you.
				if agents[h.to] ~= nil then known[h.id] = h.at end
			end
			table.insert(candidates, { from = pane, to = h.to, at = h.at, awaits = false, id = h.id })
		end
		a.closed_hands = closed
		turns[key] = { known = if next(known) ~= nil then known else nil }
	end
	-- Another session can start at the same time in this pane. Its sender,
	-- request and report do not belong to the one that runs here now.
	local function previous(key: string, a: C.Agent): any
		local prev = old[key]
		return if type(prev) == "table" and not left(a, prev.session) then prev else nil
	end
	for pane, a in agents do
		local key, started = tostring(pane), a.turn_started
		local turn = turns[key]
		if started == nil then
			a.prompt_sender, a.user_prompt_at = nil, nil
			continue
		end
		local prev = previous(key, a)
		local same = prev ~= nil and prev.started == started
		local after = if same then prev.after elseif prev ~= nil then prev.started else nil
		local prior_cut = if same then prev.prior_cut elseif prev ~= nil then prev.cut else nil
		if a.start_irc ~= nil then
			a.prompt_sender, a.user_prompt_at = nil, prior_cut
			turn.started, turn.cut, turn.after, turn.prior_cut = started, prior_cut, after, prior_cut
			if not busy(a) and a.turn_id ~= nil then
				turn.irc, turn.steers = a.start_irc, a.steers
				turn.session, turn.turn_id = running(a), a.turn_id
			end
			continue
		end
		if a.prompt_env == nil and same then a.prompt_env = prev.env end
		if a.prompt_env then
			a.prompt_sender, a.user_prompt_at = a.prompt_env.from_pane, prior_cut
			turn.started, turn.from, turn.cut = started, a.prompt_sender, prior_cut
			turn.env, turn.after, turn.prior_cut = a.prompt_env, after, prior_cut
			continue
		end
		if same and prev.from ~= nil then
			a.prompt_sender, a.user_prompt_at = prev.from, prev.cut
			turn.started, turn.from, turn.cut = started, prev.from, prev.cut
			turn.after, turn.prior_cut = prev.after, prev.prior_cut
			continue
		end
		-- An unmatched prompt is provisional: another pane's feed can arrive later.
		-- Keep the earlier boundary separately so a late match can undo only this cut.
		local best: SavedEdge? = nil
		for _, e in candidates do
			local sender = agents[e.from]
			if e.id == nil and e.to == pane and sender and e.at <= started
				and (after == nil or e.at > after)
				and (e.to_turn == nil or e.to_turn == started)
				and (a.prompt_from == nil or (tag(sender) ~= nil and string.lower(tag(sender) :: string) == string.lower(a.prompt_from)))
				and (after ~= nil or a.prompt_from ~= nil or started - e.at <= 5)
				and (best == nil or e.at > best.at) then best = e end
		end
		a.prompt_sender = if best then best.from else nil
		a.user_prompt_at = if best then prior_cut else started
		turn.started, turn.from, turn.cut = started, a.prompt_sender, a.user_prompt_at
		turn.unresolved, turn.after, turn.prior_cut = if best then nil else true, after, prior_cut
	end
	-- Whether message `id` from pane `from` asked `a` for a reply: the open
	-- edge, the sender's own hand or the message `a` took as a steer says so.
	local function asked(a: C.Agent, id: string, from: number): boolean
		local e = if observed[from] ~= nil then observed[from][id] else nil
		if e ~= nil and e.to == a.pane and e.awaits then return true end
		local sender = agents[from]
		for _, hand in (if sender ~= nil then sender.hands else nil) or {} do
			if hand.id == id and hand.to == a.pane and hand.expects_reply == true then return true end
		end
		for _, steer in a.steers or {} do
			if steer.id == id and steer.from_pane == from and steer.expects_reply then return true end
		end
		return false
	end
	-- A report that its receiver took stays taken for the rest of the
	-- replier's turn, also after the receiver's later turns no longer hold it
	-- (place_all). To the turn's sender, only a report on the turn's request
	-- counts (`reports_on`): a reply to a follow-up must not hide that request
	-- once a prompt from you closed it. A turn on no request (the lead's
	-- follow-up to a report) counts any reply and any message that asks
	-- nothing. After all senders, whose envelopes the loop above restores. One
	-- turn's start read from two places differs by milliseconds (a transcript
	-- read or a feed replay takes the prompt entry's time, the live feed its
	-- clock at omp's message_end): a flip must not drop the mark.
	--
	-- Two more turns can hold a report:
	--   * `answers`: a reply to a message of the lead that did ask for one
	--     (`asked`), when the turn's request is unknown or another agent than
	--     the lead began the turn. The proof goes with the request's edge, which that
	--     same reply closes, so the turn keeps the reply's id.
	--   * `settled`: the lead's answer to a question of this agent, when no
	--     request waits (no `task`) and the turn before it, from the lead
	--     too, had its report (`replied`): it works on no request.
	for pane, a in agents do
		a.reported, a.reported_to, a.answers, a.settled = nil, nil, nil, nil
		local sender, started = a.prompt_sender, a.turn_started
		if started == nil then continue end
		local key = tostring(pane)
		local turn, before = turns[key], previous(key, a)
		local prev: any = if before ~= nil and type(before.started) == "number" and math.abs(before.started - started) < L.SAME_TURN then before else nil
		-- Two messages that began turns within that second began two turns.
		if prev ~= nil and prev.started ~= started
			and (if a.prompt_env ~= nil then a.prompt_env.id else nil) ~= (if type(prev.env) == "table" then prev.env.id else nil) then prev = nil end
		-- What names this turn once its start is out of reach (misread).
		if a.start_irc == nil then
			turn.session = running(a) or (if prev ~= nil then prev.session else nil)
			if not busy(a) then turn.turn_id = a.turn_id or (if prev ~= nil then prev.turn_id else nil) end
			-- The request it works on, which a later read can lack.
			turn.task, turn.re_question = a.task, a.re_question
			if prev ~= nil then
				if turn.task == nil then turn.task = prev.task end
				if turn.re_question == nil then turn.re_question = prev.re_question end
			end
		end
		if sender == nil then continue end
		if prev ~= nil then turn.after_reply, turn.settled, turn.replied = prev.after_reply, prev.settled, prev.replied
		elseif before ~= nil and before.from == sender and (before.replied or before.reported ~= nil) then turn.after_reply = true end
		-- Both rules are about a worker and its lead: another agent's exchange
		-- proves nothing, and a worker that left the crew reports to you.
		local gone = a.reports_to == "user"
		local lead: C.Agent? = nil
		local function is_lead(other: number): boolean
			if lead == nil and a.reports_to == "parent" and a.lineage ~= nil then lead = L.lead_of(agents, (a.lineage :: C.Lineage).parent_session, pane) end
			return lead ~= nil and lead.pane == other
		end
		if gone then turn.settled = nil
		elseif turn.after_reply and not turn.settled and a.re_question == true and a.task == nil and is_lead(sender) then turn.settled = true end
		a.settled = turn.settled
		local want, known = request(a)
		local kept = if prev ~= nil and not (gone and prev.settled) then prev.reported else nil
		local answers: { [string]: boolean }? = if prev ~= nil and type(prev.answers) == "table" then Kv.shallow(prev.answers) else nil
		-- Nor do answers count in a turn that no envelope names, when its start
		-- is not the very same: it may be the next one.
		if answers ~= nil and (gone or (prev.started ~= started and prev.env == nil)) then
			if kept ~= nil and answers[kept] then kept = nil end
			answers = nil
		end
		local kept_to = if kept ~= nil then prev.reported_to else nil
		-- Once the feed has gone (a hibernated or quit omp), a transcript read
		-- can lack the report or not know the request (an older writer's
		-- session): the mark set while the feed lived stands.
		local listed = false
		for _, hand in a.hands or {} do
			local id, re = hand.id, hand.reply_to
			listed = listed or id == kept
			if id == nil or re == nil or hand.expects_reply == true or (hand.to == sender and known) or (answers ~= nil and answers[id]) then continue end
			if is_lead(hand.to) and asked(a, re, hand.to) then
				answers = answers or {};
				(answers :: any)[id] = true
			end
		end
		a.answers, turn.answers = answers, answers
		local function mark(id: string, to: string?)
			a.reported, a.reported_to = id, to
			turn.reported, turn.reported_to = id, to
		end
		if kept ~= nil and not (known and listed) then mark(kept, kept_to) end
		-- The receiver can take the queued report after a worker reload. Record
		-- that before reconciliation removes the delivered edge.
		if a.reported == nil and observed[pane] ~= nil then
			for id, e in observed[pane] do
				local receiver = agents[e.to]
				if receiver ~= nil and open[id] and ((known and turn_report(e, a, want)) or (answers ~= nil and answers[id]))
					and not left(a, e.from_session) and took(receiver, id, pane) ~= nil then
					mark(id, receiver.omp_session)
					break
				end
			end
		end
		for _, hand in a.hands or {} do
			local id = hand.id
			if id == nil then continue end
			-- The kept one also once the lead's move, which `to` can name, no
			-- longer counts (Moves.KEEP_S).
			local on_request = known and (hand.to == sender or id == kept) and reports_on(hand, want)
			if not on_request and not (answers ~= nil and answers[id]) then continue end
			if hand.to == sender or id == kept then turn.replied = true end
			local receiver = agents[hand.to]
			if kept == id or hand.delivered == true or (receiver ~= nil and took(receiver, id, pane) ~= nil) then
				-- The taker's session: it may resume in another pane, and this
				-- pane may go to another session.
				mark(id, if kept == id and kept_to ~= nil then kept_to elseif receiver ~= nil then receiver.omp_session else nil)
			end
		end
	end
	return turns
end
-- `released`: the released workers' sessions (L.released_sessions), for the
-- omp extension.
local function store(t: any, edges: { SavedEdge }, turns: any, previous: any, released: any)
	local rows: { [string]: { SavedEdge } } = {}
	for _, e in edges do
		local key = tostring(e.from)
		rows[key] = rows[key] or {}
		table.insert(rows[key], e)
	end
	local value = { schema = 1, panes = rows, turns = turns, released = released }
	if not Kv.equal(value, previous) then Kv.set(t, C.LINKS_KEY, value) end
end

-- `ledger` with each moved pane (Moves.read: old pane to its pane now) put
-- where the agent runs now: the edges' sender and receiver, and the turn
-- entries with their sender and envelope. A moved pane's entry takes the new
-- pane's place unless the new pane already holds one for another turn (its
-- agent began a turn there). The same value when nothing names a moved pane;
-- else a new one so `store` can compare it with the original ledger.
function L.move(ledger: any, moves: { [number]: number }): any
	if type(ledger) ~= "table" or next(moves) == nil then return ledger end
	local function at(pane: any): any
		return if type(pane) == "number" then moves[pane] or pane else pane
	end
	local function moved_env(env: any): any
		if type(env) ~= "table" or at(env.from_pane) == env.from_pane then return env end
		local copy = Kv.shallow(env)
		copy.from_pane = at(env.from_pane)
		return copy
	end
	local changed = false
	local panes: { [string]: { any } } = {}
	if type(ledger.panes) == "table" then
		for key, rows in ledger.panes do
			if type(rows) ~= "table" then continue end
			for _, e in rows do
				if type(e) ~= "table" then continue end
				local row = e
				if at(e.from) ~= e.from or at(e.to) ~= e.to then
					row = Kv.shallow(e)
					row.from, row.to, row.moved = at(e.from), at(e.to), true
					changed = true
				end
				local into = if type(row.from) == "number" then tostring(row.from) else key
				panes[into] = panes[into] or {}
				table.insert(panes[into], row)
			end
		end
	end
	local turns: { [string]: any } = {}
	local moved: { [string]: any } = {}
	if type(ledger.turns) == "table" then
		for key, turn in ledger.turns do
			local pane = tonumber(key)
			local entry = turn
			if type(turn) == "table" then
				local env, steers = moved_env(turn.env), turn.steers
				if type(steers) == "table" then
					for i, steer in steers do
						local copy = moved_env(steer)
						if copy ~= steer then
							if steers == turn.steers then steers = Kv.shallow(steers) end
							steers[i] = copy
						end
					end
				end
				if at(turn.from) ~= turn.from or env ~= turn.env or steers ~= turn.steers then
					entry = Kv.shallow(turn)
					entry.from, entry.env, entry.steers = at(turn.from), env, steers
					changed = true
				end
			end
			if pane ~= nil and moves[pane] ~= nil then
				moved[tostring(moves[pane])] = entry
				changed = true
			else
				turns[key] = entry
			end
		end
	end
	if not changed then return ledger end
	for key, entry in moved do
		local own = turns[key]
		if type(own) ~= "table" or type(entry) ~= "table" or own.started == nil or own.started == entry.started then
			turns[key] = entry
		end
	end
	return { schema = ledger.schema, panes = panes, turns = turns }
end

-- `others` covers the entire chain of moves, not just the last hop. Keep
-- edges of the current session and its ancestors. Only an unbound edge
-- needs the old pane-wide decision.
local function changed(f: C.TurnFacts?, session: string?): boolean
	return session == nil or (f ~= nil and left(f, session))
end

-- Host-only publisher. A reload with missing facts keeps the retained work.
-- `moves` (Moves.read): panes an agent moved out of, carried to its new pane
-- once that pane has facts (until then the host keeps the old pane present
-- with the facts it had, so a move never holds back the whole ledger);
-- `others`: destinations where at least one move no longer matches.
function L.publish(t: any, facts: { [number]: C.TurnFacts }, since: { [string]: any }, present: { [number]: boolean }, now: number, titles: { [number]: string }?, moves: { [number]: number }?, others: { [number]: boolean }?)
	if not Primary.owns(t, now) then return end
	-- A lost write of the ledger goes back before the next one builds on it.
	local read, previous = Kv.fresh(t, C.LINKS_KEY)
	if not read then error(previous, 0) end
	local ready: { [number]: number } = {}
	for old, new in moves or {} do
		if facts[new] ~= nil and present[new] then ready[old] = new end
	end
	local view = L.move(previous, ready)
	local retained = L.read(view)
	local pruned: { [string]: boolean }? = nil
	for i = #retained, 1, -1 do
		local e = retained[i]
		local a, b = since[tostring(e.from)], since[tostring(e.to)]
		local sender, receiver = facts[e.from], facts[e.to]
		local sent_reset = if sender then Feed.reset_at(sender) else nil
		local taken_reset = if receiver and e.to_turn ~= nil then Feed.reset_at(receiver) else nil
		-- A receiver's reset ends work it took, not its unread inbox. A
		-- turn that starts at the boundary already belongs to the new branch.
		if not present[e.from] or not present[e.to] or now - e.at > L.KEEP
			or dismissed_over(a, e.at) or dismissed_over(b, e.at)
			or (sent_reset ~= nil and e.at < sent_reset)
			or (taken_reset ~= nil and e.to_turn ~= nil and e.to_turn < taken_reset)
			or (e.moved and others ~= nil and ((others[e.from] and changed(sender, e.from_session))
				or (others[e.to] and changed(receiver, e.to_session)))) then
			if e.id ~= nil then
				pruned = pruned or {}
				pruned[e.id] = true
			end
			table.remove(retained, i)
		end
	end
	for _, e in retained do
		if facts[e.from] == nil or facts[e.to] == nil then
			store(t, retained, if type(view) == "table" then view.turns else {}, previous,
				if type(previous) == "table" then previous.released else nil)
			return
		end
	end
	local agents: Agents = {}
	for pane, f in facts do
		if not present[pane] then continue end
		local s = since[tostring(pane)] or {}
		local feed = f.feed
		local state = if feed then (if feed.state == "waiting-for-input" then "waiting_input" else feed.state)
			elseif s.state then s.state elseif f.dialog then "waiting_input" elseif f.turn_at and f.turn_started and f.turn_at >= f.turn_started then "idle" else "working"
		-- A turn that ended in an error (lib/wmodel.luau `reason_of`): the
		-- agent did not finish, and no reason of an earlier turn says it did.
		local failed = f.stop == "error" and f.turn_at ~= nil and (f.turn_started == nil or f.turn_at >= f.turn_started)
		agents[pane] = {
			pane = pane, title = if titles then titles[pane] or "" else "", project = "", cwd = "", state = state,
			lane = if state == "working" then "working" elseif f.turn then "needs" else "idle",
			since = s.at or now, seen = false, dismissed = s.dismissed == true, dismissed_at = s.dismissed_at, alert = false,
			turn_id = L.turn_id(f), from_read = if f.feed == nil then true else nil, turn_started = f.turn_started, hands = if f.turn_started ~= nil then f.handoffs else nil,
			prompt_from = f.prompt_from, prompt_env = f.prompt_env, start_irc = f.start_irc, steers = if f.turn_started ~= nil then f.steers else nil, reason = if failed then nil else f.reason,
			turn_reason = if failed then "failed" elseif f.reason then f.reason.kind else "done",
			cleared = Feed.cleared_at(f) ~= nil,
			guessed = f.guessed,
			task = if f.turn_started ~= nil then f.task else nil,
			re_question = if f.turn_started ~= nil then f.re_question else nil,
			omp_session = f.omp_session, forked_from = f.forked_from, lineage = f.lineage,
		}
	end
	for _, a in agents do
		if a.lineage ~= nil and a.omp_session ~= nil then
			a.reports_to, a.cancelled = C.reports_to(a.lineage, C.choice(t.kv.get, a.omp_session :: string, a.forked_from))
		end
	end
	local turns = L.prepare(agents, view, pruned)
	if type(view) == "table" and type(view.turns) == "table" then
		for key, turn in view.turns do
			local pane = tonumber(key)
			if pane and present[pane] and facts[pane] == nil then turns[key] = turn end
		end
	end
	local edges = L.reconcile(agents, retained, now)
	-- A lead whose message nobody took or answered has not finished either, as
	-- its card says.
	for pane, p in L.place_all(agents, now, edges) do
		if p.kind ~= nil then agents[pane].reason, agents[pane].turn_reason = nil, p.kind end
	end
	store(t, edges, turns, previous, L.released_sessions(agents, edges))
end

-- The omp sessions of the released workers among `agents` (L.released), or
-- nil for none: the ledger's `released`, which the omp extension reads when
-- you type a prompt to a worker (omp/FEED.md, the leave by your prompt).
-- Each is `{ why, turn? }`: `finished` (its live lead finished with it;
-- `turn` is when that lead's last turn began, so a later turn's request is
-- not covered) or `closed` (no live pane runs its lead). `agents` are the
-- host's, every pane of the machine with facts, so a lead whose pane has no
-- facts yet reads as closed: the extension checks the lead's own feed.
function L.released_sessions(agents: Agents, edges: { SavedEdge }): { [string]: { why: string, turn: number? } }?
	local sessions: { [string]: boolean } = {}
	for _, a in agents do
		if a.omp_session ~= nil then sessions[a.omp_session :: string] = true end
		for _, old in a.forked_from or {} do sessions[old] = true end
	end
	local out: { [string]: { why: string, turn: number? } }? = nil
	for _, a in agents do
		local session = a.omp_session
		if session ~= nil and L.released(a, agents, edges, sessions) then
			local lead = L.lead_of(agents, (a.lineage :: C.Lineage).parent_session, a.pane)
			local set = out or {}
			set[session] = if lead ~= nil then { why = "finished", turn = lead.turn_started } else { why = "closed" }
			out = set
		end
	end
	return out
end

return L
