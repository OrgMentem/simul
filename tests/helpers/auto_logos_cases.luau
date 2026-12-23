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

	-- Which logos get a ground of Tern's: the measured pixels say so.
	local LogoImage = require("../../lib/logo_image")
	local function png(name) return "\137PNG\r\n\26\n\0\0\0\13IHDR" .. string.pack(">I4I4", 48, 48) .. "\8\6\0\0\0crc4\0\0\0\8IDAT" .. name .. "\0\0\0\0IEND\174\66\96\130" end
	local FOLDER = "/tmp/focus-test-data/logo-pixels"
	local made_folder = false
	H.tern.fs.mkdir = function(path) made_folder = made_folder or path == FOLDER end
	H.tern.fs.write = function(path, bytes) assert(made_folder); H.files[path] = bytes end
	local function pixels(b, g, red)
		return "BM" .. string.pack("<I4I4I4I4i4i4I2I2", 554, 0, 154, 140, 10, -10, 1, 32) .. string.rep("\0", 124)
			.. string.rep(string.char(b, g, red, 255), 30) .. string.rep("\0\0\0\0", 70)
	end
	H.files["/art/red.png"], H.files["/art/black.png"], H.files["/art/copy.png"] = png("redredre"), png("blackbla"), png("blackbla")
	H.files["/art/black.svg"], H.files["/art/odd.png"] = svg("blacksvg"), png("oddoddod")
	H.cx.blob = function(_, bytes, mime)
		if mime == "image/svg+xml" and string.find(bytes, "prefers-color-scheme", 1, true) then return "plain svg" end
		return if mime == "image/svg+xml" then "ground " .. #bytes else "plain " .. string.sub(bytes, -20, -13)
	end
	local other_sent, other_draws = {}, 0
	local other_pane = { blob = function(_, bytes, mime)
		local id = H.cx.blob(nil, bytes, mime)
		other_sent[id] = true
		return id
	end, render = function() other_draws += 1 end }
	local closed = false
	local closed_pane = { blob = function(_, bytes, mime)
		if closed then error("closed") end
		return H.cx.blob(nil, bytes, mime)
	end, render = function() error("closed") end }
	local measured, running = {}, 0
	local finish = nil
	H.tern.process.run = function(argv, _, done)
		local bytes, to = H.files[argv[7]], argv[#argv]
		assert(argv[1] == "/usr/bin/sips" and running == 0 and to ~= argv[7] and string.sub(to, 1, #FOLDER + 1) == FOLDER .. "/")
		table.insert(measured, to)
		running += 1
		finish = function()
			running -= 1
			if not string.find(bytes, "oddoddod", 1, true) then
				H.files[to] = if string.find(bytes, "redredre", 1, true) then pixels(46, 74, 214) else pixels(10, 10, 10)
			end
			done({ status = 0, stdout = "", stderr = "" })
		end
	end
	draws = 0
	local function load(path) return LogoImage.load(H.cx, path, "/test") end
	local red, black, copy, drawing, odd = load("/art/red.png"), load("/art/black.png"), load("/art/copy.png"), load("/art/black.svg"), load("/art/odd.png")
	LogoImage.load(closed_pane, "/art/black.png", "/test")
	closed = true
	LogoImage.load(other_pane, "/art/black.png", "/test")
	H.files["/art/black.png"] = png("redredre") -- the file changes while its logo waits
	check("at first each logo shows as its file is", LogoImage.shown(red) == "plain redredre" and LogoImage.shown(black) == "plain blackbla" and drawing == "plain svg")
	for _ = 1, 6 do
		settle()
		if finish then local now = finish; finish = nil; now() end
	end
	settle()
	check("each picture is measured once, one at a time, and leaves no file", #measured == 4 and black == copy and (function()
		local names = {}
		for _, path in measured do
			if names[path] or H.files[path] or H.files[(string.gsub(path, "bmp$", "png"))] then return false end
			names[path] = true
		end
		return true
	end)())
	check("every pane that shows it gets the one with the ground and draws again", other_sent[LogoImage.shown(black)] == true and other_draws == 1)
	check("a red logo keeps its look", LogoImage.shown(red) == red)
	check("a black PNG and a black SVG get a ground, in a new render each", string.find(LogoImage.shown(black), "^ground") ~= nil
		and string.find(LogoImage.shown(drawing), "^ground") ~= nil and draws == 2)
	check("a PNG that cannot be measured stays as it is", LogoImage.shown(odd) == odd)
	local tile = require("../../lib/ui").logo(black)
	check("tiles draw the one with the ground", tile.c[1].p.blob == LogoImage.shown(black) and tile.c[1].p.blob ~= black)
	H.files["/art/black.png"] = png("blackbla")
	load("/art/black.png")
	settle()
	check("a second block measures nothing again", #measured == 4)
	local write = H.tern.fs.write
	H.files["/art/late.png"], H.files["/art/redredre.svg"] = png("latelate"), svg("redredre")
	H.tern.fs.write = function() error("no room") end
	local plain_blob = H.cx.blob
	H.cx.blob = function(_, bytes, mime)
		return if string.find(bytes, "redredre", 1, true) and mime == "image/svg+xml" then "red " .. #bytes else plain_blob(nil, bytes, mime)
	end
	local late = load("/art/late.png")
	settle()
	local vivid = load("/art/redredre.svg")
	settle()
	check("an SVG that cannot be measured is left to Tern", LogoImage.shown(vivid) ~= vivid)
	check("a logo whose copy cannot be written stays as it is", #measured == 4 and LogoImage.shown(late) == late)
	H.tern.fs.write = write
	load("/art/late.png")
	settle()
	finish()
	settle()
	check("a later load measures it", #measured == 5 and LogoImage.shown(late) ~= late)
	draws = 0
	load("/art/redredre.svg")
	settle()
	finish()
	settle()
	check("and takes the ground from a red SVG again, in a new render", #measured == 6 and LogoImage.shown(vivid) == vivid and draws == 1)
	H.tern.runtime.os = "linux"
	H.files["/art/new.svg"], H.files["/art/new.png"] = svg("another"), png("newnewne")
	H.cx.blob = function(_, bytes, mime) return (if string.find(bytes, "prefers", 1, true) then "p" else "g") .. mime .. #bytes end
	local other, raster = load("/art/new.svg"), load("/art/new.png")
	settle()
	check("without the tool Tern's own rule holds for an SVG, and a PNG stays as it is", #measured == 6
		and LogoImage.shown(other) ~= other and LogoImage.shown(raster) == raster)
	H.tern.runtime.os = "macos"
end

return Cases
