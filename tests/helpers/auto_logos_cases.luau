--!nonstrict
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local Auto = require("../../lib/auto_logos")
local Closed = require("../../lib/v_recent_closed")
local sample = require("../samples/model")
local Cases = {}

local function check(message, condition)
	assert(condition, message)
	print("ok auto logos: " .. message)
end

function Cases.run(R)
	local function svg(text) return '<svg viewBox="0 0 8 8">' .. text .. "</svg>" end
	for _, path in { "/w/web/logo.svg", "/w/picked/logo.svg", "/w/plain/logo.svg", "/old/web/logo.svg", "/w/acme/acme/logo.svg", "/art/mine.svg" } do
		H.files[path] = svg(path)
	end
	H.cx.blob = function(_, bytes) return "blob:" .. string.match(bytes, "0 8 8\">(.*)</svg>") end
	-- find answers with the images that the folder holds, itself.
	local searched = {}
	H.tern.process.run = function(argv, _, done)
		if argv[1] ~= "/usr/bin/find" then return done and done({ status = 0, stdout = "", stderr = "" }) end
		table.insert(searched, argv[3])
		local path = argv[3] .. "/logo.svg"
		done({ status = 0, stdout = if H.files[path] then path .. "\0" else "", stderr = "" })
	end
	local function settle()
		for _ = 1, 100 do
			local timers = H.timers
			H.timers = {}
			local ran = false
			for _, timer in timers do
				if timer.ms == 0 then ran = true; timer.fn() else table.insert(H.timers, timer) end
			end
			if not ran then return end
		end
		error("the timers never end")
	end

	local list = table.clone(sample.list)
	list.at, list.agents, list.crews, list.background, list.focus = os.time(), {}, nil, nil, nil
	list.places = { { name = "web", cwd = "/w/web" }, { name = "picked", cwd = "/w/picked" }, { name = "plain", cwd = "/w/plain" },
		{ name = "bare", cwd = "/w/bare" }, { name = "acme", cwd = "/w/acme/acme" }, { name = "home", cwd = "/test" } }
	H.values.settings = { logos = { picked = "/art/mine.svg" }, mark_kinds = { picked = "file", plain = "initial" } }
	local roster = R.init(H.cx, nil)
	R.sync(roster)
	R.adopt(roster, list, os.time())
	local draws = 0
	H.cx.render = function() draws += 1 end
	local rows = {}
	for i, cwd in { "/w/web", "/old/web", "/w/acme", "/gone/none" } do
		rows[i] = { id = i, file = "/s/" .. i, cwd = cwd, title = "T" .. i, at = os.time() }
	end
	local function draw()
		H.block.view(roster, H.cx)
		local ctx = R.ctx(roster)
		ctx.recent_closed = { rows = rows, open = true, all = true }
		ctx.logos = { picked = "blob:/art/mine.svg" }
		ctx.found_logos, ctx.closed_logos = Auto.fill(roster, H.cx, ctx, ctx.logos)
		return ctx
	end
	draw()
	settle()
	for _ = 1, 4 do draw(); settle() end -- a render sends four files at most
	local ctx = draw()
	check("a project shows the logo in its folder, and one without a logo none", ctx.logos.web == "blob:/w/web/logo.svg" and ctx.logos.bare == nil
		and ctx.found_logos.web == "/w/web/logo.svg")
	check("a chosen image stays, and a chosen initial too; neither folder is searched", ctx.logos.picked == "blob:/art/mine.svg" and ctx.logos.plain == nil
		and table.find(searched, "/w/picked") == nil and table.find(searched, "/w/plain") == nil)
	check("the home folder is not searched", table.find(searched, "/test") == nil)
	local once = #searched
	draws = 0
	for _ = 1, 5 do draw(); settle() end
	check("more renders search nothing and ask for no render", #searched == once and draws == 0)

	local function image(i)
		local tile = Fake.find(Closed.nodes(ctx, "idle")[i + 1], function(n) return n.k == "image" end)
		return if tile then tile.p.blob else nil
	end
	check("a closed session shows the logo in its folder", image(1) == "blob:/w/web/logo.svg")
	check("one in another folder of the same name shows its own", image(2) == "blob:/old/web/logo.svg")
	check("one whose folder holds a project of the same name does not take that logo", image(3) == nil and ctx.logos.acme == "blob:/w/acme/acme/logo.svg")
	check("one without a logo shows its letter", image(4) == nil)

	-- The logo goes while its search fails: one search, then an hour of rest.
	H.files["/w/web/logo.svg"] = nil
	H.tern.process.run = function(argv, _, done)
		if argv[1] == "/usr/bin/find" then table.insert(searched, argv[3]) end
		if done then done({ status = -1, stdout = "", stderr = "" }) end
	end
	Auto.again(roster.auto_logos, "web")
	for _ = 1, 10 do draw(); settle() end
	check("a logo that has gone and a search that fails do not search for ever", #searched == once + 1 and draw().logos.web == nil)
end

return Cases
