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

-- newly_waiting: only known, unfocused agents that changed to waiting.
do
	local prev = { [1] = "working", [2] = "working", [3] = "waiting_input", [4] = "idle", [5] = "working", [7] = "working", [8] = "working", [9] = "idle" }
	local now = {
		agent(1, "idle", 0), -- turn ended: the finished event handles it, not the poll
		agent(2, "waiting_input", 0), -- waiting
		agent(3, "waiting_input", 0), -- still waiting: unchanged
		agent(4, "idle", 0), -- unchanged
		agent(5, "exited", 0), -- exit: no toast
		agent(6, "waiting_input", 0), -- new pane: no toast
		agent(7, "waiting_input", 0, { focused = true }), -- the user is looking at it
		agent(8, "working", 0), -- unchanged
		agent(9, "waiting_input", 0, { alert = true }), -- idle to waiting: waits even with an alert
	}
	local got = {}
	for _, a in radar.newly_waiting(prev, now) do
		table.insert(got, a.pane)
	end
	local text = table.concat(got, ",")
	check("only a known, unfocused pane that began waiting counts", text == "2,9", text)
end

-- finish_kind: done and failed notify unless the pane is focused or Tern alerted.
do
	check("done notifies finished", radar.finish_kind("done", agent(1, "idle", 0)) == "finished")
	check("failed notifies failed", radar.finish_kind("failed", agent(1, "idle", 0)) == "failed")
	check("exited is not a finished turn", radar.finish_kind("exited", agent(1, "idle", 0)) == nil)
	check("closed is not a finished turn", radar.finish_kind("closed", agent(1, "idle", 0)) == nil)
	check("the focused pane does not notify", radar.finish_kind("done", agent(1, "idle", 0, { focused = true })) == nil)
	check("a finish Tern announced does not notify", radar.finish_kind("failed", agent(1, "idle", 0, { alert = true })) == nil)
end

-- notice: one agent is named, several are counted and listed.
do
	local one, one_sub = radar.notice("waiting", { agent(1, "waiting_input", 0, { name = "Fix tests", project = "web" }) })
	check("one waiting agent is named", one == "Fix tests is waiting for input" and one_sub == "web")
	local _, bare = radar.notice("finished", { agent(2, "idle", 0) })
	check("no project gives no detail", bare == nil)
	local many, many_sub = radar.notice("finished", { agent(1, "idle", 0), agent(2, "idle", 0) })
	check("several agents are counted and listed", many == "2 agents finished" and many_sub == "a1, a2")
	local failed, failed_sub = radar.notice("failed", { agent(3, "idle", 0, { name = "Build", project = "api" }) })
	check("one failed agent is named", failed == "Build failed" and failed_sub == "api")
	local many_failed = radar.notice("failed", { agent(1, "idle", 0), agent(2, "idle", 0) })
	check("several failed agents are counted", many_failed == "2 agents failed")
	check("notice levels", radar.level("waiting") == "info" and radar.level("reminder") == "info" and radar.level("finished") == "success" and radar.level("failed") == "error")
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

-- track: remembers the state a pane left, and that a window had it focused.
do
	local first = radar.track({}, { { pane = 1, state = "working" } }, 100)
	check("track gives a new pane no previous state", first["1"].from == nil and first["1"].looked == nil)
	local idle = radar.track(first, { { pane = 1, state = "idle" } }, 110)
	check("track records the state a pane left", idle["1"].from == "working" and idle["1"].at == 110 and idle["1"].looked == nil)
	local still = radar.track(idle, { { pane = 1, state = "idle" } }, 115)
	check("track keeps from while the state holds", still["1"].from == "working" and still["1"].at == 110)
	local looked, changed = radar.track(idle, { { pane = 1, state = "idle", focused = true } }, 120)
	check("track marks a pane looked once it is focused", looked["1"].looked == true and looked["1"].from == "working" and looked["1"].at == 110 and changed)
	local again, changed_again = radar.track(looked, { { pane = 1, state = "idle", focused = true } }, 121)
	check("track writes the focus mark once", again["1"].looked == true and not changed_again)
	local after = radar.track(looked, { { pane = 1, state = "idle" } }, 130)
	check("track keeps looked when the pane loses focus", after["1"].looked == true)
	local next_turn = radar.track(looked, { { pane = 1, state = "working" } }, 140)
	check("track clears looked on a new state", next_turn["1"].looked == nil and next_turn["1"].from == "idle")
	local seen_focused = radar.track({}, { { pane = 2, state = "idle", focused = true } }, 150)
	check("track marks a new pane looked when it is focused", seen_focused["2"].looked == true)
	local renewed = radar.track(looked, { { pane = 1, state = "idle" } }, 200)
	check("track keeps from and looked when renewing seen", renewed["1"].seen == 200 and renewed["1"].from == "working" and renewed["1"].looked == true)
end

-- since: keeps known keys of the right type from the stored map.
do
	local s = radar.since({
		["1"] = { state = "idle", at = 5, seen = 9, from = "working", looked = true },
		["2"] = { state = "idle", at = 5 },
		["3"] = { state = 4, at = 5 },
		["4"] = { state = "idle", at = 5, from = 7, looked = "yes" },
		[5] = { state = "idle", at = 5 },
	})
	check("since keeps a complete entry", s["1"].state == "idle" and s["1"].seen == 9 and s["1"].from == "working" and s["1"].looked == true)
	check("since takes seen from at when absent", s["2"].seen == 5 and s["2"].from == nil and s["2"].looked == nil)
	check("since drops entries of the wrong type", s["3"] == nil and s["5"] == nil)
	check("since drops fields of the wrong type", s["4"].from == nil and s["4"].looked == nil)
	check("since of nothing is empty", next(radar.since(nil)) == nil and next(radar.since("x")) == nil)
end

-- began: when the transition into a state began, for a claim.
do
	local since = { ["7"] = { state = "idle", at = 300, seen = 301 } }
	check("began is the time the pane entered the state", radar.began(since, 7, "idle", 400) == 300)
	check("began is now while the shared map still has the old state", radar.began(since, 7, "working", 400) == 400)
	check("began is now for an unknown pane", radar.began(since, 8, "idle", 400) == 400)
end

-- claim: two windows share one claim per transition.
do
	-- Windows A and B both see pane 3 start waiting at t = 100.
	local won_a, after_a = radar.claim({}, 3, "waiting", 100, 101, "A")
	check("the first window to claim a transition wins", won_a and after_a["3:waiting"].owner == "A")
	-- B reads what A stored, then tries the same transition.
	local won_b, after_b = radar.claim(after_a, 3, "waiting", 100, 101, "B")
	check("a second window claiming the same transition loses", not won_b and after_b == after_a)
	local close_b = radar.claim(after_a, 3, "waiting", 101, 102, "B")
	check("a began a second apart is the same transition", not close_b)
	local far_b = radar.claim(after_a, 3, "waiting", 103, 103, "B")
	check("a began more than the slack apart is a new transition", far_b)
	local again_a = radar.claim(after_a, 3, "waiting", 100, 102, "A")
	check("a window does not claim its own transition twice", not again_a)
	-- The same pane waits again later: a new transition, claimed by whoever is first.
	local won_next, after_next = radar.claim(after_a, 3, "waiting", 500, 501, "B")
	check("a new wait of the same pane is a new claim", won_next and after_next["3:waiting"].owner == "B" and after_next["3:waiting"].began == 500)
	local lost_late = radar.claim(after_next, 3, "waiting", 500, 502, "A")
	check("the other window loses the new wait too", not lost_late)
	-- Other panes and other kinds are separate transitions.
	local won_other_pane = radar.claim(after_a, 4, "waiting", 100, 101, "B")
	local won_reminder, after_reminder = radar.claim(after_a, 3, "reminder", 100, 101, "B")
	local won_finished = radar.claim(after_reminder, 3, "finished", 100, 101, "A")
	check("another pane claims separately", won_other_pane)
	check("a reminder claims separately from the wait", won_reminder and after_reminder["3:waiting"].owner == "A" and after_reminder["3:reminder"].owner == "B")
	check("a finish claims separately from a wait", won_finished)
	-- Claims older than the keep time are dropped when a new one is stored.
	local old = { ["9:waiting"] = { began = 1, at = 1, owner = "A" }, ["3:waiting"] = { began = 90, at = 100, owner = "A" } }
	local _, pruned = radar.claim(old, 5, "finished", 1000, 1000, "B")
	check("claim drops stale claims", pruned["9:waiting"] == nil and pruned["3:waiting"] == nil and pruned["5:finished"] ~= nil)
	-- A claim read back decides a race: whoever wrote last holds it.
	local _, a_wrote = radar.claim({}, 6, "finished", 50, 50, "A")
	local _, b_wrote = radar.claim({}, 6, "finished", 50, 50, "B") -- B read before A stored, then overwrote it
	check("holds is true for the window whose claim is stored", radar.holds(b_wrote, 6, "finished", 50, "B"))
	check("holds is false for the window that was overwritten", not radar.holds(b_wrote, 6, "finished", 50, "A"))
	check("holds is false for another transition", not radar.holds(a_wrote, 6, "finished", 80, "A"))
	check("holds is false with no claim", not radar.holds({}, 6, "finished", 50, "A"))
	-- Stored claims come back through tern.kv as JSON.
	local read = radar.claims({ ["3:waiting"] = { began = 1, at = 2, owner = "A" }, bad = { began = "x" }, [4] = {} })
	check("claims keeps well formed entries", read["3:waiting"].owner == "A" and read.bad == nil and next(radar.claims(nil)) == nil)
end

-- unseen and attention: waiting agents first (longest wait first), then unseen
-- finished agents (most recent first); cycles; empty means clear.
do
	local list = {
		agent(1, "working", 0),
		agent(2, "waiting_input", 50), -- waited since 50
		agent(3, "idle", 70, { from = "working" }), -- finished at 70, unseen
		agent(4, "waiting_input", 20), -- waited since 20: longest
		agent(5, "idle", 90, { from = "working" }), -- finished at 90, unseen: most recent
		agent(6, "idle", 80, { from = "working", looked = true }), -- finished but looked at
		agent(7, "idle", 60), -- idle since it started: never finished a turn
		agent(8, "idle", 85, { from = "waiting_input" }), -- answered, not finished
		agent(9, "idle", 95, { from = "working", focused = true }), -- the user is looking at it
		agent(10, "idle", 40, { alert = true }), -- Tern's alert still stands
		agent(11, "exited", 99, { from = "working" }),
	}
	local order = {}
	for _, a in radar.attention(list) do
		table.insert(order, a.pane)
	end
	local text = table.concat(order, ",")
	check("attention lists waiting first, then unseen finished, newest first", text == "4,2,5,3,10", text)
	check("an idle agent that was never working is not unseen", not radar.unseen(agent(7, "idle", 60)))
	check("a focused agent is not unseen", not radar.unseen(agent(9, "idle", 95, { from = "working", focused = true })))
	check("a looked-at finish is not unseen", not radar.unseen(agent(6, "idle", 80, { from = "working", looked = true })))
	check("an alert on an idle agent is unseen", radar.unseen(agent(10, "idle", 40, { alert = true })))
	check("a working agent is not unseen", not radar.unseen(agent(1, "working", 0, { from = "idle" })))

	local function walk(focused: number?, steps: number): string
		local visited = {}
		for _ = 1, steps do
			local target = radar.next_attention(list, focused)
			if target == nil then
				table.insert(visited, "none")
				break
			end
			table.insert(visited, target.pane)
			focused = target.pane
		end
		return table.concat(visited, ",")
	end
	local from_working = walk(1, 6)
	check("next attention starts with the longest waiting and cycles", from_working == "4,2,5,3,10,4", from_working)
	local from_finished = walk(3, 2)
	check("next attention wraps from the last to the first", from_finished == "10,4", from_finished)
	local from_unlisted = walk(nil, 1)
	check("next attention with no focus is the first", from_unlisted == "4", from_unlisted)
	check("next attention from a waiting agent is the next waiting one", radar.next_attention(list, 4).pane == 2)
	check("next attention from the last waiting agent is the first finished", radar.next_attention(list, 2).pane == 5)

	local clear = { agent(1, "working", 0), agent(2, "idle", 5), agent(3, "idle", 6, { from = "working", looked = true }), agent(4, "exited", 7) }
	check("nothing needs the user: attention is empty", #radar.attention(clear) == 0)
	check("nothing needs the user: next attention is nil", radar.next_attention(clear, 1) == nil)
	check("no agents: next attention is nil", radar.next_attention({}, nil) == nil)

	local only = { agent(8, "waiting_input", 5), agent(9, "working", 1) }
	local self_target = radar.next_attention(only, 8)
	check("the only agent that needs the user is itself", self_target ~= nil and self_target.pane == 8)
end

-- name: pane title, else the program the command runs, else the project.
do
	check("a pane title names the agent", radar.name("Fix the build", "claude", "web", 4) == "Fix the build")
	check("no title falls back to the program", radar.name(nil, "claude --resume", "web", 4) == "claude")
	check("an empty title falls back to the program", radar.name("", "codex", "web", 4) == "codex")
	check("the program's own path is not a title", radar.name("/usr/local/bin/codex", "/usr/local/bin/codex --full-auto", "web", 4) == "codex")
	check("a title that is the program's name stays", radar.name("claude", "claude", "web", 4) == "claude")
	check("a quoted program with spaces", radar.name(nil, '"/Applications/My Tools/bin/claude" --x', "web", 4) == "claude")
	check("environment settings are skipped", radar.name(nil, "FOO=1 BAR=two aider --model x", "web", 4) == "aider")
	check("a Windows program loses its path and extension", radar.name(nil, "C:\\Tools\\codex.exe --x", "web", 4) == "codex")
	check("no command falls back to the project", radar.name(nil, nil, "web", 4) == "web")
	check("a blank command falls back to the project", radar.name(nil, "   ", "web", 4) == "web")
	check("nothing at all falls back to the pane", radar.name(nil, nil, "", 4) == "Agent 4")
	check("program of a plain command", radar.program("omp") == "omp" and radar.program(nil) == nil and radar.program("") == nil)
	check("any other title is kept as it is", radar.name("✳ Claude Code", "claude", "web", 4) == "✳ Claude Code")
end

-- context: omp's meter from its composer, wherever the surface tree holds it.
do
	-- The shape omp 18.10 sends: the composer root id is "0", not a letter.
	local tree = {
		surface = { id = "s:1", mode = "inline", role = "omp.session", title = "omp" },
		main = {
			id = "dock", k = "col",
			c = {
				{ id = "1", k = "row", p = { hidden = true, role = "omp.hud" } },
				{
					id = "c", k = "col",
					c = {
						{
							id = "0", k = "col", p = { role = "omp.editor" },
							c = {
								{
									id = "0.context", k = "meter",
									p = {
										role = "omp.composer.context", style = "bar", label = "63%", value = 0.6312,
										title = "Context 63% used\n630K of 1M tokens", thresholds = { bad = 0.5, warn = 0.15 },
									},
								},
								{ id = "0.line", k = "row", p = { role = "omp.composer.line" } },
							},
						},
					},
				},
			},
		},
	}
	local ctx = radar.context(tree)
	check("context reads the meter by its role", ctx ~= nil and math.abs(ctx.value - 0.6312) < 1e-9 and ctx.label == "63%")
	check("context keeps omp's tooltip", ctx ~= nil and ctx.title == "Context 63% used\n630K of 1M tokens")
	local in_dock = radar.context({ dock = { id = "dock", k = "col", c = { { id = "x", k = "meter", p = { role = "omp.composer.context", value = 0.2 } } } } })
	check("context finds it in the dock region too", in_dock ~= nil and in_dock.value == 0.2 and in_dock.label == nil and in_dock.title == nil)
	check("a tree without the meter shows nothing", radar.context({ main = { id = "main", k = "col", c = { { id = "1", k = "text", p = { role = "other" } } } } }) == nil)
	check("a meter without a number shows nothing", radar.context({ main = { id = "a", k = "meter", p = { role = "omp.composer.context", label = "?" } } }) == nil)
	check("a text answer shows nothing", radar.context("no surface") == nil and radar.context(nil) == nil)
	local clamped = radar.context({ main = { id = "a", k = "meter", p = { role = "omp.composer.context", value = 1.4 } } })
	check("context is clamped to 0..1", clamped ~= nil and clamped.value == 1)
	check("context levels", radar.context_level(0) == "ok" and radar.context_level(0.49) == "ok" and radar.context_level(0.5) == "warn" and radar.context_level(0.84) == "warn" and radar.context_level(0.85) == "bad" and radar.context_level(1) == "bad")
	check("context percent rounds", radar.percent(0.6312) == 63 and radar.percent(0.005) == 1 and radar.percent(0.004) == 0 and radar.percent(1) == 100)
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
	check("settings default", d.toast_waiting and d.toast_finished and d.remind == 10 and d.show_idle and d.sound == false)
	local s = radar.settings({ toast_waiting = false, remind = 7, show_idle = "no" })
	check("settings keep valid values and drop invalid ones", not s.toast_waiting and s.remind == 10 and s.show_idle)
	local t = radar.toggle(d, "toast_finished")
	check("toggle flips one setting and leaves the input", not t.toast_finished and d.toast_finished)
	local r = radar.toggle(radar.toggle(d, "remind"), "remind")
	check("remind steps 10 -> 30 -> off", radar.toggle(d, "remind").remind == 30 and r.remind == 0)
	check("unknown setting changes nothing", radar.toggle(d, "bogus").remind == 10)
	check("sound toggles on and back off", radar.toggle(d, "sound").sound and not radar.toggle(radar.toggle(d, "sound"), "sound").sound)
	check("sound reads a stored boolean only", radar.settings({ sound = true }).sound and not radar.settings({ sound = "on" }).sound)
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
