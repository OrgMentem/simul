--!nonstrict
-- Run with: luau tests/keep_awake.test.luau
-- lib/keep_awake.luau: the panes of Needs you are pinned against Tern's
-- hibernation, each pin Simul set is taken back, and a pin the user set or
-- took off stands. tests/keep_awake.test.sh runs its two scripts.
local Keep = require("../lib/keep_awake")
local simul = require("../lib/simul")
local T = require("./helpers/check")
local check = T.check

local PINS, OWNER = "/data/keep-awake.json", "/data/keep-awake-owner"
local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local function world(kv)
	local w = { kv = kv or {}, sent = {}, files = {}, warned = {}, status = 0, owner = true }
	w.api = {
		plugin = { data = "/data" },
		log = { warn = function(text) table.insert(w.warned, text) end },
		-- The files hold values, not text.
		json = { encode = copy, decode = copy },
		fs = {
			exists = function(path) return w.files[path] ~= nil end,
			read = function(path) return w.files[path] end,
			write = function(path, text) w.files[path] = text end,
			remove = function(path) w.files[path] = nil end,
		},
		kv = {
			get = function(key)
				if w.kv_error then error("kv.json: read failed") end
				return w.kv[key]
			end,
			set = function(key, value) w.kv[key] = value end,
		},
	}
	w.rt = { process = { run = function(argv, opts, done)
		w.argv, w.opts = argv, opts
		for i = 7, #argv do table.insert(w.sent, argv[i]) end
		if w.spawn_error then error("cannot spawn") end
		-- The panes that took: all, or with a failure those not in `refused`.
		local took = {}
		for i = 7, #argv do
			local pane = string.match(argv[i], "%d+$")
			if w.status == 0 or (w.refused ~= nil and not w.refused[pane]) then table.insert(took, pane) end
		end
		w.answer = function() done({ status = w.status, stdout = table.concat(took, "\n"), stderr = "" }) end
		if not w.hold then w.answer() end
	end } }
	-- One look at window `window` that started `after` seconds from now.
	function w.look(rows, after, window)
		w.sent = {}
		Keep.look(w.rt, w.api, "/opt/tern", window or "", rows, os.time() + (after or 0),
			function() return w.owner end, function(key) table.insert(w.warned, key) end)
		return table.concat(w.sent, " ")
	end
	function w.pin(pane) return (w.files[PINS] or {})[tostring(pane)] end
	Keep.claim(w.api)
	return w
end
-- A look after commands that never answered have timed out.
local LATE = Keep.TIMEOUT_S + 1
local function row(pane, on) return { pane = pane, keep_awake = on == true, can_sleep = true } end
local function needing(...)
	local panes = {}
	for _, pane in { ... } do panes[tostring(pane)] = true end
	return { settings = { keep_awake = true }, ["needs_panes_v1:main"] = panes }
end

-- The setting.
do
	check("on by default, and only a boolean turns it off", simul.settings(nil).keep_awake and simul.settings({ keep_awake = 0 }).keep_awake)
	local off = simul.toggle(simul.settings(nil), "keep_awake")
	check("the switch turns it off and on", not simul.settings(off).keep_awake and simul.toggle(off, "keep_awake").keep_awake)
end

-- What a window stores.
do
	local list = { agents = {
		{ pane = 1, lane = "needs" }, { pane = 2, lane = "idle" }, { pane = 3, lane = "working" },
		-- A crew whose card is in Needs you for its member 5; member 6 idles.
		{ pane = 4, lane = "needs", own_lane = "idle", crew = 4 },
		{ pane = 5, lane = "needs", crew = 4, hidden_in_crew = true },
		{ pane = 6, lane = "idle", crew = 4, hidden_in_crew = true },
	} }
	local w = world()
	Keep.publish(w.api, "", list, true)
	local got = w.kv["needs_panes_v1:main"]
	check("the agents that need you and the lead of their crew are stored", got["1"] and got["4"] and got["5"] and not got["2"] and not got["3"] and not got["6"])
	Keep.publish(w.api, "", list, false)
	check("turned off, the window stores none", w.kv["needs_panes_v1:main"] == nil)
end

-- The life of a pin.
do
	local w = world(needing(1))
	check("a pane in Needs you is pinned, another is not", w.look({ row(1), row(2) }) == "on:1" and w.argv[6] == "" and w.pin(1).want == "on")
	check("a look from the same second sends nothing", w.look({ row(1), row(2) }) == "" and not w.pin(1).declined)
	check("a pin that is on stands", w.look({ row(1, true) }, 1) == "" and w.pin(1).want == "on")
	w.kv["needs_panes_v1:main"] = nil
	check("the card leaves Needs you: the pin goes and is forgotten", w.look({ row(1, true) }, 2) == "off:1" and w.pin(1) == nil)
	check("a pin the user sets then is theirs", w.look({ row(1, true) }, LATE) == "")
	w.kv["needs_panes_v1:main"] = { ["1"] = true }
	check("also while the card needs them again", w.look({ row(1, true) }, LATE) == "" and w.pin(1) == nil)
end
do
	local w = world(needing(1))
	w.look({ row(1) })
	w.kv.settings = { keep_awake = false }
	check("the setting turned off takes the pins off", w.look({ row(1, true) }) == "off:1")
end

-- Commands that fail or never answer.
do
	local w = world(needing(1))
	w.status = 1
	check("a failed command is logged", w.look({ row(1) }) == "on:1" and w.warned[1] == "keep-awake")
	check("and not sent again while it may still run", w.look({ row(1) }, 1) == "")
	check("a pin that never came on is sent again", w.look({ row(1) }, LATE) == "on:1")
	w.kv["needs_panes_v1:main"] = nil
	check("a failed release keeps its record", w.look({ row(1, true) }, LATE) == "off:1" and w.pin(1).want == "off")
	check("it is sent again while the pin is on", w.look({ row(1, true) }, LATE) == "off:1")
	check("and forgotten once a late look sees it off", w.look({ row(1) }, LATE) == "" and w.pin(1) == nil)
end
do
	local w = world(needing(1, 2))
	w.look({ row(1), row(2) })
	w.kv["needs_panes_v1:main"] = nil
	w.status, w.refused = 1, { ["2"] = true }
	w.look({ row(1, true), row(2, true) }, 1)
	check("one pane's failure does not hold back another's record", w.pin(1) == nil and w.pin(2) ~= nil)
end
do
	local w = world(needing(1))
	w.hold = true
	w.look({ row(1) })
	w.kv["needs_panes_v1:main"] = nil
	check("nothing is sent while a command runs", w.look({ row(1) }, 1) == "" and w.pin(1).want == "on")
	w.answer()
	check("the newest wish is sent after it", w.look({ row(1, true) }, 1) == "off:1")
	local late = w.answer
	Keep.claim(w.api)
	late()
	check("an answer from before a reload changes nothing", w.pin(1).want == "off")
	local broken = world(needing(1))
	broken.spawn_error = true
	check("a shell that cannot start does not stop later looks", not pcall(broken.look, { row(1) }))
	broken.spawn_error = false
	check("the pin is sent again", broken.look({ row(1) }, LATE) == "on:1")
end

-- The user's own pins.
do
	local w = world(needing(1))
	check("a pin the user set is not Simul's", w.look({ row(1, true) }, LATE) == "" and w.pin(1) == nil)
	w.kv["needs_panes_v1:main"] = nil
	check("and Simul does not take it off", w.look({ row(1, true) }, LATE) == "")
end
do
	local w = world(needing(1))
	w.look({ row(1) })
	check("a pin the user took off stays off", w.look({ row(1) }, 1) == "" and w.pin(1).declined == true)
	Keep.claim(w.api)
	check("also after a reload", w.look({ row(1) }, LATE) == "")
	w.kv["needs_panes_v1:main"] = nil
	check("until the card leaves Needs you", w.look({ row(1) }, LATE) == "" and w.pin(1) == nil)
	w.kv["needs_panes_v1:main"] = { ["1"] = true }
	check("the next time it is pinned", w.look({ row(1) }, LATE) == "on:1")
end

-- Reloads.
do
	local w = world(needing(1))
	w.hold = true
	w.look({ row(1) })
	Keep.claim(w.api)
	check("a reload before the answer: the pin is still Simul's", w.look({ row(1, true) }, LATE) == "" and w.pin(1) ~= nil)
	w.kv["needs_panes_v1:main"] = nil
	check("and Simul takes it off", w.look({ row(1, true) }, LATE) == "off:1")
end
do
	local w = world(needing(1))
	w.look({ row(1) })
	Keep.claim(w.api)
	check("a pin found off after a reload is set again, not declined", w.look({ row(1) }, LATE) == "on:1")
end

-- Windows and closed panes.
do
	local w = world(needing(1))
	w.look({ row(1) })
	check("a pane that left the window keeps its record", w.look({}, 1) == "" and w.pin(1).gone ~= nil)
	w.kv["needs_panes_v1:2"] = { ["1"] = true }
	check("its new window takes the pin over", w.look({ row(1, true) }, 3, "2") == "" and w.pin(1).window == "2" and w.pin(1).gone == nil)
	check("an older look at the old window changes nothing", w.look({ row(1, true) }, 2) == "" and w.pin(1).window == "2")
	w.kv["needs_panes_v1:2"] = nil
	check("the old window's stored panes do not hold it", w.look({ row(1, true) }, 4, "2") == "off:1" and w.argv[6] == "2")
end
do
	local w = world(needing(1))
	w.look({ row(1) })
	w.look({}, 1)
	w.files[PINS]["1"].gone -= Keep.GONE_S + 1
	Keep.claim(w.api)
	check("a closed pane is forgotten in time", w.look({}, LATE) == "" and w.pin(1) == nil)
end

-- What is left alone.
do
	local w = world(needing(1))
	local awake = { pane = 1, keep_awake = false, can_sleep = false }
	check("a pane that cannot sleep, as with Tern's hibernation off", w.look({ awake }) == "" and w.pin(1) == nil)
	check("until it can", w.look({ row(1) }, 1) == "on:1")
	check("a pin that is on goes with its card, also when the pane cannot sleep now", (function()
		w.kv["needs_panes_v1:main"] = nil
		return w.look({ { pane = 1, keep_awake = true, can_sleep = false } }, 2) == "off:1"
	end)())
end
do
	local old = world(needing(1, 2))
	check("a Tern without pins and an ended program", old.look({ { pane = 1 }, { pane = 2, keep_awake = false, can_sleep = true, exited = 0 } }) == "")
	local second = world(needing(1))
	second.owner = false
	check("a host that is not the primary does nothing", second.look({ row(1) }) == "" and second.files[PINS] == nil)
	local broken = world(needing(1))
	broken.kv_error = true
	check("a kv read that raises runs no command", not pcall(broken.look, { row(1) }) and #broken.sent == 0)
	local full = world(needing(1))
	full.api.fs.write = function() error("disk full") end
	check("a pin that cannot be recorded is not set", not pcall(full.look, { row(1) }) and #full.sent == 0)
end

-- A write that stops half way (a full disk) loses no pin.
do
	for _, failing in { PINS .. ".new", PINS } do
		local w = world(needing(1))
		w.look({ row(1) })
		w.kv["needs_panes_v1:main"] = { ["1"] = true, ["2"] = true }
		local write = w.api.fs.write
		w.api.fs.write = function(path, text)
			if path ~= failing then return write(path, text) end
			w.files[path] = "{half"
			error("disk full")
		end
		pcall(w.look, { row(1, true), row(2) }, 1)
		w.api.fs.write = write
		Keep.claim(w.api)
		w.kv["needs_panes_v1:main"] = nil
		local sent = w.look({ row(1, true), row(2) }, LATE)
		check("a pin survives a write of " .. failing .. " that stops half way", string.find(sent, "off:1", 1, true) ~= nil, sent)
	end
	local left = world(needing(1))
	left.files[PINS .. ".new"] = { ["7"] = { window = "", want = "on", at = 1 } }
	Keep.claim(left.api)
	check("a spare with no file beside it holds no pin", left.look({ row(7, true) }, 1) == "" and left.pin(7) == nil)
	left.look({ row(1) }, 2)
	check("and the next write clears it", left.files[PINS .. ".new"] == nil and left.pin(1) ~= nil)
	local w = world(needing(1))
	w.files[PINS] = "{half"
	Keep.claim(w.api)
	check("a file that does not decode is kept aside and said, not taken as no pins silently",
		w.files[PINS .. ".broken"] == "{half" and #w.warned == 1)
end

-- The unload.
do
	local w = world(needing(1, 2))
	w.look({ row(1), row(2) })
	w.look({ row(1, true), row(2) }, 1)
	w.argv = nil
	Keep.unload(w.rt, w.api, "/opt/tern", function() return true end)
	check("an unload hands over Simul's pins, not a declined one", #w.argv == 9 and w.argv[9] == ":1" and w.argv[7] == w.files[OWNER])
	check("from a folder that outlives the plugin's", w.opts.cwd == "/")
	Keep.claim(w.api)
	w.argv = nil
	Keep.unload(w.rt, w.api, "/opt/tern", function() return true end)
	check("a new primary hands over what it took over, before any look", w.argv ~= nil and w.argv[9] == ":1" and w.argv[7] == w.files[OWNER])
	w.argv = nil
	Keep.unload(w.rt, w.api, "/opt/tern", function() return false end)
	check("a host that lost the lease hands over nothing", w.argv == nil)
end

T.done()
