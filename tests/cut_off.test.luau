--!nonstrict
-- Run with: luau tests/cut_off.test.luau
-- lib/cut_off.luau: which panes the host asks about and what it stores, the
-- mark on a sleeping agent, its place in the queue, and the wakes of
-- **Continue** and **Continue all**. tests/cut_off.test.sh runs its script.
local CutOff = require("../lib/cut_off")
local simul = require("../lib/simul")
local T = require("./helpers/check")
local check = T.check

local KEY = "cut_off_v1:main"
local function world()
	local w = { kv = {}, runs = {}, warned = 0, owner = true, sets = 0 }
	w.api = {
		kv = {
			get = function(key) return w.kv[key] end,
			set = function(key, value) w.kv[key] = value; w.sets += 1 end,
		},
	}
	w.rt = {
		runtime = { os = "windows" }, -- runs the command as it is
		process = { run = function(argv, _opts, done)
			local asked = {}
			for i = 5, #argv, 2 do table.insert(asked, argv[i]) end
			table.insert(w.runs, { asked = table.concat(asked, " "), done = done })
		end },
	}
	function w.look(rows)
		CutOff.look(w.rt, w.api, "", rows, function() return w.owner end, function() w.warned += 1 end)
	end
	function w.answer(stdout, status)
		table.remove(w.runs, 1).done({ status = status or 0, stdout = stdout, stderr = "" })
	end
	CutOff.reset()
	return w
end
local function row(pane, asleep, file) return { pane = pane, hibernated = asleep == true, omp_session_file = file or ("/s/" .. pane .. ".jsonl") } end

do
	local w = world()
	w.look({ row(1, true), row(2, false), row(3, true), { pane = 4, hibernated = true } })
	check("only sleeping panes with a session are asked about", #w.runs == 1 and w.runs[1].asked == "1 3", #w.runs)
	w.look({ row(1, true), row(3, true) })
	check("one run at a time", #w.runs == 1)
	w.look({ row(1, true), row(3, true), row(5, true) })
	check("nor while a new one waits", #w.runs == 1 and w.kv[KEY] == nil)
	w.look({ row(1, true), row(3, true) })
	w.answer("1\t100\t1\t0\n3\t90\t0\t0\n")
	local cut = w.kv[KEY]
	check("the one that was cut off is stored", cut["1"].at == 100 and cut["1"].turn == true and cut["1"].subs == 0 and cut["3"] == nil)
	w.look({ row(1, true), row(3, true) })
	check("a session that sleeps on is not asked again", #w.runs == 0 and w.sets == 1)
	w.look({ row(1, false), row(3, true) })
	check("a pane that woke loses its mark", w.kv[KEY] == nil)
	w.look({ row(1, true), row(3, true) })
	check("and is asked again once it sleeps", #w.runs == 1 and w.runs[1].asked == "1")
end

do
	local w = world()
	w.look({ row(1, true), row(2, true), row(3, true) })
	w.answer("1\t100\t1\t0\n", 143)
	check("a run that failed keeps the answers it gave", w.warned == 1 and w.kv[KEY]["1"] ~= nil)
	w.look({ row(1, true), row(2, true), row(3, true) })
	check("and waits before the next", #w.runs == 0)
	w = world()
	w.look({ row(1, true) })
	w.look({ row(1, false) })
	w.look({ row(1, true) })
	w.answer("1\t100\t1\t0\n")
	check("an answer about a sleep that ended is dropped", w.kv[KEY] == nil)
	w.look({ row(1, true) })
	check("and the new sleep is asked about", #w.runs == 1)
	w = world()
	local function mark() return { at = 100, turn = true, subs = 0 } end
	w.kv[KEY] = { ["1"] = mark(), ["2"] = mark(), ["3"] = mark(), ["4"] = mark() }
	w.look({ row(1, true), row(2, true), row(3, true), row(4, false) })
	check("after a reload the stored marks stand until the answer, but an awake pane's", w.kv[KEY]["1"] ~= nil and w.kv[KEY]["4"] == nil and #w.runs == 1)
	w.answer("1\t100\t0\t0\n", 143)
	check("a run cut short takes only the marks it answered", w.kv[KEY]["1"] == nil and w.kv[KEY]["2"] ~= nil and w.kv[KEY]["3"] ~= nil)
	w = world()
	w.kv[KEY] = { ["1"] = mark() }
	w.look({ row(1, true) })
	w.owner = false
	w.answer("")
	check("a host that lost the lease writes nothing", w.kv[KEY] ~= nil)
	w = world()
	w.look({ row(1, true) })
	CutOff.reset()
	w.answer("1\t100\t1\t0\n")
	check("an answer to an earlier tenure is dropped", w.kv[KEY] == nil)
end

do
	local api = { kv = { get = function(key)
		return if key == KEY then { ["1"] = { at = 100, turn = false, subs = 2 }, ["2"] = { at = 100, turn = true, subs = 0 }, ["3"] = { at = "x" } } else nil
	end } }
	local list = { { pane = 1, sleep = "asleep" }, { pane = 2 }, { pane = 3, sleep = "asleep" } }
	CutOff.attach(api, { window_key = function() return "" end }, list)
	check("a sleeping agent gets its mark, a woken one and a broken mark do not", list[1].cut_off.subs == 2 and list[2].cut_off == nil and list[3].cut_off == nil)
end

do
	local function agent(extra)
		local out = { pane = 1, state = "idle", name = "A", project = "p", since = 0, cut_off = { at = 1, turn = true, subs = 0 } }
		for k, v in extra do out[k] = v end
		return out
	end
	check("an agent that was cut off needs you, also with no turn seen", simul.needs_you(agent({})))
	check("until you dismiss it", not simul.needs_you(agent({ dismissed = true })))
	local idle = agent({})
	idle.cut_off = nil
	check("one that only idles does not", not simul.needs_you(idle))
end

-- The wakes.
local function board(panes)
	local b = { ui = {}, sent = {}, timers = {}, refuse = false, list = { agents = {} } }
	for _, pane in panes do table.insert(b.list.agents, { pane = pane, cut_off = { at = 1, turn = true, subs = 0 } }) end
	b.deps = {
		agent = function(pane)
			for _, agent in b.list.agents do
				if agent.pane == pane then return agent end
			end
			return nil
		end,
		make = function(agent)
			if b.refuse then return nil end
			table.insert(b.sent, agent.pane)
			return "r" .. agent.pane
		end,
		later = function(_ms, fn) table.insert(b.timers, fn) end,
	}
	function b.start(which, one) CutOff.start(b.ui, which, not one, b.deps) end
	function b.answer(pane, why) return CutOff.answer(b.ui, "r" .. pane, why, b.deps) end
	function b.shown(i) return CutOff.shown(b.ui, b.list.agents[i], os.time()) end
	function b.count()
		local cut, wakes = CutOff.count(b.ui, b.list, os.time())
		return #cut .. " " .. wakes
	end
	return b
end

do
	local b = board({ 1, 2, 3, 4 })
	check("four to continue", b.count() == "4 0" and b.shown(1) == "cut")
	b.start({ 1, 2, 3, 4 })
	check("two wake at a time", table.concat(b.sent, " ") == "1 2" and b.shown(1) == "wakes" and b.shown(3) == "waits" and b.count() == "0 4")
	b.start({ 1, 3 })
	check("a second press starts nothing twice", table.concat(b.sent, " ") == "1 2")
	b.answer(1, nil)
	check("a woken one gives its place to the next, and its row goes", table.concat(b.sent, " ") == "1 2 3" and b.shown(1) == nil)
	b.answer(2, "no reply")
	local what, why = b.shown(2)
	check("one that did not wake says why and can go again", what == "cut" and why == "no reply" and b.count() == "1 2")
	check("an answer counts once", b.answer(2, "late") == false and select(2, b.shown(2)) == "no reply")
	b.start({ 2 })
	check("a new press drops the old reason", select(2, b.shown(2)) == nil)
	b.timers[3]()
	check("a wake that never answers gives its place up", b.shown(3) == "cut" and table.concat(b.sent, " ") == "1 2 3 4 2")
end

do
	local b = board({ 1, 2, 3 })
	b.refuse = true
	b.start({ 1, 2, 3 })
	check("an outbox that takes nothing leaves the row as it was", b.count() == "3 0")
	b.list.agents[2].dismissed = true
	check("a dismissed one is not in Continue all", b.count() == "2 0")
	b.refuse = false
	b.start({ 2 }, true)
	check("its own Continue wakes it", table.concat(b.sent, " ") == "2")
end

do
	local b = board({ 1, 2, 3, 4, 5, 6 })
	b.start({ 1, 2, 3, 4, 5, 6 })
	b.list.agents[3].dismissed = true
	b.list.agents[4].cut_off = nil
	CutOff.drop(b.ui, 6)
	CutOff.drop({}, 6)
	b.list.agents[5].cut_off = { at = 2, turn = true, subs = 0 }
	b.answer(1, nil)
	check("one dismissed, gone on or cut off anew while it waited is passed over", table.concat(b.sent, " ") == "1 2" and b.shown(3) == "cut" and b.shown(6) == "cut", table.concat(b.sent, " "))
end

T.done()
