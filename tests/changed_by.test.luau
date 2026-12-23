--!nonstrict
-- Run with: luau tests/changed_by.test.luau
local ChangedBy = require("../lib/changed_by")
local T = require("./helpers/check")
local check = T.check

-- The badge of a changed file.
check("a tag is the badge", ChangedBy.badge("RELOAD: Improve the reload", 1) == "RELOAD")
check("a long title is cut to 8 characters", ChangedBy.badge("Importer splitting work", 1) == "Importe…")
check("a second agent is counted inside the 8 characters", ChangedBy.badge("RELOAD: x", 2) == "RELO… +1")
check("more agents are counted", ChangedBy.badge("PR: review", 3) == "PR +2")
check("a title is cut between characters, not bytes", ChangedBy.badge("Überprüfung läuft", 1) == "Überprü…")
check("a control character never reaches the badge", ChangedBy.badge("a\1b", 1) == "ab")
local fits = true
for _, title in { "✳ ", "SHIPPING: now", "Ünïcödé títlé", "x" } do
	for _, agents in { 1, 2, 11, 101 } do
		local length = utf8.len(ChangedBy.badge(title, agents))
		fits = fits and length ~= nil and length >= 1 and length <= 8
	end
end
check("a badge has 1 to 8 characters", fits)

-- What a reply gets for picked lines.
local disk = "one\ntwo\nthree\nfour\n"
local function new(from, to, quote)
	return { side = "new", from = from, to = to, quote = quote }
end
check("a range comes from the file", ChangedBy.excerpt("src/a.luau", new(2, 3, "three"), disk) == "src/a.luau:2-3\n```luau\ntwo\nthree\n```")
check("one line has one number", ChangedBy.excerpt("a.luau", new(2, 2, "two"), disk) == "a.luau:2\n```luau\ntwo\n```")
check("a file that moved on gives the picked line only", ChangedBy.excerpt("a.luau", new(2, 3, "THREE"), disk) == "a.luau:2-3\n```luau\nTHREE\n```")
check("removed lines are named by their old numbers",
	ChangedBy.excerpt("a.luau", { side = "old", from = 4, to = 6, quote = "gone" }, disk) == "a.luau (removed lines 4-6)\n```luau\ngone\n```")
check("one removed line", ChangedBy.excerpt("Makefile", { side = "old", from = 4, to = 4, quote = "gone" }) == "Makefile (removed line 4)\n```\ngone\n```")
check("a fence inside the code gets a longer one around it",
	ChangedBy.excerpt("notes.md", new(1, 3, "b"), "a\n```\nb\n") == "notes.md:1-3\n````md\na\n```\nb\n````")
local row = string.rep("x", 50)
local long = ChangedBy.excerpt("a.txt", new(1, 200, row), string.rep(row .. "\n", 200))
local whole = true
for _, line in string.split(long, "\n") do
	whole = whole and (string.sub(line, 1, 1) ~= "x" or line == row)
end
check("a long excerpt stays within 4,000 characters, in whole lines",
	utf8.len(long) <= 4000 and whole and string.find(long, "x\n…\n```$") ~= nil)

-- A window: two omp agents, a review of /r in pane 5 that covers tab 1, and a
-- remote host. Timers, `git status` and the script answer when the test says.
local function window(old: boolean?)
	local h = {
		now = 10000, timers = {}, statuses = {}, runs = {}, toasts = {}, moved = {}, jumped = {}, quoted = {},
		badges = {}, picks = {}, handlers = {}, menus = {}, reviews = {}, disk = {}, focused = 1,
		changed = { { path = "a.txt" } },
		leaves = { split = "right", [1] = { pane = 1 }, [2] = { pane = 2 } },
		agents = {
			{ pane = 2, program = "omp", omp_session_file = "/s/a.jsonl", name = "ALPHA: first task", session = 1 },
			{ pane = 3, program = "omp", omp_session_file = "/s/b.jsonl", name = "BETA: second task", session = 1 },
		},
		hosts = { { kind = "local", name = "desk", panes = { 1, 2, 3, 5 } }, { kind = "remote", name = "box", panes = { 9 } } },
	}
	local panes = { { pane = 5, kind = "git", path = "/r", tab = 1 } }
	local cx
	local git = {
		status = function()
			return { next = function(_, fn)
				table.insert(h.statuses, function() fn({ staged = {}, unstaged = h.changed, conflicts = {} }, nil, cx) end)
			end }
		end,
	}
	if not old then
		git.review = function(_, pane) return h.reviews[pane] end
		git.annotate = function(_, pane, set)
			table.insert(h.badges, { pane = pane, set = set })
			return not h.refuse
		end
	end
	cx = {
		git = git,
		session = {
			panes = function() return panes end,
			pane = function(_, id) return if id == 5 then panes[1] else nil end,
			focused = function() return h.focused end,
			tab_of = function() return h.tab or 1 end,
			layout = function() return { root = h.leaves, floats = {} } end,
		},
		hosts = { list = function() return h.hosts end },
		layout = { move_to_new_tab = function(_, pane) table.insert(h.moved, pane) end },
		pick = function(_, opts)
			table.insert(h.picks, opts)
			return { next = function(_, fn)
				h.answer = function(i) fn(opts.items[i], nil, cx) end
			end }
		end,
		toast = function(_, _, text) table.insert(h.toasts, text) end,
	}
	local api = {
		runtime = { os = "macos" }, plugin = { dir = "/plugin" }, log = { warn = function() end },
		now = function() return h.now end,
		timer = function(ms, fn) table.insert(h.timers, { at = h.now + ms, fn = fn }) end,
		process = { run = function(_, opts, done) table.insert(h.runs, { stdin = opts.stdin, done = done }) end },
		fs = { read = function(path) return h.disk[path] or error("no file") end },
		on = function(name, fn)
			if old and (name == "review_changed" or name == "git_changed") then error("unknown window event") end
			h.handlers[name] = fn
		end,
		git = {
			file_item = function(def) h.menus[def.id] = def end,
			line_item = function(def) h.menus[def.id] = def end,
		},
	}
	ChangedBy.register(api, {
		agents = function() return h.agents end,
		jump = function(_, pane) table.insert(h.jumped, pane) end,
		quote = function(_, pane, text) table.insert(h.quoted, { pane = pane, text = text }) end,
	})
	h.cx = cx
	function h.advance(ms: number)
		h.now += ms
		local ran = true
		while ran do
			ran = false
			for i, timer in h.timers do
				if timer.at <= h.now then
					table.remove(h.timers, i)
					timer.fn(cx)
					ran = true
					break
				end
			end
		end
	end
	-- Git answers: the script starts.
	function h.flush()
		local pending = h.statuses
		h.statuses = {}
		for _, answer in pending do
			answer()
		end
	end
	function h.reply(stdout: string)
		h.runs[#h.runs].done({ status = 0, stdout = stdout, stderr = "", timed_out = false }, cx)
	end
	function h.fail()
		h.runs[#h.runs].done({ status = 1, stdout = "", stderr = "no", timed_out = false }, cx)
	end
	function h.load(stdout: string)
		h.advance(0)
		h.flush()
		h.reply(stdout)
	end
	-- As Tern does: the pane is out of the lists when the event comes.
	function h.close(pane: number)
		if pane == 5 then table.clear(panes) end
		table.remove(h.hosts[1].panes, table.find(h.hosts[1].panes, pane))
		h.handlers.pane_closed({ pane = pane }, cx)
	end
	function h.menu(id: string, info: any)
		h.menus[id].run(info, cx)
		h.advance(0)
	end
	return h
end

local BOTH = "1\t1000\ta.txt\n2\t2000\ta.txt\n"
local ONE = "1\t1000\ta.txt\n"
local file = { pane = 5, root = "/r", host = "desk", path = "a.txt" }

local h = window()
table.insert(h.agents, { pane = 9, program = "omp", omp_session_file = "/s/far.jsonl", name = "FAR" })
table.insert(h.agents, { pane = 1, program = "claude", omp_session_file = "/s/c.jsonl", name = "OTHER" })
table.insert(h.changed, { path = 'say "hi".txt' })
h.load(BOTH)
check("the script gets this machine's omp sessions and the names it can read",
	h.runs[1].stdin == "S\t1\t/s/a.jsonl\nS\t2\t/s/b.jsonl\nP\ta.txt\n", h.runs[1].stdin)
check("the file carries the newest agent's name and how many more",
	#h.badges == 1 and h.badges[1].pane == 5 and h.badges[1].set.repo == "/r" and h.badges[1].set.files["a.txt"].badge == "BETA +1")
h.advance(3000)
h.handlers.git_changed({ repo = "/r" }, h.cx)
h.flush()
h.reply("")
check("a committed file loses its badge", #h.badges == 2 and h.badges[2].set.files == nil)
h.advance(3000)
h.handlers.git_changed({ repo = "/r" }, h.cx)
h.flush()
h.reply("")
check("nothing is cleared where no badge is", #h.badges == 2)

h = window()
h.advance(0)
h.flush()
for _ = 1, 3 do
	h.handlers.git_changed({ repo = "/r" }, h.cx)
end
h.flush()
check("one run at a time for a repository", #h.runs == 1 and #h.statuses == 0)
h.reply(ONE)
h.advance(2999)
check("a second run waits out 3 s", #h.statuses == 0)
h.advance(1)
h.flush()
h.reply(ONE)
h.advance(10000)
h.flush()
check("the requests during a run lead to one more run", #h.runs == 2)

h = window()
h.load(BOTH)
h.menu("changed-by", file)
check("several agents are offered, newest first",
	#h.picks == 1 and h.picks[1].items[1].label == "BETA: second task" and h.picks[1].items[2].label == "ALPHA: first task")
h.answer(2)
check("the picked agent is shown, and a review over its tab moves first", h.jumped[1] == 2 and h.moved[1] == 5)

h = window()
h.load(BOTH)
h.agents = { h.agents[1] }
h.leaves = { split = "right", [1] = { pane = 1 }, [2] = { pane = 5 } }
h.menu("changed-by", file)
check("an agent that closed does not count", #h.picks == 0 and h.jumped[1] == 2)
check("a git block with its own place stays there", #h.moved == 0)
h.agents = {}
h.menu("changed-by", file)
check("no open agent says so", #h.jumped == 1 and h.toasts[1] == "No open agent changed this file", tostring(h.toasts[1]))

h = window()
h.load(BOTH)
h.menu("changed-by", { pane = 9, root = "/r", host = "box", path = "a.txt" })
h.menu("changed-by", { root = "/r", host = "box", path = "a.txt" })
check("a remote repository is refused", #h.toasts == 2 and #h.picks == 0 and h.toasts[1] == "Simul can only do this for a repository on this machine")
h.menu("changed-by", { root = "/r", host = "desk", path = "a.txt" })
check("without a pane the local host's name decides", #h.picks == 1)
h.hosts[2].name = "desk"
h.menu("changed-by", { root = "/r", host = "desk", path = "a.txt" })
check("a name that two hosts have is not trusted", #h.picks == 1 and #h.toasts == 3)

h = window()
h.load(BOTH)
h.advance(6000)
h.menu("changed-by", file)
check("old data is read again before a menu acts", #h.picks == 0 and #h.statuses == 1)
h.flush()
h.reply(ONE)
check("and then the menu acts once", h.jumped[1] == 2 and #h.picks == 0 and #h.jumped == 1)

h = window()
h.load(ONE)
h.disk["/r/a.txt"] = "one\ntwo\n"
h.reviews[5] = { repo = "/r", path = "a.txt", source = { kind = "worktree", side = "unstaged" }, lines = new(1, 2, "two") }
h.focused = 5
check("the quote command takes a review's picked lines", ChangedBy.picked(h.cx) == true)
h.advance(0)
check("they go to the agent that changed the file",
	#h.quoted == 1 and h.quoted[1].pane == 2 and h.quoted[1].text == "a.txt:1-2\n```txt\none\ntwo\n```" and h.moved[1] == 5)
h.focused = 1
check("another pane leaves the command as it was", ChangedBy.picked(h.cx) == false)
h.focused = 5
h.reviews[5].lines = nil
check("so does a review without lines", ChangedBy.picked(h.cx) == false)
h.reviews[5] = { repo = "/r", path = "b.txt", lines = new(2, 2, "two") }
h.menu("quote-lines", { pane = 5, root = "/r", host = "desk", path = "a.txt", side = "new", from = 2, to = 2 })
check("lines that no review shows are named without their text", h.quoted[2].text == "a.txt:2", h.quoted[2].text)

-- A git block on its history refuses the badges until it shows its changes.
h = window()
h.refuse = true
h.load(BOTH)
h.advance(999)
check("a refused badge is not tried again at once", #h.badges == 1)
h.refuse = false
h.advance(1)
h.advance(5000)
check("it is taken a second later, without a new run", #h.badges == 2 and #h.runs == 1 and #h.statuses == 0)

h = window()
h.refuse = true
h.load(BOTH)
h.handlers.focus({ pane = 5 }, h.cx)
h.handlers.focus({ pane = 5 }, h.cx)
local tries = #h.badges
h.advance(1000)
check("a pane has one timer at most", #h.badges == tries + 1)
h.close(5)
h.advance(1000)
h.advance(1000)
check("the tries stop when the pane closes", #h.badges == tries + 1)

h = window()
h.refuse = true
h.reviews[5] = { repo = "/r", path = "a.txt" }
h.load(BOTH)
h.advance(1000)
check("a review is not tried again", #h.badges == 1)

h = window()
h.load(BOTH)
h.focused = 5
h.menu("changed-by", { root = "/r", host = "desk", path = "a.txt" })
h.answer(1)
check("a jump from the Files pane keeps the review in front", h.moved[1] == 5 and h.jumped[1] == 3)

-- A staged or committed diff need not be what the file on disk holds.
for _, source in { { kind = "worktree", side = "staged" }, { kind = "commit", commit = "c" } } do
	h = window()
	h.load(ONE)
	h.disk["/r/a.txt"] = "one\ntwo\n"
	h.reviews[5] = { repo = "/r", path = "a.txt", source = source, lines = new(1, 2, "two") }
	h.focused = 5
	ChangedBy.picked(h.cx)
	h.advance(0)
	check("a " .. (source.side or source.kind) .. " diff is quoted by its last line only", h.quoted[1].text == "a.txt:1-2\n```txt\ntwo\n```", h.quoted[1].text)
end

h = window()
h.load(BOTH)
h.advance(6000)
h.menu("changed-by", file)
h.flush()
h.fail()
check("a failed run says so instead of acting on old data",
	h.toasts[1] == "Simul could not read who changed this file" and #h.picks == 0 and #h.jumped == 0, tostring(h.toasts[1]))

h = window()
h.load(BOTH)
h.advance(6000)
h.menu("changed-by", file)
h.advance(16000)
h.menu("changed-by", file)
check("a run that never answered is replaced", #h.statuses == 2)
h.flush()
h.reply(ONE)
check("its late answer is ignored and only the new menu acts", #h.runs == 2 and #h.jumped == 1)

h = window()
h.load(BOTH)
h.advance(6000)
h.menu("changed-by", file)
h.advance(10001)
h.flush()
h.reply(ONE)
check("a menu that waited too long does nothing", #h.jumped == 0 and #h.moved == 0 and #h.toasts == 0)

h = window()
h.load(BOTH)
h.handlers.git_changed({ repo = "/r" }, h.cx)
h.close(5)
h.advance(3000)
check("a waiting run of a closed block does not start", #h.statuses == 0)

h = window()
h.load(BOTH)
h.advance(3000)
h.tab = 2
h.handlers.agent_finished({ pane = 3 }, h.cx)
check("an agent that finishes starts no run for a hidden review", #h.statuses == 0)
h.tab = nil
h.handlers.focus({ pane = 1, tab = 1 }, h.cx)
h.handlers.focus({ pane = 2, tab = 1 }, h.cx)
check("its tab reads the review again when it shows, once", #h.statuses == 1)

h = window()
h.load(BOTH)
h.close(3)
check("a closed agent's name comes off at once, without a run",
	#h.badges == 2 and h.badges[2].set.files["a.txt"].badge == "ALPHA" and #h.runs == 1 and #h.statuses == 0)

h = window(true)
h.focused = 5
check("an older Tern has no line menu and no quoting", h.menus["quote-lines"] == nil and ChangedBy.picked(h.cx) == false)
h.menu("changed-by", file)
h.flush()
h.reply(BOTH)
h.answer(1)
check("its file menu still finds the agent, without badges", h.jumped[1] == 3 and #h.badges == 0)

T.done()
