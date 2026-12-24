--!nonstrict
-- What the tails of the open cards' subagents read (roster.luau look_subs) is
-- one bounded map by the file's full path, the least recently used out first.
-- The daemon lives for days, and every subagent file of every card ever opened
-- used to leave an entry for good. A subagent that has no .md result shows no
-- row until its tail is read (its state would be a guess), and a file whose
-- read was kept is not read again. A small cap lets a few files fill the map
-- through the real look loop.
local H = require("./focus_runtime")
local json = require("./json")
local Subagents = require("../../lib/subagents")
local Transcript = require("../../lib/transcript")
local sample = require("../samples/model")
local Cases = {}

-- The roster makes its map when it loads, after this module.
Subagents.CACHE_CAP = 3

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok sub cache: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

-- An assistant line that ends its turn: a subagent that finished.
local ENDED = '{"message":{"role":"assistant","content":[{"type":"text","text":"done"}],"stopReason":"stop"}}'

function Cases.run(R)
	-- The look loop, armed when the roster loaded.
	local tick
	for _, timer in H.timers do
		if timer.ms == 0 then tick = timer.fn end
	end
	assert(tick ~= nil, "the look loop is armed at load")
	H.tern.json.decode = json.decode

	-- Five agents, each with a subagent folder that holds one finished subagent
	-- (its tail says its turn ended) with no .md result.
	local K, F1, F2, F3, F4 = "/s/-w/keep", "/s/-w/f1", "/s/-w/f2", "/s/-w/f3", "/s/-w/f4"
	local pane_of = { [K] = 105, [F1] = 106, [F2] = 107, [F3] = 108, [F4] = 109 }
	Transcript.set_sessions({ [105] = K .. ".jsonl", [106] = F1 .. ".jsonl", [107] = F2 .. ".jsonl", [108] = F3 .. ".jsonl", [109] = F4 .. ".jsonl" })
	local t0 = os.time() - 5
	local reads: { [string]: number } = {}
	local run = H.tern.process.run
	H.tern.process.run = function(argv, opts, callback)
		if argv[3] == Subagents.ARGV_SCRIPT then
			callback({ status = 0, stdout = string.format("%d %s/Done.jsonl", t0, argv[5]), stderr = "" }, H.cx)
		elseif argv[1] == "/usr/bin/tail" then
			reads[argv[4]] = (reads[argv[4]] or 0) + 1
			callback({ status = 0, stdout = ENDED .. "\n", stderr = "" }, H.cx)
		else
			run(argv, opts, callback)
		end
	end

	local cx = setmetatable({ pane = 901 }, { __index = H.cx })
	local a = H.block.init(cx, nil, nil)
	local list = copy(sample.list)
	list.at = os.time()
	R.adopt(a, list, os.time())
	a.ui.view = "agents"
	-- The subagents look runs every fourth tick.
	local function cycle()
		for _ = 1, 4 do
			tick()
		end
	end
	local function shown(): string
		local out = {}
		for _, row in if a.subs ~= nil then a.subs.rows else {} do
			table.insert(out, row.name .. ":" .. row.state)
		end
		return table.concat(out, ",")
	end
	-- The card goes to that folder's agent: what its first look shows.
	local function visit(dir: string): string
		a.ui.open = pane_of[dir]
		cycle()
		return shown()
	end
	local function read(dir: string): number
		return reads[dir .. "/Done.jsonl"] or 0
	end

	-- Not yet read, a subagent with no .md result shows no row: its tail is read
	-- at the card's first look, and it said its turn ended.
	check("a subagent no tail was read for shows no guess; its tail is read at once", visit(K) == "" and read(K) == 1, shown())
	cycle()
	check("then its tail said it finished: it is not read again", shown() == "" and read(K) == 1, shown())
	visit(F1)
	cycle()
	check("a card that comes back shows its finished subagent at once", visit(K) == "" and read(K) == 1)
	check("and the other card's, read since, as well", visit(F1) == "" and read(F1) == 1)

	-- Three entries fill the map. The card for K is visited between the others,
	-- so it is the one used last; the entries of F1 and F2 are the oldest.
	visit(F2)
	cycle()
	visit(K)
	visit(F3)
	cycle()
	visit(K)
	visit(F4)
	cycle()
	check("every file was read once", read(K) == 1 and read(F1) == 1 and read(F2) == 1 and read(F3) == 1 and read(F4) == 1)
	-- The map holds three: K, which was used last, and the two newest.
	check("an entry used since the others survives the files that came after", visit(K) == "" and read(K) == 1)
	check("the newest entries stay", visit(F3) == "" and visit(F4) == "" and read(F3) == 1 and read(F4) == 1)
	-- The oldest went first: those files are read again, as an uncached one is.
	check("a file whose entry went is read again at the card's first look, with no guess meanwhile", visit(F1) == "" and read(F1) == 2, tostring(read(F1)))
	cycle()
	check("and only once", shown() == "" and read(F1) == 2, tostring(read(F1)))
	check("so is the next one that went", visit(F2) == "" and read(F2) == 2, tostring(read(F2)))

	-- Two blocks, each with a working agent's card open: each folder has its
	-- own listing, so neither card's replaces the other's rows. The processes
	-- answer a look later, as the real ones do.
	local ONE, TWO = "/s/-w/one", "/s/-w/two"
	Transcript.set_sessions({ [101] = ONE .. ".jsonl", [103] = TWO .. ".jsonl" })
	local queue = {}
	H.tern.process.run = function(argv, opts, callback)
		if argv[3] == Subagents.ARGV_SCRIPT then
			table.insert(queue, function() callback({ status = 0, stdout = string.format("%d %s/Scout.jsonl", t0, argv[5]), stderr = "" }, H.cx) end)
		elseif argv[1] == "/usr/bin/tail" then
			table.insert(queue, function() callback({ status = 0, stdout = '{"message":{"role":"assistant","stopReason":"toolUse","content":[]}}\n', stderr = "" }, H.cx) end)
		else
			run(argv, opts, callback)
		end
	end
	local working = copy(list)
	working.rev += 1
	for _, agent in working.agents do
		if agent.pane == 101 or agent.pane == 103 then
			agent.state, agent.lane = "working", "working"
		end
	end
	local b = H.block.init(setmetatable({ pane = 902 }, { __index = H.cx }), nil, nil)
	R.adopt(a, copy(working), os.time())
	R.adopt(b, copy(working), os.time())
	b.ui.view = "agents"
	a.ui.open, b.ui.open = 101, 103
	local function rows(roster): number
		return if roster.subs ~= nil then #roster.subs.rows else 0
	end
	local both = 0
	for look = 1, 10 do
		cycle()
		local answers = queue
		queue = {}
		for _, answer in answers do answer() end
		-- The first looks list and read; every one after them shows both.
		if look > 3 and rows(a) == 1 and rows(b) == 1 then both += 1 end
	end
	check("two open cards each keep their subagent rows", both == 7, `{both} of 7 looks`)
end

return Cases
