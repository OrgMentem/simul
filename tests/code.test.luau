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
check("an unclosed fence stays Markdown: a cut text never copies or runs half a command",
	Code.parts("Run this:\n\n```bash\nrm -rf build && make") == nil)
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
check("no folder, or a relative one: nothing runs", not Code.runs("sh", "ls", nil) and not Code.runs("sh", "ls", "repo"))
check("a tab would reach zsh as completion: copied only", not Code.command("printf 'a\tb'"))
check("control characters and blank code never run", not Code.command("echo \27[2J") and not Code.command("  \n ") and not Code.command("a\rb"))
check("lines run one after another", Code.command("cd src\nmake"))
check("code over RUN_MAX is copied only", not Code.command(string.rep("x", Code.RUN_MAX + 1)))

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

local TEXT = "Try:\n\n```bash\nmake test\n```\n\nThen:\n\n```json\n{}\n```"
local node = U.md(TEXT, "md", { copied = nil } :: any, "/repo")
local blocks = Fake.all(node, function(n) return Fake.has_class(n, "ar-code") end)
local first, second = acts(blocks[1]), acts(blocks[2])
check("each block has its icons: copy and run on bash, copy on json",
	#blocks == 2 and #first == 2 and string.match(first[1], "^code%-copy=") ~= nil and string.match(first[2], "^code%-run=") ~= nil
		and #second == 1 and string.match(second[1], "^code%-copy=") ~= nil)
local id = string.match(first[2], "^code%-run=(%x+)$")
local block = Code.find(id)
check("the click's id gives back the code and the folder", block ~= nil and block.code == "make test" and block.cwd == "/repo")
check("the same code in another folder is another block", string.match(acts(U.md(TEXT, "md", nil, "/other"))[1], "=(%x+)$") ~= string.match(first[1], "=(%x+)$"))
check("no folder: copy only", #acts(Fake.all(U.md(TEXT, "md", nil, nil), function(n) return Fake.has_class(n, "ar-code") end)[1]) == 1)

local waiting = U.md(TEXT, "md", { code_runs = { [id] = true } } :: any, "/repo")
local run = Fake.find(waiting, function(n) return n.p.key == "run" end)
check("a run on its way takes no click and its glyph breathes", run ~= nil and run.p.actions == nil and Fake.find(run, function(n) return Fake.has_class(n, "ar-wait") end) ~= nil)
local copy_id = string.match(first[1], "=(%x+)$")
local copied = U.md(TEXT, "md", { copied = { ["c" .. copy_id] = 1234 } } :: any, "/repo")
local copy = Fake.find(copied, function(n) return n.p.key == "copy" end)
check("a copy turns its glyph into a check that pops", copy ~= nil and copy.p.title == "Copied" and Fake.find(copy, function(n) return Fake.has_class(n, "ar-code-ok") end) ~= nil)

if failures > 0 then
	error(failures .. " checks failed")
end
print("all checks passed")
