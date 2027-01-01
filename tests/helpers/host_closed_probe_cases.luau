--!nonstrict
-- The primary host half's background look (host.luau run_background) when the
-- probe of one closed window fails: the script prints no line for its key. That
-- proves nothing about its agents, so their rows stay, and no closed session
-- comes of it.
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. tostring(detail) else ""))
	print("ok host closed probe: " .. name)
end

function Cases.run()
	H.time = function() return 1000000 + H.clock // 1000 end
	H.tern.on = function() end
	H.tern.pane = { list = function() return { { pane = 7, title = "omp" } } end }
	H.tern.json.decode = json.decode
	H.values.tern = "/opt/tern"
	local row = '{"panes":[{"pane":7,"title":"A","cwd":"/w/app","omp_session_file":"/s/a.jsonl","working":false,"quiet_ms":60000}]}'
	local open = true -- window 2
	local probe = "panes" -- what its probe says: "panes", "fails" or "none"
	local quick, asked_quick = false, false
	H.tern.process.run = function(argv, _opts, callback)
		local out = ""
		if argv[2] == "inspect" then
			out = '{"clients":[{"kind":"window","window":""}' .. (if open then ',{"kind":"window","window":"2"}' else "") .. (if quick then ',{"kind":"window","window":"quick"}' else "") .. '],"panes":[]}'
		elseif argv[1] == "/bin/sh" and string.find(argv[3], "inspect --window", 1, true) then
			for i = 6, #argv do
				if argv[i] == "quick" then asked_quick = true end
				if argv[i] == "quick" and quick then
					out ..= '@@ [quick] {"panes":[{"pane":8,"title":"Q","cwd":"/w/app","omp_session_file":"/s/q.jsonl"}]}\n'
				elseif argv[i] ~= "2" then
					out ..= "@@- [" .. argv[i] .. "]\n"
				elseif probe == "incomplete" then
					out ..= "@@ [2] {}\n"
				elseif probe == "panes" then
					out ..= "@@ [2] " .. row .. "\n"
				elseif probe == "none" then
					out ..= "@@- [2]\n"
				end
			end
		end
		if callback then callback({ status = 0, stdout = out, stderr = "" }, H.cx) end
	end
	local host = require("../../host")
	local function run(ms)
		for _ = 1, ms // 11000 do
			host.tick()
			H.clock += 11000
		end
	end
	local function closed_rows()
		local value = H.values.recent_closed_v1
		return if value ~= nil then #value.rows else 0
	end
	local function kept()
		local value = H.values.background
		return if value ~= nil then value.panes["7"] else nil
	end

	run(44000)
	open, probe = false, "fails"
	run(44000)
	check("a window that closed and gives no answer proves no session closed", closed_rows() == 0, closed_rows())

	probe = "panes"
	run(44000)
	check("its agent has its row soon after it answers", kept() ~= nil and kept().window == "2" and kept().stale == nil)

	local answered = H.time()
	probe = "incomplete"
	run(330000)
	check("an answer without a pane list cannot close an agent", kept() ~= nil and kept().stale ~= nil and closed_rows() == 0)
	probe = "fails"
	run(330000)
	local held = kept()
	check("a later look that gets no answer keeps the row", held ~= nil and held.window == "2" and held.file == "/s/a.jsonl")
	check("marked with when the window last answered", held.stale ~= nil and held.stale <= answered and held.stale > answered - 600, held.stale)
	local written = H.values.background.at
	run(660000)
	check("more failed looks write nothing new", H.values.background.at == written and kept().stale == held.stale)
	check("and no closed session comes of them", closed_rows() == 0, closed_rows())

	-- A window script closed the pane: the old row does not come back.
	H.values.background_closed_v1 = { ["7"] = H.time() }
	run(330000)
	check("a pane a script closed leaves though the look fails", kept() == nil)
	run(33000)
	check("and its session shows as closed", closed_rows() == 1, closed_rows())
	H.values.background_closed_v1 = nil

	probe = "panes"
	run(330000)
	probe = "fails"
	run(330000)
	check("kept again", kept() ~= nil and kept().stale ~= nil)
	probe = "none"
	run(330000)
	check("no window has the key: the row goes", kept() == nil)

	probe = "panes"
	run(330000)
	open = true
	run(330000)
	check("a window open again has no closed row", kept() == nil)

	-- A session of a window the plain look does not probe (the quick
	-- terminal): its key is probed while the closed sessions hold it.
	quick = true
	run(330000)
	quick = false
	run(330000)
	check("a closed window outside the probed numbers still closes its session", closed_rows() == 1, closed_rows())
	asked_quick = false
	run(330000)
	check("and is not probed once none is held", not asked_quick)
end

return Cases
