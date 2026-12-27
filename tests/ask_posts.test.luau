--!nonstrict
-- Run with: luau tests/ask_posts.test.luau
-- lib/v_ask_posts.luau: the agent's text before an open ask folds to one
-- line (its count and the newest post's first sentence) and opens to its
-- posts; an ask whose form says little keeps its own message open. And
-- lib/form.luau `Form.has_context`, which tells the two apart.
local Fake = require("./helpers/fake_ui")
local Form = require("../lib/form")
local VAskPosts = require("../lib/v_ask_posts")
local Stream = require("../lib/v_stream")
local U = require("../lib/ui")
U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local NOW = 10000
local agent = { pane = 7, cwd = "/repo" }
local POSTS = {
	{ text = "I read `export.ts`. The size lives only in the page state.", at = NOW - 1500 },
	{ text = "**The tests pass:** 48 cases. The ZIP matches.", at = NOW - 900 },
	{ text = "## Gate 5\n\nThe round-4 fault is fixed. One P2 remains.", at = NOW - 120, own = true },
}

local function render(ui: any, form_context: boolean?, posts: any?): any
	local ctx = { now = NOW, ui = ui, detail = { pane = 7, text = "joined", posts = posts or POSTS, form_context = form_context } }
	local nodes = VAskPosts.nodes(ctx, agent, ctx.detail)
	return if nodes == nil then nil else U.div("root", nodes, "root")
end

local function head_act(root: any): string?
	local head = Fake.by_class(root, "ar-aposts-h")[1]
	return if head ~= nil then Fake.act(head) else nil
end

-- A form that says enough: all three posts fold, the newest leads.
local ui = { folds = nil }
local closed = render(ui, true)
local count = Fake.by_class(closed, "ar-aposts-n")[1]
local lead = Fake.by_class(closed, "ar-aposts-lead")[1]
check("context form: the fold leads with the newest post's first sentence of prose, past its heading",
	lead ~= nil and Fake.text(lead) == "The round-4 fault is fixed.", lead and Fake.text(lead))
check("context form: no post shows while it is closed", #Fake.by_class(closed, "ar-apost") == 0)

-- A tap opens it: each post under its time, the newest last.
Stream.toggle(ui, string.match(head_act(closed) or "", "^stream%-toggle=(.*)$"))
local opened = render(ui, true)
local posts = Fake.by_class(opened, "ar-apost")
local times = Fake.by_class(opened, "ar-aposts-at")
check("opened: all three posts show, oldest first", #posts == 3 and string.find(Fake.text(posts[1]), "export.ts", 1, true) ~= nil
	and string.find(Fake.text(posts[3]), "round-4 fault", 1, true) ~= nil, #posts)
check("opened: each post shows its time", #times == 3 and Fake.text(times[1]) == "25m ago" and Fake.text(times[3]) == "2m ago",
	times[1] and Fake.text(times[1]))
check("opened: the lead goes, the count stays", #Fake.by_class(opened, "ar-aposts-lead") == 0 and #Fake.by_class(opened, "ar-aposts-n") == 1)
Stream.toggle(ui, string.match(head_act(opened) or "", "^stream%-toggle=(.*)$"))
check("a second tap closes it", #Fake.by_class(render(ui, true), "ar-apost") == 0)

-- A new post is a new fold: one opened for the last ask does not stay open.
Stream.toggle(ui, string.match(head_act(closed) or "", "^stream%-toggle=(.*)$"))
local more = table.clone(POSTS)
table.insert(more, 3, { text = "A later note.", at = NOW - 300 })
check("a new post starts the fold closed", #Fake.by_class(render(ui, true, more), "ar-apost") == 0)

-- A form that says little (or no html): the ask's own message stays open
-- under the fold of the posts before it.
local plain = render({}, false)
local n = Fake.by_class(plain, "ar-aposts-n")[1]
check("plain form: the fold holds the posts before the ask's own message", n ~= nil and Fake.text(n) == "2 messages", n and Fake.text(n))
check("plain form: the fold leads with the newest folded post",
	Fake.text(Fake.by_class(plain, "ar-aposts-lead")[1]) == "The tests pass: 48 cases.")
check("plain form: the ask's own message shows whole after the fold",
	string.find(Fake.text(plain), "One P2 remains.", 1, true) ~= nil and #Fake.by_class(plain, "ar-apost") == 0)
local alone = render({}, nil, { POSTS[3] })
check("plain form, no posts before: only the message, no fold",
	alone ~= nil and #Fake.by_class(alone, "ar-aposts") == 0 and string.find(Fake.text(alone), "round-4 fault", 1, true) ~= nil)
local textless = render({}, false, { POSTS[1] })
check("an ask with no text of its own folds the posts before it",
	Fake.text(Fake.by_class(textless, "ar-aposts-n")[1]) == "1 message" and string.find(Fake.text(textless), "page state", 1, true) == nil)
check("no posts: the card draws the joined text itself", render({}, true, {}) == nil)

-- With the conversation in the card the turn's work stands over the question.
do
	local KIT: any = { todo_nodes = function() end, tool_summary = function() return "file", "Reading" end }
	local omp: any = { pane = 7, cwd = "/repo", state = "waiting_input", program = "omp" }
	local said = {}
	for i, post in POSTS do said[i] = table.clone(post); said[i].said = true end
	local out_post = { text = "The findings.", at = NOW - 300 }
	local function draw(who: any, form_context: boolean?, posts: any, items: any, omitted: number?): (any, any)
		local ctx: any = { now = NOW, ui = {}, detail = { pane = 7, text = "joined", posts = posts, form_context = form_context,
			stream = { items = items, omitted = omitted or 0, whole = true } } }
		return U.div("work", VAskPosts.work(ctx, who, KIT), "work"), U.div("rest", VAskPosts.nodes(ctx, who, ctx.detail) or {}, "rest")
	end
	local function has(node: any, words: string): boolean
		return string.find(Fake.text(node) or "", words, 1, true) ~= nil
	end
	local call = { k = "call", id = "a", name = "read", started = 1, ended = 2 }
	local items = { { k = "text", text = POSTS[1].text }, call, { k = "text", text = POSTS[2].text }, call, { k = "text", text = POSTS[3].text } }
	local work, rest = draw(omp, true, said, items)
	check("work: a form that says enough leaves every message to the work", has(work, "export.ts") and has(work, "One P2 remains.") and #rest.c == 0)
	work, rest = draw(omp, false, said, items)
	check("work: a form that says little keeps the message that asks, once", has(rest, "One P2 remains.") and not has(work, "One P2 remains.") and has(work, "48 cases") and #Fake.by_class(rest, "ar-aposts") == 0)
	local cell = table.clone(items)
	table.insert(cell, { k = "call", id = "e", name = "eval", started = 3 })
	work, rest = draw(omp, false, said, cell)
	check("work: also when a cell asked", has(rest, "One P2 remains.") and not has(work, "One P2 remains."))
	work, rest = draw(omp, true, { said[1], out_post, said[3] }, { call, { k = "text", text = POSTS[3].text } }, 31)
	check("work: a message older than the stream folds at its start", work.c[1].p.key == "earlier" and Fake.has_class(work.c[2], "ar-aposts") and has(work.c[2], "1 message"))
	check("work: an out:// post stays with the question", #Fake.by_class(rest, "ar-aposts") == 1 and has(rest, "The findings.") and not has(work, "The findings."))
	for name, who in { ["another program"] = { program = "claude", state = "waiting_input" }, ["a host without conversations"] = { program = "omp", state = "waiting_input", remote = { state = "ready" } } } :: any do
		who.pane, who.cwd = 7, "/repo"
		work, rest = draw(who, true, said, items)
		check("work: none for " .. name .. ", whose messages keep their fold", #work.c == 0 and has(rest, "3 messages"))
	end
	work, rest = draw(omp, true, said, {})
	check("work: none before the stream is read", #work.c == 0 and has(rest, "3 messages"))
end

-- The lead's Markdown.
check("lead: list marker, link and code ticks go", VAskPosts.lead("\n- See [the notes](docs/a.md) in `b.md`. More.") == "See the notes in b.md.")
check("lead: a fence and a table row are skipped", VAskPosts.lead("```sh\nls\n```\n| a | b |\nThe run passed. Next.") == "The run passed.")
check("lead: a heading stands in when no prose follows", VAskPosts.lead("## The `gate` result\n\n| a |") == "The gate result")
check("lead: a version number does not end the sentence", VAskPosts.lead("Tag 0.364.0 is out. Next.") == "Tag 0.364.0 is out.")
check("lead: a huge line is cut with an ellipsis", #VAskPosts.lead(string.rep("é", 400)) <= 280
	and string.sub(VAskPosts.lead(string.rep("é", 400)), -3) == "…" and utf8.len(VAskPosts.lead(string.rep("é", 400))) ~= nil)

-- Form.has_context.
local function ctx_of(html: string): boolean
	return Form.has_context(Form.parse(html) :: any)
end
local RADIO = '<label><input type="radio" name="a" value="x" checked> Keep</label><label><input type="radio" name="a" value="y"> Drop</label>'
check("has_context: questions alone say nothing", not ctx_of("<form><fieldset><legend>Which spine?</legend>" .. RADIO .. "</fieldset></form>"))
check("has_context: a short line does not count", not ctx_of("<form><p>Pick one.</p>" .. RADIO .. "</form>"))
check("has_context: a sentence of context counts", ctx_of("<form><p>Sessions live in memory and are lost on restart.</p>" .. RADIO .. "</form>"))
check("has_context: a table counts", ctx_of("<form><table><tr><th>P1</th></tr><tr><td>0</td></tr></table>" .. RADIO .. "</form>"))
check("has_context: a pre counts", ctx_of("<form><pre>a</pre>" .. RADIO .. "</form>"))

T.done()
