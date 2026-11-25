--!nonstrict
-- Run with: luau tests/code.test.luau
-- Shell helpers for project runs and native Markdown options.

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

check("project runs require an absolute folder without control characters or backslashes",
	Code.folder("/repo") and not Code.folder(nil) and not Code.folder("repo")
		and not Code.folder("/a\nb") and not Code.folder("/a\\b"))
check("project commands reject tabs because the shell treats them as completion", not Code.command("printf 'a\tb'"))
check("control characters, blank code and a trailing backslash never run",
	not Code.command("echo \27[2J") and not Code.command("  \n ") and not Code.command("a\rb") and not Code.command("make \\"))
check("lines run together", Code.command("cd src\nmake"))
check("commands must fit the outbox", not Code.command(string.rep("x", Code.RUN_MAX + 1)))
check("zsh, bash and fish take a run; another shell none",
	Code.shell("zsh") == "zsh" and Code.shell("-zsh") == "zsh" and Code.shell("/bin/bash") == "bash"
		and Code.shell("/opt/homebrew/bin/fish") == "fish" and Code.shell("nu") == nil and Code.shell(nil) == nil)
check("the run enters the folder with the shell's own cd (zsh: no chpwd hooks) and runs the code as a group only after it",
	Code.paste("zsh", "/it's", "make\nmake test") == "builtin cd -q -- '/it'\\''s' && {\nmake\nmake test\n}\r"
		and Code.paste("bash", "/a", "ls") == "builtin cd -- '/a' && {\nls\n}\r"
		and Code.paste("fish", "/a", "ls") == "builtin cd '/a'; and begin\nls\nend\r")

local text = "[guide]: https://example.com\n\n```sh\npwd\n```\n\nSee [guide].\n\n```json\n{}\n```"
local node = U.md(text, "body", "/repo")
local md = node.c[1]
check("one native Markdown node keeps the full source and the keyed wrapper",
	node.p.key == "body" and #node.c == 1 and md.k == "md" and md.p.text == text)
check("the native head always shows icons and uses the supplied folder",
	md.p.icons == true and md.p.head == "always" and md.p.cwd == "/repo" and md.p.run ~= false)
for _, cwd in { "", "relative", "~" } do
	local p = U.md(text, nil, cwd).c[1].p
	check("an unusable folder never falls back to the pane: " .. cwd, p.run == false and p.cwd == nil)
end
local no_cwd = U.md(text).c[1].p
check("no folder keeps the native copy head but disables Run",
	no_cwd.run == false and no_cwd.cwd == nil and no_cwd.icons == true and no_cwd.head == "always")
local cut = U.md(text, nil, "/repo", true).c[1].p
check("a cut keeps the native copy head but disables Run", cut.run == false and cut.cwd == nil and cut.icons == true and cut.head == "always")

if failures > 0 then
	error(failures .. " checks failed")
end
print("all checks passed")
