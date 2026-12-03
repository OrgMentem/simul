--!nonstrict
-- The Mac's layout over a plugin reload while the iPhone holds the pane. A
-- reload starts the block again at the pane's current size, the phone's 45
-- columns, and the Mac drew the two stacks (`pw-1100 pw-900`) until it
-- reported its own size again (user, 2026-12-03: "sometimes when i use
-- simul on ios, on my mac it shifts the working lane under the needs you
-- lane"). The block saves the Mac's size, and the reload keeps it.
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok desk size: " .. name)
end

local function client(cols, rows)
	local cx = table.clone(H.cx)
	cx.cols, cx.rows = cols, rows
	return cx
end

-- The class of the roster's root as the given client's render draws it.
local function root_class(R, roster, cx)
	local scene = table.clone(sample.list)
	scene.at = os.time()
	R.adopt(roster, scene, os.time())
	local app = Fake.by_key(H.block.view(roster, cx).main, "app")
	return if app ~= nil then app.p.class or "" else ""
end

local function panes(class)
	return string.find(class, "pw-", 1, true) ~= nil
end

function Cases.run(R)
	local mac, phone = client(217, 60), client(45, 48)

	local roster = H.block.init(mac, {}, nil)
	check("a full Mac tab draws no pane classes", not panes(root_class(R, roster, mac)))

	local reloaded = H.block.init(phone, {}, H.block.save(roster))
	local class = root_class(R, reloaded, phone)
	check("a reload while the phone holds the pane keeps the Mac's layout", not panes(class), class)
	check("the phone in hand keeps its Return key", reloaded.ui.return_touch == true)

	-- 125 columns is the 1100 px stacks alone: the phone's 45 add `pw-900`.
	local split = client(125, 60)
	H.block.resize(reloaded, split.cols, split.rows, split)
	local drawn = root_class(R, reloaded, split)
	check("the Mac in a split draws the two stacks", string.find(drawn, " pw-1100", 1, true) ~= nil and not string.find(drawn, "pw-900", 1, true), drawn)
	local again = H.block.init(phone, {}, H.block.save(reloaded))
	local kept = root_class(R, again, phone)
	check("a reload keeps the Mac's split too", string.find(kept, " pw-1100", 1, true) ~= nil and not string.find(kept, "pw-900", 1, true), kept)
end

return Cases
