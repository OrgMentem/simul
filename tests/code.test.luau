--!nonstrict
-- Run with: luau tests/code.test.luau
-- Code blocks in agent text (lib/code.luau, lib/ui.luau `U.md`): which fences
-- become their own block, what runs, and the icons each block gets.

local Code = require("../lib/code")
local Fake = require("./helpers/fake_ui")
local U = require("../lib/ui")

U.use(Fake.ui)

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function codes(text: string): { any }
	local out = {}
	for _, part in Code.parts(text) or {} do
		if part.code ~= nil then
			table.insert(out, part)
		end
	end
	return out
end

-- Parts -----------------------------------------------------------------------------

check("no fence: one Markdown node, as before", Code.parts("Plain **text**.") == nil)
check("an unclosed fence stays Markdown: a text still being written never copies or runs half a command",
	Code.parts("Run this:\n\n```bash\nrm -rf build && make") == nil)
check("an unclosed outer fence keeps the complete example inside it inert",
	Code.parts("````md\n```bash\nrm -rf build\n```\nmore") == nil)
local heredoc = codes("```bash\ncat <<'EOF'\n    ```\nEOF\necho done\n```")
check("a fence line four spaces deeper than the opener is code (a here-document), not the close",
	#heredoc == 1 and heredoc[1].code == "cat <<'EOF'\n    ```\nEOF\necho done")
local shallow = codes(" ```sh\ncat <<'EOF'\n    ```\nEOF\n```")
check("the close is measured from the container, not the opener: a top-level line four deep is code",
	#shallow == 1 and shallow[1].code == "cat <<'EOF'\n   ```\nEOF")
check("a fence on a list marker's line stays Markdown with the example inside it",
	Code.parts("- ````text\n  ```sh\n  rm -rf build\n  ```\n  ````\n\nDone.") == nil)
local refs = Code.parts("See [the guide][guide].\n\n```sh\nls\n```\n\n[guide]: https://example.com\n[^1]: a note")
check("each Markdown part gets the text's reference definitions, not its footnotes",
	refs ~= nil and string.find(refs[1].md, "[guide]: https://example.com", 1, true) ~= nil and string.find(refs[1].md, "[^1]", 1, true) == nil)
local nested = codes("1. Install:\n   ```bash\n   npm ci\n     --prefer-offline\n   ```\n2. Next")
check("a fence under a list item counts, its indent taken off each line",
	#nested == 1 and nested[1].code == "npm ci\n  --prefer-offline" and nested[1].lang == "bash")
local long = codes("````md\n```bash\nnot a fence\n```\n````")
check("a longer fence holds a shorter one", #long == 1 and long[1].code == "```bash\nnot a fence\n```" and long[1].fence == "````md\n```bash\nnot a fence\n```\n````")
local tilde = codes("~~~SH\nls\n~~~")
check("a tilde fence counts; the language is lower case", #tilde == 1 and tilde[1].lang == "sh" and tilde[1].code == "ls")
local crlf = codes("```bash\r\necho hi\r\n```\r\n")
check("CR line ends leave the code", #crlf == 1 and crlf[1].code == "echo hi")

-- What runs -------------------------------------------------------------------------

check("a shell block of a known folder runs", Code.runs("bash", "make test", "/repo"))
check("other languages are copied only", not Code.runs("python", "print(1)", "/repo") and not Code.runs(nil, "ls", "/repo") and not Code.runs("console", "$ ls", "/repo"))
check("no folder, a relative one or one with a line end: nothing runs",
	not Code.runs("sh", "ls", nil) and not Code.runs("sh", "ls", "repo") and not Code.runs("sh", "ls", "/a\nb"))
check("a tab is pasted as text: it runs", Code.command("printf 'a\tb'"))
check("an escape would end the paste; other control characters and blank code never run",
	not Code.command("echo \27[201~ rm -rf x") and not Code.command("  \n ") and not Code.command("a\rb"))
check("lines run together", Code.command("cd src\nmake"))
check("a folder with a backslash never runs (fish would read it as an escape)", not Code.runs("sh", "ls", "/a\\b"))
check("only zsh and fish take the paste; bash may be 3.2",
	Code.pastes("zsh") and Code.pastes("-zsh") and Code.pastes("/opt/homebrew/bin/fish") and not Code.pastes("bash") and not Code.pastes(nil))
check("the paste enters the folder first, then the code, in one bracketed paste and Enter",
	Code.paste("/it's", "make\nmake test") == "\27[200~cd '/it'\\''s'\nmake\nmake test\27[201~\r")
local quotes = string.rep("\"", math.floor(Code.RUN_MAX / 2) + 10)
check("code whose JSON would not fit the outbox is copied only", Code.command(quotes) and not Code.runs("sh", quotes, "/repo"))

-- Icons -----------------------------------------------------------------------------

local function acts(node): { string }
	local out = {}
	Fake.walk(node, function(n)
		if n.p.actions ~= nil and n.p.actions.click ~= nil then
			table.insert(out, n.p.actions.click)
		end
	end)
	return out
end
local function blocks(node): { any }
	return Fake.all(node, function(n) return Fake.has_class(n, "ar-code") end)
end

-- A roster render as roster.luau runs it: Code.view gives the ctx its table.
local roster = {}
local function render_ctx(extra)
	local ctx = extra or {}
	Code.view(roster, ctx)
	return ctx
end
local AT = { pane = 7, cwd = "/repo" }
local TEXT = "Try:\n\n```bash\nmake test\n```\n\nThen:\n\n```json\n{}\n```"

local node = U.md(TEXT, "md", render_ctx(), AT)
local found = blocks(node)
local first, second = acts(found[1]), acts(found[2])
check("each block has its icons: copy and run on bash, copy on json",
	#found == 2 and #first == 2 and string.match(first[1], "^code%-copy=") ~= nil and string.match(first[2], "^code%-run=") ~= nil
		and #second == 1 and string.match(second[1], "^code%-copy=") ~= nil)
local pane, id = string.match(first[2], "^code%-run=(%d+):(%x+)$")
check("each icon's value leads with the agent's pane, as a double tap needs", pane == "7")
local block = Code.find(roster, id)
check("the click's id gives back the code, language and folder", block ~= nil and block.code == "make test" and block.lang == "bash" and block.cwd == "/repo")
U.md("```text\nmake test\n```", "md", render_ctx(), AT)
local after = Code.find(roster, id)
check("the same code as another language is another block: the bash block still runs",
	after ~= nil and after.lang == "bash")
U.md("nothing", "md", render_ctx(), AT)
check("an id older than the last two renders is gone", Code.find(roster, id) == nil)
check("the same code in another folder is another block",
	string.match(acts(U.md(TEXT, "md", render_ctx(), { pane = 7, cwd = "/other" }))[1], ":(%x+)$") ~= string.match(first[1], ":(%x+)$"))
check("no folder: copy only", #acts(blocks(U.md(TEXT, "md", render_ctx(), { pane = 7 }))[1]) == 1)
check("a text known to be cut keeps Tern's own blocks", #blocks(U.md(TEXT, "md", render_ctx(), AT, true)) == 0)
check("without a place for the code (no `at`): Tern's own blocks", #blocks(U.md(TEXT, "md", render_ctx(), nil)) == 0)

local id_now = string.match(acts(U.md(TEXT, "md", render_ctx(), AT))[2], ":(%x+)$")
local wait_ctx = render_ctx()
wait_ctx.code_runs = { [id_now] = true }
local waiting = U.md(TEXT, "md", wait_ctx, AT)
local run = Fake.find(waiting, function(n) return n.p.key == "run" end)
check("a run on its way takes no click and its glyph breathes", run ~= nil and run.p.actions == nil and Fake.find(run, function(n) return Fake.has_class(n, "ar-wait") end) ~= nil)
local copied = U.md(TEXT, "md", render_ctx({ copied = { ["c" .. string.match(first[1], ":(%x+)$")] = 1234 } }), AT)
local copy = Fake.find(copied, function(n) return n.p.key == "copy" end)
check("a copy turns its glyph into a check that pops", copy ~= nil and copy.p.title == "Copied" and Fake.find(copy, function(n) return Fake.has_class(n, "ar-code-ok") end) ~= nil)

if failures > 0 then
	error(failures .. " checks failed")
end
print("all checks passed")
