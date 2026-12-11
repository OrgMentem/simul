--!strict
-- The prompt omp gives back to its composer when it rewinds (window side).
-- omp's Edit & resend (the pen on a user message) and its rewind page (Esc
-- Esc) go back to before that message and put the message in omp's
-- composer (a plugin's `action` event `edit-turn` on that pen does the same
-- as a click). omp 19.4 went on in a new session file (probed 2026-12-05,
-- Tern 0.9.43, omp 19.4.4). omp 19.5 stays in the same session file and
-- moves its active branch: the next message hangs on an earlier entry, and
-- the old branch stays (probed 2026-12-11, Tern 0.9.52, omp 19.5.0). The
-- card's reply field shows that text too (lib/reply.luau
-- `Reply.sync_rewound`), so a rewind in the pane or from the card leaves the
-- prompt ready in both fields.
--
-- A rewind is told by a move of the session's active branch that went back
-- over a message of yours (omp 19.5: the feed's `tree`, omp/FEED.md, with
-- that message as `prompt`), by a change of the pane's omp session
-- (`omp_session`) to one the pane never had (omp 19.4), or by the card's own
-- Edit & resend (`Rewound.arm`), followed within ARM_S by that text in omp's
-- composer. A return to a session the pane had, or a move that went back
-- over no message (omp's Undo, which also puts back what was typed before
-- the rewind), is none. The text stays linked while omp's composer still
-- holds it, word for word: a send from the pane, an edit there or a cleared
-- field ends it, and the card's untouched copy goes with it. A send of that
-- prompt from the card takes it out of omp's composer (window.luau `ask`,
-- `through_composer`); any other send puts it back.
--
-- Undo (Rewound.undo): omp 19.5's `/simul-unrewind` of the entry the move
-- left (the feed's extension; omp's own Undo lives in a toast no plugin can
-- press), or omp 19.4's `/resume` of the session the rewind left.
--
-- One table per window half; a reload starts empty, so a rewind seen only
-- by the half before it is not mirrored.

local simul = require("./simul")

local Rewound = {}

-- How long after a session change, a branch move or the card's Edit &
-- resend, a text in omp's composer counts as the prompt the rewind gave
-- back. omp fills its composer within a second of the session change (the
-- probe: 1.5 s after the click it was there); while armed, the window reads
-- the composer at every poll. A branch move older than this when the window
-- first sees it is no rewind (a reload, a feed that came back).
Rewound.ARM_S = 10
-- The sessions a pane had that it remembers, so a return is no rewind.
local SEEN = 16

-- A move of the session's active branch, as the feed tells it (omp/FEED.md
-- `tree`, lib/feed.luau `Feed.tree`).
export type Tree = { from: string, to: string?, at: number, prompt: string?, undo: string? }

-- One move in the session it was made in, and its identity (`from`, `to` and
-- `at`): Undo names exactly that move (`/simul-unrewind`), never another
-- with the same words, nor a fork of the session that kept its entry ids.
type Move = { session: string, tree: Tree, key: string }

type Pane = {
	session: string?,
	-- The sessions this pane had, at most SEEN.
	seen: { [string]: boolean },
	seen_n: number,
	-- omp's composer text at the last read outside a rewind.
	last: string?,
	-- The newest branch move seen (Move.key).
	move: string?,
	-- Epoch s a rewind began, while its text has not shown in omp's composer.
	armed: number?,
	-- While armed by the card's own Edit & resend: the composer text before
	-- it, which is not the prompt, and omp's text of the message it chose:
	-- omp's composer counts once it changed to that message (omp puts it
	-- there only when it rewinds; it can refuse, or a hook can cancel). A
	-- rewind in the pane has neither: the host tells its session change or
	-- branch move seconds after omp put the prompt in its composer
	-- (2026-12-05 sandbox, real omp 19.4.4), so the composer read just before
	-- already holds the prompt.
	before: string?,
	expect: string?,
	-- While armed by a branch move made in the pane: the message omp put
	-- back in its composer, which the composer must show.
	want: string?,
	-- The prompt the rewind gave back, while omp's composer holds it, the
	-- session the pane was in when it showed and, for a rewind in the pane
	-- that omp 19.5's feed told, its move (Move.key): with the text, its
	-- identity (Rewound.key).
	text: string?,
	shown_in: string?,
	shown_move: string?,
	-- The session the pane had before the rewind: omp 19.4's `/resume` of it
	-- undoes the rewind (Rewound.undo).
	from: string?,
	-- omp 19.5's move that made the rewind: `/simul-unrewind` of it undoes
	-- the rewind (Rewound.undo).
	rewind: Move?,
	-- The card's own resend asked for this rewind (Rewound.arm with the
	-- message): no roster marks it as a rewind made in the pane.
	card: boolean?,
	-- The card's resend went after its rewind (Rewound.resent): `from` the
	-- session the rewind left, `to` the one it made once the host told it
	-- (omp 19.4), `rewind` its move once the feed told it (omp 19.5), `back`
	-- the message the rewind gave back and `text` what the resend sent in its
	-- place.
	resent: { from: string, to: string?, rewind: Move?, back: string?, text: string }?,
	-- A `!` or `$` command you typed in omp runs (the feed's `shell`): Tern
	-- lists the agent as idle, but omp refuses a rewind's Undo meanwhile.
	shell: boolean?,
}

local panes: { [number]: Pane } = {}

-- When this window half first looked (epoch s): a move made before it, which
-- a reload or a feed that came back can still show, is no rewind of its own.
local started: number? = nil

local function blank(text: string): boolean
	return string.find(text, "%S") == nil
end

local function pane_of(pane: number): Pane
	local found = panes[pane]
	if found ~= nil then
		return found
	end
	local made: Pane = { session = nil, seen = {}, seen_n = 0, last = nil, armed = nil, before = nil, expect = nil, text = nil }
	panes[pane] = made
	return made
end

local function saw(p: Pane, session: string)
	if p.seen[session] then
		return
	end
	if p.seen_n >= SEEN then
		p.seen, p.seen_n = {}, 0
	end
	p.seen[session], p.seen_n = true, p.seen_n + 1
end

local function disarm(p: Pane)
	p.armed, p.before, p.expect, p.want = nil, nil, nil, nil
end

-- The identity of the linked prompt's rewind (Rewound.key's `session`).
local function shown(p: Pane): string?
	if p.shown_move == nil then
		return p.shown_in
	end
	return (p.shown_in or "") .. "#" .. (p.shown_move :: string)
end

-- A branch move of omp 19.5 (Tree) in a pane the window already watched.
local function moved(p: Pane, move: Move, now: number)
	local back = move.tree.prompt
	local resent = p.resent
	if resent ~= nil and resent.rewind == nil and resent.to == nil then
		-- The card resend's own rewind, told after the resend went.
		if back ~= nil and resent.back ~= nil and Rewound.matches(back, resent.back :: string) then
			resent.rewind = move
			return
		end
	elseif resent ~= nil and resent.rewind ~= nil then
		-- Any later move leaves the resent message's branch.
		p.resent = nil
	end
	if back == nil then
		-- A move that gave nothing back (omp's Undo, /tree to an answer).
		if p.expect == nil then
			disarm(p)
			p.text = nil
		end
		return
	end
	if p.armed ~= nil and p.expect ~= nil then
		-- The card's own Edit & resend: this is its move.
		p.rewind = move
		return
	end
	if p.text ~= nil and p.card and p.rewind == nil and Rewound.matches(p.text :: string, back) then
		-- The card's rewind, whose prompt showed before the feed told it.
		p.rewind = move
		return
	end
	-- A rewind made in the pane.
	p.armed, p.before, p.expect, p.want, p.text = now, nil, nil, back, nil
	p.from, p.rewind, p.card = p.session, move, nil
end

-- One look at a pane: its omp session now (nil: unknown this poll), the
-- text of omp's composer when it was read this poll (nil: not read) and the
-- newest move of the session's active branch the feed tells (nil: none or
-- no feed), and whether a command you typed in omp runs (the feed's
-- `shell`). Returns the prompt the card's field should mirror, its identity
-- (Rewound.key: the session it showed in, and the move for a rewind in the
-- pane that omp 19.5's feed told) and whether the card's own resend asked
-- for it, or nil.
function Rewound.observe(pane: number, session: string?, composer: string?, now: number, tree: Tree?, shell: boolean?): (string?, string?, boolean?)
	started = started or now
	local first = panes[pane] == nil
	local p = pane_of(pane)
	p.shell = if shell then true else nil
	if session ~= nil and session ~= p.session then
		-- First sight (a new pane, a reload) tells no rewind; a return to a
		-- session the pane had is none either. The card's own Edit & resend
		-- may have armed it already, and its prompt may show already: the
		-- host tells the session change late, so a linked prompt omp's
		-- composer still holds (or that no read has shown gone) stays.
		if not first and p.session ~= nil and not p.seen[session] then
			local linked = p.text ~= nil and (composer == nil or composer == p.text)
			if p.armed == nil and not linked then
				p.armed, p.text, p.from, p.rewind, p.want = now, nil, p.session, nil, nil
			elseif linked and p.from ~= p.shown_in then
				-- The prompt showed in a session the pane reached by a rewind:
				-- this is a second rewind that gave back the same words. It is
				-- another prompt (its own key) from another session, made in
				-- the pane. (The card's own rewind, seen before the host tells
				-- the change, showed in the session it left: it stays.)
				p.from, p.shown_in, p.shown_move, p.card, p.rewind = p.session, session, nil, nil, nil
			end
		elseif p.armed == nil then
			p.text = nil
		end
		if p.session ~= nil then
			saw(p, p.session)
		end
		saw(p, session)
		local resent = p.resent
		if resent ~= nil and resent.to == nil and resent.rewind == nil and session ~= resent.from then
			resent.to = session
		end
		p.session = session
	end
	if tree ~= nil then
		local key = tree.from .. ">" .. (tree.to or "") .. "@" .. tostring(tree.at)
		if key ~= p.move then
			p.move = key
			if not first and p.session ~= nil and tree.at >= (started :: number) and now - tree.at <= Rewound.ARM_S then
				moved(p, { session = p.session :: string, tree = tree, key = key }, now)
			end
		end
	end
	if p.armed ~= nil then
		if composer ~= nil and not blank(composer) and composer ~= p.before
			and (p.expect == nil or Rewound.matches(composer, p.expect :: string))
			and (p.want == nil or Rewound.matches(composer, p.want :: string)) then
			-- An attachment's marker cannot travel: the card leaves that
			-- one to the pane (simul.attached).
			p.card = p.expect ~= nil
			p.shown_move = if p.want ~= nil and p.rewind ~= nil then (p.rewind :: Move).key else nil
			disarm(p)
			p.text = if simul.attached(composer) then nil else composer
			p.shown_in = p.session
			p.last = composer
		elseif now - p.armed > Rewound.ARM_S then
			disarm(p)
			p.text = nil
		end
		return p.text, if p.text ~= nil then shown(p) else nil, if p.text ~= nil then p.card else nil
	end
	if composer ~= nil then
		p.last = composer
		if p.text ~= nil and composer ~= p.text then
			p.text = nil
		end
	end
	return p.text, if p.text ~= nil then shown(p) else nil, if p.text ~= nil then p.card else nil
end

-- The card's Edit & resend went to omp for its message `expect` (omp's own
-- text of it): the prompt counts once omp's composer changed to it.
function Rewound.arm(pane: number, expect: string?, now: number)
	local p = pane_of(pane)
	p.armed, p.before, p.expect, p.want, p.text, p.from, p.rewind = now, p.last, expect, nil, nil, p.session, nil
end

-- An entry id or session id fit to type after a command.
local function id_ok(id: string?): boolean
	return id ~= nil and #id <= 256 and string.match(id, "^[%w_%-]+$") ~= nil
end

-- Why Undo waits while a command you typed in omp runs.
local SHELL = "omp runs a command of yours: undo when it ends"

-- omp 19.5's way back from `move` (lib/rewound.luau Move), typed into omp's
-- composer: `/simul-unrewind` (omp/FEED.md) checks the session and that omp
-- is still where the move put it (with `resend`, one message of yours after
-- it) before it navigates. Nil and why when it cannot.
local function unrewind(move: Move, resend: boolean): (string?, string?)
	local tree = move.tree
	if tree.undo == "none" then
		-- omp's navigation to a message of yours lands on its parent.
		return nil, "omp cannot return to that exact point: use its rewind page"
	elseif not id_ok(move.session) or not id_ok(tree.from) or (tree.to ~= nil and not id_ok(tree.to)) then
		return nil, "omp no longer holds that message"
	end
	return "/simul-unrewind " .. move.session .. " " .. tree.from .. " " .. (tree.to or "-") .. (if resend then " resend" else ""), nil
end

-- omp 19.4's way back: `/resume` brings the old session back whole, with an
-- empty composer (probed 2026-12-05). Never in the same session: that would
-- only open it again.
local function resume(from: string?, now_in: string?): string?
	return if id_ok(from) and from ~= now_in then "/resume " .. (from :: string) else nil
end

-- The omp command that undoes the rewind of a pane's linked prompt, while
-- omp's composer holds that prompt and omp made no move since, typed into
-- omp's composer; else nil and why. Nil also where it came from is not
-- known (an omp 19.5 whose feed has no branch moves: an omp started before
-- this Simul).
function Rewound.undo(pane: number): (string?, string?)
	local p = panes[pane]
	if p == nil or p.text == nil then
		return nil, "omp no longer holds that message"
	elseif p.shell then
		return nil, SHELL
	end
	local move = p.rewind
	if move ~= nil then
		if p.move ~= move.key or p.session ~= move.session then
			return nil, "omp has moved since that rewind: use its rewind page"
		end
		return unrewind(move, false)
	end
	local command = resume(p.from, p.session)
	return command, if command == nil then "omp no longer holds that message" else nil
end

-- The identity of a rewound prompt that a card's send stands for
-- (Draft.from_rewind, Dispatch.rewound): its digest and where omp rewound
-- to (`session`: the session, and the move for a rewind in the pane), so
-- the same words rewound again later are another prompt.
function Rewound.key(text: string, session: string?): string
	return require("./pastes").digest(text) .. "@" .. (session or "")
end

-- Whether a send that stands for the prompt `key` (Rewound.key) takes the
-- place of omp's composer text `typed`: that is the prompt, still linked.
-- Another rewind's prompt stays.
function Rewound.consumes(pane: number, typed: string, key: string?): boolean
	local p = panes[pane]
	local held = if p ~= nil then p.text else nil
	return key ~= nil and held ~= nil and p ~= nil and typed == held and Rewound.key(held, shown(p)) == key
end

-- Whether the card's own Edit & resend waits for omp: a send from any
-- roster then waits too (it would land in the conversation omp leaves).
function Rewound.rewinding(pane: number): boolean
	local p = panes[pane]
	return p ~= nil and p.armed ~= nil and p.expect ~= nil
end

-- Why such a send waits: the card keeps its text.
Rewound.WAIT = "omp is rewinding: send it again in a moment"

-- Whether a rewind waits for its prompt: the window reads the composer at
-- every poll meanwhile.
function Rewound.armed(pane: number): boolean
	local p = panes[pane]
	return p ~= nil and p.armed ~= nil
end

-- The prompt linked to omp's composer, or nil.
function Rewound.held(pane: number): string?
	local p = panes[pane]
	return if p ~= nil then p.text else nil
end

-- A send of the prompt from the card: the rewind ends.
function Rewound.forget(pane: number)
	local p = panes[pane]
	if p ~= nil then
		disarm(p)
		p.text = nil
	end
end

-- The card's resend went in the place of the message its rewind gave back:
-- Undo on its "edited" mark returns omp to where the rewind left.
function Rewound.resent(pane: number, text: string)
	local p = panes[pane]
	if p ~= nil and p.from ~= nil then
		p.resent = { from = p.from, to = if p.session ~= p.from then p.session else nil, rewind = p.rewind, back = p.text, text = text }
	end
end

-- The command Undo on a resend's mark types into omp's composer, while omp
-- is still where the resend went, and the text the resend sent (the window
-- checks omp's pane still ends with it); else nil and why.
function Rewound.resent_undo(pane: number): (string?, string?)
	local p = panes[pane]
	local resent = if p ~= nil then p.resent else nil
	if p == nil or resent == nil then
		return nil, "Simul no longer knows where that edit came from: undo it in omp"
	elseif p.shell then
		return nil, SHELL
	end
	local move = resent.rewind
	if move ~= nil then
		if p.session ~= move.session then
			return nil, "omp has moved on from that edit: undo it in omp"
		end
		local command, why = unrewind(move, true)
		if command == nil then
			return nil, why
		end
		return command, resent.text
	elseif resent.to == nil then
		return nil, "omp is still moving to the edit: try again in a moment"
	elseif p.session ~= resent.to then
		return nil, "omp has moved on from that edit: undo it in omp"
	end
	local command = resume(resent.from, resent.to)
	if command == nil then
		return nil, "Simul no longer knows where that edit came from: undo it in omp"
	end
	return command, resent.text
end

-- The identity of the rewind Undo on a resend's mark would undo, while it
-- can (Rewound.resent_undo): the card shows Undo with it and the action
-- carries it back, so Undo never reaches another rewind. Nil hides Undo: an
-- omp 19.5 whose feed tells no branch moves never gives one.
function Rewound.resent_id(pane: number): string?
	if Rewound.resent_undo(pane) == nil then
		return nil
	end
	local resent = (panes[pane] :: Pane).resent :: any
	local move = resent.rewind
	return if move ~= nil then "tree:" .. move.session .. "#" .. move.key else "resume:" .. resent.from .. ">" .. tostring(resent.to)
end

-- Undo went: the mark's rewind is history.
function Rewound.unresend(pane: number)
	local p = panes[pane]
	if p ~= nil then
		p.resent = nil
	end
end

-- Drops the panes no longer listed.
function Rewound.keep(live: { [number]: boolean })
	for pane in panes do
		if not live[pane] then
			panes[pane] = nil
		end
	end
end

-- Whether a user message's text (`full`, omp's own) is the prompt the card
-- shows (`shown`): the same words, whitespace aside, or `shown` cut with a
-- closing "…" (the feed's prompt is cut at LIMIT.prompt) and `full` starts
-- with what is left of it.
function Rewound.matches(full: string, shown: string): boolean
	local function words(text: string): string
		return (string.match((string.gsub(text, "%s+", " ")), "^ ?(.-) ?$") :: string)
	end
	local a, b = words(full), words(shown)
	if a == b then
		return true
	end
	local head = string.match(b, "^(.-) ?…$")
	return head ~= nil and head ~= "" and string.sub(a, 1, #head) == head
end

-- omp's Edit & resend for its newest user message, from a read of the
-- pane's transcript region (`top`: its top-level rows, `root = "main"`,
-- depth 1) and `read`, which reads one row's nodes. omp 19.4 draws a user
-- message as a `card` with the role `omp.user`: a row of tools (copy, Edit &
-- resend with `actions.click = "edit-turn"`, its time), then an `md` whose
-- text is the message (probed 2026-12-05, omp 19.4.4: ids
-- `main/3/tools/edit`). Returns the pen's id and the message's text, or nil
-- and why: the newest message is not `shown`, or the omp has no pen.
local function newest(top: any, read: (id: string) -> any): (string, string?, string?)
	local main = if type(top) == "table" then top.main else nil
	if type(main) ~= "table" or type(main.c) ~= "table" then
		return "unread", nil, nil
	end
	local row: any = nil
	for i = #main.c, 1, -1 do
		local node = main.c[i]
		if type(node) == "table" and type(node.id) == "string" and type(node.p) == "table" and node.p.role == "omp.user" then
			row = node
			break
		end
	end
	if row == nil then
		return "none", nil, nil
	end
	local tree = read(row.id)
	local card = if type(tree) == "table" then tree.main else nil
	local text: string? = nil
	local pen: string? = nil
	local stack: { any } = { card }
	local visited = 0
	while #stack > 0 and visited < 200 do
		local node = table.remove(stack)
		visited += 1
		if type(node) == "table" then
			local p = node.p
			if type(p) == "table" then
				if node.k == "md" and text == nil and type(p.text) == "string" then
					text = p.text
				elseif type(p.actions) == "table" and p.actions.click == "edit-turn" and type(node.id) == "string" then
					pen = node.id
				end
			end
			if type(node.c) == "table" then
				for j = #node.c, 1, -1 do
					table.insert(stack, node.c[j])
				end
			end
		end
	end
	return if text == nil then "unread" else "ok", text, pen
end

-- The Edit & resend of the newest message when it is `shown` (above).
function Rewound.target(top: any, read: (id: string) -> any, shown: string): (string?, string?, string?)
	local status, text, pen = newest(top, read)
	if status == "unread" and text == nil and (type(top) ~= "table" or type(top.main) ~= "table") then
		return nil, nil, "its pane cannot be read"
	elseif status == "none" then
		return nil, nil, "its pane shows no message of yours"
	end
	if text == nil or not Rewound.matches(text, shown) then
		return nil, nil, "that is no longer its newest message"
	end
	if pen == nil then
		return nil, nil, "its omp has no Edit & resend: update omp"
	end
	return pen, text, nil
end

-- Whether the pane's newest message of yours is `text`, read as for
-- Rewound.left (false when it cannot be read).
function Rewound.newest_is(top: any, read: (id: string) -> any, text: string): boolean
	local status, newest_text = newest(top, read)
	return status == "ok" and Rewound.matches(newest_text :: string, text)
end

-- Whether omp left the message `held` (a resend's check before its edit
-- goes, window.luau `ask`): the pane's newest message of yours, from the
-- same reads as Rewound.target, is another one or there is none. False when
-- the pane or that message cannot be read.
function Rewound.left(top: any, read: (id: string) -> any, held: string): boolean
	local status, text = newest(top, read)
	return status == "none" or (status == "ok" and not Rewound.matches(text :: string, held))
end

return Rewound
