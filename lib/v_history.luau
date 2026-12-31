--!strict
-- The whole conversation of an agent, in its open card's text.
--
--   At rest the card is as it was: the newest turn, and nothing more. Your older
--   turns stand over it in the same text, one scroll up.
--   Away from rest a pill on the text's lower edge steps from turn to turn,
--   lists them, and goes back to the newest.
--   A rewind is on the item it goes back to: your message, another agent's, what
--   woke omp, a compaction. A press marks that item and dims what goes, and
--   nothing moves. The reply field's place says what it takes out, and decides.
--
-- The turns are yours. What other agents sent, and omp's replies to them, belong
-- to the turn they came after, on one line that opens in its place. So a message
-- from an agent never takes the place of your own newest one: the text rests at
-- that one, what came since stands at its end, the newest of it in full, and
-- while that is out of view a note tells of it.
--
-- The text comes from omp's session file, which omp/history.ts leaves in pages
-- (lib/history.luau). A draw reads no file: `V.tick` does it, after each act and
-- each new list (lib/drawer.luau `after`), and `V.after` for what a draw missed.
--
-- The pill knows its turn by style alone. Each old turn holds a copy of it that
-- sticks to the text's lower edge while the turn is at the upper edge
-- (history.css `.ar-hist-hold`), so its number and its acts are right on each
-- window at once, with no word from here. In a rewind and under the list the
-- turn is known here: one pill over the text's corner, in the same place.
--
-- A step puts turns on both sides of its destination in a new box. Place it
-- once, in that draw; the reader owns the scroll from then on.

local C = require("./contracts")
local Cold = require("./cold")
local Commands = require("./commands")
local U = require("./ui")
local History = require("./history")
local Model = require("./model")
local Progress = require("./progress")
local Prompt = require("./v_prompt")
local Steps = require("./steps")
local Stream = require("./v_stream")
local Transcript = require("./transcript")
local TurnCopy = require("./turn_copy")

local V = {}

type Turn = History.Turn
type Unit = History.Unit

local function ms(): number return if tern ~= nil then tern.now() else 0 end
-- A turn of yours, and the turns that other agents opened after it.
export type Group = { turn: Turn, after: { Turn } }
-- What was read of a run of steps or of a long message: nil while it is on its way.
type Read = {
	items: { C.StreamItem }?, omitted: number?, text: string?, failed: boolean?, revision: string?,
	recovery: ("mismatch" | "retry" | "retried")?,
}
type Shown = { at: number?, msg: string?, id: string?, agent: C.Agent, detail: C.Detail?, over: boolean }
-- A tap keeps this page of targets. The new snap point measures the text
-- for tracking the reader, not for moving buttons under the pointer.
type Strip = { first: number, last: number, heights: { [number]: number }, height: number?, padded: boolean }
-- What the last report of one client told, as `St` holds it for the client you scroll.
type View = {
	rest: number?, at_end: number?, content: number?, wide: number?, high: number?,
	top: number?, from_end: number?, reported: number?, grew: string?,
}

export type St = {
	-- What the last render knew: your turns before the newest one; the newest one,
	-- nil while the card's own nodes draw it; what other agents opened since, the
	-- card's own turn last. `n`: the number of the card's own turn. `known`: the
	-- index once held it, so nothing before it is missing.
	index: History.Index?, src: History.Source?, known: boolean, n: number, opened_at: number,
	total: number?, indexed: boolean?, -- your turns, and whether an index told them, at the last draw
	old: { Group }, own: Group?, side: { Turn }, session: string?,
	own_at: number?, own_msg: string?, -- the card's own turn: when it began, and the omp message that opened it
	own_id: string?, uncertain: boolean?, -- prompt entry, and whether the index cannot identify the visible turn
	told: number?, -- that date once the session was read after the turn's end
	-- What the card drew its own turn from, and the same for those that are over: what
	-- you read keeps its form when another turn takes the card's own place.
	last: Shown?, over: { Shown },
	-- What is open, what was read for that, and what a draw missed of it.
	open: { [string]: boolean }, reads: { [string]: Read }, wants: { [string]: Read }, waiting: boolean?,
	folded: number, -- how many of `side` are on its line: what the text began with, so nothing you read folds away
	-- The box: the key Simul gives it, the key it has, the key on the screen, how
	-- many times it was new, and its card's path. `pin`: at rest it keeps to its end
	-- (a turn that runs, a short reply), else it opens at the newest turn's start.
	base: string?, box: string?, seen: string?, gen: number, path: string?, asks: boolean, runs: boolean, pin: boolean, wants_pin: boolean,
	began: boolean, -- the text began at a turn, not at rest
	at_prompt: boolean?, -- the newest turn starts at its original prompt, not the answers or question
	missing_prompt: boolean?, -- the answers are here but their original prompt is not
	-- The turn it began at; one past the old ones: your newest; a half more: what
	-- other agents sent after it.
	from: number,
	-- The old turns that are drawn: `from` and the next few, then more on both
	-- sides as you come near them (`upto` nil: to the end). `waits`: some are on
	-- their way; `room`: down to this one, with a line of room for them.
	first: number, upto: number?, waits: boolean, room: number?, more: boolean?, joined: boolean?,
	-- The text before the last backward join; same first: trimmed back to it. `heights`: on the other clients.
	back: { first: number, height: number?, heights: { [number]: number? } }?,
	opener: number?, -- estimated height of what the newest turn has over its place of rest: the original prompt above your answers, or the work above a question
	top: number?, high: number?, -- how far the text's start is over its box, as it last came to rest, and how high that is
	older: boolean?, -- the last report showed a move toward older turns
	dir: number, begun: number, quick: boolean?, stepped: number?, -- a step's motion
	at: number?, -- the turn a step went to, until you scroll
	arrow: { box: string, client: number, gen: number, up: boolean, first: number }?, -- the drawing still sending taps to this step
	land: boolean?, -- one inner scroll: true pending, false sent, nil released
	at_end: number?, rest: number?, from_end: number?, -- how far that turn, the place of rest and you are from the text's end
	content: number?, grew: string?, -- its height, and what changed it, when not the newest turn: "over" or "under" what you read
	reported: number?, -- the first turn drawn when that height was reported
	counted: Layout?, -- the text as it was drawn at that report
	headed: boolean?, -- your message, or the work, stands over the newest turn's place of rest
	late: { string }?, -- what the last draw held back (`holds`)
	hid: boolean?, -- it does not yet, on the way to a place without it
	sizes: { [number]: number }, -- estimated heights of the turns in the scroller
	wide: number?, measured: boolean?, -- viewport width; this box still has a valid measured turn boundary
	marked: { turn: number, top: number, bottom: number }?, -- the reading mark and its interval in the text
	strip: Strip?, -- positions held across taps on this page
	padded: boolean?, -- the newest reply keeps its old viewport of space for this box
	client: number?, views: { [number]: View }, -- the connection whose reports these are; what the other ones told of this box
	placed: number?, -- when Simul last scrolled this box
	greeted: { [number]: boolean }, -- the connections that came later and got a line down (`V.greet`)
	settled: boolean?, -- older turns stand over the place that the text began at, and can give way to it
	topped: { [number]: boolean }?, -- the clients whose box is back at the very top of its text, until each scrolls (0: any)
	off: boolean?, free: boolean?, -- the box is not at its end; it lets go of it
	away: boolean, touched: boolean?,
	scrolled: number?, -- when you last scrolled or stepped in the card
	works: boolean?, -- its agent worked, at the last draw
	list: boolean, opened: boolean?, listed: boolean?, closed: number?, around: number?, -- the list; it just came; it told `at`; when a press beside it closed it; the turn it is drawn around
	-- A rewind: the place of its cut; where it opens, and whether that may be out
	-- of view; it was opened at rest; its cut went to another turn; it was made.
	-- `aimed`: the cut as the last draw showed it; `cut_id`: the entry it is on;
	-- `lost`: that is not in the conversation any more; `cut_of`: the card's own turn
	-- as it was sent; `held`: it was made, and the text stands as it was until the
	-- card has the turn that is left.
	cut: number?, aimed: number?, cut_id: string?, lost: boolean?, want: number?, want_id: string?, far: boolean?, rested: boolean?, moved: boolean?, went: boolean?,
	cut_of: { at: number?, msg: string? }?, held: Held?,
	cold: any, -- the context line's press areas (lib/compact_sheet.luau, lib/quota.luau)
	can: boolean?, -- omp can rewind now
	size: number, -- the text drawn, in bytes, for lib/scroll_memory.luau
	last_text: any?, -- the text as the last render drew it, for the box a card keeps when you leave it
	goal: Goal?, -- the place this box still has to go back to
	stays: Spot?, -- the place it came back to with no scroll, so no report measured it; until you scroll
	read: number, -- when you last opened the card or left it (`V.KEEP_S`)
	newest: Own?, -- the card's own turn at the last draw that knew it
	answers: { turn: Own, at: number }?, -- when you last answered in the card then (0 for never)
	nest: string?, -- where in it the card's own nodes are
}
-- The card's own turn when a rewind was made (`at`, `msg`), whether that turn is
-- gone as a whole, and all that the text shows at rest; the index of then; how long
-- to wait. `still`: the box stands as it was; else the card came to another place.
type Held = { at: number?, msg: string?, whole: boolean, all: boolean, index: History.Index?, till: number, still: boolean, timed: boolean? }

-- Where you stopped reading, for a card whose box Tern no longer has: another
-- card's kept box took its room, the card changed lanes, or the plugin loaded
-- again. `at`, `msg`, `id`, `said`, `more`: your newest turn then, its reply and the
-- ones before that; a newer one opens at rest. `turn`: a step's turn (`part`: what
-- others sent after it, or its prompt) before its first report; else `top` px into
-- the text from turn `first` to turn `last` (nil: to the end; "": the newest).
-- `answered`, `answer`: when you last answered a question in it (0 for never) and
-- what; `omitted`: how many of its first steps the card had dropped.
-- `side`: the first message of another agent that stands in full. `live`, with
-- messages of other agents: the newest turn of all.
-- A px place needs the text it was measured in: `from`: the turn it began at
-- (`half`: what others sent after it); `over`: `first` is past your newest turn;
-- `alone`: no turns had joined; `headed`: `St.headed`; `prompted`: `St.at_prompt`;
-- `pending`: what was open but not read yet. `read`: `St.read`.
export type Spot = {
	session: string, at: number?, msg: string?, id: string?, said: string?, more: string?, runs: boolean?,
	answered: number?, answer: string?, omitted: number?,
	turn: string?, part: ("side" | "prompt")?, first: string?, last: string?, side: string?, open: { string }?,
	top: number?, content: number?, wide: number?, rest: number?,
	padded: boolean?, -- `St.padded`
	read: number?,
	live: Own?, from: string?, half: boolean?, over: boolean?, alone: boolean?, headed: boolean?, prompted: boolean?, pending: { string }?,
}
-- A turn by its entry, or your newest one then: a number can change.
type Ref = { id: string?, own: Own? }
type Layout = {
	first: Ref, last: Ref?, from: Ref, half: boolean?, over: boolean?, alone: boolean?, headed: boolean?, prompted: boolean?,
	padded: boolean?, side: string?, pending: { string }?,
}
-- `lines`: to scroll after this draw; `sent`: scrolled `from` there, its report is
-- on its way;
-- `far`: its pages come from another host, which can take until `last`; `asks`:
-- after a load, the quick repeats that are left (ASKS); nil once a report came. `here`: the open card
-- moved while you read an older turn.
type Own = { at: number?, msg: string?, id: string? }
type Goal = { spot: Spot, till: number, last: number, far: boolean?, drawn: boolean?, lines: number?, sent: number?, from: number?, tries: number, timed: number?, asks: number?, here: boolean? }

-- A place in the text: turn `n`, and unit `i` of it (1: what opened it).
local UNITS = 2 ^ 20
local function place_of(n: number, i: number): number return n + (i - 1) / UNITS end
local function split(place: number): (number, number)
	local n = math.floor(place)
	return n, math.round((place - n) * UNITS) + 1
end
local function place_text(place: number): string
	local n, i = split(place)
	return n .. ":" .. i
end
local function read_place(text: string): number?
	local n, i = string.match(text, "^(%d+):(%d+)$")
	return if n ~= nil then place_of(tonumber(n) :: number, tonumber(i) :: number) else nil
end

-- The upper edge may still move when we join older turns.
local function more_above(st: St, total: number): boolean
	return st.first > 1 or (st.opener ~= nil and not st.at_prompt and not st.joined and st.from >= total)
end

-- A scrolled line is not higher than this.
local LINE = 20
-- How long the text stands after a rewind, at most, for the turn that is left.
local HELD_MS = 5000
-- How many later turns to include when rebuilding a card at a new path.
local SOON = 2
-- Keep the offset small. Above 32768px Tern 1.0.4 can round a touch
-- delta far enough to stop a flick mid-scroll. Page bytes approximate
-- the space the turns take; allow a whole turn even if it alone is larger.
V.JOIN, V.JOIN_BYTES = 24, 24 * 1024
local TRIM_AT = 24 * 1024 -- px, leaving room for another flick
-- The list draws this many turns before and after the one it opens at.
V.ROWS = 60
-- How long a card keeps your place after you left it; then it opens at rest.
V.KEEP_S = 600
local function fresh(read: number?): boolean return read ~= nil and os.time() - read < V.KEEP_S end
-- A turn that ends in the open card leaves you where you read only when you scrolled
-- this short a time ago.
local READING_MS = 60000
-- How long a client can take to tell of a scroll that Simul asked for.
local PLACED_MS = 5000

-- The state of a roster's cards. A crew member draws from a copy of the ctx,
-- whose `ui_root` is the roster's own.
-- `shown`: the open card of the last draw; `kept`: the draw that last kept a
-- card's box (`V.kept`); `drew`: this draw has the open card; `body`: what the last
-- draw put on the screen; `out`: something else was there since the open card was.
-- `spots`: where you were in each card, for a box that Tern lost; `line`: the px
-- of one scrolled line, once two reports agreed on it; `near`: what one told;
-- `doubt`: that was another height than `line`; `loaded`: they came from a save,
-- and no card was drawn since; `sends`: `V.expect`, oldest first.
type Send = { id: string, session: string, text: string, till: number? }
-- `conns`: the connections of the last look (lib/return_key.luau `seen`).
type Store = { conns: { [number]: boolean }?, sends: { Send }, cards: { [number]: St }, shown: number?, renders: number, kept: { [number]: number }, drew: boolean?, body: any, out: boolean?, spots: { [number]: Spot }, line: number?, near: number?, doubt: boolean?, loaded: boolean? }
local function store(ui: any): Store
	local all = ui.history
	if all == nil then
		all = { cards = {}, shown = nil, renders = 0, kept = {}, body = nil, spots = {}, sends = {} }
		ui.history = all
	end
	return all
end
local function owner(ctx: C.ViewCtx): any return (ctx :: any).ui_root or ctx.ui end

-- Turns ------------------------------------------------------------------------------------

local function yours(turn: Turn): boolean
	return turn.who ~= "agent" or (turn.answers or 0) > 0
end

-- The first `count` turns of the index as your turns, each with those that other
-- agents opened after it. Turns before your first one, and all of a worker's,
-- which are its lead's, stand for themselves. (`skip`: turns that the index leaves out.)
local grouped: { [any]: { [number]: { Group } } } = setmetatable({}, { __mode = "k" }) :: any
function V.groups(index: History.Index, count: number): { Group }
	local have = grouped[index]
	if have == nil then
		have = {}
		grouped[index] = have
	end
	if have[count] ~= nil then return have[count] end
	local out: { Group } = {}
	for n = (index.skip or 0) + 1, math.min(count, #index.turns) do
		local turn = index.turns[n]
		local last = out[#out]
		if yours(turn) or last == nil or not yours(last.turn) then
			table.insert(out, { turn = turn, after = {} })
		else
			table.insert(last.after, turn)
		end
	end
	have[count] = out
	return out
end

-- How a text begins: its first line of prose, for the note.
local function first_line(text: string): string
	if string.find(text, "%S") == nil then return "" end
	local prose = string.gsub(text, "```.-```", "")
	for line in string.gmatch(prose, "[^\n]+") do
		if string.match(line, "^%s*[|#%-]") == nil and string.find(line, "%S") ~= nil then
			local plain = string.gsub(string.gsub(line, "%*%*", ""), "`", "")
			return U.clip((string.gsub(string.gsub(plain, "^%s*%d+%.%s+", ""), ":%s*$", "")), 200)
		end
	end
	return if string.find(text, "|", 1, true) ~= nil then "A table" else "A code block"
end

-- The card's own turn when another agent opened it, as the index would tell it.
-- Nil for yours, and for one in which you answered omp's question.
local function opener_of(stream: C.Stream): string?
	if stream.guest ~= nil or (stream.answers ~= nil and #stream.answers > 0) then return nil end
	local irc = stream.start_irc
	return if irc ~= nil then irc.label or ("Agent " .. irc.from) else (TurnCopy.body(stream.prompt or ""))
end
-- Whether a message of yours opened it. omp's outline names that one, also while
-- the index has it not yet.
local function by_you(stream: C.Stream?): boolean
	return stream ~= nil and stream.guest == nil and stream.start_irc == nil and (TurnCopy.body(stream.prompt or "")) == nil
end
local function own_detail(ctx: C.ViewCtx, agent: C.Agent): C.Detail?
	local detail = ctx.detail
	return if detail ~= nil and detail.pane == agent.pane then detail else nil
end
local function own_stream(ctx: C.ViewCtx, agent: C.Agent): C.Stream?
	local detail = own_detail(ctx, agent)
	return if detail ~= nil then detail.stream else nil
end
local function other_turn(ctx: C.ViewCtx, agent: C.Agent, stream: C.Stream, n: number, index: History.Index?): Turn?
	local from = opener_of(stream)
	if from == nil then return nil end
	local known: any = if index ~= nil then index.turns[n] else nil
	local turn: any = if known ~= nil then table.clone(known) else { n = n, head = "", steps = 0, edits = 0, page = "" }
	turn.who, turn.from, turn.at = "agent", from, stream.started
	turn.live, turn.busy, turn.said = true, agent.state == "working", first_line((ctx.detail :: C.Detail).text or "")
	return turn
end

-- Whether the units of these turns are here. What is missing is wanted then
-- (`History.fetch` reads it, never in a draw).
local function have(st: St, turns: { Turn }): boolean
	local all = true
	for _, turn in turns do
		if st.src == nil or History.turn(st.src :: any, turn.n) == nil then all = false end
	end
	return all
end
-- Whether units of these turns are still on their way from another host.
local function coming(st: St, turns: { Turn }): boolean
	for _, turn in turns do
		if st.src ~= nil and History.turn(st.src :: any, turn.n) == nil and History.comes(st.src :: any, turn.n) then return true end
	end
	return false
end
-- The entry of the item at `place`, nil while the index has none.
local function id_at(st: St, place: number): string?
	local n, i = split(place)
	if n == st.n and i == 1 and st.own_id ~= nil then return st.own_id end
	local turn = if st.index ~= nil then st.index.turns[n] else nil
	if turn == nil or i == 1 then return if turn ~= nil then turn.id else nil end
	local units = History.turn(st.src :: any, n)
	return if units ~= nil and units[i] ~= nil then units[i].id else nil
end
-- Puts the cut on the item at `place`; or a rewind that opens now is to open there.
local function cut_at(st: St, place: number) st.cut, st.cut_id = place, id_at(st, place) end
local function open_at(st: St, place: number) st.want, st.want_id = place, id_at(st, place) end

local function refresh(ctx: C.ViewCtx, st: St, agent: C.Agent)
	local src: History.Source? = (ctx :: any).history
	local index = if src ~= nil and src.session ~= nil and src.session == st.session then src.index else nil
	local stream = own_stream(ctx, agent)
	local started = if stream ~= nil then stream.started else nil
	local msg = if stream ~= nil and stream.start_irc ~= nil then stream.start_irc.id else nil
	local id = if stream ~= nil then stream.prompt_id else nil
	-- An index from before the card's own turn can miss turns: until one held it, the card has none.
	if index ~= nil and not st.known then
		if stream ~= nil and History.fresh(src :: any, started, msg, id) then st.known = true else index = nil end
	end
	local count, uncertain = 0, false
	if index ~= nil then
		count, uncertain = History.old(index, started, msg, id)
		-- A newer turn is not on screen. Its id cannot vouch for this rewind.
		uncertain = uncertain or count + 1 < #index.turns
		local turn = index.turns[count + 1]
		if not uncertain and turn ~= nil and id == nil and msg == nil and stream ~= nil then
			-- An older writer may have only the time. A single nearby entry
			-- on a different branch can still belong to a different prompt.
			local prompt = stream.prompt
			if by_you(stream) then
				uncertain = turn.who ~= "you" or (prompt ~= nil and prompt ~= turn.head
					and not History.agrees(require("./progress").line(prompt, 140), turn.head))
			else
				uncertain = turn.who ~= (if stream.guest ~= nil then "guest" else "agent")
			end
		end
	end
	local had, n, at, by, previous = st.index, st.n, st.own_at, st.own_msg, st.own_id
	st.src, st.index, st.n, st.own_at, st.own_msg, st.own_id, st.uncertain = src, index, count + 1, started, msg, id, uncertain
	if index ~= nil and index ~= had then
		-- A rewind can restore the very same page before we see the change.
		for _, read in st.reads do
			if read.recovery == "mismatch" then
				read.failed, read.recovery = nil, "retry"
			end
		end
	end
	if agent.state ~= "idle" then st.told = nil elseif src ~= nil and src.ran then st.told = started end
	-- The place of an item in the new index, and whether it is not there any more.
	local function stays(place: number, expected: string?): (number, boolean)
		local on, i = split(place)
		if on == n and expected == nil then
			-- A cut opened before either reader knew the entry. Do not let
			-- the first index move it onto a prompt that came in the meantime.
			local detail = if st.last ~= nil then st.last.detail else nil
			local was = if detail ~= nil then detail.stream else nil
			if at ~= started or by ~= msg or (was ~= nil and stream ~= nil and was.prompt ~= stream.prompt) then return place, true end
		end
		if index ~= nil and index ~= had then
			-- The turn that was the card's own can have another number now: an index that
			-- comes, or has more, tells of turns before it.
			local indexed = i == 1 and had ~= nil and had.turns[on] ~= nil
			if on == n then on = History.old(index, at, by, if i == 1 then expected else previous) + 1 end
			place = place_of(on, i)
			-- Once the index held this prompt, only the index can say it
			-- survived a branch change. The feed may still show the old one.
			if indexed and expected ~= nil then return place, index.turns[on] == nil or index.turns[on].id ~= expected end
			local now = id_at(st, place)
			return place, expected ~= nil and now ~= expected and (now ~= nil or index.turns[on] == nil or have(st, { index.turns[on] }))
		end
		-- A replacement index can arrive a draw before its pages.
		if i > 1 and expected ~= nil and index ~= nil then
			local units = History.turn(st.src :: any, on)
			return place, units ~= nil and (units[i] == nil or units[i].id ~= expected)
		end
		-- (Another turn came, and no index tells which number that one has now.)
		return place, on == n and expected ~= nil and id_at(st, place) ~= expected
	end
	local gone = false
	if st.cut ~= nil then st.cut, gone = stays(st.cut, st.cut_id) end
	if gone then st.lost = true end
	if st.want ~= nil then st.want, gone = stays(st.want, st.want_id) end
	if gone then st.lost = true end
	local groups = if index ~= nil then V.groups(index, count) else {}
	st.old, st.own, st.side = groups, nil, {}
	-- An open question is the newest thing, whoever's turn it is in.
	local asks = agent.state ~= "idle" and agent.state ~= "working"
	local last = groups[#groups]
	local other = if stream ~= nil and not asks and last ~= nil and yours(last.turn) then other_turn(ctx, agent, stream, count + 1, index) else nil
	if other ~= nil then
		st.old, st.own = table.move(groups, 1, #groups - 1, 1, {} :: { Group }), last
		st.side = table.clone(last.after)
		table.insert(st.side, other)
	end
end

local function total_of(st: St): number return #st.old + 1 end
local function group_at(st: St, g: number): Group? return st.old[g] or (if g == total_of(st) then st.own else nil) end
-- The number of your turn that holds turn `n`.
local function number_of(st: St, n: number): number
	for g = #st.old, 1, -1 do
		if st.old[g].turn.n <= n then
			local own = st.own
			local newest = if own ~= nil then own.turn.n else st.n
			return if n >= newest then #st.old + 1 else g
		end
	end
	return total_of(st)
end

function V.new(): St
	return {
		known = false, n = 1, opened_at = ms(), old = {}, side = {}, over = {}, open = {}, reads = {}, wants = {}, folded = 0,
		gen = 0, asks = false, runs = false, pin = false, wants_pin = false, began = false, from = 0, first = 0,
		waits = false, dir = 0, begun = 0, away = false, list = false, sizes = {}, size = 0, read = os.time(), views = {}, greeted = {},
	} :: any
end

-- Whether a card shows its conversation: of an omp that runs or sleeps, here or
-- on a host whose Simul sends it.
function V.can(agent: C.Agent): boolean
	if agent.state == "parked" or agent.parked == true or agent.window ~= nil then return false end
	-- That host names the program that Tern started, often a shell with an omp in it.
	if agent.remote ~= nil then return agent.remote.history == true and not require("./move_panes").other_agent(agent.program) end
	return agent.program == nil or agent.program == "omp"
end
local function session_of(agent: C.Agent): string? return (require("./rewind_card") :: any).session_of(agent) end

-- Do not alternate between a new key and the original: a late report of
-- the first box would move the third one's reading state. A question's
-- fields have the key in their paths (`C.ask_box`).
local gens = 0
local function other_key(st: St)
	local base = st.base
	if base == nil then return end
	gens += 1
	st.box = if st.seen ~= nil then base .. "-g" .. gens else base
end

-- How long a card waits for its conversation to go back to a place in it, and
-- then for the report of the scroll.
local GOAL_MS, REPORT_MS, FAR_MS = 6000, 1500, 10000
-- The most lines in one frame. A place further down takes more frames.
local MOST = 2000
-- After a load Tern drops a scroll that comes before it first shows the block,
-- which can be on a hidden tab for hours, and nothing tells when it shows. So the
-- scroll goes out again until it reports, you act or a reply comes: ASKS times
-- after ASK_MS, then each HIDDEN_MS. Each time in a new box, which begins at its
-- top, so it cannot add to one that did come.
local ASK_MS, ASKS, HIDDEN_MS = 700, 3, 2000
local function ask_wait(goal: Goal): number return if goal.asks == 0 then HIDDEN_MS else ASK_MS end
local function goal_of(spot: Spot?): Goal?
	return if spot ~= nil then { spot = spot, till = ms() + GOAL_MS, last = ms() + FAR_MS, tries = 0 } else nil
end

-- You act or scroll first. A box that did not move yet gets its older turns as
-- a new one does.
local function give_up(st: St)
	if st.goal ~= nil and st.goal.sent == nil and st.top == nil then st.joined = nil end
	st.goal = nil
end

-- A card's state from the start; `had`: the key its box has on the screen.
local function start_of(all: Store, pane: number, session: string?, had: string?): St
	local st = V.new()
	st.session = session
	local spot = all.spots[pane]
	if spot ~= nil and not fresh(spot.read) then
		all.spots[pane] = nil
	elseif spot ~= nil and spot.session == session then
		st.goal, st.read = goal_of(spot), spot.read :: number
	end
	st.box, st.seen = had, had
	all.cards[pane] = st
	return st
end
-- You open the card now, or leave it.
local function touch(all: Store, pane: number)
	local st, spot, now = all.cards[pane], all.spots[pane], os.time()
	if st ~= nil then st.read = now end
	if spot ~= nil then spot.read = now end
end
-- Before another card, a page or nothing takes the open card's place.
local function left(all: Store)
	if all.shown ~= nil and not all.out then touch(all, all.shown) end
end
local function state(ctx: C.ViewCtx, agent: C.Agent, look: boolean?): St
	local all = store(owner(ctx))
	local st, session = all.cards[agent.pane], session_of(agent)
	if st == nil or st.session ~= session then
		local cut = st ~= nil and st.cut ~= nil
		st = start_of(all, agent.pane, session, if st ~= nil then st.box else nil)
		look, st.lost = true, cut or nil -- (Its rewind was in the other session.)
	end
	if look then refresh(ctx, st, agent) end
	return st
end

-- A jump to the newest message can already be at rest. In that case
-- keep the quick replies, just as when the card first opened.
local function away_at(st: St, at: number): boolean
	local total = total_of(st)
	return at < total or (at == total and (st.runs or st.opener ~= nil))
end

-- What the next report of each client tells of its height: a change over or under
-- what you read.
local function grow(st: St, how: string)
	st.grew = how
	for _, view in st.views do
		-- (After both, its height tells nothing.)
		if view.grew ~= nil and view.grew ~= how then view.content = nil end
		view.grew = how
	end
end
V.grow = grow

-- A new box, whose text begins at turn `at` (nil: at rest).
local function renew(st: St, at: number?, prompt: boolean?)
	local total = total_of(st)
	st.gen += 1
	other_key(st)
	-- An ordinary step returns to the question or reply. A prompt mark
	-- targets the message above it, even in a turn that has finished.
	if at ~= nil and ((at == total and not st.runs and not prompt) or (at > total and #st.side == 0)) then at = nil end
	st.at_prompt = at == total and prompt
	st.at, st.began, st.away = at, at ~= nil, at ~= nil and away_at(st, at)
	if at == nil then st.pin = st.wants_pin end
	st.from = at or total
	st.back, st.measured, st.marked, st.strip, st.padded = nil, nil, nil, nil, nil
	st.folded = #st.side - 1
	st.first, st.upto = math.ceil(st.from), if at == nil or at >= total then nil else math.floor(at) + SOON + 0.5
	st.waits, st.room, st.more, st.joined, st.top, st.at_end, st.content, st.grew, st.off, st.free = false, nil, nil, nil, nil, nil, nil, nil, nil, nil
	st.list, st.listed, st.touched, st.held, st.land = false, nil, nil, nil, nil
	st.client, st.views, st.greeted, st.placed, st.topped = nil, {}, {}, nil, nil
	st.over, st.stays = {}, nil
	-- (The new box starts at its top again.)
	local goal = st.goal
	if goal ~= nil then goal.drawn, goal.lines, goal.sent = nil, nil, nil end
end
-- The same where the card stands in another place on the screen, or comes back to
-- it: Tern makes a new scroller there, at its top.
local current: (st: St) -> (number, boolean)
local function anew(st: St)
	local prompt = st.at_prompt and st.from == total_of(st)
	if st.cut ~= nil then renew(st, number_of(st, (split(st.cut))), prompt)
	elseif not st.began and not st.away then renew(st, nil)
	elseif st.at ~= nil and not st.listed then renew(st, st.at, prompt)
	else
		-- You scrolled by hand. In the newest turn that is no turn to begin at: it
		-- rests, or goes back to the place that still counts (`move`).
		local g = math.floor((current(st)))
		renew(st, if g < total_of(st) then g else nil, prompt)
	end
end

-- Reading ----------------------------------------------------------------------------------

-- The turns whose units the groups from `a` to `b` draw.
local function drawn_of(st: St, a: number, b: number): { Turn }
	local out: { Turn } = {}
	for g = math.max(1, a), math.min(b, total_of(st)) do
		local group = group_at(st, g)
		if group == nil then continue end
		table.insert(out, group.turn)
		for _, turn in group.after do
			-- A closed line shows only the compactions in what it holds.
			if st.open[g .. "-s"] or (turn.compactions or 0) > 0 then table.insert(out, turn) end
		end
	end
	return out
end
-- Reads them now (not in a draw).
local function load(st: St, h: { reader: History.Hands }, a: number, b: number)
	if not have(st, drawn_of(st, a, b)) then History.fetch(st.src :: any, h.reader) end
end
-- How far the text draws on from turn `g`, back (-1) or forward: some turns, or
-- fewer when they are long.
local weights: { [any]: { number } } = setmetatable({}, { __mode = "k" }) :: any
local function reach(st: St, g: number, step: number): number
	local index = st.index
	if index == nil then return g end
	local weight = weights[index]
	if weight == nil then
		-- A page's bytes, over the turns that lie on it.
		weight = table.create(#index.turns, 0)
		for _, page in index.pages do
			local share = page.bytes / math.max(1, page.last - page.first + 1)
			for n = page.first, math.min(page.last, #weight) do weight[n] += share end
		end
		weights[index] = weight
	end
	local bytes, to = 0, g
	while st.old[to + step] ~= nil and math.abs(to - g) < V.JOIN do
		local group = st.old[to + step]
		bytes += weight[group.turn.n] or 0
		for _, turn in group.after do
			if st.open[(to + step) .. "-s"] or (turn.compactions or 0) > 0 then bytes += weight[turn.n] or 0 end
		end
		if bytes > V.JOIN_BYTES and to ~= g then break end
		to += step
	end
	return to
end

-- For a step the text on both sides must exist before the first drag.
-- It is the same bounded page as a join, without a delayed scroll or a
-- dependency on the viewer reporting that it came to rest.
local function begin(st: St, at: number?, dir: number?, strip: Strip?, prompt: boolean?)
	st.goal = nil
	renew(st, at, strip ~= nil or prompt)
	local total = total_of(st)
	-- At rest, open an unpinned turn at the top of its own box and join
	-- older turns above it as on first open. A reveal can move the lane.
	if st.began or st.cut ~= nil or st.pin then
		-- The marks keep their positions, not the old page of text. A tap
		-- can load any of those turns with the usual byte limit.
		st.strip = strip
		st.first = reach(st, math.min(total, st.first), -1)
		-- Preserve a measured page's lower edge if we add text above it.
		-- Keep this layout even after scrolling releases the targets.
		st.padded = strip ~= nil and strip.padded and st.first < strip.first
		-- At the first prompt there is no placement scroll to ask for more.
		-- A tap includes the usual automatic join in the first draw. Otherwise
		-- the thumb grows to cover three turns, then shrinks again.
		if st.upto == nil then
			st.joined = true
		elseif st.from ~= 1 then
			st.upto, st.joined = reach(st, math.floor(st.from), 1) + 0.5, true
		elseif strip ~= nil then
			local edge = math.floor(st.upto)
			local last = reach(st, edge, 1)
			-- Leave an outstanding remote join to V.after. Do not extend
			-- the page with placeholders for turns still in transit.
			if st.src == nil or st.src.far == nil or not coming(st, drawn_of(st, edge + 1, last)) then
				st.upto, st.joined = last + 0.5, true
			end
		end
		if (st.began or st.cut ~= nil) and (st.first < math.ceil(st.from) or (st.opener and st.from == total and not st.at_prompt)) then
			st.land = true
		end
	end
	local now = ms()
	-- The mark identifies the destination. Only steps slide the text in.
	st.dir, st.begun = if strip ~= nil then 0 else dir or 0, now
	st.quick = st.dir ~= 0 and st.stepped ~= nil and now - (st.stepped :: number) < 450 or nil
	st.stepped = if st.dir ~= 0 then now else nil
end

-- The pill ---------------------------------------------------------------------------------

local function key_of(node: any): string?
	return if type(node) == "table" and node.p ~= nil then node.p.key else nil
end
local function class_has(node: any, word: string): boolean
	return type(node) == "table" and node.p ~= nil and string.find(node.p.class or "", word, 1, true) ~= nil
end

local function seg(key: string, icon: string?, words: string?, title: string, act: string?, class: string?): any
	return U.el("button", {
		key = key, class = "ar-s-seg ar-hist-seg" .. (class or "") .. (if act == nil then " is-off" else " ar-press"), title = title,
		attrs = { ["aria-label"] = title }, actions = if act ~= nil then { click = act } else nil,
	}, { if icon ~= nil then U.icon(icon) else nil, if words ~= nil then U.text("ar-s-seg-n", words, "n") else nil })
end

-- The pill for turn `g`; `up` and `down`: where its arrows go. The stepper is
-- last, in the corner, so it keeps its place when a rewind drops the other.
local function pill(st: St, pane: number, box: string?, g: number, up: number?, down: number?, newest: boolean?): any
	local kids: { any } = {}
	-- Cached turns take the box from the event path, so their pills survive a step.
	local arrow = "hist-arrow=" .. pane .. ":" .. (box or "") .. ":"
	if newest then table.insert(kids, seg("new", nil, "Newest", "Back to your newest turn", "hist-new=" .. pane)) end
	table.insert(kids, seg("up", "chev-up", nil, "Your turn before", if up ~= nil and up >= 1 then arrow .. "up:" .. up else nil, " is-step"))
	table.insert(kids, seg("num", nil, g .. "/" .. total_of(st), "All your turns", "hist-list=" .. pane .. ":" .. g, " is-num" .. (if st.list then " is-on" else "")))
	table.insert(kids, seg("down", "chev", nil, "Your turn after", if down ~= nil then arrow .. "down:" .. down else nil, " is-step"))
	return U.div("ar-s-pill ar-hist-pill", kids, "pill")
end
-- The pill of an old turn, or of the newest one while it runs.
local function turn_pill(st: St, pane: number, g: number, up: number): any
	return pill(st, pane, nil, g, up, if g < total_of(st) then g + 1 else nil, true)
end

-- A rewind ---------------------------------------------------------------------------------

-- Where omp goes for a rewind to `place`, and whether its text comes back: that
-- of a message of yours. omp goes before a user-role message, and to any other
-- entry: so an item of another kind names the entry before it (`to`, false when
-- there is none to go to).
local function target_of(st: St, place: number): (string?, boolean)
	if st.uncertain then return nil, false end
	local n, i = split(place)
	local index = st.index
	local turn: any = if index ~= nil then index.turns[n] else nil
	if turn == nil then return nil, false end
	if i == 1 then
		if turn.to == false then return nil, false end
		return turn.to or turn.id, turn.who == "you" and turn.to == nil
	end
	local units = if st.src ~= nil then History.turn(st.src :: any, n) else nil
	local unit: any = if units ~= nil then units[i] else nil
	if unit == nil or unit.to == false then return nil, false end
	return unit.to or (if unit.k == "prompt" then unit.id else nil), false
end

-- Whether omp can go to before the message of the card's own turn
-- (lib/v_prompt.luau). omp's outline names that of yours, also while the index has
-- it not yet.
function V.offers(ctx: C.ViewCtx, agent: C.Agent): boolean
	if not V.can(agent) or agent.remote ~= nil then return false end
	local st = state(ctx, agent)
	if st.index ~= nil and st.index.turns[st.n] ~= nil then return target_of(st, place_of(st.n, 1)) ~= nil end
	return by_you(own_stream(ctx, agent))
end

-- The rewind's button on the item at `place`, nil where omp cannot go. On the
-- item of the cut it closes the rewind again.
local function button(st: St, pane: number, place: number): any?
	local cut = st.cut
	if cut ~= place and ((cut == nil and not st.can) or target_of(st, place) == nil) then return nil end
	local act = if cut == place then "rwp-cancel" else (if cut ~= nil then "hist-cut=" else "hist-rewind=") .. pane .. ":" .. place_text(place)
	return U.ibutton("rw", "rewind", "Rewind to before this", act, "ar-qbtn" .. (if cut == place then " is-on" else ""))
end
-- What the cut makes of `node` at `place`: what comes before stays as it is,
-- what comes after is dim. `item`: a rewind can be to it, so it is marked at the
-- cut, and a press takes the cut to it.
local function mark(st: St, pane: number, node: any, place: number, item: boolean?): any
	local cut = st.cut
	if cut == nil or type(node) ~= "table" or node.p == nil then return node end
	local out, p = table.clone(node), table.clone(node.p)
	local class = p.class or ""
	if item and place == cut then
		class ..= " is-pick"
	else
		if place >= cut then class ..= " is-goes" end
		if item and target_of(st, place) ~= nil then
			class ..= " is-spot"
			p.actions = { click = "hist-cut=" .. pane .. ":" .. place_text(place) }
		end
	end
	p.class = class
	out.p = p
	return out
end
-- An old turn ------------------------------------------------------------------------------

-- When it was: "42m ago", "06:55", "Yesterday 18:20", "Wed 09:32", "3 Dec 09:32".
local function day_of(at: number): number
	local d: any = os.date("*t", at)
	return (os.time({ year = d.year, month = d.month, day = d.day, hour = 12 }) :: number) // 86400
end
local function clock(at: number): string return os.date("%H:%M", at) :: any end
function V.when(at: number?, now: number): string
	if at == nil then return "" end
	if now - at < 3600 then return Model.age(math.max(0, now - at), true) end
	local days = day_of(now) - day_of(at)
	if days <= 0 then return clock(at) end
	if days == 1 then return "Yesterday " .. clock(at) end
	if days < 7 then return (os.date("%a", at) :: any) .. " " .. clock(at) end
	return tonumber(os.date("%d", at) :: any) .. " " .. (os.date("%b", at) :: any) .. " " .. clock(at)
end
local function day_words(at: number, now: number): string
	local days = day_of(now) - day_of(at)
	return if days <= 0 then "Today" elseif days == 1 then "Yesterday" elseif days < 7 then os.date("%A", at) :: any
		else tonumber(os.date("%d", at) :: any) .. " " .. (os.date("%B", at) :: any)
end

local function who_of(turn: Turn): string
	return if turn.who == "you" then "You" elseif turn.who == "guest" then (turn.from or "Guest") .. " (guest)" else turn.from or "Another agent"
end

-- The line under a message, as the newest one has it: who, when, its rewind.
local function meta(who: string, words: string, chev: any?, rewind: any?): any
	return U.el("span", { class = "ar-prompt-meta", key = "meta" }, {
		U.el("span", { class = "ar-prompt-who", key = "who", title = who, text = who }),
		U.text("ar-prompt-when", if words == "" then "" else "· " .. words, "t"),
		chev, rewind,
	})
end

-- The parts of the text that are the card's own turn, for its menus
-- (lib/v_card.luau `hold_text`): its nodes, and its message, which stands before
-- them when another agent wrote it.
function V.own_parts(nodes: { any }): { any }
	local out: { any } = {}
	local function walk(list: { any }, now: boolean)
		for _, node in list do
			if class_has(node, "ar-hist-from") then
				walk(node.c or {}, now)
			elseif class_has(node, "ar-hist-mine") or class_has(node, "ar-hist-since") or class_has(node, "ar-hist-lead") then
				walk(node.c or {}, class_has(node, "is-now"))
			elseif not class_has(node, "ar-hist-") and (now or (key_of(node) == "p-prompt" and not class_has(node, "is-over"))) then
				table.insert(out, node)
			end
		end
	end
	walk(nodes, true)
	return out
end

local KIT: any = {
	todo_nodes = function(): any return nil end,
	tool_summary = function(tool: any): (string, string) return (require("./v_card") :: any).tool_summary(tool) end,
	owed = function(): any return nil end,
}

-- While you type, a press in the text keeps your field (lib/v_card.luau
-- `keep_stream`). `nodes` are new ones, not yet drawn.
local function typing(ctx: C.ViewCtx): boolean return ctx.ui.editing ~= nil or ctx.ui.search_open == true end
local function keep(nodes: { any })
	for _, node in nodes do
		if type(node) ~= "table" then continue end
		if node.c ~= nil then keep(node.c) end
		local act = if node.p ~= nil and node.p.actions ~= nil then node.p.actions.click else nil
		if type(act) == "string" and (string.match(act, "^hist%-") ~= nil or string.match(act, "^stream%-") ~= nil) then U.keep_tap(node, act) end
	end
end

-- What the card had of `turn` when it was its own. Nil also when two turns began
-- too near to each other to tell which one it was.
local function over_of(st: St, turn: Turn): Shown?
	local turns = (st.index :: History.Index).turns
	for i = #st.over, 1, -1 do
		local was = st.over[i]
		local function is(one: Turn?): boolean return one ~= nil and History.same(one.at, one.msg, was.at, was.msg, one.id, was.id) end
		if is(turn) then return if is(turns[turn.n - 1]) or is(turns[turn.n + 1]) then nil else was end
	end
	return nil
end
-- The nodes it drew from that, drawn again.
local function shown_again(ctx: C.ViewCtx, was: Shown): { any }
	return (require("./v_card") :: any).turn_over(ctx, was.agent, was.detail)
end

local message_over: (ctx: C.ViewCtx, st: St, agent: C.Agent, n: number) -> any?

-- What was read of unit `id`: the steps of a run, or a long message's text. What
-- is not here yet is read after the draw (`V.after`).
-- On the way to a place, what was not read yet at its report stays so: the text
-- is as it was then, and what comes joins once you are there.
local function holds(st: St, id: string): boolean
	local goal = st.goal
	return goal ~= nil and goal.drawn == true and goal.spot.pending ~= nil and table.find(goal.spot.pending, id) ~= nil
end
local function read_of(st: St, id: string, revision: string?): Read?
	if holds(st, id) then st.waiting = true; return nil end
	local read = st.reads[id]
	if read == nil or read.revision ~= revision or read.recovery == "retry" then
		local retry = read ~= nil and read.revision == revision and read.recovery == "retry"
		read = { revision = revision, recovery = if retry then "retried" else nil }
		st.reads[id], st.wants[id] = read, read
	end
	if not (read.failed or read.items ~= nil or read.text ~= nil) then
		st.waiting = true
		return nil
	end
	return read
end

-- A folded prompt keeps all its bytes in scroll memory, but only its
-- visible lines take up space on the scrollbar.
local function turn_height(count: number, bytes: number): number
	return 40 + count * 40 + bytes / 52 * LINE
end

-- What omp wrote between its steps so far, in bytes.
local function item_bytes(stream: C.Stream?): number
	local bytes = 0
	for _, item in if stream ~= nil then stream.items else {} do
		if item.k == "text" then bytes += #(item.text or "") end
	end
	return bytes
end

type Draw = { ctx: C.ViewCtx, st: St, agent: C.Agent, turn: Turn, words: (number?) -> string, size: number, hidden: number }

local function message(d: Draw, unit: any, i: number, long: boolean): any
	local st, pane, n = d.st, d.agent.pane, d.turn.n
	local place = place_of(n, i)
	local text = unit.text or ""
	local id = n .. "." .. i .. "p"
	local cuttable = long and Prompt.text_lines(text, 40) > Prompt.CLAMP_LINES
	local isopen = st.open[id] == true
	if isopen and unit.more ~= nil then
		local read = read_of(st, unit.id)
		if read ~= nil and read.text ~= nil then text = read.text end
	end
	d.size += #text
	if cuttable and not isopen then d.hidden += math.max(0, #text - 40 * Prompt.CLAMP_LINES) end
	local theirs = unit.who ~= "you"
	local bubble = U.div("ar-prompt-b" .. (if string.find(text, "%S") == nil then " is-empty" else ""), { U.agent_md(d.agent, text, "md", cuttable and not isopen) }, "b")
	local rewind = button(st, pane, place)
	-- Tern's own copy takes the node that has the menu.
	bubble.p.actions = { menu = {
		{ id = "copy", label = "Copy message" },
		if rewind ~= nil and st.cut == nil then { id = rewind.p.actions.click, label = "Rewind to before this…" } else nil,
	} }
	local kids: { any } = { bubble }
	if (unit.images or 0) > 0 then
		table.insert(kids, U.text("ar-hist-images", U.plural(unit.images, "image", "images"), "img"))
	end
	table.insert(kids, meta(who_of(unit), d.words(unit.at), if cuttable then U.icon(if isopen then "chev" else "chev-r") else nil, rewind))
	local node = U.div("ar-prompt" .. (if theirs then " is-agent" else "") .. (if cuttable then (if isopen then " is-cuttable is-open" else " is-cuttable is-cut") else ""), kids, "p" .. i)
	if cuttable then node.p.actions = { click = "hist-fold=" .. pane .. ":" .. id } end
	return node
end

-- A stretch of work: one line, which opens to what omp did and said in it, and
-- a run of steps in it to the steps themselves.
local function run_words(units: { any }): (string, number)
	local kinds: { any } = {}
	local secs: number?, thoughts, failed = nil, 0, 0
	for _, unit in units do
		if unit.k ~= "work" then continue end
		for _, one in unit.kinds or {} do table.insert(kinds, one) end
		if unit.took ~= nil then secs = (secs or 0) + unit.took end
		thoughts += unit.thoughts or 0
		failed += unit.failed or 0
	end
	return Stream.words(kinds, secs, thoughts, false), failed
end
local function run_inside(d: Draw, unit: any): { any }
	local read = read_of(d.st, unit.id, unit.revision)
	if read == nil then return { U.div("ar-card-note", { U.wait_spinner("Reading the steps"), U.text("", "Reading the steps", "t") }, "wait") } end
	if read.items == nil then return { U.text("ar-card-note", "These steps did not read", "bad") } end
	local out: { any } = {}
	if (read.omitted or 0) > 0 then table.insert(out, U.text("ar-card-note", U.plural(read.omitted :: number, "earlier step", "earlier steps") .. " not shown", "omitted")) end
	for _, node in Stream.run(owner(d.ctx), d.agent.pane, read.items, "h" .. unit.id, KIT) do table.insert(out, node) end
	return out
end
local function work(d: Draw, units: { any }, at: { number }): any
	local st, pane, n = d.st, d.agent.pane, d.turn.n
	local id = n .. "." .. at[1] .. "w"
	local words, failed = run_words(units)
	local inner: { any }? = nil
	local function put(node: any, k: number, item: boolean?)
		table.insert(inner :: { any }, mark(st, pane, node, place_of(n, at[k]), item))
	end
	if st.open[id] then
		inner = {}
		if #units == 1 and units[1].k == "work" then
			inner = run_inside(d, units[1])
		else
			for k, unit in units do
				if unit.k == "work" then
					local own = n .. "." .. at[k] .. "r"
					local line, bad = run_words({ unit })
					put(Stream.fold("hist-fold=" .. pane .. ":" .. own, line, bad, if st.open[own] then run_inside(d, unit) else nil, "r" .. at[k]), k)
				elseif unit.k == "prompt" then
					put(message(d, unit, at[k], true), k, true)
				elseif unit.text ~= nil then
					d.size += #unit.text
					put(U.div("ar-s-msg", { U.agent_md(d.agent, unit.text, "md") }, "t" .. at[k]), k)
				end
			end
		end
	end
	return U.div("ar-hist-work", { Stream.fold("hist-fold=" .. pane .. ":" .. id, words, failed, inner, "f") }, "w" .. at[1])
end

-- Both numbers belong to this entry. Later usage includes new messages.
local function compaction_line(unit: Unit): string
	local method, after = unit.method, unit.after
	local before = Cold.before(method, unit.tokens, after)
	local name = if method ~= nil then Commands.method_label(method) else "Compacted"
	if name == method then name = "Compacted" end
	if before ~= nil and before > 0 then
		if after == nil then return name .. " · " .. Cold.short(before) .. " before" end
		return name .. " · " .. Cold.short(before) .. " → ≈" .. Cold.short(after) .. " tokens"
	end
	return if after ~= nil then name .. " · ≈" .. Cold.short(after) .. " after" else name
end

-- A compaction, or what woke omp again after a reply: a quiet line, with the
-- rewind to before it. (Those of several turns can stand side by side.)
local function landmark(d: Draw, unit: any, i: number): any
	local place = place_of(d.turn.n, i)
	local rewind = button(d.st, d.agent.pane, place)
	local node: any
	if unit.k == "compaction" then
		node = U.el("div", { class = "ar-hist-line", key = "c" .. d.turn.n .. "." .. i, title = unit.title }, {
			U.icon("history"), U.text("", compaction_line(unit), "t"), rewind,
		})
	else
		node = U.div("ar-hist-line is-after", { U.text("", "After " .. C.after_label(unit.kinds or {}), "t"), rewind }, "a" .. d.turn.n .. "." .. i)
	end
	return mark(d.st, d.agent.pane, node, place, true)
end

local function answers(d: Draw, unit: any, i: number): any
	local place = place_of(d.turn.n, i)
	local line = meta(if unit.timed_out then "Timed out" else "You answered", d.words(unit.at), nil, button(d.st, d.agent.pane, place))
	local rows: { C.Answer } = {}
	for _, item in unit.items or {} do table.insert(rows, { question = item.q, answer = table.concat(item.a, ", ") }) end
	local node = if unit.cancelled then Prompt.cancelled_bubble(line) else Prompt.answers_bubble(rows, unit.timed_out == true, line)
	node.p.key = "q" .. i
	return mark(d.st, d.agent.pane, node, place, true)
end

-- What a turn draws, oldest first: each message and each text to read in full,
-- and a line for the work between them.
local function turn_nodes(d: Draw): { any }
	local st, pane, turn = d.st, d.agent.pane, d.turn
	local units: { any }? = if st.src ~= nil then History.turn(st.src :: any, turn.n) :: any else nil
	local out: { any } = {}
	if units == nil then
		-- Its page did not read: what the index says of it.
		if turn.head ~= "" then table.insert(out, U.div("ar-prompt" .. (if turn.who ~= "you" then " is-agent" else ""), { U.div("ar-prompt-b", { U.text("", turn.head, "t") }, "b"), meta(who_of(turn), d.words(turn.at), nil, nil) }, "p1")) end
		table.insert(out, if st.src ~= nil and History.comes(st.src :: any, turn.n)
			then U.div("ar-card-note", { U.wait_spinner("Reading this turn"), U.text("", "Reading this turn", "t") }, "wait")
			else U.text("ar-card-note", "This turn did not read", "bad"))
		return out
	end
	local lines = 0
	for _, unit in units do
		if unit.full then lines += Prompt.text_lines(unit.text or "") end
	end
	local long = lines > Prompt.LONG_LINES
	local inner: { any }, at: { number } = {}, {}
	local function flush()
		if #inner == 0 then return end
		table.insert(out, mark(st, pane, work(d, inner, at), place_of(turn.n, at[1])))
		inner, at = {}, {}
	end
	for i, unit in units do
		if unit.k == "prompt" and i == 1 then
			table.insert(out, mark(st, pane, message(d, unit, i, long), place_of(turn.n, i), true))
		elseif unit.full then
			flush()
			d.size += #(unit.text or "")
			local reply = U.div("ar-hist-reply", { U.agent_md(d.agent, unit.text or "", "md") }, "t" .. i)
			reply.p.actions = { menu = { { id = "copy", label = "Copy reply" } } }
			table.insert(out, mark(st, pane, reply, place_of(turn.n, i)))
		elseif unit.k == "answers" then
			flush()
			table.insert(out, answers(d, unit, i))
		elseif unit.k == "compaction" or unit.k == "after" then
			flush()
			table.insert(out, landmark(d, unit, i))
		else
			table.insert(inner, unit)
			table.insert(at, i)
		end
	end
	flush()
	if turn.ended ~= nil then
		table.insert(out, mark(st, pane, U.text("ar-card-note", if turn.ended == "aborted" then "You stopped this turn" else "This turn ended with an error", "ended"), place_of(turn.n, #units + 1)))
	end
	return out
end

-- "W1, W2 · 3 messages": who sent what, `from` to `to` of `list`.
local function came_words(list: { Turn }, to: number, from: number, earlier: boolean?): string
	local names: { string }, more, messages = {}, 0, 0
	for i = from, to do
		messages += 1 + (list[i].joined or 0)
		local name = who_of(list[i])
		if table.find(names, name) == nil then
			if #names < 3 then table.insert(names, name) else more += 1 end
		end
	end
	local before = if earlier then "earlier " else ""
	return table.concat(names, ", ") .. (if more > 0 then " and others" else "") .. " · " .. U.plural(messages, before .. "message", before .. "messages")
end

local function draw(ctx: C.ViewCtx, st: St, agent: C.Agent, turn: Turn): Draw
	return { ctx = ctx, st = st, agent = agent, turn = turn, size = 0, hidden = 0, words = function(at: number?): string return V.when(at, ctx.now) end }
end

-- The card's own nodes of a turn that is over, among that turn's units: the unit
-- each one is, and the compactions, which the card does not draw. Nil: the
-- session does not tell yet, or another thing than the card shows.
local function units_of(st: St, nodes: { any }, n: number): ({ number }?, { number })
	local units: { any }? = if st.index ~= nil and st.index.turns[n] ~= nil then History.turn(st.src :: any, n) :: any else nil
	if units == nil then return nil, {} end
	local woke: { number }, bands: { number }, given = {}, {}, 1
	for i, unit in units do
		if unit.k == "after" then table.insert(woke, i) elseif unit.k == "compaction" then table.insert(bands, i) elseif unit.k == "answers" then given = i end
	end
	local at: { number }, lines = {}, 0
	-- A reply is the last text to read in full before the next line, or the end.
	local function reply(): number
		local last = (woke[lines + 1] or #units + 1) - 1
		for i = last, (woke[lines] or 0) + 1, -1 do
			if units[i].full then return i end
		end
		return last + 0.5
	end
	for k, node in nodes do
		if class_has(node, "ar-prompt") then
			at[k] = if class_has(node, "is-answers") or class_has(node, "is-cancelled") then given else 1
		elseif class_has(node, "ar-card-after") then
			lines += 1
			local unit: any = if woke[lines] ~= nil then units[woke[lines]] else nil
			-- (The card drops replies of a very long turn.)
			if unit == nil or node.p.text ~= "After " .. C.after_label(unit.kinds or {}) then return nil, {} end
			at[k] = woke[lines]
		else
			at[k] = reply()
		end
	end
	return if lines == #woke then at else nil, bands
end

-- The same as `mark` for nodes that the card draws from its own `detail`, of turn
-- `n`. A message's buttons are Simul's for its newest turn: in a rewind, and in a
-- turn that is over (`over`), only the rewind stays, as on every other message.
-- Your answers in the turn have a place of their own, and so has what omp wrote
-- after them; a turn that is over has the session's landmarks too.
local function own_nodes(ctx: C.ViewCtx, st: St, agent: C.Agent, nodes: { any }, n: number, over: boolean): { any }
	local pane = agent.pane
	local out: { any } = {}
	local place = place_of(n, 1)
	local at: { number }?, bands: { number } = nil, {}
	if over or (st.told ~= nil and st.told == st.own_at) then at, bands = units_of(st, nodes, n) end
	local d: Draw? = if at ~= nil then draw(ctx, st, agent, (st.index :: History.Index).turns[n]) else nil
	local units: { any } = if d ~= nil then History.turn(st.src :: any, n) :: any else {}
	local band = 1
	local function landmarks(before: number)
		while at ~= nil and bands[band] ~= nil and bands[band] < before do
			local node = landmark(d :: Draw, units[bands[band]], bands[band])
			if typing(ctx) then keep({ node }) end
			table.insert(out, node)
			band += 1
		end
	end
	for k, node in nodes do
		if at ~= nil then
			landmarks(at[k])
			place = math.max(place, place_of(n, at[k]))
		end
		if at ~= nil and class_has(node, "ar-card-after") then
			-- (The card has it under your answers, also when it came before them.)
			local here = place_of(n, at[k])
			local line = U.div("ar-card-after ar-hist-woke", { U.text("", node.p.text, "t"), button(st, pane, here) }, node.p.key)
			if typing(ctx) then keep({ line }) end
			table.insert(out, mark(st, pane, line, here, true))
			continue
		end
		if not class_has(node, "ar-prompt") then
			-- (Tern's own copy takes the node that has the menu.)
			if over and node.p ~= nil then node.p.actions = { click = if node.p.actions ~= nil then node.p.actions.click else nil, menu = { { id = "copy", label = "Copy reply" } } } end
			table.insert(out, mark(st, pane, node, place))
			continue
		end
		local given = class_has(node, "is-answers") or class_has(node, "is-cancelled")
		local here: number? = place
		if given then
			here = nil
			local of: { any }? = if st.index ~= nil and st.index.turns[n] ~= nil then History.turn(st.src :: any, n) :: any else nil
			for i = #(of or {}), 1, -1 do
				if (of :: { any })[i].k == "answers" then here = place_of(n, i); break end
			end
		end
		if over then node.p.class ..= " is-over" end
		if st.cut ~= nil or over or given then
			local rewind = if here ~= nil then button(st, pane, here) else nil
			for _, part in node.c do
				if class_has(part, "ar-prompt-b") and over then
					part.p.actions = { menu = {
						{ id = "copy", label = if given then "Copy answers" else "Copy message" },
						if rewind ~= nil and st.cut == nil then { id = rewind.p.actions.click, label = "Rewind to before this…" } else nil,
					} }
				elseif class_has(part, "ar-prompt-meta") then
					local kids: { any } = {}
					for _, kid in part.c do
						local key = key_of(kid)
						if key ~= "rw" and not (st.cut ~= nil and (key == "edit" or key == "edited" or key == "copy")) then table.insert(kids, kid) end
					end
					if rewind ~= nil then table.insert(kids, rewind) end
					part.c = kids
				end
			end
		end
		table.insert(out, mark(st, pane, node, here or place, here ~= nil))
		-- What omp wrote after your answers goes with them.
		if here ~= nil and given then place = math.max(place, here + 0.5 / UNITS) end
	end
	landmarks(math.huge)
	return out
end

-- What other agents sent after your turn `g`, on one line that opens in its
-- place. `count`: the first ones of the list.
local function side_line(ctx: C.ViewCtx, st: St, agent: C.Agent, g: number, list: { Turn }, count: number, earlier: boolean, out: { any }): (number, number)
	local pane, size, hidden = agent.pane, 0, 0
	local isopen = st.open[g .. "-s"] == true
	table.insert(out, mark(st, pane, Stream.fold("hist-side=" .. pane .. ":" .. g, came_words(list, count, 1, earlier), 0, if isopen then {} else nil, "side"), place_of(list[1].n, 1)))
	for i = 1, count do
		if isopen then
			local d = draw(ctx, st, agent, list[i])
			table.insert(out, U.div("ar-hist-x", turn_nodes(d), "x" .. list[i].n))
			size += d.size
			hidden += d.hidden
		elseif (list[i].compactions or 0) > 0 then
			-- A compaction is a landmark of the whole conversation.
			local d = draw(ctx, st, agent, list[i])
			for k, unit in (if st.src ~= nil then History.turn(st.src :: any, list[i].n) else nil) or {} do
				if unit.k == "compaction" then table.insert(out, landmark(d, unit, k)) end
			end
		end
	end
	return size, hidden
end

-- What a card can draw again as it is: old turns do not change. `size`: their text.
type Block = { nodes: { any }, size: number, height: number, blocks: { [string]: any } }
local built: { [string]: Block } = {}
local held = 0
-- What is open in the turns of group `g`, which makes it another drawing.
local function opened_in(st: St, ui: any, agent: C.Agent, group: Group, g: number): string
	if next(st.open) == nil then return "" end
	local turns: { [string]: boolean } = { [tostring(group.turn.n)] = true }
	local side = st.open[g .. "-s"] == true
	if side then
		for _, turn in group.after do turns[tostring(turn.n)] = true end
	end
	local words: { string } = { if side then "s" else "" }
	for id in st.open do
		if turns[string.match(id, "^(%d+)%.") or ""] then table.insert(words, id) end
	end
	if #words == 1 then return words[1] end
	-- What was read for them, and the steps that are open in it (`Stream.toggle`).
	for id, read in st.reads do
		if holds(st, id) then
			table.insert(words, id .. ":held")
		elseif read.items ~= nil or read.text ~= nil or read.failed then
			table.insert(words, id .. ":" .. (read.revision or "") .. (if read.failed then "!" else ""))
		end
	end
	local prefix = agent.pane .. ":"
	for key, on in ui.folds or {} do
		if on and string.sub(key, 1, #prefix) == prefix and string.find(key, "^%ah", #prefix + 1) ~= nil then table.insert(words, key) end
	end
	table.sort(words)
	return table.concat(words, ",")
end

-- The nodes of your turn `g`, and of what other agents sent after it: all of it,
-- the turn alone ("o") or what came after alone ("s").
local function content(ctx: C.ViewCtx, st: St, agent: C.Agent, group: Group, g: number, part: string, newest: boolean?): Block
	local turn, after, cut, now = group.turn, if part == "o" then {} else group.after, st.cut, ctx.now
	local index = st.index :: History.Index
	local last = after[#after] or turn
	-- All of it stays, all of it goes, or the cut is in it.
	local how = if cut == nil then "" elseif cut >= last.n + 1 then "stays" elseif cut < turn.n then "goes" else tostring(cut)
	local pages: { string } = { History.pages(index, turn.n) }
	for _, other in after do table.insert(pages, other.n .. ":" .. History.pages(index, other.n)) end
	local fresh = now - (last.at or 0) < 7200
	local id = table.concat({ agent.pane, turn.n, part, table.concat(pages, ","), if fresh or newest then now // 60 else day_of(now), if newest then "n" else "", how, (if st.can then "r" else "") .. (if typing(ctx) then "t" else ""), opened_in(st, owner(ctx), agent, group, g) }, "|")
	local found = built[id]
	if found ~= nil then return found end
	-- Times and folds make new ones; the old ones go now and then.
	held += 1
	if held > 800 then table.clear(built); held = 1 end
	local nodes: { any }, size, hidden = {}, 0, 0
	st.waiting = nil
	if part ~= "s" then
		local d = draw(ctx, st, agent, turn)
		-- Your newest turn tells its age as the card's own does.
		if newest then d.words = function(at: number?): string return if at == nil then "" else Model.age(math.max(0, now - at), true) end end
		nodes = turn_nodes(d)
		size, hidden = d.size, d.hidden
	end
	if #after > 0 then
		local bytes, clipped = side_line(ctx, st, agent, g, after, #after, false, nodes)
		size += bytes
		hidden += clipped
	end
	if typing(ctx) then keep(nodes) end
	local one: Block = { nodes = nodes, size = size, height = turn_height(#nodes, size - hidden), blocks = {} }
	-- What is not here yet is drawn anew when it comes.
	local shown: { Turn } = if part ~= "s" then { turn } else {}
	for _, other in after do
		if st.open[g .. "-s"] or (other.compactions or 0) > 0 then table.insert(shown, other) end
	end
	if have(st, shown) and not st.waiting then built[id] = one end
	return one
end

-- What the index of a very long conversation leaves out.
local function skipped(st: St): string?
	local skip = if st.index ~= nil then st.index.skip or 0 else 0
	return if skip > 0 then U.plural(skip, "earlier turn", "earlier turns") .. " not shown" else nil
end

-- The old turns from place `a` to place `b`, each in a block of its own, with
-- its pill; a half is what came after the turn.
local function blocks(ctx: C.ViewCtx, st: St, agent: C.Agent, a: number, b: number): { any }
	local pane, total = agent.pane, total_of(st)
	local out: { any } = {}
	for g = math.floor(a), math.min(math.floor(b), #st.old) do
		local group = st.old[g]
		local mine, side = g >= a, #group.after > 0 and g + 0.5 <= b
		if not mine and not side then continue end
		-- A block that has only a part of its turn is another one than the whole.
		local part = if not mine then "s" elseif #group.after > 0 and not side then "o" else ""
		local one = content(ctx, st, agent, group, g, part)
		st.size += one.size
		st.sizes[g] = (st.sizes[g] or 0) + one.height
		local key = g .. "/" .. total .. (if st.cut ~= nil then "c" else "")
		if one.blocks[key] == nil then
			local kids = table.clone(one.nodes)
			if g == 1 and mine then
				local words = skipped(st)
				if words ~= nil then table.insert(kids, 1, U.div("ar-hist-line", { U.text("", words, "t") }, "skip")) end
			end
			if st.cut == nil then
				-- At the turn's start, up is the turn before; further down, its start.
				local holds = {
					U.div("ar-hist-hold is-start", { U.div("ar-hist-dock", { turn_pill(st, pane, g, if mine then g - 1 else g) }, "d") }, "hs"),
					U.div("ar-hist-hold is-rest", { U.div("ar-hist-dock", { turn_pill(st, pane, g, g) }, "d") }, "hr"),
				}
				if typing(ctx) then keep(holds) end
				table.move(holds, 1, 2, #kids + 1, kids)
			end
			one.blocks[key] = U.div("ar-hist-turn", kids, "t" .. group.turn.n .. part)
		end
		table.insert(out, one.blocks[key])
	end
	return out
end

-- Your message of your newest turn, number `n`, in a block as an old turn's, but
-- with no pill: it is a part of that turn.
function message_over(ctx: C.ViewCtx, st: St, agent: C.Agent, n: number): any?
	local units: { any }? = History.turn(st.src :: any, n) :: any
	local unit = if units ~= nil then units[1] else nil
	if unit == nil or unit.k ~= "prompt" then return nil end
	local d = draw(ctx, st, agent, (st.index :: any).turns[n])
	local kids: { any } = { mark(st, agent.pane, message(d, unit, 1, false), place_of(n, 1), true) }
	st.size += d.size
	st.opener = turn_height(1, d.size)
	if typing(ctx) then keep(kids) end
	return U.div("ar-hist-turn is-own", kids, "own-message")
end

-- What came since your newest turn ------------------------------------------------------------

-- The note of it on the text's lower edge, while its end is out of view. It
-- sticks as an old turn's pill does, and begins where that ends. `from`: the
-- first message below what it lies over.
local function note(ctx: C.ViewCtx, st: St, pane: number, from: number): any
	local list = st.side
	local last: any = list[#list]
	return U.div("ar-hist-hold is-note", { U.div("ar-hist-dock is-note", {
		U.el("button", { key = "note", class = "ar-hist-note", title = "Go to what came since your message", actions = { click = "hist-since=" .. pane } }, {
			U.div("ar-hist-note-l", {
				U.text("ar-hist-note-h", came_words(list, #list, from) .. (if last.at ~= nil then " · " .. V.when(last.at, ctx.now) else ""), "h"),
				if last.busy then U.div("ar-hist-busy", { U.busy_spinner("pending"), U.text("", "Working", "t") }, "busy")
					else U.text("ar-hist-note-t", last.said or "", "t"),
			}, "l"),
			U.icon("chev"),
		}),
	}, "d") }, "came")
end

-- The line of the first ones, then the others in full. In parts that begin at a
-- reply of omp's, but for the first (`lead`): so the note can end where the
-- newest reply begins, and what comes later is a part more, below what you read.
-- `nodes`: the card's own.
local function since(ctx: C.ViewCtx, st: St, agent: C.Agent, nodes: { any }): (any, { any })
	local list, g, pane = st.side, total_of(st), agent.pane
	local lead: { any }, parts: { any } = {}, {}
	local folded = math.clamp(st.folded, 0, #list - 1)
	if folded > 0 then st.size += side_line(ctx, st, agent, g, list, folded, true, lead) end
	local into = lead
	for i = folded + 1, #list do
		local turn: any = list[i]
		local noted = i > folded + 1 and st.cut == nil
		if noted then table.insert(into, note(ctx, st, pane, i)) end
		local was = over_of(st, turn)
		local kids: { any }
		if turn.live then
			kids = own_nodes(ctx, st, agent, nodes, turn.n, false)
		elseif was ~= nil then
			kids = own_nodes(ctx, st, agent, shown_again(ctx, was), turn.n, true)
		else
			local d = draw(ctx, st, agent, turn)
			kids = turn_nodes(d)
			st.size += d.size
		end
		local reply: { any } = {}
		for _, node in kids do
			-- The message ends the part before it (its note stays last there).
			local item = #reply == 0 and class_has(node, "ar-prompt")
			if item then table.insert(into, if noted then #into else #into + 1, node) else table.insert(reply, node) end
		end
		into = reply
		table.insert(parts, U.div("ar-hist-since" .. (if i == #list then " is-end" else "") .. (if turn.live then " is-now" else ""), reply, "s" .. turn.n))
	end
	if st.cut == nil then table.insert(into, U.div("ar-hist-hold is-back", { U.div("ar-hist-dock", { pill(st, pane, st.box :: string, g, g) }, "d") }, "hb")) end
	return U.div("ar-hist-lead", lead, "lead"), parts
end

-- What a rewind takes out ------------------------------------------------------------------------

export type Takes = { compactions: number, messages: number, answers: number, others: number, steps: number, edits: number, unsure: boolean }

-- Of the turns from `place` on. `units`: those of the turn that holds it.
-- `live`: the card's own turn, where the index has it not whole, or not yet;
-- `other`: another agent opened it.
export type Live = { n: number, steps: number?, edits: number, unsure: boolean, other: boolean? }
function V.takes_of(index: History.Index?, place: number, units: { any }?, live: Live?): Takes
	local t: Takes = { compactions = 0, messages = 0, answers = 0, others = 0, steps = 0, edits = 0, unsure = false }
	local n, i = split(place)
	local turns: { Turn } = if index ~= nil then index.turns else {}
	if live ~= nil and turns[live.n] == nil then
		if live.other then t.others += 1 else t.messages += 1 end
		t.steps, t.edits, t.unsure = live.steps or 0, live.edits, live.unsure or live.steps == nil
	end
	for k = n, #turns do
		local turn: any = turns[k]
		local steps, edits, unsure = turn.steps, turn.edits, turn.unsure == true
		if live ~= nil and live.n == k then
			steps, edits = math.max(steps, live.steps or 0), math.max(edits, live.edits)
			unsure = unsure or live.unsure or live.steps == nil
		end
		if k > n or i == 1 then
			if turn.id ~= nil then
				if turn.who == "agent" then t.others += 1 else t.messages += 1 end
			end
			t.answers += turn.answers or 0
			t.others += turn.joined or 0
			t.compactions += turn.compactions or 0
		else
			local from: any = if units ~= nil then units[i] else nil
			steps -= if from ~= nil then from.steps or 0 else 0
			edits -= if from ~= nil then from.edits or 0 else 0
			for j = i, #(units or {}) do
				local unit = (units :: { any })[j]
				if unit.k == "compaction" then t.compactions += 1
				elseif unit.k == "prompt" then t.others += 1
				elseif unit.k == "answers" and not unit.cancelled then t.answers += 1 end
			end
		end
		t.steps += math.max(0, steps)
		t.edits += math.max(0, edits)
		t.unsure = t.unsure or (unsure and steps > 0)
	end
	return t
end

function V.takes_words(t: Takes): string
	local parts: { string } = {}
	if t.compactions > 0 then table.insert(parts, if t.compactions == 1 then "the compaction" else t.compactions .. " compactions") end
	for _, kind in { { t.messages, "message" }, { t.answers, "answer" }, { t.others, "agent message" }, { t.steps, "step" } } :: { any } do
		if kind[1] > 0 then table.insert(parts, U.plural(kind[1], kind[2], kind[2] .. "s")) end
	end
	local tail = table.remove(parts)
	return "Takes out " .. (if #parts > 0 then table.concat(parts, ", ") .. " and " else "") .. (tail or "what came after")
end

-- The words over the rewind's buttons: what it takes out and what it leaves, or
-- why it cannot go.
local function takes(ctx: C.ViewCtx, st: St, agent: C.Agent): any
	local trouble = (require("./rewind_card") :: any).trouble(ctx.ui.sheet, agent)
	if trouble ~= nil then
		return U.div("ar-hist-takes" .. (if trouble.bad then " is-bad" else ""), { if trouble.wait then U.wait_spinner(trouble.words) else nil, U.text("", U.sentence(trouble.words), "t") }, "takes")
	end
	local cut, index = st.cut or 0, st.index
	local live: Live? = nil
	local stream = own_stream(ctx, agent)
	if stream ~= nil and (agent.state == "working" or index == nil or index.turns[st.n] == nil) then
		local steps, edits, unsure = require("./resend").counts(stream, (ctx.detail :: C.Detail).work)
		live = { n = st.n, steps = steps, edits = edits, unsure = unsure, other = opener_of(stream) ~= nil } :: Live
	end
	local t = V.takes_of(index, cut, if index ~= nil then History.turn(st.src :: any, (split(cut))) :: any else nil, live)
	local lines: { any } = { U.text("", V.takes_words(t), "t") }
	if t.compactions > 0 then table.insert(lines, U.text("ar-hist-takes-s", "omp has the full context again", "full")) end
	if agent.state == "working" then table.insert(lines, U.text("ar-hist-takes-w", "Stops the turn that runs now", "stop")) end
	local stay = Steps.edits_stay(t.edits, t.unsure)
	if stay ~= nil then table.insert(lines, U.text("ar-hist-takes-s", stay, "keep")) end
	return U.el("div", { class = "ar-hist-takes", key = "takes", title = "omp keeps a copy; Undo after the rewind goes back" }, lines)
end

-- The card's text ---------------------------------------------------------------------------------

-- Whether Simul sent this message from the card, also as several that waited and that
-- omp joined. Then that is done.
local function trim(text: string): string return string.match(text, "^%s*(.-)%s*$") :: string end
-- How many Simul remembers (more than an outbox holds), and how long after they arrived.
local SENDS, SENT_S = 32, 60
local function live_sends(all: Store): { Send }
	local sends = all.sends
	for i = #sends, 1, -1 do
		if (sends[i].till or math.huge) < os.time() then table.remove(sends, i) end
	end
	return sends
end
local function took(all: Store, session: string?, prompt: string): boolean
	local sends, mine = live_sends(all), {}
	for _, send in sends do
		if send.session == session then table.insert(mine, send) end
	end
	prompt = trim(prompt)
	local rest, found = "\n\n" .. prompt .. "\n\n", {}
	for _, send in mine do
		if History.agrees(prompt, send.text) then
			found, rest = { send }, ""
			break
		end
		local a, b = string.find(rest, "\n\n" .. send.text .. "\n\n", 1, true)
		if a ~= nil and b ~= nil then
			rest = string.sub(rest, 1, a + 1) .. string.sub(rest, b - 1)
			table.insert(found, send)
		end
	end
	if #found == 0 then return false end
	rest = trim(rest)
	if rest ~= "" then
		-- (The card can have the start of a long one only.)
		local cut: Send? = nil
		for _, send in mine do
			if cut == nil and table.find(found, send) == nil and History.agrees(rest, send.text) then cut = send end
		end
		-- With words of another place in it, it is one from there.
		if cut == nil then return false end
		table.insert(found, cut)
	end
	for _, send in found do table.remove(sends, table.find(sends, send)) end
	return true
end
-- Whether you are, or are on the way, somewhere else than where the text rests.
local function moved_off(st: St): boolean
	return st.goal ~= nil or st.began or st.away or st.touched == true or st.at ~= nil
end
-- What a draw finds changed since the last one: the index came, or a turn of yours.
-- `prompt`: your message that opened the card's own turn; nil when another's did.
local function turned(st: St, total: number, prompt: string?, all: Store)
	local had, comes = st.total, st.indexed == false and st.index ~= nil
	if had ~= total then st.strip = nil end
	local newest = st.newest
	local now: Own? = if st.own_at ~= nil or st.own_msg ~= nil or st.own_id ~= nil then { at = st.own_at, msg = st.own_msg, id = st.own_id } else nil
	local fresh_turn = now ~= nil and newest ~= nil and not History.same(newest.at, newest.msg, now.at, now.msg, newest.id, now.id)
	-- (One without its id yet can be a message that came right after this one.)
	if now ~= nil and newest ~= nil and not fresh_turn then now.id = now.id or newest.id end
	if st.held ~= nil then
		st.newest = now or newest
		st.from, st.first, st.total = total, total, total -- (It is at rest, with no old turns.)
		return
	end
	-- The first index, or one that catches up after another send, can
	-- renumber the same live prompt. Compare two draws of the feed, not
	-- the file's rounded date. A genuinely new prompt must not take over.
	local last = st.last
	local renumbered = st.at_prompt and st.from == had and had ~= total and #st.side == 0
		and last ~= nil and last.at == st.own_at and last.msg == st.own_msg
	if st.cut ~= nil and not comes and not renumbered then return end -- (Nothing moves in a rewind.)
	st.total, st.indexed, st.newest = total, st.index ~= nil, now or newest
	if had == nil then return end
	if prompt ~= nil and fresh_turn then
		-- A new message of yours, also one from the pane, or an edit there that leaves
		-- as many turns. One you sent from here took you to rest then: at an older turn
		-- where you went since, you stay.
		if not took(all, st.session, prompt) and moved_off(st) then
			st.goal = nil
			renew(st, nil)
			return
		end
	end
	if renumbered then
		if st.at ~= nil then st.at = total end
		st.from = total
		if st.first == had or total < had then
			st.first, st.joined = total, nil
		else
			grow(st, "over")
		end
	elseif comes then
		-- The turns before join over what the card shows, which stays.
		if #st.side == 0 then
			st.from, st.first = total, total
		elseif st.cut == nil and not st.touched and ms() - st.opened_at < 1500 then
			renew(st, nil)
		else
			st.from, st.first, st.began, st.folded = total + 0.5, total + 1, true, #st.side - 1
		end
	elseif total < had or (total > had and not st.away and st.at == nil) then
		renew(st, nil)
	elseif total > had then
		st.rest = nil -- you read an old turn: your place stays
		for _, view in st.views do view.rest = nil end
	end
end

-- The card's reply as you read it, and those before it in its turn: a later one
-- opens at rest. Each draw asks, so a text is summed once.
local marks: { [string]: string }, marked = {}, 0
local function mark_of(text: string): string
	local have_it = marks[text]
	if have_it ~= nil then return have_it end
	local sum, other = 0, 0
	for i = 1, #text do
		local byte = string.byte(text, i)
		sum, other = (sum * 31 + byte) % 4294967296, (other * 1000003 + byte + 1) % 2147483647
	end
	marked += 1
	if marked > 64 then table.clear(marks); marked = 1 end
	marks[text] = #text .. ":" .. sum .. ":" .. other
	return marks[text]
end
-- (0.503.2 and before saved no `other`.)
local function same_marks(saved: string?, now: string?): boolean
	return saved == now or (saved ~= nil and now ~= nil and saved == (string.gsub(now, "(%d+:%d+):%d+", "%1")))
end
local function said_of(st: St): (string?, string?)
	local detail = if st.last ~= nil then st.last.detail else nil
	if detail == nil or detail.text == nil then return nil, nil end
	local more: { string } = {}
	for _, reply in detail.earlier or {} do table.insert(more, mark_of(reply.text)) end
	return mark_of(detail.text), if #more > 0 then table.concat(more, ",") else nil
end
local function own_of(st: St): Own
	local own = st.own
	return if own ~= nil then own.turn else { at = st.own_at, msg = st.own_msg, id = st.own_id }
end
local function same_own(a: Own, b: Own): boolean return History.same(a.at, a.msg, b.at, b.msg, a.id, b.id) end

-- Whether the agent works on the newest turn, as the last draw had it.
local function busy(st: St): boolean return st.runs or (st.last ~= nil and st.last.agent.state == "working") end
local function stream_of(st: St): C.Stream?
	local detail = if st.last ~= nil then st.last.detail else nil
	return if detail ~= nil then detail.stream else nil
end
local function answer_of(stream: C.Stream): string?
	if stream.answers == nil or #stream.answers == 0 then return nil end
	local words: { string } = {}
	for _, one in stream.answers do table.insert(words, one.question .. "\n" .. one.answer) end
	return mark_of(table.concat(words, "\n"))
end
-- Whether you answered omp in the card's own turn since the last draw, which can miss
-- the question when you answer in the pane at once. (A time gets finer by up to 1 s,
-- and a feed that is too large leaves the answers out for a while.)
local function answered(st: St, stream: C.Stream?): boolean
	if stream == nil then return false end
	-- (The card's own turn: one that another agent opened counts as yours from now on.)
	local had, turn, at = st.answers, { at = st.own_at, msg = st.own_msg, id = st.own_id }, stream.answers_at or 0
	local same = had ~= nil and same_own(had.turn, turn)
	-- (Another agent's turn can come with your answer in it already. One that an undone
	-- rewind brings back has none that is newer than what the card had.)
	local later = had ~= nil and not same and turn.at ~= nil and had.turn.at ~= nil and turn.at > had.turn.at
	local before = if had ~= nil and (same or later) then had.at else at
	st.answers = { turn = turn, at = math.max(at, if had ~= nil then had.at else 0) }
	return at - before > 1
end
-- Whether the place is over your newest turn, whose text can change.
local function in_old(spot: Spot): boolean
	if spot.turn ~= nil then return spot.turn ~= "" end
	return spot.rest ~= nil and (spot.content or 0) - (spot.top or 0) > spot.rest
end
-- Whether the card still has what it had at the place. Nil: not read yet.
-- `here`: `Goal.here`, so what other agents sent since takes you nowhere.
local function still(st: St, spot: Spot, here: boolean?): boolean?
	if st.own_at == nil and st.own_msg == nil and st.own_id == nil then return nil end
	if not same_own(spot :: any, own_of(st)) then
		-- (Before the index, a turn that another agent opened can stand for yours.)
		return if st.index == nil then nil else false
	end
	local live = spot.live
	if (live == nil) ~= (st.own == nil) or (live ~= nil and not same_own(live, { at = st.own_at, msg = st.own_msg, id = st.own_id })) then return here == true end
	if here then return true end
	if spot.answered ~= nil then
		local stream = stream_of(st)
		if stream == nil then return nil end
		if math.abs((stream.answers_at or 0) - spot.answered) > 1 or answer_of(stream) ~= spot.answer then return false end
		if (stream.omitted or 0) ~= (spot.omitted or 0) and not in_old(spot) then return false end
	end
	-- (An agent that works again follows its text, also under the same prompt.)
	if busy(st) then return spot.runs == true end
	if spot.runs then return false end
	if spot.said == nil then return true end
	local said, more = said_of(st)
	-- (The replies before it can come after it.)
	if said == nil or (more == nil and spot.more ~= nil and same_marks(spot.said, said)) then return nil end
	return same_marks(spot.said, said) and same_marks(spot.more, more)
end

-- The text from the turn the place counts from, in a box that has not scrolled
-- yet: `V.after` scrolls it. It waits while the card or its session is not read.
local function aim(st: St, goal: Goal, line: number?)
	local spot, total = goal.spot, total_of(st)
	local now = ms()
	if now >= goal.till and now < goal.last and st.src ~= nil and st.src.far ~= nil and (goal.far or st.index == nil) then goal.till = now + 1000 end
	goal.far = nil
	if st.asks or st.cut ~= nil or st.held ~= nil or ms() >= goal.till then st.goal = nil; return end
	local same = still(st, spot, goal.here)
	if same == false then st.goal = nil end
	if not same then return end
	local function find(id: string?): number?
		if id == "" then return total end
		for g, group in st.old do
			if group.turn.id == id then return g end
		end
		return nil
	end
	local first = find(spot.turn or spot.first)
	local last = if spot.turn ~= nil then first elseif spot.last ~= nil then find(spot.last) else total
	local from = if spot.from ~= nil then find(spot.from) else first
	if first == nil or last == nil or from == nil then
		if st.index ~= nil then st.goal = nil end
		return
	end
	for _, id in spot.open or {} do st.open[id] = true end
	local turns = if first < total or (st.own ~= nil and not spot.over) then drawn_of(st, first, last) else {}
	-- What other agents sent since, as far as it stands in full.
	if last == total then
		local full = st.open[total .. "-s"] == true or #st.side == 1
		for _, turn in st.side do
			full = full or turn.id == spot.side
			if full and turn.n ~= st.n then table.insert(turns, turn) end
		end
	end
	if spot.headed and st.index ~= nil then
		local own = if st.own ~= nil then st.own.turn else st.index.turns[st.n]
		if own ~= nil then table.insert(turns, own) end
	end
	if not have(st, turns) then
		goal.far = coming(st, turns)
		return
	end
	-- What the card showed of a turn that is over keeps its form (`St.over`).
	local over = st.over
	if spot.turn ~= nil then
		begin(st, if spot.part == "side" then first + 0.5 else first, 0, nil, spot.part == "prompt")
		if #st.side > 0 then st.over = over end
		if goal.asks ~= nil and st.land then
			-- (`V.after` sends its scroll: `St.land`.)
			st.goal, goal.drawn, goal.sent, goal.till = goal, true, 0, ms() + ask_wait(goal)
		end
		return
	end
	renew(st, nil)
	if #st.side > 0 then st.over = over end
	for i, turn in st.side do
		if spot.side ~= nil and turn.id == spot.side then st.folded = i - 1 end
	end
	st.from, st.first = if spot.half then from + 0.5 else from, if spot.over then first + 1 else first
	st.began, st.away, st.at_prompt = true, true, spot.prompted
	st.joined = if spot.alone then nil else true
	st.upto = if spot.last ~= nil then last + 0.5 else nil
	st.padded = spot.padded and first < total
	goal.drawn, goal.from, goal.tries = true, 0, 0
	goal.lines = math.round((spot.top or 0) / (line or LINE))
end

-- The text as it is drawn, for the report of its box.
local function layout_of(st: St): Layout
	local function ref(g: number): Ref
		local group = st.old[math.floor(g)]
		return if group ~= nil then { id = group.turn.id } else { own = own_of(st) }
	end
	local pending: { string }? = if st.late ~= nil then table.clone(st.late) else nil
	for id, read in st.reads do
		if pending ~= nil and table.find(pending, id) ~= nil then continue end
		if read.items == nil and read.text == nil and not read.failed then
			pending = pending or {}
			table.insert(pending :: { string }, id)
		end
	end
	local shown = st.side[st.folded + 1]
	return {
		first = ref(st.first), last = if st.upto ~= nil then ref(st.upto) else nil, from = ref(st.from),
		half = st.from % 1 ~= 0 or nil, over = st.first > total_of(st) or nil, alone = not st.joined or nil, headed = st.headed or nil,
		prompted = st.at_prompt or nil, padded = st.padded or nil, side = if shown ~= nil then shown.id else nil, pending = pending,
	}
end

-- Where you are in the text. Nil at rest: there a card opens anyway.
local off_rest: (st: St) -> boolean
local function spot_of(st: St): Spot?
	if st.goal ~= nil then return st.goal.spot end
	local open: { string }? = nil
	for id in st.open do
		open = open or {}
		table.insert(open :: { string }, id)
	end
	if st.stays ~= nil then
		st.stays.open, st.stays.read = open, st.read
		return st.stays
	end
	if st.session == nil or st.box == nil or st.asks or st.held ~= nil then return nil end
	local layout, own, total = st.counted, own_of(st), total_of(st)
	local known = st.top ~= nil and st.content ~= nil and layout ~= nil
	-- A step's turn, until you move from it.
	local step = st.at ~= nil and not st.listed and (not known or st.at_end == nil or math.abs((st.from_end or 0) - st.at_end) <= 1)
	if not step then
		if not known then return nil end
		-- (At the end it follows.)
		if st.pin and st.off ~= true then return nil end
		if not st.began and not off_rest(st) then return nil end
	end
	local spot: Spot = { session = st.session, read = st.read, runs = busy(st) or nil, open = open, at = own.at, msg = own.msg, id = own.id }
	local stream = stream_of(st)
	if stream ~= nil then
		spot.answered, spot.answer, spot.omitted = stream.answers_at or 0, answer_of(stream), if (stream.omitted or 0) > 0 then stream.omitted else nil
	end
	if st.own ~= nil then spot.live = { at = st.own_at, msg = st.own_msg, id = st.own_id } end
	if not spot.runs then spot.said, spot.more = said_of(st) end
	if step then
		local at = st.at :: number
		local group = st.old[math.floor(at)]
		spot.turn = if at >= total then "" else if group ~= nil then group.turn.id else nil
		spot.part = if at % 1 ~= 0 then "side" elseif st.at_prompt then "prompt" else nil
		return if spot.turn ~= nil then spot else nil
	end
	local drawn = layout :: Layout
	-- (By what it was at the report: the index can come since, or a newer turn.)
	local function name(ref: Ref): string?
		local was = ref.own
		if was == nil then return ref.id end
		if same_own(was, own) then return "" end
		for _, group in st.old do
			if same_own(was, group.turn) then return group.turn.id end
		end
		return nil
	end
	spot.first, spot.from = name(drawn.first), name(drawn.from)
	if drawn.last ~= nil then spot.last = name(drawn.last) end
	if spot.first == nil or spot.from == nil or (drawn.last ~= nil and spot.last == nil) then return nil end
	spot.half, spot.over, spot.alone, spot.headed, spot.prompted = drawn.half, drawn.over, drawn.alone, drawn.headed, drawn.prompted
	spot.padded, spot.side, spot.pending = drawn.padded, drawn.side, drawn.pending
	spot.top, spot.content, spot.wide, spot.rest = st.top, st.content, st.wide, st.rest
	return spot
end
-- (A rewind only looks at the text: the place from before it stays.)
local function note_spot(all: Store, pane: number, st: St)
	if st.cut == nil then all.spots[pane] = spot_of(st) end
end

-- The same card where its box is another one: it goes back to its place there.
-- (The place as the last draw or report noted it: what is new since is known by now.)
local function move(st: St, spot: Spot?)
	local had = st.goal
	if spot ~= nil and (st.cut ~= nil or spot.session ~= st.session) then spot = nil end
	anew(st)
	local goal = goal_of(spot)
	if goal ~= nil then
		if had ~= nil then
			goal.asks, goal.here = had.asks, had.here
		elseif spot ~= nil then
			-- In your older turns nothing over you changes when an agent writes.
			goal.here = in_old(spot)
		end
		st.goal = goal
	end
end

-- Before it goes in its box (lib/v_card.luau `body_parts`), after your newest
-- message came over it (lib/v_prompt.luau). `long`: the reply is longer than
-- about a box; `top`: your answers stand between its replies.
function V.decorate(ctx: C.ViewCtx, agent: C.Agent, child: any, long: boolean, top: boolean)
	if not V.can(agent) then return end
	local st = state(ctx, agent)
	if st.held ~= nil and st.held.still and st.last_text ~= nil then
		child.p.key, child.p.class, child.c = st.last_text.key, st.last_text.class, st.last_text.c
		return
	end
	local total = total_of(st)
	local base, class = child.p.key, child.p.class or ""
	local nodes: { any } = child.c or {}
	local sides = #st.side > 0
	local asks = base == "scroll" and st.own == nil
	st.runs = st.own == nil and not sides and string.find(class, "ar-s-body", 1, true) ~= nil
	local stream = own_stream(ctx, agent)
	turned(st, total, if stream ~= nil and by_you(stream) then stream.prompt or "" else nil, store(owner(ctx)))
	if answered(st, stream) and not asks and st.cut == nil and st.held == nil and moved_off(st) then
		st.goal = nil
		renew(st, nil)
	end
	local drafts = ctx.ui.drafts
	st.can = require("./rewind_page").can(agent, if drafts ~= nil then drafts[tostring(agent.pane)] else nil)
	-- The turn that was the card's own keeps its form when another comes.
	local was, detail = st.last, own_detail(ctx, agent)
	if was ~= nil and was.over and sides and not History.same(was.at, was.msg, st.own_at, st.own_msg, was.id, st.own_id) then table.insert(st.over, was) end
	-- (Without its whole reply it is drawn from the session.)
	st.last = { at = st.own_at, msg = st.own_msg, id = st.own_id, agent = agent, detail = detail, over = agent.state == "idle" and detail ~= nil and detail.text ~= nil }
	st.works = agent.state == "working"
	-- At rest a long reply and a question open at their start, and so does a turn
	-- that others wrote after; a turn that runs, and a short one, keep to their end.
	st.wants_pin = not asks and not sides and (st.runs or not (long or top))
	-- (A crew takes the card, or lets it go: the text is the same.)
	local moved = st.base ~= nil and st.base ~= base and st.asks == asks
	-- (At the end of a turn that ran you followed it, also after a way there through older
	-- text. An agent's message moves nothing then.)
	local follows = st.pin and st.off == false and st.at == nil and not st.free and not sides
		and was ~= nil and History.same(was.at, was.msg, st.own_at, st.own_msg, was.id, st.own_id)
	if st.base ~= base or st.asks ~= asks or (st.pin ~= st.wants_pin and not st.away and (follows or not (st.began or st.touched))) then
		-- Another box (a question came, the turn ended) opens anew.
		local had = st.box
		st.asks, st.rest = asks, nil
		if st.base ~= base then
			st.base = base
			other_key(st)
			-- (The question's fields are drawn already, with Simul's own key in their paths.)
			if base == "scroll" then st.box = base end
		end
		local over, box, held = st.over, st.box, st.held
		if moved or st.cut ~= nil then anew(st) else renew(st, nil) end
		st.held = held
		-- What came since an agent wrote stays as it was drawn.
		if sides then st.over = over end
		-- (Another base is a new box already.)
		if box ~= had then st.box = box end
	end
	local goal = st.goal
	if goal ~= nil and goal.drawn and still(st, goal.spot, goal.here) == false then
		-- What is new opens at rest, unless you saw the box move.
		st.goal = nil
		if st.top == nil then renew(st, nil) end
	elseif goal ~= nil and not goal.drawn then
		local all = store(owner(ctx))
		aim(st, goal, if all.doubt then all.near else all.line or all.near)
	end
	child.p.key = st.box
	st.late = if st.goal ~= nil and st.goal.drawn then st.goal.spot.pending else nil
	-- A step's motion is for what it brought, not for what joins later.
	local moves = if st.dir ~= 0 and ms() - st.begun < 300 then (if st.dir < 0 then " is-from-up" else " is-from-down") .. (if st.quick then " is-quick" else "") else ""
	child.p.class = class .. " ar-hist-e" .. (if asks then " is-ask" else "") .. (if st.held ~= nil then " is-held" else "") .. moves
	if st.land ~= nil then child.p.class ..= " is-landing" end
	if st.began then child.p.class ..= " is-stepped" end

	st.size = 0
	local pane = agent.pane
	table.clear(st.sizes)
	-- Your newest turn: the card's own nodes, or those it had; nil: the session's.
	local own = st.own
	local kept = if own ~= nil then over_of(st, own.turn) else nil
	local mine_n = if own ~= nil then own.turn.n else st.n
	local mine_nodes: { any }? = if own == nil then nodes elseif kept ~= nil then shown_again(ctx, kept) else nil
	-- Where your answers stand in the place of your message, that is over them, with
	-- the old turns.
	local opener: any? = nil
	st.opener, st.missing_prompt = nil, nil
	if mine_nodes ~= nil then
		for _, node in mine_nodes do
			if class_has(node, "is-answers") or class_has(node, "is-cancelled") then
				if st.index ~= nil and st.index.turns[mine_n] ~= nil then opener = message_over(ctx, st, agent, mine_n) end
				st.missing_prompt = opener == nil
				break
			end
		end
	end
	-- A question rests alone. What led to it in its turn, your message first, joins
	-- over it as the old turns do, with their pill.
	if asks then
		-- Prompt.decorate can place the previous answer after the final step.
		-- Stop at the question's body, head or fields, not at the final step.
		local last, work = 0, false
		for i, node in nodes do
			if class_has(node, "ar-ask-work") then work = true
			elseif not class_has(node, "ar-prompt") then break end
			last = i
		end
		if work then
			local kids: { any } = if opener ~= nil then opener.c else {}
			local before = own_nodes(ctx, st, agent, table.move(nodes, 1, last, 1, {}), st.n, false)
			table.move(before, 1, #before, #kids + 1, kids)
			st.opener = turn_height(#kids, item_bytes((detail :: C.Detail).stream))
			if st.cut == nil then
				local hold = U.div("ar-hist-hold is-rest", { U.div("ar-hist-dock", { turn_pill(st, pane, total, total - 1) }, "d") }, "hr")
				if typing(ctx) then keep({ hold }) end
				table.insert(kids, hold)
			end
			opener = U.div("ar-hist-turn is-own is-work", kids, "own-message")
			nodes = table.move(nodes, last + 1, #nodes, 1, {})
		end
	end
	local out: { any } = {}
	local from, joined = st.from, st.first < math.ceil(st.from) or (st.from % 1 ~= 0 and st.first <= total)
	-- (It joins as they do, and stands in the text that began at one of them.)
	local at_prompt = from == total and st.at_prompt
	-- (It was not there at the place the card goes back to: it joins after that.)
	local unheaded = st.goal ~= nil and st.goal.drawn and st.goal.spot.from ~= nil and not st.goal.spot.headed
	st.hid = unheaded and opener ~= nil
	if (from >= total and not st.joined and not at_prompt) or unheaded then opener = nil end
	st.headed = false
	local ends = total - 0.5 -- the last place of the old turns
	if st.upto ~= nil and st.upto >= ends then st.upto = nil end
	-- A page boundary is not the end of the conversation.
	if st.upto ~= nil then
		child.p.class ..= " is-partial"
	elseif more_above(st, total) then
		child.p.class ..= " has-earlier"
	end
	local to = st.upto or ends
	local padded = st.padded and to == ends and from < total and not asks and not sides
	-- What the text began with can stand at the upper edge, however short it is: from
	-- there on the text is in a part as high as its box at least. (Round a question a
	-- part would give its fields other paths: there a mark reaches as far down.)
	local began: { any } = if asks then out else {}
	local function start()
		if asks then
			table.insert(out, U.div("ar-hist-start", { U.div("ar-hist-reach", nil, "r") }, "start"))
		else
			table.insert(out, U.div("ar-hist-from", began, "from"))
		end
	end
	-- On a jump to the newest prompt, put the snap point before the
	-- opener, not between it and the answers or question.
	local function part(list: { any }, a: number, b: number, key: string)
		local over = if b == ends and not at_prompt then opener else nil
		if (total == 1 or b < a) and over == nil then return end
		local turns = blocks(ctx, st, agent, a, b)
		if over ~= nil then
			table.insert(turns, over)
			st.headed = true
		end
		table.insert(list, U.div("ar-hist-old" .. (if b < ends then " is-mid" else ""), turns, key))
	end
	-- The turns over the place that the text begins at. A client that shows this box
	-- later (an iPhone that comes back) draws it at its top, and no scroll that went
	-- out before reaches it. So there they take no room until the text has moved
	-- (history.css `is-before`): it shows that place too. `V.greet` moves it, by the
	-- line under them. (On the way to a place they do: the scroll counts lines from
	-- the top. So they do for a box that is back at the very top.)
	st.settled = false
	local function join(b: number)
		local drawn = #out
		part(out, st.first, b, "join")
		if #out == drawn then return end
		out[#out].p.class ..= " is-before"
		if st.goal ~= nil or st.topped then
			child.p.class ..= " is-aiming"
			return
		end
		st.settled = true
		table.insert(out, U.div("ar-hist-room", nil, "step"))
		table.insert(out, U.div("ar-hist-gate", { U.div("", nil, "i") }, "gate"))
	end
	-- Your newest turn, with the note of what came since. The messages of that
	-- are in it, up to omp's newest reply: there the note ends.
	local lead: any, replies: { any } = nil, {}
	if sides then lead, replies = since(ctx, st, agent, nodes) end
	local function mine(list: { any }, whole: boolean)
		local height = turn_height(#nodes, if detail == nil then 0 elseif st.runs then item_bytes(detail.stream) else #(detail.text or ""))
		if from == total or padded then height = math.max(height, st.high or 0) end
		st.sizes[total] = height + (if opener ~= nil then st.opener or 0 else 0)
		if asks then
			for _, node in own_nodes(ctx, st, agent, nodes, st.n, false) do table.insert(list, node) end
			return
		end
		local kids: { any } = {}
		if mine_nodes ~= nil then
			kids = own_nodes(ctx, st, agent, mine_nodes, mine_n, own ~= nil)
		else
			local one = content(ctx, st, agent, own :: Group, total, "o", true)
			st.size += one.size
			st.sizes[total] += one.height
			table.insert(kids, U.div("ar-hist-turn", one.nodes, "own"))
		end
		if sides and whole then
			table.insert(kids, lead)
			if st.cut == nil then table.insert(kids, note(ctx, st, pane, 1)) end
		end
		table.insert(list, U.div("ar-hist-mine" .. (if own == nil then " is-now" else "") .. (if whole then "" else " is-part"), kids, "mine"))
	end
	-- One line of room for the scroll by one line (`V.after`): together they move nothing.
	if st.room ~= nil then table.insert(out, U.div("ar-hist-room", nil, "room")) end
	if from > total then
		-- It began at what came since.
		if joined then
			join(ends)
			mine(out, false)
		end
		start()
		table.insert(began, lead)
	elseif from == total then
		if joined or opener ~= nil then join(ends) end
		start()
		if at_prompt and opener ~= nil then
			table.insert(began, U.div("ar-hist-old", { opener }, "opener"))
			st.headed = true
		end
		mine(began, true)
	else
		if joined then join(from - 0.5) end
		start()
		part(began, from, to, "old")
		if to == ends then mine(if padded then out else began, true) end
	end
	if from >= total or to == ends then table.move(replies, 1, #replies, #began + 1, began) end
	-- (The old turns keep their own, `content`; what is new in this draw is here.)
	if typing(ctx) then
		if sides then keep({ lead }); keep(replies) end
		for _, node in out do
			if key_of(node) == "dock" then keep({ node }) end
		end
	end
	-- The context line's press areas reach over the text. In the text they lie
	-- under the pill, whose presses they took from outside.
	if st.cold ~= nil then table.insert(out, U.div("ar-hist-cold", st.cold, "cold")) end
	-- A turn that runs has a pill too, away from its end: under the old turns'.
	if st.runs and st.cut == nil and st.away and total > 1 and (st.at == nil or st.at == total) then
		table.insert(out, U.div("ar-hist-dock is-base", { turn_pill(st, pane, total, if st.at == nil then total else total - 1) }, "dock"))
	end
	child.c = out
	st.last_text, st.seen = { key = child.p.key, class = child.p.class, c = out }, child.p.key
	st.nest = if asks then "" elseif sides then ".from.s" .. st.n elseif padded then ".mine" else ".from.mine"
end

-- The path under its card of the open card's own texts, for a reveal. `box`:
-- the key Simul gives their box.
function V.path(ui: any, pane: number, box: string): string
	local st = store(ui).cards[pane]
	if st == nil or st.box == nil or st.base ~= box then return "." .. box .. ".inner" end
	return "." .. st.box .. ".inner" .. (st.nest or "")
end

-- Tern reports the height of the text, not each turn. Fit a run of
-- estimated turn heights to the space between two known positions.
local function turn_scale(st: St, first: number, last: number, height: number, extra: number?): number
	local sum = extra or 0
	for g = first, last do sum += st.sizes[g] or 0 end
	return math.max(1, height) / math.max(1, sum)
end

-- How far the start of the measured turn is from the text's end. Tern
-- corrects the height of old turns as they come into view, and a report does
-- not say whose height changed. The newest turn still fills its box
-- (history.css), so the bottom of the text belongs to it.
local function measured_tail(st: St, start: number, total: number): number?
	local tail = if st.began then st.at_end else st.rest
	if tail ~= nil and st.high ~= nil and start == total and not st.asks and (st.from == total or st.padded) then
		return math.max(tail, st.high + 1)
	end
	return tail
end

-- A step measures the start of its turn. At rest the measurement starts
-- at the newest reply, after any original prompt above the answers.
local function mark_scales(st: St, total: number, last: number): (number, number, number)
	local height = st.content
	if height == nil or st.grew ~= nil then return last, 1, 1 end
	local start = if st.began then st.from else total
	local tail = measured_tail(st, start, total) or 0
	local opener = if start == total and not st.at_prompt then st.opener or 0 else 0
	if not st.measured or start % 1 ~= 0 or start <= st.first or start > last or tail <= 0 or tail >= height then
		local scale = turn_scale(st, st.first, last, height)
		-- After a reflow the old measurement is stale, but .ar-hist-from
		-- still fills at least one viewport, even for a one-line reply.
		local high = st.high or 0
		if st.from < total or st.first >= total or height <= high or ((st.sizes[total] or 0) - opener) * scale >= high then
			return st.first, 1, scale
		end
		start, tail = total, high
	end
	local before = turn_scale(st, st.first, start - 1, height - tail, opener)
	return start, before, turn_scale(st, start, last, tail + opener * before)
end

-- A running reply can grow. A jump to or from an answered prompt can
-- put it inside or outside the viewport of space above the answers.
-- Only use a shared end if both boxes have a fixed boundary.
local function fixed_tail(st: St): boolean
	return st.upto ~= nil or (not st.runs and not st.asks and #st.side == 0 and st.opener == nil)
end

-- Save the weights only on the first tap, before the new box resets its
-- measurements. A page can include unmarked turns between your prompts.
local function keep_strip(st: St): Strip
	if st.strip ~= nil then return st.strip end
	local total = total_of(st)
	local last = math.floor(st.upto or total)
	local start, before, after = mark_scales(st, total, last)
	local heights = {}
	for g = st.first, last do
		heights[g] = (st.sizes[g] or 0) * (if g < start then before else after)
	end
	local height = if fixed_tail(st) and st.grew == nil and not st.waiting then st.content else nil
	local padded = height ~= nil and (st.from == total or st.padded == true)
	return { first = st.first, last = last, heights = heights, height = height, padded = padded }
end

-- Without a measurement, count only compact turns: a prompt, its
-- byline, a reply and the gaps. A whole file can be one line of code.
local function compact_height(st: St, first: number, last: number): number
	local height = 0
	for g = first, last do
		height += math.min(5 * LINE, st.sizes[g] or 0)
	end
	return height
end

-- Tern reports only when scrolling stops. A flick straight after a tap
-- can leave the page before that first report. If the two boxes share
-- an end, the measured height of the old page locates its other end.
local function outside_strip(st: St, strip: Strip, top: number, height: number, high: number): boolean
	local first, last = st.first, math.floor(st.upto or total_of(st))
	if first >= strip.first and last <= strip.last then return false end
	if strip.height ~= nil and fixed_tail(st) then
		if last == strip.last then return height - top > strip.height + 24 end
		if first == strip.first then return top > strip.height + 24 end
	end
	-- Only give up the snap point if even a compact page puts it more
	-- than a viewport away. Do not scale the prefix by a growing reply.
	return top + high < compact_height(st, first, strip.first - 1)
		or height - top + high < compact_height(st, strip.last + 1, last)
end

-- Tern reports a scroll only once it rests, so the styles light the marks
-- meanwhile, from where each turn begins (history.css). `edges`: that place for
-- each turn, and the last one's end: 0 is the text's top, 1 the anchor, 2 the
-- text's end. `anchor`: a turn boundary that text joining or growing on its
-- other side does not move, in px from the top, or from the end with `tail`.
-- Nil while no boundary is known: the drawn mark stays until the next report.
type Range = { edges: { [number]: number }, anchor: number, tail: boolean, high: number }
local function live_marks(st: St, total: number, last: number, marked: number?): Range?
	local first, high, content, top = st.first, st.high, st.content, st.top
	if high == nil or first > last then return nil end
	local start = if st.began then st.from else total
	-- A step's turn stays the current one this near its start (`V.scrolled`).
	local slack = if st.at ~= nil then 24 else 0
	local edges: { [number]: number } = {}
	if content ~= nil and top ~= nil and st.grew == nil then
		local from, before, after = mark_scales(st, total, last)
		local y = 0
		for g = first, last do
			edges[g] = y
			y += (st.sizes[g] or 0) * (if g < from then before else after)
		end
		edges[last + 1] = content
		-- After a reflow only the step says which turn this is.
		if st.at ~= nil and marked ~= nil then
			for g = first, marked do edges[g] = math.min(edges[g], math.max(0, top - slack)) end
			for g = marked + 1, last do edges[g] = math.max(edges[g], top + slack + 1) end
		end
		local anchor = edges[from] or 0
		for g = first, last + 1 do
			local at = edges[g]
			edges[g] = if at < anchor then at / anchor else 1 + (at - anchor) / math.max(1, content - anchor)
		end
		return { edges = edges, anchor = anchor, tail = false, high = high }
	end
	-- The text changed since the last report. What it did not change is the
	-- distance of the measured turn from one of its two ends.
	local tail = measured_tail(st, start, total)
	if start % 1 ~= 0 or start < first or start > last then return nil end
	local anchor, from_end = 0, false
	if start > first or (start == total and st.opener ~= nil and not st.at_prompt) then
		if not st.measured or tail == nil then return nil end
		if st.grew ~= "under" then
			anchor, from_end = tail + slack, true
		elseif content ~= nil and st.reported == first then
			anchor = math.max(0, content - tail - slack)
		else
			return nil
		end
	end
	local opener = if start == total and not st.at_prompt then st.opener or 0 else 0
	local over, under = opener, -opener
	for g = first, last do
		if g < start then over += st.sizes[g] or 0 else under += st.sizes[g] or 0 end
	end
	local y = 0
	for g = first, last do
		edges[g] = if y < over then y / over else 1 + (y - over) / math.max(1, under)
		y += st.sizes[g] or 0
	end
	edges[last + 1] = 2
	return { edges = edges, anchor = anchor, tail = from_end, high = high }
end

-- A number for the styles. Tern gives a node's bounds to them as
-- `--sf-min-w` and `--sf-max-w`; history.css undoes the bounds.
local function css_number(value: number): string
	return string.format("%.6fch", value)
end

-- The strip belongs to the scroller for drags and wheel events, but
-- paints against its frame. Other writers take space but get no mark.
-- cards.css shows it with the scroll bar of the viewer's own Tern.
-- class-ok: sf-scroll-bar, sf-scroll-thumb: the bar before Tern 1.0.6, which a phone can still run.
local function prompt_marks(st: St, ctx: C.ViewCtx, agent: C.Agent): any
	local stream, editing = own_stream(ctx, agent), typing(ctx)
	local total = total_of(st)
	local last = math.floor(st.upto or total)
	local start, before, after = mark_scales(st, total, last)
	-- A join changes the height without necessarily sending a scroll report.
	-- Hold the reading mark until the new geometry is known.
	local reading = if st.at ~= nil then math.floor(st.at) else nil
	if reading == nil and (st.grew ~= nil or st.content == nil) then
		reading = if st.marked ~= nil and st.away then math.min(last, math.max(st.first, st.marked.turn)) else last
	end
	-- The reading position belongs to the text in the new box. Its edges
	-- can differ from those of the page of buttons the reader tapped.
	local marked, y, top = nil, 0, st.top or 0
	for g = st.first, last do
		local height = (st.sizes[g] or 0) * (if g < start then before else after)
		if reading == g or (reading == nil and (top + 0.5 < y + height or g == last)) then
			marked = { turn = g, top = y, bottom = y + height }
			break
		end
		y += height
	end
	local live = live_marks(st, total, last, if marked ~= nil then marked.turn else nil)
	local strip = st.strip
	local slots: { any }, gap = {}, 0
	local first = if strip ~= nil then strip.first else st.first
	local finish = if strip ~= nil then strip.last else last
	for g = first, finish do
		local group = group_at(st, g)
		local prompt = if group ~= nil then group.turn.who == "you" and Transcript.prefix(group.turn.head) == nil
			else stream ~= nil and stream.prompt ~= nil and string.find(stream.prompt, "%S") ~= nil and by_you(stream)
		local height = if strip ~= nil then strip.heights[g] else (st.sizes[g] or 0) * (if g < start then before else after)
		if not prompt or (g == total and st.missing_prompt) then
			if #slots == 0 then gap += height else slots[#slots].p.grow += height end
			continue
		end
		if gap > 0 then
			table.insert(slots, U.el("div", { key = "gap", grow = gap }))
			gap = 0
		end
		local class = if marked ~= nil and marked.turn == g then "ar-hist-tick is-cur" else "ar-hist-tick"
		local act = "hist-prompt=" .. agent.pane .. ":" .. g
		local label = "Go to prompt " .. g
		local head = if group ~= nil then group.turn.head else (stream :: C.Stream).prompt :: string
		-- A touch and hold can focus a field without a tap. Only the
		-- button's click jumps; the field just keeps the keyboard.
		local jump = U.el("button", {
			key = "go", class = "ar-hist-jump", title = if head == "" then label else label .. ": " .. U.clip(head, 72),
			attrs = { ["aria-label"] = label }, actions = { click = act },
		}, if editing then { U.tap_field("ar-keep-tap", "keep-stay") } else nil)
		local slot: { [string]: any } = { key = "t" .. g, class = class, grow = height }
		-- (A page of marks can reach further than the text that is drawn.)
		local a, b = if live ~= nil then live.edges[g] else nil, if live ~= nil then live.edges[g + 1] else nil
		if a ~= nil and b ~= nil then
			slot.class ..= " is-live"
			slot.min, slot.max = { w = css_number(a) }, { w = css_number(b) }
		end
		table.insert(slots, U.el("div", slot, { jump }))
	end
	st.marked = if #slots > 0 then marked else nil
	if #slots == 0 then return nil end
	-- A short card has a 1px scroll range for the keys (cards.css). Before
	-- the first report, show a lone mark only if there is more text below.
	local long = #slots > 1 or (st.content ~= nil and st.high ~= nil and st.content > st.high + 1)
	local marks = U.div("ar-hist-marks" .. (if long then "" else " is-short") .. (if live ~= nil and live.tail then " is-tail" else ""), slots, "marks")
	if live ~= nil then marks.p.min, marks.p.max = { w = css_number(live.anchor) }, { w = css_number(live.high) } end
	return marks
end

-- The scroller of that text (lib/v_card.luau `text_box`): it reports where it
-- comes to rest, and keeps to its end only where the text rests there.
function V.boxed(ctx: C.ViewCtx, agent: C.Agent, wrapped: any)
	local all = store(owner(ctx))
	local st = all.cards[agent.pane]
	if st == nil or st.box == nil or not V.can(agent) then return end
	local scroll = wrapped.c[1]
	if all.shown == agent.pane and st.held == nil then
		local marks = prompt_marks(st, ctx, agent)
		if marks ~= nil then table.insert(scroll.c, marks) end
	end
	local inner = scroll.p
	inner.report = true
	inner.stick = nil
	local follow = if st.began then st.at == nil and st.off == false else not (st.waits and st.top == nil)
	if st.pin and follow and st.cut == nil and st.held == nil and st.upto == nil then
		-- A step never arms a follow. Re-enable it only at the real end.
		inner.stick = "end"
		if st.free then inner.pinned = false end
	end
end

function off_rest(st: St): boolean
	if st.pin then return st.off == true end
	return st.from_end ~= nil and st.rest ~= nil and math.abs(st.from_end - st.rest) > 24
end

-- A crew member you are reading keeps both its tab and its card's lane.
-- A step counts before the first report. A drag need not cross a turn
-- boundary, and can be in a running turn, whose box is never kept on close.
function V.crew_reader(ui: any): number?
	local pane, all = ui.crew_active, ui.history
	if ui.view ~= "agents" or ui.open == nil or pane == nil or all == nil then return nil end
	-- (After a load, before the first draw: its place still waits.)
	if all.loaded and all.spots[pane] ~= nil then return pane end
	if all.shown ~= pane then return nil end
	local st: St? = all.cards[pane]
	if st ~= nil and st.held == nil and (st.goal ~= nil or st.at ~= nil or st.away or (st.off ~= nil and off_rest(st))) then return pane end
	return nil
end

-- A card you left keeps its text box, hidden, and so your place in it
-- (lib/scroll_memory.luau): with the same text, old turns and all. At rest there
-- is no place to keep: a new box opens there.
local function has_place(st: St): boolean
	if st.asks or st.last_text == nil or st.runs then return false end
	return st.began or st.away or next(st.open) ~= nil or off_rest(st)
end
-- Without a child, check the box before building its text. Only a drawn
-- box keeps a place. Nil: this view draws no such card.
function V.kept(ctx: C.ViewCtx, agent: C.Agent, child: any): boolean?
	if not V.can(agent) then return nil end
	local all = store(owner(ctx))
	local st = all.cards[agent.pane]
	if st == nil or st.session ~= session_of(agent) or not has_place(st) then return false end
	-- (The open card of the last draw: you leave it only now.)
	if all.shown ~= agent.pane and not fresh(st.read) then return false end
	if child == nil then return true end
	all.kept[agent.pane] = all.renders
	local text = st.last_text :: any
	child.p.key, child.p.class, child.c = text.key, text.class, text.c
	return true
end
-- What its text weighs there, in bytes: `size` for the newest turn, and the old ones.
function V.kept_size(ui: any, agent: C.Agent, size: number): number
	if not V.can(agent) then return size end
	local st = store(ui).cards[agent.pane]
	return if st ~= nil and has_place(st) then size + st.size else 0
end

-- The parts of the card around the text ------------------------------------------------------------------

-- The list of your turns, over the pill: the time, your message, how omp's reply
-- began, and a thin line for what others sent after it. In a rewind a line moves
-- the cut, and the thin ones are not there.
local function popover(ctx: C.ViewCtx, st: St, agent: C.Agent, class: string): any
	local now, pane, total = ctx.now, agent.pane, total_of(st)
	local cut = st.cut
	local cur = if cut ~= nil then number_of(st, (split(cut))) else math.floor(st.at or 0)
	local rows: { any } = {}
	local day: string? = nil
	local function thin(g: number, list: { Turn }, act: string)
		if #list == 0 or cut ~= nil then return end
		table.insert(rows, U.el("button", { key = "side" .. g, class = "ar-hist-row is-side", actions = { click = act } }, { U.text("ar-hist-row-s", came_words(list, #list, 1), "s") }))
	end
	local function row(g: number, turn: Turn)
		local at = turn.at
		if at ~= nil then
			local label = day_words(at, now)
			if label ~= day then
				day = label
				table.insert(rows, U.div("ar-hist-day", { U.text("", label, "t") }, "d" .. g))
			end
		end
		table.insert(rows, U.el("button", { key = "row" .. g, class = "ar-hist-row" .. (if g == cur then " is-cur" else ""), actions = { click = "hist-to=" .. pane .. ":" .. g } }, {
			U.text("ar-hist-row-at", if at ~= nil then clock(at) else "", "at"),
			U.div("ar-hist-row-l", {
				U.text("ar-hist-row-t", (if turn.who ~= "you" then who_of(turn) .. ": " else "") .. (if turn.head ~= "" then turn.head elseif turn.id == nil then "Before the first message" else "No text"), "t"),
				U.text("ar-hist-row-s", turn.said or "", "s"),
			}, "l"),
		}))
	end
	local middle = st.around or (if cur > 0 then cur else total)
	local a, b = math.max(1, middle - V.ROWS), math.min(#st.old, middle + V.ROWS)
	local words = skipped(st)
	if a == 1 and words ~= nil then table.insert(rows, U.div("ar-hist-day", { U.text("", words, "t") }, "skip")) end
	if a > 1 then table.insert(rows, U.el("button", { key = "earlier", class = "ar-hist-row is-side", actions = { click = "hist-around=" .. pane .. ":" .. a } }, { U.text("ar-hist-row-s", U.plural(a - 1, "earlier turn", "earlier turns"), "s") })) end
	for g = a, b do
		row(g, st.old[g].turn)
		thin(g, st.old[g].after, "hist-to=" .. pane .. ":" .. g .. ".5")
	end
	if b < #st.old then
		table.insert(rows, U.el("button", { key = "later", class = "ar-hist-row is-side", actions = { click = "hist-around=" .. pane .. ":" .. b } }, { U.text("ar-hist-row-s", U.plural(#st.old - b, "later turn", "later turns"), "s") }))
	elseif st.own ~= nil then
		row(total, (st.own :: Group).turn)
		thin(total, st.side, "hist-since=" .. pane)
	else
		table.insert(rows, U.el("button", { key = "newest", class = "ar-hist-row is-newest" .. (if cur == total then " is-cur" else ""), actions = { click = "hist-to=" .. pane .. ":" .. total } }, {
			U.text("ar-hist-row-at", "Now", "at"), U.div("ar-hist-row-l", { U.text("ar-hist-row-t", "Your newest turn", "t") }, "l"),
		}))
	end
	return U.div("ar-s-box ar-hist-listbox" .. class, {
		U.el("div", { key = "hc", class = "ar-s-hc ar-hist-pop", actions = { outside = "hist-list-close=" .. pane } }, {
			U.node("scroll", { key = "rows", role = "ar-hist-rows", stick = if cur == 0 or cur > total - 5 then "end" else nil }, rows),
		}),
	}, "histlist")
end

-- Before the card's parts are drawn: a rewind that opened or closed since the
-- last render, and which entry omp goes to for its cut.
function V.before(ctx: C.ViewCtx, agent: C.Agent)
	local all = store(owner(ctx))
	if not V.can(agent) then left(all); all.shown = nil; return end
	if all.shown ~= agent.pane then
		left(all)
		-- (What a card you left keeps no box for goes, but for the last one: it can come later in this draw.)
		for pane in all.cards do
			if pane ~= agent.pane and pane ~= all.shown and (all.kept[pane] or 0) < all.renders - 1 then all.cards[pane], all.kept[pane] = nil, nil end
		end
		all.shown = agent.pane
		local loaded = all.loaded
		all.out, all.loaded = nil, nil
		local st = all.cards[agent.pane]
		local here = st ~= nil and all.kept[agent.pane] == all.renders - 1
		local memory = (ctx :: any).scroll_memory
		if st ~= nil and here and fresh(st.read) and not (memory ~= nil and memory.replaced) then
			-- It comes back from its kept box, where you left it.
			st.arrow, st.topped = nil, nil
			-- (A client that left holds nothing open.)
			local topped: { [number]: boolean } = {}
			local function at_top(conn: number?, top: number?)
				if top ~= nil and top < 1 and (conn == nil or all.conns == nil or all.conns[conn]) then topped[conn or 0] = true end
			end
			at_top(st.client, st.top)
			for conn, view in st.views do at_top(conn, view.top) end
			if next(topped) ~= nil then st.topped = topped end
			st.waits, st.room, st.more, st.dir, st.list, st.listed = false, nil, nil, 0, false, nil
		else
			-- Another turn took over the kept box: that is a new one too.
			start_of(all, agent.pane, session_of(agent), if st ~= nil and here then st.box else nil)
			local goal = all.cards[agent.pane].goal
			if goal ~= nil and loaded then goal.asks = ASKS end
		end
		touch(all, agent.pane)
	end
	local st, path = state(ctx, agent, true), ctx.open_path
	local placed = false
	if all.out or (st.path ~= nil and path ~= nil and path ~= st.path) then
		local held = st.held
		if held ~= nil then
			renew(st, nil)
			if held.all then st.held, held.still = held, false end
		elseif all.out and st.cut == nil and not fresh(st.read) then
			st.goal, all.spots[agent.pane] = nil, nil
			renew(st, nil)
		elseif st.cut == nil and st.path ~= path and st.works and agent.state ~= "working"
			and (st.scrolled == nil or ms() - st.scrolled >= READING_MS) then
			-- The turn ended, and its card went to another lane.
			st.goal, all.spots[agent.pane] = nil, nil
			renew(st, nil)
		else
			move(st, all.spots[agent.pane])
			placed = true
		end
		if all.out then touch(all, agent.pane) end
	end
	st.path, all.out, all.drew = path or st.path, nil, true
	local Rewind = require("./rewind_card") :: any
	local sheet = ctx.ui.sheet
	local on = Rewind.is(sheet) and (sheet :: any).pane == agent.pane
	if on and st.lost then
		-- There is no such rewind now.
		owner(ctx).sheet, ctx.ui.sheet, on = nil, nil, false
	end
	st.lost = nil
	local held, src = st.held, st.src
	if held ~= nil and ((agent.state ~= "idle" and agent.state ~= "working") or ms() >= held.till or held.at ~= st.own_at or held.msg ~= st.own_msg
		or (not held.whole and src ~= nil and src.ran and src.index ~= held.index)) then
		begin(st, nil, -1)
		st.total = nil -- (A new box as it is; no turn comes or goes in it.)
	end
	if on and st.cut == nil then
		-- It opens in the text as it stands; only an item that may be out of view comes to the top.
		st.arrow = nil
		local own = st.own
		local cut = st.want or place_of(if own ~= nil then own.turn.n else st.n, 1)
		st.cut, st.cut_id = cut, st.want_id or id_at(st, cut)
		st.rested = st.at == nil and not st.away
		if st.far then begin(st, number_of(st, (split(cut))), -1) end
	elseif not on and st.cut ~= nil then
		-- Cancel leaves the text as it stands. One that was opened at rest and
		-- went to another turn goes back there, and so does one that was made, once
		-- the card has the turn that omp is at now: until then what it took out is dim.
		local own, place = st.cut_of, st.cut :: number
		st.cut, st.cut_id = nil, nil
		local all = place <= place_of(if st.own ~= nil then st.own.turn.n else st.n, 1)
		if st.went and own ~= nil and own.at == st.own_at and own.msg == st.own_msg and (all or not placed) then
			if placed then renew(st, nil) end
			st.held = { at = own.at, msg = own.msg, whole = place <= place_of(st.n, 1), all = all, index = st.index, till = ms() + HELD_MS, still = not placed }
		elseif st.went or (st.rested and st.moved) then
			begin(st, nil, if st.went then -1 else 1)
		elseif st.off then
			st.free = true -- (The box keeps to its end again, but only if it is there: `V.boxed`.)
		end
		st.rested, st.moved, st.went = nil, nil, nil
	end
	st.want, st.want_id, st.far, st.aimed = nil, nil, nil, st.cut
	if st.cut ~= nil then
		if st.cut_id == nil then st.cut_id = id_at(st, st.cut) end
		local to, mine = target_of(st, st.cut :: number)
		-- omp goes only while its newest message is the newest one that this text shows. One
		-- that is too new for the index is in omp's outline, for a rewind to that one alone.
		local index = st.index
		if sheet.going == nil then st.cut_of = { at = st.own_at, msg = st.own_msg } end
		local stream = own_stream(ctx, agent)
		local new = not st.uncertain and st.cut == place_of(st.n, 1) and (index == nil or index.turns[st.n] == nil) and by_you(stream)
		Rewind.aim(sheet, to, mine, if new then nil elseif not st.uncertain and index ~= nil then index.last else "",
			to == nil and not new and index ~= nil and index.turns[(split(st.cut :: number))] ~= nil, st.own_at, st.own_id, if stream ~= nil then stream.prompt else nil)
	end
end

-- The open card's parts, once they are drawn.
function V.card(ctx: C.ViewCtx, agent: C.Agent, kids: { any }): { any }
	if not V.can(agent) then return kids end
	local st = state(ctx, agent)
	local cut, pane = st.cut, agent.pane
	local bar: any = if cut ~= nil then (require("./rewind_card") :: any).bar(ctx.ui.sheet, agent) else nil
	local words: any = if cut ~= nil then takes(ctx, st, agent) else nil
	local out: { any } = {}
	local asks, texted = false, false
	st.cold = nil
	for _, node in kids do
		local key = key_of(node)
		asks, texted = asks or key == "scroll", texted or key == "body"
		if key == "cold" and type(node.c) == "table" then
			-- With a question it stays over the text until the pill comes: a short
			-- question ends higher than its box, and would have it over its buttons.
			if asks then
				if cut == nil and not st.away and st.at == nil then table.insert(out, node) end
			elseif not texted then
				-- (A session with no message yet has no text, and no pill.)
				table.insert(out, node)
			elseif cut == nil then
				st.cold = node.c
			end
			continue
		end
		local quick = key == "quick" or class_has(node, "ar-quicks")
		if cut ~= nil then
			if class_has(node, "ar-reply-note") then continue end
			if quick then
				-- In the quick replies' own row, so nothing moves.
				node.p.class = (node.p.class or "") .. " is-hist-takes"
				table.insert(node.c, words)
				words = nil
			elseif key == "reply" then
				if words ~= nil then table.insert(out, words) end
				words = nil
				-- In the field's own box, for the same reason.
				node.p.class, node.p.actions = (node.p.class or "") .. " is-hist-bar", nil
				table.insert(node.c, bar)
				bar = nil
			end
		end
		if cut ~= nil and key == "pillbox" then node.p.class = (node.p.class or "") .. " is-hist-off" end
		table.insert(out, node)
		local over = cut == nil and st.at ~= nil and st.at > total_of(st)
		if (key == "body" or key == "scroll") and (over or (total_of(st) > 1 and (cut ~= nil or st.list))) then
			local g = if cut ~= nil then number_of(st, (split(cut))) else math.floor(st.at or total_of(st))
			local high = if class_has(node, "has-pill") then " is-up" else ""
			local at_start = cut ~= nil and cut == place_of((group_at(st, g) or { turn = { n = st.n } } :: any).turn.n, 1)
			local up = if cut ~= nil then (if at_start then g - 1 else g) elseif st.listed or (st.at ~= nil and st.at > g) then g else g - 1
			table.insert(out, U.div("ar-s-box ar-hist-over" .. high, { pill(st, pane, st.box or key, g, up, if g < total_of(st) then g + 1 else nil, cut == nil and not over) }, "histover"))
			if st.list then table.insert(out, popover(ctx, st, agent, high)) end
		end
	end
	if words ~= nil then table.insert(out, words) end
	if bar ~= nil then table.insert(out, bar) end
	return out
end

-- Scrolling -------------------------------------------------------------------------------------------------

-- What the roster does for this view.
export type Hands = {
	ui: any, agent: C.Agent?,
	frame: (ops: { any }) -> (), reveal: (path: string, align: string) -> (), place: () -> (), render: () -> (),
	perform: (act: string, value: string) -> (),
	reader: History.Hands,
}

-- Reads the whole of a unit.
local function read_unit(st: St, h: Hands, id: string, read: Read)
	local src = st.src :: any
	if st.reads[id] ~= read then return end
	if src == nil then st.reads[id] = nil; return end
	local function done(value: any, left: boolean?)
		-- A later result can replace this request before its answer arrives.
		if st.reads[id] ~= read then return end
		if left then
			st.reads[id] = nil
		elseif type(value) == "table" and value.items ~= nil and value.revision ~= nil and value.revision ~= (read.revision or "") then
			-- Ask for one fresh index. A second mismatch waits for an independent
			-- index change or a manual reopen, never a loop of reads.
			if read.recovery ~= "retried" then src.stamp = nil end
			read.failed, read.recovery = true, "mismatch"
		elseif type(value) == "table" and (value.items ~= nil or value.text ~= nil) then
			read.items, read.omitted, read.text = value.items, value.omitted, value.text
		else
			read.failed = true
		end
		h.render()
	end
	if src.units ~= nil then done(src.units[id]) else History.unit(src, id, h.reader, done) end
end

-- Tern reports only at rest. Leave room for another flick on a short screen.
local function near_start(st: St): boolean
	if st.first <= 1 or st.top == nil or st.high == nil then return false end
	local near = 3 * st.high
	local trimmed = st.back ~= nil and st.back.first == st.first
	return st.top < (if st.joined and st.older and not trimmed then math.max(near, 4096) else near)
end

local function near_end(st: St): boolean
	return st.upto ~= nil and st.from_end ~= nil and st.high ~= nil and st.from_end < 4 * st.high
end

-- After a draw. The turns around those the text began with join it, and what you
-- see stays. A box at its very top does not hold its place while text comes in
-- above. So it goes one line down, with one line of room at the text's top, and
-- nothing moves; its report says that it did; the text comes in the room's place.
-- `path`: the open card's; `body`: what the draw put on the screen, the last one
-- when it drew none.
function V.after(h: Hands, path: string?, body: any)
	local all = store(h.ui)
	all.renders += 1
	if body ~= all.body and not all.drew then
		left(all)
		all.out = true
	end
	all.body, all.drew = body, nil
	local agent = h.agent
	if agent == nil then left(all); all.shown = nil; return end
	local st = all.cards[agent.pane]
	if st == nil or path == nil or not V.can(agent) then return end
	if st.path ~= path then
		-- (The projects view knows the path only now: its cards stand in another order.)
		local moved = st.path ~= nil
		st.path = path
		if moved then
			move(st, all.spots[agent.pane])
			tern.timer(0, h.render)
			return
		end
	end
	if st.land then
		st.land, st.placed = false, ms()
		-- Only this box scrolls. Its sole snap point is the start of the
		-- chosen turn. A reveal would also snap the lane around it.
		h.frame({ { "scroll", path .. "." .. (st.box :: string) .. ".inner", "start" } })
	end
	note_spot(all, agent.pane, st)
	local goal = st.goal
	if goal ~= nil then
		local reading = false
		for id, read in st.reads do reading = reading or not holds(st, id) and (read.items == nil and read.text == nil and not read.failed) end
		if ms() >= goal.till and goal.sent ~= nil and goal.asks ~= nil then
			goal.asks = math.max(0, goal.asks - 1)
			goal.drawn, goal.sent, goal.till = nil, nil, ms() + GOAL_MS
			tern.timer(0, h.render)
			return
		end
		if ms() >= goal.till then
			goal.sent = nil
			give_up(st)
			goal = nil
		elseif goal.lines ~= nil and goal.drawn and not reading then
			local lines = math.clamp(goal.lines, -MOST, MOST)
			goal.lines, goal.sent, goal.till = nil, lines, ms() + REPORT_MS
			st.placed = ms()
			if lines ~= 0 then
				-- Tern has no op for an offset. Lines in one frame add up to one scroll.
				h.frame(table.create(math.abs(lines), { "scroll", path .. "." .. (st.box :: string) .. ".inner", if lines > 0 then "line-down" else "line-up" }))
				if goal.asks ~= nil then goal.till = ms() + ask_wait(goal) end
			else
				st.goal, goal, st.joined, st.stays, st.topped = nil, nil, nil, table.clone(goal.spot), { [0] = true }
			end
		end
		-- (What it held back is drawn now.)
		if goal == nil then tern.timer(0, h.render) end
		if goal ~= nil and goal.timed ~= goal.till then
			goal.timed = goal.till
			local wait, till = goal, goal.till
			tern.timer(till - ms() + 20, function() if st.goal == wait and wait.till == till then h.render() end end)
		end
	end
	if st.opened then
		st.opened = nil
		local cur = if st.cut ~= nil then number_of(st, (split(st.cut))) else st.at
		if cur ~= nil and cur <= total_of(st) - 5 then
			h.reveal(path .. ".histlist.hc.rows.row" .. math.max(1, math.floor(cur) - 2), "start")
			h.place()
		end
	end
	local held = st.held
	if held ~= nil then
		if not held.timed then
			held.timed = true
			tern.timer(math.max(50, held.till - ms()), h.render)
		end
		return
	end
	local src, wants = st.src, st.wants
	if src ~= nil and next(src.wanted) ~= nil then
		tern.timer(0, function() if History.fetch(src, h.reader) then h.render() end end)
	end
	if next(wants) ~= nil then
		st.wants = {}
		tern.timer(0, function()
			for id, read in wants do read_unit(st, h, id, read) end
		end)
	end
	if st.goal ~= nil then return end -- (Nothing joins on the way to a place.)
	-- A new box gets more on its own once; then only as you come near an end of it.
	local behind = more_above(st, total_of(st))
	if st.waits or not (st.more or (not st.joined and (behind or st.upto ~= nil))) then return end
	st.waits = true
	local gen = st.gen
	local function over(): boolean return st.gen ~= gen or all.cards[agent.pane] ~= st end
	local function ask(n: number)
		st.placed = ms()
		pcall(h.frame, { { "scroll", (st.path or "") .. "." .. (st.box or "body") .. ".inner", "line-down" } })
		-- No report: a busy Mac lost it, or you still scroll.
		tern.timer(900, function() if n < 20 and not over() and st.room ~= nil then ask(n + 1) end end)
	end
	-- Only the first join waits for the card to open or the step to finish.
	tern.timer(if st.joined then 0 elseif st.dir ~= 0 then 220 else 60, function()
		if over() then return end
		st.more = nil
		-- Another report may have changed the direction or the distance.
		local above = if st.joined then near_start(st) else behind
		local below = if st.joined then near_end(st) else st.upto ~= nil
		if not above and not below then st.waits = false; return end
		local first = if above then reach(st, math.min(st.first, #st.old + 1), -1) else st.first
		local last = if below then reach(st, math.floor(st.upto :: number), 1) else st.first
		first = math.min(first, st.first)
		load(st, h, first, last)
		-- From another host they come later: then a draw comes here again. (A
		-- text that grows after its report would count as the newest turn.)
		if coming(st, drawn_of(st, first, last)) then
			st.more, st.waits = true, false
			return
		end
		if below then
			st.upto, st.back = last + 0.5, nil
			if st.content ~= nil then grow(st, "under") end
		elseif st.joined and st.content ~= nil and st.grew == nil then
			local heights: { [number]: number? } = {}
			for conn, view in st.views do
				-- (Else about that, by the width: it leaves four screens.)
				heights[conn] = if view.grew == nil and view.content ~= nil then view.content
					elseif view.wide ~= nil and st.wide ~= nil then st.content * st.wide / math.max(1, view.wide) else nil
			end
			st.back = { first = st.first, height = st.content, heights = heights }
		end
		if not above then
			st.joined, st.waits = true, false
			h.render()
		elseif (st.top or 0) < 1 then
			st.room = first
			h.render()
			ask(1)
		else
			-- It is not at its top, so it holds its place itself.
			st.first, st.joined, st.waits = first, true, false
			grow(st, st.grew or "over")
			h.render()
		end
	end)
end

-- A key can take the box back to its top before Tern reports the step.
-- Drop the snap point before scrolling, or the next key can hit it again.
local function release(st: St): boolean
	if st.land ~= false then return false end
	st.land = nil
	return true
end
function V.release_step(ui: any, pane: number): boolean
	local st = if ui.history ~= nil then ui.history.cards[pane] else nil
	if st == nil then return false end
	local had = st.goal ~= nil
	give_up(st) -- (Your key scrolls from here on.)
	return release(st) or had
end

-- The box scrolled on the way to its place: the rest of the way, or it is there.
-- In a box of another width the place is at the same share of the text.
-- One report cannot tell the height of a line from a drag of yours. So it only
-- corrects the way when the height is known; else the next return is exact.
local function arrive(all: Store, st: St, goal: Goal)
	local spot, sent, from = goal.spot, goal.sent :: number, goal.from or 0
	local top, height, high = st.top :: number, st.content :: number, st.high :: number
	local at_end = height - top <= high + 1
	goal.sent = nil
	if spot.turn ~= nil then st.goal = nil; return end -- (A snap is exact.)
	local told = if sent > 0 and from == 0 and not at_end then top / sent else nil
	if told ~= nil and (told < 8 or told > 80) then told = nil end
	local function fits(value: number?): boolean
		return value ~= nil and math.abs(top - math.clamp(from + sent * value, 0, math.max(0, height - high))) <= value / 2
	end
	local line = if fits(all.line) then all.line elseif fits(all.near) then all.near elseif all.line == nil and all.near == nil and fits(LINE) then LINE else nil
	if line == nil then
		-- (A scroll of yours, or another font: the next return tries that.)
		st.goal = nil
		if told ~= nil then all.near, all.doubt = told, all.line ~= nil end
		return
	end
	if line == all.near and line ~= all.line then all.line = nil end
	all.doubt = nil
	-- (Over few lines a rounded px is too much of one.)
	if told ~= nil and all.near ~= nil and sent >= 100 then all.line = told end
	if told ~= nil and sent >= 20 then all.near = told end
	local same = spot.wide == nil or st.wide == nil or math.abs(st.wide - spot.wide) <= 2
	local target = if same then spot.top or 0 else (spot.top or 0) * height / math.max(1, spot.content or height)
	local lines = math.round((target - top) / line)
	if math.abs(target - top) > line / 2 and goal.tries < 4 and not (at_end and lines > 0) then
		goal.lines, goal.from, goal.tries, goal.till = lines, top, goal.tries + (if math.abs(sent) >= MOST then 0 else 1), ms() + REPORT_MS
		return
	end
	st.goal = nil
end

-- The connections `conns` show the open card. One that came after its text was drawn
-- gets a line down, which brings the older turns in over the place it shows (`join` in
-- `V.decorate`). On a client that has them, the gate takes the line and nothing moves.
-- `looked`: they are all there are.
function V.greet(ui: any, conns: { number }, frame: (ops: { any }) -> (), looked: boolean?): boolean
	local all = store(ui)
	if looked then
		local now: { [number]: boolean } = {}
		for _, conn in conns do now[conn] = true end
		all.conns = now
	end
	local st = if all.shown ~= nil and not all.out then all.cards[all.shown] else nil
	if st == nil or not st.settled or st.room ~= nil or st.path == nil or st.box == nil then return false end
	-- (A step's own scroll goes first. No client may tell of that one: they left.)
	if st.land or (st.land == false and st.placed ~= nil and ms() - st.placed < REPORT_MS) then return false end
	local new = false
	for _, conn in conns do
		if conn == st.client or st.views[conn] ~= nil then continue end
		st.greeted[conn], new = true, true
	end
	if new then
		st.placed = ms()
		frame({ { "scroll", st.path .. "." .. st.box .. ".inner.gate", "line-down" } })
	end
	return new
end

-- The Mac and the phone show one text, each at its own width and place, and a scroll
-- that Simul asks for moves both. So the reports of each count from its own: `St` takes
-- what `client` told before. False: this one is no scroll of yours, but where the text
-- put another client, or on the way to a place. (A drag of yours just after Simul's own
-- scroll looks the same. It is no place then, but your next one is.)
local function turn_to(st: St, client: number, value: any, conns: { [number]: boolean }?): boolean
	local top, height, high, wide = value.top, value.content.h, value.view.h, value.view.w
	local view = st.views[client]
	-- (One that no look has listed was not there for that scroll.)
	if st.goal ~= nil or (view == nil and st.placed ~= nil and ms() - st.placed < PLACED_MS and (conns == nil or conns[client] or st.greeted[client])) then
		local left = height - top
		st.views[client] = view or {
			rest = if st.began then nil else left, at_end = if st.at ~= nil then left else nil,
			-- (One line down, it can tell of the text from before the older turns joined.)
			content = if top > 2 * LINE then height else nil,
			wide = wide, high = high, top = top, from_end = left, reported = st.first,
		}
		return false
	end
	if view == nil then
		-- You scrolled there first. It rests about where the other one does, by the width.
		local rest, was = st.rest, st.wide
		view = { rest = if rest ~= nil and was ~= nil and st.first < math.ceil(st.from) then rest * was / math.max(1, wide) else nil }
		st.at = nil
	end
	st.views[st.client :: number] = {
		rest = st.rest, at_end = st.at_end, content = st.content, wide = st.wide, high = st.high,
		top = st.top, from_end = st.from_end, reported = st.reported, grew = st.grew,
	}
	local now, back = view :: View, st.back
	st.rest, st.at_end, st.content, st.wide, st.high = now.rest, now.at_end, now.content, now.wide, now.high
	st.top, st.from_end, st.reported, st.grew = now.top, now.from_end, now.reported, now.grew
	if back ~= nil then
		back.heights[st.client :: number] = back.height
		back.height = back.heights[client]
	end
	st.client, st.measured = client, nil
	if st.strip ~= nil then st.strip.height = nil end
	return true
end

-- The text of box `id` came to rest on connection `client`. Whether it is this view's,
-- and whether to draw again.
function V.scrolled(ui: any, agent: C.Agent, value: any, id: string, client: number?): (boolean, boolean)
	local st = store(ui).cards[agent.pane]
	-- (The report of a card you left can come after the next one opened.)
	local own = if st ~= nil and st.box ~= nil and st.path ~= nil then st.path .. "." .. st.box .. ".inner" else nil
	if st == nil or own == nil or string.sub(id, -#own) ~= own then return false, false end
	local top, height, high, wide = value.top, value.content.h, value.view.h, value.view.w
	if client ~= nil and st.client ~= nil and client ~= st.client and not turn_to(st, client, value, store(ui).conns) then return true, false end
	-- You scrolled before the card could go back to its place.
	local goal = st.goal
	if goal ~= nil and goal.sent == nil then st.goal, goal = nil, nil end
	if goal ~= nil and goal.spot.wide == wide and goal.spot.content == height then st.rest = goal.spot.rest end
	local landed = release(st)
	if goal == nil and not landed and st.room == nil then st.scrolled = ms() end
	local topped = st.topped
	if topped ~= nil then
		topped[client or 0], topped[0] = nil, nil
		if next(topped) == nil then
			st.topped = nil
			landed = true -- (The next draw has the older turns give way again.)
		end
	end
	local reflow = high ~= st.high or wide ~= st.wide
	if reflow then
		st.measured = nil
		if st.strip ~= nil then st.strip.height = nil end
	end
	st.wide = wide
	if st.room ~= nil and top <= 0 then return true, false end
	st.client = client or st.client
	if st.room ~= nil then
		if st.top == nil and st.upto == nil then
			local to_end = height - math.min(top, LINE)
			if st.began then st.at_end = to_end else st.rest = to_end end
			st.measured, st.high = true, high
		end
		-- (It went one line down: about how high one is.)
		local all = store(ui)
		if all.near == nil and top >= 12 and top <= 30 then all.near = top end
		st.first, st.joined, st.room, st.waits, st.top, st.content = st.room, true, nil, false, top, nil
		return true, true
	end
	-- With no turn over it, the newest one is the whole text.
	if not st.began and st.first >= math.ceil(st.from) then
		if st.rest == nil then st.rest = height end
		st.measured = true
	end
	-- What grew since is the newest turn, but for a fold of an old one and turns that joined.
	if st.content == nil and st.runs and not st.began then
		-- Nothing told how much a turn that runs grew before this scroll: about its
		-- share of the text.
		local all = 0
		for _, one in st.sizes do all += one end
		if all > 0 then st.rest = math.max(st.rest or 0, (st.sizes[total_of(st)] or 0) / all * height) end
	elseif st.content ~= nil then
		local more = height - st.content
		-- A live reply grows below the step, just like a forward join.
		if st.grew ~= "over" and st.at_end ~= nil then st.at_end += more end
		if st.grew == nil and st.rest ~= nil then st.rest += more end
	end
	local resized = height ~= st.content or reflow or st.grew ~= nil
	-- A prepend or trim moves the offset and the end by the same amount.
	-- On opening, the spacer measured the distance from rest to the end.
	-- Tern rounds the two measurements separately.
	local before = if st.content == nil and st.top ~= nil and not st.began and st.back == nil then st.rest
		elseif st.grew == "over" and st.reported ~= st.first and height ~= st.content then st.from_end else nil
	st.older = if not resized then st.top ~= nil and top < st.top
		else not reflow and before ~= nil and height - top > before + 1
	st.top, st.high, st.from_end, st.content, st.grew, st.reported = top, high, height - top, height, nil, st.first
	st.counted, st.stays = layout_of(st), nil
	-- The bottom of a partial page is not the end. Do not follow the
	-- newest turn when the final page joins below the reader.
	st.off = st.upto ~= nil or height - top > high + 1
	local at, away, strip = st.at, st.away, st.strip
	if at ~= nil and not st.listed then
		if st.at_end == nil and strip ~= nil and outside_strip(st, strip, top, height, high) then
			st.at = nil
		else
			-- A jump to the first turn has no placement scroll: the first
			-- report there is already a movement away from the top.
			if st.at_end == nil then
				st.at_end = if st.first == 1 and st.from == 1 then height else st.from_end
				if st.began then st.measured = true end
			end
			if math.abs((st.from_end :: number) - (st.at_end :: number)) > 24 then st.at = nil end
		end
	end
	if st.at == nil and st.off then st.touched = true end
	-- Expose newly joined turns when the reader scrolls into the next
	-- page, not when a tap merely brought them into the buffer.
	if strip ~= nil and st.at == nil and (resized or strip.first ~= st.first or strip.last ~= math.floor(st.upto or total_of(st))) then
		st.strip = nil
	end
	-- As the styles show the pill.
	st.away = if st.at ~= nil then away_at(st, st.at) else st.upto ~= nil or (st.from_end :: number) > (if st.pin then high else st.rest or high) + (if st.runs then 40 else 90)
	-- Leave four screens after trimming. Keep the boundary until the next
	-- join so a short drag cannot reload a page we would trim again.
	local back = st.back
	if back ~= nil and back.height ~= nil and st.first < back.first and top >= TRIM_AT and height - top + 4 * high < back.height and not st.waits and st.cut == nil then
		st.first, st.more = back.first, nil
		grow(st, "over")
		return true, true
	end
	local seeking = st.goal ~= nil
	if goal ~= nil then
		goal.asks = nil
		arrive(store(ui), st, goal)
		-- What it held back comes over the place now.
		if st.goal == nil and (goal.spot.pending ~= nil or st.hid) then grow(st, "over") end
	end
	note_spot(store(ui), agent.pane, st)
	-- Near an end of what is drawn, more turns come before you are there.
	st.more = near_start(st) or near_end(st) or nil
	local mark = st.marked
	return true, seeking or landed or st.away ~= away or st.at ~= at or (st.more == true and not st.waits)
		or (mark ~= nil and (resized or top + 0.5 < mark.top or top + 0.5 >= mark.bottom))
end

-- Steps -----------------------------------------------------------------------------------------------------

-- The turn in view for a key, which does not say one: known after a step and at
-- rest, else by the length of the texts. And whether you are at its start. (One
-- that runs rests at its end: its start is over the box once it is higher.)
function current(st: St): (number, boolean)
	local total = total_of(st)
	if st.at ~= nil then return st.at, true end
	if not st.away or st.from_end == nil or st.content == nil then
		return total, not st.runs or st.rest == nil or st.high == nil or st.rest <= st.high + LINE
	end
	local last = math.min(#st.old, math.floor(st.upto or #st.old))
	local newest = if st.upto ~= nil then 0 else st.rest or 0
	local opener = if st.upto == nil and (st.joined or st.from < total) then st.opener or 0 else 0
	local left = st.from_end - newest
	if st.upto == nil and st.rest ~= nil and left <= 20 then return total, left > -64 end
	local scale = turn_scale(st, st.first, last, st.content - newest, opener)
	left -= opener * scale
	-- In the newest turn's own part over its place of rest, up is the turn before.
	if opener > 0 and left <= 20 then return total, true end
	for g = last, st.first, -1 do
		left -= (st.sizes[g] or 0) * scale
		if left <= 20 then return g, left > -64 end
	end
	return math.max(1, math.min(st.first, total)), true
end

local function unlist(st: St)
	if st.listed then st.at = nil end
	st.list, st.listed, st.around = false, nil, nil
end

-- A question's own field lies in the text, so a step to another place takes it
-- off the screen: you leave it, and your words stay in it.
local function leave_question(h: Hands)
	local agent = h.agent
	if agent ~= nil and h.ui.editing == agent.pane and Model.answer_field(h.ui, agent) then h.perform("leave-editor", "") end
end

local function next_turn(st: St, g: number, start: boolean, up: boolean): number
	if up then return if start then math.ceil(g) - 1 else math.floor(g) end
	return if g >= total_of(st) then g + 0.5 else math.floor(g) + 1
end

-- Goes to your turn `g` (a half more: to what agents sent after it), or moves the
-- cut to it.
local function go(st: St, h: Hands, g: number, strip: Strip?)
	local total = total_of(st)
	g = math.clamp(g, 1, if #st.side > 0 then total + 0.5 else total)
	if st.cut ~= nil then
		local group = group_at(st, math.floor(g))
		local cut = place_of(if group ~= nil then group.turn.n else st.n, 1)
		unlist(st)
		if cut == st.cut and strip == nil then return end
		local dir = if cut > st.cut then 1 else -1
		cut_at(st, cut)
		st.moved = true
		begin(st, math.floor(g), dir, strip)
		load(st, h, st.first, math.floor(st.upto or total))
		return
	end
	local here, start = current(st)
	if strip == nil and g == total and not st.away and st.at == nil and start then unlist(st); return end -- it rests there
	leave_question(h)
	st.scrolled = ms()
	-- A line of the list opens what it goes to.
	if g < total and g % 1 ~= 0 then st.open[math.floor(g) .. "-s"] = true end
	begin(st, g, if g > here then 1 else -1, strip)
	load(st, h, st.first, math.floor(st.upto or total))
end

-- The conversation is read again, also when its newest turn is still the same
-- one: what others sent into that turn since, and where omp is after a rewind.
function V.again(ui: any, pane: number)
	local st = store(ui).cards[pane]
	if st ~= nil and st.src ~= nil then st.src.stamp = nil end
end
-- A rewind (lib/rewind_card.luau): it opens at the item whose button was pressed,
-- else (its key) at the turn in view, whose message may be above that.
function V.opening(ui: any, pane: number)
	V.again(ui, pane)
	local st = store(ui).cards[pane]
	if st ~= nil then give_up(st) end
	if st == nil or st.want ~= nil then return end
	local g, start = current(st)
	if g > total_of(st) then
		open_at(st, place_of(st.side[math.clamp(st.folded, 0, #st.side - 1) + 1].n, 1)) -- of what came since, the first in full
	else
		local group = group_at(st, math.floor(g))
		open_at(st, place_of(if group ~= nil then group.turn.n else st.n, 1))
		st.far = not start or (st.away and st.at == nil)
	end
end
-- Whether the card still shows what a rewind took out: no other one opens on it.
function V.late(ui: any, pane: number): boolean
	local st = store(ui).cards[pane]
	return st ~= nil and st.held ~= nil
end
-- Whether the card shows the cut where it is now. A key can come before the draw
-- of the one before it, and a rewind goes only to what you see.
function V.shown(ui: any, pane: number): boolean
	local st = store(ui).cards[pane]
	return st ~= nil and st.cut ~= nil and st.cut == st.aimed
end
-- It was made: the text goes back to rest when it closes.
function V.went(ui: any, pane: number)
	V.again(ui, pane)
	local st = store(ui).cards[pane]
	if st == nil then return end
	if st.cut ~= nil then st.went = true elseif st.began or st.away then begin(st, nil, -1) end
end
-- Its Undo was made: the turns are back.
function V.undone(ui: any, pane: number)
	V.again(ui, pane)
	local all = store(ui)
	all.spots[pane] = nil
	local st = all.cards[pane]
	if st ~= nil then start_of(all, pane, st.session, st.box) end
end
-- The keys of a rewind: from turn to turn. Up is first the start of the turn the cut is in.
function V.move(ui: any, pane: number, step: number, h: Hands?)
	local st = store(ui).cards[pane]
	if st == nil or st.cut == nil or h == nil then return end
	local g = number_of(st, (split(st.cut)))
	local group = group_at(st, g)
	local start = place_of(if group ~= nil then group.turn.n else st.n, 1)
	local to = if step > 0 then g + 1 elseif st.cut == start then g - 1 else g
	if to >= 1 and to <= total_of(st) then go(st, h, to) end
end

-- You sent something: the newest turn is what matters now.
function V.sent(ui: any, pane: number)
	local all = store(ui)
	local st = all.cards[pane]
	all.spots[pane] = nil
	if st == nil then return end
	st.goal = nil
	if st.cut == nil and st.held == nil and (st.began or st.away) then begin(st, nil, 1) end
end
-- Simul sent this text (send `id`) to the agent: when it comes back as your message,
-- it is not one from the pane.
function V.expect(ui: any, agent: C.Agent, id: string, text: string?)
	local session = session_of(agent)
	if session == nil or text == nil or string.find(text, "%S") == nil then return end
	local sends = live_sends(store(ui))
	-- (As long as the card has it.)
	table.insert(sends, { id = id, session = session, text = Progress.clip(trim(text), C.LIMIT.prompt) })
	if #sends > SENDS then table.remove(sends, 1) end
end
-- What became of it. One that arrived is still to show in the card, for a moment;
-- one that may have can do so later.
function V.acked(ui: any, id: string, status: string)
	local sends = store(ui).sends
	for i, send in sends do
		if send.id ~= id then continue end
		local wait = if status == "sent" or status == "done" then SENT_S elseif status == "unconfirmed" then V.KEEP_S else nil
		if wait ~= nil then
			send.till = math.min(send.till or math.huge, os.time() + wait)
		elseif status == "not_sent" or status == "not_delivered" or status == "refused" or status == "failed" then
			table.remove(sends, i)
		end
		return
	end
end

-- An agent that asks something ends your place in its card: you answer that, and
-- the transcript does not tell of every answer (an approval, an extension's pick).
function V.asked(ui: any, agents: { any })
	local all: Store? = ui.history
	if all == nil then return end
	for _, agent in agents do
		if agent.state ~= "waiting_input" then continue end
		all.spots[agent.pane] = nil
		-- Its box too, unless the card is on the screen: that draws the question.
		local st = all.cards[agent.pane]
		if st ~= nil and (all.shown ~= agent.pane or all.out) then st.read = 0 end
	end
end

-- Esc closes the list, then goes back to your newest turn.
function V.escape(ui: any, pane: number): boolean
	local st = store(ui).cards[pane]
	if st == nil or st.cut ~= nil then return false end
	if st.list then unlist(st); return true end
	if not st.away and not st.began then return false end
	begin(st, nil, if (current(st)) > total_of(st) then -1 else 1)
	return true
end

-- Acts ------------------------------------------------------------------------------------------------------

local function source_box(id: string?): string?
	return string.match(id or "", "^.*%.([^.]+)%.inner%.")
end

-- Each window knows which pill is in view. Take its first target literally.
-- Until it shows the new box, count further taps from the last step instead.
local function arrow(st: St, h: Hands, agent: C.Agent, rest: string, client: number?, id: string?)
	local source, dir, text = string.match(rest, "^([^:]*):(%a+):(%d+)$")
	local box = if source == "" then source_box(id) else source
	local first = tonumber(text)
	if box == nil or (dir ~= "up" and dir ~= "down") or first == nil then return end
	local prev, up, g = st.arrow, dir == "up", first
	if st.session ~= session_of(agent) then return end
	if box ~= st.box then
		if prev == nil or prev.box ~= box or prev.client ~= client or prev.gen ~= st.gen then return end
		-- A placement report keeps `at`; a drag away releases it. A flick
		-- to the very top can overtake even the first placement report.
		if st.top ~= nil and (st.at == nil or (st.first < st.from and st.top <= 24)) then
			st.arrow = nil
			return
		end
		if prev.up == up and prev.first ~= first then return end
		-- Reversing undoes one step, then starts a run in the other direction.
		g = next_turn(st, st.from, true, up)
		if g < 1 or g > total_of(st) + (if #st.side > 0 then 0.5 else 0) then return end
	end
	st.arrow = nil
	go(st, h, g)
	if client ~= nil and st.session ~= nil and st.cut == nil then
		st.arrow = { box = box, client = client, gen = st.gen, up = up, first = first }
	end
end

-- `hist-<what>=<pane>[:<rest>]`.
function V.act(act: string, value: string?, n: number?, h: Hands, client: number?, id: string?)
	local agent = h.agent
	if agent == nil then return end
	-- Nothing acts behind a sheet or a page; the rewind is this card's own.
	local sheet: any = h.ui.sheet
	if not C.card_on_screen(h.ui, agent.pane) and not ((require("./rewind_card") :: any).is(sheet) and sheet.pane == agent.pane) then return end
	-- (A key names no card: it is for the open one.)
	local pane, rest = string.match(value or tostring(agent.pane), "^(%d+):?(.*)$")
	if pane == nil or rest == nil or tonumber(pane) ~= agent.pane then return end
	local st = store(h.ui).cards[agent.pane]
	if st ~= nil then
		give_up(st)
		if act ~= "hist-arrow" then st.arrow = nil end
	end
	-- The mark stays where it is while its rewind is on its way.
	if st ~= nil and st.cut ~= nil and sheet ~= nil and sheet.going ~= nil and (act == "hist-rewind" or act == "hist-cut" or act == "hist-to" or act == "hist-prompt" or act == "hist-arrow") then return end
	-- (After one, what it took out is there to read only.)
	if st ~= nil and st.held ~= nil and act ~= "hist-step" and act ~= "hist-new" then return end
	if act == "hist-rewind" then
		local at = read_place(rest)
		if st ~= nil then
			if at == nil then at = place_of(st.n, 1) end
			if st.cut ~= nil then cut_at(st, at); return end
			open_at(st, at)
		end
		h.perform("rwp-open", pane)
		return
	end
	if st == nil or st.box == nil then return end
	if act == "hist-fold" or act == "hist-side" then
		local id = if act == "hist-side" then rest .. "-s" else rest
		local on = not st.open[id]
		st.open[id] = if on then true else nil
		local g = tonumber(rest) or number_of(st, tonumber(string.match(rest, "^%d+")) or st.n)
		if on and act == "hist-side" then load(st, h, g, g) end
		-- What did not read is read again when you open it again.
		for unit, read in st.reads do
			if read.failed then st.reads[unit] = nil end
		end
		-- What you open stays under the pointer. (What came since your newest turn is below its start.)
		-- Keep the step's boundary. The next report can already be a drag
		-- away from it, not a fresh measurement of where the step landed.
		st.free, st.touched, st.back, st.strip = true, true, nil, nil
		if g == total_of(st) then
			if st.asks then grow(st, if st.began then "under" else "over") else st.grew = nil end
		else
			grow(st, if g >= st.from then "under" else "over")
		end
	elseif act == "hist-arrow" then
		arrow(st, h, agent, rest, client, id)
	elseif act == "hist-to" or act == "hist-prompt" then
		local g = tonumber(rest) or 1
		-- A list pick or a fresh tap can put the same turn back at the top
		-- before the drag reports. Only discard a repeat from the old box.
		if act == "hist-prompt" and st.at == g and st.strip ~= nil then
			local source = source_box(id)
			if source ~= nil and source ~= st.box then return end
		end
		local strip = if act == "hist-prompt" then keep_strip(st) else nil
		-- A tap from the previous box can arrive after a step.
		if strip ~= nil and (g < strip.first or g > strip.last) then return end
		go(st, h, g, strip)
	elseif act == "hist-step" then
		if total_of(st) == 1 and #st.side == 0 then return end
		local g, start = current(st)
		go(st, h, next_turn(st, g, start, (n or 1) < 0))
	elseif act == "hist-since" then
		go(st, h, total_of(st) + 0.5)
	elseif act == "hist-new" then
		leave_question(h)
		begin(st, nil, 1)
	elseif act == "hist-list" then
		-- The press on the number that has the list open closed it already.
		if st.closed ~= nil and ms() - st.closed < 500 then st.closed = nil; return end
		if st.list then unlist(st); return end
		st.list, st.opened = true, true
		-- The pill of the turn that was pressed stands while the list is open.
		if st.cut == nil and st.at == nil then st.at, st.listed = tonumber(rest), true end
	elseif act == "hist-list-close" then
		if st.list then st.closed = ms() end
		unlist(st)
	elseif act == "hist-around" then
		st.around, st.opened = tonumber(rest), nil
	elseif act == "hist-cut" then
		if st.cut ~= nil then cut_at(st, read_place(rest) or st.cut) end
	end
end

-- The roster's side -------------------------------------------------------------------------------------------

-- The functions of a roster that this view calls (roster.luau, after `perform`).
type Wired = {
	perform: (roster: any, act: string, value: string?, n: number?, key: any?) -> (),
	agent: (roster: any) -> C.Agent?, -- the open card's
	frame: (roster: any, reveals: { string }?, focus: string?, align: string?) -> (),
	place: (roster: any) -> (),
	fixture: ((pane: number) -> any)?, -- a fixture run's conversations
}
local wired: Wired? = nil
function V.wire(given: Wired) wired = given end

local function draw_again(roster: any) pcall(function() roster.cx:render() end) end

local ready: (roster: any) -> ()
local function reader(roster: any): History.Hands
	local have_it = roster.history_reader
	if have_it == nil then
		have_it = {
			api = tern, bin = require("./model_pick").omp_bin, now = os.time,
			changed = function()
				-- (`tick` reads after it, and its caller draws.)
				if roster.history_ticks then return end
				local agent = if wired ~= nil then wired.agent(roster) else nil
				local st = if agent ~= nil and agent.remote ~= nil then store(roster.ui).cards[agent.pane] else nil
				-- What came late grows a text that is on the screen already.
				local late = st ~= nil and st.content ~= nil and not have(st, drawn_of(st, st.first, if st.upto ~= nil then math.floor(st.upto) else total_of(st)))
				ready(roster)
				if late then grow(st :: St, if (st :: St).upto ~= nil then "under" else "over") end
				draw_again(roster)
			end,
			wake = function() require("./jump").wake_window(roster) end,
		}
		roster.history_reader = have_it
	end
	return have_it
end

function V.hands(roster: any): Hands
	local w = wired :: Wired
	return {
		ui = roster.ui, agent = w.agent(roster),
		frame = function(ops: { any }) roster.cx:frame(ops) end,
		reveal = function(path: string, align: string) w.frame(roster, { path }, nil, align) end,
		place = function() w.place(roster) end,
		render = function() draw_again(roster) end,
		perform = function(act: string, value: string) w.perform(roster, act, value) end,
		reader = reader(roster),
	}
end

-- The pages that the open card's next draw needs: what it draws now, your newest
-- turn, what came since with a compaction in it, and the last one.
function ready(roster: any)
	local w = wired
	local src: History.Source? = roster.history
	local index = if src ~= nil then src.index else nil
	local agent = if w ~= nil then w.agent(roster) else nil
	if index == nil or agent == nil or #index.turns == 0 then return end
	local last = #index.turns
	local want: { [number]: boolean } = { [last] = true }
	local groups = V.groups(index, last)
	local own = groups[#groups]
	want[own.turn.n] = true
	for _, turn in own.after do
		if (turn.compactions or 0) > 0 then want[turn.n] = true end
	end
	-- The place it goes back to, so that its first draw is there.
	local spot = store(roster.ui).spots[agent.pane]
	local from = if spot ~= nil and spot.session == session_of(agent) then spot.turn or spot.first else nil
	-- (Of a place that is over, no page: there can be many turns since.)
	if spot ~= nil and from ~= nil and from ~= "" and same_own(spot :: any, own.turn) then
		local on = false
		for _, group in groups do
			on = on or group.turn.id == from
			if not on then continue end
			want[group.turn.n] = true
			for _, turn in group.after do
				if (turn.compactions or 0) > 0 then want[turn.n] = true end
			end
			if group.turn.id == spot.last or spot.turn ~= nil then break end
		end
	end
	local st = store(roster.ui).cards[agent.pane]
	if st ~= nil and st.index ~= nil and st.box ~= nil then
		for _, turn in drawn_of(st, st.first, if st.upto ~= nil then math.floor(st.upto) else total_of(st)) do want[turn.n] = true end
	end
	for n in want do History.turn(src :: any, n) end
	History.fetch(src :: any, reader(roster))
end

-- After each act and each new list, before the draw (lib/drawer.luau `after`):
-- the open card's conversation is the one that is read.
function V.tick(roster: any)
	local w = wired
	if w == nil or roster.excess then return end
	if roster.list ~= nil then V.asked(roster.ui, roster.list.agents) end
	local agent = w.agent(roster)
	if w.fixture ~= nil then
		local source = if agent ~= nil and V.can(agent) then w.fixture(agent.pane) else nil
		if source ~= nil then source.session = session_of(agent :: C.Agent) or source.session end
		roster.history = source
		return
	end
	local src = roster.history
	if src == nil then
		src = History.new()
		roster.history = src
	end
	roster.history_ticks = true
	local session = if agent ~= nil and V.can(agent) then session_of(agent) else nil
	local feed = if session ~= nil and agent ~= nil then Transcript.feed(agent.pane, os.time()) else nil
	local who = if agent ~= nil and session ~= nil then {
		omp_session = session, session_file = agent.session_file or (agent :: any).omp_session_file,
		tree = if feed ~= nil and feed.session_id == session then feed.tree else nil,
		turn_started = agent.turn_started, state = agent.state, compaction = agent.compaction, remote = agent.remote, pane = agent.pane,
	} else nil
	local ok, err = pcall(History.follow, src, who, reader(roster))
	roster.history_ticks = nil
	if not ok then tern.log.warn("simul: the conversation did not follow", tostring(err)) end
	ready(roster)
end

-- The places for the block's save, by pane, and back from it: a load of the
-- plugin takes every box. `agents`: those there are; the other places go.
function V.dump(ui: any, agents: { any }?): any
	local all = store(ui)
	local there: { [number]: boolean } = {}
	for _, agent in agents or {} do there[agent.pane] = true end
	local out: { [string]: Spot }, gone = {}, 0
	local open = if all.out then nil else all.shown
	for pane, spot in all.spots do
		if pane ~= open and not fresh(spot.read) then
			all.spots[pane] = nil
		elseif agents ~= nil and not there[pane] then
			gone += 1
		else
			local copy = table.clone(spot)
			-- (The open card is not one you left: its time starts at the load.)
			if pane == open then copy.read = nil end
			out[tostring(pane)] = copy
		end
	end
	local sends = {}
	for _, send in live_sends(all) do table.insert(sends, table.clone(send)) end
	-- (An agent of another host can be back soon, so a few stay.)
	if gone > 40 then
		for pane in all.spots do
			if not there[pane] then all.spots[pane] = nil end
		end
	end
	return if next(out) ~= nil or #sends > 0 then { line = all.line, near = all.near, spots = out, sends = if #sends > 0 then sends else nil } else nil
end
local function number_in(value: any, low: number, high: number): number?
	return if type(value) == "number" and value >= low and value <= high then value else nil
end
-- A saved place, or nil when a part of it does not read.
local function read_spot(raw: any): Spot?
	if type(raw) ~= "table" or type(raw.session) ~= "string" then return nil end
	local function all_are(value: any, names: { string }, kind: string): boolean
		for _, name in names do
			if value[name] ~= nil and type(value[name]) ~= kind then return false end
		end
		return true
	end
	if not all_are(raw, { "msg", "id", "answer", "said", "more", "turn", "part", "first", "last", "side", "from" }, "string")
		or not all_are(raw, { "runs", "padded", "half", "over", "alone", "headed", "prompted" }, "boolean")
		or not all_are(raw, { "open", "pending", "live" }, "table") then return nil end
	for _, list in { raw.open or {}, raw.pending or {} } do
		for _, id in list do
			if type(id) ~= "string" then return nil end
		end
	end
	if raw.live ~= nil and not (all_are(raw.live, { "msg", "id" }, "string") and all_are(raw.live, { "at" }, "number")) then return nil end
	for _, name in { "at", "answered", "omitted", "top", "content", "wide", "rest", "read" } do
		if raw[name] ~= nil and number_in(raw[name], 0, 1e12) == nil then return nil end
	end
	if raw.turn == nil and (raw.first == nil or raw.top == nil) then return nil end
	return table.clone(raw)
end
function V.restore(ui: any, raw: any)
	if type(raw) ~= "table" or type(raw.spots) ~= "table" then return end
	local all = store(ui)
	all.line, all.near, all.loaded = number_in(raw.line, 8, 80), number_in(raw.near, 8, 80), true
	for key, value in raw.spots do
		local pane, spot = tonumber(key), read_spot(value)
		if pane ~= nil and pane > 0 and pane % 1 == 0 and spot ~= nil then
			-- (The open card's has no time.)
			spot.read = spot.read or os.time()
			if fresh(spot.read) then all.spots[pane] = spot end
		end
	end
	for _, send in if type(raw.sends) == "table" then raw.sends else {} do
		if type(send) == "table" and type(send.id) == "string" and type(send.session) == "string" and type(send.text) == "string"
			and (send.till == nil or type(send.till) == "number") and #all.sends < SENDS then
			table.insert(all.sends, table.clone(send))
		end
	end
end

-- A scroll report. True: it is of this view's text.
function V.event(roster: any, ev: any): boolean
	if wired == nil or ev.ev ~= "scroll" or type(ev.value) ~= "table" or type(ev.id) ~= "string" then return false end
	local agent = (wired :: Wired).agent(roster)
	if agent == nil then return false end
	local ours, again = V.scrolled(roster.ui, agent, ev.value, ev.id, ev.client)
	if again then draw_again(roster) end
	return ours
end

return V
