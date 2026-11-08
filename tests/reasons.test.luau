--!strict
-- Run with: luau tests/reasons.test.luau
local Reasons = require("../lib/reasons")
local C = require("../lib/contracts")
local labelled = require("./samples/reasons/labelled")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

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
	for i = 1, C.LIMIT.judge_sentences + 15 do
		table.insert(lines, "Sentence " .. i .. ".")
	end
	local got = Reasons.sentences(table.concat(lines, " "))
	check(
		"at most LIMIT.judge_sentences sentences, the last ones",
		#got == C.LIMIT.judge_sentences and got[1] == "Sentence 16." and got[#got] == "Sentence " .. (C.LIMIT.judge_sentences + 15) .. ".",
		#got .. " " .. tostring(got[1])
	)
end

do
	local early = "Early sentence must go."
	local text = early .. "\n" .. string.rep("x", C.LIMIT.judge_text) .. "\nLast sentence stays."
	local got = Reasons.sentences(text)
	local body, listed = Reasons.request(one(text), {})
	check(
		"only the last LIMIT.judge_text characters are read",
		got[#got] == "Last sentence stays." and not table.find(got, early) and utf8.len(body.state.final_message) == C.LIMIT.judge_text and same(listed, got)
	)
end

do
	local text = string.rep("é", C.LIMIT.judge_text) .. ". Ünï?"
	local got = Reasons.sentences(text)
	local body = Reasons.request(one(text), {})
	check("the cut keeps multi-byte characters whole", utf8.len(body.state.final_message) == C.LIMIT.judge_text and got[#got] == "Ünï?" and utf8.len(got[1]) ~= nil)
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

-- request --------------------------------------------------------------------

do
	local text = "The build is done. Should I merge it?"
	local body, list = Reasons.request(one(text), { open_todos = 2, blocked = { "wait for CI" } })
	check("the request has no model", body.model == nil)
	check("the sentences come back with the request", same(list, { "The build is done.", "Should I merge it?" }), show(list))
	check(
		"the state holds the message, the open to-dos and the blocked reasons",
		body.state.final_message == text and body.state.open_todos == 2 and body.state.blocked_reasons[1] == "wait for CI"
	)
	local q = body.questions
	check("the kind question is the measured one", q.kind.type == "choice" and q.kind.instructions == C.JUDGE.kind.instructions and q.kind.criteria.asks == C.JUDGE.kind.criteria.asks and q.kind.criteria.done == C.JUDGE.kind.criteria.done and q.kind.criteria.s1 == nil)
	check(
		"need chooses among labelled sentences and none",
		q.need.type == "choice" and q.need.instructions == C.JUDGE.need.instructions and q.need.criteria.s1 == list[1] and q.need.criteria.s2 == list[2] and q.need.criteria.s3 == nil and q.need.criteria.none == C.JUDGE.need.none
	)
	check(
		"waits_for chooses among the same labels and its own none",
		q.waits_for.type == "choice" and q.waits_for.instructions == C.JUDGE.waits_for.instructions and q.waits_for.criteria.s1 == list[1] and q.waits_for.criteria.s2 == list[2] and q.waits_for.criteria.none == C.JUDGE.waits_for.none
	)
	local plain = Reasons.request(one("Done."), {})
	check("no facts give zero open to-dos and an empty blocked list", plain.state.open_todos == 0 and #plain.state.blocked_reasons == 0)
end

-- A turn of several replies: a rule check (or an advisor, a background job)
-- made omp go on after its reply. The judge reads the whole turn.
do
	local first = "The fix is ready. Tell me if you want it."
	local correction = "One fact was wrong: the sample catalog responds normally. The rest of my previous reply is still correct."
	local body, list = Reasons.request({ { text = first }, { text = correction, after = { "ttsr-injection" } } }, {})
	check("a turn of two replies sends the first as `reply` and no `final_message`", body.state.reply == first and body.state.final_message == nil)
	check(
		"the later reply carries its end and what made omp write it",
		#body.state.later_replies == 1 and body.state.later_replies[1].text == correction and body.state.later_replies[1].after == "a rule check"
	)
	local q = body.questions
	check("the turn's kind question is the turn one, with the measured criteria", q.kind.instructions == C.JUDGE.turn.kind and q.kind.criteria.asks == C.JUDGE.kind.criteria.asks)
	check(
		"need and waits_for name both fields, and keep their own none",
		q.need.instructions == C.JUDGE.turn.need and q.need.criteria.none == C.JUDGE.need.none and q.waits_for.instructions == C.JUDGE.turn.waits_for and q.waits_for.criteria.none == C.JUDGE.waits_for.none
	)
	check(
		"the sentences run through the turn in order, first reply first",
		same(list, { "The fix is ready.", "Tell me if you want it.", "One fact was wrong: the sample catalog responds normally.", "The rest of my previous reply is still correct." }),
		show(list)
	)
	check("a question in the first reply asks for the rules too, whatever the last reply says",
		Reasons.rules({ { text = "Done. Should I merge it?" }, { text = "The rest of my previous reply is still correct.", after = { "ttsr-injection" } } }, {}).need == "Should I merge it?")
	-- crews' awaits rule over a whole turn: another agent's message answers
	-- an earlier wait; a rule check does not.
	check("an earlier wait that another agent's message answered leaves the turn done",
		Reasons.rules({ { text = "I sent the task to VAULT and wait for its reply." }, { text = "The reply arrived. The work is complete.", after = { "agent" } } }, {}).kind == "done")
	check("a wait holds through a rule check",
		Reasons.rules({ { text = "I handed the check to VAULT and wait for its answer." }, { text = "The rest of my previous reply is still correct.", after = { "ttsr-injection" } } }, {}).kind == "awaits")
	local again = Reasons.rules({ { text = "Done." }, { text = "VAULT asked for more. I sent it the keys and wait for its answer.", after = { "irc:incoming" } } }, {})
	check("a wait written after another agent's message still awaits", again.kind == "awaits" and again.need == "I sent it the keys and wait for its answer.")
end

do
	local early = "Early later sentence goes."
	local later = early .. " " .. string.rep("y", C.LIMIT.judge_later) .. "\nThe end stays."
	local body, list = Reasons.request({ { text = "First." }, { text = later, after = {} } }, {})
	check(
		"a later reply shows the judge its last LIMIT.judge_later characters, and only their sentences",
		utf8.len(body.state.later_replies[1].text) == C.LIMIT.judge_later and list[#list] == "The end stays." and not table.find(list, early)
	)
	local many = {}
	for i = 1, C.LIMIT.judge_sentences do
		table.insert(many, "Old " .. i .. ".")
	end
	local _, kept = Reasons.request({ { text = table.concat(many, " ") }, { text = "New one. New two.", after = { "advisor" } } }, {})
	check(
		"at most LIMIT.judge_sentences over the turn: the first reply's oldest go",
		#kept == C.LIMIT.judge_sentences and kept[1] == "Old 3." and kept[#kept] == "New two.",
		#kept .. " " .. tostring(kept[1])
	)
end

do
	check("after: one kind", C.after_label({ "ttsr-injection" }) == "a rule check")
	check("after: several kinds, each label once, in order", C.after_label({ "advisor", "async-result", "advisor" }) == "an advisor review and a background job result")
	check("after: three labels", C.after_label({ "developer", "agent", "ttsr-injection" }) == "an omp reminder, another agent's message and a rule check")
	check("after: an unknown kind", C.after_label({ "eval-state-context" }) == "an omp message")
	check("after: no entry at all (a stop hook)", C.after_label({}) == "an omp continuation")
end

-- parse ----------------------------------------------------------------------

local SENTENCES = { "The change is ready.", "Should I merge it now?", "I wait for Sam Lee to review it." }

local function out(kind: string, kind_conf: number, need: string?, need_conf: number?, waits: string?, waits_conf: number?): Reasons.JudgeOut
	return {
		via = "omp",
		model = "openrouter/typesafe/jev-1.14",
		answers = {
			kind = { choice = kind, confidence = kind_conf },
			need = { choice = need or "none", confidence = need_conf or 0.9 },
			waits_for = { choice = waits or "none", confidence = waits_conf or 0.9 },
		},
	}
end

do
	local r = Reasons.parse(out("asks", 0.9, "s2", 0.9, "s3", 0.9), SENTENCES)
	check("asks takes the need sentence", r ~= nil and r.kind == "asks" and r.source == "judge" and r.need == "Should I merge it now?" and r.confidence == 0.9)
	local o = Reasons.parse(out("offers", 0.8, "s1", 0.7, "s3", 0.9), SENTENCES)
	check("offers takes the need sentence", o ~= nil and o.kind == "offers" and o.need == "The change is ready." and o.confidence == 0.8)
	local b = Reasons.parse(out("blocked", 0.7, "s2", 0.9, "s3", 0.6), SENTENCES)
	check("blocked takes the waits_for sentence", b ~= nil and b.kind == "blocked" and b.need == "I wait for Sam Lee to review it.")
	local d = Reasons.parse(out("done", 0.95, "s2", 0.9, "s3", 0.9), SENTENCES)
	check("done carries no sentence", d ~= nil and d.kind == "done" and d.need == nil and d.confidence == 0.95)
end

do
	local at = Reasons.parse(out("asks", C.THRESHOLD.kind, "s2", 0.9), SENTENCES)
	local under = Reasons.parse(out("asks", C.THRESHOLD.kind - 0.01, "s2", 0.9), SENTENCES)
	check("a kind at the threshold stands", at ~= nil and at.kind == "asks")
	check(
		"a kind below the threshold becomes unsure, with no sentence",
		under ~= nil and under.kind == "unsure" and under.need == nil and under.source == "judge" and under.confidence == C.THRESHOLD.kind - 0.01
	)
end

do
	local at = Reasons.parse(out("asks", 0.9, "s2", C.THRESHOLD.sentence), SENTENCES)
	local under = Reasons.parse(out("asks", 0.9, "s2", C.THRESHOLD.sentence - 0.01), SENTENCES)
	check("a sentence at its threshold stays", at ~= nil and at.need == "Should I merge it now?")
	check("a sentence under its threshold is left out, the kind stays", under ~= nil and under.kind == "asks" and under.need == nil and under.confidence == 0.9)
	local weak_wait = Reasons.parse(out("blocked", 0.9, "s2", 0.9, "s3", 0.3), SENTENCES)
	check("a weak waits_for sentence is left out for blocked", weak_wait ~= nil and weak_wait.kind == "blocked" and weak_wait.need == nil)
	local wrong_field = Reasons.parse(out("blocked", 0.9, "s2", 0.9, nil, nil), SENTENCES)
	check("blocked ignores the need answer", wrong_field ~= nil and wrong_field.need == nil)
	local none = Reasons.parse(out("asks", 0.9, nil, nil), SENTENCES)
	check("none leaves the sentence out", none ~= nil and none.need == nil)
	local out_of_range = Reasons.parse(out("asks", 0.9, "s9", 0.9), SENTENCES)
	local junk_label = Reasons.parse(out("asks", 0.9, "second", 0.9), SENTENCES)
	check("a label with no sentence leaves the sentence out", out_of_range ~= nil and out_of_range.need == nil and junk_label ~= nil and junk_label.need == nil)
end

do
	local long = string.rep("a", C.LIMIT.need + 40)
	local r = Reasons.parse(out("asks", 0.9, "s1", 0.9), { long })
	check("a long sentence is cut to LIMIT.need", r ~= nil and r.need ~= nil and #r.need == C.LIMIT.need and string.find(long, r.need, 1, true) == 1)
	local wide = string.rep("é", C.LIMIT.need + 5)
	local w = Reasons.parse(out("asks", 0.9, "s1", 0.9), { wide })
	check("the cut counts characters", w ~= nil and w.need ~= nil and utf8.len(w.need) == C.LIMIT.need)
end

do
	check("an error output gives nil", Reasons.parse({ error = "omp answered status 422: Model mistral/mistral-medium-latest does not answer System One judgments" }, SENTENCES) == nil)
	check("an output with no answers gives nil", Reasons.parse({ via = "omp" }, SENTENCES) == nil)
	check("an unknown kind gives nil", Reasons.parse(out("maybe", 0.9), SENTENCES) == nil)
	local no_conf: Reasons.JudgeOut = { answers = { kind = { choice = "done" } } }
	check("a kind with no confidence gives nil", Reasons.parse(no_conf, SENTENCES) == nil)
	local no_kind: Reasons.JudgeOut = { answers = { need = { choice = "s1", confidence = 0.9 } } }
	check("answers with no kind give nil", Reasons.parse(no_kind, SENTENCES) == nil)
	local bad_shape: Reasons.JudgeOut = { answers = "text" }
	check("answers that are not a table give nil", Reasons.parse(bad_shape, SENTENCES) == nil)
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
	local whichever = Reasons.rules(one("Whichever way, the build passes."), {})
	check("which starts a question only as a whole word", whichever.kind == "done")
	local cut_ask = Reasons.rules(one("Should I " .. string.rep("go ", C.LIMIT.need) .. "?"), {})
	check("a long sentence is cut to LIMIT.need", cut_ask.need ~= nil and #cut_ask.need == C.LIMIT.need)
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

if failures > 0 then
	error(failures .. " checks failed")
end
print("all checks passed")
