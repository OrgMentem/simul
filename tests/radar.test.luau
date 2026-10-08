-- Run with: luau tests/radar.test.luau
local radar = require("../radar")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function agent(pane: number, state: string, since: number, extra: { [string]: any }?): radar.Agent
	local a: radar.Agent = {
		pane = pane, state = state, name = "a" .. pane, project = "", cwd = "", since = since,
		focused = false, alert = false,
	}
	for key, value in extra or {} do
		(a :: any)[key] = value
	end
	return a
end

-- changes: only known, unfocused agents toast; working -> idle is "finished", any -> waiting is "waiting".
do
	local prev = { [1] = "working", [2] = "working", [3] = "waiting_input", [4] = "idle", [5] = "working", [7] = "working", [8] = "working" }
	local now = {
		agent(1, "idle", 0), -- finished
		agent(2, "waiting_input", 0), -- waiting
		agent(3, "idle", 0), -- answered/dismissed: no toast
		agent(4, "idle", 0), -- unchanged
		agent(5, "exited", 0), -- exit: no toast
		agent(6, "waiting_input", 0), -- new pane: no toast
		agent(7, "waiting_input", 0, { focused = true }), -- the user is looking at it
		agent(8, "idle", 0, { alert = true }), -- Tern announced the finished turn
	}
	local got = {}
	for _, change in radar.changes(prev, now) do
		got[change.pane] = change.kind
	end
	check("working to idle toasts finished", got[1] == "finished")
	check("working to waiting toasts waiting", got[2] == "waiting")
	check("waiting to idle does not toast", got[3] == nil)
	check("unchanged does not toast", got[4] == nil)
	check("exit does not toast", got[5] == nil)
	check("new pane does not toast", got[6] == nil)
	check("focused pane does not toast", got[7] == nil)
	check("finish Tern announced does not toast", got[8] == nil)
end

-- unannounced: a finished agent toasts one poll later only if Tern raised no alert for it.
do
	local now = {
		agent(1, "idle", 0), -- Tern stayed quiet: toast
		agent(2, "idle", 0, { alert = true }), -- Tern announced it
		agent(3, "working", 0), -- already started a new turn
		agent(4, "idle", 0, { focused = true }), -- the user went to it
	}
	local got = {}
	for _, a in radar.unannounced({ 1, 2, 3, 4, 5 }, now) do
		table.insert(got, a.pane)
	end
	local text = table.concat(got, ",")
	check("only an unalerted, unfocused, still idle agent toasts finished", text == "1", text)
end

-- notice: one agent is named, several are counted and listed.
do
	local one, one_sub = radar.notice("waiting", { agent(1, "waiting_input", 0, { name = "Fix tests", project = "web" }) })
	check("one waiting agent is named", one == "Fix tests is waiting for input" and one_sub == "web")
	local _, bare = radar.notice("finished", { agent(2, "idle", 0) })
	check("no project gives no detail", bare == nil)
	local many, many_sub = radar.notice("finished", { agent(1, "idle", 0), agent(2, "idle", 0) })
	check("several agents are counted and listed", many == "2 agents finished" and many_sub == "a1, a2")
end

-- track: keeps times of unchanged states, stamps changed and new ones, keeps
-- panes another window may list for a while, then drops them.
do
	local since = {
		["1"] = { state = "working", at = 100, seen = 190 },
		["2"] = { state = "working", at = 100, seen = 190 },
		["8"] = { state = "idle", at = 50, seen = 100 },
		["9"] = { state = "idle", at = 50, seen = 50 },
	}
	local out, changed = radar.track(since, { { pane = 1, state = "working" }, { pane = 2, state = "idle" }, { pane = 3, state = "idle" } }, 200)
	check("track keeps unchanged time", out["1"].at == 100)
	check("track stamps changed state", out["2"].at == 200 and out["2"].state == "idle")
	check("track stamps new pane", out["3"].at == 200)
	check("track keeps a recently seen unlisted pane", out["8"] ~= nil and out["8"].at == 50)
	check("track drops a pane no window listed for long", out["9"] == nil)
	check("track reports change", changed)
	local _, again = radar.track(out, { { pane = 1, state = "working" }, { pane = 2, state = "idle" }, { pane = 3, state = "idle" } }, 210)
	check("track reports no change when nothing moved", not again)
	local later, renewed = radar.track(out, { { pane = 1, state = "working" }, { pane = 2, state = "idle" }, { pane = 3, state = "idle" } }, 240)
	check("track renews seen of a listed pane", renewed and later["1"].seen == 240 and later["1"].at == 100)
	check("track drops the unlisted pane once stale", later["8"] == nil)
end

-- next_agent: waiting longest first, idle most recent first; cycles from the
-- focused agent and wraps.
do
	local list = { agent(10, "working", 0), agent(11, "waiting_input", 30), agent(12, "waiting_input", 10), agent(13, "waiting_input", 20) }
	local first = radar.next_agent(list, "waiting_input", 10)
	check("next from a non-waiting pane is the longest waiting", first ~= nil and first.pane == 12)
	local second = radar.next_agent(list, "waiting_input", 12)
	check("next from a waiting pane is the one after it", second ~= nil and second.pane == 13)
	local wrap = radar.next_agent(list, "waiting_input", 11)
	check("next wraps to the longest waiting", wrap ~= nil and wrap.pane == 12)
	check("no waiting agent gives nil", radar.next_agent({ agent(1, "idle", 0) }, "waiting_input", nil) == nil)
	local idle = { agent(1, "idle", 5), agent(2, "idle", 9), agent(3, "working", 1) }
	local recent = radar.next_agent(idle, "idle", 3)
	check("next idle starts with the most recently finished", recent ~= nil and recent.pane == 2)
	local older = radar.next_agent(idle, "idle", 2)
	check("next idle then goes to the older one", older ~= nil and older.pane == 1)
end

-- reminders: once per waiting spell, after the limit, never when focused or off.
do
	local list = {
		agent(1, "waiting_input", 100), -- waited 600 s: due
		agent(2, "waiting_input", 650), -- waited 50 s: not yet
		agent(3, "waiting_input", 100, { focused = true }), -- looking at it
		agent(4, "waiting_input", 100), -- already reminded of this spell
		agent(5, "idle", 100), -- not waiting
	}
	local due, map = radar.reminders(list, 700, 300, { [4] = 100, [5] = 100, [6] = 1 })
	local got = {}
	for _, a in due do
		table.insert(got, a.pane)
	end
	local text = table.concat(got, ",")
	check("reminds only an overdue, unfocused, unreminded wait", text == "1", text)
	check("reminder map keeps reminded waits", map[1] == 100 and map[4] == 100)
	check("reminder map drops panes that stopped waiting", map[5] == nil and map[6] == nil and map[2] == nil)
	local again = radar.reminders(list, 1000, 300, map)
	check("a reminded wait is not reminded again", #again == 1 and again[1].pane == 2)
	local new_spell = radar.reminders({ agent(1, "waiting_input", 750) }, 1100, 300, map)
	check("a new wait of the same pane is reminded", #new_spell == 1)
	local off = radar.reminders(list, 700, 0, {})
	check("limit 0 reminds nobody", #off == 0)
end

-- settings: defaults, type checks, toggles and the remind steps.
do
	local d = radar.settings(nil)
	check("settings default", d.toast_waiting and d.toast_finished and d.remind == 10 and d.show_idle)
	local s = radar.settings({ toast_waiting = false, remind = 7, show_idle = "no" })
	check("settings keep valid values and drop invalid ones", not s.toast_waiting and s.remind == 10 and s.show_idle)
	local t = radar.toggle(d, "toast_finished")
	check("toggle flips one setting and leaves the input", not t.toast_finished and d.toast_finished)
	local r = radar.toggle(radar.toggle(d, "remind"), "remind")
	check("remind steps 10 -> 30 -> off", radar.toggle(d, "remind").remind == 30 and r.remind == 0)
	check("unknown setting changes nothing", radar.toggle(d, "bogus").remind == 10)
end

-- sort: waiting, working, idle, exited, unknown; waiting and working longest
-- first, idle and exited most recent first.
do
	local list = {
		agent(1, "idle", 5), agent(2, "mystery", 0), agent(3, "exited", 0), agent(4, "working", 9),
		agent(5, "waiting_input", 7), agent(6, "idle", 1), agent(7, "waiting_input", 3), agent(8, "exited", 4),
	}
	radar.sort(list)
	local order = {}
	for _, a in list do
		table.insert(order, a.pane)
	end
	local text = table.concat(order, ",")
	check("roster order", text == "7,5,4,1,6,8,3,2", text)
end

-- count: exited and unknown states are not counted.
do
	local c = radar.count({ agent(1, "working", 0), agent(2, "waiting_input", 0), agent(3, "idle", 0), agent(4, "idle", 0), agent(5, "exited", 0), agent(6, "mystery", 0) })
	check("count", c.working == 1 and c.waiting == 1 and c.idle == 2)
end

-- project: nearest folder with .git, else the folder's own name.
do
	local repos = { ["/Users/me/@dev/radar"] = true }
	local function has_git(dir: string): boolean
		return repos[dir] == true
	end
	check("project is the repo root", radar.project("/Users/me/@dev/radar/src/lib", has_git) == "radar")
	check("project at the root itself", radar.project("/Users/me/@dev/radar", has_git) == "radar")
	check("project outside a repo is the folder", radar.project("/Users/me/notes/work", has_git) == "work")
	check("project of unknown cwd is empty", radar.project("", has_git) == "")
	check("project of a remote cwd is its folder", radar.project("/Users/me/@dev/radar/src", nil) == "src")
	local win = { ["C:\\work\\repo"] = true }
	local function win_git(dir: string): boolean
		return win[dir] == true
	end
	check("project splits Windows paths", radar.project("C:\\work\\repo\\src", win_git) == "repo")
	check("project of a Windows folder outside a repo", radar.project("C:\\notes", win_git) == "notes")
end

-- clip: one line, ellipsis at the limit, multibyte safe.
do
	check("clip joins lines", radar.clip("a\n  b", 10) == "a b")
	check("clip cuts with ellipsis", radar.clip("abcdef", 4) == "abc…")
	check("clip counts characters", radar.clip("ééééé", 3) == "éé…")
end

if failures > 0 then
	error(string.format("%d check(s) failed", failures))
end
print("all checks passed")
