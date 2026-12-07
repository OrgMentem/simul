--!strict
-- Run with: luau tests/update_notes.test.luau
local Notes = require("../lib/update_notes")
local T = require("./helpers/check")
local check = T.check

local changelog = [[
# Simul changelog

## Changes in 1.9.10
- **Older change.** This entry appears before the newest one.
- **Another older change.**

## Changes in 2.0.0
- **Future change.** This version is beyond the target.

## Changes in 1.10.0
- **Newest change.** More detail follows on this line
  and the next.
- **Second change.**

## Other notes
- **Do not show this.**

## Changes in 1.9.9
- **Already installed.**
]]

local function summaries(text: string, current: string, latest: string, max: number?): string
	return table.concat(Notes.summary(text, current, latest, max), " | ")
end

check("newest versions come first and the default limit is three",
	summaries(changelog, "1.9.9", "1.10.0") == "Newest change. | Second change. | Older change.")
check("only versions above current and through latest contribute bullets",
	summaries(changelog, "1.9.9", "1.10.0", 8) == "Newest change. | Second change. | Older change. | Another older change.")
check("an explicit limit retains the first bullet of the newest entry",
	summaries(changelog, "1.9.9", "1.10.0", 1) == "Newest change.")
check("a target patch compares numerically", summaries(changelog, "1.9.9", "1.9.10") == "Older change. | Another older change.")

local plain = "## Changes in 1.2.3\r\n- API 1.2.3 now works! More detail.\r\n- No punctuation"
check("plain bullets use the first sentence and keep its punctuation",
	summaries(plain, "1.2.2", "1.2.3") == "API 1.2.3 now works! | No punctuation")
local long = string.rep("é", 95)
check("a long plain bullet stops at 90 characters without splitting a character",
	summaries("## Changes in 1.2.3\n- " .. long, "1.2.2", "1.2.3") == string.rep("é", 90))
check("empty text has no summaries", #Notes.summary("", "1.2.2", "1.2.3") == 0)
check("text without a valid release heading has no summaries",
	#Notes.summary("## Changes in not.a.version\n- **Not a release.**\nGarbage", "1.2.2", "1.2.3") == 0)
check("an invalid current version has no range", #Notes.summary(changelog, "unknown", "1.10.0") == 0)
check("the installed version is excluded", #Notes.summary(changelog, "1.10.0", "1.10.0") == 0)

T.done()
