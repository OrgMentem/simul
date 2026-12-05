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
	check("an edit in the pane ends it", Rewound.observe(1, "s2", "Fix the parser now", 118) == nil)
	check("it does not come back with the same text", Rewound.observe(1, "s2", "Fix the parser", 121) == nil)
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

-- The card's own Edit & resend: the text shows at once, omp's words win
-- once its composer shows them, and the session change keeps it.
do
	Rewound.observe(4, "a", "", 100)
	Rewound.arm(4, "Rename the module", 101)
	check("the armed text shows before omp's composer does", Rewound.observe(4, "a", "", 102) == "Rename the module")
	check("the session change keeps the armed text", Rewound.observe(4, "b", nil, 103) == "Rename the module")
	check("omp's composer text wins", Rewound.observe(4, "b", "Rename the module ", 104) == "Rename the module ")
	check("then it is linked as a pane rewind is", Rewound.observe(4, "b", "", 107) == nil)

	Rewound.observe(5, "a", "", 100)
	Rewound.arm(5, "Try again", 101)
	check("an omp that never shows it ends the wait", Rewound.observe(5, "a", "", 101 + Rewound.ARM_S + 1) == nil)

	Rewound.observe(6, "a", "", 100)
	Rewound.arm(6, "Try again", 101)
	Rewound.forget(6)
	check("a send from the card ends it", Rewound.held(6) == nil and Rewound.observe(6, "a", nil, 102) == nil)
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
end

T.done()
