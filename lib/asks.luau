--!strict
-- What a finished turn asks, marked on the reply (user, 2026-11-11, after
-- the quick-actions prototype: "draw the questions onto the actual model
-- response … a little affordance indicator is placed on highlighted text in
-- the model response. The user can tap it and that opens a little pop-out to
-- answer"; "build it. gated in settings, default on (if classifier is on)").
--
-- The classifier copies out each request with the agent's exact words
-- (`quote`), its kind, what you must do in plain words (`need`), whether the
-- agent can go on without it (`required`) and whether only you can do it
-- (`only_user`). The open card marks each quote where the reply has it; a
-- tap opens the request's answers (lib/v_asks.luau). An answer writes one
-- line into the card's own field, so nothing goes until you send it, and
-- you read and change what goes:
--
--   1. “Should the new rules replace the old ones or sit beside them?”: yes
--   2. Give the account name for the rules: user@example.com
--
-- The field is the answers' only copy: Asks.read finds them in its lines, so
-- an edit there changes the answer, a reload loses nothing, and lines of
-- your own stay after the answers.
--
-- Pure: the window draws (lib/v_asks.luau) and the roster acts (roster.luau
-- `ask-` acts) through this file.

local C = require("./contracts")

local Asks = {}

export type Item = {
	n: number,
	group: C.RequestGroup,
	need: string?, -- the classifier's words for what you must do
	quote: string, -- the agent's own words ("" when the classifier's were not)
	required: boolean,
	agent_can: boolean, -- the agent could do it itself (only_user false)
	answer: C.RequestAnswer?, -- what answers it (C.Request)
	-- The request's kind, the options the agent names (C.request_options)
	-- and the one it recommends: its index, or "yes" / "no" (0.128.0).
	kind: string?,
	options: { string }?,
	rec: number?,
	rec_yn: string?,
}

-- Whether marks are on: the setting, and the classifier (with it off the
-- phrase rules give no requests, and their one question may be the wrong
-- one).
function Asks.on(settings: C.Settings?): boolean
	return settings ~= nil and settings.ask_marks ~= false and settings.classify_model ~= "off"
end

-- What this agent's finished turn asks, in the agent's order: the
-- classifier's requests. None while it works or for a phrase-rules reason.
function Asks.items(agent: C.Agent): { Item }
	local out: { Item } = {}
	local r = agent.reason
	if r == nil or agent.state ~= "idle" or r.source ~= "classifier" or r.requests == nil then
		return out
	end
	for _, q in r.requests do
		local group = C.request_group(q.kind)
		if group ~= nil and (q.quote ~= "" or (q.need or "") ~= "") then
			local rec, rec_yn = nil :: number?, nil :: string?
			if q.recommended ~= nil and q.options ~= nil then
				rec = table.find(q.options, q.recommended)
			elseif q.recommended == "yes" or q.recommended == "no" then
				rec_yn = q.recommended
			end
			table.insert(out, {
				n = #out + 1,
				group = group,
				need = if q.need ~= nil and q.need ~= "" then q.need else nil,
				quote = q.quote,
				required = q.required ~= false,
				agent_can = q.only_user == false,
				answer = q.answer,
				kind = q.kind,
				options = q.options,
				rec = rec,
				rec_yn = rec_yn,
			})
		end
	end
	return out
end

-- The answers -------------------------------------------------------------------

-- Each answer's words in the reply ("" for one you write).
Asks.WORDS = {
	yes = "yes",
	no = "no",
	call = "your call, go with what you recommend",
	answer = "",
	done = "done",
	you = "go ahead, you do it",
	later = "not now",
	ok = "ok",
	advise = "which do you recommend, and why?",
	works = "looks good",
	fails = "problem: ",
} :: { [string]: string }

-- `rec`: the agent recommends it; `option`: the option's index; `toggle`:
-- one of several that can all be on.
export type Choice = { id: string, label: string, rec: boolean?, option: number?, toggle: boolean? }

-- The answers a request takes, by what answers it (0.128.0; user,
-- 2026-11-15: "some of the questions are not yes/no", design A of the
-- askopts prototype): a pick shows its options, a star on the one the agent
-- recommends, and "your call" and "advise me" only when it recommends none;
-- "which of these" shows toggles; a yes-or-no question yes and no; an open
-- question write first; a check looks good or problem. Write is on every
-- decision.
function Asks.choices(it: Item): { Choice }
	local opts = it.options
	local pickable = (it.group == "decide" or it.group == "tell") and opts ~= nil
	if pickable and (it.answer == "several" or it.answer == "choice") then
		local out: { Choice } = {}
		for k, o in opts :: { string } do
			table.insert(out, { id = "o" .. k, label = o, option = k, toggle = it.answer == "several", rec = it.rec == k })
		end
		if it.answer == "choice" and it.rec == nil then
			table.insert(out, { id = "call", label = "your call" })
			table.insert(out, { id = "advise", label = "advise me" })
		end
		table.insert(out, { id = "answer", label = "write" })
		return out
	elseif it.group == "decide" and it.answer == "choice" then
		return { { id = "call", label = "your call" }, { id = "advise", label = "advise me" }, { id = "answer", label = "write" } }
	elseif (it.group == "decide" or it.group == "tell") and (it.answer == "open" or it.answer == "several") then
		return { { id = "answer", label = "write" }, { id = "call", label = "your call" }, { id = "later", label = "later" } }
	elseif it.group == "decide" then
		return { { id = "yes", label = "yes", rec = it.rec_yn == "yes" }, { id = "no", label = "no", rec = it.rec_yn == "no" }, { id = "answer", label = "write" } }
	elseif it.group == "tell" then
		local list: { Choice } = { { id = "answer", label = "answer" } }
		if it.agent_can then
			table.insert(list, { id = "call", label = "your call" })
		end
		table.insert(list, { id = "later", label = "later" })
		return list
	elseif it.group == "step" and it.kind == "check" then
		return { { id = "works", label = "looks good" }, { id = "fails", label = "problem" }, { id = "later", label = "later" } }
	elseif it.group == "step" and it.agent_can then
		return { { id = "you", label = "you do it" }, { id = "done", label = "done" }, { id = "later", label = "later" } }
	elseif it.group == "wait" then
		return { { id = "ok", label = "ok" } }
	end
	return { { id = "done", label = "done" }, { id = "later", label = "later" } }
end

local function clip(text: string, n: number): string
	if (utf8.len(text) or #text) <= n then
		return text
	end
	return string.sub(text, 1, (utf8.offset(text, n) or n) - 1) .. "…"
end

-- The agent's own label of an option ("1" of "1. Wait until …", "A" of
-- "A"), or nil.
function Asks.tag(option: string): string?
	return string.match(option, "^(%w)[%.%)]%s") or string.match(option, "^(%u)$") or string.match(option, "^%((%w)%)%s")
end

-- The separator of a several-answer line: ", " ("smol, vision"), else the
-- first of "; ", " | " and " |2| ", " |3| ", … that no option holds, so a
-- line always reads back as the set it was written from.
function Asks.sep(it: Item): string
	local function free(sep: string): boolean
		for _, o in it.options or {} do
			if string.find(o, sep, 1, true) ~= nil then
				return false
			end
		end
		return true
	end
	for _, sep in { ", ", "; ", " | " } do
		if free(sep) then
			return sep
		end
	end
	local n = 2
	while not free(" |" .. n .. "| ") do
		n += 1
	end
	return " |" .. n .. "| "
end

-- The options a several-answer line holds, by index; nil when a part is no
-- option (then the line is your own words).
function Asks.members(it: Item, rest: string): { [number]: boolean }?
	local opts = it.options
	if opts == nil or rest == "" then
		return nil
	end
	local sep = Asks.sep(it)
	local set: { [number]: boolean } = {}
	local at = 1
	while at <= #rest + 1 do
		local s, e = string.find(rest, sep, at, true)
		local part = string.sub(rest, at, (s or #rest + 1) - 1)
		local k = table.find(opts, part)
		if k == nil then
			return nil
		end
		set[k] = true
		if s == nil then
			break
		end
		at = (e :: number) + 1
	end
	return set
end

-- What a quick reply's option button names, so a tap that comes after the
-- card asks another pick sends nothing (the agent's state time stays the
-- same when a turn ends between two polls): the question and the option's
-- words, in hex, so the act's value holds no separator of its own.
function Asks.pick_key(it: Item, k: number): string?
	local o = if it.options ~= nil then (it.options :: { string })[k] else nil
	if o == nil then
		return nil
	end
	return (string.gsub(it.quote .. "\0" .. o, ".", function(c: string): string
		return string.format("%02x", string.byte(c))
	end))
end

-- The words an answer puts in the reply; nil for an id the request does
-- not take.
function Asks.word(it: Item, id: string): string?
	if id == "set" then
		return if it.answer == "several" then "" else nil
	end
	local k = tonumber(string.match(id, "^o(%d+)$") or "")
	if k ~= nil then
		return if it.options ~= nil then (it.options :: { string })[k] else nil
	end
	return Asks.WORDS[id]
end

function Asks.label(it: Item, pick: string, rest: string?): string
	local k = tonumber(string.match(pick, "^o(%d+)$") or "")
	if k ~= nil and it.options ~= nil then
		local o = (it.options :: { string })[k] or ""
		return Asks.tag(o) or clip(o, 18)
	elseif pick == "set" then
		local set = Asks.members(it, rest or "") or {}
		local tags: { string } = {}
		local count = 0
		for k2, o in it.options or {} do
			if set[k2] then
				count += 1
				table.insert(tags, Asks.tag(o) or "")
			end
		end
		return if table.find(tags, "") == nil then table.concat(tags, " ") else count .. " picked"
	end
	for _, c in Asks.choices(it) do
		if c.id == pick then
			return c.label
		end
	end
	-- "your call on all" can give a request an answer its own list has not.
	return ({ call = "your call", you = "you do it", answer = "write" } :: { [string]: string })[pick] or pick
end

-- How a request reads in the reply: a decision by the agent's own question
-- in quotes ("yes" answers it, where it would not answer the classifier's
-- "decide what to do about …"), the rest by the classifier's words.
-- One line: the field reads answers back line by line.
local function flat(text: string): string
	return (string.gsub(text, "%s+", " "))
end

function Asks.words(it: Item): string
	-- An option or your words answer the classifier's words ("Choose which
	-- option to build: 1. …"); only a yes-or-no question keeps the agent's
	-- own, which "yes" answers.
	local by_need = it.group == "decide" and (it.answer == "choice" or it.answer == "several" or it.answer == "open")
	if (it.group ~= "decide" or by_need) and it.need ~= nil then
		local w = flat(it.need :: string)
		return string.upper(string.sub(w, 1, 1)) .. string.sub(w, 2)
	end
	if it.quote == "" then
		return flat(it.need or "")
	end
	return "“" .. clip(flat(it.quote), 90) .. "”"
end

-- The start of request `it`'s line, numbered when the turn asks more than
-- one thing.
function Asks.prefix(items: { Item }, it: Item): string
	return (if #items > 1 then it.n .. ". " else "") .. Asks.words(it) .. ": "
end

-- The start of a line written before 0.128.0, when a pick or an open
-- decision read by the agent's question too; nil when it is the same. A
-- field saved then still reads back, and the next pick rewrites the line.
local function old_prefix(items: { Item }, it: Item): string?
	if it.group ~= "decide" or it.quote == "" or not (it.answer == "choice" or it.answer == "several" or it.answer == "open") then
		return nil
	end
	return (if #items > 1 then it.n .. ". " else "") .. "“" .. clip(flat(it.quote), 90) .. "”: "
end

-- The field read back: the pick of each request whose line is there (words
-- that are not one of the answers' are ones you wrote: `answer`, empty while
-- you have not written them), your words on those lines, and your other
-- lines, blank ones included, which every pick keeps after the answers.
function Asks.read(items: { Item }, field: string): ({ [number]: string }, { [number]: string }, { string })
	local picks: { [number]: string } = {}
	local typed: { [number]: string } = {}
	local extra: { string } = {}
	for raw in string.gmatch(field .. "\n", "([^\n]*)\n") do
		local line = string.gsub(raw :: string, "\r$", "")
		do
			local hit = false
			for _, it in items do
				local head = Asks.prefix(items, it)
				local old = old_prefix(items, it)
				if string.sub(line, 1, #head) ~= head and old ~= nil and string.sub(line, 1, #old) == old then
					head = old
				end
				if string.sub(line, 1, #head) == head then
					local rest = string.sub(line, #head + 1)
					local id = "answer"
					for key, words in Asks.WORDS do
						if rest ~= "" and words == rest then
							id = key
						end
					end
					-- An option, the options of a several-answer line, or a
					-- problem you describe.
					if rest ~= "" then
						local k = if it.options ~= nil then table.find(it.options :: { string }, rest) else nil
						if it.answer == "several" and Asks.members(it, rest) ~= nil then
							id = "set"
						elseif k ~= nil then
							id = "o" .. k
						elseif string.sub(rest, 1, #Asks.WORDS.fails) == Asks.WORDS.fails then
							id = "fails"
						end
					end
					picks[it.n], typed[it.n], hit = id, rest, true
					break
				end
			end
			if not hit then
				table.insert(extra, line)
			end
		end
	end
	-- Blank lines at the end (and the one the last answer line ends with)
	-- are no words of yours.
	while #extra > 0 and string.match(extra[#extra], "%S") == nil do
		table.remove(extra)
	end
	if next(picks) == nil then
		while #extra > 0 and string.match(extra[1], "%S") == nil do
			table.remove(extra, 1)
		end
	end
	return picks, typed, extra
end

-- The requests the field answers: a line you write counts once it has
-- words.
function Asks.answered(picks: { [number]: string }, typed: { [number]: string }): { [number]: boolean }
	local out: { [number]: boolean } = {}
	for n, pick in picks do
		if pick ~= "answer" or string.match(typed[n] or "", "%S") ~= nil then
			out[n] = true
		end
	end
	return out
end

-- The reply the picks make: one line per answered request in the agent's
-- order, your words on the lines you write (`typed`), your other lines
-- (`extra`) after them; and the character where the line of request `at`
-- ends, for the field's caret.
function Asks.compose(items: { Item }, picks: { [number]: string }, typed: { [number]: string }?, extra: { string }?, at: number?): (string, number?)
	local lines: { string } = {}
	local cursor: number? = nil
	local size = 0
	for _, it in items do
		local pick = picks[it.n]
		if pick ~= nil then
			-- A several-answer line and a problem keep the words read
			-- back or set by the act (`typed`).
			local own = pick == "answer" or pick == "set" or pick == "fails"
			local rest: string = if own then ((typed or {} :: { [number]: string })[it.n] or Asks.WORDS[pick] or "") else Asks.word(it, pick) or ""
			local line = Asks.prefix(items, it) .. rest
			if #lines > 0 then
				size += 1
			end
			table.insert(lines, line)
			size += utf8.len(line) or #line
			if it.n == at then
				cursor = size
			end
		end
	end
	for _, line in extra or {} do
		table.insert(lines, line)
	end
	return table.concat(lines, "\n"), cursor
end

-- The marks ------------------------------------------------------------------------

-- A run of a marked block: plain text, or request `mark`'s quote.
export type Run = { text: string, mark: number? }
-- A line of a marked block (a paragraph is one line; a list, one per item).
-- `num`: an ordered item's own number ("1."), which the agent's options
-- refer to (a bullet before 0.128.0).
export type Line = { key: string, item: boolean, head: boolean, runs: { Run }, num: string? }
-- The reply in parts: markdown as it was, or a block that holds marks.
export type Part = { key: string, md: string?, lines: { Line }? }
export type Layout = {
	parts: { Part },
	-- Each marked request's node path after the reply's own node.
	paths: { [number]: string },
	-- The marked requests in the reply's order.
	order: { number },
}

-- The reply's blocks: runs of lines between blank lines (a fenced code
-- block whole), each with its first and last byte.
function Asks.blocks(text: string): { { s: number, e: number, code: boolean } }
	local out: { { s: number, e: number, code: boolean } } = {}
	local start: number?, stop = nil, 0
	local fence: string? = nil
	local code = false
	for ls, raw, le in string.gmatch(text .. "\n", "()([^\n]*)()\n") do
		local line = raw :: string
		if string.match(line, "^%s*$") ~= nil and fence == nil then
			if start ~= nil then
				table.insert(out, { s = start :: number, e = stop, code = code })
				start, code = nil, false
			end
		else
			if start == nil then
				start = ls :: number
			end
			stop = (le :: number) - 1
			-- A fence opens with three or more ` or ~, and closes with a run of
			-- the same character at least as long and nothing after it.
			local run = string.match(line, "^%s*(```+)") or string.match(line, "^%s*(~~~+)")
			if run ~= nil then
				if fence == nil then
					fence, code = run, true
				elseif string.sub(run, 1, 1) == string.sub(fence :: string, 1, 1) and #run >= #(fence :: string) and string.match(line, "^%s*[`~]+%s*$") ~= nil then
					fence = nil
				end
			end
		end
	end
	if start ~= nil then
		table.insert(out, { s = start :: number, e = stop, code = code })
	end
	return out
end

-- Where the reply holds each request's quote, word for word, outside code;
-- a quote that overlaps an earlier one is left out. Nil when none is found.
-- Only the blocks that hold a mark become lines (a list keeps one line per
-- item, its marker dropped; a heading loses its #s); the rest stays
-- markdown, in the parts between.
function Asks.layout(items: { Item }, text: string): Layout?
	local blocks = Asks.blocks(text)
	local found: { { n: number, s: number, e: number } } = {}
	for _, it in items do
		local s, e = nil :: number?, nil :: number?
		if it.quote ~= "" then
			s, e = string.find(text, it.quote, 1, true)
		end
		if s ~= nil and e ~= nil then
			local ok = true
			for _, f in found do
				if s <= f.e and e >= f.s then
					ok = false
				end
			end
			-- In one block that is not code.
			local inside = false
			for _, b in blocks do
				if s >= b.s and e <= b.e and not b.code then
					inside = true
				end
			end
			if ok and inside then
				-- A quote that is the whole of a bold run ("**Your
				-- decision:**") takes its stars, so the run stays bold and no
				-- stray ** shows.
				local fs, fe = s :: number, e :: number
				if string.sub(text, fs - 2, fs - 1) == "**" and string.sub(text, fe + 1, fe + 2) == "**" then
					fs, fe = fs - 2, fe + 2
				end
				table.insert(found, { n = it.n, s = fs, e = fe })
			end
		end
	end
	if #found == 0 then
		return nil
	end
	table.sort(found, function(a: { n: number, s: number, e: number }, b: { n: number, s: number, e: number }): boolean
		return a.s < b.s
	end)
	local out: Layout = { parts = {}, paths = {}, order = {} }
	local md: { string } = {}
	local function flush(key: string)
		if #md > 0 then
			table.insert(out.parts, { key = key, md = table.concat(md, "\n\n") })
			md = {}
		end
	end
	-- Bytes s to e of the reply as runs, line breaks as spaces.
	local function runs(s: number, e: number, path: string): { Run }
		local list: { Run } = {}
		local at = s
		for _, f in found do
			if f.s >= s and f.e <= e then
				if f.s > at then
					table.insert(list, { text = (string.gsub(string.sub(text, at, f.s - 1), "\n", " ")) })
				end
				table.insert(list, { text = (string.gsub(string.sub(text, f.s, f.e), "\n", " ")), mark = f.n })
				out.paths[f.n] = path .. ".m" .. f.n
				table.insert(out.order, f.n)
				at = f.e + 1
			end
		end
		if at <= e then
			table.insert(list, { text = (string.gsub(string.sub(text, at, e), "\n", " ")) })
		end
		return list
	end
	for bi, b in blocks do
		local marked = false
		for _, f in found do
			if f.s >= b.s and f.e <= b.e then
				marked = true
			end
		end
		if not marked then
			table.insert(md, string.sub(text, b.s, b.e))
		else
			flush("c" .. bi)
			local key = "b" .. bi
			local body = string.sub(text, b.s, b.e)
			local lines: { Line } = {}
			-- A list under a line of its own ("Your decision:\n1. …") keeps
			-- its items, as one that starts the block, unless a mark runs
			-- over a line break there: a line holds only whole marks.
			local spans = false
			for _, f in found do
				if f.s >= b.s and f.e <= b.e and string.find(string.sub(text, f.s, f.e), "\n", 1, true) ~= nil then
					spans = true
				end
			end
			local listed = not spans and (string.match(body, "^%s*[%-%*] ") ~= nil or string.match(body, "^%s*%d+[%.%)] ") ~= nil
				or string.find(body, "\n%s*[%-%*] ") ~= nil or string.find(body, "\n%s*%d+[%.%)] ") ~= nil)
			if listed then
				local li = 0
				for ls, raw, le in string.gmatch(body .. "\n", "()([^\n]*)()\n") do
					local line = raw :: string
					li += 1
					local lead = string.match(line, "^(%s*[%-%*] )") or string.match(line, "^(%s*%d+[%.%)] )") or ""
					local lkey = "l" .. li
					local num = string.match(lead, "(%d+[%.%)])")
					table.insert(lines, { key = lkey, item = lead ~= "", head = false, num = num, runs = runs(b.s + (ls :: number) - 1 + #lead, b.s + (le :: number) - 2, "." .. key .. "." .. lkey) })
				end
			else
				local head = string.match(body, "^(#+%s+)") or ""
				table.insert(lines, { key = "l1", item = false, head = head ~= "", runs = runs(b.s + #head, b.e, "." .. key .. ".l1") })
			end
			table.insert(out.parts, { key = key, lines = lines })
		end
	end
	flush("c" .. (#blocks + 1))
	table.sort(out.order, function(a: number, b: number): boolean
		local fa, fb = 0, 0
		for i, f in found do
			if f.n == a then fa = i end
			if f.n == b then fb = i end
		end
		return fa < fb
	end)
	return out
end

-- The text the open card draws as its reply, by v_card.luau open_text's
-- rule: the detail the block read for this agent (none while it loads or
-- when it is unavailable: the card shows a note then), else the list's
-- message.
function Asks.text(detail: any, agent: C.Agent): string?
	if detail ~= nil and detail.pane == agent.pane then
		return if type(detail.text) == "string" and detail.text ~= "" then detail.text else nil
	end
	return if agent.text ~= nil and agent.text ~= "" then agent.text else nil
end

-- State ----------------------------------------------------------------------------

export type AskUi = C.AskUi

-- The tray's own state for this agent's turn (folded, the quote shown);
-- a new turn starts it again.
function Asks.state(ui: C.Ui, agent: C.Agent, items: { Item }): AskUi
	local parts = { tostring(agent.since) }
	for _, it in items do
		table.insert(parts, it.quote)
	end
	local key = table.concat(parts, "|")
	local all = ui.asks or {}
	ui.asks = all
	local st = all[tostring(agent.pane)]
	if st == nil or st.key ~= key then
		st = { key = key }
		all[tostring(agent.pane)] = st
	end
	return st :: AskUi
end

-- Whether the tray is folded: it starts folded and the first tap on a mark
-- unfolds it (`folded` nil until then).
function Asks.folded(st: AskUi): boolean
	return st.folded ~= false
end

-- The first marked request with no answer (Asks.answered) after `n` in the
-- reply's order (from the start when nil, then from the start again).
function Asks.next_open(layout: Layout, answered: { [number]: boolean }, n: number?): number?
	local from = if n ~= nil then (table.find(layout.order, n) or 0) + 1 else 1
	for i = from, #layout.order do
		if not answered[layout.order[i]] then
			return layout.order[i]
		end
	end
	if n ~= nil then
		return Asks.next_open(layout, answered, nil)
	end
	return nil
end

-- The acts ---------------------------------------------------------------------------

-- What an `ask-` act asks of the roster: the field's new text (and its
-- caret), whether the field takes the keys, and the mark to reveal (its
-- path after the reply's node).
export type Effect = { text: string?, cursor: number?, focus: boolean?, reveal: string? }

-- One `ask-` act on agent's turn (`value` is `<pane>`, `<pane>:<n>` or
-- `<pane>:<n>:<answer>`), with the field's text now and the reply's text.
function Asks.act(ui: C.Ui, agent: C.Agent, act: string, value: string?, field: string, reply: string?): Effect
	local items = Asks.items(agent)
	if #items == 0 then
		return {}
	end
	local st = Asks.state(ui, agent, items)
	local layout = if reply ~= nil then Asks.layout(items, reply) else nil
	local picks, typed, extra = Asks.read(items, field)
	local n = tonumber(string.match(value or "", "^%d+:(%d+)") or "")
	local function open(to: number?): Effect
		if to == nil or layout == nil or layout.paths[to] == nil then
			ui.ask_pop = nil
			return {}
		end
		ui.ask_pop = { pane = agent.pane, n = to, turn = st.key }
		return { reveal = (layout :: Layout).paths[to] }
	end
	if act == "ask-open" then
		-- The first tap on a mark unfolds the tray (folded until then). A
		-- phone keeps it behind its ask button (`auto`, quick.css): its own
		-- row there is what the button replaced.
		if st.folded == nil then
			st.folded, st.auto = false, true
		end
		return open(n)
	elseif act == "ask-close" then
		ui.ask_pop = nil
	elseif act == "ask-next" then
		return if layout ~= nil then open(Asks.next_open(layout, Asks.answered(picks, typed), nil)) else {}
	elseif act == "ask-fold" then
		st.folded, st.auto = not Asks.folded(st), nil
	elseif act == "ask-tray" then
		-- The phone's ask button: shows the tray when the phone hides it
		-- (folded, or unfolded only by a mark), else folds it.
		local hidden = Asks.folded(st) or st.auto == true
		st.folded, st.auto = not hidden, nil
	elseif act == "ask-quote" then
		st.quote = if st.quote == n then nil else n
	elseif act == "ask-show" then
		-- Shows the tray on every screen (a phone hides it while it is
		-- folded or a mark unfolded it): the quick row's "pick some…" for a
		-- request the reply does not mark.
		st.folded, st.auto = false, nil
	elseif act == "ask-pick" and n ~= nil then
		local id = string.match(value or "", "^%d+:%d+:(%w+)$")
		local it = items[n]
		if id == nil or it == nil or Asks.word(it, id) == nil then
			return {}
		end
		-- An option of several turns on or off, and the pop-out stays for the
		-- next one; a problem writes "problem: " and gives the field the
		-- keys.
		local k = tonumber(string.match(id, "^o(%d+)$") or "")
		local several = it.answer == "several" and k ~= nil
		if several then
			local set: { [number]: boolean } = (if picks[n] == "set" then Asks.members(it, typed[n] or "") else nil) or {}
			local kk = k :: number
			set[kk] = if set[kk] then nil else true
			local parts: { string } = {}
			for j, o in it.options or {} do
				if set[j] then
					table.insert(parts, o)
				end
			end
			picks[n] = if #parts > 0 then "set" else nil
			typed[n] = table.concat(parts, Asks.sep(it))
		else
			picks[n] = if picks[n] == id then nil else id
			if picks[n] == "fails" then
				typed[n] = Asks.WORDS.fails
			end
		end
		local writes = picks[n] == "answer" or picks[n] == "fails"
		local text, cursor = Asks.compose(items, picks, typed, extra, if writes then n else nil)
		local out: Effect = { text = text, cursor = cursor, focus = writes }
		-- The pop-out goes on to the next marked request with no answer, and
		-- closes after the last one, or when the field takes the keys.
		local pop = ui.ask_pop
		if pop ~= nil and pop.pane == agent.pane then
			if writes or picks[n] == nil or layout == nil or several then
				ui.ask_pop = if writes then nil else pop
			else
				out.reveal = open(Asks.next_open(layout, Asks.answered(picks, typed), n)).reveal
			end
		end
		return out
	elseif act == "ask-all" then
		local answered = Asks.answered(picks, typed)
		for _, it in items do
			if not answered[it.n] then
				picks[it.n] = if it.group == "decide" or it.group == "tell" then "call" elseif it.group == "step" and it.agent_can then "you" elseif it.group == "wait" then "ok" else nil
				-- What the agent recommends, where it says.
				if it.rec ~= nil and it.answer == "choice" then
					picks[it.n] = "o" .. it.rec
				elseif it.rec_yn ~= nil then
					picks[it.n] = it.rec_yn
				end
			end
		end
		ui.ask_pop = nil
		return { text = (Asks.compose(items, picks, typed, extra, nil)) }
	end
	return {}
end

return Asks
