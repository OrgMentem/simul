--!strict
-- The open working card's body: the current turn as a stream, condensed
-- from Tern's own omp transcript (user, 2026-11-06/07, after the stream
-- prototype, branch prototype/stream: "foot + hovercard. make sure they're
-- conditional on active jobs/to-do"). From `ctx.detail.stream` (lib/
-- transcript.luau: the feed's turn items, or the transcript's), top to
-- bottom:
--   note      `earlier: N items` when the stream left older items out
--   message   omp's text, whole
--   fold      a stretch of work between two messages, one quiet line
--             (`worked 42s · 2 reads · 1 command · 1 thought · 1 failed ›`); open,
--             its calls and thoughts in order
--   thought   a step with thoughts and no calls: an italic title line that
--             opens to its text
--   live      the call that runs now (started, not ended), with a spinner
-- A call opens to its input and the end of its output. A message to a
-- subagent (omp's `write` to `agent://<id>`) opens to its text, and to its
-- result only when that says more than "Delivered to X."; two or more in a
-- row are one line (`Messaging Access, Signals, Mode`) that opens to each
-- text under its agent's name. At the body's foot a
-- pill in the style of omp's HUD in Tern holds the segments that have
-- something: the plan (while a to-do is open) and agents & jobs (while a
-- subagent or one of omp's background jobs runs; the turn's prompt sits at
-- the top of the card's text, lib/v_prompt.luau). A segment opens its
-- hovercard above the pill (Tern's hovercard
-- chrome, cards.css); no segment, no pill.
--
-- Acts: `stream-toggle=<pane>:<id>` opens or closes a fold (`f<n>`), a call
-- (`c<n>`), a thought (`t<n>`) or a hub row (`h<key>`), in `ui.folds`
-- (`true` open; a fold a tap closed is `false`, see `fold_open`);
-- `stream-pick=<pane>:<segment>` opens or closes a segment's hovercard, in
-- `ui.picks` (one per pane). Item numbers count from the turn's first item
-- (`stream.omitted` included), so a tap's id survives the turn growing. A
-- fold's id is its first item's number; once the stream's window drops that
-- item, the fold keeps the id it had, so an open fold stays open
-- while the turn runs on (user, 2026-11-09: "when i expand a quiet line in a
-- working Simul card, it collapses when a new activity occurs").

local C = require("./contracts")
local Subagents = require("./subagents")
local U = require("./ui")
local Steps = require("./steps")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Stream = {}

-- The card's own builders (lib/v_card.luau), so this module never requires it.
export type Kit = {
	todo_nodes: ({ C.Task }) -> any,
	tool_summary: (C.Tool) -> (string, string),
	owed: (C.ViewCtx, { number }?) -> (string?, string?),
}

function Stream.toggle(ui: C.Ui, value: string?)
	local pane, id = string.match(value or "", "^(%d+):(.+)$")
	if pane == nil or id == nil then
		return
	end
	local folds = ui.folds or {}
	local key = pane .. ":" .. id
	folds[key] = not folds[key]
	ui.folds = folds
	-- On an asking card only the question's own posts (q) grow below its
	-- start. Work above it must not move that boundary on the next report.
	local history = (ui :: any).history
	local st = if history ~= nil then history.cards[tonumber(pane)] else nil
	if st ~= nil and st.asks and st.opener ~= nil and string.sub(id, 1, 1) ~= "q" then
		require("./v_history").grow(st, if st.began then "under" else "over")
		st.back = nil
	end
end

function Stream.pick(ui: C.Ui, value: string?)
	local p, id = string.match(value or "", "^(%d+):(%a+)$")
	local pane = tonumber(p)
	if pane == nil or (id ~= "plan" and id ~= "activity") then
		return
	end
	local picks = ui.picks or {}
	picks[pane] = if picks[pane] == id then nil else id
	ui.picks = picks
end

local function is_open(ui: C.Ui, pane: number, id: string): boolean
	return ui.folds ~= nil and ui.folds[tostring(pane) .. ":" .. id] == true
end

-- A fold is open once tapped open. One never tapped opens while a thought in
-- it is open: a thought opened on its own line stays open, in its fold, when
-- a call joins it. That fold is then marked open, so the next tap closes it.
local function fold_open(ui: C.Ui, pane: number, id: string, items: { C.StreamItem }, idx: { number }): boolean
	local key = tostring(pane) .. ":" .. id
	local state = if ui.folds ~= nil then ui.folds[key] else nil
	if state ~= nil then
		return state
	end
	for k, item in items do
		if item.k == "think" and is_open(ui, pane, "t" .. tostring(idx[k])) then
			local folds = ui.folds or {}
			folds[key] = true
			ui.folds = folds
			return true
		end
	end
	return false
end

-- The first stretch of work on each pane's stream as last drawn: its turn
-- (`stream.started`), its id and its last item's number. The stream holds the
-- turn's last LIMIT.stream_items items, so each new item can drop the first
-- stretch's first item; in the same turn, while its first item now was among
-- its items then (or came right after them), it is the same stretch and keeps
-- its id. A turn with no known start keeps no id. This history belongs to
-- the roster that drew the stream, not to the agent pane alone.
type Head = { turn: number?, id: number, last: number }
local drawn_heads: { [C.Ui]: { [number]: Head } } = setmetatable({}, { __mode = "k" }) :: any

local function head_id(owner: C.Ui, pane: number, turn: number?, first: number, last: number, cut: boolean): number
	local heads = drawn_heads[owner]
	if heads == nil then
		heads = {}
		drawn_heads[owner] = heads
	end
	local h = heads[pane]
	local same = h ~= nil and turn ~= nil and h.turn == turn
	local id = if cut and same and h ~= nil and h.id < first and first <= h.last + 1 then h.id else first
	heads[pane] = { turn = turn, id = id, last = last }
	return id
end


local function span(secs: number): string
	if secs < 60 then
		return string.format("%ds", math.floor(secs))
	end
	return string.format("%dm", math.floor(secs / 60))
end

type Group = { kind: string, first: number, items: { C.StreamItem }, idx: { number } }

-- How many of the stream's items came before your newest answers in the turn.
-- A feed writer before 0.497.2 does not count them: then the times of the calls
-- tell, and the first message after the last of those calls is the one that
-- asked.
local function before_answers(stream: C.Stream): number
	local at, after = stream.answers_at, stream.answers_after
	if at == nil then return 0 end
	if after ~= nil then return math.clamp(after - stream.omitted, 0, #stream.items) end
	local n, asked = 0, false
	for i, item in stream.items do
		if item.k == "call" and item.started ~= nil then
			if item.started > at then break end
			n, asked = i, false
		elseif item.k == "text" and not asked then
			n, asked = i, true
		end
	end
	return n
end

-- The stream's units: a message, a lone thought, or a fold of work (calls
-- and the thoughts among them) between two messages. `before`: how many items
-- came before your answers, which end a unit too.
local function group(items: { C.StreamItem }, offset: number, before: number): { Group }
	local out: { Group } = {}
	local work: Group? = nil
	for i, item in items do
		if i == before + 1 then work = nil end
		if item.k == "text" then
			work = nil
			table.insert(out, { kind = "text", first = offset + i, items = { item }, idx = { offset + i } })
		else
			if work == nil then
				work = { kind = "work", first = offset + i, items = {}, idx = {} }
				table.insert(out, work :: Group)
			end
			local w = work :: Group
			table.insert(w.items, item)
			table.insert(w.idx, offset + i)
		end
	end
	-- A fold with no calls is its thoughts, each a title line (Tern's
	-- `Thought ›`).
	for _, g in out do
		if g.kind == "work" then
			local calls = 0
			for _, item in g.items do
				if item.k == "call" then
					calls += 1
				end
			end
			if calls == 0 then
				g.kind = "thoughts"
			end
		end
	end
	return out
end

-- A call omp ended that is no failure (`item.halt`).
local HALT: { [string]: string } = { skipped = "Skipped", stopped = "Stopped" }

local function as_tool(item: C.StreamItem): C.Tool
	return { name = item.name or "", target = item.target, more = item.more, full = item.full, failed = item.failed }
end

local function is_message(item: C.StreamItem): boolean
	return item.k == "call" and Steps.agent_call(as_tool(item)) == "message"
end

-- A message's text. A feed or transcript before Simul 0.322.0 sent the
-- address (the call's path) as its input: that is no text.
local function message_text(item: C.StreamItem): string?
	return if item.full ~= nil and item.full ~= item.target then item.full else nil
end

-- Whether a message's result shows: any but the plain "Delivered to X.",
-- which says no more than its line; that too when the text is missing (an
-- older feed), so the open message has something to show.
local function shows_result(item: C.StreamItem, body: string?): boolean
	return item.failed == true or body == nil or not Steps.routine_receipt(item.out)
end

-- "Worked 1m · 3 commands · 2 edits · 1 thought". `kinds`: each call's kind
-- (Steps.count_kind) and how many, in their order; kinds that read the same add
-- up at the first of them. `secs`: nil when no time is known.
function Stream.words(kinds: { any }, secs: number?, thoughts: number, live: boolean): string
	local order: { string } = {}
	local by: { [string]: number } = {}
	local names: { [string]: string } = {}
	for _, one in kinds do
		local name = string.gsub(one[1], "_", " ")
		local kind = Steps.count_words(name, 2) or name
		if by[kind] == nil then
			by[kind] = 0
			names[kind] = name
			table.insert(order, kind)
		end
		by[kind] += one[2]
	end
	local parts: { string } = { (if live then "Working" else "Worked") .. (if secs ~= nil then " " .. span(secs) else "") }
	-- Counts in plain words ("3 commands", "2 edits"; lib/steps.luau).
	for _, kind in order do
		local name, n = names[kind], by[kind]
		table.insert(parts, Steps.count_words(name, n) or (if n > 1 then name .. "\u{a0}×" .. tostring(n) else name))
	end
	if thoughts > 0 then
		table.insert(parts, U.plural(thoughts, "thought", "thoughts"))
	end
	return table.concat(parts, " · ")
end

local function fold_text(g: Group, live: boolean, now: number): (string, number)
	local kinds: { any } = {}
	local thoughts, failed = 0, 0
	local spans: { { number } } = {}
	for _, item in g.items do
		if item.k == "think" then
			thoughts += 1
		elseif item.k == "call" then
			-- A refused call started none of its agents.
			table.insert(kinds, { Steps.count_kind(as_tool(item)), if item.failed then 1 else item.agents or 1 })
			if item.started ~= nil then
				table.insert(spans, { item.started, math.max(item.started, item.ended or now) })
			end
			if item.failed then
				failed += 1
			end
		end
	end
	-- omp runs the calls of one message together: a second counts once.
	table.sort(spans, function(a, b) return a[1] < b[1] end)
	local secs, upto = 0, -math.huge
	for _, s in spans do
		secs += math.max(0, s[2] - math.max(s[1], upto))
		upto = math.max(upto, s[2])
	end
	return Stream.words(kinds, if #spans > 0 then secs else nil, thoughts, live), failed
end

local function chev(isopen: boolean): any
	return U.el("span", { class = "ar-s-chev", key = "chev" }, { U.icon(if isopen then "chev" else "chev-r") })
end

local function spinner(): any
	return U.el("span", { class = "ar-s-spin" }, { U.busy_spinner("pending") })
end

-- The line of a running `wait` call: what the subagents do, as on the closed
-- card, or "Waiting" and what for.
local function wait_words(ctx: C.ViewCtx, waits: C.Waits, kit: Kit): string
	local from = kit.owed(ctx, waits.from)
	local text = Steps.wait_text(waits, if from ~= nil then "Reply from " .. from else nil)
	return if Steps.helped(waits) or text == "Waiting" then text else "Waiting · " .. text
end

-- One call: its line, and open, its input and output. `words`: the line of a
-- running `wait` call (wait_words).
local function call_node(ui: C.Ui, pane: number, i: number, item: C.StreamItem, kit: Kit, live: boolean, words: string?): any
	local id = "c" .. tostring(i)
	local isopen = is_open(ui, pane, id)
	local icon, line = kit.tool_summary(as_tool(item))
	line = words or line
	local kids: { any } = {
		if live then spinner() else U.el("span", { class = "ar-s-ic" }, { U.icon(icon) }),
		U.text("ar-s-call-t", line, "t"),
	}
	if item.failed then
		table.insert(kids, U.text("ar-s-bad", "Failed", "x"))
	elseif item.halt ~= nil then
		table.insert(kids, U.text("ar-s-dur", HALT[item.halt :: string], "x"))
	end
	-- A background job ran on after its call returned (`ended`).
	local ended = item.job_end or item.ended
	local secs = if item.started ~= nil and ended ~= nil then ended - item.started else nil
	if item.bg ~= nil then
		table.insert(kids, U.text("ar-s-dur", "background", "d"))
	elseif not live and secs ~= nil and secs >= 5 then
		table.insert(kids, U.text("ar-s-dur", span(secs), "d"))
	end
	local row = U.el("button", {
		key = "r",
		class = "ar-s-call ar-press" .. (if item.failed then " is-failed" else "") .. (if isopen then " is-open" else "") .. (if live then " is-live" else ""),
		actions = { click = "stream-toggle=" .. tostring(pane) .. ":" .. id },
	}, kids)
	if not isopen then
		return U.div("ar-s-callw", { row }, "i" .. tostring(i))
	end
	local io: { any } = {}
	local message = is_message(item)
	local body = if message then message_text(item) else item.full
	if body ~= nil then
		table.insert(io, U.text("ar-s-io-k", if message then "Message" else "Input", "ik"))
		table.insert(io, U.text("ar-s-io", body :: string, "in"))
	end
	if item.out ~= nil and (not message or shows_result(item, body)) then
		table.insert(io, U.text("ar-s-io-k", if live then "Output so far" else "Output", "ok"))
		table.insert(io, U.text("ar-s-io" .. (if item.failed then " is-failed" else ""), item.out :: string, "out"))
	end
	if #io == 0 then
		return U.div("ar-s-callw", { row }, "i" .. tostring(i))
	end
	return U.div("ar-s-callw", { row, U.div("ar-s-io-box", io, "io") }, "i" .. tostring(i))
end

-- A group of messages keeps its own state (`m<first>`) once tapped. One never
-- tapped opens while one of its messages is open: a message opened on its
-- own line (while it ran, or before the next one joined it) stays open in
-- its group. That group is then marked open, so the next tap closes it (as
-- `fold_open`).
local function group_open(ui: C.Ui, pane: number, id: string, idx: { number }): boolean
	local key = tostring(pane) .. ":" .. id
	local state = if ui.folds ~= nil then ui.folds[key] else nil
	if state ~= nil then
		return state
	end
	for _, i in idx do
		if is_open(ui, pane, "c" .. tostring(i)) then
			local folds = ui.folds or {}
			folds[key] = true
			ui.folds = folds
			return true
		end
	end
	return false
end

-- Two or more messages to subagents in a row: one line that names the
-- agents, each address once, in order; open, each message's text under its
-- agent's name, and its result when that says more than "Delivered to X.".
-- Its id is its first call's number.
local function messages_node(ui: C.Ui, pane: number, items: { C.StreamItem }, idx: { number }): any
	local id = "m" .. tostring(idx[1])
	local isopen = group_open(ui, pane, id, idx)
	local names: { string } = {}
	local seen: { [string]: boolean } = {}
	local failed, halted = 0, 0
	local halt: string? = nil
	for _, item in items do
		local _, to = Steps.agent_call(as_tool(item))
		local address = item.target :: string
		if not seen[address] then
			seen[address] = true
			table.insert(names, Steps.recipient(to :: string))
		end
		if item.failed then
			failed += 1
		elseif item.halt ~= nil then
			halted += 1
			halt = item.halt
		end
	end
	local kids: { any } = {
		U.el("span", { class = "ar-s-ic" }, { U.icon("users") }),
		U.text("ar-s-call-t", "Messaging " .. table.concat(names, ", "), "t"),
	}
	if failed > 0 then
		table.insert(kids, U.text("ar-s-bad", if failed == #items then "Failed" else tostring(failed) .. "\u{a0}failed", "x"))
	elseif halt ~= nil then
		local word = HALT[halt :: string]
		table.insert(kids, U.text("ar-s-dur", if halted == #items then word else tostring(halted) .. "\u{a0}" .. string.lower(word), "x"))
	end
	local row = U.el("button", {
		key = "r",
		class = "ar-s-call ar-press" .. (if failed == #items then " is-failed" else "") .. (if isopen then " is-open" else ""),
		actions = { click = "stream-toggle=" .. tostring(pane) .. ":" .. id },
	}, kids)
	if not isopen then
		return U.div("ar-s-callw", { row }, "i" .. tostring(idx[1]))
	end
	local io: { any } = {}
	for k, item in items do
		local _, to = Steps.agent_call(as_tool(item))
		local n = tostring(idx[k])
		table.insert(io, U.text("ar-s-io-k", Steps.recipient(to :: string) .. (if item.failed then " · failed" elseif item.halt ~= nil then " · " .. item.halt :: string else ""), "k" .. n))
		local body = message_text(item)
		if body ~= nil then
			table.insert(io, U.text("ar-s-io", body, "in" .. n))
		end
		if item.out ~= nil and shows_result(item, body) then
			table.insert(io, U.text("ar-s-io" .. (if item.failed then " is-failed" else ""), item.out :: string, "out" .. n))
		end
	end
	return U.div("ar-s-callw", { row, U.div("ar-s-io-box", io, "io") }, "i" .. tostring(idx[1]))
end

-- One thought: an italic line, its title cut to one line; open, its whole
-- text in the same place (user, 2026-11-09: "one line thought with elipsis
-- or pointer, then expands in place without repetition"). The text's bold
-- marks go; a thought the feed sent without its text opens to its title.
local function think_node(ui: C.Ui, pane: number, i: number, item: C.StreamItem): any
	local id = "t" .. tostring(i)
	local isopen = is_open(ui, pane, id)
	local line = item.title or "Thought"
	if isopen and item.text ~= nil then
		local whole = string.match((string.gsub(item.text, "%*%*", "")), "^%s*(.-)%s*$")
		if whole ~= nil and whole ~= "" then
			line = whole
		end
	end
	local row = U.el("button", {
		key = "r",
		class = "ar-s-think ar-press" .. (if isopen then " is-open" else ""),
		actions = { click = "stream-toggle=" .. tostring(pane) .. ":" .. id },
	}, { U.text("ar-s-think-t", line, "t"), chev(isopen) })
	return U.div("ar-s-thinkw", { row }, "i" .. tostring(i))
end

-- The stream -------------------------------------------------------------------------

-- A message the feed cut at LIMIT.stream_text, shown to its last whole line:
-- a cut mid-word leaves an open `**` or code mark as raw text. A message of one
-- line keeps the cut as it is.
local function cut_message(text: string): (string, boolean)
	if not U.clipped(text, C.LIMIT.stream_text) then
		return text, false
	end
	local lines = string.match(string.sub(text, 1, -#"…" - 1), "^(.*)\n")
	return if lines ~= nil and string.find(lines, "%S") then lines else text, true
end

-- What an open fold of steps holds: its calls and thoughts, oldest first; the
-- ones that run now (`runs`, by id) stand elsewhere. `idx`: each item's id.
local function run_nodes(ui: C.Ui, pane: number, items: { C.StreamItem }, idx: { any }, kit: Kit, runs: { [any]: boolean }): { any }
	local inner: { any } = {}
	local k = 1
	while k <= #items do
		local item, at = items[k], idx[k]
		-- Messages to subagents in a row are one line.
		local last = k
		if is_message(item) and not runs[at] then
			while last < #items and is_message(items[last + 1]) and not runs[idx[last + 1]] do
				last += 1
			end
		end
		if last > k then
			table.insert(inner, messages_node(ui, pane, table.move(items, k, last, 1, {}), table.move(idx, k, last, 1, {})))
		elseif item.k == "call" and not runs[at] then
			table.insert(inner, call_node(ui, pane, at, item, kit, false))
		elseif item.k == "think" then
			table.insert(inner, think_node(ui, pane, at, item))
		end
		k = last + 1
	end
	return inner
end
-- The same for a run of an old turn (lib/v_history.luau). `key` keeps its
-- folds apart from the turn's own and from other runs'.
function Stream.run(ui: C.Ui, pane: number, items: { C.StreamItem }, key: string, kit: Kit): { any }
	local idx: { any } = {}
	for i in items do idx[i] = key .. "." .. i end
	return run_nodes(ui, pane, items, idx, kit, {})
end

-- The line of a fold of steps, and what it holds when it is open.
function Stream.fold(act: string, words: string, failed: number, inner: { any }?, key: string): any
	local row: { any } = { U.text("ar-s-fold-t", words, "t") }
	if failed > 0 then
		table.insert(row, U.text("ar-s-fold-t", "·", "dot"))
		table.insert(row, U.text("ar-s-bad", tostring(failed) .. "\u{a0}failed", "bad"))
	end
	table.insert(row, chev(inner ~= nil))
	local fold: { any } = {
		U.el("button", { key = "r", class = "ar-s-fold ar-press" .. (if inner ~= nil then " is-open" else ""), actions = { click = act } }, row),
	}
	if inner ~= nil and #inner > 0 then table.insert(fold, U.div("ar-s-fold-in", inner, "in")) end
	return U.div("ar-s-foldw", fold, key)
end

-- An open question can show a full post in place of a cut text block, or
-- show that block with the question (false). Keep every item's position.
type TextNodes = { [number]: any }
local function stream_nodes(ctx: C.ViewCtx, agent: C.Agent, stream: C.Stream, kit: Kit, working: boolean, blank: boolean, texts: TextNodes?): { any }
	local pane = agent.pane
	local items, offset, ui = stream.items, stream.omitted, ctx.ui
	local owner = ctx.ui_root or ui
	local before = before_answers(stream)
	local groups = group(items, offset, before)
	local kids: { any } = {}
	for gi, g in groups do
		local is_last = gi == #groups
		local from = #kids + 1
		-- Only the first stretch can have lost its first items.
		local head = g.first
		if gi == 1 then
			if g.kind ~= "text" then
				head = head_id(owner, pane, stream.started, g.first, g.idx[#g.idx], offset > 0)
			else
				local heads = drawn_heads[owner]
				if heads ~= nil then heads[pane] = nil end
			end
		end
		if g.kind == "text" and texts ~= nil and texts[g.first - offset] ~= nil then
			local node = texts[g.first - offset]
			if node then table.insert(kids, node) end
		elseif g.kind == "text" then
			local text, cut = cut_message(g.items[1].text or "")
			local msg: { any } = { U.agent_md(agent, text, "md", cut) }
			if cut then
				table.insert(msg, U.text("ar-s-note", if blank then "The rest shows in its pane after a restart" else "The rest is in the pane", "cut"))
			end
			table.insert(kids, U.div("ar-s-msg", msg, "i" .. tostring(g.first)))
		elseif g.kind == "thoughts" then
			for k, item in g.items do
				table.insert(kids, think_node(ui, pane, g.idx[k], item))
			end
		else
			-- The calls that run now: started and not ended, in the turn's last
			-- stretch of work while the agent works. omp runs a message's calls
			-- together, so any of them, not only the last, may still run.
			local runs: { [number]: boolean } = {}
			local live = false
			if working and is_last then
				for k, item in g.items do
					if item.k == "call" and item.started ~= nil and item.ended == nil and item.bg == nil and not item.failed then
						runs[g.idx[k]] = true
						live = true
					end
				end
			end
			local id = "f" .. tostring(head)
			local isopen = fold_open(ui, pane, id, g.items, g.idx)
			local line, failed = fold_text(g, live, ctx.now)
			local inner = if isopen then run_nodes(ui, pane, g.items, g.idx, kit, runs) else nil
			table.insert(kids, Stream.fold("stream-toggle=" .. tostring(pane) .. ":" .. id, line, failed, inner, "g" .. tostring(head)))
			-- The calls it runs now, after their fold, in the turn's order.
			local waits = if live then Steps.waiting(agent.step, agent.tool) else nil
			local words = if waits ~= nil then wait_words(ctx, waits, kit) else nil
			for k, item in g.items do
				if runs[g.idx[k]] then
					table.insert(kids, call_node(ui, pane, g.idx[k], item, kit, true, if item.name == "wait" then words else nil))
				end
			end
		end
		-- Your answers go after what omp did before them (lib/v_prompt.luau).
		if g.first <= offset + before then
			for k = from, #kids do kids[k].p.class ..= " ar-pre-ans" end
		end
	end
	return kids
end

-- The pill and its hovercard ------------------------------------------------------------

-- A time as Tern's agent hub ticks it: `42s`, `8m16s`, `1h05m`.
local function clock(secs: number): string
	secs = math.max(0, math.floor(secs))
	if secs < 60 then
		return string.format("%ds", secs)
	elseif secs < 3600 then
		return string.format("%dm%02ds", secs // 60, secs % 60)
	end
	return string.format("%dh%02dm", secs // 3600, secs % 3600 // 60)
end

-- How long it has run (while it runs) or ran; blank when not known.
local function duration(now: number, started: number?, ended: number?, running: boolean): string
	if started == nil or (not running and ended == nil) then
		return ""
	end
	return clock((if running then now else ended :: number) - started)
end

-- omp lists a subagent's async task as a background job too, so the agents
-- group already shows it (Subagents.runs); a task job with no row stays.
local function own_jobs(detail: C.Detail): { C.Job }
	local hide = Subagents.unlisted(detail.subagents, detail.jobs, detail.subs_cut).hide
	local out: { C.Job } = {}
	for _, job in detail.jobs or {} do
		if job.kind ~= "task" or not (Subagents.of(detail.subagents, job) ~= nil or (hide and job.status == "running")) then
			table.insert(out, job)
		end
	end
	return out
end

-- The subagents and jobs that run now, those the lists left out included.
local function running(detail: C.Detail): (number, number, Subagents.Unlisted)
	local unlisted = Subagents.unlisted(detail.subagents, detail.jobs, detail.subs_cut)
	local agents, jobs = unlisted.agents, unlisted.jobs
	for _, sub in detail.subagents or {} do
		if sub.state == "running" then
			agents += 1
		end
	end
	for _, job in own_jobs(detail) do
		if job.status == "running" then
			jobs += 1
		end
	end
	return agents, jobs, unlisted
end

-- Whether the to-do list has a to-do still open.
local function has_plan(detail: C.Detail): boolean
	for _, task in detail.tasks or {} do
		if task.status ~= "completed" and task.status ~= "abandoned" then
			return true
		end
	end
	return false
end

-- One hub row, as Tern's agent hub draws it: the time first (ticking while
-- it runs), a mark (spinner, check, cross, square), the name, then what it
-- does. A row with more to say (a job's command and caption) opens on a tap.
local function hub_row(ctx: C.ViewCtx, pane: number, key: string, time: string, state: string, name: string, detail: string?, extra: string?): any
	local id = "h" .. key
	local opened = extra ~= nil and is_open(ctx.ui, pane, id)
	local mark = if state == "running"
		then spinner()
		else U.el("span", { class = "ar-s-hub-m" .. (if state == "failed" then " is-bad" else ""), key = "m" }, {
			U.icon(if state == "failed" then "x" elseif state == "cancelled" then "minus" else "check"),
		})
	local kids: { any } = {
		U.text("ar-s-hub-t" .. (if state == "running" then " is-live" else ""), time, "t"),
		mark,
		U.text("ar-s-hub-n", name, "n"),
	}
	if detail ~= nil then
		table.insert(kids, U.text("ar-s-hub-d", detail, "d"))
	end
	local row = U.el(if extra ~= nil then "button" else "div", {
		key = "r",
		class = "ar-s-hub-row is-" .. state .. (if extra ~= nil then " ar-press" else "") .. (if opened then " is-open" else ""),
		actions = if extra ~= nil then { click = "stream-toggle=" .. tostring(pane) .. ":" .. id } else nil,
	}, kids)
	return U.div("ar-s-hub-w", { row, if opened then U.text("ar-s-hub-out", extra :: string, "out") else nil }, key)
end

type Hub = { key: string, state: string, name: string, detail: string?, extra: string?, started: number?, ended: number? }

-- Running rows first, then the newest finished ones.
local function by_activity(a: Hub, b: Hub): boolean
	if (a.state == "running") ~= (b.state == "running") then
		return a.state == "running"
	end
	local at, bt = a.ended or a.started or 0, b.ended or b.started or 0
	if at ~= bt then
		return at > bt
	end
	return a.key < b.key
end

-- The agents & jobs hovercard: the agents, then omp's background jobs, each
-- group running first (as the prototype the user chose showed them).
local function hub_nodes(ctx: C.ViewCtx, detail: C.Detail, kit: Kit): { any }
	local agents: { Hub } = {}
	-- Rows not drawn: the lists left them out, or past LIMIT.subagents.
	local unlisted = Subagents.unlisted(detail.subagents, detail.jobs, detail.subs_cut)
	local left = { Subagents = unlisted.agents, jobs = unlisted.jobs }
	for i, sub in detail.subagents or {} do
		local line = sub.task
		if sub.state == "running" and sub.tool ~= nil then
			local _, summary = kit.tool_summary(sub.tool)
			line = summary
		end
		table.insert(agents, {
			key = "a" .. (sub.path or sub.name .. tostring(i)),
			state = Steps.sub_state(sub, detail.jobs),
			name = sub.name .. (if sub.kind == "tan" then " · background" else ""),
			detail = line,
			started = sub.started,
			ended = sub.ended,
		})
	end
	local jobs: { Hub } = {}
	for _, job in own_jobs(detail) do
		local extra = job.command
		if job.caption ~= nil then
			extra = if extra ~= nil then extra .. "\n\n" .. job.caption else job.caption
		end
		table.insert(jobs, { key = "j" .. job.id, state = job.status, name = job.id, detail = job.label, extra = extra, started = job.started, ended = job.ended })
	end
	local kids: { any } = {}
	for _, part in { { "Subagents", agents }, { "jobs", jobs } } do
		local rows = part[2] :: { Hub }
		local more = left[part[1] :: string]
		if #rows > 0 or more > 0 then
			if rows == agents and #rows > C.LIMIT.subagents then
				-- A failed one is never the row that is left out.
				table.sort(rows, function(a: Hub, b: Hub): boolean
					if (a.state == "failed") ~= (b.state == "failed") then
						return a.state == "failed"
					end
					return by_activity(a, b)
				end)
				more += #rows - C.LIMIT.subagents
				for i = #rows, C.LIMIT.subagents + 1, -1 do
					rows[i] = nil
				end
			end
			table.sort(rows, by_activity)
			table.insert(kids, U.text("ar-s-hub-g", part[1] :: string, "g-" .. (part[1] :: string)))
			for _, row in rows do
				table.insert(kids, hub_row(ctx, detail.pane, row.key, duration(ctx.now, row.started, row.ended, row.state == "running"), row.state, row.name, row.detail, row.extra))
			end
			if more > 0 then
				local plus = if rows == agents and unlisted.agents_plus then "+" else ""
				table.insert(kids, U.text("ar-s-hub-d", string.format("%d%s more", more, plus), "more-" .. (part[1] :: string)))
			end
		end
	end
	return kids
end

type Segment = { id: string, icon: string, label: string, count: string? }

-- The pill's segments that have something to show.
local function segments(detail: C.Detail, agent: C.Agent): { Segment }
	local segs: { Segment } = {}
	if has_plan(detail) then
		local p = agent.progress
		table.insert(segs, { id = "plan", icon = "list-checks", label = "To-dos", count = if p ~= nil then string.format("%d/%d", p.done, p.total) else nil })
	end
	local a, j, unlisted = running(detail)
	if a + j > 0 then
		table.insert(segs, { id = "activity", icon = "users", label = "Subagents & jobs", count = tostring(a + j) .. (if unlisted.agents_plus or unlisted.jobs_plus then "+" else "") })
	end
	return segs
end

-- The pill: segments of an icon and a count split by hairlines; agents &
-- jobs carries a dot in the colour of running work.
local function pill(ctx: C.ViewCtx, detail: C.Detail, segs: { Segment }): any
	local kids: { any } = {}
	for _, s in segs do
		local on = ctx.ui.picks ~= nil and ctx.ui.picks[detail.pane] == s.id
		local inner: { any } = { U.icon(s.icon) }
		if s.count ~= nil then
			table.insert(inner, U.text("ar-s-seg-n", s.count, "n"))
		end
		if s.id == "activity" then
			table.insert(inner, U.el("span", { class = "ar-s-seg-live", key = "live" }))
		end
		table.insert(kids, U.el("button", {
			key = "s-" .. s.id,
			class = "ar-s-seg ar-press" .. (if on then " is-on" else ""),
			title = s.label,
			actions = { click = "stream-pick=" .. tostring(detail.pane) .. ":" .. s.id },
		}, inner))
	end
	return U.div("ar-s-pill", kids, "pill")
end

-- The open segment's hovercard, above the pill; nil when none is open or its
-- segment went (the plan closed, the jobs ended).
local function hovercard(ctx: C.ViewCtx, detail: C.Detail, agent: C.Agent, kit: Kit, segs: { Segment }): any?
	local id = if ctx.ui.picks ~= nil then ctx.ui.picks[detail.pane] else nil
	local selected: Segment? = nil
	for _, s in segs do
		if s.id == id then
			selected = s
		end
	end
	if selected == nil then
		return nil
	end
	local kids: { any } = {}
	local meta: string? = nil
	if id == "plan" then
		kids = { kit.todo_nodes(detail.tasks :: { C.Task }) }
		local p = agent.progress
		if p ~= nil then
			meta = string.format("%d of %d done", p.done, p.total)
		end
	else
		kids = hub_nodes(ctx, detail, kit)
		local a, j, unlisted = running(detail)
		local function some(text: string, plus: boolean): string
			return if plus then (string.gsub(text, "^%d+", "%0+")) else text
		end
		local agent_words = some(U.plural(a, "subagent", "subagents"), unlisted.agents_plus)
		meta = if j == 0 and unlisted.jobs_plus
			then agent_words .. " · maybe more jobs"
			else string.format("%s · %s running", agent_words, some(U.plural(j, "job", "jobs"), unlisted.jobs_plus))
	end
	local head: { any } = {
		U.el("span", { class = "ar-s-hc-ic", key = "ic" }, { U.icon(selected.icon) }),
		U.text("ar-s-hc-title", selected.label, "title"),
		U.text("ar-s-hc-meta", meta or "", "meta"),
		U.el("button", {
			key = "x",
			class = "ar-s-hc-x ar-press",
			title = "Close",
			actions = { click = "stream-pick=" .. tostring(detail.pane) .. ":" .. (id :: string) },
		}, { U.icon("x") }),
	}
	local panel = U.div("ar-s-hc", { U.div("ar-s-hc-head", head, "head"),
		U.keep_scroll("ar-s-hc-body", kids, "body", ctx.ui.editing ~= nil or ctx.ui.search_open == true) }, "hc")
	-- A tap inside stays inside (lib/pop.luau); the roster keeps the open
	-- card's HUD only while it draws.
	panel.p.actions = { click = "pop-stay" }
	require("./pop").hud_drawn(detail.pane)
	return panel
end

-- The nodes of `stream`, under the count of the items it left out.
function Stream.nodes(ctx: C.ViewCtx, agent: C.Agent, stream: C.Stream, kit: Kit, working: boolean, texts: TextNodes?): { any }
	local kids = stream_nodes(ctx, agent, stream, kit, working, agent.undrawn == true, texts)
	if stream.omitted > 0 then
		table.insert(kids, 1, U.text("ar-s-note", "Earlier: " .. U.plural(stream.omitted, "item", "items"), "earlier"))
	end
	return kids
end

-- Adds the open working card's body to `out`: the stream, then the pill's
-- box (a zero-height anchor after the body that the pill and its hovercard
-- hang from). False when the turn was not read yet: the card keeps its fill.
-- `last`: a line that stands for the call that runs now, after the stream's
-- newest item (a mid-turn request's "Waiting for you", lib/v_card.luau): the
-- running calls then stay in their fold, so no second live row shows.
function Stream.render(ctx: C.ViewCtx, agent: C.Agent, kit: Kit, out: { any }, last: any?): boolean
	local detail = ctx.detail
	if detail == nil or detail.pane ~= agent.pane or detail.stream == nil then
		return false
	end
	local stream = detail.stream
	local kids = Stream.nodes(ctx, agent, stream, kit, agent.state == "working" and last == nil)
	if last ~= nil then
		table.insert(kids, last)
	end
	local segs = segments(detail, agent)
	table.insert(out, U.el("div", {
		key = "body",
		class = "ar-card-body ar-s-body" .. (if #segs > 0 then " has-pill" else ""),
		actions = { click = "card=" .. tostring(agent.pane) },
	}, kids))
	if #segs > 0 then
		table.insert(out, U.div("ar-s-box", { pill(ctx, detail, segs), hovercard(ctx, detail, agent, kit, segs) }, "pillbox"))
	end
	return true
end

return Stream
