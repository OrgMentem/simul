--!nonstrict
-- The first background look after a reload: the stored rows name windows the
-- plain numbers miss (quick), and no answer's time is known.
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. tostring(detail) else ""))
	print("ok host closed probe reload: " .. name)
end

function Cases.run()
	H.time = function() return 1000000 + H.clock // 1000 end
	H.tern.on = function() end
	H.tern.pane = { list = function() return { { pane = 8, title = "omp" }, { pane = 9, title = "omp" } } end }
	H.tern.json.decode = json.decode
	H.values.tern = "/opt/tern"
	local function row(window: string, file: string)
		return { window = window, title = "Q", cwd = "/w", file = file, working = false, since = 998000, seen = 997000, needs = true }
	end
	-- Window 15's pane was closed by a script after the value was last written;
	-- the quick terminal's mark is older than that write.
	H.values.background = { at = 999000, closed = { "15", "quick" }, gone = {}, panes = { ["8"] = row("quick", "/s/q"), ["9"] = row("15", "/s/f") } }
	H.values.background_closed_v1 = { ["8"] = 998900, ["9"] = 999100 }
	H.tern.process.run = function(argv, _opts, callback)
		local out = ""
		if argv[2] == "inspect" then
			out = '{"clients":[{"kind":"window","window":""},{"kind":"window","window":"2"}],"panes":[]}'
		elseif argv[1] == "/bin/sh" and string.find(argv[3], "inspect --window", 1, true) then
			for i = 6, #argv do
				if argv[i] == "2" then
					out ..= '@@ [2] {"panes":[]}\n'
				elseif argv[i] ~= "quick" and argv[i] ~= "15" then
					out ..= "@@- [" .. argv[i] .. "]\n"
				end
			end
		end
		if callback then callback({ status = 0, stdout = out, stderr = "" }, H.cx) end
	end
	local host = require("../../host")
	for _ = 1, 40 do
		host.tick()
		H.clock += 11000
	end
	local panes = H.values.background.panes
	check("a silent window that a stored row names is probed and keeps it", panes["8"] ~= nil and panes["8"].stale == 0, panes["8"] and panes["8"].stale)
	check("a close after the last write drops the row", panes["9"] == nil)
	-- A script closes the other pane, then a "done" stores the rows again
	-- before the next look.
	H.values.background_closed_v1 = { ["8"] = H.time() }
	H.values.background_done = { ["8"] = H.time() + 1 }
	host.tick()
	check("a done does not store a closed row again", H.values.background.panes["8"] == nil)
end

return Cases
