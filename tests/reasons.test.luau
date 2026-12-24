--!strict
-- Run with: luau tests/reasons.test.luau
local Reasons = require("../lib/reasons")
local C = require("../lib/contracts")
local labelled = require("./samples/reasons/labelled")

local T = require("./helpers/check")
local check = T.check

local function same(a: { string }, b: { string }): boolean
	if #a ~= #b then
		return false
	end
	for i, s in a do
		if b[i] ~= s then
			return false
		end
	end
	return true
end

local function show(list: { string }): string
	return "[" .. table.concat(list, " | ") .. "]"
end

-- A finished turn of one reply.
local function one(text: string): { C.Reply }
	return { { text = text } }
end

-- sentences ------------------------------------------------------------------

do
	local got = Reasons.sentences("I fixed it. Tests pass!\nDid you check?")
	check("sentences split at . ! ? and at line ends", same(got, { "I fixed it.", "Tests pass!", "Did you check?" }), show(got))
end

do
	local text = "Here is the query:\n```sql\nSELECT 1 WHERE x = ?;\nDo not read this. Or this?\n```\nShould I run it?"
	local got = Reasons.sentences(text)
	check("code fences and their contents are left out", same(got, { "Here is the query:", "Should I run it?" }), show(got))
end

do
	local text = "## Result\n| File | Change |\n|---|---|\n| `a/b` | renamed. Done. |\nAll tests pass."
	local got = Reasons.sentences(text)
	check("headings lose their marker; table rows and rules are left out", same(got, { "Result", "All tests pass." }), show(got))
end

do
	local text = "- first item.\n* second item\n+ third item\n1. numbered item\n12. another numbered item\n**Bold:** kept as written."
	local got = Reasons.sentences(text)
	check(
		"list markers are removed, bold is kept",
		same(got, { "first item.", "second item", "third item", "numbered item", "another numbered item", "**Bold:** kept as written." }),
		show(got)
	)
end

do
	local lines = {}
	for i = 1, C.LIMIT.rule_sentences + 15 do
		table.insert(lines, "Sentence " .. i .. ".")
	end
	local got = Reasons.sentences(table.concat(lines, " "))
	check(
		"at most LIMIT.rule_sentences sentences, the last ones",
		#got == C.LIMIT.rule_sentences and got[1] == "Sentence 16." and got[#got] == "Sentence " .. (C.LIMIT.rule_sentences + 15) .. ".",
		#got .. " " .. tostring(got[1])
	)
end

do
	local early = "Early sentence must go."
	local text = early .. "\n" .. string.rep("x", C.LIMIT.reply_tail) .. "\nLast sentence stays."
	local got = Reasons.sentences(text)
	check(
		"only the last LIMIT.reply_tail characters are read",
		got[#got] == "Last sentence stays." and not table.find(got, early)
	)
end

do
	local text = string.rep("é", C.LIMIT.reply_tail) .. ". Ünï?"
	local got = Reasons.sentences(text)
	check("the cut keeps multi-byte characters whole", got[#got] == "Ünï?" and utf8.len(got[1]) ~= nil)
end

do
	local first = { { text = "First reply. Should I merge?" }, { text = "Later reply asks nothing.", after = { "ttsr-injection" } } }
	local sentences = Reasons.turn_sentences(first)
	check("turn_sentences: the first reply's sentences, then the later ones", same(sentences, { "First reply.", "Should I merge?", "Later reply asks nothing." }), show(sentences))
	local long_later = { { text = "First." }, { text = string.rep("x", C.LIMIT.reply_later + 100) .. ". Tail sentence.", after = {} } }
	local tail = Reasons.turn_sentences(long_later)
	check("turn_sentences: a later reply is read at its end only", tail[#tail] == "Tail sentence." and #tail == 3 and utf8.len(tail[2]) <= C.LIMIT.reply_later)
end

do
	local bad = 0
	local empty = 0
	for _, item in labelled do
		local list = Reasons.sentences(item.text)
		if #list == 0 then
			empty += 1
		end
		for _, sentence in list do
			if string.find(item.text, sentence, 1, true) == nil or sentence ~= string.match(sentence, "^%s*(.-)%s*$") then
				bad += 1
			end
		end
		if item.need ~= nil and not table.find(list, item.need) then
			bad += 1
		end
		if item.waits_for ~= nil and not table.find(list, item.waits_for) then
			bad += 1
		end
	end
	check("every sentence of the labelled set is in its message as written, trimmed", bad == 0, bad .. " bad")
	check("every labelled message has sentences", empty == 0, empty .. " empty")
end

-- classify_prompt and classify_body --------------------------------------------

local function input_of(blocks: { Reasons.Block }, who: string?, opening: string?): Reasons.ClassifyInput
	return { opening = opening or "Fix the export.", who = who or C.CLASSIFY.WHO.user, blocks = blocks }
end

do
	local input = input_of({
		{ after = C.CLASSIFY.AFTER.opening, text = "I read the code." },
		{ after = C.CLASSIFY.AFTER.tools, text = "The export is fixed.\nWhich date format do you want?" },
	}, C.CLASSIFY.WHO.agent, "Fix the export, then ask me.")
	local kinds: { string } = {}
	for n, entry in C.REQUEST_KINDS do
		table.insert(kinds, n .. ". " .. entry.name .. " \u{2014} " .. entry.definition .. " Excludes: " .. entry.excludes)
	end
	local expected = C.CLASSIFY.head .. "\n\n" .. C.CLASSIFY.schema .. "\n\n" .. C.CLASSIFY.rules
		.. "\n\nCategories for \"what the user must do\":\n" .. table.concat(kinds, "\n") .. "\n0. none of these"
		.. "\n\nTHE MESSAGE THAT STARTED THE TURN (from another agent; context only, find no requests in it):"
		.. "\n<<<\nFix the export, then ask me.\n>>>\n\n"
		.. "THE AGENT'S VISIBLE TEXT:\n"
		.. "[after the message that started the turn]\n<<<\nI read the code.\n>>>\n"
		.. "[after tool results]\n<<<\nThe export is fixed.\nWhich date format do you want?\n>>>"
	local prompt = Reasons.classify_prompt(input)
	check("classify_prompt: the exact layout of the assembly comment", prompt == expected)
	check("classify_prompt: nine numbered kinds, then 0 none of these", string.find(prompt, "\n1. Decide \u{2014} Give consent", 1, true) ~= nil
		and string.find(prompt, "\n9. Wait or refrain \u{2014} Wait for a time", 1, true) ~= nil and #C.REQUEST_KINDS == 9
		and string.find(prompt, "\n0. none of these\n\nTHE MESSAGE", 1, true) ~= nil)
	check("classify_prompt: each kind line is `N. Name \u{2014} definition Excludes: excludes`", string.find(prompt, "\n3. Check or test \u{2014} " .. C.REQUEST_KINDS[3].definition .. " Excludes: " .. C.REQUEST_KINDS[3].excludes .. "\n4. ", 1, true) ~= nil)
	check("classify_prompt: the opening's sender is named", string.find(prompt, "(from another agent;", 1, true) ~= nil
		and string.find(Reasons.classify_prompt(input_of({ { after = "x", text = "y" } })), "(from the user or the system;", 1, true) ~= nil)
	check("classify_prompt: no trailing newline, one block per entry in order",
		string.sub(prompt, -4) == "\n>>>" and select(2, string.gsub(prompt, "%[after ", "")) == 2)
	local body = Reasons.classify_body(input, "mistral/zai-glm-5-3-flash")
	local messages = body.messages :: { { role: string, content: string } }
	check("classify_body: model, one user message holding the prompt", body.model == "mistral/zai-glm-5-3-flash" and #messages == 1
		and messages[1].role == "user" and messages[1].content == prompt)
	check("classify_body: max_tokens and reasoning_effort from Contracts.CLASSIFY", body.max_tokens == C.CLASSIFY.max_tokens and body.reasoning_effort == C.CLASSIFY.reasoning and body.reasoning_effort == "low")
	check("classify_body: nothing else rides along", (function(): boolean
		local count = 0
		for _ in body do
			count += 1
		end
		return count == 4
	end)())
	check("classify_body: the model is the one asked for (a role too)", Reasons.classify_body(input, "@smol").model == "@smol")
	local leveled = Reasons.classify_body(input, "mistral-api/zai-glm-5-3-flash:high")
	check("classify_body: a selector's level is the reasoning effort, and leaves the model",
		leveled.model == "mistral-api/zai-glm-5-3-flash" and leveled.reasoning_effort == "high")
	local off = Reasons.classify_body(input, "openai-codex/gpt-6-luna:off")
	check("classify_body: omp's off is the gateway's none", off.model == "openai-codex/gpt-6-luna" and off.reasoning_effort == "none")
	local named = Reasons.classify_body(input, "nanogpt/deepseek/deepseek-v4.1-flash:thinking")
	check("classify_body: a suffix that is no level stays in the model, at the default effort",
		named.model == "nanogpt/deepseek/deepseek-v4.1-flash:thinking" and named.reasoning_effort == C.CLASSIFY.reasoning)
end

-- after_text, who, fit_blocks --------------------------------------------------------

do
	check("after_text: omp's hidden-message kinds keep their labels", Reasons.after_text({ "ttsr-injection" }) == "a rule check"
		and Reasons.after_text({ "advisor", "async-result" }) == "an advisor review and a background job result"
		and Reasons.after_text({ "ttsr-injection", "advisor", "async-result" }) == "a rule check, an advisor review and a background job result")
	check("after_text: an unknown kind, or none, is a hidden system message", Reasons.after_text({ "weird-kind" }) == C.CLASSIFY.AFTER.hidden
		and Reasons.after_text({}) == C.CLASSIFY.AFTER.hidden and Reasons.after_text({ "weird-kind", "custom" }) == C.CLASSIFY.AFTER.hidden)
	check("after_text: another agent's message, once", Reasons.after_text({ "agent", "irc:incoming" }) == "another agent's message")
	check("who: another agent or the user or the system", Reasons.who(true) == "another agent" and Reasons.who(false) == "the user or the system")
end

do
	local blocks: { Reasons.Block } = {
		{ after = "a", text = string.rep("a", 100) },
		{ after = "b", text = string.rep("b", 100) },
		{ after = "c", text = string.rep("c", 100) },
	}
	local all = Reasons.fit_blocks(blocks, 400)
	check("fit_blocks: blocks that fit stay as they are", #all == 3 and all[1] == blocks[1])
	local two = Reasons.fit_blocks(blocks, 200)
	check("fit_blocks: the earliest block drops first", #two == 2 and two[1].after == "b" and two[2].after == "c")
	local cut = Reasons.fit_blocks(blocks, 250)
	check("fit_blocks: the earliest kept block is cut to its end", #cut == 3 and cut[1].after == "a" and cut[1].text == string.rep("a", 50) and cut[3].text == blocks[3].text)
	local only = Reasons.fit_blocks({ { after = "z", text = string.rep("x", 90) .. "END" } }, 10)
	check("fit_blocks: a single long block keeps its end", #only == 1 and only[1].text == string.rep("x", 7) .. "END")
	local wide = Reasons.fit_blocks({ { after = "z", text = string.rep("\u{e9}", 30) .. "\u{fc}\u{fc}" } }, 5)
	check("fit_blocks: counts characters, not bytes", wide[1].text == string.rep("\u{e9}", 3) .. "\u{fc}\u{fc}")
	check("fit_blocks: the input is not changed", blocks[1].text == string.rep("a", 100) and #blocks == 3)
	local default = Reasons.fit_blocks({ { after = "z", text = string.rep("x", C.LIMIT.classify_text + 50) } })
	check("fit_blocks: the default is LIMIT.classify_text", utf8.len(default[1].text) == C.LIMIT.classify_text)
	check("fit_blocks: no blocks, no blocks", #Reasons.fit_blocks({}, 100) == 0)
end

-- classify_reason --------------------------------------------------------------------

do
	local text = "The build is done.\nWhich database should we use?   Or  keep SQLite? Run `make ship` when you are ready. I am waiting for the ledger agent to reply."
	local input = input_of({ { after = C.CLASSIFY.AFTER.opening, text = text } })
	local function ask(requests: { any }, waits: { any }?): C.Reason?
		return Reasons.classify_reason({ requests = requests, waits = waits or {} }, input)
	end
	local one_decide = ask({ { quote = "Which database should we use?", category = 1 } })
	check("one request: asks, source classifier, the quote is the need", one_decide ~= nil and one_decide.kind == "asks" and one_decide.source == "classifier"
		and one_decide.need == "Which database should we use?" and one_decide.requests ~= nil and #one_decide.requests == 1
		and one_decide.requests[1].kind == "decide" and one_decide.requests[1].quote == "Which database should we use?")
	local answers = ask({ { quote = "Which database should we use?", category = 1, answer = "choice" }, { quote = "Or keep SQLite?", category = 1, answer = "pick" } })
	check("a request keeps the classifier's answer word; an unknown word goes", answers ~= nil and answers.requests ~= nil
		and answers.requests[1].answer == "choice" and answers.requests[2].answer == nil)
	local picked = ask({ { quote = "Which database should we use?", category = 1, answer = "choice", options = { "Postgres", " SQLite ", 7, "Postgres" }, recommended = "SQLite" },
		{ quote = "Or keep SQLite?", category = 1, answer = "yes_no", options = { "a", "b" }, recommended = "maybe" } })
	local p1 = if picked ~= nil and picked.requests ~= nil then picked.requests[1] else nil
	local p2 = if picked ~= nil and picked.requests ~= nil then picked.requests[2] else nil
	check("a pick keeps its options (strings, trimmed, each once) and the one the agent recommends; a yes-or-no keeps none, and no word that is not yes or no",
		p1 ~= nil and p1.options ~= nil and table.concat(p1.options, "|") == "Postgres|SQLite" and p1.recommended == "SQLite"
			and p2 ~= nil and p2.options == nil and p2.recommended == nil)
	-- The main request: the first (agent's order) of the earliest group.
	local mixed = ask({
		{ quote = "Run `make ship` when you are ready.", category = 5 }, -- run: do
		{ quote = "Which database should we use?", category = 1 }, -- decide
		{ quote = "Or keep SQLite?", category = 2 }, -- inform: tell
	})
	check("main request: a decision beats a step; the requests take their quotes' order in the text, not the classifier's",
		mixed ~= nil and mixed.need == "Which database should we use?" and #(mixed.requests :: { C.Request }) == 3
		and (mixed.requests :: { C.Request })[1].kind == "decide" and (mixed.requests :: { C.Request })[2].kind == "inform" and (mixed.requests :: { C.Request })[3].kind == "run")
	local tell_first = ask({
		{ quote = "Or keep SQLite?", category = 2 },
		{ quote = "Run `make ship` when you are ready.", category = 5 },
		{ quote = "Which database should we use?", category = 1 },
	})
	check("main request: decide before tell whatever the order", tell_first ~= nil and tell_first.need == "Which database should we use?")
	local two_tell = ask({ { quote = "Or keep SQLite?", category = 2 }, { quote = "The build is done.", category = 2 } })
	check("main request: the first of a group in the agent's order", two_tell ~= nil and two_tell.need == "The build is done.")
	-- 2026-11-26 (LEDG): the agent numbered its decisions, the classifier
	-- listed the second one first, and the card's numbers swapped them. An
	-- earlier reply of the turn had asked the route in the same words and
	-- the issue in other words: the newest reply's order counts.
	local numbered = Reasons.classify_reason({ requests = {
		{ quote = "do you want the preview on a separate route?", category = 1 },
		{ quote = "Invented and not in the text.", category = 2 },
		{ quote = "may I draft one gallery issue?", category = 1 },
		{ quote = "may I install it now?", category = 1 },
	} }, input_of({
		{ after = C.CLASSIFY.AFTER.opening, text = "Phase 3 is done." },
		{ after = "a", text = "## Decisions\n\n1. **Issue:** may I draft it?\n2. **Route:** do you want the preview on a separate route?" },
		{ after = "b", text = "## Decisions\n\n1. **Issue:** may I draft one gallery issue?\n2. **Route:** do you want the preview on a separate route?\n3. **Install:** may I install it now?" },
	}))
	local nq: { string } = {}
	for _, r in if numbered ~= nil then numbered.requests :: { C.Request } else {} do
		table.insert(nq, r.quote)
	end
	check("requests follow the reply's numbering; one not in the text stays after the one listed before it",
		table.concat(nq, "|") == "may I draft one gallery issue?|do you want the preview on a separate route?||may I install it now?")
	local sign = ask({ { quote = "Run `make ship` when you are ready.", category = 5 }, { quote = "Or keep SQLite?", category = 4 } })
	check("main request: sign in comes before do", sign ~= nil and sign.need == "Or keep SQLite?")
	local step_wait = ask({ { quote = "I am waiting for the ledger agent to reply.", category = 9 }, { quote = "Run `make ship` when you are ready.", category = 5 } })
	check("main request: do comes before wait", step_wait ~= nil and step_wait.need == "Run `make ship` when you are ready.")
	local group_of_each = ask({
		{ quote = "I am waiting for the ledger agent to reply.", category = 9 },
		{ quote = "x", category = 3 }, { quote = "y", category = 4 }, { quote = "Or keep SQLite?", category = 2 }, { quote = "Which database should we use?", category = 1 },
	})
	check("main request: decide, tell, sign in, do, wait in that order", group_of_each ~= nil and group_of_each.need == "Which database should we use?")
	for category, kind in { "decide", "inform", "check", "sign_in", "run", "change", "use", "contact" } do
		local reason = ask({ { quote = "The build is done.", category = category } })
		check("category " .. category .. " is " .. kind, reason ~= nil and (reason.requests :: { C.Request })[1].kind == kind)
	end
	-- A refrain alone asks for no action (2026-11-20: a report's tip, "Do
	-- not point omp's archive folder at the NAS.", came back as category 9).
	local refrain = ask({ { quote = "The build is done.", category = 9 } })
	check("requests that are all Wait or refrain are no asks: done", refrain ~= nil and refrain.kind == "done" and refrain.requests == nil and refrain.need == nil)
	local refrain_wait = ask({ { quote = "The build is done.", category = 9 } }, { { quote = "I am waiting for the ledger agent to reply.", on = "ledger agent" } })
	check("requests that are all Wait or refrain leave an open wait its awaits", refrain_wait ~= nil and refrain_wait.kind == "awaits")
	local mixed_wait = ask({ { quote = "The build is done.", category = 9 }, { quote = "Or keep SQLite?", category = 2 } })
	check("a wait request beside another request is kept", mixed_wait ~= nil and mixed_wait.kind == "asks" and #(mixed_wait.requests :: { C.Request }) == 2
		and (mixed_wait.requests :: { C.Request })[1].kind == "wait")
	-- Whitespace collapsed on both sides.
	local spaced = ask({ { quote = "Which database should we use? Or keep SQLite?", category = 1 }, { quote = "Which   database\nshould we use?", category = 1 } })
	check("a quote matches with its white space collapsed", spaced ~= nil and (spaced.requests :: { C.Request })[1].quote ~= "" and (spaced.requests :: { C.Request })[2].quote ~= "")
	-- A quote that is not in the text.
	local invented = ask({ { quote = "Please pick the postgres option.", category = 1 }, { quote = "Run `make ship` when you are ready.", category = 5 } })
	check("a quote not in the text keeps its kind with quote = \"\"", invented ~= nil and (invented.requests :: { C.Request })[1].kind == "decide" and (invented.requests :: { C.Request })[1].quote == "")
	check("a quote not in the text is never the need (the main request's quote is empty: no need)", invented ~= nil and invented.need == nil)
	local only_invented = ask({ { quote = "Totally invented.", category = 4 } })
	check("a lone request with an invented quote is still a request", only_invented ~= nil and only_invented.kind == "asks" and only_invented.need == nil and #(only_invented.requests :: { C.Request }) == 1)
	-- A quote is checked against each block alone: one that runs over two blocks is not copied text.
	local two = input_of({ { after = "a", text = "Ready to ship. Deploy" }, { after = "b", text = "now to production." } })
	local across = Reasons.classify_reason({ requests = { { quote = "Deploy now", category = 1 }, { quote = "Deploy\nnow", category = 1 }, { quote = "now to production.", category = 5 } } }, two)
	local across_requests = if across ~= nil then across.requests :: { C.Request } else {}
	check("a quote that spans two blocks keeps its kind with quote = \"\"", across ~= nil and #across_requests == 3
		and across_requests[1].quote == "" and across_requests[1].kind == "decide" and across_requests[2].quote == "" and across_requests[3].quote == "now to production.")
	check("a quote across blocks is never the need", across ~= nil and across.need == nil)
	local block_end = Reasons.classify_reason({ requests = { { quote = "Deploy", category = 1 } } }, two)
	check("a quote inside one block is still copied text", block_end ~= nil and block_end.need == "Deploy")
	local wait_across = Reasons.classify_reason({ requests = {}, waits = { { quote = "Deploy now", on = "ci" } } }, two)
	check("a wait that spans two blocks is a wait with no need", wait_across ~= nil and wait_across.kind == "awaits" and wait_across.need == nil)
	-- Invalid requests.
	local bad_category = ask({ { quote = "Which database should we use?", category = 10 } })
	check("a category above the last kind is not a request (the answer is no answer)", bad_category == nil)
	check("category 0 (none of these) is not a request", ask({ { quote = "Which database should we use?", category = 0 } }) == nil)
	check("a fractional category is not a request", ask({ { quote = "Which database should we use?", category = 1.5 } }) == nil)
	check("a category that is text is not a request", ask({ { quote = "Which database should we use?", category = "1" } }) == nil)
	check("an empty or blank quote is not a request", ask({ { quote = "", category = 1 } }) == nil and ask({ { quote = "   ", category = 1 } }) == nil)
	check("an entry that is not a table is not a request", ask({ "Which database should we use?", 7 }) == nil)
	local some_valid = ask({ { quote = "Which database should we use?", category = 99 }, { quote = "Or keep SQLite?", category = 2 } })
	check("valid requests stay when others are invalid", some_valid ~= nil and some_valid.kind == "asks" and #(some_valid.requests :: { C.Request }) == 1 and some_valid.need == "Or keep SQLite?")
	-- At most LIMIT.requests.
	local many: { any } = {}
	for i = 1, C.LIMIT.requests + 4 do
		table.insert(many, { quote = "The build is done.", category = (i % 9) + 1 })
	end
	local capped = ask(many)
	check("at most LIMIT.requests requests, the first ones", capped ~= nil and #(capped.requests :: { C.Request }) == C.LIMIT.requests and (capped.requests :: { C.Request })[1].kind == "inform")
	-- need is cut at LIMIT.need.
	local long_quote = "Which database " .. string.rep("really ", 60) .. "should we use?"
	local long_input = input_of({ { after = "x", text = "Intro. " .. long_quote } })
	local long = Reasons.classify_reason({ requests = { { quote = long_quote, category = 1 } }, waits = {} }, long_input)
	check("need and quote are cut at LIMIT.need", long ~= nil and long.need ~= nil and utf8.len(long.need) == C.LIMIT.need and string.sub(long_quote, 1, #(long.need :: string)) == long.need
		and utf8.len((long.requests :: { C.Request })[1].quote) == C.LIMIT.need)
	-- Waits and done.
	local waiting = ask({}, { { quote = "I am waiting for the ledger agent to reply.", on = "ledger agent" } })
	check("no request and a wait: awaits, the wait's quote is the need", waiting ~= nil and waiting.kind == "awaits" and waiting.source == "classifier"
		and waiting.need == "I am waiting for the ledger agent to reply." and waiting.requests == nil)
	local wait_invented = ask({}, { { quote = "Waiting for a build that is not in the text.", on = "the build" } })
	check("a wait whose quote is not in the text is still a wait, with no need", wait_invented ~= nil and wait_invented.kind == "awaits" and wait_invented.need == nil)
	local wait_blank = ask({}, { { quote = " ", on = "x" }, "x" })
	check("a wait with no quote is no wait: done", wait_blank ~= nil and wait_blank.kind == "done")
	local with_both = ask({ { quote = "Or keep SQLite?", category = 2 } }, { { quote = "I am waiting for the ledger agent to reply.", on = "ledger agent" } })
	check("a request outranks a wait", with_both ~= nil and with_both.kind == "asks")
	local nothing = ask({}, {})
	check("no request and no wait: done, no need, no requests", nothing ~= nil and nothing.kind == "done" and nothing.source == "classifier" and nothing.need == nil and nothing.requests == nil)
	check("no waits key at all: done", Reasons.classify_reason({ requests = {} }, input) ~= nil and (Reasons.classify_reason({ requests = {} }, input) :: C.Reason).kind == "done")
	-- Shapes that are no answer: the rules decide.
	check("an answer that is not a table gives nil", Reasons.classify_reason("text", input) == nil and Reasons.classify_reason(nil, input) == nil and Reasons.classify_reason(5, input) == nil)
	check("an answer with no requests list gives nil", Reasons.classify_reason({ waits = {} }, input) == nil and Reasons.classify_reason({ requests = "none" }, input) == nil)
	-- Text the classifier read is what the quote is checked against (the kept end).
	local fitted = input_of(Reasons.fit_blocks({ { after = "a", text = "Early request: pick one?" .. string.rep(" filler", 20) }, { after = "b", text = "Late text only." } }, 30))
	local early = Reasons.classify_reason({ requests = { { quote = "Early request: pick one?", category = 1 } } }, fitted)
	check("a quote from text the classifier did not read is not copied text", early ~= nil and (early.requests :: { C.Request })[1].quote == "" and early.need == nil)
	-- A wait that a later message answered (the 2026-11-20 turn: "Its result
	-- will arrive here when it finishes.", then the job's result, then a
	-- report that asks nothing) is no longer open at the end of the turn.
	local said = "The NAS is still removing the files. Its result will arrive here when it finishes."
	local job = { quote = "Its result will arrive here when it finishes.", on = "the background job" }
	local answered = input_of({ { after = "a", text = said }, { after = "a background job result", text = "Option A is set up and working.", woke = true } })
	local finished = Reasons.classify_reason({ requests = {}, waits = { job } }, answered)
	check("a wait written before a message that answers it is done", finished ~= nil and finished.kind == "done")
	local again = input_of({ { after = "a", text = said }, { after = "a background job result", text = "One more job runs. Its result will arrive here when it finishes.", woke = true } })
	local reopened = Reasons.classify_reason({ requests = {}, waits = { job } }, again)
	check("a wait written again after that message is open", reopened ~= nil and reopened.kind == "awaits" and reopened.need == job.quote)
	local second = Reasons.classify_reason({ requests = {}, waits = { job, { quote = "Option A is set up", on = "x" } } }, answered)
	check("an answered wait gives way to a later open one", second ~= nil and second.kind == "awaits" and second.need == "Option A is set up")
	local reminded = input_of({ { after = "a", text = said }, { after = "a rule check", text = "Fixed the rule." } })
	local held = Reasons.classify_reason({ requests = {}, waits = { job } }, reminded)
	check("a rule check does not answer a wait", held ~= nil and held.kind == "awaits" and held.need == job.quote)
	local unplaced = Reasons.classify_reason({ requests = {}, waits = { { quote = "Not in the text.", on = "x" } } }, answered)
	check("after a message that answers waits, a wait not in the text is done", unplaced ~= nil and unplaced.kind == "done")
	local asked_before = Reasons.classify_reason({ requests = { { quote = "The NAS is still removing the files.", category = 2 } } }, answered)
	check("a request before such a message still counts", asked_before ~= nil and asked_before.kind == "asks" and asked_before.need == "The NAS is still removing the files.")
	local kept = Reasons.fit_blocks(answered.blocks, 20)
	check("fit_blocks keeps the mark of a block it cuts", #kept == 1 and kept[1].woke == true)
end

-- rules ----------------------------------------------------------------------

do
	local blocked = Reasons.rules(one("Everything passes. Should I merge it?"), { blocked = { "waits for the CI key" } })
	check("a blocked to-do reason wins and becomes the need", blocked.kind == "blocked" and blocked.source == "rules" and blocked.need == "waits for the CI key")
	local cut = Reasons.rules(one("Done."), { blocked = { string.rep("b", C.LIMIT.need + 10) } })
	check("a blocked reason is cut to LIMIT.need", cut.need ~= nil and #cut.need == C.LIMIT.need)
	local empty = Reasons.rules(one("Done."), { blocked = { "  " } })
	check("an empty blocked reason is ignored", empty.kind == "done")

	local q = Reasons.rules(one("I fixed it. Is the date format right? Also the layout changed."), {})
	check("a question mark asks", q.kind == "asks" and q.need == "Is the date format right?" and q.source == "rules")
	local last = Reasons.rules(one("Should I merge? Which branch should I use for it?"), {})
	check("the last asking sentence is the need", last.kind == "asks" and last.need == "Which branch should I use for it?")
	for _, phrase in { "Do you want the long form.", "Should I start now.", "Shall I go on.", "Which format is better." } do
		local r = Reasons.rules(one("Work is done. " .. phrase), {})
		check("asks on: " .. phrase, r.kind == "asks" and r.need == phrase)
	end
	for _, phrase in { "I can start with step one, for you to review.", "I can start now.", "Let me know.", "If you agree, I will go on.", "If you want more, say so." } do
		local r = Reasons.rules(one("Work is done. " .. phrase), {})
		check("offers on: " .. phrase, r.kind == "offers" and r.need == phrase)
	end
	local both = Reasons.rules(one("I can start now. Should I?"), {})
	check("a question outranks an offer", both.kind == "asks")
	local only_fence = Reasons.rules(one("```\nWhat is this?\n```\nThe fix is in."), {})
	check("a question mark inside a code fence does not ask", only_fence.kind == "done" and only_fence.need == nil)
	-- Everyday endings: a report is done, a question asks, a wait awaits.
	local endings = {
		done = {
			"I fixed the race. This should improve startup time.",
			"Done. The cache should invalidate on the next read.",
			"The list should include the new rows now.",
			"Users should install the update.",
			"The report presents the result after a short wait.",
			"The consent screen waits for an answer from the user.",
			"The absent file no longer delays the reply while we wait.",
			"Marshall in the logs is only a host name.",
			"The type is now `string?`.",
			"All 42 tests pass.",
			"The branch is pushed and the build is green.",
			"I will not wait for the reply that I sent.",
			"I cannot wait on the result of the job I sent.",
			"Nothing else is left to do.",
			"The outlet me knowledge base uses is unchanged.",
			"Whichever way, the build passes.",
			"He asked \"can we drop the old table?\"",
			"The open point is ‘which port do we use?’",
			"The last one is “do we keep the flag?”",
			"Is the helper still `unused?`",
			"The field is now `string?`",
			"- Changed `id` from `string` to `string?`",
			"- The type is `number?`",
			"- `Transcript.feed(pane): any?`",
			"The new parameter is optional (`limit: number?`)",
			"- Added a `?` after `name` (`name?`)",
			"The pattern now accepts `https?`",
			"Fixed the regex (it was `colou?r?`)",
			"The URL ends with `/search?`",
			"The button now reads \"Delete this file?\"",
			"- Renamed the title to “Are you sure?”",
			"- The dialog says **Delete 3 files?**",
			"The label was \"Which file?\" and is now \"Which folder?\"",
			"It closes issue 12 (\"Why is the list empty?\")",
			"The answer to \"do we retry?\" is in the docs: yes, (see \"When do we retry?\")",
			"**Why did it fail?**\nThe cache was stale. It is fixed now.",
			"**What changed?**\n- The reader keeps the id.",
			"**Which** files changed: a, b.",
			"*Do the tests need a longer timeout?*",
			"The dialog has two texts now:\n- \"Delete this file?\"\n- \"Delete all files?\"",
			"The new labels are:\n1. “Delete this file?”\n2. “Empty the bin?”",
			"The title is now:\n\n\"Are you sure?\"",
			"The new labels are:\n- **Delete this file?**\n- **Empty the bin?**",
			"_Why did it fail?_\nThe cache was stale.",
			"It closes issue 12 (Why is the list empty?)",
			"I added a section to the guide (How do I sign in?)",
			"The guide has a new page [How do I sign in?]",
			"**What changed?**\n| File | Change |\n|---|---|\n| a | b |",
			"**Which files changed**\n| File | Change |\n|---|---|\n| a | b |",
			"**What does it print now?**\n```\nok\n```",
			"**What runs now?**\n~~~sh\nmake\n~~~",
			"**Which command is it?**\n\n```sh\nmake test\n```\n",
			"**Title** is now **Delete 3 files?**",
			"**Before:** `Go` → **After: Go on?**",
			"- **Delete this file?** (one file)\n- **Delete all files?**",
			"- Title: *Bin*\n- **Empty the bin?**",
			"I changed the button text to\n**Delete 3 files?**",
		},
		asks = {
			"Should we merge it now?",
			"The branch is ready. **Should we merge it now?**",
			"__Is the date format right?__",
			"Ready to push (or should we hold the release?)",
			"The log is clean [or did you expect a warning?]",
			"**Which option do you prefer**",
			"Should I push it.",
			"Shall I open the pull request.",
			"Do you want the long form.",
			"(Should I?)",
			"**Should I** delete the old branch.",
			"What should I do next",
		},
		awaits = {
			"I sent the build to the runner and wait for its result.",
			"I handed the review to Ana and I am waiting for her reply.",
			"I delegated the sweep and await the answers.",
			"I resent the request and wait for the replying agent's result.",
			"Sent. Awaiting the reply is all that is left after I sent it and await a reply.",
			"I have sent both jobs and I am awaiting their results.",
			"I sent both questions; both are still unanswered, so I wait.",
			"I redelegated the job and wait for its result.",
		},
		offers = {
			"I can start now.",
			"Let me know.",
			"If you agree, I will go on.",
			"If you want, I can add a test.",
			"The diff is up for you to review.",
			"If you wanted, I could add a test too.",
			"If you agreed, I would start on it.",
		},
	}
	local rows = 0
	for kind, list in endings do
		for _, text in list do
			rows += 1
			local r = Reasons.rules(one(text), {})
			check("ending: " .. text, r.kind == kind, r.kind)
		end
	end
	check("the table of endings has 40 rows or more", rows >= 40)
	-- The cut of a long reply falls inside a code block: the block stays open.
	local block = "Here is the log.\n```\n" .. string.rep("log line 0123456789?\n", 400) .. "```\n"
	local after = Reasons.rules(one(block .. "The fix is ready. Do you want me to push it?"), {})
	check("a question after a long code block", after.kind == "asks" and after.need == "Do you want me to push it?", after.kind)
	local later = Reasons.rules({ { text = "Done." }, { text = block .. "Should we ship it?" } }, {})
	check("a question after a long code block in a later reply", later.kind == "asks" and later.need == "Should we ship it?", later.kind)
	local inside = Reasons.rules(one("```\n" .. string.rep("why this?\n", 800) .. "```\nDone."), {})
	check("the lines of a cut code block stay code", inside.kind == "done", inside.kind)
	-- Fences before the cut: a list line opens a block, inline marks do not,
	-- and a block that nothing closes hides nothing.
	local long = string.rep("The reader keeps the id now.\n", 300)
	local listed = "1. ```sh\n   make\n   ```\n"
	for name, start in { list = listed, inline = "```npm test``` passes.\n", unclosed = "```\n" } do
		for text, kind in { ["Should I push it?"] = "asks", ["Let me know."] = "offers" } do
			local r = Reasons.rules(one(start .. long .. text), {})
			check("after an odd fence (" .. name .. "): " .. text, r.kind == kind, r.kind)
			local second = Reasons.rules({ { text = "Done." }, { text = start .. long .. text } }, {})
			check("after an odd fence in a later reply (" .. name .. "): " .. text, second.kind == kind, second.kind)
		end
	end
	local middle = string.rep("The reader keeps the id now.\n", 80)
	for name, text in {
		["two list blocks"] = listed .. middle .. "Should I run these?\n" .. listed,
		["two list blocks, then a report"] = listed .. middle .. "Should I run these?\n" .. listed .. "That is all.",
		["two inline marks"] = "```npm test``` ok.\n" .. middle .. "Should I push it?\n```npm run x``` is next.",
	} do
		local r = Reasons.rules({ { text = "Done." }, { text = text } }, {})
		check("between two fences: " .. name, r.kind == "asks", r.kind)
	end
	-- A mark after other text opens a block only when a bare fence closes it.
	-- Left as they are: a fence line that holds a second mark after a space
	-- ("```js ```x") is read as inline code, so a question after it can be lost.
	for name, text in {
		["a mention on a list line"] = "- ``` opens a block.\n- Should I count it?",
		["a mark alone in a list"] = "The marks are:\n- ```\nShould I count it?",
		["an info string"] = "* ```lua is the info string now.\nShould I keep it?",
		["a list mark inside a diff block"] = "```diff\n- ```\n+ ~~~\n```\nShould I apply it?",
		["a list mark inside an md block"] = "```md\n- ```\n```\nShould I apply it?",
		["a list mark inside a yaml block"] = "```yaml\n- ```\n```\nShould I apply it?",
	} do
		local r = Reasons.rules(one(text), {})
		check("a fence mark in prose or code: " .. name, r.kind == "asks", r.kind)
	end
	for _, opener in { "Run this: ```sh", "**Run:** ```sh", "1) ```sh" } do
		local text = opener .. "\nmake\n```\n" .. middle .. "Should I push it?\n```\nok\n```"
		local r = Reasons.rules({ { text = "Done." }, { text = text } }, {})
		check("a later reply whose block opens after text: " .. opener, r.kind == "asks", r.kind)
	end
	local whichever = Reasons.rules(one("Whichever way, the build passes."), {})
	check("which starts a question only as a whole word", whichever.kind == "done")
	local cut_ask = Reasons.rules(one("Should I " .. string.rep("go ", C.LIMIT.need) .. "?"), {})
	check("a long sentence is cut to LIMIT.need", cut_ask.need ~= nil and #cut_ask.need == C.LIMIT.need)
	local waited = "I sent the build to the runner and wait for its result."
	local held = Reasons.rules({ { text = waited }, { text = "Fixed the rule.", after = { "ttsr-injection" } } }, {})
	check("rules: a rule check does not answer a wait", held.kind == "awaits" and held.need == waited)
	for _, kind in { "async-result", "launch-completion", "agent", "irc:incoming" } do
		local answered = Reasons.rules({ { text = waited }, { text = "The build passed.", after = { kind } } }, {})
		check("rules: " .. kind .. " answers a wait", answered.kind == "done")
	end
end

do
	local right, total, copy_bad = 0, 0, 0
	local misses = {}
	for _, item in labelled do
		local r = Reasons.rules(one(item.text), {})
		total += 1
		if r.kind == item.kind then
			right += 1
		else
			table.insert(misses, item.id .. ":" .. item.kind .. "->" .. r.kind)
		end
		if r.need ~= nil and string.find(item.text, r.need, 1, true) == nil then
			copy_bad += 1
		end
		if r.source ~= "rules" then
			copy_bad += 1
		end
	end
	check("every rules sentence is copied from its message", copy_bad == 0, copy_bad .. " not copied")
	-- Printed for the record, not asserted: the rules are the fallback, not the judge.
	print(string.format("rules kind accuracy on the labelled set: %d of %d (%d%%)", right, total, math.floor(100 * right / total + 0.5)))
	print("rules misses: " .. table.concat(misses, " "))
end

-- Reminders: an `asks` that points back to an earlier message keeps that
-- turn's requests for the card (display only).
do
	local function asks(quote: string, kind: C.RequestKind?): C.Reason
		return { kind = "asks", source = "classifier", need = quote, requests = { { quote = quote, kind = kind or "decide" } } }
	end
	local first = asks("Write the ADR?")
	table.insert(first.requests :: { C.Request }, { quote = "", kind = "inform" })
	table.insert(first.requests :: { C.Request }, { quote = "Push the branch?", kind = "change" })
	local reminder = asks("The orbit-maps decisions in my last message still need your answer.")
	check("a quote that points back to an earlier message refers back", Reasons.refers_back(reminder))
	check("an ordinary request does not refer back", not Reasons.refers_back(first) and not Reasons.refers_back(asks("Two things are still open before it can ship. Which channel?")))
	check("a rules or a done reason never refers back", not Reasons.refers_back({ kind = "asks", source = "rules", need = "See my last message?" })
		and not Reasons.refers_back({ kind = "done", source = "classifier", need = "as in my last message" }))
	local kept = Reasons.earlier(first, 100, reminder)
	check("a reminder keeps the turn before's quoted requests and its time", kept ~= nil and kept.at == 100 and #kept.requests == 2
		and kept.requests[1].quote == "Write the ADR?" and kept.requests[2].quote == "Push the branch?")
	check("a new request keeps nothing", Reasons.earlier(first, 100, asks("Which channel?")) == nil)
	check("a turn before that asked nothing gives nothing", Reasons.earlier({ kind = "done", source = "classifier" }, 100, reminder) == nil
		and Reasons.earlier(nil, 100, reminder) == nil)
	reminder.earlier = kept
	local again = Reasons.earlier(reminder, 200, asks("Those decisions are still waiting for your answer."))
	check("a reminder of a reminder keeps the first turn's requests", again == kept)
end

-- merged_pick ------------------------------------------------------------------------

do
	-- The 2026-11-16 turn, shortened: a list of decisions, then a pick of where to start.
	local text = "For us to decide together:\n"
		.. "1. **Keys missing from the key table.** The keys sheet does not show them. Do we add them?\n"
		.. "2. **Progress text.** Which wording do we keep: \"Phase 2 of 3\" or \"Phase 2/3\"?\n"
		.. "3. **Age text.** It has two styles.\n"
		.. "4. **Token counts.** Do we show `1k` or `1.0k`?\n"
		.. "Which item do you want to start with?"
	local input = input_of({ { after = C.CLASSIFY.AFTER.tools, text = text } })
	local pick = { quote = "Which item do you want to start with?", category = 1, answer = "choice",
		options = { "1. Keys missing from the key table", "2. Progress text", "3. Age text", "4. Token counts" } }
	local quote, labels = Reasons.merged_pick({ requests = { pick } }, input)
	check("a pick of list items that ask their own questions is merged; an item with no question is not named",
		quote == "Which item do you want to start with?" and labels ~= nil and table.concat(labels, ",") == "1,2,4", show(labels or {}))
	local split = {
		{ quote = "Do we add them?", category = 1, answer = "yes_no" },
		{ quote = "Which wording do we keep: \"Phase 2 of 3\" or \"Phase 2/3\"?", category = 1, answer = "choice", options = { "Phase 2 of 3", "Phase 2/3" } },
		{ quote = "Do we show `1k` or `1.0k`?", category = 1, answer = "choice", options = { "1k", "1.0k" } },
		pick,
	}
	check("a pick whose items' questions are their own requests is not merged", Reasons.merged_pick({ requests = split }, input) == nil)
	local plain = { quote = "Which wording do we keep", category = 1, answer = "choice", options = { "Phase 2 of 3", "Phase 2/3" } }
	check("a pick of options with no list labels is not merged", Reasons.merged_pick({ requests = { plain } }, input) == nil)
	local prompts = input_of({ { after = C.CLASSIFY.AFTER.tools, text = "Which prompt should we use?\n1. What is your name?\n2. Where do you live?" } })
	local of_questions = { quote = "Which prompt should we use?", category = 1, answer = "choice", options = { "1. What is your name?", "2. Where do you live?" } }
	local reworded = { quote = "Which prompt should we use?", category = 1, answer = "choice", options = { "1. Name prompt", "2. Home prompt" } }
	check("a pick between questions the agent offers as options is not merged, as written or reworded",
		Reasons.merged_pick({ requests = { of_questions } }, prompts) == nil and Reasons.merged_pick({ requests = { reworded } }, prompts) == nil)
	local body = Reasons.recheck_body(input, "@smol", "{\"requests\":[]}", quote :: string, labels :: { string })
	check("the recheck sends the prompt, the first answer and a note that names the items",
		#body.messages == 3 and body.messages[2].role == "assistant" and body.messages[2].content == "{\"requests\":[]}"
		and string.find(body.messages[3].content, "Items 1, 2, 4 of that list", 1, true) ~= nil
		and string.find(body.messages[3].content, "\"Which item do you want to start with?\"", 1, true) ~= nil)
end

-- What kv `classifier_v1` holds after each classifier call (C.classifier_after). ---------
do
	local M = "mistral/zai-glm-5-3"
	local first, wrote = C.classifier_after(nil, M, "transport", "omp timed out", 1000)
	check("a failure is stored with its time and the model", wrote and first ~= nil and first.kind == "transport" and first.why == "omp timed out" and first.at == 1000 and first.model == M)
	local skipped, wrote_skip = C.classifier_after(first, M, "skipped", "omp skipped after a recent failure", 1300)
	check("a skipped call (the pause) records nothing: the first error and its time stay", not wrote_skip and skipped == first and first.at == 1000 and first.why == "omp timed out")
	local none, wrote_none = C.classifier_after(nil, M, "skipped", "omp skipped after a recent failure", 1300)
	check("a skipped call with nothing stored stores nothing", not wrote_none and none == nil)
	local again, wrote_again = C.classifier_after(first, M, "transport", "omp timed out", 2000)
	check("the same failure again changes nothing", not wrote_again and again == first)
	local other, wrote_other = C.classifier_after(first, M, "model", "omp answered status 404: no model", 2000)
	check("another cause replaces it, with its own time", wrote_other and other ~= nil and other.kind == "model" and other.at == 2000)
	local moved, wrote_moved = C.classifier_after(first, "@smol", "transport", "omp timed out", 2000)
	check("the same text for another model is a new failure", wrote_moved and moved ~= nil and moved.at == 1000 and moved.model == "@smol")
	local cleared, wrote_clear = C.classifier_after(first, M, nil, nil, 3000)
	check("an answer clears it", wrote_clear and cleared == nil)
	local _, wrote_idle = C.classifier_after(nil, M, nil, nil, 3000)
	check("an answer with nothing stored writes nothing", not wrote_idle)
	-- The pause a failure started (the script's marker): stored with it, renewed when a new pause starts.
	local paused, wrote_paused = C.classifier_after(nil, M, "transport", "omp timed out", 1000, 1600)
	check("the pause's end is stored with the failure", wrote_paused and paused ~= nil and paused.pause_until == 1600 and paused.at == 1000)
	local skip_in_pause, wrote_in_pause = C.classifier_after(paused, M, "skipped", "omp skipped after a recent failure", 1300, 1600)
	check("a skipped call inside the pause changes neither the failure nor its pause", not wrote_in_pause and skip_in_pause == paused and paused.pause_until == 1600)
	local renewed, wrote_renewed = C.classifier_after(paused, M, "transport", "omp timed out", 1700, 2300)
	check("the same failure after the pause ended starts a new pause: the end is renewed, the failure's time kept", wrote_renewed and renewed ~= nil and renewed.pause_until == 2300 and renewed.at == 1000)
	local unpaused, wrote_unpaused = C.classifier_after(paused, M, "transport", "omp timed out", 1700, nil)
	check("the same failure with no pause started (no marker written) drops the old pause", wrote_unpaused and unpaused ~= nil and unpaused.pause_until == nil and unpaused.at == 1000)
	-- The failure of a merged pick's second request is its own: the first answer stood.
	local second, wrote_second = C.classifier_after(first, M, "transport", "omp timed out", 2000, nil, true)
	check("a failed second request is stored as one, with the first failure's time", wrote_second and second ~= nil and second.recheck == true and second.at == 1000)
	local _, wrote_same_second = C.classifier_after(second, M, "transport", "omp timed out", 2500, nil, true)
	check("the same failed second request again changes nothing", not wrote_same_second)
	local back, wrote_back = C.classifier_after(second, M, "transport", "omp timed out", 3000, nil, nil)
	check("the same failure of a first request is not the second one's", wrote_back and back ~= nil and back.recheck == nil)
	check("read_classifier keeps recheck", (C.read_classifier({ kind = "transport", why = "x", at = 1, recheck = true }) :: any).recheck == true and (C.read_classifier({ kind = "transport", why = "x", at = 1, recheck = "yes" }) :: any).recheck == nil)
	local read = C.read_classifier({ kind = "transport", why = "x", at = 1, model = M, pause_until = 5 })
	check("read_classifier keeps pause_until, and drops a bad one", read ~= nil and read.pause_until == 5 and (C.read_classifier({ kind = "transport", why = "x", at = 1, pause_until = "soon" }) :: any).pause_until == nil)
	-- The classifier's last calls (kv classifier_stats_v1).
	local s = C.classify_stats_after(nil, M, { ms = 1, ok = true })
	for n = 2, C.CLASSIFY_STATS_N + 5 do
		s = C.classify_stats_after(s, M, { ms = n, ok = true })
	end
	check("classify_stats_after keeps the newest CLASSIFY_STATS_N calls of one model, newest last",
		#s.calls == C.CLASSIFY_STATS_N and s.calls[1].ms == 6 and s.calls[#s.calls].ms == C.CLASSIFY_STATS_N + 5)
	local other = C.classify_stats_after(s, "other/model", { ms = 9, out = 10, ok = false })
	check("classify_stats_after starts anew for another model", other.model == "other/model" and #other.calls == 1 and other.calls[1].out == 10)
	local read_back = C.read_classify_stats({ model = M, calls = { { ms = 5, ok = true }, { ms = "x", ok = true }, { ms = 6, out = "y", ok = false } } })
	check("read_classify_stats drops a bad call and a bad token count", read_back ~= nil and #read_back.calls == 2 and read_back.calls[2].out == nil and C.read_classify_stats({ calls = {} }) == nil)
end

-- A mid-turn request (Reasons.midturn): the classifier's answer about a
-- working agent's newest text counts only for a request for an action that
-- the agent cannot go on without and that only you can do. Real texts from
-- the user's sessions.
do
	local DSM = 'A security key prompt should be open on this Mac for the DSM sign-in, so please click "Use a security key" and approve with Touch ID. I\'ll change the recycle bin setting once the page moves on.'
	local SELF = "Commit and run full suite."
	local function input(text: string): Reasons.ClassifyInput
		return { opening = "Turn off the recycle bin on the NAS share.", who = Reasons.who(false), blocks = { { after = C.CLASSIFY.AFTER.tools, text = text } } }
	end
	local quote = 'please click "Use a security key" and approve with Touch ID'
	local found, shaped = Reasons.midturn({ requests = { { quote = quote, category = 4, need = "Approve the security key prompt",
		required = true, only_user = true } } }, input(DSM), 1234.5)
	check("midturn: a security key prompt the agent waits on counts", shaped and found ~= nil and found.kind == "midturn"
		and found.source == "classifier" and found.need == quote and found.at == 1234.5 and found.requests ~= nil and #found.requests == 1)
	local own, own_shaped = Reasons.midturn({ requests = { { quote = SELF, category = 5, required = true, only_user = false } } }, input(SELF), 1)
	check("midturn: the agent's note to itself (only_user false) does not count", own_shaped and own == nil)
	local optional = Reasons.midturn({ requests = { { quote = quote, category = 4, required = false, only_user = true } } }, input(DSM), 1)
	check("midturn: a request the agent can go on without does not count", optional == nil)
	local waits = Reasons.midturn({ requests = { { quote = quote, category = 9, required = true, only_user = true } } }, input(DSM), 1)
	check("midturn: a wait does not count", waits == nil)
	local unknown = Reasons.midturn({ requests = { { quote = quote, category = 4, only_user = true } } }, input(DSM), 1)
	check("midturn: a request with no required flag does not count", unknown == nil)
	local mixed = Reasons.midturn({ requests = {
		{ quote = SELF, category = 5, required = true, only_user = false },
		{ quote = quote, category = 4, required = true, only_user = true },
	} }, input(SELF .. " " .. DSM), 1)
	check("midturn: only the requests that count stay, and the need is theirs", mixed ~= nil and mixed.need == quote and #(mixed.requests or {}) == 1)
	local none, none_shaped = Reasons.midturn({ requests = {} }, input(DSM), 1)
	check("midturn: no request is an answer with no request", none == nil and none_shaped)
	local bad, bad_shaped = Reasons.midturn("not json", input(DSM), 1)
	check("midturn: an answer of the wrong shape is no answer", bad == nil and not bad_shaped)
end

-- A stored mid-turn request a reload takes back: one the size limit trimmed
-- to no need words is read again instead.
do
	local full = { kind = "midturn", source = "classifier", need = "please approve with Touch ID", at = 10.5,
		requests = { { quote = "please approve with Touch ID", kind = "use", required = true, only_user = true } } }
	check("midturn_seed: a stored request with its need comes back", Reasons.midturn_seed(full) == full)
	check("midturn_seed: one trimmed to no need and no requests does not",
		Reasons.midturn_seed({ kind = "midturn", source = "classifier", at = 10.5 }) == nil)
	check("midturn_seed: a needs_you request (signal) needs none", Reasons.midturn_seed({ kind = "midturn", source = "signal", need = "x", at = 1 }) == nil)
	check("midturn_seed: no time, no seed", Reasons.midturn_seed({ kind = "midturn", source = "classifier", need = "x" }) == nil)
end

T.done()
