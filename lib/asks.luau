--!strict
-- What a finished turn asks, marked on the reply (user, 2026-11-11, after
-- the quick-actions prototype: "draw the questions onto the actual model
-- response … a little affordance indicator is placed on highlighted text in
-- the model response. The user can tap it and that opens a little pop-out to
-- answer"; "build it. gated in settings, default on (if classifier is on)").
--
-- The classifier copies out each request with the agent's exact words
-- (`quote`), its kind, what you must do in plain words (`need`), whether the
-- agent can go on without it (`required`, which the card does not read:
-- Asks.asks) and whether only you can do it (`only_user`). The open card
-- marks each quote where the reply has it; a tap opens the request's
-- answers (lib/v_asks.luau). An answer writes one line into the card's own
-- field, so nothing goes until you send it, and you read and change what
-- goes:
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
local U = require("./ui")

local Asks = {}

export type Item = {
	n: number,
	group: C.RequestGroup,
	need: string?, -- the classifier's words for what you must do
	quote: string, -- the agent's own words ("" when the classifier's were not)
	agent_can: boolean, -- the agent could do it itself (only_user false)
	answer: C.RequestAnswer?, -- what answers it (C.Request)
	-- The request's kind, the options the agent names (C.request_options)
	-- and the one it recommends: its index, or "yes" / "no" (0.128.0).
	kind: string?,
	options: { string }?,
	rec: number?,
	rec_yn: string?,
	-- Its number before 0.186.0 and the turn's count then, waits included,
	-- so a field saved then reads back (base_prefix).
	was: number?,
	was_of: number?,
}

-- Whether marks are on: the setting, and the classifier (with it off the
-- phrase rules give no requests, and their one question may be the wrong
-- one).
function Asks.on(settings: C.Settings?): boolean
	return settings ~= nil and settings.ask_marks ~= false and settings.classify_model ~= "off"
end

-- The asks (0.186.0; user, 2026-11-19, design D of the ask-shape
-- prototype, after the card bench in dev/research/card-bench): a request
-- that waits on your word or your sign-in (decide, tell, sign in) asks,
-- required or not. One ask gets the bar (lib/v_quick.luau), two or more the
-- marks' numbers, the pop-out's ← n of N →, the tray and the ask button's
-- count; a step (use, check) is a quiet mark with no number that never
-- takes the bar; a wait has no mark. No part of the card reads `required`:
-- the bench found it unstable (kappa 0.50 to 0.62 between two runs of the
-- same model), while the request's group held (97 to 98 % the same).
local ASK: { [string]: boolean } = { decide = true, tell = true, sign_in = true }

-- The asks among `items`, in their order.
function Asks.asks(items: { Item }): { Item }
	local out: { Item } = {}
	for _, it in items do
		if ASK[it.group] then
			table.insert(out, it)
		end
	end
	return out
end

-- Ask `it`'s place among the asks of `items` (nil for a step) and how many
-- asks there are.
function Asks.ask_index(items: { Item }, it: Item): (number?, number)
	local k: number? = nil
	local count = 0
	for _, x in items do
		if ASK[x.group] then
			count += 1
			if x.n == it.n then
				k = count
			end
		end
	end
	return (if ASK[it.group] then k else nil), count
end

-- What this agent's finished turn asks, in the agent's order: the
-- classifier's requests but its waits. None while it works or for a
-- phrase-rules reason.
function Asks.items(agent: C.Agent): { Item }
	local out: { Item } = {}
	local r = agent.reason
	if r == nil or agent.state ~= "idle" or r.source ~= "classifier" or r.requests == nil then
		return out
	end
	local was = 0
	for _, q in r.requests do
		local group = C.request_group(q.kind)
		if group ~= nil and (q.quote ~= "" or (q.need or "") ~= "") then
			was += 1
		end
		if group ~= nil and group ~= "wait" and (q.quote ~= "" or (q.need or "") ~= "") then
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
				agent_can = q.only_user == false,
				answer = q.answer,
				kind = q.kind,
				options = q.options,
				rec = rec,
				rec_yn = rec_yn,
				was = was,
			})
		end
	end
	for _, it in out do
		it.was_of = was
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
	advise = "which do you recommend, and why?",
	fails = "problem: ",
} :: { [string]: string }

-- What the bar's "done" sends for a turn whose one ask is a sign-in
-- (lib/v_quick.luau; roster.luau `quick-done`).
Asks.SIGNED_IN = "Done, I signed in."

-- `rec`: the agent recommends it; `option`: the option's index; `toggle`:
-- one of several that can all be on.
export type Choice = { id: string, label: string, rec: boolean?, option: number?, toggle: boolean? }

-- The answers a request takes, by what answers it (0.128.0; user,
-- 2026-11-15: "some of the questions are not yes/no", design A of the
-- askopts prototype): a pick shows its options, a star on the one the agent
-- recommends, and "your call" and "advise me" only when it recommends none;
-- "which of these" shows toggles; a yes-or-no question yes and no; an open
-- question write first; a sign-in done. Write is on every decision. A step
-- takes no answer (0.186.0, design D: "looks good", "done" and "later" said
-- nothing the agent could use): only a problem, or the agent doing it when
-- it can.
function Asks.choices(it: Item): { Choice }
	local opts = it.options
	local pickable = (it.group == "decide" or it.group == "tell") and opts ~= nil
	if pickable and (it.answer == "several" or it.answer == "choice") then
		local out: { Choice } = {}
		for k, o in opts :: { string } do
			table.insert(out, { id = "o" .. k, label = o, option = k, toggle = it.answer == "several", rec = it.rec == k })
		end
		if it.answer == "choice" and it.rec == nil then
			table.insert(out, { id = "call", label = "Your call" })
			table.insert(out, { id = "advise", label = "Advise me" })
		end
		table.insert(out, { id = "answer", label = "Write" })
		return out
	elseif it.group == "decide" and it.answer == "choice" then
		return { { id = "call", label = "Your call" }, { id = "advise", label = "Advise me" }, { id = "answer", label = "Write" } }
	elseif (it.group == "decide" or it.group == "tell") and (it.answer == "open" or it.answer == "several") then
		return { { id = "answer", label = "Write" }, { id = "call", label = "Your call" }, { id = "later", label = "Later" } }
	elseif it.group == "decide" then
		return { { id = "yes", label = "Yes", rec = it.rec_yn == "yes" }, { id = "no", label = "No", rec = it.rec_yn == "no" }, { id = "answer", label = "Write" } }
	elseif it.group == "tell" then
		local list: { Choice } = { { id = "answer", label = "Write" } }
		if it.agent_can then
			table.insert(list, { id = "call", label = "Your call" })
		end
		table.insert(list, { id = "later", label = "Later" })
		return list
	elseif it.group == "step" then
		local list: { Choice } = { { id = "fails", label = "Problem…" } }
		if it.agent_can then
			table.insert(list, { id = "you", label = "You do it" })
		end
		return list
	end
	return { { id = "done", label = "Done" }, { id = "later", label = "Later" } }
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

-- Text in hex, so an act's value holds no separator of its own.
local function hex(text: string): string
	return (string.gsub(text, ".", function(c: string): string
		return string.format("%02x", string.byte(c))
	end))
end

-- What a quick reply's option button names, so a tap that comes after the
-- card asks another pick sends nothing (the agent's state time stays the
-- same when a turn ends between two polls): the question and the option's
-- words, in hex.
function Asks.pick_key(it: Item, k: number): string?
	local o = if it.options ~= nil then (it.options :: { string })[k] else nil
	if o == nil then
		return nil
	end
	return hex(it.quote .. "\0" .. o)
end

-- What the bar's "done" for a sign-in names, so a tap that comes after the
-- card asks another sign-in sends nothing: the sign-in's words, when its turn
-- began (`turn_started`, from the transcript) and two sums of the reply's
-- text, which tell two turns that ask in the same words apart (the state
-- time alone does not: a turn that ends between two polls keeps it); in hex.
function Asks.signin_key(agent: C.Agent, it: Item): string
	local a, b = 0, 0
	local text = agent.text or ""
	for i = 1, #text do
		local c = string.byte(text, i)
		a = (a * 31 + c) % 4294967296
		b = (b * 131 + c) % 4294967291
	end
	return hex(table.concat({ it.quote, it.need or "", tostring(agent.turn_started or ""), string.format("%08x%08x", a, b) }, "\0"))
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
		return Asks.tag(o) or U.clip(o, 18)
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
	return "“" .. U.clip(flat(it.quote), 90) .. "”"
end

-- Whether `s` starts with `head`.
local function starts(s: string, head: string): boolean
	return string.sub(s, 1, #head) == head
end

-- The starts request `it`'s line had before 0.186.0: from 0.128.0 every
-- request of a turn of two or more had its place in the turn as its number,
-- waits included (Item.was); before that a pick or an open decision read by
-- the agent's question too. A field saved then still reads back, and the
-- next pick rewrites the line.
local function older_heads(items: { Item }, it: Item): { string }
	local n, of = it.was or it.n, it.was_of or #items
	local num = if of > 1 then n .. ". " else ""
	local out = { num .. Asks.words(it) .. ": " }
	if it.group == "decide" and it.quote ~= "" and (it.answer == "choice" or it.answer == "several" or it.answer == "open") then
		table.insert(out, num .. "“" .. U.clip(flat(it.quote), 90) .. "”: ")
	end
	return out
end

-- The start of each request's line, by `n`: an ask by its place among the
-- asks when the turn asks more than one thing (its mark's number), a step by
-- its words alone (its mark has none). No start begins another, nor another
-- request's older start (older_heads), so a line reads back as one request
-- whatever its answer says: a start that would takes " (2)", " (3)", …
-- before its colon. The longest words go first, so the start that another
-- begins with is the one that moves (two steps the classifier gave one
-- need: the second takes " (2)").
function Asks.prefixes(items: { Item }): { [number]: string }
	local older: { { n: number, head: string } } = {}
	local words: { [number]: string } = {}
	local order: { Item } = {}
	for _, it in items do
		for _, head in older_heads(items, it) do
			table.insert(older, { n = it.n, head = head })
		end
		local k, count = Asks.ask_index(items, it)
		words[it.n] = (if k ~= nil and count > 1 then k .. ". " else "") .. Asks.words(it)
		table.insert(order, it)
	end
	table.sort(order, function(a: Item, b: Item): boolean
		if #words[a.n] ~= #words[b.n] then
			return #words[a.n] > #words[b.n]
		end
		return a.n < b.n
	end)
	local out: { [number]: string } = {}
	local function clash(n: number, head: string, with_older: boolean): boolean
		for m, other in out do
			if m ~= n and (starts(other, head) or starts(head, other)) then
				return true
			end
		end
		if with_older then
			for _, o in older do
				if o.n ~= n and (starts(o.head, head) or starts(head, o.head)) then
					return true
				end
			end
		end
		return false
	end
	for _, it in order do
		-- An older start that today's words begin with cannot move (a need
		-- with a colon that begins another request's need): then only
		-- today's starts count, and a line saved before 0.186.0 in that
		-- turn may read as the later request.
		local function free(with_older: boolean): string?
			local head = words[it.n] .. ": "
			local again = 1
			while clash(it.n, head, with_older) do
				again += 1
				if again > 9 then
					return nil
				end
				head = words[it.n] .. " (" .. again .. "): "
			end
			return head
		end
		out[it.n] = free(true) or free(false) or (words[it.n] .. " (" .. (10 + it.n) .. "): ")
	end
	return out
end

-- The answer "Your call on all" writes for an unanswered request.
local function bulk_pick(it: Item): string?
	if it.rec ~= nil and it.answer == "choice" then
		return "o" .. it.rec
	elseif it.rec_yn ~= nil then
		return it.rec_yn
	elseif it.group == "decide" or it.group == "tell" then
		return "call"
	end
	return nil
end

-- The field read back: the pick of each request whose line is there (words
-- that are not one of the answers' are ones you wrote: `answer`, empty while
-- you have not written them), your words on those lines, and your other
-- lines, blank ones included, which every pick keeps after the answers.
function Asks.read(items: { Item }, field: string): ({ [number]: string }, { [number]: string }, { string })
	local picks: { [number]: string } = {}
	local typed: { [number]: string } = {}
	local extra: { string } = {}
	local heads = Asks.prefixes(items)
	-- The request a line answers and the start it has: today's start (no
	-- two begin alike), else an older one.
	local function line_of(line: string): (Item?, string?)
		for _, it in items do
			if starts(line, heads[it.n]) then
				return it, heads[it.n]
			end
		end
		for _, it in items do
			for _, head in older_heads(items, it) do
				if starts(line, head) then
					return it, head
				end
			end
		end
		return nil, nil
	end
	for raw in string.gmatch(field .. "\n", "([^\n]*)\n") do
		local line = string.gsub(raw :: string, "\r$", "")
		local it, head = line_of(line)
		if it ~= nil and head ~= nil then
			local rest = string.sub(line, #head + 1)
			local id = "answer"
			-- Options take precedence over presets. Other text stays on
			-- Write unless this request can produce that preset itself.
			if rest ~= "" then
				local k = if it.options ~= nil then table.find(it.options :: { string }, rest) else nil
				if it.answer == "several" and Asks.members(it, rest) ~= nil then
					id = "set"
				elseif k ~= nil then
					id = "o" .. k
				elseif it.group == "step" and starts(rest, Asks.WORDS.fails) then
					id = "fails"
				elseif ASK[it.group] and it.answer == "yes_no" and (rest == Asks.WORDS.yes or rest == Asks.WORDS.no) then
					id = if rest == Asks.WORDS.yes then "yes" else "no"
				else
					for key, words in Asks.WORDS do
						if words == rest and key ~= "fails" then
							if ASK[it.group] and key == bulk_pick(it) then
								id = key
								break
							end
							for _, choice in Asks.choices(it) do
								if choice.id == key then
									id = key
									break
								end
							end
							break
						end
					end
				end
			end
			picks[it.n], typed[it.n] = id, rest
		else
			table.insert(extra, line)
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
	local heads = Asks.prefixes(items)
	for _, it in items do
		local pick = picks[it.n]
		if pick ~= nil then
			-- A several-answer line and a problem keep the words read
			-- back or set by the act (`typed`).
			local own = pick == "answer" or pick == "set" or pick == "fails"
			local rest: string = if own then ((typed or {} :: { [number]: string })[it.n] or Asks.WORDS[pick] or "") else Asks.word(it, pick) or ""
			local line = heads[it.n] .. rest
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
-- refer to (a bullet before 0.128.0). `depth`: a list line's nesting, 0 at
-- the top; `cont`: a line inside an item that is no item of its own (drawn
-- under the item's text); `task`: an item's task box, "open" or "done".
export type Line = { key: string, item: boolean, head: boolean, runs: { Run }, num: string?, depth: number?, cont: boolean?, task: string? }
-- A cell of a marked table; `sev`: the cell is one of the words low, medium
-- or high and nothing else, which Tern's Markdown draws with a dot (the
-- word as written stays in the runs).
export type Cell = { key: string, runs: { Run }, sev: string? }
-- A table that holds marks, drawn as Tern's Markdown draws a table (0.136.0):
-- `align` holds each column's "l", "c", "r" or "" (none) from the delimiter
-- row; every row has the header's number of cells.
export type Table = { align: { string }, head: { Cell }, rows: { { Cell } } }
-- The reply in parts: markdown as it was, a block that holds marks, or a
-- table that holds marks.
-- `quote`: the block is a block quote (its `>` marks gone from the lines).
export type Part = { key: string, md: string?, lines: { Line }?, table: Table?, quote: boolean? }
export type Layout = {
	parts: { Part },
	-- Each marked request's node path after the reply's own node.
	paths: { [number]: string },
	-- The marked asks in the reply's order, which ← n of N →, "Next ›" and
	-- an answer's move to the next one step through; a step's mark is in no
	-- sequence.
	order: { number },
}
-- A block of the reply: its first and last byte, and whether it is a fenced
-- code block or a table.
export type Block = { s: number, e: number, code: boolean, table: boolean }

local BAR, SLASH = string.byte("|"), string.byte("\\")

-- The cells of the table row in bytes `s` to `e` of `text`: each cell's first
-- and last byte, white space trimmed (e < s for an empty cell). A `|` splits
-- cells unless a backslash escapes it; the row's outer pipes are optional.
function Asks.cells(text: string, s: number, e: number): { { s: number, e: number } }
	local function trim(a: number, b: number): (number, number)
		while a <= b and string.find(string.sub(text, a, a), "^%s") ~= nil do
			a += 1
		end
		while b >= a and string.find(string.sub(text, b, b), "^%s") ~= nil do
			b -= 1
		end
		return a, b
	end
	s, e = trim(s, e)
	if string.byte(text, s) == BAR and s <= e then
		s += 1
	end
	if e >= s and string.byte(text, e) == BAR and string.byte(text, e - 1) ~= SLASH then
		e -= 1
	end
	local out: { { s: number, e: number } } = {}
	local at, i = s, s
	while i <= e do
		local c = string.byte(text, i)
		if c == SLASH then
			i += 2
		else
			if c == BAR then
				local cs, ce = trim(at, i - 1)
				table.insert(out, { s = cs, e = ce })
				at = i + 1
			end
			i += 1
		end
	end
	local cs, ce = trim(at, e)
	table.insert(out, { s = cs, e = ce })
	return out
end

-- A delimiter row's alignments ("|:--|:-:|--:|" gives "l", "c", "r"; "" for
-- a column with no colon), or nil when the line is no delimiter row.
local function delimiter(text: string, s: number, e: number): { string }?
	if string.find(string.sub(text, s, e), "|", 1, true) == nil then
		return nil
	end
	local out: { string } = {}
	for _, cell in Asks.cells(text, s, e) do
		local d = string.sub(text, cell.s, cell.e)
		if string.match(d, "^:?%-+:?$") == nil then
			return nil
		end
		local left, right = string.sub(d, 1, 1) == ":", string.sub(d, -1) == ":"
		table.insert(out, if left and right then "c" elseif right then "r" elseif left then "l" else "")
	end
	return out
end

-- Whether a line starts a block that ends a table (GFM: a table runs to a
-- blank line or the start of another block; a line without a pipe before
-- that is still a row).
local function starts_block(line: string): boolean
	return string.match(line, "^%s*#+%s") ~= nil or string.match(line, "^%s*>") ~= nil
		or string.match(line, "^%s*```") ~= nil or string.match(line, "^%s*~~~") ~= nil
		or string.match(line, "^%s*[%-%*+]%s") ~= nil or string.match(line, "^%s*%d+[%.%)]%s") ~= nil
end

local function quote_end(line: string, at: number): number?
	local _, stop = string.find(line, "^[ \t]*>[ \t]?", at)
	return stop
end

-- The first byte after Markdown's consecutive quote markers.
local function quote_body(line: string): number
	local at = 1
	while true do
		local stop = quote_end(line, at)
		if stop == nil then
			return at
		end
		at = stop + 1
	end
end

local function list_lead(line: string, at: number): string?
	return string.match(line, "^([ \t]*[%-%*+][ \t]+)", at) or string.match(line, "^([ \t]*%d+[%.%)][ \t]+)", at)
end

local function fence_run(line: string, at: number): string?
	local _, stop, backticks = string.find(line, "^[ \t]*(```+)", at)
	if stop ~= nil then
		-- A backtick fence's info string cannot contain backticks.
		return if string.find(line, "`", stop + 1, true) == nil then backticks else nil
	end
	return string.match(line, "^[ \t]*(~~~+)", at)
end

-- Each container is a quote (0) or the width of a list marker and its
-- padding. Its later lines need a quote marker or that much indentation.
local function open_fence(line: string): (string?, { number }?)
	if string.find(line, "```", 1, true) == nil and string.find(line, "~~~", 1, true) == nil then
		return nil, nil
	end
	local at, containers = 1, nil :: { number }?
	while true do
		local stop = quote_end(line, at)
		if stop ~= nil then
			containers = containers or {}
			table.insert(containers, 0)
			at = stop + 1
		else
			local lead = list_lead(line, at)
			if lead == nil then
				return fence_run(line, at), containers
			end
			containers = containers or {}
			table.insert(containers, #lead)
			at += #lead
		end
	end
end

local function fence_body(line: string, containers: { number }?): number?
	local at = 1
	if containers ~= nil then
		for _, width in containers do
			if width == 0 then
				local stop = quote_end(line, at)
				if stop == nil then
					return nil
				end
				at = stop + 1
			else
				local content = string.match(line, "^[ \t]*()", at) :: number
				if content <= #line and content - at < width then
					return nil
				end
				at = math.min(at + width, content)
			end
		end
	end
	return at
end

-- The reply's blocks: runs of lines between blank lines (a fenced code
-- block whole), each with its first and last byte. A table is a block of its
-- own, the lines before it in another: GFM lets a table's header row end a
-- paragraph, so the two draw the same apart.
function Asks.blocks(text: string): { Block }
	local lines: { { s: number, e: number, line: string } } = {}
	for ls, raw, le in string.gmatch(text .. "\n", "()([^\n]*)()\n") do
		table.insert(lines, { s = ls :: number, e = (le :: number) - 1, line = raw :: string })
	end
	local out: { Block } = {}
	local start: number?, stop = nil, 0
	local fence: string? = nil
	local fence_containers: { number }? = nil
	local code, tbl = false, false
	local function close()
		if start ~= nil then
			table.insert(out, { s = start :: number, e = stop, code = code, table = tbl })
			start, code, tbl = nil, false, false
		end
	end
	local i = 1
	while i <= #lines do
		local row = lines[i]
		local line = row.line
		local blank = string.match(line, "^%s*$") ~= nil
		local kept = false
		if fence ~= nil then
			local body = fence_body(line, fence_containers)
			if body == nil then
				-- A quote or list can end an unclosed fence.
				fence = nil
				close()
			else
				stop = row.e
				kept = true
				local run = fence_run(line, body)
				if run ~= nil and #run >= #fence and string.byte(run) == string.byte(fence)
					and string.match(line, "^[ \t]*" .. run .. "[ \t\r]*$", body) ~= nil then
					fence = nil
					close()
				end
			end
		end
		if not kept then
			local run, containers = open_fence(line)
			if tbl and (blank or starts_block(line)) then
				close()
			end
			if tbl then
				stop = row.e
			elseif run ~= nil then
				close()
				start, stop, code = row.s, row.e, true
				fence, fence_containers = run, containers
			elseif blank then
				close()
			elseif i < #lines and string.find(line, "|", 1, true) ~= nil
				and #Asks.cells(text, row.s, row.e) == #(delimiter(text, lines[i + 1].s, lines[i + 1].e) or {}) then
				close()
				start, stop, tbl = row.s, lines[i + 1].e, true
				i += 1
			else
				start = start or row.s
				stop = row.e
			end
		end
		i += 1
	end
	close()
	return out
end

type Match = { n: number, s: number, e: number, bold: boolean }

-- Where the reply holds each request's quote, word for word, outside code.
-- Repeated quotes take successive non-overlapping spans. Nil when none fits.
-- Only the blocks that hold a mark become lines (a list keeps one line per
-- item, its marker dropped; a heading loses its #s) or, for a table, rows of
-- cells; the rest stays markdown, in the parts between.
function Asks.layout(items: { Item }, text: string): Layout?
	local blocks = Asks.blocks(text)
	local found: { Match } = {}
	local asks: { [number]: boolean } = {}
	local next_quote: { [string]: number } = {}
	for _, it in items do
		asks[it.n] = ASK[it.group]
		local quote = it.quote
		if quote == "" then
			continue
		end
		local from, bi = next_quote[quote] or 1, 1
		local table_safe: boolean? = nil
		while from <= #text do
			local s, e = string.find(text, quote, from, true)
			if s == nil or e == nil then
				from = #text + 1
				break
			end
			from = s + 1
			while blocks[bi] ~= nil and s > blocks[bi].e do
				bi += 1
			end
			local b = blocks[bi]
			if b == nil then
				from = #text + 1
				break
			elseif b.code then
				from = b.e + 1
				continue
			elseif s < b.s or e > b.e then
				continue
			end
			-- A table mark fits in one cell, not across a row or a pipe.
			if b.table then
				if table_safe == nil then
					table_safe = string.find(quote, "\n", 1, true) == nil and string.find(" " .. quote, "[^\\]|") == nil
				end
				if not table_safe then
					from = b.e + 1
					continue
				end
			end
			local overlaps = false
			for _, f in found do
				if s <= f.e and e >= f.s then
					overlaps = true
					from = math.max(from, f.e + 1)
				end
			end
			if not overlaps then
				local bold = s - 2 >= b.s and e + 2 <= b.e
					and string.sub(text, s - 2, s - 1) == "**" and string.sub(text, e + 1, e + 2) == "**"
				table.insert(found, { n = it.n, s = s, e = e, bold = bold })
				from = e + 1
				break
			end
		end
		next_quote[quote] = from
	end
	if #found == 0 then
		return nil
	end
	table.sort(found, function(a: Match, b: Match): boolean
		return a.s < b.s
	end)
	-- Keep whole bold runs together only when the stars do not cover
	-- another mark. Match every exact quote before borrowing any stars.
	for i, f in found do
		local prev, next_mark = found[i - 1], found[i + 1]
		if f.bold and (prev == nil or prev.e < f.s - 2) and (next_mark == nil or next_mark.s > f.e + 2) then
			f.s, f.e = f.s - 2, f.e + 2
		end
	end
	local out: Layout = { parts = {}, paths = {}, order = {} }
	local md_start, md_stop = nil :: number?, 0
	local function flush(key: string)
		if md_start ~= nil then
			table.insert(out.parts, { key = key, md = string.sub(text, md_start, md_stop) })
			md_start = nil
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
				if asks[f.n] then
					table.insert(out.order, f.n)
				end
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
			md_start, md_stop = md_start or b.s, b.e
		elseif b.table then
			-- Its rows as cells of runs; the header row, the delimiter row
			-- (each column's alignment), then the body rows.
			flush("c" .. bi)
			local key = "b" .. bi
			local rows: { { s: number, e: number } } = {}
			for ls, _, le in string.gmatch(string.sub(text, b.s, b.e) .. "\n", "()([^\n]*)()\n") do
				table.insert(rows, { s = b.s + (ls :: number) - 1, e = b.s + (le :: number) - 2 })
			end
			local align = delimiter(text, rows[2].s, rows[2].e) :: { string }
			local function cells_of(row: { s: number, e: number }, path: string): { Cell }
				local list = Asks.cells(text, row.s, row.e)
				local cells: { Cell } = {}
				for ci = 1, #align do
					local c = list[ci]
					local ckey = "c" .. ci
					local cr: { Run } = if c ~= nil then runs(c.s, c.e, path .. "." .. ckey) else {}
					for _, run in cr do
						run.text = (string.gsub(run.text, "\\|", "|"))
					end
					local word = if #cr == 1 and cr[1].mark == nil then string.lower(cr[1].text) else nil
					table.insert(cells, { key = ckey, runs = cr, sev = if word == "low" or word == "medium" or word == "high" then word else nil })
				end
				return cells
			end
			local head = cells_of(rows[1], "." .. key .. ".t.hd.r0")
			local body: { { Cell } } = {}
			for ri = 3, #rows do
				table.insert(body, cells_of(rows[ri], "." .. key .. ".t.bd.r" .. (ri - 2)))
			end
			table.insert(out.parts, { key = key, table = { align = align, head = head, rows = body } })
		else
			flush("c" .. bi)
			local key = "b" .. bi
			local body = string.sub(text, b.s, b.e)
			local lines: { Line } = {}
			-- The block's lines, each from its first byte after any quote
			-- marks (`>`, `> >`) when every line of the block has one.
			local quoted = true
			local rows: { { s: number, e: number, line: string } } = {}
			for ls, raw, le in string.gmatch(body .. "\n", "()([^\n]*)()\n") do
				local line = raw :: string
				if quote_end(line, 1) == nil then
					quoted = false
				end
				table.insert(rows, { s = b.s + (ls :: number) - 1, e = b.s + (le :: number) - 2, line = line })
			end
			if quoted then
				for _, row in rows do
					local at = quote_body(row.line)
					row.s += at - 1
					row.line = string.sub(row.line, at)
				end
			end
			local function lead_of(line: string): string?
				return string.match(line, "^(%s*[%-%*+] )") or string.match(line, "^(%s*%d+[%.%)] )")
			end
			-- A list under a line of its own ("Your decision:\n1. …") keeps
			-- its items, as one that starts the block, unless a mark runs
			-- over a line break there: a line holds only whole marks.
			local spans = false
			for _, f in found do
				if f.s >= b.s and f.e <= b.e and string.find(string.sub(text, f.s, f.e), "\n", 1, true) ~= nil then
					spans = true
				end
			end
			local listed = false
			for _, row in rows do
				listed = listed or lead_of(row.line) ~= nil
			end
			listed = listed and not spans
			if listed then
				-- Each item's depth from its indent: an indent deeper than
				-- the item above nests under it; a shallower one goes back to
				-- the level that had it.
				local indents: { number } = {}
				local seen = false
				for li, row in rows do
					local lkey = "l" .. li
					local lead = lead_of(row.line)
					if lead ~= nil then
						seen = true
						local indent = #(string.match(lead, "^(%s*)") :: string)
						while #indents > 0 and indents[#indents] > indent do
							table.remove(indents)
						end
						if #indents == 0 or indents[#indents] < indent then
							table.insert(indents, indent)
						end
						local after = string.sub(row.line, #lead + 1)
						local box = string.match(after, "^%[([ xX])%] ")
						local skip = #lead + (if box ~= nil then 4 else 0)
						table.insert(lines, { key = lkey, item = true, head = false, num = string.match(lead, "(%d+[%.%)])"), depth = #indents - 1,
							task = if box == nil then nil elseif box == " " then "open" else "done",
							runs = runs(row.s + skip, row.e, "." .. key .. "." .. lkey) })
					else
						-- A heading line (`## Bot responses` over its list) draws
						-- bold without its marks; at the margin it ends the list
						-- above it. A mark that starts in the marks keeps the line
						-- as it is, so the mark keeps its place.
						local pad = #(string.match(row.line, "^(%s*)") :: string)
						local hash = string.match(row.line, "^ ? ? ?(#+%s+)")
						if hash ~= nil and #(string.match(hash, "^#+") :: string) > 6 then
							hash = nil
						end
						if hash ~= nil then
							for _, f in found do
								if f.s >= row.s and f.s < row.s + pad + #hash then
									hash = nil
									break
								end
							end
						end
						if hash ~= nil and pad == 0 then
							indents, seen = {}, false
						end
						local skip = pad + (if hash ~= nil then #hash else 0)
						table.insert(lines, { key = lkey, item = false, head = hash ~= nil, depth = if seen then math.max(#indents - 1, 0) else nil, cont = seen or nil,
							runs = runs(row.s + skip, row.e, "." .. key .. "." .. lkey) })
					end
				end
			elseif quoted then
				-- A quoted paragraph: its lines' runs, joined by spaces.
				local head = string.match(rows[1].line, "^(#+%s+)") or ""
				local joined: { Run } = {}
				for i, row in rows do
					if i > 1 then
						table.insert(joined, { text = " " })
					end
					for _, run in runs(row.s + (if i == 1 then #head else 0), row.e, "." .. key .. ".l1") do
						table.insert(joined, run)
					end
				end
				table.insert(lines, { key = "l1", item = false, head = head ~= "", runs = joined })
			else
				local head = string.match(body, "^(#+%s+)") or ""
				table.insert(lines, { key = "l1", item = false, head = head ~= "", runs = runs(b.s + #head, b.e, "." .. key .. ".l1") })
			end
			table.insert(out.parts, { key = key, lines = lines, quote = quoted or nil })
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
		-- The first tap on a mark opens its pop-out and leaves the tray behind
		-- the ask button (`auto`): the pop-out answers it.
		if st.folded == nil then
			st.folded, st.auto = false, true
		end
		return open(n)
	elseif act == "ask-close" then
		ui.ask_pop = nil
	elseif act == "ask-next" then
		return if layout ~= nil then open(Asks.next_open(layout, Asks.answered(picks, typed), nil)) else {}
	elseif act == "ask-tray" then
		-- The quick row's ask button: shows the tray when it is folded or
		-- opened only by a mark, else folds it.
		local hidden = Asks.folded(st) or st.auto == true
		st.folded, st.auto = not hidden, nil
	elseif act == "ask-quote" then
		st.quote = if st.quote == n then nil else n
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
		-- The pop-out goes on to the next marked ask with no answer, and
		-- closes after the last one, after a step (in no sequence), or when
		-- the field takes the keys.
		local pop = ui.ask_pop
		if pop ~= nil and pop.pane == agent.pane then
			if not ASK[it.group] then
				ui.ask_pop = nil
			elseif writes or picks[n] == nil or layout == nil or several then
				ui.ask_pop = if writes then nil else pop
			else
				out.reveal = open(Asks.next_open(layout, Asks.answered(picks, typed), n)).reveal
			end
		end
		return out
	elseif act == "ask-all" then
		-- Your call on every ask with no answer: what the agent recommends
		-- where it says, else "your call" (a sign-in has none).
		local answered = Asks.answered(picks, typed)
		for _, it in items do
			if ASK[it.group] and not answered[it.n] then
				picks[it.n] = bulk_pick(it)
			end
		end
		ui.ask_pop = nil
		return { text = (Asks.compose(items, picks, typed, extra, nil)) }
	end
	return {}
end

return Asks
