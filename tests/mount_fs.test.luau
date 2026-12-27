--!nonstrict
-- lib/mount_fs.luau: file questions about the ovnfs mount never wait.
local MountFs = require("../lib/mount_fs")
local T = require("./helpers/check")
local check = T.check

local function world(env)
	local w = { now = 1000, disk = {}, direct = {}, timers = {}, runs = {}, files = {} }
	local api = {
		fs = {
			exists = function(path) table.insert(w.direct, path); return w.files[path] ~= nil end,
			read = function(path) table.insert(w.direct, path); return assert(path ~= w.unreadable and w.files[path], "absent") end,
			write = function(path, text) w.files[path] = text end,
		},
		getenv = function(key) return (env or { HOME = "/u" })[key] end,
		now = function() return w.now end,
		runtime = { os = "windows" }, -- the plain command, without lib/deadline.luau's wrapper
		timer = function(ms, fn) table.insert(w.timers, { at = w.now + ms, fn = fn }) end,
		process = { run = function(argv, opts, done) table.insert(w.runs, { argv = argv, opts = opts, done = done }) end },
	}
	w.fs = MountFs.of(api)
	check("one wrapper for each fs", MountFs.of(api) == w.fs)
	-- Runs the timers that are due.
	function w.tick()
		local due = w.timers
		w.timers = {}
		for _, t in due do if t.at <= w.now then t.fn() else table.insert(w.timers, t) end end
	end
	-- Answers the oldest child from `files`, the first `n` questions only.
	function w.answer(n)
		local run = table.remove(w.runs, 1)
		local out, asked = {}, {}
		for i = 5, #run.argv do
			local limit, path = string.match(run.argv[i], "^(%d+):(.*)$")
			table.insert(asked, path)
			if n and #asked > n then continue end
			local text = w.files[path]
			if text == nil then table.insert(out, "- 0 0\n")
			elseif text == "?" then table.insert(out, "? 0 0\n")
			else
				local given = if #text <= tonumber(limit) then text else ""
				table.insert(out, "f " .. #text .. " " .. #given .. "\n" .. given)
			end
		end
		run.done({ status = if n then 211 else 0, stdout = table.concat(out) })
		return asked
	end
	return w
end

do
	local w = world()
	w.files["/u/work/a"], w.files["/u/checkouts/fix/.git"] = "x", "gitdir: g\n"
	check("a path outside the mount goes to the disk", w.fs.exists("/u/work/a") and w.fs.read("/u/work/a") == "x"
		and not w.fs.exists("/u/checkouts-2/a") and #w.direct == 3 and w.fs.misses == 0)
	w.fs.write("/u/work/b", "y")
	check("other functions are the disk's", w.files["/u/work/b"] == "y")
	table.clear(w.direct)
	check("the first question has no answer, and says so", not w.fs.exists("/u/checkouts/fix/.git") and w.fs.misses == 1)
	check("a read without an answer fails and says so", not pcall(w.fs.read, "/u/checkouts/fix/.git", 1024) and w.fs.misses == 2)
	w.fs.exists("/u/checkouts/fix/src/.git")
	local told = 0
	local function tell() told += 1 end
	w.fs.wait(tell); w.fs.wait(tell)
	w.tick()
	check("the questions of one poll go to one child, with a limit, outside the mount",
		#w.runs == 1 and #w.runs[1].argv == 6 and w.runs[1].opts.timeout_ms == MountFs.READ_MS and w.runs[1].opts.cwd == "/")
	w.answer()
	local before = w.fs.misses
	check("the answers", w.fs.exists("/u/checkouts/fix/.git") and w.fs.read("/u/checkouts/fix/.git", 1024) == "gitdir: g\n"
		and not w.fs.exists("/u/checkouts/fix/src/.git") and w.fs.misses == before)
	check("a file over the reader's limit is an error, not a miss", not pcall(w.fs.read, "/u/checkouts/fix/.git", 4) and w.fs.misses == before)
	check("who waited is told once", told == 1)
	w.tick()
	check("a fresh answer starts no child", #w.runs == 0)
	-- A stall: the last answers stay, and the children become rare.
	local children = 0
	for _ = 1, 300 do
		w.now += 1000
		assert(w.fs.exists("/u/checkouts/fix/.git") and w.fs.read("/u/checkouts/fix/.git", 1024) == "gitdir: g\n")
		w.tick()
		if #w.runs > 0 then children += 1; w.answer(0) end
	end
	check("a stall of 5 minutes keeps the answers", w.fs.misses == before)
	check("and starts few children", children >= 4 and children <= 12, tostring(children))
	-- The mount answers again, and the file has gone meanwhile.
	w.files["/u/checkouts/fix/.git"] = nil
	for _ = 1, 61 do
		w.now += 1000
		w.fs.exists("/u/checkouts/fix/.git")
		w.tick()
		if #w.runs > 0 then w.answer() end
	end
	check("within a minute of the end, a folder that went away is gone", not w.fs.exists("/u/checkouts/fix/.git") and w.fs.misses == before)
	check("no question went to the disk", #w.direct == 0)
end

do
	-- Pauses do not pile up timers, and a checkout can come back.
	local w = world()
	local most, news = 0, 0
	w.fs.news = function() news += 1 end
	for _ = 1, 600 do
		w.now += 1000
		for i = 1, 5 do w.fs.exists("/u/checkouts/fix/" .. i) end
		w.tick()
		if #w.runs > 0 then w.answer(0) end
		most = math.max(most, #w.timers)
	end
	check("a stall keeps few timers", most <= 2 and news == 0, tostring(most))
	for _ = 1, 40 do w.now += 1000; w.fs.exists("/u/checkouts/fix/."); w.tick(); if #w.runs > 0 then w.answer() end end
	check("the first answers are news", news >= 1 and news <= 3, tostring(news))
	local before = w.fs.misses
	check("the folder is gone", not w.fs.exists("/u/checkouts/fix/.") and w.fs.misses == before)
	w.files["/u/checkouts/fix/."] = ""
	for _ = 1, 3 do w.now += 1000; w.fs.exists("/u/checkouts/fix/."); w.tick(); if #w.runs > 0 then w.answer() end end
	check("and is back within 3 s", w.fs.exists("/u/checkouts/fix/."))
	w.fs.exists("/u/checkouts/late/.")
	w.fs.exists("/u/checkouts/late/.git")
	w.tick()
	w.answer()
	w.now += MountFs.GONE_MS + 1
	before = w.fs.misses
	check("an old 'not there' that nobody asked again is no answer", not w.fs.exists("/u/checkouts/late/.") and w.fs.misses == before + 1)
	check("but one about .git in a subfolder stays, so an idle page keeps its folder", not w.fs.exists("/u/checkouts/late/.git") and w.fs.misses == before + 1)
	w.fs.forget_checkout("/u/checkouts/fix/src/deep")
	before = w.fs.misses
	check("a checkout starts again", not w.fs.exists("/u/checkouts/fix/.") and w.fs.misses == before + 1)
end

do
	-- One path that hangs or fails does not cost the others their answer.
	local w = world()
	w.files["/u/checkouts/b"], w.files["/u/checkouts/c"], w.files["/u/checkouts/d"] = "b", "?", "d"
	for _, name in { "a", "b", "c", "d" } do w.fs.exists("/u/checkouts/" .. name) end
	w.tick()
	w.answer(0)
	local asked
	for _ = 1, 6 do w.now += 1000; w.tick(); if #w.runs > 0 then asked = w.answer(); break end end
	check("a path that stopped a child goes last", asked and asked[#asked] == "/u/checkouts/a", asked and table.concat(asked, " "))
	local before = w.fs.misses
	check("the others have their answer", w.fs.exists("/u/checkouts/b") and w.fs.exists("/u/checkouts/d") and w.fs.misses == before)
	check("an error is no answer", not w.fs.exists("/u/checkouts/c") and w.fs.misses == before + 1)
	w.tick()
	check("and is not asked again at once", #w.runs == 0)
end

do
	local w = world()
	w.files["/u/checkouts/fix/k"] = string.rep("k", 100)
	w.fs.exists("/u/checkouts/fix/k")
	w.tick()
	pcall(w.fs.read, "/u/checkouts/fix/k", 1000)
	w.answer()
	pcall(w.fs.read, "/u/checkouts/fix/k", 1000)
	w.tick()
	w.answer()
	check("content asked for while a child runs comes with the next one", w.fs.read("/u/checkouts/fix/k", 1000) == w.files["/u/checkouts/fix/k"])
	w.fs.forget("/u/checkouts/fix")
	local before = w.fs.misses
	check("a checkout name with another source starts again", not w.fs.exists("/u/checkouts/fix/k") and w.fs.misses == before + 1)
	w = world({ HOME = "/u", OVNFS_MOUNT = "/mnt/co" })
	w.fs.exists("/mnt/co/a"); w.fs.exists("/u/checkouts/a")
	check("OVNFS_MOUNT names the mount", w.fs.misses == 1 and #w.direct == 1)
	w = world({})
	check("without a home nothing is the mount", not w.fs.exists("/u/checkouts/a") and w.fs.misses == 0)
end

do
	-- A slow mount: each child answers a few paths only, and every path gets its turn.
	local w = world()
	for i = 1, 1000 do w.files["/u/checkouts/n" .. i] = "x" end
	local rounds, open = 0, 1000
	while open > 0 and rounds < 200 do
		rounds += 1
		w.now += 1000
		open = 0
		for i = 1, 1000 do if not w.fs.exists("/u/checkouts/n" .. i) then open += 1 end end
		w.tick()
		if #w.runs > 0 then w.answer(70) end
	end
	check("a slow mount answers every path in the end", open == 0 and rounds < 40, open .. " open after " .. rounds)
end

do
	-- Who waits is told and asks again, although the first answer was an error.
	local w = world()
	w.files["/u/checkouts/e"] = "?"
	local seen = nil
	local function look()
		local misses = w.fs.misses
		seen = w.fs.exists("/u/checkouts/e")
		if w.fs.misses ~= misses then seen = nil; w.fs.wait(look) end
	end
	look()
	w.tick()
	w.answer()
	w.files["/u/checkouts/e"] = "x"
	for _ = 1, 10 do w.now += 1000; w.tick(); if #w.runs > 0 then w.answer() end end
	check("a wait ends without another question", seen == true)
end

do
	local w = world()
	check("the checkout that holds a path", w.fs.checkout("/u/checkouts/fix/src/a") == "fix" and w.fs.checkout("/u/checkouts/fix") == "fix"
		and (w.fs.checkout("/u/checkouts")) == nil and w.fs.checkout("/u/work") == nil)
	w.files["/u/checkouts/fix/.git"] = "gitdir: g\n"
	w.fs.exists("/u/checkouts/fix/.git")
	w.tick()
	w.answer()
	check("one child gives .git and its text", w.fs.read("/u/checkouts/fix/.git", 1024) == "gitdir: g\n")
	w.fs.exists("/u/checkouts/old")
	w.now += MountFs.KEEP_MS + 1
	w.fs.exists("/u/checkouts/fix/.git")
	w.tick()
	check("a path that nobody needs any more is not asked", #w.runs == 1 and #w.runs[1].argv == 5)
	check("the reader runs without the user's Perl settings", w.runs[1].opts.env.PERL5LIB == "" and w.runs[1].opts.env.PERL_UNICODE == "0")
end

do
	-- Before the first good read of ovnfs's list, no answer about a checkout is final. Runs first: the list is kept for the VM.
	local w = world()
	w.unreadable = "/u/.local/state/ovnfs/state.json"
	w.files[w.unreadable], w.files["/u/checkouts/fix/.git"] = "{}", "gitdir: g\n"
	w.fs.exists("/u/checkouts/fix/.git")
	w.tick()
	w.answer()
	local name, home, sure = w.fs.repo("/u/checkouts/fix", require("../lib/simul").repo)
	check("without ovnfs's list a checkout's project is not known", name == "fix" and home == nil and sure == false, tostring(sure))
end

do
	-- A project's name, with the real `repo`, below a home folder that is a repository itself.
	local repo = require("../lib/simul").repo
	local w = world()
	w.files["/u/.git"] = "dir"
	local function look(cwd)
		local name, home, sure, lasting = w.fs.repo(cwd, repo)
		return name .. " " .. tostring(home) .. " " .. tostring(sure) .. " " .. tostring(lasting)
	end
	local function answer() w.tick(); while #w.runs > 0 do w.answer(); w.tick() end end
	-- Somebody asked before the checkout was there.
	w.fs.exists("/u/checkouts/fix/.git")
	answer()
	w.files["/u/checkouts/fix/.git"] = "gitdir: /u/.local/state/ovnfs/git/fix\n"
	check("an unread checkout: its name stands in", look("/u/checkouts/fix/pkg") == "fix nil false false", look("/u/checkouts/fix/pkg"))
	answer()
	check("an old 'not there' names the repository above, and nobody keeps it", look("/u/checkouts/fix/pkg") == "u nil true false", look("/u/checkouts/fix/pkg"))
	w.now += MountFs.FRESH_MS + 1
	look("/u/checkouts/fix/pkg")
	answer()
	check("a checkout that ovnfs does not list has its own name, and nobody keeps it", look("/u/checkouts/fix/pkg") == "fix nil true false", look("/u/checkouts/fix/pkg"))
	w.files["/u/checkouts/linked/.git"] = "gitdir: /u/work/app/.git/worktrees/linked\n"
	w.files["/u/work/app/src/."] = "dir"
	look("/u/checkouts/linked/src")
	answer()
	check("a linked worktree has its main checkout", look("/u/checkouts/linked/src") == "app /u/work/app/src true false", look("/u/checkouts/linked/src"))
	w.files["/u/work/app/.git"] = "dir"
	check("outside the mount every answer is kept", look("/u/work/app/src") == "app nil true true" and look("/u/none") == "u nil true true", look("/u/none"))
end

do
	local w = world()
	local cwd = "/u/wt/topic/src/branch/only"
	w.files["/u/wt/topic/.git"] = "gitdir: /u/work/app/.git/worktrees/topic\n"
	w.files["/u/work/app/."], w.files["/u/work/app/src/."] = "dir", "dir"
	w.files["/u/work/app/src/branch"] = "file"
	local name, home, sure = w.fs.repo(cwd, require("../lib/simul").repo)
	local agent = { project = name, cwd = cwd, home = home, lane = "idle", session_file = "topic.jsonl" }
	local card = require("../lib/model").projects({ agents = { agent } }, 1)[1]
	check("New agent in a direct worktree uses the nearest existing main folder",
		sure and card.name == "app" and card.cwd == "/u/work/app/src")
	local closed = {}
	require("../lib/recent_closed").land(closed, nil, 1, card.agents[1], "sent", 1)
	check("Resume keeps the branch-only folder", closed["topic.jsonl"].cwd == cwd)
end

do
	-- An ovnfs checkout is the project of the folder it was opened on.
	local repo = require("../lib/simul").repo
	local w = world()
	local function state(source)
		w.files["/u/.local/state/ovnfs/state.json"] = '{"bases":[{"id":"b","dir":"' .. source .. '"}],"checkouts":[{"name":"so-1","base":"b"}]}'
	end
	local function look(cwd)
		local name, home, sure, lasting = w.fs.repo(cwd, repo)
		return name .. " " .. tostring(home) .. " " .. tostring(sure) .. " " .. tostring(lasting)
	end
	w.files["/u/work/www"], w.files["/u/work/www/.git"], w.files["/u/work/notes"] = "dir", "dir", "dir"
	w.files["/u/work/www/src/."], w.files["/u/work/www/assets"] = "dir", "a file here, a folder in the checkout"
	w.files["/u/wt/www-fix"], w.files["/u/wt/www-fix/.git"] = "dir", "gitdir: /u/work/www/.git/worktrees/www-fix\n"
	state("/u/work/www")
	check("a checkout is its source's project, at once", look("/u/checkouts/so-1") == "www /u/work/www true false"
		and look("/u/checkouts/so-1/src") == "www /u/work/www/src true false" and #w.timers == 0, look("/u/checkouts/so-1/src"))
	check("a folder that only the checkout has stands for the source folder", look("/u/checkouts/so-1/new/dir") == "www /u/work/www true false", look("/u/checkouts/so-1/new/dir"))
	check("a file in the source's place is no folder", look("/u/checkouts/so-1/assets") == "www /u/work/www true false", look("/u/checkouts/so-1/assets"))
	local read = w.files["/u/.local/state/ovnfs/state.json"]
	w.unreadable = "/u/.local/state/ovnfs/state.json"
	w.now += MountFs.SOURCES_MS
	check("a state that cannot be read now keeps the card, but nothing is sure", look("/u/checkouts/so-1") == "www /u/work/www false false", look("/u/checkouts/so-1"))
	w.unreadable, w.files["/u/.local/state/ovnfs/state.json"] = nil, read
	state("/u/wt/www-fix")
	w.files["/u/wt/www-fix/src/."] = "dir"
	w.now += MountFs.SOURCES_MS
	check("a checkout of a linked worktree is the main checkout's project", look("/u/checkouts/so-1/src") == "www /u/work/www/src true false", look("/u/checkouts/so-1/src"))
	w.files["/u/wt/www-fix/branch/only/."], w.files["/u/work/www/."] = "dir", "dir"
	check("a folder that the main checkout lacks stands for the nearest one it has", look("/u/checkouts/so-1/branch/only") == "www /u/work/www true false",
		look("/u/checkouts/so-1/branch/only"))
	state("/u/work/notes")
	w.fs.forget_checkout("/u/checkouts/so-1")
	check("a name that comes back has its new source, also without Git", look("/u/checkouts/so-1") == "notes /u/work/notes true false", look("/u/checkouts/so-1"))
	w.files["/u/work/notes"] = nil
	check("a checkout whose source is gone is not guessed", look("/u/checkouts/so-1") == "so-1 nil false false", look("/u/checkouts/so-1"))
	local list = w.fs.checkouts()
	check("the project scan gets the mount and the sources", list.mounts[1] == "/u/checkouts" and list.sources["so-1"] == "/u/work/notes")
end

do
	-- A picture in a checkout is read directly, but only just after the mount answered.
	local w = world()
	local path, drawn = "/u/checkouts/fix/logo.png", 0
	local function draw() drawn += 1 end
	check("outside the mount a file is always ready", w.fs.ready("/u/work/logo.png", draw) and #w.timers == 0)
	check("a picture waits for the first answer", not w.fs.ready(path, draw) and not w.fs.ready(path, draw))
	w.tick()
	w.answer()
	check("then it is ready, with one more draw", w.fs.ready(path, draw) and drawn == 1)
	w.now += MountFs.FRESH_MS + 1
	check("an old answer is not enough", not w.fs.ready(path, draw))
	local most = 0
	for _ = 1, 300 do
		w.now += 1000
		assert(not w.fs.ready(path, draw), "ready in a stall")
		w.tick()
		if #w.runs > 0 then w.answer(0) end
		most = math.max(most, #w.timers)
	end
	check("a stall keeps few timers and draws nothing", most <= 2 and drawn == 1, most .. " " .. drawn)
	local ready_then = false
	for _ = 1, 31 do
		w.now += 1000
		w.tick()
		if #w.runs > 0 then w.answer(); ready_then = drawn == 2 and w.fs.ready(path, draw) end
	end
	check("and draws once it ends", drawn == 2 and ready_then, tostring(drawn))
end

do
	-- An error for a picture that had an answer: no child and no draw for each frame.
	local w = world()
	local path, draws, children = "/u/checkouts/fix/logo.png", 0, 0
	w.files[path] = "png"
	w.fs.ready(path)
	w.tick()
	w.answer()
	w.files[path] = "?"
	w.now += MountFs.FRESH_MS + 1
	local function draw() draws += 1; w.fs.ready(path, draw) end
	w.fs.ready(path, draw)
	for _ = 1, 600 do w.now += 16; w.tick(); if #w.runs > 0 then children += 1; w.answer() end end
	check("an error keeps its wait", children <= 3 and draws <= 3, children .. " " .. draws)
end

do
	-- Tern stopped the hook that planned or ran a child: the questions still get their answer.
	local w = world()
	w.files["/u/checkouts/a"], w.files["/u/checkouts/b"] = "a", "b"
	w.fs.exists("/u/checkouts/a")
	table.clear(w.timers)
	w.now += MountFs.LOST_MS + 1
	w.fs.exists("/u/checkouts/a")
	w.tick()
	check("a lost timer is planned again", #w.runs == 1)
	table.clear(w.runs)
	w.now += MountFs.LOST_MS + 1
	w.fs.exists("/u/checkouts/a")
	w.tick()
	check("a lost child is started again", #w.runs == 1)
	w.answer()
	check("and answers", w.fs.exists("/u/checkouts/a"))
end

check("half an answer is none", #MountFs.answers("- 0 0\nf 5 5\nab") == 1 and #MountFs.answers("f 2 2\nab- 0") == 1)
T.done()
