--!nonstrict
-- Run with: luau tests/v_history.test.luau
-- lib/v_history.luau: the conversation in the open card's text. Where the text
-- rests and what stands over it, how turns join, what a step, a fold and the list
-- do, which item a rewind marks and where omp goes for it, and that nothing you
-- read changes its box when an agent writes. The conversations are the fixture's
-- (prototype/history_turns.luau).
local Fake = require("./helpers/fake_ui")
local C = require("../lib/contracts")
local History = require("../lib/history")
local Model = require("../lib/model")
local Prompt = require("../lib/v_prompt")
local Turns = require("../prototype/history_turns")
local U = require("../lib/ui")
local V = require("../lib/v_history")
U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

-- A clock the test moves, and timers it runs.
local clock, timers = 100000, {}
getfenv(V.new).tern = {
	now = function() return clock end,
	timer = function(ms, fn) table.insert(timers, { at = clock + ms, fn = fn }) end,
}
getfenv(V.new).os = setmetatable({ time = function(at) return if at ~= nil then os.time(at) else 1700000000 + clock // 1000 end }, { __index = os }) :: any
local function pass(wait)
	clock += wait
	local due = timers
	timers = {}
	for _, one in due do
		if one.at <= clock then one.fn() else table.insert(timers, one) end
	end
end
-- A Friday noon, far from a change of the clocks.
local NOW = os.time({ year = 2026, month = 6, day = 12, hour = 12, min = 0, sec = 0 })

-- A card and its roster ---------------------------------------------------------------------

local HIGH = 300
type Card = any
local function card(title: string, live: any, given: any?): Card
	local self: any = {
		ui = { view = "agents", open = 7, drafts = {} }, scrolls = {}, performs = {}, reveals = {},
		agent = { pane = 7, lane = "idle", state = "idle", title = title, cwd = "/repo", program = "omp", omp_session = "s1", since = NOW - 100 },
		live = live, source = if given ~= nil then given else Turns.source("s1", title, live, NOW),
		kind = "ar-card-body", key = "body", path = "card7",
	}
	function self.detail()
		local l = self.live
		return { pane = 7, text = l.text, stream = { items = {}, omitted = 0, whole = true, prompt = l.prompt, started = l.started,
			answers = l.answers, answers_at = l.answers_at, answers_cancelled = l.answers_cancelled, start_irc = l.irc, prompt_id = l.prompt_id } }
	end
	function self.draw()
		local ctx = { now = self.now or NOW, ui = self.ui, history = self.source, detail = self.detail(), open_path = self.path }
		local body = U.el("div", { key = self.key, class = self.kind }, if self.live.nodes ~= nil then self.live.nodes() elseif self.live.text ~= nil then { U.md(self.live.text, "text") } else {})
		local kids = { U.div("ar-card-main", {}, "main"), body, U.div("ar-cold-anchor", { U.text("", "", "hit"), U.text("", "", "quota") }, "cold"), U.div("ar-quicks", { U.text("", "yes", "q") }, "quick"), U.div("ar-reply", { U.text("", "field", "f") }, "reply") }
		V.before(ctx, self.agent)
		self.kids = V.card(ctx, self.agent, kids)
		local long, between = Prompt.decorate(ctx, self.agent, body)
		V.decorate(ctx, self.agent, body, long, between)
		self.body = body
		-- Tern refuses a whole view for it.
		local twice = Fake.duplicate_key(U.div("", self.kids)) or Fake.duplicate_key(U.div("", { body }))
		if twice ~= nil then check("no two children of a node have the same key", false, twice) end
		self.box = U.el("div", body.p, { U.node("scroll", { key = "inner", stick = "end" }, table.clone(body.c)) })
		V.boxed(ctx, self.agent, self.box)
		self.last_body = body
		V.after(self.hands(), self.path, body)
		return body
	end
	function self.hands()
		return {
			ui = self.ui, agent = self.agent,
			frame = function(ops) table.insert(self.scrolls, ops[1]) end,
			reveal = function(path) table.insert(self.reveals, path) end, place = function() end,
			render = function() self.draw() end,
			-- (As lib/rewind_card.luau `open` does.)
			perform = function(act, value)
				table.insert(self.performs, act .. "=" .. value)
				if act ~= "rwp-open" then return end
				self.ui.sheet = { kind = "rewind", card = true, pane = 7 }
				V.opening(self.ui, 7)
			end,
			reader = { api = nil },
		}
	end
	function self.act(act, value, n)
		V.act(act, value, n, self.hands())
		return self.draw()
	end
	-- A report of Tern's: the text's start is `top` over the box's.
	function self.scroll(top, height, width, high)
		local _, again = V.scrolled(self.ui, self.agent, { top = top, content = { h = height or 2000 }, view = { h = high or HIGH, w = width or 500 } }, "x." .. self.path .. "." .. self.body.p.key .. ".inner")
		if again then self.draw() end
	end
	-- Time goes on: the timers run, and the scroll that a join asked for is told.
	function self.settle()
		for _ = 1, 6 do
			pass(300)
			local asked = #self.scrolls
			if asked > 0 and self.scrolls[asked][3] == "line-down" then
				table.clear(self.scrolls)
				self.scroll(20)
			end
		end
		return self.body
	end
	return self
end

-- The card's parts, as one node.
local function parts(c: Card): any
	return U.div("", c.kids)
end
local function turns(body): { any }
	return Fake.by_class(body, "ar-hist-turn")
end
-- The turns drawn, by the number on each pill.
-- The parts of the text from where it began.
local function began(body): { any } return (Fake.by_key(body, "from") :: any).c end
local function numbers(body): string
	local out = {}
	for _, turn in turns(body) do
		local pill = Fake.find(turn, function(n) return n.p ~= nil and n.p.key == "num" end)
		if pill ~= nil then table.insert(out, (string.match(Fake.text(pill), "^(%d+)/"))) end
	end
	return table.concat(out, " ")
end
local function has(body, words: string): boolean
	return string.find(Fake.text(body), words, 1, true) ~= nil
end
local function button_with(root, act: string): any
	return Fake.find(root, function(n) return Fake.act(n) == act end)
end
local function press_mark(c: Card, index: number)
	local jump = Fake.by_class(c.box, "ar-hist-jump")[index]
	local act, value = string.match(Fake.act(jump) :: string, "^([^=]+)=(.+)$")
	return c.act(act, value)
end
local function item_with(root, words: string): any
	return Fake.find(root, function(n) return (Fake.has_class(n, "ar-prompt") or Fake.has_class(n, "ar-hist-line")) and string.find(Fake.text(n), words, 1, true) ~= nil end)
end

local LONG = string.rep("A long reply that goes on. ", 90)
local ledger = { prompt = "Check the export.", started = NOW - 600, text = LONG }

-- Rest --------------------------------------------------------------------------------------

do
	local c = card("LEDGER", ledger)
	local first = c.draw()
	check("the first draw is your newest turn alone, so a card opens as it did", numbers(first) == "" and has(first, "Check the export."))
	local key = first.p.key
	check("its box keeps Simul's own key", key == "body")
	local body = c.settle()
	check("your older turns join over it, in the same box", body.p.key == key and string.match(numbers(body), "26$") ~= nil)
	check("a part of them at first", #turns(body) <= V.JOIN)
	local n = #turns(body)
	c.scroll(7020, 9000)
	local marks = Fake.by_class(c.box, "ar-hist-tick")
	local weight = 0
	for _, tick in marks do weight += tick.p.grow end
	check("the newest prompt starts one measured reply from the end of the scrollbar",
		#marks == n + 1 and Fake.has_class(marks[#marks], "is-cur") and math.abs(marks[#marks].p.grow / weight - 1980 / 9000) < 0.001)
	c.scroll(200, 9000)
	body = c.settle()
	check("and more as you come near the first one", #turns(body) > n and string.match(numbers(body), "^1 ") ~= nil and body.p.key == key)
	check("in order, each once", numbers(body) == "1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26", numbers(body))
	marks = Fake.by_class(c.box, "ar-hist-tick")
	check("a backward join adds only the prompts and spaces them by the lengths of the turns",
		#marks == 27 and marks[1].p.grow ~= marks[2].p.grow and not Fake.has_class(marks[27], "is-cur"))
	c.scroll(3000, 9000)
	local reading = Fake.by_class(c.box, "is-cur")[1]
	c.scroll(5500, 9000)
	check("a drag between old turns moves the reading mark without a step",
		reading ~= nil and Fake.by_class(c.box, "is-cur")[1].p.key ~= reading.p.key)
	check("the text reports where it rests, and a long reply does not follow its end", c.box.c[1].p.report == true and c.box.c[1].p.stick == nil)
	check("an old turn has one line for its work, not the steps", has(body, "Worked 1m · ") and not has(body, "drift.sql"))
	check("a short reply rests at its end", (function()
		local short = card("LEDGER", { prompt = "Tests?", started = NOW - 60, text = "All pass." })
		short.draw()
		return short.box.c[1].p.stick == "end"
	end)())
end

-- What agents sent after your newest message.
local atlas = { prompt = "[W3 session] The search is checked.", started = NOW - 300, text = "All three checks are done." }
do
	local c = card("ATLAS", atlas)
	local body = c.draw()
	local mine = Fake.by_key(body, "mine")
	check("the text rests at your own message, not at the agent's newest one", mine ~= nil and has(mine, "Use three workers.") and body.c[1].p.key == "from" and began(body)[1] == mine)
	check("the agents' first messages are one line, the newest is in full", has(body, "W1, W2 · 2 earlier messages") and not has(body, "clean in all nine languages") and has(body, "The search is checked."))
	local note = Fake.by_class(body, "ar-hist-note")[1]
	check("a note says what came since, and how the newest reply begins", note ~= nil and has(note, "W1, W2, W3 · 3 messages · 5m ago") and has(note, "All three checks are done"))
	body = c.act("hist-side", "7:3")
	check("the line opens in its place", has(body, "The build is clean in all nine languages.") and body.p.key == "body")
	c.settle()
	check("agents who write after your prompt do not get marks of their own", #Fake.by_class(c.box, "ar-hist-tick") == 3)
	body = c.act("hist-since", "7")
	check("the note leads to what came since, with the turn before it", body.p.key ~= "body" and Fake.by_key(body, "mine") ~= nil and Fake.has_class(began(body)[1], "ar-hist-lead"))
end

-- A worker's turns are all its lead's: they stand for themselves.
do
	local c = card("W3: Tests", { prompt = "[LEAD session] Run the release tests.", started = NOW - 60, text = "Done." })
	c.draw()
	check("a worker's card steps through its lead's messages", numbers(c.settle()) == "1 2 3")
	check("a conversation between agents has no prompt marks", Fake.by_key(c.box, "marks") == nil)
	check("and rests at the newest", c.box.c[1].p.stick == "end")
	local direct = card("W3: Tests", { prompt = "Run my tests too.", started = NOW - 60, text = "Done." })
	direct.draw()
	direct.settle()
	local ticks = Fake.by_class(direct.box, "ar-hist-tick")
	local strip = Fake.by_key(direct.box, "marks")
	check("the first prompt you send to a worker starts below its lead's messages",
		#ticks == 1 and strip ~= nil and strip.c ~= nil and strip.c[1] ~= ticks[1] and strip.c[1].p.grow > 0)
end

do
	local c = card("roster", ledger)
	c.draw()
	c.settle()
	for _, index in { 2, 4, 4, 1 } do
		local body = press_mark(c, index)
		check("a tap lands on prompt " .. index .. " without sliding the text again",
			Fake.has_class(Fake.by_class(c.box, "ar-hist-tick")[index], "is-cur")
			and not Fake.has_class(body, "is-from-up") and not Fake.has_class(body, "is-from-down"))
	end
	check("the first prompt shows the whole small conversation before the first scroll report",
		has(c.body, ledger.prompt) and numbers(c.body) == "1 2 3 4 5 6")
	check("the next arrow still shows the direction of travel", Fake.has_class(c.act("hist-step", nil, 1), "is-from-down"))
end

-- A click can improve the measured position without moving its target.
-- Two equally weighted old turns need not be equally tall.
do
	local function pair(id: string, first: string, second: string, live: any?)
		local own = live or ledger
		local index = { schema = 2, session = "s1", last = "u3", turns = {}, pages = { { id = id, first = 1, last = 3, bytes = 22000 } } }
		local page = {}
		for n, text in { first, second, own.prompt } do
			local at = own.started - (3 - n) * 200
			index.turns[n] = { n = n, id = "u" .. n, at = at, who = "you", head = string.sub(text, 1, 140), steps = 0, edits = 0, page = id }
			table.insert(page, { k = "prompt", n = n, id = "u" .. n, at = at, who = "you", text = text })
			table.insert(page, { k = "text", n = n, id = "t" .. n, text = LONG, full = true })
		end
		return card("MARKS", own, { session = "s1", index = index, pages = { [id] = page }, wanted = {}, ran = true })
	end
	local function ticks(c) return Fake.by_class(c.box, "ar-hist-tick") end
	local function newest_start(c)
		local t = ticks(c)
		return (t[1].p.grow + t[2].p.grow) / (t[1].p.grow + t[2].p.grow + t[3].p.grow)
	end
	local c = pair("taps", "First", "Second")
	c.draw()
	c.scroll(0, 1200)
	c.settle()
	c.scroll(1200, 2400)
	local function starts()
		local t = ticks(c)
		return t[1].p.grow / (t[1].p.grow + t[2].p.grow + t[3].p.grow), newest_start(c)
	end
	local middle, last = starts()
	for _, landing in { { 2, 330 }, { 1, 0 }, { 3, 1420 }, { 2, 330 } } do
		local index, top = landing[1], landing[2]
		press_mark(c, index)
		local a, b = starts()
		-- A resize can reach the screen before the first scroll report
		-- of the replacement box. It must not undo the tap.
		c.scroll(top, 2400, if index == 1 then 300 else 500)
		local x, y = starts()
		check("the marks stay put on the jump to prompt " .. index .. " and after the scroll report",
			a == middle and b == last and x == middle and y == last and Fake.has_class(ticks(c)[index], "is-cur"))
	end
	c.scroll(365, 2400)
	check("the highlight tracks the measured turn even if the mark is farther down", Fake.has_class(ticks(c)[2], "is-cur"))
	c.scroll(0, 2400)
	check("the highlight can still scroll back to the first prompt", Fake.has_class(ticks(c)[1], "is-cur"))

	c = pair("reflow", "First", "Second")
	c.draw()
	c.scroll(0, 1200)
	c.settle()
	c.scroll(1200, 2400)
	check("the measured newest prompt is halfway down", math.abs(newest_start(c) - 0.5) < 0.001)
	c.scroll(2300, 3600, 300)
	check("a narrower view does not count all wrapped lines against the newest turn", math.abs(newest_start(c) - 2 / 3) < 0.05)
	c.act("hist-to", "7:2")
	c.scroll(200, 2600)
	c.scroll(300, 2600)
	check("reading down after a jump cannot move the highlight above the jump", Fake.has_class(ticks(c)[2], "is-cur"))

	c = pair("widen", "First", "Second", { prompt = "Third", started = NOW - 60, text = "Done." })
	c.draw()
	c.scroll(0, HIGH)
	c.settle()
	c.scroll(2500, 2500 + HIGH)
	c.scroll(900 - HIGH, 900, 800)
	check("at the bottom after widening, a short newest turn still fills its viewport",
		Fake.has_class(ticks(c)[3], "is-cur") and math.abs(newest_start(c) - (900 - HIGH) / 900) < 0.001)

	c = pair("append", "First", "Second", { prompt = "Third", started = NOW - 60, text = "Working." })
	c.agent.state, c.kind = "working", "ar-card-body ar-s-body"
	c.draw()
	c.act("hist-to", "7:2")
	c.scroll(400, 1800)
	c.live.text = LONG
	c.draw()
	c.scroll(500, 3800)
	check("a reply growing below the jump leaves the second prompt at its measured start",
		Fake.has_class(ticks(c)[2], "is-cur") and math.abs(ticks(c)[1].p.grow - 400) < 0.01)

	local big = string.rep("A long prompt. ", 530)
	c = pair("folded", big, big)
	c.draw()
	c.settle()
	local before = ticks(c)
	c.act("hist-fold", "7:1.1p")
	local after = ticks(c)
	check("only the expanded prompt occupies its full height",
		before[1].p.grow == before[2].p.grow and after[1].p.grow > 2 * after[2].p.grow)

	c.act("hist-to", "7:2")
	c.scroll(1500, 2800)
	c.act("hist-fold", "7:2.1p")
	c.scroll(0, 3900)
	check("the first drag after unfolding a prompt can reach the previous turn",
		Fake.has_class(ticks(c)[1], "is-cur") and math.abs(ticks(c)[1].p.grow - 1500) < 0.01)

	c = pair("before-join", "First", "Second", { prompt = big, text = LONG, started = NOW - 600,
		answers = { { question = "Ready?", answer = "Yes" } }, answers_at = NOW - 500 })
	c.draw()
	c.scroll(300, 1000)
	local only = ticks(c)[1]
	local before_join = press_mark(c, 1)
	c.scroll(2000, 3400)
	check("a tap before the join adds the original prompt without moving its mark",
		has(began(before_join)[1], big) and #ticks(c) == 1 and ticks(c)[1].p.key == only.p.key and Fake.has_class(ticks(c)[1], "is-cur"))

	c = pair("answered", "First", "Second", { prompt = big, text = LONG, started = NOW - 600,
		answers = { { question = "Ready?", answer = "Yes" } }, answers_at = NOW - 500 })
	c.draw()
	c.scroll(0, 1000)
	c.settle()
	c.scroll(2000, 3000)
	c.scroll(1700, 3000)
	check("the original prompt above an answer belongs to the newest mark",
		newest_start(c) < 1700 / 3000 and Fake.has_class(ticks(c)[3], "is-cur"))

	local original = newest_start(c)
	press_mark(c, 3)
	c.scroll(1600, 3000)
	check("the newest mark stays put and jumps to the prompt before the answers",
		has(began(c.body)[1], big) and not has(began(c.body)[1], "Ready?") and newest_start(c) == original)

	c.path = "page.card7"
	check("a move to another page keeps the original prompt above the answers in sight", has(began(c.draw())[1], big))
	c.agent.state, c.kind = "working", "ar-card-body ar-s-body"
	c.act("hist-to", "7:2")
	local body = c.act("hist-step", nil, 1)
	check("an ordinary step returns to the running work, not the prompt above the answers",
		has(began(body)[1], "Ready?") and not has(began(body)[1], big) and has(Fake.by_key(body, "join"), big))

	for _, cancelled in { true, false } do
		local delayed = pair("delayed", "First", "Second", { prompt = "Original", text = LONG, started = NOW - 600,
			answers = if cancelled then nil else { { question = "Ready?", answer = "Yes" } }, answers_cancelled = cancelled, answers_at = NOW - 500 })
		local pages = delayed.source.pages
		delayed.source.pages = {}
		delayed.draw()
		check("a missing original prompt offers no jump to the answers or cancellation", #ticks(delayed) == 0)
		delayed.source.pages, delayed.source.wanted = pages, {}
		delayed.draw()
		delayed.settle()
		check("once the page arrives, its mark shows the original prompt", has(began(press_mark(delayed, #ticks(delayed)))[1], "Original"))
	end

	c = pair("sender", "[PLAN session] Run the checks.", "My question")
	c.draw()
	c.settle()
	check("a sender prefix still excludes an agent message when the index says you", #ticks(c) == 2 and ticks(c)[1].p.key == "t2")
	body = press_mark(c, 1)
	check("a gap before the first mark does not send a press to the agent's turn",
		has(began(body)[1], "My question") and not has(began(body)[1], "Run the checks."))
	body = press_mark(c, 2)
	check("the newest mark returns to the prompt", has(began(body)[1], ledger.prompt))

	c = card("LEDGER", ledger)
	c.draw()
	c.settle()
	c.scroll(0, 9100)
	local first = ticks(c)[1].p.key
	c.settle()
	check("a join above the top keeps the reading mark without another report",
		ticks(c)[1].p.key ~= first and Fake.by_class(c.box, "is-cur")[1].p.key == first)
end

-- The styles light a mark while the text scrolls: this is their sum
-- (styles/history.css, `--ma` and `animation-range`), for a text of `height`.
do
	local function px(bound): number return tonumber(string.match(bound.w, "^(.+)ch$")) :: number end
	local function lit(c, top: number, height: number): string
		local marks = Fake.by_key(c.box, "marks") :: any
		local out = {}
		for _, tick in Fake.by_class(c.box, "ar-hist-tick") do
			if not Fake.has_class(tick, "is-live") then
				if Fake.has_class(tick, "is-cur") then table.insert(out, tick.p.key) end
				continue
			end
			local anchor = px(marks.p.min)
			local range = height - px(marks.p.max)
			local ma = if Fake.has_class(marks, "is-tail") then range + px(marks.p.max) - anchor else anchor
			local mb = range + px(marks.p.max) - ma
			local function edge(x: number): number return math.min(x, 1) * ma + math.max(x - 1, 0) * mb end
			if top >= edge(px(tick.p.min)) and top < edge(px(tick.p.max)) then table.insert(out, tick.p.key) end
		end
		return table.concat(out, " ")
	end
	local function live(c): number return #Fake.by_class(c.box, "is-live") end
	local function class(c): string
		local tick = Fake.by_class(c.box, "is-cur")[1]
		return if tick ~= nil then tick.p.key else ""
	end

	local c = card("LEDGER", ledger)
	c.draw()
	c.settle()
	c.scroll(7020, 9000)
	local wrong, seen = {}, {}
	for top = 8700, 6200, -37 do
		local now = lit(c, top, 9000)
		seen[now] = true
		-- The same place, reported to a card of its own.
		local other = card("LEDGER", ledger)
		other.draw()
		other.settle()
		other.scroll(7020, 9000)
		other.scroll(top, 9000)
		if now ~= class(other) then table.insert(wrong, top .. ": " .. now .. ", not " .. class(other)) end
	end
	local n = 0
	for _ in seen do n += 1 end
	check("with no report, the mark that lights during a scroll is the one that a rest there marks", #wrong == 0 and n > 1, table.concat(wrong, "; "))

	c.scroll(200, 9000)
	local before, first = lit(c, 200, 9000), Fake.by_class(c.box, "ar-hist-tick")[1].p.key
	c.settle()
	check("after older turns join above, the scroll still starts from the newest turn's measured place",
		Fake.by_class(c.box, "ar-hist-tick")[1].p.key ~= first and before == first and live(c) == 27
		and lit(c, 14000 - 1980, 14000) == "t27" and lit(c, 14000 - 1981, 14000) == "t26")

	press_mark(c, 5)
	check("a jump keeps its mark until its landing is measured", live(c) == 0 and lit(c, 400, 9000) == "t5")
	c.scroll(3000, 14000)
	check("and then the next drag moves it", live(c) > 0 and lit(c, 3000, 14000) == "t5" and lit(c, 2980, 14000) == "t5"
		and lit(c, 2900, 14000) == "t4" and lit(c, 13000, 14000) ~= "t5", lit(c, 3000, 14000) .. " " .. lit(c, 2900, 14000))
	press_mark(c, 1)
	check("the first prompt needs no landing", lit(c, 0, 9000) == "t1" and lit(c, 5000, 9000) ~= "t1")

	c = card("LEDGER", { prompt = "Check the export.", started = NOW - 60, text = "Working." })
	c.agent.state, c.kind = "working", "ar-card-body ar-s-body"
	c.draw()
	c.settle()
	c.scroll(3000, 3400)
	local at = lit(c, 3000, 3400)
	check("a reply that grows below you does not move the marks above it", at == lit(c, 3000, 9000) and lit(c, 2000, 3400) == lit(c, 2000, 9000) and at ~= lit(c, 1000, 9000))

	-- Tern draws old turns shorter than it took them for, once you reach them.
	c = card("LEDGER", { prompt = "Check the export.", started = NOW - 600, text = "Done." })
	c.draw()
	c.scroll(0, HIGH + 1)
	c.settle()
	c.scroll(2000, 4000)
	c.scroll(500, 3960)
	check("the end of the text lights the newest mark, whatever height the old turns lost",
		lit(c, 3960 - HIGH, 3960) == "t27" and lit(c, 3960 - HIGH - 40, 3960) == "t26")
	c.scroll(3960 - HIGH, 3960)
	check("at rest too", class(c) == "t27")
end

-- No index yet, or one from before this turn: the card as it was.
do
	local c = card("ATLAS", atlas, false)
	c.source = nil
	local body = c.draw()
	check("with no conversation the card draws its own turn alone", #turns(body) == 0 and has(body, "The search is checked.") and has(body, "All three checks are done."))
	local stale = table.clone(Turns.source("s1", "ATLAS", { prompt = "x", started = NOW - 9000, text = "y" }, NOW))
	stale.ran = false
	c.source = stale
	body = c.draw()
	check("an index from before this turn can miss turns: it does not count", #turns(body) == 0)
	-- You read on; then the index comes.
	c.scroll(120, 900)
	c.source = Turns.source("s1", "ATLAS", atlas, NOW)
	body = c.draw()
	check("when it comes while you read, the box and your place stay", body.p.key == "body" and has(body, "The search is checked."))
end

do
	local c = card("LEDGER", ledger)
	local source = c.source
	c.source = nil
	c.draw()
	press_mark(c, 1)
	c.source = source
	c.draw()
	c.settle()
	check("the index gives a live prompt its number and restores the turns above it",
		#turns(c.body) > 0 and Fake.by_class(c.box, "is-cur")[1].p.key == "t27")
	check("a step up after that jump goes to the immediately previous turn", has(began(c.act("hist-step", nil, -1))[1], "Show me the rollback"))
end

-- What the card drew before the index came has no number yet: the first one it gives counts.
do
	local c = card("LEDGER", ledger)
	local source = c.source
	local total = #V.groups(source.index, #source.index.turns)
	c.source = nil
	c.draw()
	c.act("hist-rewind", "7")
	check("with no index, the rewind of your newest message goes by omp's outline", c.ui.sheet.to == nil and c.ui.sheet.last == nil and Fake.has_class(item_with(c.body, "Check the export."), "is-pick"))
	c.source = source
	local body = c.draw()
	check("when the index comes, the mark stays on it", #Fake.by_class(body, "is-pick") == 1 and Fake.has_class(item_with(body, "Check the export."), "is-pick")
		and c.ui.sheet.to == source.index.turns[#source.index.turns].id)
	check("and the text holds what it held", #turns(body) == 0 and has(Fake.by_class(parts(c), "ar-hist-takes")[1], "Takes out 1 message") and total > 20)
	c.ui.sheet = nil
	c.draw()
	-- Two turns come between: the script was late.
	local late = table.clone(source)
	late.index = table.clone(source.index)
	late.index.turns = table.clone(source.index.turns)
	table.insert(late.index.turns, #late.index.turns, { n = #late.index.turns, id = "between", at = ledger.started - 50, who = "you", head = "Between.", steps = 0, edits = 0, page = late.index.turns[1].page })
	late.index.turns[#late.index.turns] = table.clone(late.index.turns[#late.index.turns])
	late.index.turns[#late.index.turns].n = #late.index.turns
	c.act("hist-rewind", "7")
	c.source = late
	body = c.draw()
	check("nor does it move when the index tells of a turn before it", #Fake.by_class(body, "is-pick") == 1 and has(Fake.by_class(body, "is-pick")[1], "Check the export.") and c.ui.sheet.to == source.index.turns[#source.index.turns].id)
	-- omp goes to another branch in its pane: that turn is gone.
	local other = table.clone(late)
	other.index = table.clone(late.index)
	other.index.turns = table.move(late.index.turns, 1, 5, 1, {})
	c.source = other
	c.draw()
	check("a rewind to a message that is not in the conversation any more closes", c.ui.sheet == nil and #Fake.by_class(c.body, "is-pick") == 0)
end
do
	-- The key, then an index that has a turn more before the card's own.
	local c = card("LEDGER", ledger)
	local whole = c.source
	local n = #whole.index.turns
	local function with(turns)
		local source = table.clone(whole)
		source.index = table.clone(whole.index)
		source.index.turns = turns
		return source
	end
	c.source = with(table.move(whole.index.turns, 1, n - 1, 1, {}))
	c.draw()
	c.ui.sheet = { kind = "rewind", card = true, pane = 7 }
	V.opening(c.ui, 7)
	local more = table.move(whole.index.turns, 1, n - 1, 1, {})
	table.insert(more, { n = n, id = "between", at = ledger.started - 50, who = "you", head = "Between.", steps = 0, edits = 0, page = more[1].page })
	local own = table.clone(whole.index.turns[n])
	own.n = n + 1
	table.insert(more, own)
	c.source = with(more)
	local body = c.draw()
	check("a rewind opens at the message that was there for the key", #Fake.by_class(body, "is-pick") == 1 and has(Fake.by_class(body, "is-pick")[1], "Check the export.") and c.ui.sheet.to == own.id)

	c = card("LEDGER", ledger, with(table.move(whole.index.turns, 1, n - 1, 1, {})))
	c.draw()
	c.settle()
	press_mark(c, #Fake.by_class(c.box, "ar-hist-jump"))
	c.source = with(more)
	c.draw()
	c.ui.sheet = { kind = "rewind", card = true, pane = 7 }
	V.opening(c.ui, 7)
	body = c.draw()
	local picked = Fake.by_class(body, "is-pick")
	check("when an index catches up after a jump, the rewind still targets that live prompt",
		c.ui.sheet.to == own.id and #picked == 1 and has(picked[1], ledger.prompt))
end
do
	-- One message of yours, then only agents': the card opened before the index.
	local c = card("ATLAS", atlas)
	local source = c.source
	c.source = nil
	c.draw()
	c.source = source
	local body = c.draw()
	check("your own message is drawn from the session, not the agent's in its place", has(Fake.by_key(body, "own"), "Use three workers.") and not has(Fake.by_key(body, "own"), "The search is checked."))
end
do
	-- A guest's message, and another agent's: omp's outline does not name them.
	local c = card("LEDGER", ledger)
	c.source = nil
	c.live = { prompt = "Guest asks.", started = NOW - 60, text = "Yes." }
	local detail = c.detail
	c.detail = function()
		local d = detail()
		d.stream.guest = "Ann"
		return d
	end
	local function rewinds(body) return Fake.find(body, function(n) return n.p ~= nil and n.p.key == "rw" end) ~= nil end
	check("with no index, a guest's message has no rewind: omp's newest message of yours is an older one", not rewinds(c.draw()))
	c.act("hist-rewind", "7")
	check("and the key goes nowhere", c.ui.sheet.to == nil and c.ui.sheet.last == "")
	c.detail = detail
	c.live = { prompt = "", started = NOW - 60, text = "Yes.", irc = { id = "m", from = "9", label = "SHIP" } }
	c.ui.sheet = nil
	check("an agent's message neither", not rewinds(c.draw()))
	c.live = ledger
	check("yours has one", rewinds(c.draw()))
end

-- An agent writes ------------------------------------------------------------------------------

do
	local own = { prompt = "Which languages do we ship?", started = NOW - 500, text = LONG }
	local c = card("LEDGER", own)
	c.draw()
	c.settle()
	local key = c.body.p.key
	local before = Fake.text(Fake.by_key(c.body, "text"))
	-- omp's answer to an agent's message is the card's own turn now.
	local index = table.clone(c.source.index)
	index.turns = table.clone(index.turns)
	local last = index.turns[#index.turns]
	table.insert(index.turns, { n = last.n + 1, id = "m1", at = NOW - 20, who = "agent", from = "SHIP", to = "t1", head = "The gate runs.", steps = 0, edits = 0, page = last.page })
	c.source = table.clone(c.source)
	c.source.index = index
	c.live = { prompt = "", started = NOW - 20, text = "I run nothing.", irc = { from = "9", label = "SHIP" } }
	c.agent.state = "working"
	c.draw()
	check("an agent's message does not take the place of yours: the same box, your message first", c.body.p.key == key
		and has(Fake.by_key(c.body, "mine"), "Which languages do we ship?"))
	check("your turn keeps the form it had", Fake.text(Fake.by_key(Fake.by_key(c.body, "mine"), "text")) == before)
	check("its copy and pen go, its rewind stays", Fake.find(Fake.by_key(c.body, "mine"), function(n) return n.p ~= nil and n.p.title == "Edit this message" end) == nil)
	check("the note says that omp works on it", has(Fake.by_class(c.body, "ar-hist-note")[1], "SHIP · 1 message") and #Fake.by_class(c.body, "ar-hist-busy") > 0)
	c.now = NOW + 3 * 3600
	c.draw()
	local copy = Fake.find(Fake.by_key(c.body, "mine"), function(n) return n.p ~= nil and n.p.actions ~= nil and n.p.actions.menu ~= nil and Fake.has_class(n, "ar-prompt-b") end)
	check("its menu copies that message, and rewinds to before it", copy ~= nil and copy.p.actions.menu[1].id == "copy" and copy.p.actions.menu[2].id == "hist-rewind=7:" .. last.n .. ":1")
	check("its time goes on", has(Fake.by_key(c.body, "mine"), "You · " .. Model.age(c.now - own.started, true)))
end

-- Three agents write one after the other, and the script is slower than they are.
do
	local c = card("LEDGER", { prompt = "Which languages do we ship?", started = NOW - 500, text = LONG })
	c.draw()
	c.settle()
	local source = c.source
	local index = table.clone(source.index)
	index.turns = table.clone(index.turns)
	local last = #index.turns
	for i = 1, 3 do
		c.live = { prompt = "Report " .. i, started = NOW - 90 + i * 20, text = "Noted " .. i .. ".", irc = { id = "m" .. i, from = "9", label = "W" .. i } }
		c.draw()
		table.insert(index.turns, { n = last + i, id = "e" .. i, msg = "m" .. i, at = NOW - 95 + i * 20, who = "agent", from = "W" .. i, to = "t" .. i, head = "Report " .. i, steps = 0, edits = 0, page = index.turns[last].page })
	end
	c.source = table.clone(source)
	c.source.index = index
	c.draw()
	local targets = {}
	for _, n in Fake.by_class(c.body, "ar-prompt") do
		local from = string.match(Fake.text(n), "W%d")
		local rw = Fake.find(n, function(x) return x.p ~= nil and x.p.key == "rw" end)
		if from ~= nil and rw ~= nil then table.insert(targets, from .. " " .. (string.match(Fake.act(rw), ":(%d+):1$") or "own")) end
	end
	check("each one's message is there once, with its own rewind", table.concat(targets, ", ") == string.format("W1 %d, W2 %d, W3 own", last + 1, last + 2), table.concat(targets, ", "))
end

-- Your turn ended at once, and an agent's prompt opened one in the same second.
do
	local own = { prompt = "Go on with the plan.", started = NOW - 500, text = "The provider is down." }
	local c = card("LEDGER", own)
	c.draw()
	c.settle()
	local index = table.clone(c.source.index)
	index.turns = table.clone(index.turns)
	local last = index.turns[#index.turns]
	local page = { { k = "prompt", n = last.n + 1, id = "e1", at = NOW - 499, who = "agent", from = "W1", text = "Report 1" } }
	table.insert(index.turns, { n = last.n + 1, id = "e1", at = NOW - 499, who = "agent", from = "W1", head = "Report 1", steps = 0, edits = 0, page = "e" })
	table.insert(index.turns, { n = last.n + 2, id = "e2", at = NOW - 60, who = "agent", from = "W2", head = "Report 2", steps = 0, edits = 0, page = "e" })
	index.pages = table.clone(index.pages)
	table.insert(index.pages, { id = "e", first = last.n + 1, last = last.n + 1, bytes = 10 })
	c.live = { prompt = "[W1 session] Report 1", started = NOW - 499, text = "Noted 1." }
	c.draw()
	c.source = table.clone(c.source)
	c.source.index, c.source.pages = index, table.clone(c.source.pages)
	c.source.pages.e = page
	c.live = { prompt = "[W2 session] Report 2", started = NOW - 60, text = "Noted 2." }
	c.draw()
	check("two turns that began together are each drawn from the session", has(Fake.by_key(c.body, "mine"), "Go on with the plan."), Fake.text(Fake.by_key(c.body, "mine")))
end

-- An agent writes after a turn in which you answered omp's question.
do
	local own = { prompt = "Write the drift report.", started = NOW - 500, text = LONG, answers = { { question = "Send it to the partner?", answer = "Yes" } }, answers_at = NOW - 400 }
	local c = card("LEDGER", own)
	c.draw()
	c.settle()
	local before = has(c.body, "Write the drift report.") and has(c.body, "Send it to the partner?")
	local index = table.clone(c.source.index)
	index.turns = table.clone(index.turns)
	local last = index.turns[#index.turns]
	table.insert(index.turns, { n = last.n + 1, id = "m1", msg = "m1", at = NOW - 20, who = "agent", from = "SHIP", to = "t1", head = "The gate runs.", steps = 0, edits = 0, page = last.page })
	c.source = table.clone(c.source)
	c.source.index = index
	c.live = { prompt = "", started = NOW - 20, text = "I run nothing.", irc = { id = "m1", from = "9", label = "SHIP" } }
	c.draw()
	c.settle()
	check("your message stays over your answers", before and has(c.body, "Write the drift report.") and has(c.body, "Send it to the partner?") and has(c.body, "I run nothing."))
end

-- Steps, the list, esc ---------------------------------------------------------------------------

-- Keep the action the viewer saw, even as the host draws the next box.
do
	local function tap(c, button)
		local act, value = string.match(Fake.act(button), "^([^=]+)=(.+)$")
		local id = Fake.event_id(c.box, button, "main." .. c.path .. "." .. c.box.p.key)
		return function(client)
			V.act(act, value, nil, c.hands(), client, id)
			return c.draw()
		end
	end
	local function arrow(c, key, mid)
		local turn = turns(began(c.body)[1])[1]
		local hold = Fake.by_key(turn, if mid then "hr" else "hs")
		return tap(c, Fake.by_key(hold, key))
	end
	local c = card("LEDGER", ledger)
	c.draw()
	c.act("hist-to", "7:8")
	local st = c.ui.history.cards[7]
	local up = arrow(c, "up")
	up(11)
	check("the first Up takes the turn named on the pill", st.at == 7)
	up(11)
	check("two Ups from turn eight reach six", st.at == 6)
	up(11)
	check("three Ups from turn eight reach five", st.at == 5)
	for _ = 1, 4 do up(11) end
	local key = c.body.p.key
	check("Up stops at the first turn without replacing the box", st.at == 1 and up(11).p.key == key)

	c.act("hist-to", "7:25")
	local down = arrow(c, "down")
	down(11)
	check("Down goes to the next turn", st.at == 26)
	key = down(11).p.key
	check("two Downs reach the newest turn and stop there", st.from == 27 and down(11).p.key == key)

	c.act("hist-to", "7:8")
	up, down = arrow(c, "up"), arrow(c, "down")
	up(11)
	down(11)
	check("Down on the old pill reverses the Up without skipping a turn", st.at == 8)
	local mid = arrow(c, "up", true)
	mid(11)
	check("Up mid-turn goes to its own start", st.at == 8)
	mid(11)
	check("a second Up from mid-turn moves to the previous turn", st.at == 7)

	c.act("hist-to", "7:8")
	up = arrow(c, "up")
	up(11)
	c.scroll(1800, 6400)
	up(11)
	check("the step's placement report does not lose a tap", st.at == 6)
	c.scroll(1600, 6400)
	c.scroll(2000, 6400)
	key = c.body.p.key
	check("a drag ends the run and a late tap cannot move the reader", up(11).p.key == key and st.at == nil)
	c.act("hist-to", "7:8")
	up = arrow(c, "up")
	key = up(11).p.key
	c.scroll(0, 6400)
	check("a flick to the top can arrive before the step's own report", up(11).p.key == key and st.top == 0)

	c.act("hist-to", "7:8")
	up = arrow(c, "up")
	key = up(11).p.key
	check("another client cannot extend the run or rebuild the same box", up(12).p.key == key and st.at == 7)
	up(11)
	check("a late tap from another client leaves the first client's run intact", st.at == 6)
	c.act("hist-to", "7:7")
	up = arrow(c, "up")
	key = up(nil).p.key
	check("an unknown client cannot chain taps", up(nil).p.key == key and st.at == 6)
	up = arrow(c, "up")
	up(11)
	down = arrow(c, "down")
	key = down(11).p.key
	check("a tap on the new drawing retires the old pill", up(11).p.key == key and st.at == 6)

	key = c.act("hist-to", "7:8").p.key
	c.scroll(0, 6400)
	c.act("hist-list", "7:8")
	check("picking the same turn from the list after an early drag places it again",
		c.act("hist-to", "7:8").p.key ~= key and st.at == 8 and st.land == false and not st.list)
	c.act("hist-to", "7:4")
	c.act("hist-to", "7:4")
	check("legacy jumps still name an absolute turn", st.at == 4)
	local mark = tap(c, Fake.by_class(c.box, "ar-hist-jump")[3])
	key = mark(11).p.key
	check("two taps on one drawing of a mark go to three only once", mark(11).p.key == key and st.at == 3)
	c.scroll(0, 6400)
	check("a fresh tap on the same mark after an early drag places it again", press_mark(c, 3).p.key ~= key and st.at == 3)

	local a = card("ATLAS", atlas)
	a.draw()
	a.act("hist-to", "7:2")
	down = arrow(a, "down")
	down(11)
	down(11)
	key = a.body.p.key
	check("Down steps through the newest turn to what came since, then stops", a.ui.history.cards[7].at == 3.5 and down(11).p.key == key)
end

do
	local c = card("LEDGER", ledger)
	c.draw()
	c.settle()
	local old = "x." .. c.path .. "." .. c.body.p.key .. ".inner"
	local body = c.act("hist-step", nil, -1)
	local function placed(body)
		local op = c.scrolls[#c.scrolls]
		return op ~= nil and op[1] == "scroll" and op[2] == c.path .. "." .. body.p.key .. ".inner"
			and Fake.has_class(body, "is-landing")
	end
	check("up places only the new text box", placed(body))
	c.scroll(1800, 6400)
	check("the step releases its snap point before a drag back to the top", not Fake.has_class(c.body, "is-landing"))
	check("a step goes to the turn before with older turns already above it", body.p.key ~= "body" and has(began(body)[1], "Show me the rollback") and has(Fake.by_key(body, "join"), "25/"))
	check("quick replies stay available while you read an old turn", not Fake.has_class(Fake.by_key(parts(c), "quick"), "is-hist-off"))
	body = c.act("hist-to", "7:5")
	check("a jump draws nearby turns in both directions at once", string.find(numbers(body), "^1 2 3 4 5 6 7 8") ~= nil and string.match(numbers(began(body)[1]), "^5 ") ~= nil, numbers(body))
	c.settle()
	c.scroll(1800, 6400)
	local before, total = 0, 0
	for i, tick in Fake.by_class(c.box, "ar-hist-tick") do
		if i < 5 then before += tick.p.grow end
		total += tick.p.grow
	end
	check("a jump puts the fifth mark at the measured start of turn five", math.abs(before / total - 1800 / 6400) < 0.001)
	-- A report sent before the two rapid steps arrives after both of them.
	V.scrolled(c.ui, c.agent, { top = 0, content = { h = 6400 }, view = { h = HIGH } }, old)
	body = c.act("hist-step", nil, 1)
	check("down still goes to the turn after the jump despite a late report", string.match(numbers(began(body)[1]), "^6") ~= nil)
	check("down places only the new text box", placed(body))
	body = c.act("hist-list", "7:6")
	local rows = Fake.by_class(parts(c), "ar-hist-row")
	check("and while the list of turns is open", not Fake.has_class(Fake.by_key(parts(c), "quick"), "is-hist-off"))
	check("the list has your turns, with the one in view marked", #rows > 20 and (function()
		for _, row in rows do if Fake.has_class(row, "is-cur") then return Fake.act(row) == "hist-to=7:6" end end
		return false
	end)())
	check("and what agents sent, as thin lines", Fake.find(parts(c), function(n) return Fake.act(n) == "hist-to=7:11.5" or Fake.act(n) == "hist-to=7:12.5" end) ~= nil)
	check("esc closes the list first", V.escape(c.ui, 7) and #Fake.by_class((function() c.draw(); return parts(c) end)(), "ar-hist-row") == 0)
	check("then it goes back to your newest turn", V.escape(c.ui, 7))
	body = c.draw()
	check("where the text rests as at first", Fake.has_class(began(body)[1], "ar-hist-mine"))
	check("and then it is the card's", not V.escape(c.ui, 7))
	c.act("hist-to", "7:3")
	V.sent(c.ui, 7)
	check("a message you send brings you back too", Fake.has_class(began(c.draw())[1], "ar-hist-mine"))
end

do
	local c = card("LEDGER", ledger)
	c.draw()
	c.settle()
	local old = c.act("hist-step", nil, -1)
	table.clear(c.scrolls)
	local newest = c.act("hist-new", "7")
	check("Newest opens the long reply at the top without revealing through the lane",
		newest.p.key ~= old.p.key and newest.c[1].p.key == "from" and has(newest, "Check the export.")
		and c.box.c[1].p.stick == nil and #c.scrolls == 0)
	local joined = c.settle()
	check("older turns return above the same reply box", joined.p.key == newest.p.key and string.match(numbers(joined), "26$") ~= nil)
end

-- A turn that runs rests at its end.
do
	local function runs(newest: number)
		local c = card("LEDGER", { prompt = "Check the export.", started = NOW - 60, text = "I look." })
		c.agent.state, c.kind = "working", "ar-card-body ar-s-body"
		c.draw()
		c.scroll(0, newest)
		c.settle()
		local st = c.ui.history.cards[7]
		c.scroll(4000 + newest - HIGH, 4000 + newest)
		return c, st, #st.old + 1
	end
	local c, st, total = runs(HIGH)
	c.act("hist-step", nil, -1)
	check("a step up from a short one goes to the turn before", st.at == total - 1, tostring(st.at))
	c, st, total = runs(900)
	c.scroll(4500, 4900)
	check("scrolling up inside a running turn keeps its mark", Fake.by_class(c.box, "is-cur")[1].p.key == "t" .. total)
	c.scroll(3920, 4900)
	check("scrolling past that prompt lights the previous mark", Fake.by_class(c.box, "is-cur")[1].p.key == "t" .. (total - 1))
	c.scroll(4600, 4900)
	c.act("hist-step", nil, -1)
	check("from one that is higher than its box, first to its start", st.at == total and st.began, tostring(st.at))
	c.act("hist-step", nil, -1)
	check("then to the turn before", st.at == total - 1, tostring(st.at))
	c.act("hist-new", "7")
	check("Newest follows its end again", st.at == nil and c.box.c[1].p.stick == "end")
end

-- The lead's text and keys belong to the same tab when a worker
-- needs attention, including before the phone reports a step's position.
do
	local Crew = require("../lib/v_crew")
	local RC = require("../lib/rewind_card")
	local c = card("LEDGER", { prompt = "Check the export.", started = NOW - 60, text = "I look." })
	c.agent.state, c.kind = "working", "ar-card-body ar-s-body"
	c.ui.lane, c.ui.crew_active, c.ui.cursor = "working", 7, { working = 7 }
	local function crew(lane)
		return { agents = { { pane = 7, crew = 7, lane = lane, own_lane = "working" }, { pane = 8, crew = 7, lane = lane, hidden_in_crew = true } },
			crews = { { root = 7, members = { 7, 8 }, needs = if lane == "needs" then { 8 } else {}, lane = lane } }, facts = {} }
	end
	local before, after = crew("working"), crew("needs")
	c.draw()
	c.settle()
	c.act("hist-step", nil, -1)
	local kept = RC.keep_lane(c.ui, before, after)
	check("a step holds the crew before the first scroll report", kept ~= nil and kept.crews[1].lane == "working" and Crew.picked(c.ui, kept.crews[1]) == 7)
	c.scroll(1400, 3000)
	c.scroll(1190, 3000)
	check("a drag off the step keeps the crew", RC.keep_lane(c.ui, before, after) ~= nil)
	Crew.choose(c.ui, after, 7, 8)
	check("a tab pick releases the hold", C.open_pane(c.ui) == 8 and RC.keep_lane(c.ui, before, after) == nil)
	Crew.choose(c.ui, before, 7, 7)
	c.act("hist-new", "7")
	check("Newest lets the crew move", RC.keep_lane(c.ui, before, after) == nil)
end

-- The context line's press area lies in the text, under the pill; over a question
-- it is the card's until there is a pill.
do
	local function outside(c): boolean
		for _, node in c.kids do
			if node.p.key == "cold" then return true end
		end
		return false
	end
	local c = card("LEDGER", ledger)
	c.draw()
	check("the context line's press areas are in the text", #Fake.by_key(c.body, "cold").c == 2 and not outside(c))
	local bare = V.card({ now = NOW, ui = c.ui, history = c.source, detail = c.detail(), open_path = c.path }, c.agent, { U.div("ar-card-main", {}, "main"), U.div("ar-cold-anchor", { U.text("", "", "quota") }, "cold") })
	check("a card with no text yet keeps them itself", #bare == 2 and bare[2].p.key == "cold")
	c = card("LEDGER", ledger)
	c.kind, c.key, c.agent.state = "ar-card-scroll", "scroll", "waiting_input"
	c.draw()
	check("but not in a question's", Fake.by_key(c.body, "cold") == nil and outside(c))
	c.act("hist-to", "7:4")
	check("and nowhere while an old turn is at the upper edge", Fake.by_key(c.body, "cold") == nil and not outside(c))
end

-- The menus: the live turn's copies are for the card's own nodes alone.
do
	local c = card("ATLAS", atlas)
	c.draw()
	local body = c.settle()
	local own = V.own_parts(body.c)
	local words = Fake.text(U.div("", own))
	check("the card's own parts are its newest message and the reply to it", #own == 2 and own[1].p.key == "p-prompt" and has(own[1], "The search is checked.") and words ~= nil and has(own[2], "All three checks are done."))
	local menu = Fake.by_key(item_with(body, "Which languages do we ship?"), "b").p.actions.menu
	check("an old message copies itself, and offers its rewind", menu[1].id == "copy" and menu[1].label == "Copy message" and string.match(menu[2].id, "^hist%-rewind=7:2:1$") ~= nil)
	check("an old reply copies itself", Fake.by_class(body, "ar-hist-reply")[1].p.actions.menu[1].label == "Copy reply")
end

-- A long session: only what is near is drawn.
do
	local index = { schema = 2, session = "s1", last = "u300", turns = {}, pages = {} }
	local pages = {}
	for n = 1, 300 do
		local id = "p" .. n
		index.turns[n] = { n = n, id = "u" .. n, at = NOW - 90000 + n * 60, who = "you", head = "Turn " .. n, steps = 0, edits = 0, page = id }
		index.pages[n] = { id = id, first = n, last = n, bytes = 1000 }
		pages[id] = { { k = "prompt", n = n, id = "u" .. n, at = index.turns[n].at, who = "you", text = "Turn " .. n }, { k = "text", n = n, id = "t" .. n, text = "Reply " .. n, full = true } }
	end
	index.turns[300].at = NOW - 100
	local source = { session = "s1", index = index, pages = pages, wanted = {}, ran = true }
	local c = card("LONG", { prompt = "Turn 300", started = NOW - 100, text = "Reply 300" }, source)
	c.draw()
	check("a long session draws the turns near its end", #turns(c.settle()) == V.JOIN
		and Fake.has_class(c.body, "has-earlier") and not Fake.has_class(c.body, "is-partial"))

	local flick = card("LONG", c.live, source)
	flick.draw()
	local key = flick.settle().p.key
	local initial = numbers(flick.body)
	flick.scroll(5000, 9000, 350, 400)
	check("a stop 5000 px from the top leaves the page alone", numbers(flick.settle()) == initial)
	flick.scroll(2000, 9000, 350, 400)
	flick.scroll(2700, 9000, 350, 400)
	check("turning toward newer text before the join cancels it", numbers(flick.settle()) == initial)
	flick.scroll(5000, 9000, 350, 400)
	local pending = #timers
	flick.scroll(2700, 9000, 350, 400)
	flick.draw()
	check("another draw while the page is due leaves one request", #timers == pending + 1)
	pass(0)
	local extended = numbers(flick.body)
	check("at rest 2700 px from the top, the next tick adds one page above in the same box",
		#turns(flick.body) == 2 * V.JOIN and string.sub(extended, -#initial) == initial and flick.body.p.key == key and #flick.scrolls == 0)
	flick.scroll(3100, 9300, 350, 400)
	check("after a 300 px prepend, moving 100 px toward newer text adds nothing above", numbers(flick.settle()) == extended)

	local opening = card("LONG", c.live, source)
	opening.draw()
	pass(60)
	opening.scroll(20, 2000, 350, 400)
	opening.scroll(2700, 8000, 350, 400)
	pass(0)
	check("the first flick from the opening position already gets the longer lead", numbers(opening.body) == extended)
	opening.scroll(2900, 8300, 350, 400)
	pass(0)
	check("a 100 px move back after a 300 px prepend still brings older text", #turns(opening.body) == 3 * V.JOIN)

	-- The first three turns are here. A page of the next few is on
	-- its way from another host when the first mark is pressed.
	local far = table.clone(source)
	far.pages, far.wanted = table.clone(pages), {}
	far.pages.p4 = nil
	far.far = { used = {}, asked = { p4 = true }, bad = {} }
	local remote = card("LONG", c.live, far)
	remote.draw()
	remote.act("hist-to", "7:1")
	local waiting = press_mark(remote, 1)
	check("a tap at the start waits for the rest of the page without a row of placeholders",
		has(waiting, "Reply 3") and not has(waiting, "Reading this turn") and not has(waiting, "Reply 5"))
	remote.settle()
	far.pages.p4 = pages.p4
	remote.draw()
	check("the replies join under the first prompt when they arrive", has(remote.settle(), "Reply 5"))
	local target = 300 - V.JOIN
	local page = Fake.by_class(c.box, "ar-hist-tick")
	local selected = press_mark(c, 1)
	check("the first mark on a later page goes to its absolute turn, not turn one",
		string.match(numbers(began(selected)[1]), "^" .. target .. " ") ~= nil and has(began(selected)[1], "Turn " .. target))
	c.scroll(3900, 8800)
	c.settle()
	local same = Fake.by_class(c.box, "ar-hist-tick")
	check("a tap on the first mark keeps the page of targets while older turns load",
		#same == #page and same[1].p.key == page[1].p.key and same[#page].p.key == page[#page].p.key)
	c.scroll(200, 8800)
	check("scrolling to an earlier turn shows the marks above that page", Fake.by_class(c.box, "ar-hist-tick")[1].p.key ~= page[1].p.key)
	for _, top in { 200, 2000, 3800, 3900 } do
		c.act("hist-to", "7:300")
		-- The old page ends at the bottom of both boxes. Once we know its
		-- height, even a small flick past the boundary is distinguishable.
		if top >= 3800 then c.scroll(2000, 4900) end
		local placed = press_mark(c, 1)
		if top >= 3800 then
			local snap = Fake.by_key(placed, "from")
			local mine = Fake.by_key(placed, "mine")
			check("the newest reply keeps its own viewport below the jump to an older prompt",
				has(snap, "Turn " .. target) and not has(snap, "Reply 300") and has(mine, "Reply 300")
				and string.find(V.path(c.ui, 7, "body"), ".inner.mine", 1, true) ~= nil)
		end
		c.scroll(top, 8800)
		local first = Fake.by_class(c.box, "ar-hist-tick")[1]
		if top == 3900 then
			check("a tap that lands on the measured page edge keeps the targets", first.p.key == page[1].p.key)
		else
			check("a first flick past the page edge shows earlier marks at " .. top .. " without a separate landing report",
				first.p.key ~= page[1].p.key and c.ui.history.cards[7].at == nil)
		end
	end
	local answered = card("LONG", { prompt = "Turn 300", started = NOW - 100, text = "Yes.",
		answers = { { question = "Ready?", answer = "Yes" } }, answers_at = NOW - 50 }, source)
	answered.draw()
	answered.settle()
	press_mark(answered, #Fake.by_class(answered.box, "ar-hist-jump"))
	answered.path = "page.card7"
	answered.draw()
	answered.settle()
	answered.scroll(4600, 4900)
	local original_prompt = Fake.by_class(answered.box, "ar-hist-tick")[1]
	press_mark(answered, 1)
	-- The old viewport contained both the original prompt and answers.
	answered.scroll(3900, 8900)
	local selected_prompt = Fake.by_class(answered.box, "ar-hist-tick")[1]
	check("the original prompt moving above the answers does not look like a flick",
		selected_prompt.p.key == original_prompt.p.key and Fake.has_class(selected_prompt, "is-cur"))
	local running = card("LONG", { prompt = "Turn 300", started = NOW - 100, text = "Reply 300" }, source)
	running.agent.state, running.kind = "working", "ar-card-body ar-s-body"
	running.draw()
	running.settle()
	running.scroll(2000, 4900)
	local original = Fake.by_class(running.box, "ar-hist-tick")
	press_mark(running, 1)
	running.live.text = LONG
	running.draw()
	running.scroll(3900, 9400)
	local grown = Fake.by_class(running.box, "ar-hist-tick")
	check("reply growth before landing is not a swipe into the preceding page",
		grown[1].p.key == original[1].p.key and Fake.has_class(grown[1], "is-cur") and grown[1].p.grow == original[1].p.grow)
	c.act("hist-to", "7:150")
	local old = Fake.by_class(c.box, "ar-hist-jump")
	local act, value = string.match(Fake.act(old[#old]) :: string, "^([^=]+)=(.+)$")
	c.act("hist-to", "7:149")
	check("a late tap on a mark from a replaced page does not land beyond the text",
		has(began(c.act(act, value))[1], "Turn 149"))
	c.act("hist-to", "7:1")
	local body = c.settle()
	check("a jump to its first turn does not draw all that follows", #turns(body) <= V.JOIN + 3 and numbers(body) ~= "" and not has(body, "Turn 300"))
	local marks = Fake.by_class(c.box, "ar-hist-tick")
	check("the scrollbar covers this page, without a mark for the absent newest turn",
		#marks == #turns(body) and Fake.has_class(marks[1], "is-cur"))
	c.scroll(3000, 3400)
	check("the next ones come as you read on", #turns(c.settle()) > V.JOIN + 3)
	check("the first drag from the start releases that turn", c.ui.history.cards[7].at == nil)
	c.act("hist-list", "7:1")
	check("its list draws a part, with a way to the rest", #Fake.by_class(parts(c), "ar-hist-row") < 80 and button_with(parts(c), "hist-around=7:61") ~= nil)

	c.act("hist-to", "7:150")
	local middle = numbers(c.settle())
	c.scroll(9000, 9400)
	local onward = numbers(c.settle())
	check("reading forward adds only later turns", #onward > #middle and string.sub(onward, 1, #middle) == middle)
	c.scroll(200, 14500)
	local earlier = numbers(c.settle())
	check("reading back adds only earlier turns", #earlier > #onward and string.sub(earlier, -#onward) == onward)

	-- The first turn spans multiple pages. Loading it with the newest
	-- would put a phone's scroll offset beyond the range of smooth flicks.
	local heavy = table.clone(index)
	heavy.turns, heavy.pages, heavy.last = {}, {}, "u7"
	table.move(index.turns, 1, 7, 1, heavy.turns)
	heavy.turns[7] = table.clone(heavy.turns[7])
	heavy.turns[7].at = NOW - 100
	heavy.pages[1] = { id = "p1", first = 1, last = 1, bytes = 27000 }
	heavy.pages[2] = { id = "tail", first = 1, last = 1, bytes = 22000 }
	table.move(index.pages, 2, 7, 3, heavy.pages)
	local many = card("MANY", { prompt = "Turn 7", started = NOW - 100, text = LONG },
		{ session = "s1", index = heavy, pages = setmetatable({ tail = {} }, { __index = pages }), wanted = {}, ran = true })
	many.draw()
	local recent = many.settle()
	check("opening near the end leaves distant heavy text out", numbers(recent) == "2 3 4 5 6")
	many.scroll(400, 6500)
	check("scrolling back still brings in the whole large turn", has(many.settle(), "Reply 1"))
	many.scroll(31200, 37500)
	check("within a screen of the old page it stays in place", has(many.settle(), "Reply 1"))
	many.scroll(34500, 37500, 350, 400)
	local back = many.settle()
	check("reading on releases the distant page without another jump", numbers(back) == "2 3 4 5 6" and back.p.key == recent.p.key and #many.scrolls == 0)
	many.scroll(3500, 6500, 350, 400)
	check("a stop at the same line after trimming leaves the page out", numbers(many.settle()) == numbers(back))
	many.scroll(3600, 6500, 350, 400)
	check("reading on inside the longer lead still leaves the page out", numbers(many.settle()) == numbers(back))
	for _, top in { 3400, 2000, 1900, 1800, 1200 } do
		many.scroll(top, 6500, 350, 400)
		check("a drag back to " .. top .. " px cannot reload the tall page just trimmed", numbers(many.settle()) == numbers(back))
	end
	many.scroll(1100, 6500, 350, 400)
	check("scrolling back within three screens restores that page", has(many.settle(), "Reply 1"))
	press_mark(many, 6)
	check("jumping to a prompt leaves the heavy page out of the scroller", numbers(many.settle()) == "2 3 4 5 6")
	check("the heavy prompt keeps its mark and loads when tapped", has(began(press_mark(many, 1))[1], "Reply 1"))
	many.act("hist-to", "7:6")
	check("a step also leaves the distant page out", numbers(many.settle()) == "2 3 4 5 6")
	-- The Mac brings the large turn in, and the phone reads on past it. (It can have
	-- told only of the line down, from before the older turns came.)
	for _, phone in { { 7000, 8500 }, { 20, 1700 } } do
		local shared = card("MANY", { prompt = "Turn 7", started = NOW - 100, text = LONG },
			{ session = "s1", index = heavy, pages = setmetatable({ tail = {} }, { __index = pages }), wanted = {}, ran = true })
		shared.draw()
		shared.settle()
		local function told_by(client: number, top: number, height: number, width: number)
			local _, again = V.scrolled(shared.ui, shared.agent, { top = top, content = { h = height }, view = { h = HIGH, w = width } }, "x.card7." .. shared.body.p.key .. ".inner", client)
			if again then shared.draw() end
		end
		told_by(1, 5000, 6500, 500)
		told_by(5, phone[1], phone[2], 350)
		told_by(1, 400, 6500, 500)
		check("(the large turn came for both)", has(shared.settle(), "Reply 1"))
		clock += 61000
		told_by(5, 38500, 43500, 350)
		check("reading on at the phone releases it too, by the phone's own height", numbers(shared.settle()) == "2 3 4 5 6")
		check("and that drag counts as reading", shared.ui.history.cards[7].scrolled ~= nil and clock - shared.ui.history.cards[7].scrolled < 60000)
		-- (Without a height of its own the phone keeps what it can still show.)
		if phone[1] == 20 then check("(with the Mac's height for it)", shared.ui.history.cards[7].back.height == 6500) end
	end

	-- The previous page is large in bytes but short on screen. Code need
	-- not wrap, so loading it must not look like a swipe back through it.
	local wide = table.clone(heavy)
	wide.turns, wide.pages = table.clone(heavy.turns), table.clone(heavy.pages)
	wide.turns[1] = table.clone(heavy.turns[1])
	wide.turns[1].page = "code"
	wide.pages[1] = { id = "code", first = 1, last = 1, bytes = 21 * 1024 }
	local code = { pages.p1[1], { k = "text", n = 1, id = "wide", full = true, text = "```\n" .. string.rep("x", 20480) .. "\n```" } }
	local narrow = card("WIDE", { prompt = "Turn 7", started = NOW - 100, text = LONG },
		{ session = "s1", index = wide, pages = setmetatable({ code = code, tail = {} }, { __index = pages }), wanted = {}, ran = true })
	narrow.agent.state, narrow.kind = "working", "ar-card-body ar-s-body"
	narrow.draw()
	narrow.settle()
	press_mark(narrow, 1)
	narrow.scroll(195, 1800)
	local wide_marks = Fake.by_class(narrow.box, "ar-hist-tick")
	check("a long unwrapped line before the page cannot move the tapped mark",
		wide_marks[1].p.key == "t2" and Fake.has_class(wide_marks[1], "is-cur") and has(narrow.body, string.rep("x", 200)))

	-- The first page hits the byte limit, but its folded turns fit on screen.
	local short = table.clone(index)
	short.turns, short.pages, short.last = {}, {}, "u35"
	table.move(index.turns, 1, 35, 1, short.turns)
	table.move(index.pages, 1, 35, 1, short.pages)
	short.turns[35] = table.clone(index.turns[35])
	short.turns[35].at = NOW - 100
	short.pages[2] = { id = "p2", first = 2, last = 2, bytes = V.JOIN_BYTES }
	local live = card("SHORT", { prompt = "Turn 35", started = NOW - 100, text = "Reply 35" },
		{ session = "s1", index = short, pages = pages, wanted = {}, ran = true })
	live.draw()
	live.settle()
	live.act("hist-to", "7:1")
	press_mark(live, 1)
	local first = live.settle()
	check("folded history fills past the first byte limit without a drag", has(first, "Reply 5") and not has(first, "Reply 35")
		and Fake.has_class(first, "is-partial"))
	-- Only three marks were present when the first prompt was tapped.
	-- The next page arrived before the first scroll.
	live.scroll(2300, 3400)
	check("scrolling into the forward join exposes the new targets", #Fake.by_class(live.box, "ar-hist-tick") > 3)
	live.scroll(3100, 3400)
	check("the final page joins without pulling the reader to the newest turn", has(live.settle(), "Reply 35")
		and not Fake.has_class(live.body, "is-partial") and live.box.c[1].p.stick == nil)
	live.scroll(4100, 4400)
	check("reaching the actual end restores following", live.box.c[1].p.stick == "end")
end

-- A very long one: the index has the newest turns only.
do
	local c = card("LEDGER", ledger)
	local source = table.clone(c.source)
	source.index = table.clone(source.index)
	source.index.skip = 10
	c.source = source
	c.draw()
	local body = c.settle()
	local list = c.act("hist-list", "7:1")
	check("the turns that are not in the index are said, over the first one and in the list", has(turns(body)[1], "10 earlier turns not shown") and has(parts(c), "10 earlier turns not shown")
		and string.match(numbers(list), "^1 2 3") ~= nil)
	c.act("hist-list-close", "7")
	c.act("hist-to", "7:1")
	local rw = Fake.find(turns(c.body)[1], function(n) return n.p ~= nil and n.p.key == "rw" end)
	check("and each one keeps its own number", string.match(Fake.act(rw), "^hist%-rewind=7:(%d+):1$") == tostring(source.index.turns[tonumber(string.match(Fake.act(rw), ":(%d+):1$"))].n)
		and tonumber(string.match(Fake.act(rw), ":(%d+):1$")) > 10)
end

-- Folds ------------------------------------------------------------------------------------------

do
	local function source(page, revision, passed, failed)
		-- Turns.source shares its pages and reads between cards. Give the
		-- updated page its own objects, as a replacement on disk would.
		local src = table.clone(Turns.source("s1", "LEDGER", ledger, NOW))
		src.pages, src.units, src.index = table.clone(src.pages), table.clone(src.units), table.clone(src.index)
		src.index.pages, src.index.turns = table.clone(src.index.pages), table.clone(src.index.turns)
		local first = table.clone(src.index.pages[1])
		src.index.pages[1] = first
		local units = {}
		for i, unit in src.pages[first.id] do units[i] = table.clone(unit) end
		src.pages[page], src.pages[first.id], first.id = units, nil, page
		for n = first.first, first.last do
			local turn = table.clone(src.index.turns[n])
			turn.page = page
			src.index.turns[n] = turn
		end
		local work = History.turn(src, 2)[2]
		work.revision, work.failed = revision, if failed then 1 else 0
		work.calls, work.thoughts, work.kinds = 2, 0, { { "bash", 1 }, { "eval", 1 } }
		src.units[work.id] = { revision = revision, items = {
			{ k = "call", id = "b", name = "bash", target = "build", started = 1, ended = 2,
				bg = if passed then nil else "bg_b", job_end = if passed then 18 else nil },
			{ k = "call", id = "e", name = "eval", target = "measure", started = 2, ended = 3,
				bg = if failed then nil else "bg_e", job_end = if failed then 25 else nil, failed = failed },
		} }
		return src
	end
	local running = source("jobs-rewind", "start", false, false)
	running.units = source("jobs-later", "failed", true, true).units
	running.stamp = "idle"
	local race = card("LEDGER", ledger, running)
	race.draw()
	race.settle()
	race.act("hist-to", "7:2")
	race.act("hist-fold", "7:2.2w")
	check("a later failure cannot enter the running fold", has(race.settle(), "These steps did not read") and not has(race.body, "Failed"))
	check("the mismatch requests a fresh index", running.stamp == nil)
	running.index, running.stamp = table.clone(running.index), "idle"
	race.draw()
	check("a persistent mismatch does not request another refresh", has(race.settle(), "These steps did not read") and running.stamp == "idle")
	race.source = source("jobs-rewind", "start", false, false)
	race.draw()
	local restored = Fake.by_class(race.settle(), "ar-s-call")
	check("a rewind to the unchanged page brings the running calls back", #restored == 2 and has(restored[2], "background"))

	local c = card("LEDGER", ledger, source("jobs-start", "start", false, false))
	c.draw()
	c.settle()
	c.act("hist-to", "7:2")
	c.act("hist-fold", "7:2.2w")
	local calls = Fake.by_class(c.settle(), "ar-s-call")
	check("the open fold shows both jobs in the background", #calls == 2 and has(calls[1], "background") and has(calls[2], "background"))
	c.source = source("jobs-next", "start", false, false)
	check("another page with the same results keeps the steps visible", has(c.draw(), "background"))
	c.source = source("jobs-pass", "passed", true, false)
	c.draw()
	calls = Fake.by_class(c.settle(), "ar-s-call")
	check("a success replaces background with the duration in the open fold", #calls == 2 and has(calls[1], "17s") and has(calls[2], "background"))
	c.source = source("jobs-fail", "failed", true, true)
	c.draw()
	calls = Fake.by_class(c.settle(), "ar-s-call")
	check("a later failure reaches the call without reopening the fold",
		#calls == 2 and has(calls[2], "Failed") and has(calls[2], "23s") and not has(calls[2], "background") and not has(calls[1], "background"),
		if #calls == 2 then Fake.text(calls[2]) else "calls: " .. #calls)
end

do
	local c = card("LEDGER", ledger)
	c.draw()
	c.settle()
	local body = c.act("hist-to", "7:2")
	local fold = Fake.by_class(turns(began(body)[1])[1], "ar-s-fold")[1]
	check("a turn's work is one line", Fake.text(fold) ~= "" and string.match(Fake.act(fold), "^hist%-fold=7:2%.2w$") ~= nil, Fake.act(fold))
	local key = body.p.key
	body = c.act("hist-fold", "7:2.2w")
	check("it opens at once, and says that it reads", body.p.key == key and has(turns(began(body)[1])[1], "Reading the steps"))
	body = c.settle()
	check("then it shows its steps, in the same box", body.p.key == key and has(body, "check-drift.js") and not has(body, "Reading the steps"))
	body = c.act("hist-fold", "7:2.2w")
	check("and closes", not has(body, "check-drift.js"))
	body = c.act("hist-to", "7:3")
	body = c.act("hist-fold", "7:3.2w")
	check("work with a word between its runs opens to the word and the runs", has(turns(began(body)[1])[1], "I will move the rounding to the end") and button_with(body, "hist-fold=7:3.2r") ~= nil)
	-- While you type, a press in the text keeps the field.
	c.ui.editing = 7
	body = c.draw()
	check("while you type, a fold and the pill keep your field", Fake.has_class(Fake.by_class(turns(body)[1], "ar-s-fold")[1], "ar-keep-control")
		and Fake.has_class(Fake.find(body, function(n) return n.p ~= nil and n.p.key == "num" end), "ar-keep-control"))
	c.ui.editing = nil
end

-- A rewind ---------------------------------------------------------------------------------------

do
	local at = NOW - 60
	local function close(prompt, id)
		local index = { schema = 2, session = "s1", last = "b", turns = {
			{ n = 1, id = "a", at = at, who = "you", head = "First.", steps = 0, edits = 0, page = "both" },
			{ n = 2, id = "b", at = at + 1, who = "you", head = "Second.", steps = 0, edits = 0, page = "both" },
		}, pages = { { id = "both", first = 1, last = 2, bytes = 100 } } }
		local both = {
			{ k = "prompt", n = 1, id = "a", at = at, who = "you", text = "First." },
			{ k = "prompt", n = 2, id = "b", at = at + 1, who = "you", text = "Second." },
		}
		return card("LEDGER", { prompt = prompt, prompt_id = id, started = at, text = "Done." },
			{ session = "s1", index = index, pages = { both = both }, wanted = {}, ran = true })
	end
	for _, id in { "a", false } do
		local c = close("First.", id or nil)
		local shown = item_with(c.draw(), "First.")
		check("the next prompt in the index never supplies a rewind for this bubble", shown ~= nil and Fake.by_key(shown, "rw") == nil)
		c.act("hist-rewind", "7")
		check("the key cannot send the unseen prompt as target and newest entry", c.ui.sheet.to == nil and c.ui.sheet.cannot)
	end
	local c = close("Second.", "b")
	c.draw()
	c.act("hist-rewind", "7")
	check("an exact entry allows a rewind despite two close start times", c.ui.sheet.to == "b" and c.ui.sheet.last == "b")
	local branch = table.clone(c.source.index)
	branch.turns, branch.last = { branch.turns[1] }, "a"
	c.source.index = branch
	c.draw()
	check("a stale feed cannot keep a cut on a prompt that left the branch", c.ui.sheet == nil)
	c = close("First.", nil)
	table.remove(c.source.index.turns, 2)
	c.source.index.last = "a"
	c.source.pages.both[2] = nil
	c.live.started = at + 1
	c.draw()
	c.act("hist-rewind", "7")
	check("an older writer can still rewind an unambiguous prompt one second apart", c.ui.sheet.to == "a")
	c = close("First.", nil)
	local source = c.source
	c.source = nil
	c.draw()
	c.act("hist-rewind", "7")
	c.source = source
	c.live = { prompt = "Second.", started = at + 1, prompt_id = "b", text = "Done." }
	c.draw()
	check("a cut made before the first index never follows a new prompt into that index", c.ui.sheet == nil)
end

do
	local c = card("LEDGER", ledger)
	c.draw()
	c.settle()
	local body = c.act("hist-to", "7:11")
	c.settle()
	body = c.body
	-- The press on the button of an old message.
	local mine = item_with(body, "Ok, keep it.")
	local press = Fake.find(mine, function(n) return string.match(Fake.act(n) or "", "^hist%-rewind=") ~= nil end)
	check("each message has a rewind of its own", press ~= nil and string.match(Fake.act(press), "^hist%-rewind=7:%d+:1$") ~= nil)
	local n = tonumber(string.match(Fake.act(press), ":(%d+):1$")) :: number
	local key, drawn = body.p.key, #turns(body)
	c.act("hist-rewind", "7:" .. n .. ":1")
	check("it opens the rewind on the card", c.performs[#c.performs] == "rwp-open=7")
	body = c.body
	check("in the same box, with the same turns", body.p.key == key and #turns(body) == drawn)
	local at = item_with(body, "Ok, keep it.")
	check("the message is marked, what comes after it goes, what comes before stays", Fake.has_class(at, "is-pick")
		and Fake.has_class(item_with(body, "Do the statement download next."), "is-goes") and not Fake.has_class(item_with(body, "Why is there a flag"), "is-goes"))
	check("omp goes to before it, and its words come back", c.ui.sheet.to == "u" .. n and c.ui.sheet.mine == true)
	check("a second press on the button closes it", button_with(at, "rwp-cancel") ~= nil)
	local words = Fake.by_class(parts(c), "ar-hist-takes")[1]
	check("the words say what goes, and what a compaction in it gives back", words ~= nil and has(words, "Takes out the compaction, ") and has(words, "omp has the full context again") and has(words, "stay on disk"))
	check("they stand in the quick replies' row, the buttons in the field's box", (function()
		local quick, reply = Fake.by_key(parts(c), "quick"), Fake.by_key(parts(c), "reply")
		return Fake.by_key(quick, "takes") ~= nil and Fake.by_key(reply, "rwbar") ~= nil
	end)())
	-- An agent's message: omp goes to the entry before it, nothing comes back.
	body = c.act("hist-side", "7:11")
	local ship = item_with(body, "The release leaves on Thursday.")
	local cut = Fake.find(ship, function(x) return string.match(Fake.act(x) or "", "^hist%-cut=") ~= nil end)
	check("an agent's message has one too", cut ~= nil)
	body = c.act("hist-cut", string.match(Fake.act(cut), "=(.*)$"))
	check("a press on another message moves the mark", Fake.has_class(item_with(body, "The release leaves on Thursday."), "is-pick")
		and not Fake.has_class(item_with(body, "Ok, keep it."), "is-goes") and body.p.key == key)
	check("omp goes to the entry before an agent's message", string.sub(c.ui.sheet.to, 1, 1) == "t" and c.ui.sheet.mine == false)
	-- The compaction.
	c.act("rwp", nil)
	local band = item_with(c.body, "Compacted · 182K before")
	cut = Fake.find(band, function(x) return string.match(Fake.act(x) or "", "^hist%-cut=") ~= nil end)
	body = c.act("hist-cut", string.match(Fake.act(cut), "=(.*)$"))
	check("a compaction is an item as well", Fake.has_class(item_with(body, "Compacted · 182K before"), "is-pick"))
	-- The arrows go from message to message of yours.
	V.move(c.ui, 7, -1, c.hands())
	body = c.draw()
	check("an arrow brings the turn's own message to the top", body.p.key ~= key and #Fake.by_class(began(body)[1], "is-pick") == 1)
	c.ui.sheet = nil
	key = body.p.key
	body = c.draw()
	check("Cancel leaves the text where it stands", body.p.key == key and #Fake.by_class(body, "is-goes") == 0 and #Fake.by_class(body, "is-pick") == 0)
end
do
	local c = card("LEDGER", ledger)
	c.draw()
	c.settle()
	c.act("hist-rewind", "7")
	check("the newest message's button marks that one", Fake.has_class(item_with(c.body, "Check the export."), "is-pick") and c.body.p.key == "body")
	check("the cut that is drawn is one to go to", V.shown(c.ui, 7))
	local before = c.body.p.key
	local here = press_mark(c, #Fake.by_class(c.box, "ar-hist-jump"))
	check("pressing the selected prompt in a rewind brings it back into view without changing the cut",
		here.p.key ~= before and Fake.has_class(here, "is-landing") and Fake.has_class(item_with(here, "Check the export."), "is-pick"))
	V.move(c.ui, 7, -1, c.hands())
	check("one that moved since is not, until it is drawn", not V.shown(c.ui, 7))
	c.draw()
	check("then it is", V.shown(c.ui, 7))
	c.ui.sheet = nil
	check("Cancel after an arrow goes back to rest", Fake.has_class(began(c.draw())[1], "ar-hist-mine"))
	c.agent.state = "waiting_input"
	c.act("hist-to", "7:4")
	check("while omp asks, no message has a rewind", Fake.find(c.body, function(n) return n.p ~= nil and n.p.key == "rw" end) == nil)
end

-- The newest turn: what the session knows of it and the card itself does not show.
do
	local at = NOW - 500
	local index = { schema = 2, session = "s1", last = "u2", turns = {
		{ n = 1, id = "u1", at = NOW - 9000, who = "you", head = "First.", steps = 0, edits = 0, page = "a" },
		{ n = 2, id = "u2", at = at, who = "you", head = "Second.", steps = 3, edits = 0, page = "a", compactions = 2 },
	}, pages = { { id = "a", first = 1, last = 2, bytes = 100 } } }
	local units = {
		{ k = "prompt", n = 1, id = "u1", at = NOW - 9000, who = "you", text = "First." }, { k = "text", n = 1, id = "t1", text = "Done.", full = true },
		{ k = "prompt", n = 2, id = "u2", at = at, who = "you", text = "Second." }, { k = "work", n = 2, id = "w1", kinds = {} },
		{ k = "text", n = 2, id = "t2", text = "It runs.", full = true }, { k = "after", n = 2, id = "f1", to = "t2", kinds = { "async-result" }, at = NOW - 300 },
		{ k = "compaction", n = 2, id = "c1", to = "x1", tokens = 182000, method = "snapcompact", after = 23000, at = NOW - 200 }, { k = "text", n = 2, id = "t3", text = "It is done.", full = true },
		{ k = "compaction", n = 2, id = "c2", to = "t3", after = 900, at = NOW - 100 },
	}
	local function nodes(words: string): { any }
		return { U.md("It runs.", "reply1"), U.text("ar-card-after", words, "after"), U.md("It is done.", "text") }
	end
	local function keys(body): string
		local out = {}
		for _, node in Fake.by_key(body, "mine").c do table.insert(out, node.p.key) end
		return table.concat(out, " ")
	end
	local c = card("LEDGER", { prompt = "Second.", started = at, text = "It is done.", nodes = function() return nodes("After a background job result") end },
		{ session = "s1", index = index, pages = { a = units }, wanted = {}, ran = true })
	local body = c.draw()
	check("its compactions stand where they were, its lines keep their form", keys(body) == "p-prompt reply1 after c2.5 text c2.7" and has(Fake.by_key(body, "after"), "After a background job result"), keys(body))
	check("the newest turn shows each method and projection only where known",
		has(Fake.by_key(body, "c2.5"), "Snapcompact · 182K → ≈23K tokens") and has(Fake.by_key(body, "c2.7"), "Compacted · ≈900 after"))
	local function sized(method: string, before: number, after: number): any
		for _, unit in units do
			if unit.id == "c1" then unit.method, unit.tokens, unit.after = method, before, after end
		end
		return Fake.by_key(c.draw(), "c2.5")
	end
	check("a Snapcompact larger than its count before shows no count before", has(sized("snapcompact", 97692, 186854), "Snapcompact · ≈187K after"))
	check("a summary can grow a small context", has(sized("remote", 30000, 47000), "30K → ≈47K tokens"))
	body = (sized("snapcompact", 182000, 23000) and c.draw())
	check("each has its rewind", Fake.act(Fake.by_key(Fake.by_key(body, "after"), "rw")) == "hist-rewind=7:2:4" and Fake.act(Fake.by_key(Fake.by_key(body, "c2.5"), "rw")) == "hist-rewind=7:2:5")
	body = c.act("hist-rewind", "7:2:5")
	check("a cut there takes the reply after it, not the one before", c.ui.sheet.to == "x1" and c.ui.sheet.mine == false and Fake.has_class(Fake.by_key(body, "text"), "is-goes")
		and not Fake.has_class(Fake.by_key(body, "reply1"), "is-goes") and not Fake.has_class(Fake.by_key(body, "after"), "is-goes") and Fake.has_class(Fake.by_key(body, "c2.7"), "is-goes"))
	body = c.act("hist-cut", "7:2:7")
	check("the last one takes nothing that you read", Fake.has_class(Fake.by_key(body, "c2.7"), "is-pick") and #Fake.by_class(body, "is-goes") == 0)
	c.source.ran = false -- (A rewind that opens has the session read again.)
	check("they stay while the session is read again", Fake.has_class(Fake.by_key(c.draw(), "c2.7"), "is-pick"))
	c.ui.sheet = nil
	check("also after Cancel", keys(c.draw()) == "p-prompt reply1 after c2.5 text c2.7")
	c.source.ran = true
	c.act("hist-rewind", "7:2:5")
	c.source.index = table.clone(index)
	c.source.pages.a = nil
	c.draw()
	local changed = table.clone(units)
	changed[7] = table.clone(units[7])
	changed[7].id, changed[7].to = "replacement", "other"
	c.source.pages.a, c.source.wanted = changed, {}
	c.draw()
	check("a late page cannot move the cut onto another compaction", c.ui.sheet == nil)
	c.source.pages.a = units
	c.agent.state = "working"
	check("a turn that runs has none of it", keys(c.draw()) == "p-prompt reply1 after text")
	c.agent.state = "idle"
	c.source.ran = false
	check("nor has one that the script did not read since", keys(c.draw()) == "p-prompt reply1 after text")
	c.source.ran = true
	c.live.nodes = function() return nodes("After a rule check") end
	check("nor one whose replies the session tells otherwise", keys(c.draw()) == "p-prompt reply1 after text")

	-- Your answers came after omp went on: the card has the line under them.
	table.insert(units, 7, { k = "answers", n = 2, id = "q1", items = { { q = "Send it?", a = { "Yes" } } }, at = NOW - 250 })
	c.live = { prompt = "Second.", started = at, text = "It is done.", answers = { { question = "Send it?", answer = "Yes" } }, answers_at = NOW - 250, nodes = function()
		local list = nodes("After a background job result")
		list[1].p.class = "ar-pre-ans"
		return list
	end }
	body = c.draw()
	check("such a line keeps the rewind to its own place", Fake.act(Fake.by_key(Fake.by_key(body, "after"), "rw")) == "hist-rewind=7:2:4" and keys(body) == "reply1 p-prompt after c2.6 text c2.8", keys(body))
end

-- After it was made: omp is at another turn, and the card has that one a moment later.
do
	local function made(live, item: number)
		local c = card("LEDGER", live)
		c.draw()
		c.settle()
		c.act("hist-to", "7:24")
		c.settle()
		local index = c.source.index
		c.act("hist-rewind", "7:" .. #index.turns .. ":" .. item)
		c.ui.sheet.going = "r1"
		c.draw()
		V.went(c.ui, 7)
		c.ui.sheet = nil
		c.draw()
		return c, index
	end
	local c, index = made(ledger, 1)
	local n = #index.turns
	local key = c.body.p.key
	check("what a rewind took out stays dim, in the same box, until the card has the turn that is left",
		#Fake.by_class(c.body, "is-goes") > 0 and Fake.by_key(parts(c), "rwbar") == nil and #Fake.by_class(parts(c), "ar-hist-takes") == 0)
	c.act("hist-rewind", "7:" .. n .. ":1")
	check("no button in it acts, and no other rewind opens", c.ui.sheet == nil and c.body.p.key == key and V.late(c.ui, 7))
	-- The script read the session before the feed told of the other turn.
	local source = table.clone(c.source)
	source.index = table.clone(index)
	source.index.turns = table.move(index.turns, 1, n - 1, 1, {})
	c.source = source
	c.draw()
	check("nor does it change when the session is read first", c.body.p.key == key and #Fake.by_class(c.body, "is-goes") > 0)
	local left = index.turns[n - 1]
	c.live = { prompt = left.head, started = left.at, text = "All pass." }
	c.draw()
	check("then the text rests at that turn", not V.late(c.ui, 7) and c.body.p.key ~= key and #Fake.by_class(c.body, "is-goes") == 0 and has(began(c.body)[1], "All pass."))
	c.settle()
	check("under the ones before it", string.match(numbers(c.body), "(%d+)$") == tostring(#V.groups(index, n - 2)), numbers(c.body))

	-- omp worked, and it stops: its card goes to another lane.
	c, index = made(ledger, 1)
	c.path = "card7b"
	c.draw()
	check("in another place on the screen the turn that is gone is at rest, and dim", string.find(c.body.p.class, "is-held", 1, true) ~= nil and Fake.has_class(began(c.body)[1], "ar-hist-mine"))
	source = table.clone(c.source)
	source.index = table.clone(index)
	source.index.turns = table.move(index.turns, 1, n - 5, 1, {})
	c.source = source
	c.draw()
	c.live = { prompt = ledger.prompt, started = ledger.started, text = "Ok." } -- (A short reply rests another way.)
	c.draw()
	check("whatever the session says first", string.find(c.body.p.class, "is-held", 1, true) ~= nil and Fake.has_class(began(c.body)[1], "ar-hist-mine"))
	c.live = { prompt = index.turns[n - 1].head, started = index.turns[n - 1].at, text = "All pass." }
	c.draw()
	check("until the turn that is left comes", string.find(c.body.p.class, "is-held", 1, true) == nil and has(began(c.body)[1], "All pass."))

	-- The turn that is left is never told.
	c = made(ledger, 1)
	key = c.body.p.key
	for _ = 1, 4 do c.settle() end
	check("after some seconds it goes to rest without it", c.body.p.key ~= key and #Fake.by_class(c.body, "is-goes") == 0)

	-- To an item in the card's own turn: that one is the same turn after it.
	c, index = made(ledger, 2)
	key = c.body.p.key
	c.draw()
	check("one in the newest turn waits for the session", c.body.p.key == key)
	source = table.clone(c.source)
	source.index = table.clone(index)
	c.source = source
	c.draw()
	check("and then goes to rest", c.body.p.key ~= key)

	-- omp goes on in that turn, and asks.
	c = made(ledger, 2)
	c.agent.state = "waiting_input"
	c.draw()
	check("a question is not kept from you", c.ui.history.cards[7].held == nil)

	-- Two things change in one draw: a long turn goes, a short one is left.
	c, index = made({ prompt = "Check the export.", started = NOW - 600, text = LONG }, 1)
	key = c.body.p.key
	c.live = { prompt = index.turns[n - 1].head, started = index.turns[n - 1].at, text = "Ok." }
	c.draw()
	check("the box is never the one on the screen, which keeps its place", c.body.p.key ~= key and c.box.c[1].p.stick == "end")
end

-- What a rewind takes out.
do
	local index = { turns = {
		{ n = 1, id = "a", who = "you", steps = 3, edits = 1 },
		{ n = 2, id = "b", who = "agent", steps = 2, edits = 0, joined = 1 },
		{ n = 3, id = "c", who = "you", steps = 9, edits = 4, answers = 1, compactions = 1, unsure = true },
	}, pages = {} } :: any
	local function words(place, units, live) return (string.gsub(V.takes_words(V.takes_of(index, place, units, live)), "\u{a0}", " ")) end
	check("takes: from your message to the end", words(1) == "Takes out the compaction, 2 messages, 1 answer, 2 agent messages and 14 steps", words(1))
	check("takes: from an agent's message, yours before it stays", words(2) == "Takes out the compaction, 1 message, 1 answer, 2 agent messages and 11 steps", words(2))
	local units = { { k = "prompt" }, { k = "work" }, { k = "compaction", steps = 7, edits = 3 }, { k = "text", steps = 7 } }
	local part = V.takes_of(index, 3 + 2 / 2 ^ 20, units)
	check("takes: from an item in a turn, only what comes after it", part.steps == 2 and part.edits == 1 and part.compactions == 1 and part.messages == 0 and part.answers == 0)
	local live = V.takes_of(index, 3, nil, { n = 3, steps = 12, edits = 5, unsure = false })
	check("takes: a turn that runs counts its steps up to now", live.steps == 12 and live.edits == 5)
	local new = V.takes_of(index, 3, nil, { n = 4, steps = 2, edits = 0, unsure = false, other = true })
	check("takes: a turn that the index has not yet goes too", new.steps == 11 and new.others == 1 and new.messages == 1)
	local alone = V.takes_of(nil, 1, nil, { n = 1, steps = nil, edits = 0, unsure = false })
	check("takes: with no index, the newest message goes", alone.messages == 1 and alone.steps == 0 and alone.unsure)
	check("takes: an edit of unknown end is told", V.takes_of(index, 1).unsure and not V.takes_of({ turns = { index.turns[1] } } :: any, 1).unsure)
end

-- The mark of a rewind on its way.
do
	local c = card("LEDGER", ledger)
	c.draw()
	c.settle()
	c.act("hist-to", "7:5")
	local press = Fake.find(c.body, function(n) return string.match(Fake.act(n) or "", "^hist%-rewind=") ~= nil end)
	c.act("hist-rewind", string.match(Fake.act(press), "=(.*)$"))
	local to = c.ui.sheet.to
	c.ui.sheet.going = "r1"
	for _, act in { "hist-cut", "hist-rewind" } do c.act(act, "7:9:1") end
	c.act("hist-to", "7:9")
	check("the mark stays while its rewind is on its way", c.ui.sheet.to == to and #Fake.by_class(c.body, "is-pick") == 1 and V.shown(c.ui, 7))
end

-- What else can come under an open rewind.
do
	local function open(live)
		local c = card("LEDGER", live or ledger)
		c.draw()
		c.settle()
		c.act("hist-rewind", "7")
		return c
	end
	local c = open()
	c.key, c.kind, c.agent.state, c.agent.lane = "scroll", "ar-card-scroll", "waiting_input", "needs"
	local body = c.draw()
	check("a question: the text begins at the marked message", #turns(body) == 0 and #Fake.by_class(body, "is-pick") == 1 and c.ui.sheet.to ~= nil)
	c = open()
	c.agent.omp_session = "s2"
	c.source = Turns.source("s2", "ATLAS", atlas, NOW)
	c.live = atlas
	body = c.draw()
	check("another session of omp: the rewind closes, and the card rests", c.ui.sheet == nil and #Fake.by_class(body, "is-pick") == 0 and has(body, "The search is checked."))
	c = card("LEDGER", ledger)
	c.source = nil
	c.draw()
	c.act("hist-rewind", "7")
	c.live = { prompt = "", started = NOW - 10, text = "Noted.", irc = { id = "m9", from = "9", label = "W1" } }
	c.draw()
	check("a new turn before there is an index: the mark does not go to it", c.ui.sheet == nil)
end

-- A question rests alone; the work of its turn joins over it, one scroll up.
do
	local function asking(live, given)
		local c = card("LEDGER", live, given)
		c.key, c.kind, c.agent.state, c.agent.lane = "scroll", "ar-card-scroll", "waiting_input", "needs"
		return c
	end
	local function nodes(): { any }
		return { U.div("ar-s-foldw ar-pre-ans ar-ask-work", { U.text("", "Worked 3s twice", "t") }, "g1"), U.div("ar-s-msg ar-ask-work", { U.md("I found two ways.", "md") }, "i2"), U.div("ar-asks", { U.text("", "Which way?", "t") }, "ask") }
	end
	local function place(body, words: string): number
		return (string.find(Fake.text(body) or "", words, 1, true)) or 0
	end
	local c = asking({ prompt = "Compare the ways.", started = NOW - 60, nodes = nodes })
	local body = c.draw()
	check("a question opens with nothing over it", has(body, "Which way?") and not has(body, "I found two ways.") and not has(body, "Compare the ways."))
	body = c.settle()
	check("then your message and the work join over it, in the turn's order", place(body, "Compare the ways.") > 0
		and place(body, "Compare the ways.") < place(body, "Worked 3s twice") and place(body, "Worked 3s twice") < place(body, "I found two ways.")
		and place(body, "I found two ways.") < place(body, "Which way?") and #turns(body) > 1, Fake.text(body))
	local work = Fake.by_class(body, "is-work")[1]
	check("the question keeps its place in the text, for its fields' paths", Fake.by_key(work, "ask") == nil and body.c[#body.c].p.key == "ask")
	check("the work has the pill of its turn", work ~= nil and #Fake.by_class(work, "ar-hist-pill") == 1)
	c.scroll(8400, 9000)
	c.scroll(8300, 9000)
	local ticks = Fake.by_class(c.box, "ar-hist-tick")
	check("reading that work keeps the newest prompt's mark", #ticks > 1 and Fake.has_class(ticks[#ticks], "is-cur"))
	c.scroll(200, 9000)
	check("above it, an older prompt's mark lights", not Fake.has_class(Fake.by_class(c.box, "ar-hist-tick")[#Fake.by_class(c.box, "ar-hist-tick")], "is-cur"))
	body = press_mark(c, #ticks)
	check("the last mark targets the prompt above the work, not the question, and keeps the field path",
		body.c[4].p.key == "start" and has(body.c[5], "Compare the ways.") and body.c[#body.c].p.key == "ask")
	c = asking({ prompt = "Compare the ways.", started = NOW - 60, nodes = nodes }, { session = "s1", pages = {}, wanted = {}, ran = false })
	c.draw()
	body = c.settle()
	check("also before the conversation was read", place(body, "Compare the ways.") > 0 and place(body, "I found two ways.") > place(body, "Worked 3s twice"))
	c = asking({ prompt = "Compare the ways.", started = NOW - 60, answers = { { question = "Go on?", answer = "Yes" } }, answers_at = NOW - 30, nodes = nodes })
	c.draw()
	body = c.settle()
	check("an answer from earlier in the turn stands between its work", place(body, "Compare the ways.") > 0 and place(body, "Compare the ways.") < place(body, "Worked 3s twice")
		and place(body, "Worked 3s twice") < place(body, "Go on?") and place(body, "Go on?") < place(body, "I found two ways."), Fake.text(body))

	-- The next ask followed the answer immediately. There is no later work
	-- node to carry the answer over the new question.
	local Stream = require("../lib/v_stream")
	local function again()
		local expanded = c.ui.folds and c.ui.folds["7:f1"]
		local step = Stream.fold("stream-toggle=7:f1", "Read a file", 0, if expanded then { U.md(LONG, "result") } else nil, "g1")
		step.p.class ..= " ar-pre-ans ar-ask-work"
		return { step, U.div("ar-card-body", { U.md("Choose a route.", "text") }, "body"),
			U.div("ar-asks", { U.text("", "Which route?", "field") }, "ask") }
	end
	c = asking({ prompt = "Compare the routes.", started = NOW - 60, answers = { { question = "Keep going?", answer = "Yes" } }, answers_at = NOW - 30, nodes = again })
	body = c.draw()
	check("the second question rests with its own context, not the previous answer",
		has(body, "Choose a route.") and not has(body, "Keep going?") and Fake.path(body, "scroll.ask.field") ~= nil)
	body = c.settle()
	work = Fake.by_class(body, "is-work")[1]
	check("the first answer follows the final call above the new question", work ~= nil and place(work, "Read a file") > 0
		and place(work, "Keep going?") > place(work, "Read a file") and not has(work, "Choose a route.")
		and Fake.path(body, "scroll.ask.field") ~= nil, Fake.text(body))
	c.scroll(6500, 9000)
	Stream.toggle(c.ui, "7:f1")
	body = c.draw()
	check("the work opens without moving the question's field", has(body, LONG) and Fake.path(body, "scroll.ask.field") ~= nil)
	-- The fold added 2500px. We scrolled down 2000px, still 1020px above
	-- the question (the first line-down report measured 1980px below it).
	c.scroll(8500, 11500)
	check("Escape in the expanded work returns to the question instead of closing the card", V.escape(c.ui, 7)
		and not has(c.draw(), "Read a file") and has(c.body, "Which route?") and not V.escape(c.ui, 7))
end

-- Compactions of several turns, side by side.
do
	local c = card("ATLAS", atlas)
	local source = table.clone(c.source)
	source.index, source.pages = table.clone(source.index), table.clone(source.pages)
	source.index.turns = table.clone(source.index.turns)
	local seen = 0
	for n, turn in source.index.turns do
		if turn.who ~= "agent" then continue end
		source.index.turns[n] = table.clone(turn)
		source.index.turns[n].compactions = 1
		for id, page in source.pages do
			local units = {}
			for _, unit in page do
				table.insert(units, unit)
				if unit.n == n and unit.k == "prompt" then table.insert(units, { k = "compaction", n = n, id = "cc" .. n, at = turn.at, title = "Goal", tokens = 90000, to = "x" }) end
			end
			source.pages[id] = units
		end
		seen += 1
	end
	c.source = source
	-- (`draw` checks the keys: Tern refuses a view that has one twice.)
	c.draw()
	check("each compaction of the turns on a closed line stands", seen > 2 and #Fake.by_class(c.body, "ar-hist-line") >= 2)
	c.agent.state = "idle"
	c.live = { prompt = atlas.prompt, started = atlas.started }
	c.draw()
	check("and the note's key is its own", Fake.by_key(c.body, "came") ~= nil)
end

-- Where the card stands on the screen ------------------------------------------------------------

do
	local c = card("LEDGER", ledger)
	c.draw()
	c.settle()
	check("at rest your older turns stand over it", #turns(c.body) > 5)
	-- Its lane changes, or a crew takes it: Tern makes a new scroller, at its top.
	c.path = "lane2.card7"
	local body = c.draw()
	check("in another lane the text begins where it rests", #turns(body) == 0 and has(Fake.by_key(body, "mine"), "Check the export."))
	-- A turn that runs ends there: you followed it, so you are at rest.
	local r = card("LEDGER", { prompt = "Go on.", started = NOW - 60, text = LONG })
	r.agent.state, r.agent.lane, r.kind = "working", "working", "ar-card-body ar-s-body"
	r.draw()
	r.settle()
	r.agent.state, r.agent.lane, r.kind, r.path = "idle", "idle", "ar-card-body", "lane3.card7"
	r.draw()
	check("a turn that ends in another lane leaves you at rest", not V.escape(r.ui, 7) and has(Fake.by_key(r.body, "mine"), "Go on."))
	-- A crew takes the card: the place in the text stays.
	r.settle()
	r.act("hist-to", "7:6")
	r.settle()
	r.key, r.path = "body-7", "crew.card9"
	r.draw()
	check("a crew that forms keeps you at the turn you read", r.ui.history.cards[7].at == 6 and r.ui.history.cards[7].from == 6 and Fake.has_class(r.body, "is-landing"), numbers(r.body))
	c.settle()
	c.act("hist-to", "7:4")
	c.settle()
	-- A project page takes the card's place, and goes.
	local hands = c.hands()
	V.after(hands, nil, { p = {} })
	body = c.draw()
	check("after another page it begins at the turn you were at", c.ui.history.cards[7].at == 4 and Fake.has_class(body, "is-landing"), numbers(body))
	c.settle()
	V.after(hands, "lane2.card7", c.last_body)
	local drawn = numbers(body)
	check("a draw that leaves the screen as it was changes nothing", numbers(c.draw()) == drawn)
	-- The report of the card you left.
	local before = numbers(c.body)
	local ours = V.scrolled(c.ui, c.agent, { top = 900, content = { h = 4000 }, view = { h = HIGH } }, "x.lane2.card8." .. c.body.p.key .. ".inner")
	check("another card's report is not this one's", ours == false and numbers(c.draw()) == before)
end

-- The card you left ------------------------------------------------------------------------------

do
	local c = card("LEDGER", ledger)
	c.draw()
	c.settle()
	local function kept()
		local child = U.el("div", { key = "body", class = "x" }, {})
		return V.kept({ now = NOW, ui = c.ui, history = c.source }, c.agent, child), child
	end
	check("a card left at rest keeps no box: a new one opens there", (kept()) == false and V.kept_size(c.ui, c.agent, 10) == 0)
	c.act("hist-to", "7:4")
	c.settle()
	local on, child = kept()
	check("one left at an old turn keeps the same text", on == true and child.p.key == c.body.p.key and child.c == c.body.c and V.kept_size(c.ui, c.agent, 10) > 1000)
	-- Away and back, in two draws.
	local key, hands = c.body.p.key, c.hands()
	hands.agent = nil
	kept()
	V.after(hands)
	check("and you come back to it", c.draw().p.key == key and numbers(c.body) ~= "")
	V.after(hands)
	V.after(hands)
	c.draw()
	check("once its box is gone the card opens at the turn you were at", c.ui.history.cards[7].at == 4)
	local other = table.clone(c.agent)
	other.program = "claude"
	check("another program's card is not this view's", V.kept({ now = NOW, ui = c.ui }, other, child) == nil and V.kept_size(c.ui, other, 10) == 10)
end

-- A place whose box Tern lost ---------------------------------------------------------------------

do
	local PX = 16.5 -- one line of Tern's
	-- A card read in the middle of its text: `top` px into it.
	local function reading(live, top)
		local c = card("LEDGER", live or ledger)
		c.draw()
		c.settle()
		c.scroll(top or 1200, 4000)
		return c
	end
	-- Another card opens, and this one's box goes.
	local function leave(c)
		local hands = c.hands()
		hands.agent = nil
		for _ = 1, 3 do V.after(hands) end
		table.clear(c.scrolls)
		clock += 60000
	end
	-- What a frame scrolls, in lines: `c.hands` keeps a frame's first op only.
	local function counted(c)
		local hands = c.hands
		c.lines = {}
		c.hands = function()
			local h = hands()
			local frame = h.frame
			h.frame = function(ops)
				local n = 0
				for _, op in ops do n += if op[3] == "line-down" then 1 elseif op[3] == "line-up" then -1 else 0 end
				table.insert(c.lines, n)
				frame(ops)
			end
			return h
		end
		return c
	end
	local function goal(c) return c.ui.history.cards[7].goal end

	local c = counted(reading())
	local first = c.ui.history.cards[7].first
	leave(c)
	c.draw()
	check("a card whose box is gone draws the same turns and scrolls to your place in the first draw",
		c.ui.history.cards[7].first == first and #c.lines == 1 and c.lines[1] == 60, c.lines[1])
	c.scroll(60 * PX, 4000)
	check("one report does not tell a line from a drag: nothing corrects it", #c.lines == 1 and goal(c) == nil)
	c.scroll(1200, 4000)
	leave(c)
	c.lines = {}
	c.draw()
	c.scroll(73 * PX, 4000)
	check("the next time it goes there in one scroll", #c.lines == 1 and c.lines[1] == 73 and goal(c) == nil, c.lines[1])

	-- A load of the plugin: the new block has only what was saved.
	local saved = V.dump(c.ui, { { pane = 7 } })
	check("the places of agents that are gone are not saved", saved.spots["7"] ~= nil and V.dump(c.ui, {}) == nil)
	local again = counted(card("LEDGER", ledger))
	V.restore(again.ui, saved)
	again.draw()
	check("after a load the card is at your place", again.lines[1] == 73, again.lines[1])
	local bad = card("LEDGER", ledger)
	V.restore(bad.ui, { spots = { x = {}, ["7"] = { session = "s1" }, ["8"] = 4 } })
	check("a saved place that does not read is none", next(bad.ui.history.spots) == nil)

	local first_box = again.body.p.key
	clock += 701
	again.draw()
	again.draw()
	check("no report after a load: it asks again, in a new box", #again.lines == 2 and again.lines[2] == 73 and again.body.p.key ~= first_box, #again.lines)
	again.scroll(73 * PX, 4000)
	clock += 5000
	again.draw()
	check("until one comes", #again.lines == 2 and goal(again) == nil)
	timers = {}
	local lost = counted(card("LEDGER", ledger))
	V.restore(lost.ui, saved)
	lost.draw()
	for _ = 1, 8 do pass(750) end
	local boxes, tries = lost.body.p.key, #lost.lines
	check("it asks a few times in a new box", tries >= 4 and tries <= 6, tries)
	for _ = 1, 100 do pass(2000) end
	check("with one timer at a time", #timers <= 2, #timers)
	check("then, on a hidden tab, for as long as it takes, always from the top of a box",
		lost.body.p.key ~= boxes and #lost.lines >= tries + 30 and lost.lines[#lost.lines] == 73 and goal(lost) ~= nil and lost.ui.history.spots[7].top == saved.spots["7"].top, #lost.lines - tries)
	lost.path = "lane9.card7"
	lost.draw()
	tries = #lost.lines
	for _ = 1, 20 do pass(1000) end
	check("also when the card changes lanes there", goal(lost) ~= nil and #lost.lines > tries + 4)
	local away_hands = lost.hands()
	away_hands.agent = nil
	V.after(away_hands)
	tries = #lost.lines
	lost.draw()
	for _ = 1, 10 do pass(1000) end
	check("and when you come back to it", #lost.lines > tries)
	lost.scroll(73 * PX, 4000)
	tries = #lost.lines
	pass(2000)
	pass(2000)
	check("until it is there", goal(lost) == nil and #lost.lines == tries)
	timers = {}
	local left_alone = counted(card("LEDGER", ledger))
	V.restore(left_alone.ui, saved)
	left_alone.draw()
	for _ = 1, 12 do pass(750) end
	V.release_step(left_alone.ui, 7)
	tries = #left_alone.lines
	for _ = 1, 5 do pass(2000) end
	check("or you press a key there", goal(left_alone) == nil and #left_alone.lines == tries)
	timers = {}
	-- The same for the turn of a step, whose scroll is a snap.
	local source_of = card("LEDGER", ledger)
	source_of.draw()
	source_of.settle()
	source_of.act("hist-to", "7:10")
	local step = V.dump(source_of.ui, nil)
	timers = {}
	local function loaded_step()
		local one = card("LEDGER", ledger)
		V.restore(one.ui, step)
		one.draw()
		return one
	end
	local snap = loaded_step()
	local snap_box = snap.body.p.key
	pass(730)
	pass(1)
	check("a step's turn is asked for again too", snap.ui.history.cards[7].at == 10 and snap.body.p.key ~= snap_box and #snap.scrolls >= 2)
	snap.scroll(1100, 4000)
	snap_box = snap.body.p.key
	pass(730)
	pass(1)
	check("until it reports", snap.body.p.key == snap_box)
	local listed_step = loaded_step()
	listed_step.act("hist-list", "7:10")
	snap_box = listed_step.body.p.key
	pass(730)
	pass(1)
	pass(2001)
	check("or you open the list", listed_step.body.p.key == snap_box and goal(listed_step) == nil)
	local new_step = loaded_step()
	new_step.live = table.clone(new_step.live)
	new_step.live.text = "Another reply. " .. new_step.live.text
	new_step.draw()
	check("and a new reply opens at rest", goal(new_step) == nil and Fake.has_class(began(new_step.body)[1], "ar-hist-mine"))
	local pressed_step = loaded_step()
	snap_box = pressed_step.body.p.key
	V.release_step(pressed_step.ui, 7)
	pass(730)
	pass(1)
	check("or you press a key", pressed_step.body.p.key == snap_box)
	timers = {}

	-- Another lane while it is open.
	c.lines = {}
	c.path = "lane2.card7"
	c.draw()
	check("in another lane the card keeps your place", c.lines[1] == 73, c.lines[1])
	c.scroll(73 * PX, 4000)

	-- It waits for the session, and a scroll of yours ends the wait.
	leave(c)
	c.lines = {}
	local source = c.source
	c.source = nil
	c.draw()
	check("without the session it waits", #c.lines == 0 and goal(c) ~= nil)
	leave(c)
	c.draw()
	check("a card you leave meanwhile keeps its place", goal(c) ~= nil)
	c.source = source
	c.draw()
	check("then it goes there", c.lines[1] == 73, c.lines[1])
	c.scroll(73 * PX, 4000)
	leave(c)
	c.source = nil
	c.lines = {}
	c.draw()
	c.scroll(40, 700)
	c.source = source
	c.draw()
	check("a scroll of yours comes first", #c.lines == 0 and goal(c) == nil)

	-- What is new opens at rest.
	local function reopened(live, change)
		local one = counted(reading(live))
		leave(one)
		change(one)
		one.draw()
		return one
	end
	local function at_rest(one) return goal(one) == nil and #one.lines == 0 and Fake.has_class(began(one.body)[1], "ar-hist-mine") end
	check("a new reply opens at rest", at_rest(reopened(nil, function(one)
		one.live = table.clone(one.live)
		one.live.text = "Another reply. " .. one.live.text
	end)))
	check("a new message of yours opens at rest", at_rest(reopened(nil, function(one)
		local live = { prompt = "And now the docs.", started = NOW - 20, text = "The docs are done." }
		one.live, one.source = live, Turns.source("s1", "LEDGER", live, NOW)
	end)))
	check("another session opens at rest", at_rest(reopened(nil, function(one)
		one.agent.omp_session, one.source = "s2", Turns.source("s2", "LEDGER", one.live, NOW)
	end)))
	local function running(one, on)
		one.agent.state, one.agent.lane, one.kind = if on then "working" else "idle", if on then "working" else "idle", if on then "ar-card-body ar-s-body" else "ar-card-body"
	end
	local busy = counted(card("LEDGER", { prompt = "Go on.", started = NOW - 60, text = LONG }))
	running(busy, true)
	busy.draw()
	busy.settle()
	busy.scroll(1200, 4000)
	leave(busy)
	busy.lines = {}
	busy.draw()
	check("a turn that still runs keeps your place in it", busy.lines[1] == 60 or busy.lines[1] == 73, busy.lines[1])
	busy.scroll(busy.lines[1] * PX, 4000)
	leave(busy)
	local answered = table.clone(busy.live)
	answered.answers, answered.answers_at = { { question = "Which?", answer = "The first" } }, NOW - 5
	local replied = counted(card("LEDGER", busy.live))
	V.restore(replied.ui, V.dump(busy.ui, nil))
	running(replied, true)
	replied.live = answered
	replied.draw()
	check("after your answer elsewhere the card follows the turn again", goal(replied) == nil and #replied.lines == 0, #replied.lines)
	timers = {}
	local function resumes(change)
		local one = counted(card("LEDGER", answered))
		running(one, true)
		one.draw()
		one.settle()
		one.ui.history.cards[7].rest = 3500
		one.scroll(1200, 4000)
		local next_one = counted(card("LEDGER", table.clone(answered)))
		V.restore(next_one.ui, V.dump(one.ui, nil))
		running(next_one, true)
		change(next_one)
		next_one.draw()
		timers = {}
		return #next_one.lines == 1
	end
	check("an unchanged running turn keeps its place", resumes(function() end))
	check("not after another answer a moment later", not resumes(function(one)
		one.live.answers, one.live.answers_at = { { question = "Which?", answer = "The second" } }, NOW - 4.25
	end))
	check("nor once its first steps were dropped", not resumes(function(one)
		local detail = one.detail
		one.detail = function()
			local d = detail()
			d.stream.omitted = 20
			return d
		end
	end))
	local retried = counted(reading(busy.live))
	leave(retried)
	retried.lines = {}
	running(retried, true)
	retried.draw()
	check("an agent that works again under the same prompt is followed", goal(retried) == nil and #retried.lines == 0, #retried.lines)
	timers = {}
	busy.lines = {}
	running(busy, false)
	busy.draw()
	check("one that ended opens at its reply", at_rest(busy))
	check("the same last reply after another one opens at rest", at_rest(reopened(nil, function(one)
		local detail = one.detail
		one.detail = function()
			local d = detail()
			d.earlier = { { text = "Something came between." } }
			return d
		end
	end)))

	-- The index comes after the report: the place counts from the newest turn.
	local late = counted(card("LEDGER", ledger))
	local whole = late.source
	late.source = nil
	late.draw()
	late.scroll(330, 1500)
	late.source = whole
	late.draw()
	check("a report from before the index stays with the newest turn", late.ui.history.spots[7].first == "" and late.ui.history.spots[7].top == 330, late.ui.history.spots[7].first)

	check("a reply of the same length opens at rest", at_rest(reopened({ prompt = "Run it.", started = NOW - 60, text = LONG .. "\n\nThe test failed." }, function(one)
		one.live = table.clone(one.live)
		one.live.text = LONG .. "\n\nThe test passed."
	end)))
	-- A drag on the way: 20px over what the scroll was.
	local dragged = counted(reading(nil, 1000))
	leave(dragged)
	dragged.ui.history.line, dragged.lines = 20, {}
	dragged.draw()
	dragged.scroll(1020, 4000)
	check("a drag on the way there is not taken back", dragged.lines[1] == 50 and #dragged.lines == 1 and goal(dragged) == nil)

	leave(dragged)
	dragged.ui.history.spots[7].top, dragged.ui.history.line, dragged.lines = 1000, 20, {}
	dragged.draw()
	dragged.scroll(3700, 4000)
	check("nor one to the end", #dragged.lines == 1 and goal(dragged) == nil)
	leave(dragged)
	dragged.ui.history.spots[7].top, dragged.ui.history.spots[7].wide, dragged.ui.history.line, dragged.lines = 1000, 250, 20, {}
	dragged.draw()
	dragged.scroll(1000, 2000)
	check("in a box of another width it goes on to the same share of the text", dragged.lines[2] == -25, dragged.lines[2])
	dragged.scroll(1400, 2000)
	check("nor one during the rest of the way", #dragged.lines == 2 and goal(dragged) == nil, #dragged.lines)

	-- The first return, with no line known.
	local fresh = counted(reading())
	leave(fresh)
	fresh.ui.history.line, fresh.ui.history.near = nil, nil
	fresh.draw()
	fresh.scroll(1080, 4000)
	check("nor one on the first return", #fresh.lines == 1 and goal(fresh) == nil and fresh.ui.history.spots[7].top == 1080)
	local known = counted(reading())
	leave(known)
	known.ui.history.line, known.ui.history.near = PX, PX
	known.draw()
	known.scroll(1300, 4000)
	check("a drag leaves the known line as it is", known.ui.history.line == PX and goal(known) == nil)

	-- Another font: the first return is short, the next one exact.
	local font = counted(reading(nil, 2400))
	font.ui.history.line, font.ui.history.near = 20, 20
	leave(font)
	font.lines = {}
	font.draw()
	font.scroll(120 * PX, 4000)
	font.scroll(2400, 4000)
	leave(font)
	font.lines = {}
	font.draw()
	font.scroll(font.lines[1] * PX, 4000)
	check("after another font the second return is exact", font.lines[1] == 145 and font.ui.history.line == PX, font.lines[1])
	-- After a drag, the known height still corrects.
	font.ui.history.near, font.ui.history.doubt = 18, true
	leave(font)
	font.lines = {}
	font.draw()
	font.scroll(font.lines[1] * PX, 4000)
	check("after a drag the known line height counts again", font.lines[2] ~= nil and font.lines[1] + font.lines[2] == 145 and font.ui.history.doubt == nil, font.lines[2])

	-- A reply that comes while the card still waits.
	local mid = counted(reading())
	mid.act("hist-fold", "7:5.2w")
	mid.scroll(1200, 4000)
	mid.ui.history.spots[7].pending = nil
	leave(mid)
	mid.lines, mid.now = {}, NOW + 4 * 86400
	mid.draw()
	check("it waits for the open steps", goal(mid) ~= nil and goal(mid).drawn == true and #mid.lines == 0)
	mid.live = table.clone(mid.live)
	mid.live.text = "Another reply. " .. mid.live.text
	mid.draw()
	check("a reply that comes meanwhile opens at rest", at_rest(mid))

	local after = counted(reading())
	leave(after)
	after.draw()
	local sent_to = after.body.p.key
	after.live = table.clone(after.live)
	after.live.text = "Another reply. " .. after.live.text
	after.lines = {}
	after.draw()
	check("so does one that comes after the scroll was sent", at_rest(after) and after.body.p.key ~= sent_to)

	-- Steps that came after the last report join once the card is at its place.
	local slow = counted(reading())
	slow.act("hist-fold", "7:6.2w")
	slow.now = NOW + 5 * 86400
	slow.draw()
	local reads = slow.ui.history.cards[7].reads
	local wait_id = next(reads)
	reads[wait_id].items = nil
	slow.scroll(1200, 4000)
	reads[wait_id].items = { { k = "call", id = "x", name = "read", target = "held.ts" } }
	slow.draw()
	leave(slow)
	slow.ui.history.line, slow.ui.history.near, slow.lines = PX, PX, {}
	slow.draw()
	check("the place counts in the text without them", slow.lines[1] == 73 and has(slow.body, "Reading the steps") and next(slow.ui.history.cards[7].reads) == nil, slow.lines[1])
	slow.scroll(73 * PX, 4000)
	check("then they are read", goal(slow) == nil and (next(slow.ui.history.cards[7].reads) ~= nil))
	check("and the place still counts without them", slow.ui.history.spots[7].pending ~= nil)
	timers = {}

	-- The parts of the text are as they were at the report.
	local parts_of = counted(card("LEDGER", ledger))
	parts_of.draw()
	parts_of.settle()
	local half
	for i, group in parts_of.ui.history.cards[7].old do
		if #group.after > 0 then half = i end
	end
	parts_of.act("hist-to", "7:" .. half .. ".5")
	parts_of.settle()
	parts_of.scroll(900, 4000)
	parts_of.scroll(1160, 4000)
	local as_drawn = parts_of.ui.history.cards[7].first
	leave(parts_of)
	parts_of.draw()
	local back = parts_of.ui.history.cards[7]
	check("a place after a step comes back in a text that begins where it did", back.from == half + 0.5 and back.first == as_drawn and goal(parts_of) ~= nil, back.from)
	local before = counted(card("LEDGER", { prompt = "Pick one.", started = NOW - 60, text = LONG, answers = { { question = "Which?", answer = "The first" } }, answers_at = NOW - 40 }))
	local session = before.source
	before.source = nil
	before.draw()
	before.scroll(330, 1500)
	leave(before)
	before.source = session
	before.draw()
	check("your message that was not over the answers waits", goal(before) ~= nil and Fake.by_key(before.body, "own-message") == nil)
	check("nor do the older turns count as joined", before.ui.history.cards[7].joined == nil)
	before.scroll(before.lines[#before.lines] * 20, 1500)
	before.settle()
	check("and joins once the card is there", Fake.by_key(before.body, "own-message") ~= nil)

	local bare = counted(card("LEDGER", before.live))
	bare.draw()
	bare.settle()
	bare.scroll(1200, 4000)
	check("it is part of the place where it was", bare.ui.history.spots[7].headed == true)
	bare.ui.history.spots[7].headed = nil
	leave(bare)
	bare.draw()
	check("and not where it was not read yet", goal(bare) ~= nil and Fake.by_key(bare.body, "own-message") == nil)

	local page = counted(card("LEDGER", before.live))
	page.draw()
	page.settle()
	local whole_page = V.JOIN
	V.JOIN = 3
	page.act("hist-to", "7:2")
	page.scroll(300, 4000)
	page.scroll(500, 4000)
	check("on a page without it, it is not part of the place", page.ui.history.cards[7].upto ~= nil and page.ui.history.spots[7].headed == nil)
	V.JOIN = whole_page

	-- A line on from where a step went.
	local on = card("LEDGER", ledger)
	on.draw()
	on.settle()
	on.act("hist-to", "7:10")
	on.scroll(1100, 4000)
	check("a step that landed is its turn", on.ui.history.spots[7].turn ~= nil)
	on.scroll(1116, 4000)
	check("a line further is that line", on.ui.history.spots[7].turn == nil and on.ui.history.spots[7].top == 1116)

	-- The newest reply to another agent.
	local irc = { prompt = "Go on.", started = NOW - 30, text = LONG, irc = { id = "m9", from = "W1", label = "W1" } }
	local function said(one, text)
		one.live = table.clone(one.live)
		one.live.text = text
	end
	local agents = counted(reading(irc))
	check("another agent opened the newest turn", agents.ui.history.cards[7].own ~= nil and agents.ui.history.spots[7].live ~= nil)
	leave(agents)
	agents.draw()
	check("the same reply to it keeps the place", goal(agents) ~= nil)
	check("a new one opens at rest", (function()
		local one = reopened(irc, function(one) said(one, "Another reply. " .. LONG) end)
		return goal(one) == nil and #one.lines == 0
	end)())

	local pair = LONG .. "\n\nAa"
	check("a reply with the same simple sum opens at rest", at_rest(reopened({ prompt = "Run it.", started = NOW - 60, text = pair }, function(one) said(one, LONG .. "\n\nBB") end)))
	local old_save = reopened(nil, function(one)
		local spot = one.ui.history.spots[7]
		spot.said = string.match(spot.said, "^%d+:%d+")
		spot.from, spot.live = nil, nil
	end)
	check("a place that 0.503.2 saved comes back", goal(old_save) ~= nil and #old_save.lines == 1)

	-- It changes lanes while you read it.
	local sender = counted(reading({ prompt = "Go on.", started = NOW - 60, text = LONG }))
	sender.act("hist-to", "7:10")
	sender.scroll(1100, 4000)
	sender.scroll(1300, 4000)
	sender.live = { prompt = "Go on again.", started = NOW - 10, text = LONG }
	sender.source, sender.path = Turns.source("s1", "LEDGER", sender.live, NOW), "lane2.card7"
	sender.lines = {}
	sender.draw()
	check("with a new message of yours the place goes", goal(sender) == nil and #sender.lines == 0)
	local woken = counted(reading())
	woken.live, woken.path, woken.lines = irc, "lane2.card7", {}
	woken.source = Turns.source("s1", "LEDGER", ledger, NOW)
	woken.source = table.clone(woken.source)
	woken.source.index = table.clone(woken.source.index)
	woken.draw()
	check("with another agent's the place in an older turn stays", woken.ui.history.cards[7].own ~= nil and goal(woken) ~= nil and #woken.lines == 1, #woken.lines)

	-- (The session has less of that reply than the card showed.)
	local shows = counted(reading({ prompt = ledger.prompt, started = ledger.started, text = (ledger.text or LONG) .. "\n\nOnly the card has this line." }))
	shows.live, shows.path, shows.source = irc, "lane2.card7", woken.source
	shows.draw()
	check("and the reply the card showed stays as it was", goal(shows) ~= nil and has(shows.body, "Only the card has this line."))
	local newest = counted(reading(nil, 0))
	newest.ui.history.cards[7].rest = 1200
	newest.scroll(3000, 4000)
	newest.live, newest.path, newest.lines, newest.source = irc, "lane2.card7", {}, woken.source
	newest.draw()
	check("one in your newest turn does not: its text is another one then", #newest.lines == 0 and goal(newest) == nil, #newest.lines)
	local fork = counted(reading())
	V.after(fork.hands(), nil, { p = {} }) -- (A page lies over it.)
	fork.agent.omp_session, fork.lines = "s2", {}
	fork.source = Turns.source("s2", "LEDGER", fork.live, NOW)
	fork.draw()
	check("a place does not go to another session with the same turns", goal(fork) == nil and #fork.lines == 0)

	-- What other agents sent has to be read first.
	local group = counted(card("ATLAS", atlas))
	group.draw()
	timers = {}
	do
		group.ui.history.cards[7].folded = 0
		group.draw()
		group.scroll(650, 4000)
		leave(group)
		group.lines = {}
		-- A page for each turn; those of the other agents' are still to come.
		local own_n = group.ui.history.cards[7].own.turn.n
		local all_pages, some, list = {}, {}, {}
		for n = 1, #group.source.index.turns do
			local id = "one" .. n
			all_pages[id] = {}
			table.insert(list, { id = id, first = n, last = n, bytes = 1 })
			for _, page in group.source.pages do
				for _, unit in page do
					if unit.n == n then table.insert(all_pages[id], unit) end
				end
			end
			if n <= own_n then some[id] = all_pages[id] end
		end
		group.source = table.clone(group.source)
		group.source.index = table.clone(group.source.index)
		group.source.index.pages = list
		group.source.pages, group.source.wanted, group.source.far = some, {}, { bad = {}, used = {} }
		group.draw()
		check("it waits for the messages of other agents", goal(group) ~= nil and #group.lines == 0, #group.lines)
		timers = {}
		group.source.pages = all_pages
		group.draw()
		check("and then goes there", #group.lines == 1, #group.lines)
		timers = {}
		local only = counted(card("ATLAS", atlas))
		V.restore(only.ui, { line = PX, spots = { ["7"] = (function()
			local spot = table.clone(group.ui.history.spots[7])
			spot.over, spot.alone, spot.half = true, true, true
			return spot
		end)() } })
		only.source = table.clone(group.source)
		only.source.pages, only.source.wanted = table.clone(all_pages), {}
		only.source.pages["one" .. own_n] = nil
		only.draw()
		check("a view of the agents alone does not wait for your turn", #only.lines == 1, #only.lines)
		timers = {}
	end

	-- What a save can hold.
	saved.spots["7"].read = nil -- (As 0.513.4 saved it: its time starts at the load.)
	local function restores(change)
		local ui = {}
		local raw = { line = PX, spots = { ["7"] = table.clone(saved.spots["7"]) } }
		change(raw.spots["7"], raw)
		V.restore(ui, raw)
		return next(ui.history.spots) ~= nil, ui.history
	end
	check("a whole place reads", (restores(function() end)))
	for name, value in { open = "x", pending = { 4 }, top = 0 / 0, wide = "w", from = 3, live = { at = "x" }, half = 1 } :: { [string]: any } do
		check("a place with a bad " .. name .. " does not", not restores(function(spot) spot[name] = value end))
	end
	check("a bad line is none", select(2, restores(function(_, raw) raw.line = 0 end)).line == nil)
	local deep = counted(card("LEDGER", ledger))
	V.restore(deep.ui, { line = 20, spots = { ["7"] = (function() local one = table.clone(saved.spots["7"]); one.top = 100000; return one end)() } })
	deep.draw()
	check("one frame has a limit", deep.lines[1] == 2000, deep.lines[1])
	deep.scroll(40000, 200000)
	check("and the next one goes on", deep.lines[2] == 2000, deep.lines[2])
	local vast = counted(card("LEDGER", ledger))
	V.restore(vast.ui, { line = 20, spots = { nan = saved.spots["7"], ["7"] = (function() local one = table.clone(saved.spots["7"]); one.top, one.content = 240000, 300000; return one end)() } })
	vast.draw()
	for n = 1, 6 do vast.scroll(40000 * n, 300000) end
	check("however far that is", goal(vast) == nil and #vast.lines == 6, #vast.lines)
	local many = {}
	for pane = 1, 60 do many[tostring(pane)] = saved.spots["7"] end
	local crowd = {}
	V.restore(crowd, { spots = many })
	V.dump(crowd, { { pane = 7 } })
	check("places of agents that went do not pile up", next(crowd.history.spots) == 7 and next(crowd.history.spots, 7) == nil)

	-- Your key and your press end the way to a place.
	local keyed = reading()
	leave(keyed)
	keyed.draw()
	check("on the way there it has a goal", goal(keyed) ~= nil)
	V.release_step(keyed.ui, 7)
	keyed = counted(keyed)
	keyed.scroll(60 * PX + PX, 4000)
	check("a key that scrolls ends it, and nothing scrolls back", goal(keyed) == nil and #keyed.lines == 0)
	local pressed = reading()
	leave(pressed)
	pressed.draw()
	pressed.act("hist-rewind", "7:3:1")
	check("so does a rewind", goal(pressed) == nil and pressed.ui.history.cards[7].cut ~= nil)

	-- A step to what other agents sent, before its first report.
	local other = card("LEDGER", ledger)
	other.draw()
	other.settle()
	local g
	for i, group in other.ui.history.cards[7].old do
		if #group.after > 0 then g = i end
	end
	other.act("hist-to", "7:" .. g .. ".5")
	leave(other)
	other.draw()
	check("a step to what others sent goes back there", other.ui.history.cards[7].from == g + 0.5, other.ui.history.cards[7].from)

	-- A place at the very top: nothing to scroll, and the older turns still come.
	local top = card("LEDGER", ledger)
	top.draw()
	top.settle()
	top.act("hist-to", "7:9")
	top.settle()
	local st = top.ui.history.cards[7]
	st.at, st.first, st.from = nil, 9, 9
	top.scroll(0, 4000)
	st.more = nil
	leave(top)
	top.draw()
	check("a place at the top of a page needs no scroll", goal(top) == nil and top.ui.history.cards[7].first == 9)
	top.settle()
	check("and the turns before it join", top.ui.history.cards[7].first < 9, top.ui.history.cards[7].first)
	leave(top)
	top.draw()
	check("it comes back there the next time too", top.ui.history.cards[7].first == 9 and top.ui.history.spots[7] ~= nil and top.ui.history.spots[7].top == 0)
	top.settle()
	top.act("hist-fold", "7:9.2w")
	check("with the folds as they are now", table.find(top.ui.history.spots[7].open or {}, "9.2w") ~= nil)
	top.act("hist-fold", "7:9.2w")
	check("also when you close one", table.find(top.ui.history.spots[7].open or {}, "9.2w") == nil and top.ui.history.spots[7].top == 0)
	top.scroll(700, 6000)
	check("until you scroll", top.ui.history.spots[7].top == 700)

	-- An open row of steps is read before the scroll.
	local steps = counted(reading())
	local first_id = "5.2w" -- one run of steps
	steps.act("hist-fold", "7:" .. first_id)
	leave(steps)
	steps.lines = {}
	local loaded = steps.ui.history.spots[7]
	check("what you opened is part of the place", loaded ~= nil and loaded.open ~= nil and table.find(loaded.open, first_id) ~= nil)
	steps.now = NOW + 3 * 86400 -- (Else it is drawn from what the draw before had.)
	steps.draw()
	local mine = steps.ui.history.cards[7]
	local read = select(2, next(mine.reads))
	check("the scroll waits for its steps", read ~= nil and read.items == nil and #steps.lines == 0)
	steps.settle()
	check("then it goes there", steps.lines[1] == 73 or steps.lines[1] == 60, steps.lines[1])
	leave(steps)
	steps.draw()
	V.release_step(steps.ui, 7)
	check("a key before it moved lets the older turns join", steps.ui.history.cards[7].joined == nil)

	-- A prompt mark over your answers: its place is the prompt, also once it landed.
	local asked = card("LEDGER", { prompt = "Pick one.", started = NOW - 60, text = LONG, answers = { { question = "Which?", answer = "The first" } }, answers_at = NOW - 40 })
	asked.draw()
	asked.settle()
	asked.act("hist-prompt", "7:" .. #asked.ui.history.cards[7].old + 1)
	asked.scroll(900, 4000)
	local prompt = asked.ui.history.spots[7]
	check("a jump to the newest prompt goes back to the prompt", asked.ui.history.cards[7].at_prompt == true and prompt ~= nil and prompt.part == "prompt", prompt and prompt.part)

	-- Pages from another host can take longer than the wait.
	local far = card("LEDGER", ledger)
	V.restore(far.ui, saved)
	local pages = far.source.pages
	far.source = table.clone(far.source)
	far.source.pages, far.source.wanted, far.source.far = {}, {}, { bad = {}, used = {} }
	far.draw()
	clock += 7000
	far.draw()
	timers = {}
	check("a place waits for pages of another host that are on their way", goal(far) ~= nil)
	far.source.pages = pages
	far.draw()
	check("and goes there when they come", goal(far) ~= nil and goal(far).sent == 73, goal(far) and goal(far).sent)
	timers = {}

	-- After a load, the crew's tab that you read stays until its place is back.
	local crew = { view = "agents", open = 3, crew_active = 7 }
	V.restore(crew, saved)
	check("after a load the reader's tab waits for its place", V.crew_reader(crew) == 7)

	-- The quick replies stay when the place is in the newest turn.
	local near = counted(reading(nil, 0))
	near.ui.history.cards[7].rest = 1200
	near.scroll(2850, 4000)
	local was = near.ui.history.cards[7]
	check("a little into the newest reply is not away", was.away == false and near.ui.history.spots[7] ~= nil, tostring(was.away))
	leave(near)
	near.ui.history.line = PX
	near.lines = {}
	near.draw()
	near.scroll(near.lines[1] * PX, 4000)
	check("nor when the card comes back to it", near.ui.history.cards[7].away == false)

	local sent = reading()
	V.sent(sent.ui, 7)
	leave(sent)
	sent.draw()
	check("after a send the card opens at rest", goal(sent) == nil)

	-- You write or answer in the agent's pane while its card stays open here.
	local function told(one, live)
		one.live, one.source = live, Turns.source("s1", "LEDGER", live, NOW)
		one.lines = {}
		one.draw()
	end
	local function newest(one) return goal(one) == nil and not one.ui.history.cards[7].began and not one.ui.history.cards[7].away and Fake.has_class(began(one.body)[1], "ar-hist-mine") and has(one.body, one.live.prompt) end
	local next_live = { prompt = "And now the docs.", started = NOW - 20, text = "The docs are done." }
	local up = counted(reading())
	up.act("hist-to", "7:10")
	up.scroll(1100, 4000)
	up.scroll(1300, 4000)
	told(up, next_live)
	check("a message from the pane takes an open card back from an older turn", newest(up))
	check("and leaves no place", up.ui.history.spots[7] == nil)
	-- (The card came back to a place, in a width where its place of rest is not known.)
	local function came_back()
		local from = reading(nil, 0)
		from.ui.history.cards[7].rest = 1200
		from.scroll(3000, 4000)
		local one = counted(card("LEDGER", ledger))
		V.restore(one.ui, V.dump(from.ui, nil))
		one.draw()
		one.scroll((one.lines[1] or 0) * PX, 4100, 420)
		return one
	end
	local back = came_back()
	check("(it is at its place)", back.ui.history.cards[7].began and back.ui.history.spots[7] ~= nil)
	told(back, next_live)
	check("also in a card that had gone back to a place", newest(back) and back.ui.history.spots[7] == nil)
	local rests = card("LEDGER", { prompt = "Go on.", started = NOW - 60, text = LONG })
	rests.source = nil
	running(rests, true)
	rests.draw()
	local rest_box = rests.body.p.key
	rests.live = { prompt = "Go on again.", started = NOW - 10, text = "Yes." }
	rests.draw()
	check("a card at rest keeps its box then", rests.body.p.key == rest_box)
	-- An edit in the pane takes your message out and puts another in: as many turns as before.
	local edited = counted(reading(nil, 0))
	edited.ui.history.cards[7].rest = 1200
	edited.scroll(3000, 4000)
	local old_box = edited.body.p.key
	told(edited, { prompt = "Check the import.", started = NOW - 20, text = LONG })
	check("so does an edit of your last message there", newest(edited) and edited.body.p.key ~= old_box and edited.ui.history.spots[7] == nil)
	-- Your message from the card waited; you scrolled up since, so you know of it.
	local queued = counted(reading())
	V.sent(queued.ui, 7)
	for n, text in { " And now the docs.\n", "Never taken.", "First this.", "Then that.", "One more.", "Continue.", "Continue.", string.rep("long ", 900) } do
		V.expect(queued.ui, queued.agent, "s" .. n, text)
	end
	queued.draw()
	queued.settle()
	queued.act("hist-to", "7:10")
	queued.scroll(1100, 4000)
	queued.scroll(1300, 4000)
	clock += 20 * 60000 -- (It waits for the end of a long turn.)
	told(queued, next_live)
	check("a message that you sent from the card leaves the older turn you read since", queued.ui.history.cards[7].away)
	told(queued, { prompt = "First this.\n\nThen that.", started = NOW - 12, text = "Done." })
	check("also two that omp joined", queued.ui.history.cards[7].away)
	told(queued, { prompt = "Continue.\n\nContinue.", started = NOW - 9, text = "Done." })
	check("also the same one twice", queued.ui.history.cards[7].away)
	V.expect(queued.ui, queued.agent, "s9", "Short.")
	told(queued, { prompt = string.sub("Short.\n\n" .. string.rep("long ", 900), 1, 1990) .. "…", started = NOW - 7, text = "Done." })
	check("also when the card has the start of a long one", queued.ui.history.cards[7].away)
	told(queued, { prompt = "One more.\n\nAnd this from the pane.", started = NOW - 1, text = "Done." })
	check("but only that one", newest(queued))
	-- What became of a send. (`between`: before the card opens at an older turn.)
	local function send_then(between, prompt)
		local one = counted(reading())
		V.expect(one.ui, one.agent, "a1", "And now the docs.")
		one = between(one) or one
		one.draw()
		one.settle()
		one.act("hist-to", "7:10")
		one.scroll(1100, 4000)
		one.scroll(1300, 4000)
		told(one, if prompt ~= nil then { prompt = prompt, started = NOW - 20, text = "Done." } else next_live)
		return one.ui.history.cards[7].away
	end
	check("a card closed and opened meanwhile still knows its send", send_then(function(one) leave(one); one.draw() end))
	check("so does one after a load", send_then(function(one)
		local two = counted(card("LEDGER", ledger))
		V.restore(two.ui, V.dump(one.ui, nil))
		return two
	end))
	check("a send that failed is none", not send_then(function(one) V.acked(one.ui, "a1", "failed") end))
	check("nor one to another session", not send_then(function(one)
		one.ui.history.sends[1].session = "s0"
	end))
	check("one that may have arrived is", send_then(function(one) V.acked(one.ui, "a1", "unconfirmed") end))
	check("for ten minutes", not send_then(function(one) V.acked(one.ui, "a1", "unconfirmed"); clock += 601000 end))
	check("those that arrived take no room from one that waits", send_then(function(one)
		for n = 1, 40 do
			V.expect(one.ui, one.agent, "b" .. n, "Other " .. n)
			V.acked(one.ui, "b" .. n, "sent")
			clock += 10000
		end
	end))
	check("one that only waits is", send_then(function(one) V.acked(one.ui, "a1", "queued") end))
	check("one that just arrived is", send_then(function(one) V.acked(one.ui, "a1", "sent") end))
	check("one that arrived long ago is none", not send_then(function(one) V.acked(one.ui, "a1", "sent"); clock += 90000 end))

	-- Another message there within two seconds: the feed has no id for it at first.
	local hasty = counted(reading({ prompt = "Go on.", prompt_id = "u1", started = NOW - 60, text = LONG }))
	hasty.act("hist-to", "7:10")
	hasty.scroll(1100, 4000)
	hasty.scroll(1300, 4000)
	told(hasty, { prompt = "Go on now.", started = NOW - 59, text = LONG })
	told(hasty, { prompt = "Go on now.", prompt_id = "u2", started = NOW - 59, text = LONG })
	check("so does one that got its id late", newest(hasty))

	-- An answer in the pane, with the card scrolled away from the question.
	local ask = counted(card("LEDGER", { prompt = "Compare the ways.", started = NOW - 60, text = "I found two ways." }))
	ask.key, ask.kind, ask.agent.state, ask.agent.lane = "scroll", "ar-card-scroll", "waiting_input", "needs"
	ask.draw()
	ask.settle()
	ask.act("hist-to", "7:10")
	ask.scroll(1100, 4000)
	ask.scroll(1300, 4000)
	running(ask, true)
	ask.key, ask.live = "body", table.clone(ask.live)
	ask.live.answers, ask.live.answers_at = { { question = "Which?", answer = "The first" } }, NOW - 5
	ask.draw()
	check("an answer in the pane takes the open card back to the turn", goal(ask) == nil and not ask.ui.history.cards[7].away and ask.box.c[1].p.stick == "end")
	ask.live = table.clone(ask.live)
	ask.live.text = LONG
	running(ask, false)
	ask.draw()
	local function starts(one) return goal(one) == nil and not one.ui.history.cards[7].began and not one.ui.history.cards[7].away and Fake.has_class(began(one.body)[1], "ar-hist-mine") and one.box.c[1].p.stick == nil end
	check("whose reply opens at its start", starts(ask))

	-- The question came and went between two draws.
	local function answers_come(what, at)
		local one = counted(card("LEDGER", { prompt = "Go on.", started = NOW - 60, text = LONG, answers = { { question = "Which?", answer = "The first" } }, answers_at = NOW - 30 }))
		running(one, true)
		one.draw()
		one.settle()
		one.scroll(1200, 4000)
		one.live = table.clone(one.live)
		one.live.answers, one.live.answers_at = { { question = "Which?", answer = what } }, at
		one.draw()
		return one.box.c[1].p.stick == "end" and not one.ui.history.cards[7].away
	end
	check("an answer whose question no draw had does so too", answers_come("The second", NOW - 5))
	check("also the same answer to the same question again", answers_come("The first", NOW - 5))
	check("the same answer with a finer time does not", not answers_come("The first", NOW - 29.6))
	-- The first answer in a turn that another agent opened makes that turn yours.
	local theirs = counted(reading())
	theirs.live, theirs.source = irc, woken.source
	running(theirs, true)
	theirs.draw()
	theirs.act("hist-to", "7:10")
	theirs.scroll(1100, 4000)
	theirs.scroll(1300, 4000)
	theirs.live = table.clone(irc)
	theirs.live.answers, theirs.live.answers_at = { { question = "Which?", answer = "The first" } }, NOW - 1
	theirs.draw()
	check("so does the first answer in another agent's turn", not theirs.ui.history.cards[7].away and not theirs.ui.history.cards[7].began)
	-- The card sees that turn only with the answer in it.
	local at_once = counted(reading())
	at_once.act("hist-to", "7:10")
	at_once.scroll(1100, 4000)
	at_once.scroll(1300, 4000)
	at_once.live, at_once.source = table.clone(irc), woken.source
	at_once.live.answers, at_once.live.answers_at = { { question = "Which?", answer = "The first" } }, NOW - 1
	running(at_once, true)
	at_once.draw()
	check("also when the card never had that turn without it", not at_once.ui.history.cards[7].away and not at_once.ui.history.cards[7].began)
	-- A rewind in the pane takes that turn out, and its undo brings it back.
	local with_answer = at_once.live
	at_once.live = ledger
	running(at_once, false)
	at_once.draw()
	at_once.settle()
	at_once.act("hist-to", "7:10")
	at_once.scroll(1100, 4000)
	at_once.scroll(1300, 4000)
	at_once.live = with_answer
	at_once.draw()
	check("but not an answer that an undone rewind brings back", at_once.ui.history.cards[7].away)
	-- The feed leaves the answers out for one draw.
	local left_out = counted(card("LEDGER", { prompt = "Go on.", started = NOW - 60, text = LONG, answers = { { question = "Which?", answer = "The first" } }, answers_at = NOW - 30 }))
	running(left_out, true)
	left_out.draw()
	left_out.settle()
	left_out.act("hist-to", "7:10")
	left_out.scroll(1100, 4000)
	left_out.scroll(1300, 4000)
	local whole_live = left_out.live
	left_out.live = { prompt = "Go on.", started = NOW - 60, text = LONG }
	left_out.draw()
	left_out.live = whole_live
	left_out.draw()
	check("nor does one that was out of the feed for a while", left_out.ui.history.cards[7].away)
	-- It comes while the card is on its way to your place in another lane.
	local under_way = counted(card("LEDGER", { prompt = "Go on.", started = NOW - 60, text = LONG }))
	running(under_way, true)
	under_way.draw()
	under_way.settle()
	under_way.act("hist-to", "7:10")
	under_way.scroll(1100, 4000)
	under_way.scroll(1300, 4000)
	under_way.path = "lane2.card7"
	under_way.draw()
	check("(it is on its way)", goal(under_way) ~= nil)
	under_way.live = table.clone(under_way.live)
	under_way.live.answers, under_way.live.answers_at = { { question = "Which?", answer = "The first" } }, NOW - 5
	under_way.draw()
	check("an answer ends the way to a place", goal(under_way) == nil and under_way.box.c[1].p.stick == "end")
	timers = {}

	-- You looked up in a running turn, then went back to its end.
	local follow = counted(card("LEDGER", { prompt = "Go on.", started = NOW - 60, text = LONG }))
	running(follow, true)
	follow.draw()
	follow.settle()
	follow.scroll(1200, 4000)
	follow.scroll(3700, 4000)
	running(follow, false)
	follow.draw()
	check("a turn you follow to its end again opens at its start", starts(follow))
	-- At the end of a short reply, after a look at an older turn, an agent writes.
	local ended = counted(card("LEDGER", { prompt = ledger.prompt, started = ledger.started, text = "Done." }))
	ended.draw()
	ended.settle()
	ended.act("hist-to", "7:10")
	ended.scroll(1100, 4000)
	ended.scroll(3700, 4000)
	local end_box = ended.body.p.key
	ended.live, ended.source = irc, woken.source
	ended.draw()
	check("(an agent wrote)", ended.ui.history.cards[7].own ~= nil)
	check("an agent's message then leaves the box", ended.body.p.key == end_box)
	local no_index = counted(card("LEDGER", { prompt = "Go on.", started = NOW - 60, text = LONG }))
	no_index.source = nil
	running(no_index, true)
	no_index.draw()
	press_mark(no_index, 1)
	no_index.scroll(1200, 4000)
	no_index.scroll(3700, 4000)
	end_box = no_index.body.p.key
	no_index.live = irc
	running(no_index, false)
	no_index.draw()
	check("also before the session was read", no_index.body.p.key == end_box, tostring(no_index.ui.history.cards[7].pin))

	-- A dialog that the transcript does not record: an approval, a pick of an extension.
	local asked_since = counted(card("LEDGER", { prompt = "Go on.", started = NOW - 60, text = LONG }))
	running(asked_since, true)
	asked_since.draw()
	asked_since.settle()
	asked_since.scroll(1200, 4000)
	leave(asked_since)
	V.asked(asked_since.ui, { { pane = 7, state = "waiting_input" }, { pane = 8, state = "idle" } })
	asked_since.lines = {}
	asked_since.draw()
	check("a question since then ends the place, however it was answered", goal(asked_since) == nil and #asked_since.lines == 0)
	local covered = counted(card("LEDGER", { prompt = "Go on.", started = NOW - 60, text = LONG }))
	running(covered, true)
	covered.draw()
	covered.settle()
	covered.scroll(1200, 4000)
	V.after(covered.hands(), covered.path, { p = {} })
	V.asked(covered.ui, { { pane = 7, state = "waiting_input" } })
	V.after(covered.hands(), covered.path, covered.last_body)
	covered.lines = {}
	covered.draw()
	check("also under another page", goal(covered) == nil and #covered.lines == 0 and covered.box.c[1].p.stick == "end")
	timers = {}

	-- A place stays for ten minutes after you left it.
	local TEN = 10 * 60000
	local function later(wait, change)
		local one = counted(reading())
		leave(one)
		clock += wait
		one.lines = {}
		if change then change(one) end
		one.draw()
		return one
	end
	check("nine minutes later the card is at your place", goal(later(TEN - 90000)) ~= nil)
	check("after ten it opens at your message", at_rest(later(TEN)))
	-- The same for a kept box, also when nothing drew since.
	local function box_kept(wait)
		local one = counted(reading())
		one.act("hist-to", "7:4")
		one.settle()
		local hands = one.hands()
		hands.agent = nil
		local function closed()
			return V.kept({ now = NOW, ui = one.ui, history = one.source }, one.agent, U.el("div", { key = "body", class = "x" }, {}))
		end
		closed()
		V.after(hands)
		local key = one.body.p.key
		clock += wait
		return one, key, closed
	end
	local _, _, soon_closed = box_kept(TEN - 1000)
	check("a box you left is kept as long", soon_closed() == true)
	local soon, soon_key = box_kept(TEN - 1000)
	check("and you come back to it", soon.draw().p.key == soon_key)
	local _, _, late_closed = box_kept(TEN)
	check("then it goes", late_closed() == false)
	local gone, gone_key = box_kept(TEN)
	gone.draw()
	check("one that nothing drew since is not used either", gone.body.p.key ~= gone_key and starts(gone))
	-- The time runs from when you left it, not from your last scroll.
	local slow_reader = counted(reading())
	clock += 2 * TEN
	leave(slow_reader)
	slow_reader.lines = {}
	slow_reader.draw()
	check("a long read does not lose its place", #slow_reader.lines == 1)
	-- Another page over the open card, and a load of the plugin.
	local paged = counted(reading())
	V.after(paged.hands(), nil, { p = {} })
	clock += TEN
	paged.lines = {}
	paged.draw()
	check("after ten minutes on another page the card opens at your message", newest(paged) and #paged.lines == 0)
	local function reloaded(wait, open)
		local one = reading()
		if not open then leave(one); clock -= 60000 end
		local raw = V.dump(one.ui, nil)
		clock += wait
		local two = counted(card("LEDGER", ledger))
		V.restore(two.ui, raw)
		return two
	end
	local quick = reloaded(1000)
	quick.draw()
	check("a load keeps a place from just now", #quick.lines == 1)
	local old = reloaded(TEN)
	check("and drops one from ten minutes ago", next(old.ui.history.spots) == nil)
	-- (Loads in a row do not make a place younger.)
	local first_load = reloaded(TEN - 2000)
	local raw = V.dump(first_load.ui, nil)
	clock += 3000
	local second = card("LEDGER", ledger)
	V.restore(second.ui, raw)
	check("however often it loads", next(second.ui.history.spots) == nil)
	-- The card that stays open is not one you left, however old its save is.
	local stays_open = reloaded(2 * TEN, true)
	stays_open.draw()
	check("a card that was open keeps its place through a load", #stays_open.lines == 1)
	timers = {}
end

-- A turn that ends while you are up in its text ----------------------------------------------------

do
	-- A turn that runs in the working lane, open since it was `early` px high.
	local function running(early: number)
		local c = card("LEDGER", { prompt = "Go on.", started = NOW - 60, text = "I look." })
		c.path, c.agent.state, c.agent.lane, c.kind = "working.a7", "working", "working", "ar-card-body ar-s-body"
		c.draw()
		for _ = 1, 4 do
			pass(300)
			local asked = c.scrolls[#c.scrolls]
			if asked ~= nil and asked[3] == "line-down" then
				table.clear(c.scrolls)
				c.scroll(20, math.max(early, HIGH + 1) + 20)
			end
		end
		return c, c.ui.history.cards[7]
	end
	-- `up` px over the end of a turn that is `newest` px high by now, under 6000 px of older ones.
	local function up(c, newest: number, px: number) c.scroll(6000 + newest - HIGH - px, 6000 + newest) end
	-- It ends, and the card goes to the needs-you lane: Tern makes a new box there.
	local function ends(c)
		c.path, c.agent.state, c.agent.lane, c.kind, c.agent.since = "needs.a7", "idle", "needs", "ar-card-body", NOW - 1
		c.live.text = LONG
		return c.draw()
	end
	local function rests(c)
		local st = c.ui.history.cards[7]
		return st.goal == nil and not st.began and not st.away and Fake.has_class(began(c.body)[1], "ar-hist-mine") and has(Fake.by_key(c.body, "mine"), "Go on.")
	end
	for _, px in { 0, 200, 2700 } do
		local c = running(3000)
		if px > 0 then up(c, 3000, px) end
		ends(c)
		check("a turn that ends opens at your newest message, from " .. px .. " px up in it", rests(c), numbers(c.body))
	end
	local c = running(100)
	local plain = c.detail
	c.detail = function()
		local detail = plain()
		detail.stream.items = { { k = "text", n = 1, id = "t1", text = string.rep("What I found so far. ", 1200), full = true } }
		return detail
	end
	c.draw()
	up(c, 6000, 2000)
	c.detail = plain
	ends(c)
	check("also when it grew after the card opened", rests(c), numbers(c.body))
	local older, st = running(3000)
	older.act("hist-to", "7:6")
	older.settle()
	ends(older)
	check("at an older turn that you went to you stay", st.at == 6 and st.from == 6)
	older = running(3000)
	up(older, 3000, 5000)
	ends(older)
	check("and at one that you scrolled to", older.ui.history.cards[7].goal ~= nil and older.ui.history.cards[7].goal.here == true)
	-- For as long as you read there.
	for _, wait in { 58000, 60000 } do
		local reads, idles = running(3000), running(3000)
		reads.act("hist-to", "7:6")
		reads.settle()
		up(idles, 3000, 5000)
		clock += wait - (if wait < 60000 then 1800 else 0)
		ends(reads)
		ends(idles)
		if wait < 60000 then
			check("less than a minute after your last scroll it stays there", not rests(reads) and not rests(idles))
		else
			check("a minute after it the turn's end takes you to your newest message", rests(reads) and rests(idles), numbers(reads.body) .. " | " .. numbers(idles.body))
			check("and the old place is gone", reads.ui.history.spots[7] == nil and idles.ui.history.spots[7] == nil)
		end
	end
	local crewed = running(3000)
	crewed.act("hist-to", "7:6")
	crewed.settle()
	clock += 60000
	crewed.path = "crew.card9"
	crewed.draw()
	check("a card that changes lanes while the turn still runs keeps you there", crewed.ui.history.cards[7].at == 6)
	-- A step up from there goes to the start of the turn you are in.
	local stepped, at = running(3000)
	up(stepped, 3000, 1000)
	stepped.act("hist-step", nil, -1)
	check("a step up in it goes to its start first", at.at == #at.old + 1, tostring(at.at))
	timers = {}
end

-- Two clients ----------------------------------------------------------------------------------------

do
	local MAC, PHONE = 1, 5
	local function tell(c, client: number, top: number, height: number, width: number?)
		local _, again = V.scrolled(c.ui, c.agent, { top = top, content = { h = height }, view = { h = HIGH, w = width or (if client == MAC then 500 else 350) } },
			"x." .. c.path .. "." .. c.body.p.key .. ".inner", client)
		if again then c.draw() end
	end
	-- A long reply at rest, its older turns over it: 1000 px on the Mac, 1600 on the
	-- phone, which tells of it after the Mac.
	local function both()
		local c = card("LEDGER", ledger)
		c.live = table.clone(ledger)
		c.live.text = LONG
		c.draw()
		pass(300)
		table.clear(c.scrolls)
		tell(c, MAC, 20, 1020)
		tell(c, PHONE, 6020, 7620)
		return c, c.ui.history.cards[7]
	end
	local c, st = both()
	check("a phone at rest beside the Mac has no place of its own", st.rest == 1000 and not st.away and not st.touched and c.ui.history.spots[7] == nil,
		tostring(st.rest) .. " " .. tostring(st.away))
	c.path = "lane2.card7"
	c.draw()
	check("so in another lane the card opens at your message", st.goal == nil and not st.began and Fake.has_class(began(c.body)[1], "ar-hist-mine"))
	c, st = both()
	tell(c, PHONE, 6420, 7620)
	check("a scroll of yours on the phone is a place", st.client == PHONE and st.away == false and c.ui.history.spots[7] ~= nil and c.ui.history.spots[7].top == 6420)
	tell(c, PHONE, 6021, 7620)
	check("back at your message on the phone it is none", c.ui.history.spots[7] == nil and st.rest == 1600, tostring(st.rest))
	tell(c, MAC, 5000, 6000)
	check("and the Mac still rests where it did", st.client == MAC and st.rest == 1000 and c.ui.history.spots[7] == nil, tostring(st.rest))
	tell(c, MAC, 4000, 6000)
	check("a scroll there counts from that", c.ui.history.spots[7] ~= nil and c.ui.history.spots[7].top == 4000)
	c.act("hist-to", "7:4")
	table.clear(c.scrolls)
	tell(c, MAC, 900, 5000)
	tell(c, PHONE, 1500, 8000)
	check("a step puts both at its turn", st.at == 4 and c.ui.history.spots[7].turn ~= nil)
	tell(c, PHONE, 1700, 8000)
	check("until you scroll on one of them", st.at == nil and st.client == PHONE)
	-- On the way to a place only the client that told of it first says where that is.
	local two = both()
	tell(two, MAC, 5400, 6000)
	two.path = "lane2.card7"
	local aimed = two.draw()
	st = two.ui.history.cards[7]
	check("a place in the text goes along to another lane", st.goal ~= nil)
	tell(two, MAC, 100, 6000)
	local lines = if st.goal ~= nil then st.goal.lines else nil
	tell(two, PHONE, 3000, 8000)
	check("and the other client does not change the way there", (if st.goal ~= nil then st.goal.lines else nil) == lines and st.client == MAC)

	-- A scroll of yours on a client that Simul moved nothing on counts at once.
	local NONE = { session = "s1", pages = {}, wanted = {}, ran = false }
	local alone = card("LEDGER", ledger, NONE)
	alone.live = table.clone(ledger)
	alone.live.text = LONG
	alone.draw()
	pass(300)
	tell(alone, MAC, 300, 1000)
	tell(alone, MAC, 0, 1000)
	check("(a card of one turn at rest)", alone.ui.history.spots[7] == nil)
	tell(alone, PHONE, 400, 1600)
	check("the first scroll on the phone is a place there", alone.ui.history.spots[7] ~= nil and alone.ui.history.spots[7].top == 400)
	local came = both()
	clock += 6000
	tell(came, 9, 5000, 6000, 500)
	check("also over older turns, some time after Simul's own", came.ui.history.spots[7] == nil and came.ui.history.cards[7].client == 9)
	tell(came, 9, 4600, 6000, 500)
	check("which rest there about where they do on the other one", came.ui.history.spots[7] ~= nil and came.ui.history.cards[7].rest == 1000, tostring(came.ui.history.cards[7].rest))
	-- One that comes just after a scroll of Simul's own did not see that one.
	local soon = both()
	V.greet(soon.ui, { MAC, PHONE }, function() end, true)
	clock += 700
	tell(soon, 9, 6420, 7620, 350)
	check("the first drag on a phone that just came is a place", soon.ui.history.spots[7] ~= nil and soon.ui.history.spots[7].top == 6420)
	-- A fold opens under the turn that a step went to.
	local folds = both()
	folds.act("hist-to", "7:3")
	tell(folds, MAC, 900, 5000)
	tell(folds, PHONE, 1500, 8000)
	folds.act("hist-fold", "7:3.2w")
	tell(folds, PHONE, 1501, 8500)
	check("what opens under a step's turn leaves you at it on the phone", folds.ui.history.cards[7].at == 3 and folds.ui.history.spots[7].turn ~= nil)
	tell(folds, MAC, 901, 5300)
	check("and on the Mac", folds.ui.history.cards[7].at == 3)
	-- The newest turn grows under both.
	local grows = both()
	tell(grows, PHONE, 6420, 8120)
	tell(grows, PHONE, 6020, 8120)
	check("what the newest turn grew by moves no place on the phone", grows.ui.history.spots[7] == nil and grows.ui.history.cards[7].rest == 2100, tostring(grows.ui.history.cards[7].rest))

	-- A client that shows the card later draws its text at the top.
	local function before(body) return Fake.by_class(body, "is-before")[1] end
	local fresh = both()
	local body = fresh.body
	local where = {}
	for i, node in body.c do where[node.p.key] = i end
	check("the older turns can give way there", before(body) == body.c[1] and where.step == 2 and where.from > where.step and #turns(before(body)) > 5
		and not Fake.has_class(body, "is-aiming"))
	local ops = {}
	local function greet(...)
		table.clear(ops)
		return V.greet(fresh.ui, { ... }, function(list) for _, op in list do table.insert(ops, op) end end)
	end
	check("a client that told of the text needs nothing", greet(MAC, PHONE) == false and #ops == 0)
	check("a new one gets one line down, past the gate", greet(MAC, PHONE, 9) == true and #ops == 1 and ops[1][1] == "scroll"
		and ops[1][2] == "card7." .. fresh.body.p.key .. ".inner.gate" and ops[1][3] == "line-down")
	tell(fresh, 9, 6020, 7620)
	check("until it told of it", greet(MAC, PHONE, 9) == false and fresh.ui.history.spots[7] == nil)
	fresh.act("hist-to", "7:4")
	check("a step's box has them give way from its first draw", before(fresh.body) ~= nil and Fake.by_key(fresh.body, "step") ~= nil and not Fake.has_class(fresh.body, "is-aiming"))
	check("and its own scroll is the line down", greet(11) == false)
	tell(fresh, MAC, 900, 5000)
	check("a client that comes after that gets one", greet(11) == true)
	check("on the way to a place in the text they stand on every client", Fake.has_class(aimed, "is-aiming") and before(aimed) ~= nil and Fake.by_key(aimed, "step") == nil)
	-- The one that made a step left before it told of it.
	local gone = both()
	gone.act("hist-to", "7:4")
	local lines = {}
	local function to_all(...) return V.greet(gone.ui, { ... }, function(list) for _, op in list do table.insert(lines, op[3]) end end, true) end
	check("a step's own scroll goes first", to_all(9) == false)
	clock += 2000
	check("then a new client gets its line, also when nobody told of the step", to_all(9) == true and lines[1] == "line-down")
	-- The very top of the text is a place too.
	local first = both()
	tell(first, MAC, 0, 6000)
	local kept_key = first.body.p.key
	local away = first.hands()
	away.agent = nil
	V.kept({ now = NOW, ui = first.ui, history = first.source }, first.agent, U.el("div", { key = "body", class = "x" }, {}))
	V.after(away)
	first.draw()
	check("a card that you left at the top of its text comes back there", first.body.p.key == kept_key and Fake.has_class(first.body, "is-aiming") and before(first.body) ~= nil)
	tell(first, MAC, 40, 6000)
	check("until you scroll", not Fake.has_class(first.body, "is-aiming") and Fake.by_key(first.body, "step") ~= nil)
	local other = both()
	tell(other, MAC, 0, 6000)
	tell(other, PHONE, 6420, 7620)
	away = other.hands()
	away.agent = nil
	V.kept({ now = NOW, ui = other.ui, history = other.source }, other.agent, U.el("div", { key = "body", class = "x" }, {}))
	V.after(away)
	other.draw()
	tell(other, PHONE, 6300, 7620)
	check("there, and not on the phone", Fake.has_class(other.body, "is-aiming"))
	tell(other, MAC, 40, 6000)
	check("(until you scroll there)", not Fake.has_class(other.body, "is-aiming"))
	-- Another window can come, scroll and close the card between two looks.
	local late = both()
	V.greet(late.ui, { MAC }, function() end, true)
	tell(late, 9, 6000, 7620)
	tell(late, 9, 0, 7620)
	away = late.hands()
	away.agent = nil
	V.kept({ now = NOW, ui = late.ui, history = late.source }, late.agent, U.el("div", { key = "body", class = "x" }, {}))
	V.after(away)
	late.draw()
	check("a client that came since the last look has its place too", Fake.has_class(late.body, "is-aiming"))
	local left = both()
	tell(left, PHONE, 0, 7620)
	V.greet(left.ui, { MAC }, function() end, true)
	tell(left, MAC, 4000, 6000)
	away = left.hands()
	away.agent = nil
	V.kept({ now = NOW, ui = left.ui, history = left.source }, left.agent, U.el("div", { key = "body", class = "x" }, {}))
	V.after(away)
	left.draw()
	check("a phone that left at the top holds nothing open", not Fake.has_class(left.body, "is-aiming") and left.ui.history.cards[7].topped == nil)
	local plain = card("LEDGER", ledger, NONE)
	plain.draw()
	plain.settle()
	check("a text with nothing over it has no part that gives way", before(plain.body) == nil and Fake.by_key(plain.body, "gate") == nil)
	timers = {}
end

-- A question's fields ------------------------------------------------------------------------------

do
	local c = card("LEDGER", ledger)
	c.key, c.kind, c.agent.state, c.agent.lane = "scroll", "ar-card-scroll", "waiting_input", "needs"
	c.draw()
	check("a question's box has the key that its fields' paths name", c.body.p.key == "scroll" and C.ask_box(c.ui, 7) == "scroll")
	c.settle()
	c.act("hist-step", nil, -1)
	check("a step draws it in another box, and the paths follow", c.body.p.key ~= "scroll" and C.ask_box(c.ui, 7) == c.body.p.key and C.ask_box(c.ui, 8) == "scroll")
	-- Its own field is in the text: a step takes that off the screen.
	c.ui.editing = 7
	c.act("hist-step", nil, -1)
	check("a step keeps the reply field", c.performs[#c.performs] ~= "leave-editor=")
	c.agent.dialog = { question = "Which one?", options = { "a", "b" }, live = { step = "custom", multi = false, picked = {} } }
	c.act("hist-step", nil, -1)
	check("and leaves a question's field", c.performs[#c.performs] == "leave-editor=")
end

-- Another host --------------------------------------------------------------------------------------

do
	-- Why a card shows something old stands at the newest turn. Tern keeps what is
	-- at the top of a text in view, and older turns would come in under it.
	local function told(c) Prompt.remote(c.agent, c.body); return Fake.by_key(c.body, "remote") end
	local c = card("LEDGER", ledger)
	c.agent.remote = { host = "server", state = "offline", history = true }
	c.draw()
	c.settle()
	check("the note of a host that is offline is in the newest turn, not over the old ones",
		told(c) ~= nil and c.body.c[1].p.key ~= "remote" and Fake.by_key(c.body, "mine").c[1].p.key == "remote" and has(c.body, "server is offline"))
	Prompt.remote(c.agent, c.body)
	check("once", Fake.duplicate_key(U.div("", { c.body })) == nil)
	c.act("hist-to", "7:1")
	check("a text of older turns alone has none", Fake.by_key(c.body, "mine") == nil and told(c) == nil)
	local ask = card("LEDGER", ledger)
	ask.agent.remote = c.agent.remote
	ask.key, ask.kind, ask.agent.state, ask.agent.lane = "scroll", "ar-card-scroll", "waiting_input", "needs"
	ask.draw()
	ask.settle()
	check("over a question it stands after the old turns", told(ask) ~= nil and ask.body.c[1].p.key ~= "remote")
	local since = card("ATLAS", atlas)
	since.agent.remote = c.agent.remote
	since.draw()
	check("it is there with messages of other agents after yours", told(since) ~= nil)
	since.act("hist-since", nil)
	check("and when you jump to those messages", told(since) ~= nil and Fake.by_key(Fake.by_key(since.body, "mine"), "remote") ~= nil)
	local plain = card("LEDGER", ledger)
	plain.agent.remote = { host = "server", state = "missing" }
	plain.draw()
	check("a card without a conversation has it at the top", told(plain) ~= nil and plain.body.c[1].p.key == "remote")
end

-- When it was -------------------------------------------------------------------------------------

do
	local function at(day, hour, min) return os.time({ year = 2026, month = 6, day = day, hour = hour, min = min, sec = 0 }) end
	local off = os.time(os.date("*t", NOW) :: any) - NOW
	local function when(day, hour, min) return V.when(at(day, hour, min) - off, NOW - off) end
	check("when: minutes, then the clock, yesterday, the day, the date", when(12, 11, 18) == "42m ago" and when(12, 6, 55) == "06:55"
		and when(11, 18, 20) == "Yesterday 18:20" and when(8, 9, 32) == "Mon 09:32" and when(3, 9, 32) == "3 Jun 09:32",
		table.concat({ when(12, 11, 18), when(12, 6, 55), when(11, 18, 20), when(8, 9, 32), when(3, 9, 32) }, ", "))
end

T.done()
