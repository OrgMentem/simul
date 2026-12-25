--!nonstrict
-- Run with: luau tests/code.test.luau
-- Shell helpers for project runs and native Markdown options.

local Code = require("../lib/code")
local Fake = require("./helpers/fake_ui")
local U = require("../lib/ui")

U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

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
check("a cut keeps the native copy head and its folder but disables Run", cut.run == false and cut.cwd == "/repo" and cut.icons == true and cut.head == "always")

local path = "~/.omp/wt/simul-kit-sources/prototype/kit-sources/run"
local plain = "```text\n" .. path .. "\n```"
local runnable = "```sh\n" .. path .. "\n```"
check("a text fence with the launcher's path offers native Run without changing its command",
	U.md(plain, nil, "/repo").c[1].p.text == runnable)
check("a cut or unknown folder keeps the launcher copy-only",
	U.md(plain, nil, "/repo", true).c[1].p.text == plain and U.md(plain).c[1].p.text == plain)
check("only the eligible heads change across adjacent blocks, including an unlabeled fence",
	Code.path_runs(plain .. "\n~~~\n./check\n~~~~\n```json\n{}\n```")
		== runnable .. "\n~~~sh\n./check\n~~~~\n```json\n{}\n```")
check("quoted path blocks keep their quote markers and line endings",
	Code.path_runs("> ```plaintext\r\n> ../check\r\n> ```") == "> ```sh\r\n> ../check\r\n> ```")
local indented = "    ```text\n    ./example\n    ```\n\n"
check("an indented example does not hide the launcher after it", Code.path_runs(indented .. plain) == indented .. runnable)
for _, command in { "./tools/shots.sh --help", "~/@work/site/prototype/run", "../c++/check --port=8000 a,b host:1 ~/out ",
	"/opt/tools/check -v docs/guide" } do
	check("a path with plain arguments, or with @, offers Run: " .. command,
		Code.path_runs("```text\n" .. command .. "\n```") == "```sh\n" .. command .. "\n```")
end
for _, body in { "Some text", "git status", "/tmp/", "/tmp/ dir", "./run\n./next", "./run\n", "./run;id", "./run$(id)", "./run\targ", "./run | cat",
	"./run \"a b\"", "./run 'a'", "./run *.md", "./run a?", "./run > out", "./run && ./next", "./run #note", "./run $HOME", "./run a\\b",
	"./run [x]", "./run {a,b}", "./run !x", "./run `id`", "/usr/bin/ld: cannot find -lx", "./a=b c", "./run,x" } do
	local source = "```text\n" .. body .. "\n```"
	check("a nonliteral or multiline block stays text: " .. body, Code.path_runs(source) == source)
end
for _, source in { "````md\n" .. plain .. "\n````", "~~~\n" .. plain .. "\n~~~", "```text\n./run",
	"````text\n./run\n```", "```python\n./run\n```", "```text\n./run\n    ```\nsecond line\n```",
	"    ```text\n    ./run\n    ```" } do
	check("examples, non-shell languages and incomplete fences keep their source", Code.path_runs(source) == source)
end

local base = "/Users/me/proj"
check("relative image sources resolve under the agent's folder in Markdown and <img> tags",
	Code.paths("![a](docs/x.png) and ![b](./y.png \"t\")", base) == "![a](/Users/me/proj/docs/x.png) and ![b](/Users/me/proj/y.png \"t\")"
		and Code.paths('<img src="docs/a.png" alt="A">', base) == '<img src="/Users/me/proj/docs/a.png" alt="A">'
		and Code.paths("<IMG alt=x SRC=b.png>", base .. "/") == '<IMG alt=x SRC="/Users/me/proj/b.png">')
check("relative link paths resolve too, with their line, inline, around an image and as a definition",
	Code.paths("See [plan](dev/PLAN.md:12) and [![i](a.png)](docs/b.md#L3).", base)
		== "See [plan](/Users/me/proj/dev/PLAN.md:12) and [![i](/Users/me/proj/a.png)](/Users/me/proj/docs/b.md#L3)."
		and Code.paths("[guide]: docs/guide.md \"Guide\"", base) == "[guide]: /Users/me/proj/docs/guide.md \"Guide\"")
local kept = "![a](/abs.png) ![b](~/b.png) ![c](https://x.io/c.png) ![d](data:image/png;base64,AA) <img src='#top'>"
	.. " [e](#setup) [f](mailto:a@b.io)\n[Note]: see docs\n[^1]: a.md"
check("full paths, home paths, URLs, data URIs, anchors, prose and footnotes stay", Code.paths(kept, base) == kept)
local code = "```md\n![a](x.png)\n```\n`![b](y.png)` ![c](z.png) `[d](d.md)`"
check("fences and code spans keep their text; prose beside them resolves",
	Code.paths(code, base) == "```md\n![a](x.png)\n```\n`![b](y.png)` ![c](/Users/me/proj/z.png) `[d](d.md)`")
check("a folder with a space takes the angle form; no folder changes nothing",
	Code.paths("![a](x.png) [b](<y z.md>)", "/my dir") == "![a](</my dir/x.png>) [b](</my dir/y z.md>)"
		and Code.paths("![a](x.png)", nil) == "![a](x.png)" and Code.paths("![a](x.png)", "rel") == "![a](x.png)")
local untouched = {
	"> ```sh\n> echo '[a](x.md)'\n> ```",
	"````md\n```\n[a](x.md)\n```\n````",
	"> ~~~\n> [a](x.md)",
	"- ```sh\n  [a](x.md)\n\n  [b](y.md)\n  ```",
}
for i, sample in untouched do
	check("fenced code is not rewritten: sample " .. i, Code.paths(sample, base) == sample)
end
for i, sample in {
	"- ```sh\n  ls\n  ```\n[a](x.md)",
	"> ```\n> ls\n\n> [a](x.md)",
	"9. a\n   more\n10. b\n\n    See [a](x.md)",
	"1. s\n\n   ```sh\n   ls\n    ```\n\n   See [a](x.md)",
	"> - a\n>\n>     ```sh\n>     ls\n>     ```\n>\n> See [a](x.md)",
	"- a\n\n  ```sh\n  ls\n\nSee [a](x.md)",
	">     ```\n>\n> See [a](x.md)",
	"```python\ndef f():\n    \"\"\"Example:\n    ```\n    f()\n    ```\n    \"\"\"\n```\n\nSee [a](x.md)",
	"```yaml\nbody: |\n    ```sh\n    ls\n    ```\n```\n\nSee [a](x.md)",
} do
	check("prose after fenced code is rewritten: " .. i, Code.paths(sample, base) == (string.gsub(sample, "%(x%.md%)", "(/Users/me/proj/x.md)")))
end
local markers = string.rep("- ", 20000)
T.fast("thousands of list markers on one line read fast", 1, function()
	return Code.paths(markers .. "[a](x.md)", base) == markers .. "[a](/Users/me/proj/x.md)"
end)
check("a cut card still resolves its paths", U.md("[a](x.md)", nil, "/repo", true).c[1].p.text == "[a](/repo/x.md)")
check("a folder with a space, a parenthesis or a quote keeps each destination whole",
	Code.paths("[g]: d/x.md \"t\"", "/r/a b") == "[g]: </r/a b/d/x.md> \"t\""
		and Code.paths("[x](docs/a(1).md) [y](b.md)", "/r/a b") == "[x](</r/a b/docs/a(1).md>) [y](</r/a b/b.md>)"
		and Code.paths("[y](a.md \"t\")", "/r/a)b") == "[y](</r/a)b/a.md> \"t\")"
		and Code.paths("[y](<a c.md>) [z](d.md)", "/r/a>b") == "[y](</r/a%3Eb/a c.md>) [z](/r/a%3Eb/d.md)"
		and Code.paths("<img src=\"p.png\"> <img src='q.png'>", "/r/a\"b'c") == "<img src=\"/r/a%22b%27c/p.png\"> <img src='/r/a%22b%27c/q.png'>")
check("a destination with an open parenthesis, or none, stays as written",
	Code.paths("[x](docs/a(1 b) []( [z]() ](", base) == "[x](docs/a(1 b) []( [z]() ](")
for _, run in { "![", "](", "](<", "<img ", "![a](", "](a(", "> <img ", "](<a", "[a](b)", "]((" } do
	local long = string.rep(run, 65536 // #run)
	local from = os.clock()
	Code.pictures(long)
	Code.paths(long .. " ](x)", base)
	check("a long run of `" .. run .. "` takes no long time", os.clock() - from < 1, tostring(os.clock() - from))
end
check("the picture files of a text are its image paths, each once, without addresses, inline data and plain links",
	table.concat(Code.pictures("![a](/a.gif) ![b](</my dir/b.png> \"t\") ![a](/a.gif) [c](/c.md)\n<img alt=\"x\" src=\"/d.png\" width=\"4\"> <IMG SRC='~/e.png'>"
		.. " <img src=file:///f.png> ![g](https://x.io/g.png) <img src=\"data:image/png;base64,AA\"> ![h](#top) ![]()"), "|")
		== "/a.gif|/my dir/b.png|/d.png|~/e.png|file:///f.png")
do
	local card = U.md("<img src=\"docs/a.gif\" alt=\"A\">", nil, "/repo", true)
	check("a text with a picture holds a hidden link to its file, so a phone loads it; one without holds none",
		#card.c == 2 and card.c[2].p.class == "ar-pw" and card.c[2].c[1].p.spans[1].href == "/repo/docs/a.gif"
			and #U.md("See [a](/a.md) and ![b](https://x.io/b.png)", nil, "/repo", true).c == 1)
end

do
	local TEXT = "```sh\nls\n```\n![s](/s.png) `vec![vec![0; n]; m]`"
	local home = U.agent_md({ cwd = "/repo" } :: any, TEXT, "md", false)
	local away = U.agent_md({ cwd = "/repo", remote = { host = "server", state = "ready" } } :: any, TEXT, "md", false)
	check("Run stays with this machine's agents", home.c[1].p.cwd == "/repo" and home.c[1].p.run ~= false and away.c[1].p.run == false)
	check("the pictures of another host's agent are marked to hide, with no link that wakes one", away.p.class == "ar-md is-away" and #away.c == 1 and home.p.class == "ar-md" and #home.c == 2)
	check("its text and code stay as written, in its own folder", away.c[1].p.cwd == "/repo" and string.find(away.c[1].p.text, "`vec![vec![0; n]; m]`", 1, true) ~= nil)
end

local function all(list: { string }, pred: (string) -> boolean): boolean
	for _, s in list do
		if not pred(s) then return false end
	end
	return true
end
check("file_ref: a name with an extension and a separator or a position, as Tern's Markdown links one",
	all({ "src/a.rs", "keys.rs:12", "a.rs:10-20", "./b.md:3:7", "src/a.ts#L4", "~/x/b.md#L3-L9", "/abs/a.tar.gz", "round-2/contact-sheet.jpg" }, Code.file_ref))
check("file_ref: no file, a glob, a folder, a URL, numbers or a hidden name alone",
	all({ "ui.now", "and/or", "styles/*.css", "1.2/3.4", "round-2/", "https://a.io/x.md", "a b/c.md", "README.md", "src/.env", "" },
		function(s) return not Code.file_ref(s) end))
check("href: a relative path under the agent's folder, a full or ~ path and a URL as written, a % escaped",
	Code.href("a.rs:12", "/w") == "/w/a.rs:12" and Code.href("./b/c.md", "/w/") == "/w/b/c.md"
		and Code.href("/x/y.md", nil) == "/x/y.md" and Code.href("~/y.md", nil) == "~/y.md"
		and Code.href("https://a.io/x", nil) == "https://a.io/x" and Code.href("mailto:a@b.io", nil) == "mailto:a@b.io"
		and Code.href("100%/a.md", "/w") == "/w/100%25/a.md")
check("a # % or ? in the folder stays part of its name, in a link and an image; a position after the file stays",
	Code.href("docs/a.md#L3", "/me/c#/100%41?") == "/me/c%23/100%2541%3F/docs/a.md#L3"
		and Code.paths("[a](docs/a.md#L3) ![b](b.png)", "/me/c#/100%41?")
			== "[a](/me/c%23/100%2541%3F/docs/a.md#L3) ![b](/me/c%23/100%2541%3F/b.png)"
		and Code.href("/c#/a.md", "/c#") == "/c#/a.md" and Code.paths("[a](/c#/a.md)", "/c#") == "[a](/c#/a.md)")
check("href: none for an anchor, or a relative path with no folder to put it under",
	Code.href("#setup", "/w") == nil and Code.href("a.md", nil) == nil and Code.href("a.md", "rel") == nil and Code.href("", "/w") == nil)

T.done()
