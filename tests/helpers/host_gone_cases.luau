--!nonstrict
-- The primary host half's background look (host.luau run_background): a window
-- key Tern says no window has ("@@-") keeps no sessions, so the map its window
-- half left (`omp_v1:<window>`) links nothing.
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok host gone: " .. name)
end

function Cases.run()
	-- A clock the primary's claim can settle by.
	H.time = function() return 1000000 + H.clock // 1000 end
	H.tern.on = function() end
	H.tern.pane = { list = function() return { { pane = 7, title = "omp" } } end }
	H.tern.json.decode = json.decode
	H.values.tern = "/opt/tern"
	local root = require("../../lib/omp_agent").sessions(H.tern.getenv, H.tern.fs.exists)
	local dir = root .. "/--w-app--"
	H.files[dir] = ""
	local path = dir .. "/2026-12-01T00-00-00-000Z_a.jsonl"
	local broken = false
	H.tern.process.run = function(argv, _opts, callback)
		local out, status = "", 0
		if argv[2] == "inspect" then
			out = '{"clients":[{"kind":"window","window":""}],"panes":[]}'
		elseif argv[1] == "/bin/sh" and string.find(argv[3], "inspect --window", 1, true) then
			for i = 6, #argv do out ..= "@@- [" .. argv[i] .. "]\n" end
			if broken then status = 1 end
		elseif argv[1] == "/bin/sh" and string.find(argv[3], "ls -t", 1, true) then
			out = dir .. "\t" .. path .. "\t/w/app\n"
		end
		if callback then callback({ status = status, stdout = out, stderr = "" }, H.cx) end
	end
	H.values["omp_v1:2"] = { ["7"] = "/w/app" }
	local host = require("../../host")
	for _ = 1, 4 do
		host.tick()
		H.clock += 11000
	end
	local background = H.values.background
	check("the look records the key no window has",
		background ~= nil and table.find(background.gone or {}, "2") ~= nil)
	check("and that window's map links nothing", host.links()[7] == nil)

	-- A window asks for a look that then fails: a later one answers it, though
	-- nothing it stores changed.
	local before = H.values.background.at
	broken = true
	H.values.background_request = H.clock
	host.tick()
	broken = false
	for _ = 1, 4 do
		H.clock += 11000
		host.tick()
	end
	check("a request whose look failed is answered later", H.values.background.at > before)
end

return Cases
