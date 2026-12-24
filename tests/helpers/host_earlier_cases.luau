--!nonstrict
-- Pane 7: a session asks a question, and the pane's next turn points back to
-- one: in the same session, in one that continues it, and in another session.
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}
function Cases.run()
	local now = 1793840200
	H.time = function() return now end
	local Primary = require("../../lib/primary")
	local Gateway = require("../../lib/gateway")
	local Reasons = require("../../lib/reasons")
	local current = "A"
	local function path(s) return "/fixture/time_" .. s .. ".jsonl" end
	local feed
	local function make(s, bound, turn, text, forked)
		return { schema = 1, writer = "tern-radar-feed", session_id = s, session_file = path(s),
			pid = 42, bound_at = bound, forked_from = if forked == false then nil else forked or {}, updated_at = now, heartbeat_s = 60, seq = 1, rev = 1,
			state = "idle", state_since = now - 1, compacting = false, retrying = false,
			run = { will_continue = false }, step = {}, tools = {}, subagents = {}, tools_full_omitted = false,
			turn = { started_at = now - 5, working = false, prompt = "Go.", items = {}, hands = {}, steers = {}, answers = {},
				replies = {}, last = { id = turn, at = now - 1, stop = "stop", text = text, final_tail = text, final_chars = #(text or "") } } }
	end
	H.values[Primary.KEY] = { w = "old-host", at = now, since = now, daemon = true, pid = 31 }
	H.values.settings = { classify_model = "@smol" }
	H.values.tern = "/opt/tern"
	H.tern.on = function() end
	H.tern.pane = { list = function() return { { pane = 7, title = "Review" } } end }
	H.tern.json.decode = function(text)
		if string.match(text, "^fixture feed %d+$") then return feed end
		return json.decode(text)
	end
	-- The model's answer is stubbed at the parser: an `asks` with one quoted request.
	local BACK = "I am still waiting on your yes or no."
	Reasons.classify_reason = function(_value, _replies)
		local text = feed.turn.last.text
		return { kind = "asks", source = "classifier", need = text, requests = { { quote = text } } }
	end
	Reasons.merged_pick = function() return nil end
	Gateway.ask = function(_b, _p, _v, done) done({ answer = {} }) end
	H.tern.process.run = function(argv, _o, cb)
		local out = ""
		if argv[2] == "inspect" then out = '{"panes":[{"pane":7,"omp_session_file":' .. json.quote(path(current)) .. '}]}'
		elseif argv[1] == "/bin/ps" then out = "42\n"
		elseif argv[3] ~= nil and string.find(argv[3], 'echo "PPID=$PPID"', 1, true) then out = "PPID=31\n31 tern daemon\n" end
		if cb then cb({ status = 0, stdout = out, stderr = "" }, H.cx) end
	end
	local function file(s) return "/test/.omp/run/simul/" .. s .. ".json" end
	local seq = 0
	local host
	-- Session `s` ends `turn` with `text`; the quote of the earlier request its reason keeps.
	local function turn(s, id, text, forked)
		seq += 1
		current = s
		feed = make(s, now, id, text, forked)
		H.files[file(s)] = "fixture feed " .. seq
		host = host or require("../../host")
		for _ = 1, 8 do now += 2 H.clock += 11000 host.tick() end
		local facts = host.links()[7].facts
		assert(facts.omp_session == s and facts.turn == id and facts.reason ~= nil and facts.reason.need == text, "setup: turn " .. id .. " is read")
		local earlier = facts.reason.earlier
		return if earlier ~= nil then earlier.requests[1].quote else nil
	end
	local function reads(what, got, want) assert(got == want, what .. ": " .. tostring(got)) end
	-- An empty conversation in session `s`: `/clear`, or a session just begun.
	local function empty(s)
		seq += 1
		current = s
		feed = make(s, now, nil, nil)
		feed.turn = { working = false, items = {}, hands = {}, steers = {}, answers = {} }
		H.files[file(s)] = "fixture feed " .. seq
		for _ = 1, 8 do now += 2 H.clock += 11000 host.tick() end
		assert(host.links()[7].facts.cleared == "", "setup: an empty conversation")
	end
	turn("A", "a1", "Which region?")
	reads("a reminder keeps the earlier request of its session", turn("A", "a2", BACK), "Which region?")
	-- omp 19.4: a rewind makes a new session, and its Undo resumes the old one.
	turn("B", "a1", "Which region?", { "A" })
	reads("the Undo of a rewind keeps it", turn("A", "a2", BACK), "Which region?")
	turn("A", "a3", "Which day?")
	reads("a session that continues the one before keeps it", turn("B", "b1", BACK, { "A" }), "Which day?")
	turn("B", "b2", "Which name?")
	reads("so does one whose older writer does not say what it continues", turn("C", "c1", BACK, false), "Which name?")
	print("ok   host: a reminder keeps the earlier request of its conversation")
	-- A fork ends with its original's turn; the original goes on.
	turn("A", "a4", "Which size?")
	turn("D", "a4", "Which size?", { "A" })
	turn("A", "a4", "Which size?")
	reads("a fork left again changes nothing", turn("A", "a5", BACK), "Which size?")
	turn("A", "a6", "Which fruit?")
	reads("another session does not take the former one's request", turn("E", "e1", BACK), nil)
	turn("E", "e2", "Which color?")
	empty("E")
	reads("nor does the conversation after /clear", turn("E", "e3", BACK), nil)
	-- `turn` asserts that the turn that comes back has its reason.
	turn("E", "e4", "Which shape?")
	empty("F")
	turn("E", "e4", "Which shape?")
	reads("a session left for an empty one and resumed keeps its request", turn("E", "e5", BACK), "Which shape?")
	print("ok   host: another conversation in the pane shows no request of the former one")
end

return Cases
