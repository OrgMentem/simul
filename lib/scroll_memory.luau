--!strict
-- Where you were in a card's text (0.178.0; user, 2026-11-18: "build A with
-- the prototype bar, 5 cards, new reply opens as today"; 2026-11-19, of
-- branch prototype/scroll-memory: "build it"). Tern keeps a scroller's offset
-- only while its node stays in the view. Tern 0.9.57 can report an offset,
-- but the scroll op cannot set one (sandbox probe, Tern 0.9.27: a text
-- box removed with its card came back at its top; one kept with `hidden`,
-- `display: none`, a zero-height clip or off screen came back where it was).
-- So each card you left keeps its text box, hidden, at the open card's path
-- (Card.member), drawn from the reply you last read; Tern keeps the offset,
-- one per client window.
--
-- Kept (0.180.0; user, 2026-11-19, of a text limit in place of 0.178.0's
-- five cards: "build it"): the cards you left most recently, newest first,
-- while their kept text totals at most BUDGET, and always the newest. A kept
-- box is not free: Tern holds it in the window as hidden elements (fixture
-- sandbox, Tern 0.9.27: 11 kept replies of about 2 KB took the window from
-- 1,771 to 4,702 elements), and each render builds it again, so the limit
-- follows the text, as both costs do. A short reply keeps its box too,
-- though it opens at its end on every return (Prompt.peek): its lines can
-- change within one turn (the marks of a classifier result that comes after
-- you left, the marks' setting), and a reply that turns long has no peek,
-- so only its kept box brings it back where it was (two reviews of 0.180.0's
-- branch). Short boxes are small, and they count toward the limit.
-- Only needs-you and idle cards in the agents view, once their box showed a
-- reply whose prompt the transcript dates (`stream.started`, so omp's). A
-- working card follows its stream; a parked or dialog card draws its text
-- elsewhere. A new turn drops a card's box: a new `since`, lane or list
-- text, or, back on the card, a new prompt or reply. A card that a render
-- does not draw (a search, the projects view, a project page, its close's
-- undo time) loses its box, as Tern loses the node, and takes no part of
-- the limit. A box goes ten minutes after you left its card (`V.KEEP_S` in
-- lib/v_history.luau). The memory lives with the roster: a reload or a
-- restart starts it empty. An omp's card without its box still goes back to
-- its place, by its turns and a scroll (lib/v_history.luau `Spot`).
--
-- A crew card (0.216.0; user, 2026-11-23: "simul doesnt remember my scroll
-- position on the crew card") keeps one box per member, keyed by the member
-- in the crew card (Card.box_key), so a member's tab keeps its place while
-- you read another tab, and every member's place stays while the crew card
-- is closed. An entry is the member's, with its crew's root (`crew`): a
-- member that leaves or joins a crew draws its box at another path, so its
-- entry goes. The open crew's picked member is the open card; its other
-- members are cards you left.
--
-- A client with no offset for a kept box (a relaunched app, the phone) shows
-- it at its top, where a long reply opens anyway (a review of 0.177.0's
-- branch: skipping a short reply's peek left such boxes at the top).
local C = require("./contracts")
local Crew = require("./v_crew")
local Model = require("./model")

local M = {}

-- The kept boxes' text, in bytes: replies, earlier replies and prompts.
M.BUDGET = 32 * 1024

type Entry = { pane: number, crew: number?, crew_lane: string?, lane: string, since: number, said: string?, stream: string, detail: C.Detail, size: number, closed: boolean, left: number, left_at: number? }
type Entries = { [number]: Entry }
-- A closed card that may keep its box this render, with what it draws.
type Candidate = { entry: Entry, size: number }
-- What a roster keeps between renders: the entries the last render drew,
-- and the count that orders the cards you left (`left`: newest highest;
-- `left_at`: when).
type Memory = { entries: Entries, seq: number }
-- One render: the boxes the last render drew, the ones this render draws,
-- the closed cards that may draw theirs (`keep`), and whether the open
-- card's box took over a kept box's node without its place (`replaced`: the
-- roster starts it as a new box would; lib/v_history.luau gives it a new key).
export type Frame = { previous: Entries, drawn: Entries, keep: { [number]: boolean }, replaced: boolean }

local function crew_root(list: C.List?, pane: number): boolean
	for _, crew in if list ~= nil then list.crews or {} else {} do
		if crew.root == pane then return true end
	end
	return false
end

-- The crew card that draws the agent's tab (lib/v_crew.luau): its root's
-- pane and its lane, which its path holds; nil for an agent with a card of
-- its own, or none.
local function crew_of(agent: C.Agent, list: C.List?): (number?, string?)
	if agent.crew == nil then return nil, nil end
	local crew = Crew.find(list, agent.crew)
	if crew == nil or table.find(crew.members, agent.pane) == nil then return nil, nil end
	return crew.root, crew.lane
end

-- Whether the agent's box is at the entry's path: in the same crew card, in
-- the same lane (a crew that changes lanes moves its card, and Tern loses
-- its nodes), or in a card of its own (whose lane `same` checks).
local function same_card(entry: Entry, agent: C.Agent, list: C.List?): boolean
	local root, lane = crew_of(agent, list)
	return entry.crew == root and entry.crew_lane == lane
end

-- A card or crew tab whose text box is `body` (Card.member, Card.box_key):
-- the kept box's node. A crew's root draws its crew in its card's place
-- (lib/v_lanes.luau, Crew.card), even while its own row is held; a
-- dialog's box is `scroll`. A crew member comes as its tab draws it
-- (Crew.agent: the root with its own lane and reason).
local function boxed(agent: C.Agent, list: C.List?): boolean
	if agent.state == "parked" or agent.parked == true or agent.dialog ~= nil or (agent.reason ~= nil and agent.reason.kind == "dialog") then
		return false
	end
	if agent.crew ~= nil then return crew_of(agent, list) ~= nil end
	return not crew_root(list, agent.pane)
end

local function eligible(agent: C.Agent, list: C.List?): boolean
	return (agent.lane == "needs" or agent.lane == "idle") and agent.state ~= "working" and boxed(agent, list)
end

-- The list the lanes draw from (lib/v_lanes.luau Lanes.render): a search
-- draws its matches only.
local function lanes_list(ctx: C.ViewCtx): C.List?
	return ctx.visible or ctx.list
end

-- The prompt as the transcript dates it (Prompt.peek's key); nil unknown.
local function stream_of(detail: C.Detail): string?
	local stream = detail.stream
	local started = if stream ~= nil then stream.started else nil
	return if stream ~= nil and started ~= nil then tostring(started) .. ":" .. tostring(stream.answers_at or 0) else nil
end

-- `after` kinds: a list draws an "After …" line (open_text), even an empty
-- one; nil draws none.
local function same_kinds(a: { string }?, b: { string }?): boolean
	if a == nil or b == nil then return a == b end
	if #a ~= #b then return false end
	for i, kind in a do
		if kind ~= b[i] then return false end
	end
	return true
end

-- The same replies as the box shows them (open_text): the last one's text,
-- cut and `after` kinds, and each earlier one's. A continuation can repeat
-- a text under one prompt, with other replies or kinds around it, and the
-- transcript may drop the oldest, so neither the last text nor the count
-- tells a turn. Replies that show the same keep the place, as long as the
-- answers bubble sits after as many of them (lib/v_card.luau open_text).
local function before_answer(reply: C.Reply, answered: number?): boolean
	return answered ~= nil and reply.at ~= nil and reply.at < answered
end

local function same_replies(a: C.Detail, b: C.Detail): boolean
	if a.text ~= b.text or a.cut ~= b.cut or not same_kinds(a.after, b.after) then return false end
	local x, y = a.earlier or {}, b.earlier or {}
	if #x ~= #y then return false end
	local ax = if a.stream ~= nil then a.stream.answers_at else nil
	local ay = if b.stream ~= nil then b.stream.answers_at else nil
	for i, reply in x do
		local other = y[i]
		if reply.text ~= other.text or reply.cut ~= other.cut or not same_kinds(reply.after, other.after)
			or before_answer(reply, ax) ~= before_answer(other, ay) then return false end
	end
	return true
end

-- Whether the entry is the agent's turn now, at the same path;
-- `detail`, the open card's: the same prompt and the same replies.
local function same(entry: Entry, agent: C.Agent, list: C.List?, detail: C.Detail?): boolean
	if entry.lane ~= agent.lane or entry.since ~= agent.since or entry.said ~= agent.text or not same_card(entry, agent, list) then
		return false
	end
	return detail == nil or (stream_of(detail) == entry.stream and same_replies(detail, entry.detail))
end

-- Whether the entry's box is the open card's: the open card's own, or the
-- picked member's of the open crew.
local function showing(ctx: C.ViewCtx, list: C.List, entry: Entry): boolean
	if entry.crew == nil then return entry.pane == ctx.ui.open end
	local crew = if ctx.ui.open == entry.crew then Crew.find(list, entry.crew) else nil
	return crew ~= nil and Crew.picked(ctx.ui, crew) == entry.pane
end

-- The kept reply's text, in bytes; with earlier_size, what BUDGET counts.
-- The bubble over the reply holds the user's newest answers in place of the
-- prompt when the turn has them (Prompt.decorate).
local function size_of(detail: C.Detail): number
	local size = #(detail.text or "")
	for _, reply in detail.earlier or {} do size += #reply.text end
	local stream = detail.stream
	if stream ~= nil and stream.answers ~= nil and #stream.answers > 0 then
		for _, one in stream.answers do size += #one.question + #one.answer end
	elseif stream ~= nil and stream.prompt ~= nil then
		size += #stream.prompt
	end
	return size
end

-- The earlier turn's requests that a needs-you card lists under its reply
-- ("Asked earlier", lib/v_card.luau needs_text), in bytes. They come from
-- the agent, not the kept reply, and a classifier result can add them after
-- you left, so the limit reads them from the agent at each render.
local function earlier_size(agent: C.Agent): number
	if agent.lane ~= "needs" and not agent.snoozed then return 0 end
	local size = 0
	for _, request in Model.earlier_requests(agent) do size += #request.quote end
	return size
end

local function over(entry: Entry): boolean
	return entry.closed and entry.left_at ~= nil and os.time() - entry.left_at >= require("./v_history").KEEP_S
end

-- Starts the roster's render; nil outside the agents view, which drops every
-- kept box. The closed cards that keep their box this render: the cards and
-- crew tabs you left that the lanes draw (not hidden by a search or held by
-- a close's undo time) and that still show the turn they kept, newest
-- first, while their text fits BUDGET, and the newest whatever its size.
-- The card you left since the last render becomes the newest.
function M.begin(roster: any, ctx: C.ViewCtx): Frame?
	if ctx.ui.view ~= "agents" then
		roster.scroll_memory = nil
		return nil
	end
	local memory: Memory = roster.scroll_memory or { entries = {}, seq = 0 }
	local list = lanes_list(ctx)
	local held = ctx.held or {}
	local left: { Candidate } = {}
	for pane, entry in memory.entries do
		local drawn = list ~= nil and not showing(ctx, list, entry) and held[pane] == nil
			and (entry.crew == nil or held[entry.crew] == nil)
		local agent = if drawn and list ~= nil then Crew.agent(list, pane) else nil
		if agent ~= nil and eligible(agent, list) and same(entry, agent, list, nil) and not over(entry) then
			if not entry.closed then
				memory.seq += 1
				entry.left, entry.left_at = memory.seq, os.time()
			end
			table.insert(left, { entry = entry, size = entry.size + earlier_size(agent) })
		end
	end
	table.sort(left, function(a: Candidate, b: Candidate): boolean
		return a.entry.left > b.entry.left
	end)
	local keep: { [number]: boolean } = {}
	local total = 0
	for i, one in left do
		total += one.size
		if i > 1 and total > M.BUDGET then break end
		keep[one.entry.pane] = true
	end
	local frame: Frame = { previous = memory.entries, drawn = {}, keep = keep, replaced = false }
	memory.entries = frame.drawn
	roster.scroll_memory = memory
	return frame
end

-- A card whose box scroll had not gone out when it closed (the roster's
-- frame waits FRAME_MS): its box would come back where that scroll found
-- it, so it keeps none.
function M.forget(roster: any, pane: number)
	local memory: Memory? = roster.scroll_memory
	if memory ~= nil then memory.entries[pane] = nil end
end

-- Each card or crew tab, before Card.member builds it (`open`: the open
-- card; a crew member as Crew.agent gives it). A closed one gets the detail
-- to draw its hidden box from, or nil. The open one that shows a dated
-- reply is recorded.
function M.card(frame: Frame, ctx: C.ViewCtx, agent: C.Agent, open: boolean): C.Detail?
	local pane = agent.pane
	local entry = frame.previous[pane]
	local list = lanes_list(ctx)
	if not open then
		if entry == nil or not frame.keep[pane] or not eligible(agent, list) or not same(entry, agent, list, nil) then return nil end
		entry.closed = true
		frame.drawn[pane] = entry
		return entry.detail
	end
	local detail = ctx.detail
	local stream = if eligible(agent, list) and detail ~= nil and detail.pane == pane and detail.text ~= nil then stream_of(detail) else nil
	-- The kept box's node now holds the open card's box: the place you left,
	-- or, for another turn, no reply yet or a stream, a fresh start. A box in
	-- another card or crew card is another node.
	if entry ~= nil and entry.closed and same_card(entry, agent, list)
		and (eligible(agent, list) or (agent.lane == "working" and boxed(agent, list)))
		and (over(entry) or not (stream ~= nil and same(entry, agent, list, detail))) then
		frame.replaced = true
	end
	if stream ~= nil and detail ~= nil then
		local root, crew_lane = crew_of(agent, list)
		frame.drawn[pane] = { pane = pane, crew = root, crew_lane = crew_lane, lane = agent.lane, since = agent.since, said = agent.text,
			stream = stream, detail = detail, size = require("./v_history").kept_size((ctx :: any).ui_root or ctx.ui, agent, size_of(detail)), closed = false, left = 0 }
	end
	return nil
end

return M
