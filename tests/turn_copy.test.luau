--!strict
-- Run with: luau tests/turn_copy.test.luau
-- What a hold menu copies of a turn (lib/turn_copy.luau): the prompt's own
-- words without a sender's prefix, a cut prompt said to be cut, your
-- answers with an empty one named, and the turn as Markdown.
local C = require("../lib/contracts")
local TurnCopy = require("../lib/turn_copy")
local T = require("./helpers/check")
local check = T.check

local streams: { [number]: C.Stream } = {
	[1] = { items = {}, omitted = 0, whole = true, prompt = "[ops session] check the build" },
	[2] = { items = {}, omitted = 0, whole = true, prompt = string.rep("x", C.LIMIT.prompt - 1) .. "…",
		answers = { { question = "Which?", answer = "A" }, { question = "Why?", answer = "  " } } },
	[3] = { items = {}, omitted = 0, whole = true, prompt = "   " },
}
TurnCopy.from_stream(function(pane: number): C.Stream? return streams[pane] end)

local body, whole = TurnCopy.prompt(1)
check("a prompt with a sender's prefix copies its words alone, whole", body == "check the build" and whole == true, body)
local _, cut = TurnCopy.prompt(2)
check("a prompt at the cut says it is not whole", cut == false)
check("a blank prompt copies nothing, and no menu offers it", TurnCopy.prompt(3) == nil and (TurnCopy.has(3)) == false)
check("answers: each question over its answer, an empty one named",
	TurnCopy.answers(2) == "Which?\nA\n\nWhy?\n(No answer)", TurnCopy.answers(2))
check("no answers, nothing", TurnCopy.answers(1) == nil and select(2, TurnCopy.has(1)) == false and select(2, TurnCopy.has(2)) == true)
check("the turn: prompt, answers, response as Markdown",
	TurnCopy.turn("p", "q\na", "r") == "## Prompt\n\np\n\n## Answers\n\nq\na\n\n## Response\n\nr"
		and TurnCopy.turn("p", nil, "r") == "## Prompt\n\np\n\n## Response\n\nr")

T.done()
