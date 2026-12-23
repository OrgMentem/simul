--!nonstrict
-- The host half pins the panes of Needs you against Tern's hibernation
-- (lib/keep_awake.luau) by default: each `tern inspect` look reaches it, the setting and
-- the window's stored panes decide, and the unload hands the pins over.
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok host keep awake: " .. name)
end

function Cases.run()
	local now = 1000000
	H.time = function() return now end
	local handlers = {}
	H.tern.on = function(name, fn) handlers[name] = fn end
	H.tern.pane = { list = function() return {} end }
	H.tern.json.decode = json.decode
	H.values.tern = "/opt/tern"
	H.values["needs_panes_v1:main"] = { ["5"] = true }
	-- A stub Tern: the pins it holds, and the commands it got.
	local pins, sent, released = { ["5"] = false, ["6"] = false }, {}, nil
	local Keep = require("../../lib/keep_awake")
	local run = H.tern.process.run
	H.tern.process.run = function(argv, opts, callback)
		if argv[2] == "inspect" then
			callback({ status = 0, stderr = "", stdout = '{"panes":[{"pane":5,"can_sleep":true,"keep_awake":' .. tostring(pins["5"])
				.. '},{"pane":6,"can_sleep":true,"keep_awake":' .. tostring(pins["6"]) .. "}]}" }, H.cx)
		elseif argv[3] == Keep.SCRIPT then
			local took = {}
			for i = 7, #argv do
				table.insert(sent, argv[i])
				local want, pane = string.match(argv[i], "^(%a+):(%d+)$")
				pins[pane] = want == "on"
				table.insert(took, pane)
			end
			callback({ status = 0, stdout = table.concat(took, "\n"), stderr = "" }, H.cx)
		elseif argv[3] == Keep.RELEASE then
			released = argv
		else
			run(argv, opts, callback)
		end
	end
	local host = require("../../host")
	local function looks(count)
		sent = {}
		for _ = 1, count do
			now += 12
			H.clock += 12000
			host.tick()
		end
		return table.concat(sent, " ")
	end
	check("a pane in Needs you is pinned once", looks(5) == "on:5", table.concat(sent, " "))
	handlers.unload()
	check("the unload hands the pin over", released ~= nil and released[#released] == ":5")
	H.values["needs_panes_v1:main"] = nil
	check("the pin goes with the card", looks(4) == "off:5" and pins["5"] == false, table.concat(sent, " "))
	H.values["needs_panes_v1:main"] = { ["6"] = true }
	H.values.settings = { keep_awake = false }
	check("with the setting off nothing is pinned", looks(3) == "", table.concat(sent, " "))
end

return Cases
