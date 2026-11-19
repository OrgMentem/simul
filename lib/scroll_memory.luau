--!strict
-- Where you were in a card's text (0.178.0; user, 2026-11-18: "build A with
-- the prototype bar, 5 cards, new reply opens as today"; 2026-11-19, of
-- branch prototype/scroll-memory: "build it"). Tern keeps a scroller's offset
-- only while its node stays in the view, and a plugin can neither read an
-- offset nor scroll to one (sandbox probe, Tern 0.9.27, 2026-11-18: a text
-- box removed with its card came back at its top; one kept with `hidden`,
-- `display: none`, a zero-height clip or off screen came back where it was).
-- So each card you left keeps its text box, hidden, at the open card's path
-- (Card.member), drawn from the reply you last read; Tern keeps the offset,
-- one per client window.
--
-- Kept: the KEEP cards left most recently (`ui.recent` after the open one),
-- in the agents view, needs-you and idle cards only, once their box showed a
-- reply whose prompt the transcript dates (`stream.started`, so omp's). A
-- working card follows its stream; a parked, dialog or crew card draws its
-- text elsewhere. A new turn drops a card's box: a new `since`, lane or list
-- text, or, back on the card, a new prompt or reply. A card that a render
-- does not draw (a filter, the projects view, a project page, its close's
-- undo time) loses its box, as Tern loses the node. The memory lives with the
-- roster: a reload or a restart starts it empty.
--
-- Back on a card nothing else changes: a short reply still opens at its end
-- (Prompt.peek, as it would in a new box), so only a long reply, which opens
-- at its top, comes back to a place. A client with no offset for a box (a
-- relaunched app, the phone) shows it as a new box, so it needs no reset (a
-- review of 0.177.0's branch: skipping the peek left such boxes at the top).
local C = require("./contracts")

local M = {}

M.KEEP = 5

type Entry = { lane: string, since: number, said: string?, stream: string, detail: C.Detail, closed: boolean }
type Entries = { [number]: Entry }
-- One render: the boxes the last render kept, the ones this render keeps,
-- and whether the open card's box took over a kept box's node without its
-- place (`replaced`: the roster starts it as a new box would).
export type Frame = { previous: Entries?, drawn: Entries, replaced: boolean }

-- Starts the roster's render; nil outside the agents view, which drops every
-- kept box.
function M.begin(roster: any, ctx: C.ViewCtx): Frame?
	if ctx.ui.view ~= "agents" then
		roster.scroll_memory = nil
		return nil
	end
	local frame: Frame = { previous = roster.scroll_memory, drawn = {}, replaced = false }
	roster.scroll_memory = frame.drawn
	return frame
end

local function crew_root(list: C.List?, pane: number): boolean
	for _, crew in if list ~= nil then list.crews or {} else {} do
		if crew.root == pane then return true end
	end
	return false
end

-- A standalone card whose text box is `body` (Card.member): the kept box's
-- node. A crew's root draws its crew in its card's place (lib/v_lanes.luau
-- Crew.render), even while its own row is held; a dialog's box is `scroll`.
local function standalone(agent: C.Agent, list: C.List?): boolean
	return agent.state ~= "parked" and agent.parked ~= true and agent.crew == nil and agent.dialog == nil
		and (agent.reason == nil or agent.reason.kind ~= "dialog") and not crew_root(list, agent.pane)
end

local function eligible(agent: C.Agent, list: C.List?): boolean
	return (agent.lane == "needs" or agent.lane == "idle") and agent.state ~= "working" and standalone(agent, list)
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
-- tells a turn. Replies that show the same keep the place.
local function same_replies(a: C.Detail, b: C.Detail): boolean
	if a.text ~= b.text or a.cut ~= b.cut or not same_kinds(a.after, b.after) then return false end
	local x, y = a.earlier or {}, b.earlier or {}
	if #x ~= #y then return false end
	for i, reply in x do
		local other = y[i]
		if reply.text ~= other.text or reply.cut ~= other.cut or not same_kinds(reply.after, other.after) then return false end
	end
	return true
end

-- Whether the entry is the agent's turn now; `detail`, the open card's: the
-- same prompt and the same replies.
local function same(entry: Entry, agent: C.Agent, detail: C.Detail?): boolean
	if entry.lane ~= agent.lane or entry.since ~= agent.since or entry.said ~= agent.text then
		return false
	end
	return detail == nil or (stream_of(detail) == entry.stream and same_replies(detail, entry.detail))
end

-- A card whose box scroll had not gone out when it closed (the roster's
-- frame waits FRAME_MS): its box would come back where that scroll found
-- it, so it keeps none.
function M.forget(roster: any, pane: number)
	local entries: Entries? = roster.scroll_memory
	if entries ~= nil then entries[pane] = nil end
end

-- Each card, before Card.member builds it (`open`: the open card). A closed
-- card gets the detail to draw its hidden box from, or nil. The open card
-- that shows a dated reply is recorded.
function M.card(frame: Frame, ctx: C.ViewCtx, agent: C.Agent, open: boolean): C.Detail?
	local pane = agent.pane
	local entry = if frame.previous ~= nil then frame.previous[pane] else nil
	if not open and entry == nil then return nil end
	local recent = ctx.ui.recent
	local rank = if recent ~= nil then table.find(recent, pane) else nil
	local keeps = eligible(agent, ctx.list) and rank ~= nil and rank <= M.KEEP + (if ctx.ui.open ~= nil then 1 else 0)
	if not open then
		if entry == nil or not keeps or not same(entry, agent, nil) then return nil end
		entry.closed = true
		frame.drawn[pane] = entry
		return entry.detail
	end
	local detail = ctx.detail
	local stream = if keeps and detail ~= nil and detail.pane == pane and detail.text ~= nil then stream_of(detail) else nil
	-- The kept box's node now holds the open card's box: the place you left,
	-- or, for another turn, no reply yet or a stream, a fresh start.
	if entry ~= nil and entry.closed and (eligible(agent, ctx.list) or (agent.lane == "working" and standalone(agent, ctx.list)))
		and not (stream ~= nil and same(entry, agent, detail)) then
		frame.replaced = true
	end
	if stream ~= nil and detail ~= nil then
		frame.drawn[pane] = { lane = agent.lane, since = agent.since, said = agent.text, stream = stream, detail = detail, closed = false }
	end
	return nil
end

return M
