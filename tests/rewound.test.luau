--!nonstrict
-- Run with: luau tests/rewound.test.luau
local Rewound = require("../lib/rewound")

local T = require("./helpers/check")
local check = T.check

-- An Edit & resend in the pane: the session changes, then omp's composer
-- shows the prompt, which stays linked while the composer holds it.
do
	check("first sight tells no rewind", Rewound.observe(1, "s1", "typed before", 100) == nil)
	check("text in the composer without a session change is no rewind", Rewound.observe(1, "s1", "typed before", 103) == nil)
	check("a session change alone gives nothing yet", Rewound.observe(1, "s2", "", 106) == nil)
	check("the composer's text after the change is the prompt", Rewound.observe(1, "s2", "Fix the parser", 109) == "Fix the parser")
	check("a poll that did not read the composer keeps it", Rewound.observe(1, "s2", nil, 112) == "Fix the parser")
	check("it stays while the composer holds it", Rewound.observe(1, "s2", "Fix the parser", 115) == "Fix the parser")
	check("held gives it to a send", Rewound.held(1) == "Fix the parser")
	check("Undo resumes the session the rewind left", Rewound.undo(1) == "/resume s1")
	check("an edit in the pane ends it", Rewound.observe(1, "s2", "Fix the parser now", 118) == nil)
	check("it does not come back with the same text", Rewound.observe(1, "s2", "Fix the parser", 121) == nil)
	check("no linked prompt has no Undo", Rewound.undo(1) == nil)
end

-- The prompt must show within ARM_S of the session change.
do
	Rewound.observe(2, "a", "", 100)
	Rewound.observe(2, "b", "", 103)
	check("an empty composer past ARM_S ends the wait", Rewound.observe(2, "b", "", 103 + Rewound.ARM_S + 1) == nil)
	check("text typed later is no rewind", Rewound.observe(2, "b", "later words", 103 + Rewound.ARM_S + 4) == nil)
end

-- A prompt with an attachment stays in the pane: its marker cannot travel.
do
	Rewound.observe(3, "a", "", 100)
	Rewound.observe(3, "b", nil, 101)
	check("an attachment's marker is not mirrored", Rewound.observe(3, "b", "look at [Image #1]", 103) == nil)
end

-- The card's own Edit & resend shows the prompt as soon as omp's composer
-- holds it, before the host tells the session change.
do
	Rewound.observe(11, "a", "", 100)
	Rewound.arm(11, "Go on", 101)
	check("the card's prompt counts before the session change", Rewound.observe(11, "a", "Go on", 102) == "Go on" and not Rewound.rewinding(11))
	check("the session change keeps it linked", Rewound.observe(11, "b", "Go on", 105) == "Go on")
	check("the card's rewind left the session it armed in", Rewound.undo(11) == "/resume a")
	check("a card's rewind says so", select(3, Rewound.observe(11, "b", "Go on", 106)) == true)
end

-- A rewind in the pane is no card's; a second rewind that gives back the
-- same words left another session, which Undo then returns to.
do
	Rewound.observe(12, "a", "", 100)
	Rewound.observe(12, "b", "", 101)
	local text, _, card = Rewound.observe(12, "b", "Go on", 102)
	check("a pane rewind is no card's", text == "Go on" and card ~= true)
	Rewound.observe(12, "c", "Go on", 105)
	check("a second rewind with the same words leaves from its own session", Rewound.held(12) == "Go on" and Rewound.undo(12) == "/resume b")
end

-- The card's own Edit & resend: nothing shows until omp's composer changes
-- to the chosen message; the text typed there before does not count, also
-- after the session change (a hook can hold omp's composer back).
do
	Rewound.observe(4, "a", "typed in the pane", 100)
	Rewound.arm(4, "Rename the module", 101)
	check("the card's arm shows nothing yet", Rewound.held(4) == nil and Rewound.armed(4))
	check("the old session's composer text does not count", Rewound.observe(4, "a", "typed in the pane", 102) == nil)
	check("the text from before does not count after the change", Rewound.observe(4, "b", "typed in the pane", 103) == nil and Rewound.armed(4))
	check("other text than the chosen message does not count", Rewound.observe(4, "b", "something else", 104) == nil and Rewound.armed(4))
	check("omp's text of the chosen message counts", Rewound.observe(4, "b", "Rename the module ", 105) == "Rename the module ")
	check("then it is linked as a pane rewind is", not Rewound.armed(4) and Rewound.observe(4, "b", "", 107) == nil)

	Rewound.observe(5, "a", "", 100)
	Rewound.arm(5, "Try again", 101)
	check("an omp that never rewinds ends the wait", Rewound.observe(5, "a", "", 101 + Rewound.ARM_S + 1) == nil and not Rewound.armed(5))

	Rewound.observe(6, "a", "", 100)
	Rewound.arm(6, "Try again", 101)
	Rewound.forget(6)
	check("a send from the card ends the wait; a later rewind still counts", Rewound.held(6) == nil and not Rewound.armed(6) and Rewound.observe(6, "b", "x", 102) == "x")
end

-- A rewind in the pane: omp fills its composer seconds before the host
-- tells the session change, so the composer read before the change holds
-- the prompt already.
do
	Rewound.observe(9, "a", "", 100)
	check("the prompt before the change tells nothing yet", Rewound.observe(9, "a", "Fix the parser", 101) == nil)
	check("the change then links it", Rewound.observe(9, "b", "Fix the parser", 104) == "Fix the parser")
end

-- omp's Undo goes back to the session the pane had, with what was typed
-- before the rewind in its composer: no rewind.
do
	Rewound.observe(8, "a", "my own draft", 100)
	check("the rewind's prompt", Rewound.observe(8, "b", "Fix the parser", 101) == "Fix the parser")
	check("Undo ends it and tells no new one", Rewound.observe(8, "a", "my own draft", 104) == nil and not Rewound.armed(8))
	check("a later rewind to a new session counts again", Rewound.observe(8, "c", "Fix the parser", 107) == "Fix the parser")
end

-- A send consumes omp's copy only when it stands for that very prompt.
do
	Rewound.observe(10, "a", "", 100)
	Rewound.observe(10, "b", "Prompt B", 101)
	check("a send that stands for the held prompt consumes it", Rewound.consumes(10, "Prompt B", Rewound.key("Prompt B", "b")))
	check("a send for an earlier rewind's prompt does not", not Rewound.consumes(10, "Prompt B", Rewound.key("Prompt A", "b")))
	check("the same words of an earlier rewind do not", not Rewound.consumes(10, "Prompt B", Rewound.key("Prompt B", "a")))
	check("a send that stands for nothing does not", not Rewound.consumes(10, "Prompt B", nil))
	check("omp's composer that holds other text is not consumed", not Rewound.consumes(10, "my draft", Rewound.key("Prompt B", "b")))
	Rewound.observe(10, "b", "", 102)
	Rewound.arm(10, "Prompt B", 103)
	check("the card's own rewind holds sends while it waits", Rewound.rewinding(10))
	Rewound.observe(10, "c", "Prompt B", 104)
	check("and lets them go once omp shows the prompt", not Rewound.rewinding(10))
end

-- Panes no longer listed go.
do
	Rewound.observe(7, "a", "", 100)
	Rewound.observe(7, "b", "Old prompt", 101)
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
	local command, why = Rewound.resent_undo(30)
	check("resent: before the host tells the new session, Undo waits and hides", command == nil and why ~= nil and Rewound.resent_id(30) == nil, why)
	Rewound.observe(30, "b", "", 110)
	local back, sent = Rewound.resent_undo(30)
	check("resent: in the new session, Undo resumes the old one", back == "/resume a" and sent == "Fix it better" and Rewound.resent_id(30) == "resume:a>b")
	Rewound.observe(30, "c", "", 120)
	command = Rewound.resent_undo(30)
	check("resent: once omp moved on, Undo refuses", command == nil and Rewound.resent_id(30) == nil)
	Rewound.observe(31, "x", "", 100)
	check("resent: no resend, no Undo", Rewound.resent_undo(31) == nil)
end

-- omp 19.5 rewinds inside its session: the feed tells the branch move
-- (omp/FEED.md `tree`), and Undo goes back to the entry the move left.
local function move(from: string, to: string?, at: number, prompt: string?, undo: string?)
	return { from = from, to = to, at = at, prompt = prompt, undo = undo }
end

-- A rewind in the pane (Esc Esc): omp fills its composer before the feed
-- tells the move, so the composer read before it holds the prompt.
do
	check("tree: first sight of a pane tells no rewind", Rewound.observe(40, "s", "", 100, move("e1", "e0", 99, "Old prompt")) == nil and not Rewound.armed(40))
	check("tree: the prompt before the feed tells the move tells nothing", Rewound.observe(40, "s", "Fix the parser", 101, move("e1", "e0", 99, "Old prompt")) == nil)
	local text, _, card = Rewound.observe(40, "s", "Fix the parser", 102, move("e9", "e4", 101.5, "Fix the parser"))
	check("tree: the move links the prompt omp's composer shows", text == "Fix the parser" and card ~= true)
	check("tree: Undo names the session and the move, back to the entry it left", Rewound.undo(40) == "/simul-unrewind s e9 e4")
	check("tree: the prompt's identity is that move", Rewound.consumes(40, "Fix the parser", Rewound.key("Fix the parser", "s#e9>e4@101.5"))
		and not Rewound.consumes(40, "Fix the parser", Rewound.key("Fix the parser", "s")))
	check("tree: the same move told again changes nothing", Rewound.observe(40, "s", nil, 103, move("e9", "e4", 101.5, "Fix the parser")) == "Fix the parser" and not Rewound.armed(40))
	check("tree: a move that gave nothing back (Undo) ends it", Rewound.observe(40, "s", "Fix the parser", 106, move("e4", "e9", 105, nil)) == nil and not Rewound.armed(40))
	check("tree: and has no Undo", Rewound.undo(40) == nil)
end

-- A move is a rewind only when omp's composer shows the message it went
-- back over, within ARM_S; a move back over no message, or an old one (a
-- feed that came back), is none.
do
	Rewound.observe(41, "s", "my draft", 100)
	check("tree: the move's message must show in the composer", Rewound.observe(41, "s", "my draft", 101, move("a2", "a1", 100.5, "Fix it")) == nil and Rewound.armed(41))
	check("tree: other text never counts", Rewound.observe(41, "s", "my draft", 101 + Rewound.ARM_S + 1) == nil and not Rewound.armed(41))
	Rewound.observe(42, "s", "my draft", 100)
	check("tree: a move back over no message is no rewind", Rewound.observe(42, "s", "my draft", 101, move("b1", "b5", 100.5, nil)) == nil and not Rewound.armed(42))
	check("tree: a move older than ARM_S is no rewind", Rewound.observe(42, "s", "Fix", 130, move("b5", "b1", 110, "Fix")) == nil and not Rewound.armed(42))
end

-- The card's own Edit & resend: the feed tells its move after omp's
-- composer showed the prompt, before the resend goes.
do
	Rewound.observe(43, "s", "", 100)
	Rewound.arm(43, "Go on", 101)
	check("tree: the card's prompt counts at once", Rewound.observe(43, "s", "Go on", 102) == "Go on")
	check("tree: before the feed tells the move, no Undo (the session did not change)", Rewound.undo(43) == nil)
	Rewound.observe(43, "s", "Go on", 103, move("c7", "c3", 102.2, "Go on"))
	check("tree: the card's rewind stays the card's", select(3, Rewound.observe(43, "s", "Go on", 104)) == true and not Rewound.armed(43))
	check("tree: Undo goes back to the entry the card's rewind left", Rewound.undo(43) == "/simul-unrewind s c7 c3")
	check("tree: the card's prompt keeps the identity its send took", Rewound.consumes(43, "Go on", Rewound.key("Go on", "s")))
	Rewound.resent(43, "Go on, faster")
	Rewound.forget(43)
	local command, sent = Rewound.resent_undo(43)
	check("tree resent: Undo goes back to that entry, past the resend", command == "/simul-unrewind s c7 c3 resend" and sent == "Go on, faster"
		and Rewound.resent_id(43) == "tree:s#c7>c3@102.2")
	Rewound.observe(43, "s", "", 110, move("c9", "c7", 109, nil))
	check("tree resent: a later move leaves the edit", Rewound.resent_id(43) == nil)
end

-- The feed can tell the card's move after the resend went.
do
	Rewound.observe(44, "s", "", 100)
	Rewound.arm(44, "Go on", 101)
	Rewound.observe(44, "s", "Go on", 102)
	Rewound.resent(44, "Go on, faster")
	Rewound.forget(44)
	check("tree resent: before the move is told, Undo waits and hides", Rewound.resent_undo(44) == nil and Rewound.resent_id(44) == nil)
	Rewound.observe(44, "s", "", 104, move("d7", "d3", 103, "Go on"))
	check("tree resent: the rewind's move, told late, gives Undo its entry", Rewound.resent_undo(44) == "/simul-unrewind s d7 d3 resend")
	check("tree resent: and arms no rewind in the pane", not Rewound.armed(44) and Rewound.held(44) == nil)
end

-- An omp 19.5 whose feed tells no moves (an omp started before this
-- Simul): the card's resend works, but its Undo never shows.
do
	Rewound.observe(45, "s", "", 100)
	Rewound.arm(45, "Go on", 101)
	Rewound.observe(45, "s", "Go on", 102)
	check("no tree: a linked card prompt has no Undo in the same session", Rewound.undo(45) == nil)
	Rewound.resent(45, "Go on, faster")
	Rewound.forget(45)
	for t = 103, 130 do
		Rewound.observe(45, "s", "", t)
	end
	check("no tree: the resend's Undo never shows", Rewound.resent_id(45) == nil)
end

-- Two rewinds of the same words in one session are two prompts: each has
-- its own identity and its own Undo.
do
	Rewound.observe(46, "s", "", 100)
	Rewound.observe(46, "s", "Go", 102, move("f3", "f1", 101, "Go"))
	local _, first = Rewound.observe(46, "s", "Go", 103)
	Rewound.observe(46, "s", "", 104)
	Rewound.observe(46, "s", "Go", 106, move("f5", "f1", 105, "Go"))
	local _, second = Rewound.observe(46, "s", "Go", 107)
	check("tree: the same words rewound twice are two prompts", first ~= nil and second ~= nil and first ~= second)
	check("tree: Undo names the second move", Rewound.undo(46) == "/simul-unrewind s f5 f1")
	check("tree: a send for the first one's prompt does not take the second", not Rewound.consumes(46, "Go", Rewound.key("Go", first)))
end

-- A move omp cannot return from (its `from` is a message of yours): the
-- prompt links, but Undo refuses before anything reaches omp.
do
	Rewound.observe(47, "s", "", 100)
	check("tree: a move with no way back still links its prompt", Rewound.observe(47, "s", "Go", 102, move("g2", "g1", 101, "Go", "none")) == "Go")
	local command, why = Rewound.undo(47)
	check("tree: its Undo refuses with why", command == nil and why ~= nil, why)
end

-- While a command you typed in omp runs (the feed's `shell`), Undo refuses
-- before anything reaches omp: Tern lists the agent as idle meanwhile.
do
	Rewound.observe(49, "s", "", 100)
	Rewound.observe(49, "s", "Go", 102, move("k2", "k1", 101, "Go"))
	Rewound.observe(49, "s", "Go", 103, nil, true)
	local command, why = Rewound.undo(49)
	check("tree: Undo waits for a command of yours", command == nil and why ~= nil, why)
	Rewound.observe(49, "s", "Go", 104, nil, false)
	check("tree: and goes once it ended", Rewound.undo(49) == "/simul-unrewind s k2 k1")
end

-- A move made before this window half first looked (a reload, a feed that
-- came back) is no rewind, even within ARM_S.
do
	Rewound.observe(48, "s", "Go", 101)
	check("tree: a move from before this half started is ignored", Rewound.observe(48, "s", "Go", 102, move("h2", "h1", 99.5, "Go")) == nil and not Rewound.armed(48))
end

T.done()
