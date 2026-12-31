--!nonstrict
-- Drive the host's feed, transcript, and classifier path without an omp process.
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}

local function assistant(id, text)
	return '{"type":"message","id":' .. json.quote(id) .. ',"message":{"role":"assistant","stopReason":"stop","content":' .. json.quote(text) .. '}}\n'
end

local function irc(id)
	return '{"type":"custom_message","customType":"irc:incoming","details":{"id":' .. json.quote(id) .. '}}\n'
end

function Cases.run()
	-- The harness binds os.time when each production module loads.
	local path, now = "/fixture/time_irc.jsonl", 1793840200
	H.time = function() return now end
	local Primary = require("../../lib/primary")
	local Gateway = require("../../lib/gateway")
	local Transcript = require("../../lib/transcript")
	local C = require("../../lib/contracts")
	local feed = {
		schema = 1, writer = "tern-radar-feed", session_id = "irc", session_file = path,
		pid = 42, bound_at = now - 10, updated_at = now, heartbeat_s = 60, seq = 1, rev = 1,
		state = "working", state_since = now - 5, compacting = false, retrying = false,
		run = { will_continue = false }, step = {}, tools = {}, subagents = {}, tools_full_omitted = true,
		turn = { started_at = now - 5, working = true, prompt = "Older task.", items = {}, hands = {}, steers = {}, answers = {} },
	}
	H.values[Primary.KEY] = { w = "old-host", at = now, since = now, daemon = true, pid = 31 }
	H.values.settings = { classify_model = "@smol" }
	H.values.tern = "/opt/tern"
	-- The feed file's bytes: each write of the feed changes them.
	local FEED = "/test/.omp/run/simul/irc.json"
	H.files[FEED] = "fixture feed 1"
	H.tern.on = function() end
	local second = false -- another pane on the same session
	H.tern.pane = { list = function()
		return if second then { { pane = 7, title = "Review" }, { pane = 9, title = "Review" } } else { { pane = 7, title = "Review" } }
	end }
	H.tern.json.decode = function(text)
		if string.match(text, "^fixture feed %d+$") then return feed end
		return json.decode(text)
	end
	local prompts = {}
	Gateway.ask = function(body, _path, _version, done)
		table.insert(prompts, body.messages[1].content)
		done({ error = "fixture does not call a model", kind = "skipped" })
	end
	local transcript = '{"type":"message","id":"user","message":{"role":"user","content":"Older task."}}\n'
		.. assistant("old", "Older reply outside this turn.") .. irc("earlier-interrupt") .. irc("wake")
	local read_offsets = {}
	H.tern.process.run = function(argv, _opts, callback)
		local out = ""
		if argv[2] == "inspect" then
			out = '{"panes":[{"pane":7,"omp_session_file":' .. json.quote(path) .. '}'
				.. (if second then ',{"pane":9,"omp_session_file":' .. json.quote(path) .. '}' else "") .. ']}'
		elseif argv[1] == "/bin/ps" then
			out = "42\n"
		elseif argv[1] == "/usr/bin/stat" and argv[#argv] == path then
			out = string.format("%d 1 %s\n", #transcript, path)
		elseif argv[1] == "/bin/sh" and argv[5] == path then
			local offset = tonumber(argv[6])
			table.insert(read_offsets, offset)
			out = string.format("@@ %d 1:2 %d %d 0\n", #transcript, #transcript, if offset < 0 then 1 else 0)
				.. string.sub(transcript, math.max(0, offset) + 1)
		elseif argv[3] ~= nil and string.find(argv[3], 'echo "PPID=$PPID"', 1, true) then
			out = "PPID=31\n31 tern daemon\n"
		end
		if callback then callback({ status = 0, stdout = out, stderr = "" }, H.cx) end
	end
	local host = require("../../host")
	assert(#read_offsets > 0 and #prompts == 0, "the reader passed the opener while the old feed still showed work")

	transcript ..= '{"type":"message","id":"call","message":{"role":"assistant","stopReason":"toolUse","content":'
		.. '[{"type":"text","text":"Choose the deployment region before I run the command."},{"type":"toolCall","id":"tool","name":"read"}]}}\n'
		.. '{"type":"message","message":{"role":"toolResult","toolCallId":"tool"}}\n'
		.. assistant("final", "The command finished.")
	local function finish(id, body, final_id, final_text, replies, steers)
		now += 1
		feed = table.clone(feed)
		feed.seq, feed.rev = feed.seq + 1, feed.rev + 1
		feed.updated_at = now
		feed.state, feed.tools_full_omitted = "idle", false
		feed.run = { started_at = now - 3, ended_at = now, will_continue = false }
		feed.turn = {
			started_at = now - 3, working = false, prompt = body,
			start_irc = { id = id, from = "412/Helper" }, items = {}, hands = {}, answers = {},
			last = { id = final_id, at = now - 1, stop = "stop", text = final_text, final_tail = final_text, final_chars = #final_text },
			replies = replies,
			steers = steers or {},
		}
		H.files[FEED] = "fixture feed " .. feed.seq
		H.clock += 1000
		host.tick()
	end
	finish("wake", "Review the command.", "final", "The command finished.")
	local prompt = assert(prompts[1], "the host sends one classifier request")
	local function has(text) return string.find(prompt, text, 1, true) ~= nil end
	assert(read_offsets[#read_offsets] == -1, "the feed opener change restarts the transcript from before the opener")
	assert(has(string.format(C.CLASSIFY.opening_head, "another agent") .. "\n<<<\nReview the command.\n>>>"),
		"the host identifies the IRC sender to the classifier")
	assert(has("Choose the deployment region before I run the command."), "the classifier reads text before tool calls")
	assert(not has("Older reply outside this turn."), "the classifier does not import the preceding reply")
	print("ok   host: IRC provenance and text before tool calls reach the classifier")

	transcript ..= irc("pressured") .. assistant("one", "This is the first reply.")
		.. irc("aside") .. assistant("two", "This is the second reply.") .. assistant("three", "Only this tail fit.")
	finish("pressured", "Review all replies.", "three", "Only this tail fit.", {
		{ chars = #"This is the first reply." }, { chars = #"This is the second reply.", after = { "irc:incoming" } },
	})
	local replies = assert(Transcript.turn_replies(7), "the host recovers replies dropped by the size guard")
	assert(#replies == 3 and replies[1].text == "This is the first reply." and replies[2].text == "This is the second reply.",
		"the card's earlier replies come from the matching IRC turn only")
	assert(#prompts == 2, "the host classifies the recovered replies")
	prompt = prompts[2]
	assert(has("This is the first reply.") and has("This is the second reply.") and not has("The command finished."),
		"the classifier receives the recovered replies from the matching turn only")
	print("ok   host: the transcript restores earlier replies from the matching IRC turn")

	transcript ..= irc("many-asides") .. assistant("first-aside-reply", "First answer before the asides.")
	local steers = {}
	for i = 1, C.LIMIT.steers + 1 do
		local id = "aside-" .. i
		local envelope = "[simul_message id: " .. id .. "; from: 7; title: Helper; reply: no; re: -]\nA note for the same task."
		transcript ..= '{"type":"message","message":{"role":"user","attribution":"agent","content":' .. json.quote(envelope) .. '}}\n'
		if i > 1 then table.insert(steers, { id = id, from_pane = 7, from_title = "Helper", expects_reply = false }) end
	end
	transcript ..= assistant("last-aside-reply", "Last answer after the asides.")
	finish("many-asides", "Review the same task.", "last-aside-reply", "Last answer after the asides.", {
		{ chars = #"First answer before the asides." },
	}, steers)
	replies = assert(Transcript.turn_replies(7), "the card restores the first reply even when the feed has dropped the first aside")
	assert(#replies == 2 and replies[1].text == "First answer before the asides.", "the card keeps both replies in the IRC turn")
	prompt = assert(prompts[3], "the classifier gets the IRC turn with seventeen asides")
	assert(has("First answer before the asides.") and has("Last answer after the asides.")
		and not has("Only this tail fit."), "the classifier gets both replies from the IRC turn only")
	print("ok   host: older asides do not split an IRC turn")

	local function write(change)
		now += 1
		feed = table.clone(feed)
		feed.seq, feed.rev = feed.seq + 1, feed.rev + 1
		feed.updated_at = now
		change(feed)
		H.files[FEED] = "fixture feed " .. feed.seq
		for _ = 1, 2 do
			H.clock += 1000
			host.tick()
		end
		return host.links()[7]
	end
	-- What `/clear` leaves in the feed: an idle session with no turn.
	host.links()[7].facts.reason = { kind = "asks", source = "rules" }
	local cleared = write(function(value)
		value.turn = { working = true, items = {}, hands = {}, steers = {}, answers = {} }
	end).facts
	assert(cleared.reason == nil and cleared.turn == nil and cleared.text == nil and cleared.cleared == "",
		"/clear ends the turn and its reason")
	print("ok   host: /clear ends the turn and its needs-you reason")
	local first = write(function(value)
		value.state = "working"
		value.turn = { started_at = now, working = true, say = "Reading it.", items = {}, hands = {}, steers = {}, answers = {} }
	end).facts
	assert(first.cleared == "Reading it.", "the first turn after /clear shows its own text, not Tern's")
	local ended = write(function(value)
		value.state = "idle"
		value.turn = { started_at = now - 1, working = false, items = {}, hands = {}, steers = {}, answers = {},
			last = { id = "after-clear", at = now, stop = "stop", text = "Done.", final_tail = "Done.", final_chars = 5 } }
	end).facts
	assert(ended.cleared == nil, "a reply with text ends the mark")

	-- Deliver callbacks after cancellation as well: the result may already
	-- have left the gateway by the time the host drops the request.
	local normal, calls = Gateway.ask, {}
	local function hold(body, _path, _version, done)
		local call = { model = body.model, done = done }
		table.insert(calls, call)
		return function() call.cancelled = true end
	end
	Gateway.ask = hold
	local function ask(id, text)
		transcript ..= irc(id) .. assistant(id .. "-final", text)
		finish(id, "Review this.", id .. "-final", text)
		return calls[#calls]
	end
	local options = "1. Region. Which region?\n2. Time. Which time?\nWhich first?"
	local pick = { answer = { requests = { { quote = "Which first?", category = 1, answer = "choice", options = { "1. Region", "2. Time" } } } } }
	local first_call = ask("disable", options)
	H.values.settings.classify_model = "off"
	first_call.done(pick)
	assert(#calls == 1 and host.links()[7].facts.reason.source == "rules", "Off ignores the late result and rules out a second request")
	H.values.settings.classify_model = "@smol"
	local old = ask("replace", options)
	old.done(pick)
	local recheck = calls[3]
	assert(recheck ~= nil, "setup: the merged pick needs a second request")
	H.values.settings.classify_model = "@other"
	host.tick()
	local replacement = calls[4]
	assert(recheck.cancelled and replacement ~= nil and replacement.model == "@other", "a model change replaces a running recheck")
	recheck.done({ answer = { requests = {} } })
	assert(host.links()[7].facts.reason == nil, "the old answer cannot settle the new call")
	local get = H.tern.kv.get
	local function unavailable(key)
		if key == "settings" then error("settings busy") end
		return get(key)
	end
	H.tern.kv.get = unavailable
	host.tick()
	H.tern.kv.get = get
	assert(not replacement.cancelled and host.links()[7].facts.reason == nil, "an unreadable setting is not Off")
	replacement.done({ answer = { requests = {} } })
	assert(host.links()[7].facts.reason.source == "classifier", "the replacement still owns the call")
	local function working(say)
		write(function(value)
			value.state = "working"
			value.turn = { started_at = now - 30, working = true, say = say, say_at = now - 20,
				items = {}, hands = {}, steers = {}, answers = {} }
		end)
	end
	working("Which region?")
	local earlier = calls[5]
	working("Which time?")
	assert(earlier.cancelled and #calls == 6, "new text retires the old mid-turn call")
	local stats = H.values[C.CLASSIFY_STATS_KEY]
	earlier.done({ answer = { requests = { { quote = "Which region?", category = 1 } } } })
	assert(H.values[C.CLASSIFY_STATS_KEY] == stats and host.links()[7].facts.midturn == nil, "a stale mid-turn result changes neither the call count nor the card")
	local cleared_call = ask("clear", "What next?")
	assert(calls[6].cancelled and #calls == 7, "a finished turn takes the old mid-turn slot")
	write(function(value)
		value.turn = { working = false, items = {}, hands = {}, steers = {}, answers = {} }
	end)
	cleared_call.done(pick)
	assert(cleared_call.cancelled and #calls == 7 and host.links()[7].facts.reason == nil, "/clear drops the pending answer")

	local deferred = ask("defer", "All done.")
	H.clock += 100
	H.tern.kv.get = unavailable
	deferred.done({ answer = { requests = {} } })
	H.tern.kv.get = get
	assert(host.links()[7].facts.reason == nil, "an answer waits for the setting before it counts")
	H.clock += 2000
	host.tick()
	assert(#calls == 8 and host.links()[7].facts.reason.source == "classifier", "recovery applies the held answer without another call")
	local stats_after = H.values[C.CLASSIFY_STATS_KEY].calls
	assert(stats_after[#stats_after].ms == 100, "the time waiting for settings is not model latency")
	local disabled = ask("defer-off", options)
	H.tern.kv.get = unavailable
	disabled.done(pick)
	H.tern.kv.get = get
	H.values.settings.classify_model = "off"
	host.tick()
	assert(#calls == 9 and host.links()[7].facts.reason.source == "rules", "Off rejects the held answer before a recheck")
	H.values.settings.classify_model, Gateway.ask = "@smol", normal
	print("ok   host: changes of text, model and conversation retire old classifier calls")

	-- Two panes on one session share the file; a restart into a new pane reads
	-- its own omp's first write.
	local stale = write(function(value) value.pane, value.bound_at = 9, now end)
	assert(stale.feed_value ~= nil, "a TERN_PANE that names no pane of this session keeps the feed")
	second = true
	local other = write(function() end)
	assert(host.links()[9] ~= nil and host.links()[9].via == "exact", "setup: the second pane is linked")
	assert(other.feed_value == nil, "another pane's feed is not this pane's")
	local own = write(function(value) value.pane, value.bound_at = 7, now end)
	assert(own.feed_value ~= nil and own.feed_value.pane == 7, "the pane's own omp shows at once")
	print("ok   host: a pane reads only its own omp's feed")

	-- The feed ends (omp hibernated or quit): the transcript read still knows
	-- the automatic report and the turn's request, from the writer's entry.
	second = false
	local began = now + 1
	local envelope = "[simul_message id: rep-2; from: 1; title: Lead; reply: no; re: rep-1]\nOne more thing."
	local stamp = os.date("!%Y-%m-%dT%H:%M:%S.000Z", began)
	transcript ..= '{"type":"message","id":"follow","timestamp":' .. json.quote(stamp) .. ',"message":{"role":"user","attribution":"agent","content":' .. json.quote(envelope) .. '}}\n'
		.. assistant("reported", "All done.")
		.. '{"type":"custom","customType":"simul-answered","data":{"id":"auto","to":1,"turn":{"env":{"id":"rep-2","from_pane":1,"from_title":"Lead","expects_reply":false,"reply_to":"rep-1"},"started_at":' .. began .. ',"re_question":false}},"timestamp":' .. json.quote(stamp) .. '}\n'
	write(function(value)
		value.pane, value.state = 7, "idle"
		value.turn = { started_at = began, working = false, items = {}, steers = {}, answers = {}, re_question = false,
			start_env = { id = "rep-2", from_pane = 1, from_title = "Lead", expects_reply = false, reply_to = "rep-1" },
			hands = { { to = 1, at = began + 1, id = "auto", expects_reply = false } },
			last = { id = "reported", at = began + 1, stop = "stop", text = "All done.", final_tail = "All done.", final_chars = 9 } }
	end)
	H.files[FEED] = nil
	for _ = 1, 6 do
		now += 1
		H.clock += 1000
		host.tick()
	end
	local after = host.links()[7]
	assert(after.feed_value == nil and after.facts.feed == nil and after.facts.turn_started ~= nil, "setup: the transcript gives the facts")
	local hand = (after.facts.handoffs or {})[1]
	assert(hand ~= nil and hand.id == "auto" and #after.facts.handoffs == 1 and after.facts.re_question == false,
		"a turn keeps the report and the request its feed told of")
	print("ok   host: a worker's report stays known when its feed ends")

	Gateway.ask = hold
	local dropped = ask("removed", options)
	local count = #calls
	assert(count == 10, "setup: the last pane has a request in flight")
	H.tern.pane.list = function() return {} end
	-- Inspect still names the closed pane's exact file.
	H.clock += 11000
	host.tick()
	local before = H.values[C.CLASSIFY_STATS_KEY]
	dropped.done(pick)
	assert(dropped.cancelled and host.links()[7] == nil and #calls == count and H.values[C.CLASSIFY_STATS_KEY] == before,
		"a closed pane frees its slot and ignores a late answer")
	print("ok   host: a closed pane cannot recheck or record a stale answer")
end

return Cases
