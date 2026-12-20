--!nonstrict
-- Run with: luau tests/notes.test.luau
local Notes = require("../lib/notes")
local T = require("./helpers/check")
local check = T.check

-- The final sentence of the newest answer is the question.
local from, to = Notes.question("First sentence. Which one?")
check("the final question range ends at its last byte", from == 16 and to == 26)
local a, b = Notes.question("First sentence. Which one?  \n")
check("trailing space and line feed stay outside", a == 16 and b == 26)
local none = Notes.question("All done.")
check("a finished answer without a question stays unmarked", none == nil)

T.done()
