--!nonstrict
-- What a draw asks of a folder in an ovnfs checkout never goes to the mount itself (lib/mount_fs.luau).
local T = require("./helpers/check")
local check = T.check
local Move = require("../lib/v_move")
local Logo = require("../lib/logo_image")
local Files = require("../lib/logo_files")
local Auto = require("../lib/auto_logos")

local now, direct, timers, runs = 1000, {}, {}, {}
local files = { ["/u/work/app/.git"] = "dir" }
local function disk(path)
	if string.sub(path, 1, 13) == "/u/checkouts/" then table.insert(direct, path) end
	return files[path]
end
local tern = {
	fs = { exists = function(path) return disk(path) ~= nil end, read = function(path) return assert(disk(path), "absent") end },
	getenv = function(key) return if key == "HOME" then "/u" else nil end,
	now = function() return now end,
	runtime = { os = "macos" }, -- without /usr/bin/perl in `files`, lib/deadline.luau runs the plain command
	timer = function(ms, fn) table.insert(timers, { at = now + ms, fn = fn }) end,
	process = { run = function(argv, _, done) table.insert(runs, { argv = argv, done = done }) end },
	kv = { get = function() return nil end },
	json = { encode = function() return "" end, decode = function() return nil end },
}
for _, fn in { Move.root, Logo.ready, Logo.load } do getfenv(fn).tern = tern end
local function step(stalled)
	local due = timers
	timers = {}
	for _, t in due do if t.at <= now then t.fn() else table.insert(timers, t) end end
	local running = runs
	runs = {}
	for _, run in running do
		if run.argv[4] ~= "--" then table.insert(runs, run); continue end
		local out = {}
		for i = 5, #run.argv do
			local text = files[string.match(run.argv[i], "^%d+:(.*)$")]
			table.insert(out, if text then "f " .. #text .. " " .. #text .. "\n" .. text else "- 0 0\n")
		end
		run.done({ status = if stalled then 211 else 0, stdout = if stalled then "" else table.concat(out) })
	end
end

-- The project page's folder.
files["/u/checkouts/fix/.git"] = "gitdir: /u/.local/state/ovnfs/git/fix\n"
check("a folder on the disk has its root at once", Move.root(nil, "/u/work/app/src") == "/u/work/app")
check("a folder in an unread checkout has none", Move.root(nil, "/u/checkouts/fix/src") == nil)
step(true)
now += 6000
check("nor while the mount stands still", Move.root(nil, "/u/checkouts/fix/src") == nil)
for _ = 1, 3 do step(false); now += 2000 end
check("it has one after the answer", Move.root(nil, "/u/checkouts/fix/src") == "/u/checkouts/fix")
now += 60000
step(true)
check("and keeps it in the next stall", Move.root(nil, "/u/checkouts/fix/src") == "/u/checkouts/fix")
check("the mount itself was never asked", #direct == 0, table.concat(direct, " "))

-- A tap before the folder is known does nothing, and a plan still names each project.
check("a page action without a folder does nothing", Move.page_act({ ui = {} }, nil, nil, nil, "page-mv-open", "x") == nil)
do
	local Run = require("../lib/folder_move")
	local published
	local publish = Run.publish_projects
	Run.publish_projects = function(_, projects) published = projects end
	local list = { agents = {}, places = { { name = "cold", cwd = "/u/checkouts/cold" }, { name = "app", cwd = "/u/work/app" } } }
	pcall(Move.publish, { list = list, now = 0, ui = {} }, "owner", nil)
	Run.publish_projects = publish
	check("a move plan names a checkout that is not read yet", published and table.concat(published, " ") == "/u/checkouts/cold /u/work/app", published and table.concat(published, " "))
end
table.clear(direct)

-- A picture that is not ready is no missing picture.
local search = { found = { { "/u/checkouts/fix/logo.png" } }, blobs = {} }
local later = true
local function load(path) if later then return nil, true end; return "blob" end
check("the choices keep nothing for a picture that comes later", #(Files.choices(search, {}, nil, "/u", load)) == 0 and next(search.blobs) == nil)
local asked = 0
local many = { found = {}, blobs = {}, later = function() asked += 1 end }
for i = 1, 9 do many.found[i] = { "/u/checkouts/fix/" .. i .. ".png" } end
local _, waiting = Files.choices(many, {}, nil, "/u", load)
check("many of them ask for no draw at once, and the page says that it looks", asked == 0 and waiting == true)
later = false
check("and show it then", #(Files.choices(search, {}, nil, "/u", load)) == 1)

-- The search for a checkout's own logo reads its pictures only after an answer.
do
	table.clear(direct)
	now += 120000
	local ended = 0
	tern.plugin = { data = "/u/data" }
	tern.fs.write = function() end
	local state = Auto.new(tern, function() ended += 1 end)
	Auto.want(state, "/u/checkouts/other", "other")
	for _ = 1, 3 do step(true) end
	local find
	for _, run in runs do if run.argv[4] ~= "--" then find = run end end
	check("the search itself is a child", find ~= nil)
	if find then
		table.clear(runs)
		find.done({ status = 0, stdout = "/u/checkouts/other/logo.png\0" })
		for _ = 1, 40 do now += 1000; step(true) end
		check("in a stall it reads no picture and ends as a failed search", #direct == 0 and state.entries["/u/checkouts/other"].failed == true, table.concat(direct, " "))
	end
end
-- A search that ends just after a stall still reads its pictures.
do
	table.clear(direct)
	now += 120000
	local state = Auto.new(tern, function() end)
	Auto.want(state, "/u/checkouts/late", "late")
	for _ = 1, 20 do now += 1000; step(true) end
	local find
	for i = #runs, 1, -1 do if runs[i].argv[4] ~= "--" then find = table.remove(runs, i) end end
	find.done({ status = 0, stdout = "/u/checkouts/late/logo.png\0" })
	for _ = 1, 34 do now += 1000; step(false) end
	check("a stall that ends during the search costs no logo", #direct > 0, "no read")
end

-- A logo that shows stays until its file is read again, and an empty search does not wait for the mount.
do
	table.clear(direct)
	now += 120000
	getfenv(Auto.fill).tern = tern
	local cwd, logo = "/u/checkouts/shown", "/u/checkouts/shown/logo.svg"
	files[logo] = '<svg viewBox="0 0 8 8"></svg>'
	local draws, made = 0, 0
	local function reads() local n = 0; for _, path in direct do if path == logo then n += 1 end end; return n end
	local cx = { render = function() draws += 1 end, blob = function() made += 1; return "blob" .. made end }
	local state = Auto.new(tern, function() end)
	state.entries[cwd] = { path = logo, at = os.time() }
	local roster = { logo_blobs = {}, auto_logos = state, cx = cx, list = nil }
	local function draw()
		local _, closed = Auto.fill(roster, cx, { settings = {}, recent_closed = { rows = { { cwd = cwd } } } }, {})
		return closed[cwd]
	end
	check("an unread logo is absent at first", draw() == nil)
	for _ = 1, 40 do now += 1000; step(false); if draw() then break end end
	check("and shows after the answer", draw() == "blob1", tostring(draw()))
	now += 60000
	state.stale[logo] = true
	check("a file that may be new keeps its image while it waits", draw() == "blob1" and reads() == 1)
	for _ = 1, 40 do now += 1000; step(false); draw(); if reads() > 1 then break end end
	local new = draw()
	check("and is read once more", new ~= nil and new ~= "blob1" and draw() == new and reads() == 2, tostring(reads()))

	Auto.want(state, "/u/checkouts/none", "none")
	for _ = 1, 3 do now += 1000; step(true) end
	for i = #runs, 1, -1 do if runs[i].argv[4] ~= "--" then table.remove(runs, i).done({ status = -1, stdout = "" }) end end
	check("a search without a result ends at once in a stall", state.entries["/u/checkouts/none"].failed == true and state.queued["/u/checkouts/none"] == nil)
end
T.done()
