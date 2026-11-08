--!strict
-- Reasons for finished turns: the judge request with Contracts.JUDGE's measured
-- questions (`kind`, `need`, `waits_for`), its parser with Contracts.THRESHOLD,
-- and the phrase rules used when no decision model answers. tools/judge.sh
-- carries the request to omp's judge role (`omp auth-gateway stdio`); this
-- module never sees a key. The model only chooses: every `need` is a sentence
-- copied from the message.

local C = require("./contracts")
local Progress = require("./progress")

local Reasons = {}

export type Facts = { open_todos: number?, blocked: { string }? }

-- tools/judge.sh reads the request body (JSON) on stdin (tern.process.run's
-- `stdin` option, Tern 0.9.7), asks omp's judge role (Contracts.JUDGE.omp_model)
-- and prints one JSON line: this shape, with the model that answered, or
-- `{ error }` when omp gave none. 7 s for omp; the host waits
-- Contracts.TIME.judge_total_s.
export type JudgeOut = {
	via: "omp"?,
	model: string?,
	answers: any?,
	usage: any?,
	error: string?,
}

-- Text helpers count Unicode characters, so a cut never splits a UTF-8 sequence.
-- Text that is not valid UTF-8 is cut by bytes.

local function trim(s: string): string
	return (string.gsub(string.gsub(s, "^%s+", ""), "%s+$", ""))
end

-- The first `limit` characters of `s`.
local function head(s: string, limit: number): string
	local length = utf8.len(s)
	if length == nil then
		return string.sub(s, 1, limit)
	end
	if length <= limit then
		return s
	end
	return string.sub(s, 1, (utf8.offset(s, limit + 1) :: number) - 1)
end

-- The last `limit` characters of `s`.
local function tail(s: string, limit: number): string
	return (Progress.tail(s, limit))
end

-- The message's sentences for the choice questions: code fences, table rows,
-- headings and list markers left out; the last Contracts.LIMIT.judge_text
-- characters only; at most Contracts.LIMIT.judge_sentences, the last. Each
-- sentence is a trimmed stretch of one line of the message, so it can be
-- copied back as written.
function Reasons.sentences(text: string): { string }
	local out: { string } = {}
	local fenced = false
	for line in string.gmatch(tail(text, C.LIMIT.judge_text), "[^\n]+") do
		local s = trim(line)
		if string.find(s, "^```") or string.find(s, "^~~~") then
			fenced = not fenced
		elseif not fenced and s ~= "" and string.sub(s, 1, 1) ~= "|" and not string.find(s, "^[%-%*_=:%s]+$") then
			s = string.gsub(s, "^[%-%*%+]%s+", "")
			s = string.gsub(s, "^%d+%.%s+", "")
			s = string.gsub(s, "^#+%s+", "")
			-- A sentence ends at . ? or ! when white space follows.
			local pos = 1
			while true do
				local stop, after = string.find(s, "[%.%?!]%s+", pos)
				if stop == nil or after == nil then
					break
				end
				local part = trim(string.sub(s, pos, stop))
				if part ~= "" then
					table.insert(out, part)
				end
				pos = after + 1
			end
			local rest = trim(string.sub(s, pos))
			if rest ~= "" then
				table.insert(out, rest)
			end
		end
	end
	local first = math.max(1, #out - C.LIMIT.judge_sentences + 1)
	if first == 1 then
		return out
	end
	return table.move(out, first, #out, 1, {})
end

local function label(index: number): string
	return "s" .. index
end

-- One choice question over the sentences (labels s1, s2, ...) and `none`.
local function choose(question: { instructions: string, none: string }, sentences: { string }): any
	local criteria: { [string]: string } = {}
	for index, sentence in sentences do
		criteria[label(index)] = sentence
	end
	criteria.none = question.none
	return { type = "choice", instructions = question.instructions, criteria = criteria }
end

-- The sentences of a finished turn for the choice questions: those of its
-- first reply (Reasons.sentences), then those of the end of each later reply
-- (LIMIT.judge_later, what the judge sees of it); at most
-- LIMIT.judge_sentences, the last.
function Reasons.turn_sentences(turn: { C.Reply }): { string }
	local out = Reasons.sentences(turn[1].text)
	if #turn == 1 then
		return out
	end
	for i = 2, #turn do
		for _, sentence in Reasons.sentences(tail(turn[i].text, C.LIMIT.judge_later)) do
			table.insert(out, sentence)
		end
	end
	local first = math.max(1, #out - C.LIMIT.judge_sentences + 1)
	return if first == 1 then out else table.move(out, first, #out, 1, {})
end

-- The System One request body (model set by tools/judge.sh) and its sentences,
-- for a finished turn: `turn` holds its complete replies, oldest first; the
-- last one ended it. A turn of one reply is asked as measured in wave 0
-- (`final_message`); a longer one as Contracts.JUDGE.turn: `reply` is the
-- first, `later_replies` the others, each with what came before it (`after`).
function Reasons.request(turn: { C.Reply }, facts: Facts): (any, { string })
	local sentences = Reasons.turn_sentences(turn)
	local blocked: { string } = facts.blocked or {}
	if #turn == 1 then
		return {
			state = {
				final_message = tail(turn[1].text, C.LIMIT.judge_text),
				open_todos = facts.open_todos or 0,
				blocked_reasons = blocked,
			},
			questions = {
				kind = {
					type = "choice",
					instructions = C.JUDGE.kind.instructions,
					criteria = C.JUDGE.kind.criteria,
				},
				need = choose(C.JUDGE.need, sentences),
				waits_for = choose(C.JUDGE.waits_for, sentences),
			},
		}, sentences
	end
	local later: { { after: string, text: string } } = {}
	for i = 2, #turn do
		table.insert(later, { after = C.after_label(turn[i].after or {}), text = tail(turn[i].text, C.LIMIT.judge_later) })
	end
	return {
		state = {
			reply = tail(turn[1].text, C.LIMIT.judge_text),
			later_replies = later,
			open_todos = facts.open_todos or 0,
			blocked_reasons = blocked,
		},
		questions = {
			kind = {
				type = "choice",
				instructions = C.JUDGE.turn.kind,
				criteria = C.JUDGE.kind.criteria,
			},
			need = choose({ instructions = C.JUDGE.turn.need, none = C.JUDGE.need.none }, sentences),
			waits_for = choose({ instructions = C.JUDGE.turn.waits_for, none = C.JUDGE.waits_for.none }, sentences),
		},
	}, sentences
end

-- The answer of one question: its choice and confidence, nil when malformed.
local function answer(answers: { [string]: any }, name: string): (string?, number?)
	local a = answers[name]
	if type(a) ~= "table" or type(a.choice) ~= "string" or type(a.confidence) ~= "number" then
		return nil, nil
	end
	return a.choice, a.confidence
end

-- The sentence a question chose, only at or above Contracts.THRESHOLD.sentence;
-- `none`, an unknown label and a weak choice all give nil.
local function chosen(answers: { [string]: any }, name: string, sentences: { string }): string?
	local choice, confidence = answer(answers, name)
	if choice == nil or confidence == nil or confidence < C.THRESHOLD.sentence then
		return nil
	end
	local index = tonumber(string.match(choice, "^s(%d+)$"))
	local sentence = if index ~= nil then sentences[index] else nil
	return if sentence ~= nil then head(sentence, C.LIMIT.need) else nil
end

local KINDS: { [string]: boolean } = { asks = true, offers = true, blocked = true, done = true, awaits = true }

-- The reason from the judge's output: `need` for asks and offers, `waits_for`
-- for blocked; `unsure` under the kind threshold; no sentence under its
-- threshold; nil for `{ error }` (the caller then uses Reasons.rules).
function Reasons.parse(out: JudgeOut, sentences: { string }): C.Reason?
	local answers = out.answers
	if out.error ~= nil or type(answers) ~= "table" then
		return nil
	end
	local kind, confidence = answer(answers, "kind")
	if kind == nil or confidence == nil or not KINDS[kind] then
		return nil
	end
	if confidence < C.THRESHOLD.kind then
		return { kind = "unsure", source = "judge", confidence = confidence }
	end
	local need: string? = nil
	if kind == "asks" or kind == "offers" then
		need = chosen(answers, "need", sentences)
	elseif kind == "blocked" or kind == "awaits" then
		need = chosen(answers, "waits_for", sentences)
	end
	return { kind = kind :: C.ReasonKind, source = "judge", need = need, confidence = confidence }
end

local ASK_PHRASES = { "do you want", "should i", "shall i" }
local OFFER_PHRASES = { "for you to review", "i can start", "let me know", "if you agree", "if you want" }

local function holds(lower: string, phrases: { string }): boolean
	for _, phrase in phrases do
		if string.find(lower, phrase, 1, true) then
			return true
		end
	end
	return false
end

-- Kinds of hidden message that bring another agent's message (Contracts.AFTER).
local AGENT_MESSAGE: { [string]: boolean } = { agent = true, ["irc:incoming"] = true }

-- The phrase-rule reason (source "rules") of a finished turn (its complete
-- replies, oldest first) when both judge paths fail.
function Reasons.rules(turn: { C.Reply }, facts: Facts): C.Reason
	for _, reason in facts.blocked or {} do
		local why = trim(reason)
		if why ~= "" then
			return { kind = "blocked", source = "rules", need = head(why, C.LIMIT.need) }
		end
	end
	local sentences = Reasons.turn_sentences(turn)
	for index = #sentences, 1, -1 do
		local sentence = sentences[index]
		local lower = string.lower(sentence)
		if string.sub(sentence, -1) == "?" or holds(lower, ASK_PHRASES) or string.find(lower, "^which%f[%W]") then
			return { kind = "asks", source = "rules", need = head(sentence, C.LIMIT.need) }
		end
	end
	-- A wait for another agent's reply holds through a rule check or a
	-- reminder, but another agent's message answers it: the awaits rule reads
	-- only the replies from the last one such a message made omp write. The
	-- kinds name neither the sender nor the request, so a message from one of
	-- two receivers, or from an unrelated agent, also ends the wait, as reading
	-- the last reply alone did before 0.69.0. Only a handoff with no id takes
	-- its wait from this kind (lib/links.luau); the handoff tool's own
	-- `expects_reply` decides the rest, and the judge reads the whole turn.
	local from = 1
	for i = 2, #turn do
		for _, kind in turn[i].after or {} do
			if AGENT_MESSAGE[kind] then
				from = i
			end
		end
	end
	local awaited = sentences
	if from > 1 then
		awaited = {}
		for i = from, #turn do
			for _, sentence in Reasons.sentences(tail(turn[i].text, C.LIMIT.judge_later)) do
				table.insert(awaited, sentence)
			end
		end
	end
	for _, sentence in awaited do
		local lower = string.lower(sentence)
		if (string.find(lower, "handed", 1, true) or string.find(lower, "sent", 1, true) or string.find(lower, "delegated", 1, true))
			and (string.find(lower, "wait", 1, true) or string.find(lower, "await", 1, true))
			and not holds(lower, { "not wait", "not await", "without wait", "without await", "don't wait", "won't wait" })
			and (string.find(lower, "reply", 1, true) or string.find(lower, "answer", 1, true) or string.find(lower, "result", 1, true)) then
			return { kind = "awaits", source = "rules", need = head(sentence, C.LIMIT.need) }
		end
	end
	for index = #sentences, 1, -1 do
		if holds(string.lower(sentences[index]), OFFER_PHRASES) then
			return { kind = "offers", source = "rules", need = head(sentences[index], C.LIMIT.need) }
		end
	end
	return { kind = "done", source = "rules" }
end

return Reasons
