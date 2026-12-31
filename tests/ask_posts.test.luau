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
local Transcript = require("../lib/transcript")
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

local KIT: any = { todo_nodes = function() end, tool_summary = function() return "file", "Reading" end }
local omp: any = { pane = 7, cwd = "/repo", state = "waiting_input", program = "omp" }
local function draw(who: any, form_context: boolean?, posts: any, items: any, omitted: number?, ui: any?): (any, any)
	local ctx: any = { now = NOW, ui = ui or {}, detail = { pane = 7, text = "joined", posts = posts, form_context = form_context,
		stream = { items = items, omitted = omitted or 0, whole = true } } }
	return U.div("work", VAskPosts.work(ctx, who, KIT), "work"), U.div("rest", VAskPosts.nodes(ctx, who, ctx.detail) or {}, "rest")
end
local function has(node: any, words: string): boolean
	return string.find(Fake.text(node) or "", words, 1, true) ~= nil
end

-- tests/feed-writer.test.ts supplies the live writer's actual JSON and the
-- entry omp saved. The card reads its posts and its stream independently.
local wire, entry = ...
if wire ~= nil then
	local json = require("./helpers/json")
	local value = json.decode(wire)
	local feed = assert(require("../lib/feed").validate(value, value.session_file))
	Transcript.parse(7, { json.decode(entry) }, nil, NOW)
	local posts = assert(Transcript.ask_posts(7))
	Transcript.adopt_feed(7, feed)
	local stream = assert(Transcript.stream(7))
	local work, rest = draw(omp, false, posts, stream.items, stream.omitted)
	check("the live stream leaves both blocks of the asking message to the form", #Fake.by_class(work, "ar-s-msg") == 0
		and #Fake.by_class(work, "ar-s-fold") == 1 and has(rest, "Checking the caller.") and has(rest, "Please approve the prompt"))
	T.done()
	return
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
	local said = {}
	for i, post in POSTS do
		said[i] = table.clone(post)
		said[i].said, said[i].message = true, "m" .. i
	end
	local out_post = { text = "The findings.", at = NOW - 300 }
	local function item(i)
		return { k = "text", text = POSTS[i].text, message = "m" .. i, block = 1 }
	end
	local call = { k = "call", id = "a", name = "read", started = 1, ended = 2 }
	local items = { item(1), call, item(2), call, item(3) }
	local work, rest = draw(omp, true, said, items)
	check("work: a form that says enough leaves every message to the work", has(work, "export.ts") and has(work, "One P2 remains.") and #rest.c == 0)
	work, rest = draw(omp, false, said, items)
	check("work: a form that says little keeps the message that asks, once", has(rest, "One P2 remains.") and not has(work, "One P2 remains.") and has(work, "48 cases") and #Fake.by_class(rest, "ar-aposts") == 0)
	local cell = table.clone(items)
	table.insert(cell, { k = "call", id = "e", name = "eval", started = 3 })
	work, rest = draw(omp, false, said, cell)
	check("work: also when a cell asked", has(rest, "One P2 remains.") and not has(work, "One P2 remains."))
	-- omp's feed can leave out the entry ids.
	local bare = {}
	for i, one in items do
		bare[i] = table.clone(one)
		bare[i].message = nil
	end
	work, rest = draw(omp, false, said, bare)
	check("work: the message that asks shows once when the feed names no entries", has(rest, "One P2 remains.") and not has(work, "One P2 remains."))
	work, rest = draw(omp, true, { said[1], out_post, said[3] }, { call, item(3) }, 31)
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

-- A question omp asks from a finished turn's reply: the card draws the reply
-- whole under the work, so the work leaves it out.
do
	local C = require("../lib/contracts")
	local Progress = require("../lib/progress")
	local call = { k = "call", id = "a", name = "read", started = 1, ended = 2 }
	local function say(text, message) return { k = "text", text = text, message = message, block = 1 } end
	local function work_of(text, items, earlier)
		local ctx: any = { now = NOW, ui = {}, detail = { pane = 7, text = text, earlier = earlier, stream = { items = items, omitted = 0, whole = true } } }
		return U.div("work", VAskPosts.work(ctx, omp, KIT), "work")
	end
	local function said(node) return #Fake.by_class(node, "ar-s-msg") end
	local reply = "Four issues wait.\n\n| Issue | Decision |\n|---|---|\n| a | b |"
	for name, id in { ["with entry ids"] = "m2", ["without"] = false } :: any do
		local work = work_of(reply, { say("I read them.", id and "m1" or nil), call, say(reply, id or nil) })
		check("closing question: the reply leaves the work, the text before it stays, " .. name, said(work) == 1 and has(work, "I read them.") and not has(work, "Four issues"))
	end
	local long = string.rep("Détail. ", 400) .. "The end."
	check("closing question: a reply the stream cut leaves the work", said(work_of(long, { say("Before."), call, say(Progress.clip(long, C.LIMIT.stream_text)) })) == 1)
	check("closing question: every block of the reply leaves the work", said(work_of("One.\nTwo.", { say("Before."), call, say("One."), { k = "text", text = "Two.", block = 2 } })) == 1)
	check("closing question: equal words in the step before stay", said(work_of("Done.", { say("Done."), call, say("Done.") })) == 1)
	check("closing question: a newest message that is not the reply stays", said(work_of(reply, { say(reply), call, say("Newer.") })) == 2)
	check("closing question: the work keeps the reply until the card has its text", said(work_of(nil, { say(reply) })) == 1)
	local work
	local function held(text, items, earlier, omitted)
		return VAskPosts.held(omp, { pane = 7, text = text, earlier = earlier, stream = { items = items, omitted = omitted or 0, whole = true } } :: any)
	end
	local steps = { say("Step."), call, say("First reply."), call, say("Step two."), say("Second reply.") }
	work = work_of("Second reply.", steps, { { text = "First reply." } })
	check("closing question: an earlier reply keeps its place in the work", said(work) == 3 and has(work, "First reply.") and not has(work, "Second reply."))
	check("closing question: the text under the work leaves that reply out", held("Second reply.", steps, { { text = "First reply." } })[1] == true)
	check("closing question: a reply the stream no longer has stays in the text", held("Second reply.", { steps[6] }, { { text = "First reply." } }, 5)[1] == nil)
	check("closing question: a cut reply stays in the text", held("Last.", { say("End."), say("Last.") }, { { text = "End.", cut = true } })[1] == nil)
	check("closing question: so does one that the stream cut", held("Last.", { say(Progress.clip(long, C.LIMIT.stream_text)), say("Last.") }, { { text = long } })[1] == nil)
	local dots = string.rep("x", C.LIMIT.stream_text - 1) .. "…"
	check("closing question: so does one that only looks cut", held("Last.", { say(dots), say("Last.") }, { { text = dots } })[1] == nil)
	check("closing question: so does one of several blocks", held("Last.", { say("[a][b]"), { k = "text", text = "[b]: https://example.com", block = 2 }, say("Last.") }, { { text = "[a][b]\n[b]: https://example.com" } })[1] == nil)
	check("closing question: the reply itself is no earlier one", held("Same.", { say("Step."), say("Same.") }, { { text = "Same." } })[1] == nil)
	check("no work over the question: the text keeps every reply",
		next(VAskPosts.held({ pane = 7, cwd = "/repo", state = "waiting_input", program = "claude" } :: any, { pane = 7, text = "Second reply.", earlier = { { text = "First reply." } }, stream = { items = steps, omitted = 0, whole = true } } :: any)) == nil)
	local head = string.rep("x", C.LIMIT.stream_text)
	local twins = { say(Progress.clip(head .. " A", C.LIMIT.stream_text)), say(Progress.clip(head .. " B", C.LIMIT.stream_text)) }
	twins[1].block, twins[2].block = nil, nil
	check("closing question: two cut blocks with one head both leave the work", said(work_of(head .. " A\n" .. head .. " B", twins)) == 0)
	twins[1].block, twins[2].block = 1, 2
	check("closing question: also when the feed numbers them", said(work_of(head .. " A\n" .. head .. " B", twins)) == 0)
	local one = string.sub(head, 2) .. "\nChecking again.\n" .. string.sub(head, 2) .. " more"
	work = work_of(one, { say("Checking again."), call, say(Progress.clip(one, C.LIMIT.stream_text)) })
	check("closing question: a first block that repeats a step's words leaves that step", said(work) == 1 and has(work, "Checking again."))
end

do
	local function assistant(id, content)
		return { type = "message", id = id, message = { role = "assistant", stopReason = "toolUse", content = content } }
	end
	local function text(words) return { type = "text", text = words } end
	local read = { type = "toolCall", name = "read", id = "r", arguments = { path = "a.ts" } }
	local ask = { type = "toolCall", name = "ask", id = "q", arguments = { html = "<form></form>" } }
	local function read_turn(entries)
		Transcript.parse(7, entries, nil, NOW)
		local posts, items = assert(Transcript.ask_posts(7)), assert(Transcript.stream(7)).items
		Transcript.forget(7)
		return posts, items
	end
	local function expand(posts, items, omitted)
		local ui = {}
		local work = draw(omp, true, posts, items, omitted, ui)
		local key = string.match(head_act(work) or "", "^stream%-toggle=(.*)$")
		Stream.toggle(ui, key)
		return draw(omp, true, posts, items, omitted, ui)
	end

	local posts, items = read_turn({
		assistant("a", { text("Same opening. Only the first mentions the budget.") }),
		assistant("b", { text("Same opening."), read }), assistant("c", { ask }),
	})
	local work = expand(posts, { items[2], items[3] }, 1)
	check("a retained message with the same opening does not hide the omitted message",
		has(work, "Only the first mentions the budget.") and #Fake.by_class(work, "ar-s-msg") == 1)

	local long = string.rep("Details. ", 250) .. "The final sentence survives."
	posts, items = read_turn({
		assistant("d", { text("Before the long post.") }), assistant("e", { text(long), read }),
		assistant("f", { text("After the call."), ask }),
	})
	work = expand(posts, items)
	check("the full long post opens in place before its call", #work.c == 4 and has(work.c[1], "Before the long post.")
		and has(work.c[2], "The final sentence survives.") and Fake.has_class(work.c[3], "ar-s-foldw")
		and has(work.c[4], "After the call.") and not has(work, "The rest is in the pane"))
	local old = { { k = "text", text = items[2].text }, items[3] }
	work = expand({ posts[2] }, old)
	check("a clipped block from an older writer leaves the full post available", has(work, "The final sentence survives."))
	work = expand({ posts[1] }, { { k = "text", text = posts[1].text } })
	check("equal text alone is not proof of identity for an older writer", #Fake.by_class(work, "ar-apost") == 1)

	-- Two posts with identical clipped text have separate folds, even if
	-- their full lengths and opening sentences are also the same.
	posts, items = read_turn({
		assistant("one", { text(long .. " Route A."), read }),
		assistant("two", { text(long .. " Route B."), ask }),
	})
	work = expand(posts, items)
	check("opening one clipped message shows its own ending, not the next one's", has(work, "Route A.")
		and not has(work, "Route B.") and #Fake.by_class(work, "ar-aposts") == 2)
	work = expand(posts, { items[3] }, 2)
	check("an omitted message survives an identical retained prefix", has(work, "Route A.") and not has(work, "Route B."))

	posts, items = read_turn({
		assistant("g", { text("A repeated line.") }),
		assistant("h", { text("A repeated line."), read, { type = "thinking", narration = true, thinking = "Second block." }, ask }),
	})
	local rest
	work, rest = draw(omp, false, posts, items)
	check("only the asking message's blocks leave the work, including one before a call",
		#work.c == 2 and has(work.c[1], "A repeated line.") and Fake.has_class(work.c[2], "ar-s-foldw")
		and not has(work, "Second block.") and has(rest, "A repeated line.\nSecond block."))
	work = draw(omp, true, posts, items)
	check("with form context, both blocks stay in order around the tool", #work.c == 4
		and has(work.c[2], "A repeated line.") and Fake.has_class(work.c[3], "ar-s-foldw") and has(work.c[4], "Second block."))
	work = expand({ posts[2] }, { items[3], items[4] }, 2)
	check("when the stream starts midway through a message, only the missing block folds",
		has(work.c[2], "A repeated line.") and not has(work.c[2], "Second block.") and has(work.c[4], "Second block."))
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
