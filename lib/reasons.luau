--!strict
-- Reasons for finished turns: the classifier's prompt and chat body
-- (Contracts.CLASSIFY and REQUEST_KINDS, measured 2026-11-08), the reason from
-- its answer, and the phrase rules used when it gives none. The host's omp
-- child (lib/gateway.luau, `omp auth-gateway stdio`) carries the request; this module never
-- sees a key. The model only copies and labels: every `need` is a quote of
-- the agent's text.

local C = require("./contracts")
local Progress = require("./progress")

local Reasons = {}

export type Facts = { open_todos: number?, blocked: { string }? }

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

-- A line with a code fence mark: its first byte; whether only white space
-- stands before the mark, whether only a list marker does, whether it starts
-- with ">", and whether nothing follows the mark.
type Fence = { bol: number, mark: string, start: boolean, listed: boolean, quote: boolean, bare: boolean }

-- The lines of `text` with a fence mark, in order. A line that holds the mark
-- again (```npm test```) is inline code and none.
local function fence_lines(text: string): { Fence }
	local out: { Fence } = {}
	for _, mark in { "```", "~~~" } do
		local past = if mark == "```" then "[^`]" else "[^~]"
		local at = string.find(text, mark, 1, true)
		while at ~= nil do
			local stop = string.find(text, "\n", at, true) or #text + 1
			local rest = string.find(text, past, at) or #text + 1
			local again = string.find(text, mark, rest, true)
			if again == nil or again >= stop then
				local bol = at
				while bol > 1 and string.byte(text, bol - 1) ~= 10 do
					bol -= 1
				end
				local before = trim(string.sub(text, bol, at - 1))
				table.insert(out, {
					bol = bol, mark = mark, start = before == "",
					listed = string.find(before, "^[%-%*%+]$") ~= nil or string.find(before, "^%d+%.$") ~= nil,
					quote = string.sub(before, 1, 1) == ">",
					bare = rest >= stop or string.find(string.sub(text, rest, stop - 1), "%S") == nil,
				})
			end
			at = string.find(text, mark, stop, true)
		end
	end
	table.sort(out, function(a: Fence, b: Fence): boolean
		return a.bol < b.bol
	end)
	return out
end

-- One forward scan of `text`: the lines that open or close a code block, by
-- their first byte ("fence": the line is left out; "after": it is read, then
-- the block opens), and whether a block is open after byte `cut`. A fence at
-- the start of a line opens or closes. One after other text only opens, and
-- only when the next fence at a line start is bare, so it closes that block.
-- A block that nothing closes says the scan is wrong: none is open at `cut`.
local function fences(text: string, cut: number): ({ [number]: string }, boolean)
	local lines = fence_lines(text)
	local toggles: { [number]: string } = {}
	local open, at_cut = false, false
	local ahead = 1 -- the first line-start fence after line `i`, or past the end
	for i, line in lines do
		while ahead <= i or (ahead <= #lines and not lines[ahead].start) do
			ahead += 1
		end
		local next_start = lines[ahead]
		if line.start then
			toggles[line.bol] = "fence"
		elseif not open and not line.quote and next_start ~= nil and next_start.bare and next_start.mark == line.mark then
			toggles[line.bol] = if line.listed then "fence" else "after"
		else
			continue
		end
		open = not open
		if line.bol <= cut then
			at_cut = not at_cut
		end
	end
	return toggles, at_cut and not open
end

-- The message's sentences for the phrase rules: code fences, table rows,
-- headings and list markers left out; the last `limit` characters only
-- (Contracts.LIMIT.reply_tail), with a code block that began before them
-- still open; at most Contracts.LIMIT.rule_sentences, the last. Each
-- sentence is a trimmed stretch of one line of the message, so it can be
-- copied back as written.
function Reasons.sentences(text: string, limit: number?): { string }
	local out: { string } = {}
	local kept = tail(text, limit or C.LIMIT.reply_tail)
	local cut = #text - #kept
	local toggles, fenced = fences(text, cut)
	for pos, line in string.gmatch(kept, "()([^\n]+)") do
		local s = trim(line)
		local toggle = toggles[cut + (pos :: any)]
		if toggle == "fence" then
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
		if toggle == "after" then
			fenced = not fenced
		end
	end
	local first = math.max(1, #out - C.LIMIT.rule_sentences + 1)
	if first == 1 then
		return out
	end
	return table.move(out, first, #out, 1, {})
end

-- The sentences of a finished turn for the phrase rules: those of its first
-- reply (Reasons.sentences), then those of the end of each later reply
-- (LIMIT.reply_later); at most LIMIT.rule_sentences, the last.
function Reasons.turn_sentences(turn: { C.Reply }): { string }
	local out = Reasons.sentences(turn[1].text)
	if #turn == 1 then
		return out
	end
	for i = 2, #turn do
		for _, sentence in Reasons.sentences(turn[i].text, C.LIMIT.reply_later) do
			table.insert(out, sentence)
		end
	end
	local first = math.max(1, #out - C.LIMIT.rule_sentences + 1)
	return if first == 1 then out else table.move(out, first, #out, 1, {})
end

-- A recheck (Contracts.CLASSIFY.recheck) -------------------------------------------

-- The items of the numbered or lettered lists in `blocks`, by label ("1",
-- "B"): the item's line and the indented lines under it, markdown left in.
-- A label used twice keeps its last item.
local function list_items(blocks: { Block }): { [string]: string }
	local out: { [string]: string } = {}
	for _, block in blocks do
		local current: string? = nil
		for line in string.gmatch(block.text .. "\n", "([^\n]*)\n") do
			local label, rest = string.match(line, "^%s*%**(%w%w?)[%.%)]%s+(.*)$")
			if label ~= nil then
				current = label
				out[label] = rest :: string
			elseif current ~= nil and string.match(line, "^%s+%S") ~= nil then
				out[current] ..= " " .. line
			else
				current = nil
			end
		end
	end
	return out
end

-- White space as one space, markdown marks gone, lower case: for a quote
-- found in an item whatever the marks around it.
local function plain(text: string): string
	return string.lower((string.gsub(string.gsub(text, "[%*`_]", ""), "%s+", " ")))
end

-- The pick the classifier made of a list whose items ask their own
-- questions, or nil. Seen 2026-11-16: a reply that lists seven decisions,
-- most with a question, and ends "Which item do you want to start with?"
-- came back in about one run of four as that closing pick alone, its options
-- the item labels, so the card showed number buttons and no ask per item.
-- A pick (`answer` choice or several) qualifies when two or more of its
-- options start with the label of a list item that asks a question of its
-- own, which no other request's quote ends inside. An item asks its own
-- question when it holds a "?" after its option's words (or, when the model
-- reworded the option, after a first sentence): an option that is itself a
-- question ("1. What is your name?", offered as a choice) does not count.
-- `answer`: the model's JSON object. Returns the pick's quote and those
-- labels, in option order.
function Reasons.merged_pick(answer: any, input: ClassifyInput): (string?, { string }?)
	if type(answer) ~= "table" or type(answer.requests) ~= "table" then
		return nil, nil
	end
	local items: { [string]: string }? = nil
	for _, q in answer.requests do
		if type(q) == "table" and (q.answer == "choice" or q.answer == "several") and type(q.options) == "table" and type(q.quote) == "string" then
			items = items or list_items(input.blocks)
			local labels: { string } = {}
			for _, o in q.options do
				local label, words = nil, nil
				if type(o) == "string" and string.find(o, "?", 1, true) == nil then
					label, words = string.match(o, "^%(?(%w%w?)[%.%)]%s+(.*)$")
				end
				local item = if label ~= nil then (items :: { [string]: string })[label] else nil
				if item ~= nil and not table.find(labels, label :: string) then
					local text = plain(item)
					local _, words_end = string.find(text, plain(words :: string), 1, true)
					local after = if words_end ~= nil then string.sub(text, words_end + 1) else (string.match(text, "^[^?]-[%.:!]%s(.*)$") or "")
					-- No question of its own, or one another request quotes.
					local covered = string.find(after, "?", 1, true) == nil
					for _, other in answer.requests do
						if covered then
							break
						end
						if other ~= q and type(other) == "table" and type(other.quote) == "string" then
							local tail = plain(other.quote)
							tail = string.sub(tail, math.max(1, #tail - 24))
							covered = string.match(tail, "%S") ~= nil and string.find(text, tail, 1, true) ~= nil
						end
					end
					if not covered then
						table.insert(labels, label :: string)
					end
				end
			end
			if #labels >= 2 then
				return q.quote, labels
			end
		end
	end
	return nil, nil
end

-- The body that asks once more after a merged pick (Reasons.merged_pick):
-- the first prompt, the model's answer (`answer_json`, its JSON object
-- encoded again) and a note that names the pick and the items.
function Reasons.recheck_body(input: ClassifyInput, model: string, answer_json: string, quote: string, labels: { string }): { [string]: any }
	local body = Reasons.classify_body(input, model)
	table.insert(body.messages, { role = "assistant", content = answer_json })
	table.insert(body.messages, { role = "user", content = string.format(C.CLASSIFY.recheck, quote, table.concat(labels, ", "), quote) })
	return body
end

-- The classifier ---------------------------------------------------------------

-- What the classifier reads (Contracts.CLASSIFY): the message that started the
-- turn (`opening`, from `who`: "the user or the system", or "another agent")
-- and the agent's visible text blocks in order, each with what came just
-- before it (`after`, a label from CLASSIFY.AFTER or Reasons.after_text).
-- `woke`: a message that answers a wait (Reasons.WAKES) came between the
-- block before and this one; the prompt does not show it.
export type Block = { after: string, text: string, woke: boolean? }
export type ClassifyInput = { opening: string, who: string, blocks: { Block } }

-- Kinds of hidden message (Contracts.AFTER) that answer a wait: a background
-- job's result, a process exit, another agent's message. A rule check, an
-- advisor review or a reminder does not. The kinds name neither the job nor
-- the sender, so any of them ends every wait written before it.
Reasons.WAKES = {
	["async-result"] = true,
	["launch-completion"] = true,
	agent = true,
	["irc:incoming"] = true,
} :: { [string]: boolean }

-- Whether `kinds` holds a kind that answers a wait.
function Reasons.wakes(kinds: { string }?): boolean
	for _, kind in kinds or {} do
		if Reasons.WAKES[kind] then
			return true
		end
	end
	return false
end

-- The words for what came before a text block that follows hidden messages
-- of these kinds: each label once, in order ("a rule check", "an advisor review
-- and a background job result"). A kind Contracts.AFTER does not name, and a
-- reply after no hidden entry (a stop hook), count as CLASSIFY.AFTER.hidden.
function Reasons.after_text(kinds: { string }): string
	local labels: { string } = {}
	for _, kind in kinds do
		local label = C.AFTER[kind] or C.CLASSIFY.AFTER.hidden
		if not table.find(labels, label) then
			table.insert(labels, label)
		end
	end
	if #labels == 0 then
		return C.CLASSIFY.AFTER.hidden
	end
	local last = table.remove(labels) :: string
	return if #labels == 0 then last else table.concat(labels, ", ") .. " and " .. last
end

-- Who sent the message that started the turn, in the prompt's words.
function Reasons.who(from_agent: boolean): string
	return if from_agent then C.CLASSIFY.WHO.agent else C.CLASSIFY.WHO.user
end

-- The blocks that fit C.LIMIT.classify_text characters of text, keeping the
-- end: the earliest blocks drop, and the earliest one kept is cut to its end
-- when it alone is too long. The input is not changed.
function Reasons.fit_blocks(blocks: { Block }, limit: number?): { Block }
	local room = limit or C.LIMIT.classify_text
	local kept: { Block } = {}
	for i = #blocks, 1, -1 do
		if room <= 0 then
			break
		end
		local block = blocks[i]
		local length = utf8.len(block.text) or #block.text
		if length > room then
			table.insert(kept, 1, { after = block.after, text = tail(block.text, room), woke = block.woke })
			break
		end
		table.insert(kept, 1, block)
		room -= length
	end
	return kept
end

-- The prompt, assembled as the comment above Contracts.CLASSIFY says. Pure:
-- callable from plain `luau` (no `tern`).
function Reasons.classify_prompt(input: ClassifyInput): string
	local k = C.CLASSIFY
	local kinds: { string } = {}
	for n, entry in C.REQUEST_KINDS do
		table.insert(kinds, string.format("%d. %s \u{2014} %s Excludes: %s", n, entry.name, entry.definition, entry.excludes))
	end
	local blocks: { string } = { k.blocks_head }
	for _, block in input.blocks do
		table.insert(blocks, "[after " .. block.after .. "]\n<<<\n" .. block.text .. "\n>>>")
	end
	return table.concat({
		k.head,
		"\n\n",
		k.schema,
		"\n\n",
		k.rules,
		"\n\nCategories for \"what the user must do\":\n",
		table.concat(kinds, "\n"),
		"\n0. none of these",
		"\n\n",
		string.format(k.opening_head, input.who),
		"\n<<<\n",
		input.opening,
		"\n>>>\n\n",
		table.concat(blocks, "\n"),
	})
end

-- The thinking levels a selector may end with (`provider/id:high`). omp's
-- gateway uses the selector for the model only and drops the suffix, so the
-- body carries the level as `reasoning_effort` instead; omp's `off` is the
-- gateway's `none`. Any other suffix stays part of the selector (a model id
-- such as `…:thinking`), and a role (`@smol`) never has one.
local LEVELS: { [string]: string } = {
	off = "none", none = "none", minimal = "minimal", low = "low",
	medium = "medium", high = "high", xhigh = "xhigh", max = "max",
}

-- The model and the reasoning effort for a selector: its own level when it
-- ends with one, else Contracts.CLASSIFY.reasoning.
function Reasons.model_effort(model: string): (string, string)
	local base, suffix = string.match(model, "^([^@].*):([%a]+)$")
	local level = if suffix ~= nil then LEVELS[suffix] else nil
	if base ~= nil and level ~= nil then
		return base, level
	end
	return model, C.CLASSIFY.reasoning
end

-- The chat-completions body for `model` (a selector or an omp role).
function Reasons.classify_body(input: ClassifyInput, model: string): { [string]: any }
	local selector, effort = Reasons.model_effort(model)
	return {
		model = selector,
		messages = { { role = "user", content = Reasons.classify_prompt(input) } },
		max_tokens = C.CLASSIFY.max_tokens,
		reasoning_effort = effort,
	}
end

-- Runs of white space as one space, so a quote copied across a line break
-- still matches the text.
local function collapse(text: string): string
	return (string.gsub(text, "%s+", " "))
end

-- The reason from the classifier's answer (the JSON object the model wrote),
-- or nil when it is not shaped like one (the caller then uses Reasons.rules).
-- A request is valid with a non-empty `quote` and an integer `category` from 1
-- to #REQUEST_KINDS; at most LIMIT.requests are kept, in the agent's order:
-- the order of their quotes in the text, not the order of the classifier's
-- list, which can differ (2026-11-26: a reply numbered "1. Upstream issue",
-- "2. Kata route", the classifier listed the route first, and the card's
-- marks and the field's "1." and "2." lines named them the other way round).
-- A quote's place is in the LAST block that holds it, the newest reply, which
-- the card marks: in that turn an earlier reply had asked the route question
-- in the same words and the issue in other words, so by first places the
-- route still came first (0.267.2).
-- A request whose quote is not copied stays after the one the classifier
-- listed before it (first when none).
-- A quote that is not in one block of the text the classifier read (white
-- space collapsed) is not copied text: the request keeps its kind with `quote = ""`, and its
-- quote is never a `need`. Entries that are not valid requests are dropped;
-- when the model wrote some and none is valid, the answer is no answer.
--   a request to do something: `asks`, `requests`, `need` = the main
--             request's quote (Contracts.main_request);
--   else a wait on someone else (`waits`): `awaits`, `need` = its quote;
--   neither: `done`.
-- Requests that are all Wait or refrain ask for no action, so they do not
-- make the turn `asks`; the card marks no wait request anyway. Seen
-- 2026-11-20: a report's tip "Do not point omp's archive folder at the
-- NAS." came back as the turn's only request, a refrain, in 5 to 8 runs of
-- 10, and the card asked. A prompt rule that called advice no request
-- removed it but lost requests the user answered on the card bench, which
-- had no turn whose only requests were waits in six runs.
-- A wait counts only when it is still open at the end of the turn: its quote
-- is in a block after the last message that answers a wait (`Block.woke`).
-- In a turn with no such message, a wait whose quote is not in the text is
-- still a wait, with no need; after one, such a wait cannot be placed after
-- it, so it does not count. A request stays whatever came after it: only the
-- user answers one.
function Reasons.classify_reason(answer: any, input: ClassifyInput): C.Reason?
	if type(answer) ~= "table" or type(answer.requests) ~= "table" then
		return nil
	end
	-- Each block is checked on its own: a quote that runs over two blocks is
	-- not text the agent wrote in one piece. The last block from `first` on
	-- that holds `quote` and the byte it starts at there (white space
	-- collapsed), or nil when it is not copied text.
	local collapsed: { string }? = nil
	local function place(quote: string, first: number): (number?, number?)
		if collapsed == nil then
			local list: { string } = {}
			for _, block in input.blocks do
				table.insert(list, collapse(block.text))
			end
			collapsed = list
		end
		local wanted = collapse(quote)
		local list = collapsed :: { string }
		for i = #list, first, -1 do
			local at = string.find(list[i], wanted, 1, true)
			if at ~= nil then
				return i, at
			end
		end
		return nil, nil
	end
	local raw = answer.requests :: { any }
	local requests: { C.Request } = {}
	-- Each request's place in the text: its quote's block and byte, then
	-- its place in the classifier's list.
	local spots: { [C.Request]: { number } } = {}
	local last_block, last_at = 0, 0
	for _, item in raw do
		if #requests >= C.LIMIT.requests then
			break
		end
		if type(item) == "table" and type(item.quote) == "string" and string.match(item.quote, "%S") ~= nil
			and type(item.category) == "number" and item.category == math.floor(item.category)
			and item.category >= 1 and item.category <= #C.REQUEST_KINDS then
			local quote = trim(item.quote)
			local answer = C.request_answer(item.answer)
			local options = C.request_options(item.options, answer)
			local block, at = place(quote, 1)
			local request: C.Request = {
				quote = if block ~= nil then head(quote, C.LIMIT.need) else "",
				kind = C.REQUEST_KINDS[item.category].id :: C.RequestKind,
				-- The classifier's own words and flags (lib/asks.luau).
				need = if type(item.need) == "string" and string.match(item.need, "%S") ~= nil then head(trim(item.need), C.LIMIT.need) else nil,
				required = if type(item.required) == "boolean" then item.required else nil,
				only_user = if type(item.only_user) == "boolean" then item.only_user else nil,
				answer = answer,
				-- What a pick offers and what the agent recommends (0.128.0).
				options = options,
				recommended = C.request_recommended(item.recommended, options, answer),
			}
			if block ~= nil and at ~= nil then
				last_block, last_at = block, at
			end
			table.insert(requests, request)
			spots[request] = { last_block, last_at, #requests }
		end
	end
	table.sort(requests, function(a: C.Request, b: C.Request): boolean
		local sa, sb = spots[a], spots[b]
		for i = 1, 3 do
			if sa[i] ~= sb[i] then
				return sa[i] < sb[i]
			end
		end
		return false
	end)
	local acts = false
	for _, request in requests do
		if request.kind ~= "wait" then
			acts = true
			break
		end
	end
	if acts then
		local main = C.main_request(requests) :: C.Request
		return { kind = "asks", source = "classifier", need = if main.quote ~= "" then main.quote else nil, requests = requests }
	end
	if #requests == 0 and next(raw) ~= nil then
		return nil
	end
	-- The first block a wait can still be open in.
	local open_from = 1
	for i, block in input.blocks do
		if block.woke then
			open_from = i
		end
	end
	for _, wait in if type(answer.waits) == "table" then answer.waits else {} do
		if type(wait) == "table" and type(wait.quote) == "string" and string.match(wait.quote, "%S") ~= nil then
			local quote = trim(wait.quote)
			if place(quote, open_from) ~= nil then
				return { kind = "awaits", source = "classifier", need = head(quote, C.LIMIT.need) }
			elseif open_from == 1 then
				return { kind = "awaits", source = "classifier" }
			end
		end
	end
	return { kind = "done", source = "classifier" }
end

-- The mid-turn request (Contracts.TurnFacts.midturn, kind `midturn`) in the
-- classifier's answer about a working agent's newest text (`input`: the
-- turn's prompt and that text as its one block; the prompt is the finished
-- turn's, unchanged). Only requests for an action count (not a wait) that
-- the agent cannot go on without (`required`) and that only you can do
-- (`only_user`): without the last, an agent's notes to itself ("Commit and
-- run full suite.") count too (on 30 days of the user's sessions: 80 of 89
-- real requests kept, and 10 more false ones in 250 quiet texts without it).
-- `need` is the main kept request's quote, else its own words; `at` is when
-- omp wrote the text. The second result: the answer was shaped like one
-- (Reasons.classify_reason), so nil with true means no request.
function Reasons.midturn(answer: any, input: ClassifyInput, at: number): (C.Reason?, boolean)
	local reason = Reasons.classify_reason(answer, input)
	if reason == nil then
		return nil, false
	end
	local kept: { C.Request } = {}
	for _, request in reason.requests or {} do
		if request.kind ~= "wait" and request.required == true and request.only_user == true then
			table.insert(kept, request)
		end
	end
	if #kept == 0 then
		return nil, true
	end
	local main = C.main_request(kept) :: C.Request
	local need = if main.quote ~= "" then main.quote else main.need
	return { kind = "midturn", source = "classifier", need = need, requests = kept, at = at }, true
end

-- A stored classifier mid-turn request (`turns_v2` facts.midturn) that a
-- host reload may take back (host.luau Proc.mid_seed), else nil. One the size
-- limit stored without its need words and requests (host.luau `exported`,
-- level 6) is not: its card would say only "Waiting for you", so the
-- classifier reads the text again. A `needs_you` request (signal) comes
-- back from the transcript and needs no seed.
function Reasons.midturn_seed(raw: any): C.Reason?
	if type(raw) ~= "table" or raw.kind ~= "midturn" or raw.source ~= "classifier" or type(raw.at) ~= "number" then
		return nil
	end
	if type(raw.need) ~= "string" and type(raw.requests) ~= "table" then
		return nil
	end
	return raw
end

-- The phrases below are Lua patterns without other magic characters. A
-- phrase starts a word (`%f[%w]`) so "sent" is not found in "present"; where
-- it also ends one (`%f[%W]`), "should i" is not found in "should improve".
local ASK_PHRASES = { "%f[%w]do you want%f[%W]", "%f[%w]should i%f[%W]", "%f[%w]shall i%f[%W]" }
local OFFER_PHRASES = {
	"%f[%w]for you to review%f[%W]", "%f[%w]i can start%f[%W]", "%f[%w]let me know%f[%W]",
	"%f[%w]if you agree", "%f[%w]if you want",
}
local HANDED_PHRASES = { "%f[%w]handed%f[%W]", "%f[%w]sent%f[%W]", "%f[%w]resent%f[%W]", "%f[%w]delegated%f[%W]",
	"%f[%w]redelegated%f[%W]" }
-- These may go on: "waiting", "replying", "results".
local WAIT_PHRASES = { "%f[%w]wait", "%f[%w]await" }
local REPLY_PHRASES = { "%f[%w]reply", "%f[%w]answer", "%f[%w]result", "%f[%w]unanswered" }
-- Inside a word too: "cannot wait" is no wait.
local NO_WAIT_PHRASES = { "not wait", "not await", "without wait", "without await", "don't wait", "won't wait" }

local function holds(lower: string, phrases: { string }): boolean
	for _, phrase in phrases do
		if string.find(lower, phrase) then
			return true
		end
	end
	return false
end

-- A sentence wrapped whole in bold, without the marks.
local function unbold(sentence: string): string?
	return string.match(sentence, "^%*%*(.+)%*%*$") or string.match(sentence, "^__(.+)__$")
end

-- The last line of `text` with something on it, trimmed.
local function last_line(text: string): string
	local stop = #text
	while stop > 0 and string.find(text, "^%s", stop) do
		stop -= 1
	end
	local from = stop
	while from > 1 and string.byte(text, from - 1) ~= 10 do
		from -= 1
	end
	return trim(string.sub(text, from, stop))
end

-- Whether the sentence at `index` asks by itself; `reply` is the turn's last
-- reply. Two marks may close a question: the brackets of "(or should we
-- wait?)", and bold around one sentence that ends the reply's last line, not
-- in a list, after a full sentence. A heading, a label, a quote, italics or a
-- title in brackets report a text.
local function asks(sentences: { string }, index: number, reply: string): boolean
	local sentence = sentences[index]
	if string.sub(sentence, -1) == "?" or string.find(string.lower(sentence), "^which%f[%W]")
		or string.find(sentence, "%([Oo]r%f[%W][^()]*%?%)$") or string.find(sentence, "%[[Oo]r%f[%W][^%[%]]*%?%]$") then
		return true
	end
	local bare = if index == #sentences then unbold(sentence) else nil
	if bare == nil or string.find(bare, "**", 1, true)
		or not (string.sub(bare, -1) == "?" or string.find(string.lower(bare), "^which%f[%W]"))
		or (index > 1 and not string.find(sentences[index - 1], "[%.%?!]$")) then
		return false
	end
	local line = last_line(reply)
	return string.sub(line, -#sentence) == sentence
		and not string.find(line, "^[%-%*%+]%s") and not string.find(line, "^%d+[%.%)]%s")
end

-- The phrase-rule reason (source "rules") of a finished turn (its complete
-- replies, oldest first) when the classifier gives no answer.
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
		if asks(sentences, index, turn[#turn].text) or holds(lower, ASK_PHRASES) then
			return { kind = "asks", source = "rules", need = head(sentence, C.LIMIT.need) }
		end
	end
	-- A wait holds through a rule check or a reminder, but a message that
	-- answers a wait (Reasons.WAKES) ends it: the awaits rule reads only the
	-- replies from the last one such a message made omp write. The kinds name
	-- neither the sender nor the job, so a message from one of two receivers,
	-- or from an unrelated agent, also ends the wait. Only a message with no id
	-- takes its wait from this kind (lib/links.luau); the `simul_message` tool's own
	-- `expects_reply` decides the rest.
	local from = 1
	for i = 2, #turn do
		if Reasons.wakes(turn[i].after) then
			from = i
		end
	end
	local awaited = sentences
	if from > 1 then
		awaited = {}
		for i = from, #turn do
			for _, sentence in Reasons.sentences(turn[i].text, C.LIMIT.reply_later) do
				table.insert(awaited, sentence)
			end
		end
	end
	for _, sentence in awaited do
		local lower = string.lower(sentence)
		if holds(lower, HANDED_PHRASES) and holds(lower, WAIT_PHRASES) and not holds(lower, NO_WAIT_PHRASES)
			and holds(lower, REPLY_PHRASES) then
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

-- A reminder of an earlier request counts as a request and follows the same
-- queue rules. For example: "The release decisions in my last message still
-- need your answer." The classifier reads one turn and copies the reminder
-- as the request. The card shows the requests from the earlier classified
-- turn. This changes neither the lane, the queue nor the classifier.
local BACK_PHRASES = {
	"%f[%w]last message", "%f[%w]previous message", "%f[%w]earlier message", "%f[%w]last reply",
	"%f[%w]previous reply", "%f[%w]earlier reply", "%f[%w]last turn", "%f[%w]previous turn", "%f[%w]last update",
	"%f[%w]previous update", "%f[%w]last report", "%f[%w]previous report", "%f[%w]still need your",
	"%f[%w]still needs your", "%f[%w]still waiting for your", "%f[%w]still waiting on your",
	"%f[%w]still awaiting your",
}

-- Whether a classified `asks` points back to an earlier message: its need or a
-- request's quote holds one of BACK_PHRASES.
function Reasons.refers_back(reason: C.Reason): boolean
	if reason.kind ~= "asks" or reason.source ~= "classifier" then
		return false
	end
	if reason.need ~= nil and holds(string.lower(reason.need), BACK_PHRASES) then
		return true
	end
	for _, request in reason.requests or {} do
		if holds(string.lower(request.quote), BACK_PHRASES) then
			return true
		end
	end
	return false
end

-- The earlier requests a new turn's reason keeps, from the reason of the
-- pane's turn before it (`previous`, its message written at `at`); nil when
-- the new reason does not point back or the turn before asked nothing with a
-- quote. A reminder of a reminder keeps the first turn's requests.
function Reasons.earlier(previous: C.Reason?, at: number?, reason: C.Reason): C.Earlier?
	if previous == nil or not Reasons.refers_back(reason) then
		return nil
	end
	if previous.earlier ~= nil and Reasons.refers_back(previous) then
		return previous.earlier
	end
	if previous.kind ~= "asks" or previous.source ~= "classifier" then
		return nil
	end
	local requests: { C.Request } = {}
	for _, request in previous.requests or {} do
		if request.quote ~= "" and #requests < C.LIMIT.requests then
			table.insert(requests, request)
		end
	end
	return if #requests > 0 then { at = at, requests = requests } else nil
end

return Reasons
