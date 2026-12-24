--!nonstrict
-- Run with: luau tests/md_directives.test.luau
-- omp's `:::` directives in the Markdown Tern's `md` node draws.

local D = require("../lib/md_directives")
local T = require("./helpers/check")
local check = T.check

local function same(name: string, got: string, want: string)
	check(name, got == want, "\n--- got\n" .. got .. "\n--- want\n" .. want)
end

local plain = "No blocks here.\n\n- a list\n"
check("text with no colons is returned as is", D.tern(plain) == plain)

same("a callout becomes an alert quote led by its label, apart from the lines around it",
	D.tern("Before.\n:::insight\nThe download only works around a gap.\nomp updates often.\n:::\nAfter."),
	"Before.\n\n> [!TIP]\n> **Insight**\n> The download only works around a gap.\n> omp updates often.\n\nAfter.")

same("a callout title replaces the label; a blank body line stays in the quote; aliases map",
	D.tern(":::warn Careful now\none\n\ntwo\n:::"),
	"> [!WARNING]\n> **Careful now**\n> one\n>\n> two\n")

same("a fold shows its bracketed title in bold and its body open; with no title, its label",
	D.tern(":::details [Logs]\nline\n:::\n:::fold\nmore\n:::"),
	"**Logs**\n\nline\n\n**Details**\n\nmore\n")

same("cards with nested cards keep each title in bold and the body as Markdown",
	D.tern("::::cards\n:::card A. Ask omp\nAn `omp discover --json` command.\n:::\n:::card B. Keep it\nNo change.\n:::\n::::\nEnd."),
	"**A. Ask omp**\n\nAn `omp discover --json` command.\n\n**B. Keep it**\n\nNo change.\n\n\nEnd.")

same("a callout inside a tab is quoted; same-length closers close the innermost block first",
	D.tern(":::tabs\n:::tab Zsh\n:::note\nx\n:::\n:::\n:::"),
	"**Zsh**\n\n> [!NOTE]\n> **Note**\n> x\n\n\n")

same("a steps block drops its colon lines and keeps the list",
	D.tern(":::steps\n- ✓ ran tests\n- ○ release\n:::"),
	"- ✓ ran tests\n- ○ release\n")

local fenced = "```md\n:::note\nnot a block\n:::\n```"
check("colon lines inside a fence stay code", D.tern(fenced) == fenced)

same("a fence inside a block hides its colon lines from the block's end",
	D.tern(":::note\n~~~\n:::\n~~~\nafter\n:::"),
	"> [!NOTE]\n> **Note**\n> ~~~\n> :::\n> ~~~\n> after\n")

local unknown = ":::spoiler\nhidden\n:::"
check("a name omp does not know stays text", D.tern(unknown) == unknown)
local glued = ":::note:x\nbody\n:::"
check("a name followed by other than a space or bracket stays text", D.tern(glued) == glued)
local deep = "    :::note\n    code\n    :::"
check("an opening line indented four spaces stays text", D.tern(deep) == deep)

same("an unclosed block (still streaming) takes the text to its end",
	D.tern("Intro\n\n:::caution\nhalf a sent"),
	"Intro\n\n> [!CAUTION]\n> **Caution**\n> half a sent\n")

same("a list item's block keeps the item's indent",
	D.tern("- item\n  :::tip\n  inside\n  :::"),
	"- item\n\n  > [!TIP]\n  > **Tip**\n  > inside\n")

local function quoted(levels)
	local out = D.tern(string.rep(":::note\n", levels) .. "deep")
	return select(2, string.gsub(out, "%[!NOTE%]", "")), select(2, string.gsub(out, ":::note", ""))
end
local five, kept = quoted(5)
check("five nested blocks, the last one unclosed, all convert", five == 5 and kept == 0)
local drawn, left = quoted(200)
check("openers nested past the limit stay text", drawn == 8 and left == 192)

-- A long run of spaces inside a title costs one pass, not one per space.
local spaces = string.rep(" ", 32000)
local from = os.clock()
check("a title with a long run of spaces is trimmed and reads fast",
	D.tern(":::note  [ a" .. spaces .. "b ]  \nx") == "> [!NOTE]\n> **a" .. spaces .. "b**\n> x\n" and os.clock() - from < 0.5)

T.done()
