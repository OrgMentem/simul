--!nonstrict
-- The open card's conversation (lib/v_history.luau) through the real roster: the
-- script that reads the session runs for the open omp alone and no draw waits for
-- it, its pages are read outside a draw, a scroll report is no input of yours, and
-- the keys, a send and the rewind reach the card's text.
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local C = require("../../lib/contracts")
local Pick = require("../../lib/model_pick")
local Transcript = require("../../lib/transcript")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. tostring(detail) else ""))
	print("ok history: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local function agent_of(roster)
	for _, agent in roster.list.agents do
		if agent.pane == 101 then return agent end
	end
	return nil
end

local FOLDER = "/test/.omp/run/simul/history/s1"
function Cases.run(R)
	local now = os.time()
	-- What the script leaves: four turns of yours, the last one the card's own.
	local index = { schema = 2, session = "s1", last = "u4", turns = {}, pages = { { id = "p1", first = 1, last = 4, bytes = 100 } } }
	local page = {}
	for n = 1, 4 do
		index.turns[n] = { n = n, id = "u" .. n, at = now - 4000 + n * 900, who = "you", head = "Question " .. n, said = "Answer " .. n, steps = 0, edits = 0, page = "p1" }
		table.insert(page, { k = "prompt", n = n, id = "u" .. n, at = index.turns[n].at, who = "you", text = "Question " .. n })
		table.insert(page, { k = "text", n = n, id = "t" .. n, text = "Answer " .. n, full = true })
	end
	local docs, reads, drawing = { index = index, page = page }, 0, false
	local read, decode = H.tern.fs.read, H.tern.json.decode
	H.tern.fs.read = function(path, max)
		if string.sub(path, 1, #FOLDER) == FOLDER then
			reads += 1
			assert(not drawing, "a draw read " .. path)
		end
		return read(path, max)
	end
	H.tern.json.decode = function(text) return docs[text] or decode(text) end
	local runs, finish = {}, nil
	H.tern.process.run = function(argv, _, done)
		if string.find(argv[2] or "", "/omp/history.ts", 1, true) == nil then return done and done({ status = 0, stdout = "", stderr = "" }) end
		table.insert(runs, argv)
		finish = function()
			H.files[FOLDER .. "/index.json"], H.files[FOLDER .. "/p-p1.json"] = "index", "page"
			done({ status = 0, stdout = "", stderr = "" })
		end
	end
	Pick.omp_bin = function() return "/opt/omp" end
	Transcript.stream = function(pane)
		return if pane == 101 then { items = {}, omitted = 0, whole = true, prompt = "Question 4", started = index.turns[4].at } else nil
	end
	Transcript.final_text = function(pane) return if pane == 101 then string.rep("Answer 4 goes on. ", 90) else nil end
	Transcript.finished = function() return true end
	Transcript.earlier = function() return nil, nil end

	local list = copy(sample.list)
	list.at = now
	for _, agent in list.agents do
		if agent.pane == 101 then
			agent.program, agent.omp_session, agent.session_file, agent.turn_started = "omp", "s1", "/s/s1.jsonl", index.turns[4].at
			agent.state, agent.dialog, agent.reason = "idle", nil, nil
		end
	end
	local roster = R.init(H.cx, nil)
	R.sync(roster)
	R.adopt(roster, list, now)
	roster.started = true
	local ui = roster.ui
	ui.view, ui.lane, ui.open = "agents", "needs", nil
	local shown
	local function draw()
		drawing = true
		shown = H.block.view(roster, H.cx).main
		drawing = false
		return shown
	end
	H.cx.render = function() draw() end
	local function text(): string
		local card = Fake.by_key(shown, "a101")
		return if card ~= nil then Fake.text(card) else ""
	end
	local function has(words) return string.find(text(), words, 1, true) ~= nil end
	-- Tern draws once by itself after each event.
	local function fire(ev) H.block.event(roster, ev, H.cx); draw() end
	local function act(name, value, id) fire({ ev = "action", act = name, value = value, id = id or "main.app" }) end
	local function glides()
		return Fake.by_key(draw(), "lanes").p.transition == "layout"
	end
	local joined
	local function settle()
		for _ = 1, 6 do
			H.clock += 300
			local timers = H.timers
			H.timers = {}
			for _, timer in timers do
				if timer.ms <= 300 then timer.fn() else table.insert(H.timers, timer) end
			end
			-- Tern tells that the text moved by the line a join asked for.
			local box = ui.history ~= nil and ui.history.cards[101] or nil
			if box ~= nil and box.room ~= nil then
				fire({ ev = "scroll", id = C.path_card("needs", 101) .. "." .. box.box .. ".inner", value = { top = 20, content = { h = 2000 }, view = { h = 300 } } })
				joined = not glides()
			end
		end
	end

	draw()
	check("no card open, no run", #runs == 0)
	act("card", "101", C.path_card("needs", 101))
	check("an open omp's session is read by the script, with omp's own binary", #runs == 1 and runs[1][1] == "/opt/omp" and runs[1][3] == "/s/s1.jsonl" and runs[1][4] == FOLDER, #runs)
	check("the card does not wait for it", has("Question 4") and not has("Question 3"))
	finish()
	settle()
	check("your older turns are there once it ran, and no draw read a file", has("Question 1") and has("Answer 3") and reads >= 2)
	check("adding older messages holds the carousel, then lane moves can glide again", joined and glides())
	local input = roster.input_rev
	H.block.event(roster, { ev = "scroll", id = C.path_card("needs", 101) .. ".body.inner", value = { top = 400, content = { h = 2400 }, view = { h = 300 } } }, H.cx)
	check("a scroll report is no input of yours", roster.input_rev == input)

	local function box() return ui.history.cards[101] end
	local function key(name, mods)
		local k = { name = name }
		for m in mods or {} do k[m] = true end
		H.block.key(roster, k, H.cx)
		draw()
		H.clock += 1000
	end
	local mark = Fake.by_class(draw(), "ar-hist-jump")[2]
	local name, value = string.match(Fake.act(mark) :: string, "^([^=]+)=(.+)$")
	act(name, value)
	check("a press on the second mark brings the second prompt to the top of this card",
		ui.open == 101 and has("Question 2") and box().at == 2 and #Fake.by_class(draw(), "is-landing") == 1)
	act("hist-new", "101")
	settle()
	key("up", { alt = true, shift = true })
	check("⇧⌥↑ goes to your turn before", box().at == 3 and box().began)
	check("a step does not animate the surrounding cards", Fake.by_key(shown, "lanes").p.transition == nil)
	-- No scroll report between the step and the page keys, even on repeat
	-- when the bar is already lit and a key normally needs no render.
	for _, g in { 2, 3 } do
		act("hist-to", "101:" .. g)
		draw()
		check("the step has a snap point for turn " .. g, #Fake.by_class(shown, "is-landing") == 1)
		H.block.key(roster, { name = "up", alt = true }, H.cx)
		check("Page Up releases the snap point before repeat on turn " .. g, #Fake.by_class(shown, "is-landing") == 0)
		H.block.key(roster, { name = "up", alt = true }, H.cx)
	end
	key("escape")
	check("esc goes back to your newest turn, and the card stays open", not box().began and ui.open == 101)
	key("escape")
	check("then esc closes the card", ui.open == nil)

	act("card", "101", C.path_card("needs", 101))
	check("a card you open again has them at once, before the script ran", #runs == 2 and box().known)
	finish()
	settle()
	act("hist-to", "101:2")
	draw()
	check("a page over the card takes its keys: nothing acts behind it", (function()
		ui.sheet = { kind = "keys", sel = 1 }
		R.perform(roster, "hist-to", "101:1")
		ui.sheet = nil
		return box().at == 2
	end)())
	ui.editing = 101
	act("hist-to", "101:3")
	check("a step while you type keeps your field", ui.editing == 101 and box().at == 3)
	ui.editing = nil
	act("hist-rewind", "101:2:1")
	check("a message's button opens the rewind on it", ui.sheet ~= nil and ui.sheet.kind == "rewind" and ui.sheet.card == true and ui.sheet.to == "u2" and ui.sheet.mine == true)
	check("and the session is read again: what others sent in this turn counts too", #runs == 3 and ui.sheet.last == "u4")
	finish()
	key("up")
	check("the arrow keys move the mark to your message before", ui.sheet.to == "u1")
	key("escape")
	check("esc ends the rewind alone", ui.sheet == nil and ui.open == 101)
	local before = #runs
	for _, agent in roster.list.agents do
		if agent.pane == 101 then agent.turn_started = now end
	end
	require("../../lib/drawer").after(roster)
	check("the agent's next turn reads the session again", #runs == before + 1)
	finish()
	for _, agent in roster.list.agents do
		if agent.pane == 101 then agent.compaction = { id = "c1", at = now, goals = {}, user_since = 0, undo = "" } end
	end
	require("../../lib/drawer").after(roster)
	check("and so does a compaction after it", #runs == before + 2)
	finish()
	act("hist-to", "101:2")
	local Reply = require("../../lib/reply")
	local draft = Reply.draft(ui, agent_of(roster), now)
	require("../../lib/textedit").set(draft.buf, "Go on.")
	act("send", "101")
	check("a message that you send goes back to the newest one", box().at == nil and not box().began and roster.outbox[#roster.outbox].act == "send")
	local sends = ui.history.sends[101]
	check("the card knows that message as its own", sends ~= nil and #sends == 1 and sends[1].text == "Go on." and sends[1].id == roster.outbox[#roster.outbox].id)
end

return Cases
