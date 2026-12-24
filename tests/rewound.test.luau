--!nonstrict
-- Run with: luau tests/rewound.test.luau
local Rewound = require("../lib/rewound")

local T = require("./helpers/check")
local check = T.check

-- A look at a session the pane reached by a rewind of `left` (omp 19.4).
local function branch(pane: number, session: string, composer: string?, now: number, left: string): (string?, string?, boolean?)
	return Rewound.observe(pane, session, composer, now, nil, nil, { left })
end

-- An Edit & resend in the pane: the session changes, then omp's composer
-- shows the prompt, which stays linked while the composer holds it.
do
	check("first sight tells no rewind", Rewound.observe(1, "s1", "typed before", 100) == nil)
	check("text in the composer without a session change is no rewind", Rewound.observe(1, "s1", "typed before", 103) == nil)
	check("a session change alone gives nothing yet", branch(1, "s2", "", 106, "s1") == nil)
	check("the composer's text after the change is the prompt", branch(1, "s2", "Fix the parser", 109, "s1") == "Fix the parser")
	check("a poll that did not read the composer keeps it", branch(1, "s2", nil, 112, "s1") == "Fix the parser")
	check("it stays while the composer holds it", branch(1, "s2", "Fix the parser", 115, "s1") == "Fix the parser")
	check("held gives it to a send", Rewound.held(1) == "Fix the parser")
	check("from names the session the rewind left", Rewound.from(1) == "s1")
	check("an edit in the pane ends it", branch(1, "s2", "Fix the parser now", 118, "s1") == nil)
	check("it does not come back with the same text", branch(1, "s2", "Fix the parser", 121, "s1") == nil)
	check("no linked prompt names no session", Rewound.from(1) == nil)
end

-- The prompt must show within ARM_S of the session change.
do
	Rewound.observe(2, "a", "", 100)
	branch(2, "b", "", 103, "a")
	check("an empty composer past ARM_S ends the wait", branch(2, "b", "", 103 + Rewound.ARM_S + 1, "a") == nil)
	check("text typed later is no rewind", branch(2, "b", "later words", 103 + Rewound.ARM_S + 4, "a") == nil)
end

-- A prompt with an attachment stays in the pane: its marker cannot travel.
do
	Rewound.observe(3, "a", "", 100)
	branch(3, "b", nil, 101, "a")
	check("an attachment's marker is not mirrored", branch(3, "b", "look at [Image #1]", 103, "a") == nil)
end

-- The card's own Edit & resend shows the prompt as soon as omp's composer
-- holds it, before the host tells the session change.
do
	Rewound.observe(11, "a", "", 100)
	Rewound.arm(11, "Go on", 101)
	check("the card's prompt counts before the session change", Rewound.observe(11, "a", "Go on", 102) == "Go on" and not Rewound.rewinding(11))
	check("the session change keeps it linked", branch(11, "b", "Go on", 105, "a") == "Go on")
	check("the card's rewind left the session it armed in", Rewound.from(11) == "a")
	check("a card's rewind says so", select(3, branch(11, "b", "Go on", 106, "a")) == true)
end

-- A rewind in the pane is no card's; a second rewind that gives back the
-- same words left another session, which Undo then returns to.
do
	Rewound.observe(12, "a", "", 100)
	branch(12, "b", "", 101, "a")
	local text, _, card = branch(12, "b", "Go on", 102, "a")
	check("a pane rewind is no card's", text == "Go on" and card ~= true)
	branch(12, "c", "Go on", 105, "b")
	check("a second rewind with the same words leaves from its own session", Rewound.held(12) == "Go on" and Rewound.from(12) == "b")
end

-- The card's own Edit & resend: nothing shows until omp's composer changes
-- to the chosen message; the text typed there before does not count, also
-- after the session change (a hook can hold omp's composer back).
do
	Rewound.observe(4, "a", "typed in the pane", 100)
	Rewound.arm(4, "Rename the module", 101)
	check("the card's arm shows nothing yet", Rewound.held(4) == nil and Rewound.armed(4))
	check("the old session's composer text does not count", Rewound.observe(4, "a", "typed in the pane", 102) == nil)
	check("the text from before does not count after the change", branch(4, "b", "typed in the pane", 103, "a") == nil and Rewound.armed(4))
	check("other text than the chosen message does not count", branch(4, "b", "something else", 104, "a") == nil and Rewound.armed(4))
	check("omp's text of the chosen message counts", branch(4, "b", "Rename the module ", 105, "a") == "Rename the module ")
	check("then it is linked as a pane rewind is", not Rewound.armed(4) and branch(4, "b", "", 107, "a") == nil)

	Rewound.observe(5, "a", "", 100)
	Rewound.arm(5, "Try again", 101)
	check("an omp that never rewinds ends the wait", Rewound.observe(5, "a", "", 101 + Rewound.ARM_S + 1) == nil and not Rewound.armed(5))

	Rewound.observe(6, "a", "", 100)
	Rewound.arm(6, "Try again", 101)
	Rewound.forget(6)
	check("a send from the card ends the wait; a later rewind still counts", Rewound.held(6) == nil and not Rewound.armed(6) and branch(6, "b", "x", 102, "a") == "x")
end

-- A rewind in the pane: omp fills its composer seconds before the host
-- tells the session change, so the composer read before the change holds
-- the prompt already.
do
	Rewound.observe(9, "a", "", 100)
	check("the prompt before the change tells nothing yet", Rewound.observe(9, "a", "Fix the parser", 101) == nil)
	check("the change then links it", branch(9, "b", "Fix the parser", 104, "a") == "Fix the parser")
end

-- omp's Undo goes back to the session the pane had, with what was typed
-- before the rewind in its composer: no rewind.
do
	Rewound.observe(8, "a", "my own draft", 100)
	check("the rewind's prompt", branch(8, "b", "Fix the parser", 101, "a") == "Fix the parser")
	check("Undo ends it and tells no new one", Rewound.observe(8, "a", "my own draft", 104) == nil and not Rewound.armed(8))
	check("a later rewind to a new session counts again", branch(8, "c", "Fix the parser", 107, "a") == "Fix the parser")
end

-- A send consumes omp's copy only when it stands for that very prompt.
do
	Rewound.observe(10, "a", "", 100)
	branch(10, "b", "Prompt B", 101, "a")
	check("a send that stands for the held prompt consumes it", Rewound.consumes(10, "Prompt B", Rewound.key("Prompt B", "b")))
	check("a send for an earlier rewind's prompt does not", not Rewound.consumes(10, "Prompt B", Rewound.key("Prompt A", "b")))
	check("the same words of an earlier rewind do not", not Rewound.consumes(10, "Prompt B", Rewound.key("Prompt B", "a")))
	check("a send that stands for nothing does not", not Rewound.consumes(10, "Prompt B", nil))
	check("omp's composer that holds other text is not consumed", not Rewound.consumes(10, "my draft", Rewound.key("Prompt B", "b")))
	branch(10, "b", "", 102, "a")
	Rewound.arm(10, "Prompt B", 103)
	check("the card's own rewind holds sends while it waits", Rewound.rewinding(10))
	branch(10, "c", "Prompt B", 104, "b")
	check("and lets them go once omp shows the prompt", not Rewound.rewinding(10))
end

-- Panes no longer listed go.
do
	Rewound.observe(7, "a", "", 100)
	branch(7, "b", "Old prompt", 101, "a")
	Rewound.keep({ [1] = true })
	check("keep drops the panes not listed", Rewound.held(7) == nil)
	check("a pane seen again starts at first sight", Rewound.observe(7, "c", "Old prompt", 102) == nil)
end

-- The card's prompt against omp's own message.
do
	check("the same words match", Rewound.matches("Fix the\n\nparser ", "Fix the parser"))
	check("a cut prompt matches its head", Rewound.matches("Fix the parser and the lexer", "Fix the parser…"))
	check("other words do not match", not Rewound.matches("Fix the lexer", "Fix the parser"))
	check("a bare ellipsis matches nothing", not Rewound.matches("Fix", "…"))
end

-- The pen of omp's newest user message, as omp 19.4.4 draws it.
do
	local function message(id: string, text: string, pen: boolean)
		local tools = { { id = id .. "/tools/copy", k = "icon", p = { actions = { click = "copy-message" } } } }
		if pen then
			table.insert(tools, { id = id .. "/tools/edit", k = "icon", p = { actions = { click = "edit-turn" } } })
		end
		return { main = { id = id, k = "card", p = { role = "omp.user" }, c = {
			{ id = id .. "/tools", k = "row", p = { role = "omp.user.tools" }, c = tools },
			{ id = id .. "/md", k = "md", p = { text = text } },
		} } }
	end
	local rows = {
		["main/3"] = message("main/3", "First prompt", true),
		["main/7"] = message("main/7", "Second prompt", true),
		["main/9"] = message("main/9", "Old omp", false),
	}
	local function read(id: string)
		return rows[id]
	end
	local top = { surface = { id = "s:1" }, main = { c = {
		{ id = "main/3", k = "card", p = { role = "omp.user" } },
		{ id = "main/5", k = "md", p = { role = "omp.assistant" } },
		{ id = "main/7", k = "card", p = { role = "omp.user" } },
		{ id = "main/8", k = "md", p = { role = "omp.assistant" } },
	} } }
	local pen, text, why = Rewound.target(top, read, "Second prompt")
	check("the newest message's pen and text", pen == "main/7/tools/edit" and text == "Second prompt", why)
	pen, _, why = Rewound.target(top, read, "First prompt")
	check("an older prompt is refused", pen == nil and why == "that is no longer its newest message", why)
	top.main.c[5] = { id = "main/9", k = "card", p = { role = "omp.user" } }
	pen, _, why = Rewound.target(top, read, "Old omp")
	check("an omp without the pen says so", pen == nil and why == "its omp has no Edit & resend: update omp", why)
	pen, _, why = Rewound.target({ main = { c = {} } }, read, "x")
	check("a pane with no message of yours says so", pen == nil and why == "its pane shows no message of yours", why)
	pen, _, why = Rewound.target(top, read, "\u{1F4F7} #1 Old omp")
	check("a message with an image chip says why", pen == nil and why == "its newest message holds an attachment: edit it in the pane", why)
	-- A resend's check: omp left the message once its newest one is another.
	top.main.c[5] = nil
	check("left: the newest message is the held one, so omp did not rewind", not Rewound.left(top, read, "Second prompt"))
	check("left: another newest message, so omp left it", Rewound.left(top, read, "Third prompt"))
	check("left: no message of yours at all, so omp left it", Rewound.left({ main = { c = {} } }, read, "Second prompt"))
	check("left: an unreadable pane proves nothing", not Rewound.left(nil, read, "Third prompt") and not Rewound.left(top, function() return nil end, "Third prompt"))
end

-- A card resend: its rewind left session "a"; Undo on its mark goes back
-- there only while omp is in the session the rewind made.
do
	Rewound.observe(30, "a", "", 100)
	Rewound.arm(30, "Fix it", 101)
	Rewound.observe(30, "a", "Fix it", 102)
	Rewound.resent(30, "Fix it better")
	Rewound.forget(30)
	local from, why = Rewound.resent_from(30)
	check("resent: before the host tells the new session, Undo waits", from == nil and why ~= nil, why)
	branch(30, "b", "", 110, "a")
	local back, sent = Rewound.resent_from(30)
	check("resent: in the new session, Undo goes back to the old one", back == "a" and sent == "Fix it better" and Rewound.can_unresend(30))
	branch(30, "c", "", 120, "b")
	from = Rewound.resent_from(30)
	check("resent: once omp moved on, Undo refuses", from == nil)
	Rewound.observe(31, "x", "", 100)
	check("resent: no resend, no Undo", Rewound.resent_from(31) == nil)
end

-- omp 19.5 rewinds inside its session: the feed tells the branch move
-- (omp/FEED.md `tree`) and its own clock. Only a move made after this half
-- first read the pane's feed counts.
local function move(from: string, to: string?, at: number, prompt: string?)
	return { from = from, to = to, at = at, prompt = prompt }
end

-- A rewind in the pane (Esc Esc): omp fills its composer before the feed
-- tells the move, so the composer read before it holds the prompt. It stays
-- in its session, so the card offers no Undo (omp's own Undo does it).
do
	check("tree: a move already in the first feed read tells no rewind", Rewound.observe(40, "s", "", 100, move("e1", "e0", 99.2, "Old prompt"), 99.5) == nil and not Rewound.armed(40))
	check("tree: the prompt before the feed tells the move tells nothing", Rewound.observe(40, "s", "Fix the parser", 101, move("e1", "e0", 99.2, "Old prompt"), 100.4) == nil)
	local text, shown, card = Rewound.observe(40, "s", "Fix the parser", 102, move("e9", "e4", 101.5, "Fix the parser"), 101.6)
	check("tree: the move links the prompt omp's composer shows", text == "Fix the parser" and shown == "s" and card ~= true)
	check("tree: a rewind that stayed in its session has no Undo from the card", Rewound.from(40) == nil)
	check("tree: the same move told again changes nothing", Rewound.observe(40, "s", nil, 103, move("e9", "e4", 101.5, "Fix the parser"), 102.6) == "Fix the parser" and not Rewound.armed(40))
	check("tree: a move that gave nothing back (omp's Undo) ends it", Rewound.observe(40, "s", "Fix the parser", 106, move("e4", "e9", 105, nil), 105.1) == nil and not Rewound.armed(40))
end

-- A move is a rewind only when omp's composer shows the message omp put
-- back, within ARM_S; a move that gave nothing back, or an old one, is none.
do
	Rewound.observe(41, "s", "my draft", 100, nil, 99.5)
	check("tree: the move's message must show in the composer", Rewound.observe(41, "s", "my draft", 101, move("a2", "a1", 100.5, "Fix it"), 100.6) == nil and Rewound.armed(41))
	check("tree: other text never counts", Rewound.observe(41, "s", "my draft", 101 + Rewound.ARM_S + 1) == nil and not Rewound.armed(41))
	Rewound.observe(42, "s", "my draft", 100, nil, 99.5)
	check("tree: a move that gave nothing back is no rewind, and leaves a draft alone", Rewound.observe(42, "s", "my draft", 101, move("b1", "b5", 100.5, nil), 100.6) == nil and not Rewound.armed(42))
	check("tree: a move older than ARM_S is no rewind", Rewound.observe(42, "s", "Fix", 130, move("b5", "b1", 110, "Fix"), 129) == nil and not Rewound.armed(42))
end

-- A reload in the same second as a move: the feed's own clock, to the
-- millisecond, tells that the move came before this half's first read.
do
	check("tree: a move a moment before the first feed read is none", Rewound.observe(43, "s", "Go", 101, move("h2", "h1", 100.7, "Go"), 100.9) == nil and not Rewound.armed(43))
	check("tree: a pane read before its feed came takes the first feed read as its start",
		Rewound.observe(44, "s", "Go", 101) == nil and Rewound.observe(44, "s", "Go", 102, move("h2", "h1", 101.7, "Go"), 101.9) == nil and not Rewound.armed(44))
	check("tree: a move after it counts", Rewound.observe(44, "s", "Go", 103, move("h4", "h1", 102.5, "Go"), 102.6) == "Go")
end

-- The card's own Edit & resend in omp 19.5: the feed's move tells nothing
-- new, the card's prompt stays the card's, and its resend has no Undo (the
-- session never changes).
do
	Rewound.observe(45, "s", "", 100, nil, 99.5)
	Rewound.arm(45, "Go on", 101)
	check("tree: the card's prompt counts at once", Rewound.observe(45, "s", "Go on", 102) == "Go on")
	Rewound.observe(45, "s", "Go on", 103, move("c7", "c3", 102.2, "Go on"), 102.3)
	check("tree: the card's rewind stays the card's", select(3, Rewound.observe(45, "s", "Go on", 104)) == true and not Rewound.armed(45))
	check("tree: and has no Undo from the card", Rewound.from(45) == nil)
	Rewound.resent(45, "Go on, faster")
	Rewound.forget(45)
	for t = 105, 130 do
		Rewound.observe(45, "s", "", t)
	end
	check("tree: the resend's Undo never shows", not Rewound.can_unresend(45))
end

-- A link a branch move made never gives Undo: a later change to a session
-- the pane never had, with the same words in its composer, ends the link
-- instead of telling a rewind from the old session.
do
	Rewound.observe(46, "A", "", 100, nil, 99.5)
	check("tree link: the move links the prompt", Rewound.observe(46, "A", "Go", 102, move("m2", "m1", 101.5, "Go"), 101.6) == "Go")
	check("tree link: the session change ends it", Rewound.observe(46, "B", "Go", 104) == nil and Rewound.held(46) == nil)
	check("tree link: and tells no rewind from A", not Rewound.armed(46) and Rewound.from(46) == nil and Rewound.observe(46, "B", "Go", 106) == nil)
end

-- The card's own rewind gets Undo only from the session change it made,
-- told within ARM_S (omp 19.4). A session change long after it, or after
-- the feed told a branch move, ends the link and gives the resend no Undo.
do
	Rewound.observe(47, "A", "", 100)
	Rewound.arm(47, "Go", 101)
	Rewound.observe(47, "A", "Go", 102)
	check("card link: a session change long after the rewind ends the link", Rewound.observe(47, "B", "Go", 101 + Rewound.ARM_S + 5) == nil and Rewound.from(47) == nil)

	Rewound.observe(48, "A", "", 100, nil, 99.5)
	Rewound.arm(48, "Go", 101)
	Rewound.observe(48, "A", "Go", 102)
	Rewound.observe(48, "A", "Go", 103, move("n2", "n1", 102.5, "Go"), 102.6)
	Rewound.resent(48, "Go faster")
	Rewound.forget(48)
	Rewound.observe(48, "B", "", 105)
	check("card link: a resend whose rewind the feed told stayed in A: no Undo after a session change", not Rewound.can_unresend(48))
end

-- The rewind page waits for a branch move after its own Rewind here: not
-- one from before it, nor the newest move it already knew.
do
	Rewound.observe(60, "A", "", 1000, { from = "a", to = "b", at = 999.5 }, 900)
	local before = Rewound.move_key(60)
	check("a move from before the rewind is not it", not Rewound.moved_after(60, 1000, before))
	Rewound.observe(60, "A", "", 1001, { from = "a", to = "b", at = 1000.2 }, 900)
	check("a move in the same second it already knew is not it either", not Rewound.moved_after(60, 1000, Rewound.move_key(60)))
	Rewound.observe(60, "A", "", 1002, { from = "b", to = "c", at = 1001.4 }, 900)
	check("a new move after it is", Rewound.moved_after(60, 1000, before))
end

-- Only a session that continues the one the pane was in is a rewind (omp
-- 19.4): /new, /resume of another session and a new omp leave a draft alone,
-- and so does a fork, which continues it and takes nothing out.
do
	Rewound.observe(20, "a", "", 100)
	Rewound.observe(20, "b", "", 103, nil, nil, {})
	check("/new: a draft typed after it is no rewind", Rewound.observe(20, "b", "deploy it after", 106, nil, nil, {}) == nil and not Rewound.armed(20))
	check("/new: and offers no Undo", Rewound.from(20) == nil)
	Rewound.observe(21, "a", "", 100)
	Rewound.observe(21, "r", "", 103, nil, nil, { "older" })
	check("/resume of another session is no rewind", Rewound.observe(21, "r", "my draft", 106, nil, nil, { "older" }) == nil and Rewound.from(21) == nil)
	Rewound.observe(22, "a", "", 100)
	Rewound.observe(22, "f", "", 103, nil, nil, { "a" }, true)
	check("/fork is no rewind", Rewound.observe(22, "f", "my draft", 106, nil, nil, { "a" }, true) == nil and Rewound.from(22) == nil)
	Rewound.observe(23, "a", "", 100)
	Rewound.observe(23, "b", "Fix the parser", 103, nil, nil, { "a" })
	check("a rewind to a new session still counts", Rewound.held(23) == "Fix the parser" and Rewound.from(23) == "a")
	Rewound.observe(24, "a", "", 100)
	Rewound.observe(24, "c", "Fix the parser", 103, nil, nil, { "b", "a" })
	check("so do two rewinds between two polls", Rewound.from(24) == "a")
	Rewound.observe(25, "a", "", 100)
	Rewound.observe(25, "b", "", 103, nil, nil, { "a" })
	Rewound.observe(25, "n", "", 106, nil, nil, {})
	check("/new right after a rewind ends its wait", Rewound.observe(25, "n", "my draft", 109, nil, nil, {}) == nil and not Rewound.armed(25))
end

-- Unknown lineage (no feed, or one that is a look late) is not "none".
do
	Rewound.observe(50, "a", "", 100)
	Rewound.observe(50, "b", "Fix the parser", 103)
	check("no feed: a rewind to a new session still shows", Rewound.held(50) == "Fix the parser" and Rewound.from(50) == "a")
	Rewound.observe(50, "b", "Fix the parser", 105, nil, nil, { "a" })
	check("a late feed that names the old session keeps it", Rewound.held(50) == "Fix the parser" and Rewound.from(50) == "a")
	Rewound.observe(51, "a", "", 100)
	Rewound.observe(51, "n", "deploy it after", 103)
	Rewound.observe(51, "n", "deploy it after", 105, nil, nil, {})
	check("/new with a late feed ends the block and its Undo", Rewound.held(51) == nil and Rewound.from(51) == nil)
	Rewound.observe(52, "a", "", 100)
	Rewound.observe(52, "n", "", 103)
	Rewound.observe(52, "n", "", 105, nil, nil, {})
	check("/new with a late feed ends the wait", Rewound.observe(52, "n", "my draft", 107, nil, nil, {}) == nil and not Rewound.armed(52))
	Rewound.observe(53, "a", "", 100)
	Rewound.observe(53, "f", "typed", 103)
	Rewound.observe(53, "f", "typed", 105, nil, nil, { "a" }, true)
	check("a late feed that says fork ends it", Rewound.held(53) == nil and Rewound.from(53) == nil)
end

T.done()
