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
-- A rewind is told by a move of the session's active branch whose target
-- was a message of yours (omp 19.5: the feed's `tree`, omp/FEED.md, with
-- that message as `prompt`), by a change of the pane's omp session
-- (`omp_session`) to one the pane never had (omp 19.4; where the feed's
-- `forked_from` is known it must name the old session, so `/new`, `/resume`
-- of another and a `/fork` are none), or by the card's own Edit & resend (`Rewound.arm`), followed within ARM_S by that text in omp's
-- composer. A return to a session the pane had, or a move that gave nothing
-- back (omp's Undo, which also puts back what was typed before the rewind),
-- is none. The text stays linked while omp's composer still holds it, word
-- for word: a send from the pane, an edit there or a cleared field ends it,
-- and the card's untouched copy goes with it. A send of that prompt from the
-- card takes it out of omp's composer (window.luau `ask`,
-- `through_composer`); any other send puts it back.
--
-- Undo from the card exists only for omp 19.4: `/resume` of the session the
-- rewind left. A rewind that stayed in its session (omp 19.5) has none: a
-- plugin cannot drive omp's tree safely from outside (a later rewind to the
-- same point, a draft typed meanwhile, a command that runs), so omp's own
-- Undo (its "Rewound … · Undo" toast) and its rewind page undo it.
--
-- One table per window half; a reload starts empty, so a rewind seen only
-- by the half before it is not mirrored.

local OmpWords = require("./omp_words")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Rewound = {}

-- How long after a session change, a branch move or the card's Edit &
-- resend, a text in omp's composer counts as the prompt the rewind gave
-- back. omp fills its composer within a second of the session change (the
-- probe: 1.5 s after the click it was there); while armed, the window reads
-- the composer at every poll.
Rewound.ARM_S = 10
-- The sessions a pane had that it remembers, so a return is no rewind.
local SEEN = 16

-- A move of the session's active branch, as the feed tells it (omp/FEED.md
-- `tree`, lib/feed.luau `Feed.tree`).
export type Tree = { from: string, to: string?, at: number, prompt: string? }

type Via = "session" | "tree" | "card"

type Pane = {
	session: string?,
	-- The sessions this pane had, at most SEEN.
	seen: { [string]: boolean },
	seen_n: number,
	-- omp's composer text at the last read outside a rewind.
	last: string?,
	-- The feed's own clock (`updated_at`) when this window half first read
	-- this pane's feed, and the newest branch move seen (`from`, `to`,
	-- `at`): only a move omp made after that first read can be a rewind
	-- (both times are omp's, to the millisecond).
	fed_at: number?,
	move: string?,
	-- omp's time (epoch s) of the newest branch move the feed told.
	move_at: number?,
	-- Epoch s a rewind began, while its text has not shown in omp's composer.
	armed: number?,
	-- How the rewind that is armed, or whose prompt is linked, was told: a
	-- change to a session that rewound this one (omp 19.4), a branch move in the
	-- same session (omp 19.5), or the card's own Edit & resend while neither
	-- was told yet. Only a session change gives Undo (Rewound.from), and a
	-- later session change ends a link a branch move made.
	arm_via: Via?,
	via: Via?,
	-- Epoch s of the card's own Edit & resend (Rewound.arm).
	arm_at: number?,
	-- While armed by the card's own Edit & resend: the composer text before
	-- it, which is not the prompt, and omp's text of the message it chose:
	-- omp's composer counts once it changed to that message (omp puts it
	-- there only when it rewinds; it can refuse, or a hook can cancel). A
	-- rewind in the pane has neither: the host tells its session change
	-- seconds after omp put the prompt in its composer (2026-12-05 sandbox,
	-- real omp 19.4.4), so the composer read just before the change already
	-- holds the prompt.
	before: string?,
	expect: string?,
	-- While armed by a branch move made in the pane: the message omp put
	-- back in its composer, which the composer must show.
	want: string?,
	-- The prompt the rewind gave back, while omp's composer holds it, and
	-- the session the pane was in when it showed (its identity with the
	-- text: Rewound.key).
	text: string?,
	shown_in: string?,
	-- The session the pane had before the rewind: omp's `/resume` of it
	-- undoes the rewind (Rewound.from).
	from: string?,
	-- The session left by a session change taken as a rewind while its
	-- lineage was unknown: the feed, once it tells it, confirms or ends that.
	unsure: string?,
	-- The card's own resend asked for this rewind (Rewound.arm with the
	-- message): no roster marks it as a rewind made in the pane.
	card: boolean?,
	-- The card's resend went after its rewind (Rewound.resent): `from` the
	-- session the rewind left, `to` the one it made, once the host told it
	-- within ARM_S of the card's Edit & resend (`at`), and how the rewind
	-- was told (`via`): one a branch move told stayed in its session and
	-- never gets a `to`.
	resent: { from: string, to: string?, text: string, via: Via?, at: number? }?,
}

local panes: { [number]: Pane } = {}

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

-- Whether a session that continues `forked` rewound `left`. Unknown lineage
-- (no feed, or a writer without `forked_from`) counts as a rewind: omp 19.4
-- without the extension tells nothing else.
local function rewinds(left: string, forked: { string }?, copied: boolean?): boolean
	return forked == nil or (not copied and table.find(forked, left) ~= nil)
end

-- A branch move of omp 19.5 (Tree) in a pane the window already watched.
local function moved(p: Pane, tree: Tree, now: number)
	local back = tree.prompt
	if back == nil then
		-- A move that gave nothing back (omp's Undo, /tree to an answer).
		if p.expect == nil then
			disarm(p)
			p.text = nil
		end
		return
	end
	-- The card's own rewind stays in its session too: its link, and a resend
	-- that went already, get no Undo.
	local resent = p.resent
	if resent ~= nil and resent.via == "card" and resent.at ~= nil and now - (resent.at :: number) <= Rewound.ARM_S then
		resent.via = "tree"
	end
	if p.armed ~= nil and p.expect ~= nil then
		-- The card's own Edit & resend: this is its move.
		p.arm_via = "tree"
		return
	end
	if p.text ~= nil and p.card and Rewound.matches(p.text :: string, back) then
		-- The card's rewind, whose prompt showed before the feed told it.
		p.via = "tree"
		return
	end
	-- A rewind made in the pane: it stays in the session, so it has no
	-- `from` to resume (Rewound.from).
	p.armed, p.before, p.expect, p.want, p.text, p.arm_via = now, nil, nil, back, nil, "tree"
	p.from, p.card, p.unsure = p.session, nil, nil
end

-- One look at a pane: its omp session now (nil: unknown this poll), the
-- text of omp's composer when it was read this poll (nil: not read), and
-- from the feed (nil: no fresh feed) the newest move of the session's active
-- branch and the feed's own clock (`updated_at`). Returns the prompt the
-- card's field should mirror, the session it showed in (Rewound.key) and
-- whether the card's own resend asked for it, or nil. `forked`: the
-- sessions `session` continues (the feed's `forked_from`, empty for none;
-- nil while unknown); `copied`: it took nothing out of the one it names
-- first (the feed's `forked_copy`).
function Rewound.observe(pane: number, session: string?, composer: string?, now: number, tree: Tree?, feed_at: number?, forked: { string }?, copied: boolean?): (string?, string?, boolean?)
	local first = panes[pane] == nil
	local p = pane_of(pane)
	if session ~= nil and session ~= p.session then
		-- First sight (a new pane, a reload) tells no rewind; a return to a
		-- session the pane had is none either. The card's own Edit & resend
		-- may have armed it already, and its prompt may show already: the
		-- host tells the session change late, so a linked prompt omp's
		-- composer still holds (or that no read has shown gone) stays.
		if not first and p.session ~= nil and not p.seen[session] then
			local rewound = rewinds(p.session :: string, forked, copied)
			local linked = p.text ~= nil and (composer == nil or composer == p.text)
			if p.text ~= nil and p.via == "tree" then
				-- A link a branch move made belongs to the session it was
				-- made in: a session change ends it, and its words in the
				-- new session's composer are no rewind from the old one.
				p.text = nil
			elseif linked and p.via == "card" then
				-- The card's own rewind, linked before the host told its
				-- session change (omp 19.4: seconds later). A change long
				-- after it is another move, which ends the link.
				if p.arm_at ~= nil and now - (p.arm_at :: number) <= Rewound.ARM_S then
					p.via = "session"
				else
					p.text = nil
				end
			elseif p.armed == nil and not linked then
				p.text = nil
				if rewound then
					p.armed, p.from, p.arm_via = now, p.session, "session"
					p.unsure = if forked == nil then p.session else nil
				end
			elseif not rewound then
				-- Another conversation: a wait or a link a rewind made ends.
				-- The card's own wait is for omp's message, so it stays.
				if p.arm_via == "session" then
					disarm(p)
				end
				if linked and p.from ~= p.shown_in then
					p.text = nil
				end
			elseif linked and p.from ~= p.shown_in then
				-- The prompt showed in a session the pane reached by a rewind:
				-- this is a second rewind that gave back the same words. It is
				-- another prompt (its own key) from another session, made in
				-- the pane. (The card's own rewind, seen before the host tells
				-- the change, showed in the session it left: it stays.)
				p.from, p.shown_in, p.card, p.via = p.session, session, nil, "session"
				p.unsure = if forked == nil then p.session else nil
			end
		elseif p.armed == nil then
			p.text = nil
		end
		if p.session ~= nil then
			saw(p, p.session)
		end
		saw(p, session)
		local resent = p.resent
		if resent ~= nil and resent.to == nil and session ~= resent.from and resent.via ~= "tree"
			and resent.at ~= nil and now - (resent.at :: number) <= Rewound.ARM_S then
			resent.to = session
		end
		p.session = session
	end
	-- The lineage of a change taken as a rewind arrived.
	local unsure = p.unsure
	if unsure ~= nil and forked ~= nil and session == p.session then
		p.unsure = nil
		if not rewinds(unsure, forked, copied) then
			if p.arm_via == "session" then
				disarm(p)
			end
			if p.via == "session" then
				p.text = nil
			end
			local resent = p.resent
			if resent ~= nil and resent.from == unsure and resent.via == "session" then
				p.resent = nil
			end
		end
	end
	-- A move already in the feed when this half first read it, a reload's
	-- or one a stale feed brings back, is none.
	if feed_at ~= nil and p.fed_at == nil then
		p.fed_at = feed_at
	end
	if tree ~= nil then
		local key = tree.from .. ">" .. (tree.to or "") .. "@" .. tostring(tree.at)
		if key ~= p.move then
			p.move, p.move_at = key, tree.at
			local fed_at = p.fed_at
			if p.session ~= nil and fed_at ~= nil and tree.at > fed_at and now - tree.at <= Rewound.ARM_S then
				moved(p, tree, now)
			end
		end
	end
	if p.armed ~= nil then
		if composer ~= nil and not blank(composer) and composer ~= p.before
			and (p.expect == nil or Rewound.matches(composer, p.expect :: string))
			and (p.want == nil or Rewound.matches(composer, p.want :: string)) then
			-- An attachment's marker cannot travel: the card leaves that
			-- one to the pane (OmpWords.has_attachment).
			p.card = p.expect ~= nil
			p.via = p.arm_via
			disarm(p)
			p.text = if OmpWords.has_attachment(composer) then nil else composer
			p.shown_in = p.session
			p.last = composer
		elseif now - p.armed > Rewound.ARM_S then
			disarm(p)
			p.text = nil
		end
		return p.text, if p.text ~= nil then p.shown_in else nil, if p.text ~= nil then p.card else nil
	end
	if composer ~= nil then
		p.last = composer
		if p.text ~= nil and composer ~= p.text then
			p.text = nil
		end
	end
	return p.text, if p.text ~= nil then p.shown_in else nil, if p.text ~= nil then p.card else nil
end

-- Whether the feed told a move of the pane's branch at or after epoch s
-- `at` (the rewind page waits for it: lib/rewind_page.luau). omp's clock
-- (to the millisecond) and the window's `os.time()` agree on one machine; a
-- move told before the second the rewind went, or the move `before` (the
-- newest when it went: Rewound.move_key), is not it.
function Rewound.moved_after(pane: number, at: number, before: string?): boolean
	local p = panes[pane]
	return p ~= nil and p.move_at ~= nil and (p.move_at :: number) >= at and p.move ~= before
end

-- The feed's newest branch move of the pane as this half saw it (its
-- `from>to@at`), so a later wait can tell a new move from it.
function Rewound.move_key(pane: number): string?
	local p = panes[pane]
	return if p ~= nil then p.move else nil
end

-- The card's Edit & resend went to omp for its message `expect` (omp's own
-- text of it): the prompt counts once omp's composer changed to it.
function Rewound.arm(pane: number, expect: string?, now: number)
	local p = pane_of(pane)
	p.armed, p.before, p.expect, p.want, p.text, p.from = now, p.last, expect, nil, nil, p.session
	p.arm_via, p.arm_at, p.unsure = "card", now, nil
end

-- The omp session a pane's linked prompt was rewound from, while omp's
-- composer holds that prompt: `/resume` of it returns omp to the
-- conversation before the rewind (probed 2026-12-05, omp 19.4.4: the old
-- session comes back whole, with an empty composer). Nil when no prompt is
-- linked, the session is not known, or the rewind stayed in its session
-- (omp 19.5: no Undo from the card).
function Rewound.from(pane: number): string?
	local p = panes[pane]
	return if p ~= nil and p.text ~= nil and p.via == "session" and p.from ~= p.session then p.from else nil
end

-- The identity of a rewound prompt that a card's send stands for
-- (Draft.from_rewind, Dispatch.rewound): its digest and the session omp
-- rewound to, so the same words rewound again later are another prompt.
function Rewound.key(text: string, session: string?): string
	return require("./pastes").digest(text) .. "@" .. (session or "")
end

-- Whether a send that stands for the prompt `key` (Rewound.key) takes the
-- place of omp's composer text `typed`: that is the prompt, still linked.
-- Another rewind's prompt stays.
function Rewound.consumes(pane: number, typed: string, key: string?): boolean
	local p = panes[pane]
	local held = if p ~= nil then p.text else nil
	return key ~= nil and held ~= nil and p ~= nil and typed == held and Rewound.key(held, p.shown_in) == key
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
-- Undo on its "edited" mark returns omp to the session the rewind left.
function Rewound.resent(pane: number, text: string)
	local p = panes[pane]
	if p ~= nil and p.from ~= nil then
		p.resent = { from = p.from, to = if p.session ~= p.from and p.via ~= "tree" then p.session else nil, text = text, via = p.via, at = p.arm_at }
	end
end

-- The session Undo on a resend's mark goes back to (`/resume` of it), while
-- omp is still in the session the rewind made, and the text the resend sent
-- (the window checks omp's pane still ends with it); else nil and why.
function Rewound.resent_from(pane: number): (string?, string?)
	local p = panes[pane]
	local resent = if p ~= nil then p.resent else nil
	if p == nil or resent == nil then
		return nil, "Simul no longer knows where that edit came from: use /resume in omp"
	elseif resent.to == nil then
		return nil, "omp is still moving to the edit: try again in a moment"
	elseif p.session ~= resent.to then
		return nil, "omp has moved on from that edit: use /resume in omp"
	end
	return resent.from, resent.text
end

-- Whether Undo on a resend's mark can go (Rewound.resent_from): omp 19.4
-- went on in a new session. A resend whose rewind stayed in its session
-- (omp 19.5) never says so, and its card shows no Undo.
function Rewound.can_unresend(pane: number): boolean
	return (Rewound.resent_from(pane)) ~= nil
end

-- Undo went: the mark's session is history.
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
	-- omp draws an attachment as a chip the card's text lacks (or the other way
	-- round), and its prompt stays in the pane (Rewound.observe).
	if text ~= nil and (OmpWords.has_attachment(text) or OmpWords.has_attachment(shown)) then
		return nil, nil, "its newest message holds an attachment: edit it in the pane"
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
