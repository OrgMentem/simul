--!strict
-- Run with: luau tests/checks.test.luau
-- lib/checks.luau: the project page's checks from a published Probe: the
-- shadowed context files, leftover worktrees, big context files, a failed or
-- missing probe, and the passing ones for "show N passing".
local Checks = require("../lib/checks")
local Probe = require("../lib/probe")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local CWD = "/work/ledger"
local MINE = CWD .. "/.omp/AGENTS.md"
local USER = "/Users/me/.omp/agent/AGENTS.md"

-- A good probe; `change` edits it.
local function probe(change: ((Probe.ProbeValue) -> ())?): Probe.ProbeValue
	local value: Probe.ProbeValue = {
		at = 1000,
		ok = true,
		omp = "18.18.3",
		total = 24000,
		window = 1000000,
		files = { loaded = { USER, MINE }, shadowed = {}, tokens = { [USER] = 1100, [MINE] = 1200 } },
		orphans = {},
		changes = {},
	}
	if change ~= nil then
		change(value)
	end
	return value
end

local function find(checks: { Checks.Check }, id: string): Checks.Check?
	for _, item in checks do
		if item.id == id then
			return item
		end
	end
	return nil
end

local function ids(checks: { Checks.Check }): string
	local out = {}
	for _, item in checks do
		table.insert(out, item.id .. (if item.ok then "+" else "-"))
	end
	return table.concat(out, " ")
end

local function fix_of(item: Checks.Check, kind: string): Checks.Fix?
	for _, fix in item.fixes do
		if fix.kind == kind then
			return fix
		end
	end
	return nil
end

-- No probe, or one that has not answered -------------------------------------

do
	local none = Checks.of(nil, CWD)
	check("no probe: one failing check", #none == 1 and none[1].id == "probe" and not none[1].ok and none[1].text == "Not probed yet", ids(none))
	check("no probe: the fix is a probe", #none[1].fixes == 1 and none[1].fixes[1].kind == "probe" and none[1].fixes[1].label == "Probe")
	local busy = Checks.of({ at = 1, ok = true, busy = true }, CWD)
	check("a placeholder that is busy is the same", #busy == 1 and busy[1].text == "Not probed yet")

	local failed = Checks.of({ at = 1, ok = false, error = "omp took too long" }, CWD)
	check("a failed probe with no numbers: one check", #failed == 1 and failed[1].id == "probe" and not failed[1].ok, ids(failed))
	check("a failed probe: text, error and `probe again`", failed[1].text == "omp could not be probed" and failed[1].sub == "omp took too long" and failed[1].fixes[1].kind == "probe" and failed[1].fixes[1].label == "Probe again")
	local stale = Checks.of(probe(function(value: Probe.ProbeValue)
		value.ok, value.error = false, "omp took too long"
	end), CWD)
	check("a failed probe with last numbers: its check comes first, the rest still show", stale[1].id == "probe" and find(stale, "shadowed") ~= nil and find(stale, "big-file") ~= nil, ids(stale))
end

-- Passing -------------------------------------------------------------------------

do
	local good = Checks.of(probe(), CWD)
	check("a healthy probe: three passing checks", #good == 3 and ids(good) == "shadowed+ worktrees+ big-file+", ids(good))
	check("passing texts", (find(good, "shadowed") :: Checks.Check).text == "Context files load" and (find(good, "worktrees") :: Checks.Check).text == "No leftover worktrees" and (find(good, "big-file") :: Checks.Check).text == "No context file over 4k tokens")
	local fixes = 0
	for _, item in good do
		fixes += #item.fixes
	end
	check("passing checks have no fixes", fixes == 0)
	local partial = Checks.of(probe(function(value: Probe.ProbeValue)
		value.orphans = nil
	end), CWD)
	check("no worktree look yet: no worktree check", find(partial, "worktrees") == nil and #partial == 2, ids(partial))
	local nofiles = Checks.of(probe(function(value: Probe.ProbeValue)
		value.files = nil
	end), CWD)
	check("no file facts: no file checks", ids(nofiles) == "worktrees+", ids(nofiles))
end

-- Shadowed files ---------------------------------------------------------------

do
	local shadowed = Checks.of(probe(function(value: Probe.ProbeValue)
		(value.files :: Probe.Files).shadowed = { { path = CWD .. "/CLAUDE.md", by = MINE } }
	end), CWD)
	local item = find(shadowed, "shadowed:" .. CWD .. "/CLAUDE.md")
	check("a shadowed file: one failing check by path", item ~= nil and not (item :: Checks.Check).ok and find(shadowed, "shadowed") == nil, ids(shadowed))
	local one = item :: Checks.Check
	check("a shadowed file: its text", one.text == "CLAUDE.md does not load: .omp/AGENTS.md wins", one.text)
	local agent = fix_of(one, "agent") :: Checks.Fix
	check("a shadowed file: fix with agent", agent ~= nil and agent.label == "Fix with agent" and #one.fixes == 2)
	check("the brief names both files and waits for a go-ahead", agent.brief ~= nil and (agent.brief :: string):find("CLAUDE.md", 1, true) ~= nil and (agent.brief :: string):find(".omp/AGENTS.md", 1, true) ~= nil and (agent.brief :: string):find("go-ahead", 1, true) ~= nil and (agent.brief :: string):find("diff", 1, true) ~= nil, agent.brief)
	local open = fix_of(one, "open-file") :: Checks.Fix
	check("a shadowed file: open the file", open.label == "Open" and open.path == CWD .. "/CLAUDE.md")

	local lone = Checks.of(probe(function(value: Probe.ProbeValue)
		(value.files :: Probe.Files).shadowed = { { path = CWD .. "/CLAUDE.md" } }
	end), CWD)
	local plain = find(lone, "shadowed:" .. CWD .. "/CLAUDE.md") :: Checks.Check
	check("no winner: 'does not load' alone", plain.text == "CLAUDE.md does not load", plain.text)
	check("no winner: the brief lists what loads", ((fix_of(plain, "agent") :: Checks.Fix).brief :: string):find("~/.omp/agent/AGENTS.md", 1, true) ~= nil)

	local two = Checks.of(probe(function(value: Probe.ProbeValue)
		(value.files :: Probe.Files).shadowed = { { path = CWD .. "/AGENTS.md", by = MINE }, { path = CWD .. "/.claude/CLAUDE.md", by = MINE } }
	end), CWD)
	check("two shadowed files: a check each", find(two, "shadowed:" .. CWD .. "/AGENTS.md") ~= nil and find(two, "shadowed:" .. CWD .. "/.claude/CLAUDE.md") ~= nil and ids(two):find("shadowed%+") == nil, ids(two))
end

-- Worktrees -----------------------------------------------------------------------

do
	local one = Checks.of(probe(function(value: Probe.ProbeValue)
		value.orphans = { { path = "/Users/me/.omp/wt/t012345678", reason = "task-isolation leftover (no live task owns it)" } }
	end), CWD)
	local item = find(one, "worktrees") :: Checks.Check
	check("one leftover: text", not item.ok and item.text == "1 leftover worktree of this repo", item.text)
	check("one leftover: sub is its path", item.sub == "~/.omp/wt/t012345678", tostring(item.sub))
	check("one leftover: one remove fix", #item.fixes == 1 and item.fixes[1].kind == "remove-worktree" and item.fixes[1].label == "Remove t012345678" and item.fixes[1].path == "/Users/me/.omp/wt/t012345678")

	local many = Checks.of(probe(function(value: Probe.ProbeValue)
		local list = {}
		for i = 1, 5 do
			table.insert(list, { path = "/w/t" .. i, reason = "leftover" })
		end
		value.orphans = list
	end), CWD)
	local five = find(many, "worktrees") :: Checks.Check
	check("five leftovers: text and sub", five.text == "5 leftover worktrees of this repo" and five.sub == "/w/t1 and 4 more", tostring(five.sub))
	check("five leftovers: remove fixes stop at three", #five.fixes == 3 and five.fixes[3].label == "Remove t3" and five.fixes[3].path == "/w/t3")
	check("a worktree check is single: no passing twin", ids(many) == "worktrees- shadowed+ big-file+", ids(many))

	local mixed = Checks.of(probe(function(value: Probe.ProbeValue)
		value.orphans = {
			{ path = "/w/t1", reason = "leftover", kind = "task-isolation" },
			{ path = "/w/mount", kind = "ovnfs", parentRepo = CWD, reason = "source repository missing" },
			{ path = "/w/retained", kind = "task-isolation", backend = "native", reason = "leftover" },
			{ path = "/w/record", kind = "task-isolation", backend = "ovnfs", reason = "leftover" },
		}
	end), CWD)
	local mount = find(mixed, "ovnfs:/w/mount") :: Checks.Check
	check("ovnfs: the check names the mount and shows why omp listed it", not mount.ok and mount.text:find("/w/mount", 1, true) ~= nil and mount.sub == "source repository missing")
	check("ovnfs: the mount has no Remove control", #mount.fixes == 0)
	for _, id in { "native:/w/retained", "ovnfs:/w/record" } do
		local retained = find(mixed, id) :: Checks.Check
		check(id .. ": a backend-owned task appears without a Remove control", not retained.ok and #retained.fixes == 0)
	end
	local git = find(mixed, "worktrees") :: Checks.Check
	check("ovnfs: the Git leftover keeps its own Remove control", #git.fixes == 1 and git.fixes[1].path == "/w/t1" and git.text == "1 leftover worktree of this repo")
end

-- Big files -----------------------------------------------------------------------

do
	local function with(tokens: number, total: number): { Checks.Check }
		return Checks.of(probe(function(value: Probe.ProbeValue)
			value.total = total
			;(value.files :: Probe.Files).tokens[MINE] = tokens
		end), CWD)
	end
	local over = with(4001, 100000)
	local item = find(over, "big-file:" .. MINE)
	check("over 4,000 tokens: a check", item ~= nil and not (item :: Checks.Check).ok and find(over, "big-file") == nil, ids(over))
	local big = item :: Checks.Check
	check("its text names the file, its size and its share", big.text == ".omp/AGENTS.md is 4k tokens, 4% of the start", big.text)
	local tighten = fix_of(big, "agent") :: Checks.Fix
	check("fix: tighten with agent, with a brief", tighten ~= nil and tighten.label == "Tighten with agent" and #big.fixes == 1 and (tighten.brief :: string):find("diff", 1, true) ~= nil and (tighten.brief :: string):find(".omp/AGENTS.md", 1, true) ~= nil and (tighten.brief :: string):find("without losing", 1, true) ~= nil, tostring(tighten.brief))
	check("exactly 4,000 tokens is fine", find(with(4000, 100000), "big-file") ~= nil)
	check("over 20% of the start is big", find(with(2100, 10000), "big-file:" .. MINE) ~= nil)
	check("exactly 20% of the start is fine", find(with(2000, 10000), "big-file") ~= nil)
	local both = Checks.of(probe(function(value: Probe.ProbeValue)
		value.total = 100000
		;(value.files :: Probe.Files).tokens[MINE] = 5000
		;(value.files :: Probe.Files).tokens[USER] = 6000
	end), CWD)
	check("a check for each big file", find(both, "big-file:" .. MINE) ~= nil and find(both, "big-file:" .. USER) ~= nil)
	check("a user file shows with ~", (find(both, "big-file:" .. USER) :: Checks.Check).text:sub(1, 22) == "~/.omp/agent/AGENTS.md")
end

-- Order and ids -------------------------------------------------------------------

do
	local all = Checks.of(probe(function(value: Probe.ProbeValue)
		value.ok, value.error = false, "x"
		;(value.files :: Probe.Files).shadowed = { { path = CWD .. "/CLAUDE.md", by = MINE } }
		value.orphans = { { path = "/w/t1", reason = "leftover" } }
		value.total = 100000
		;(value.files :: Probe.Files).tokens[MINE] = 9000
	end), CWD)
	check("failing checks in a fixed order", ids(all) == "probe- shadowed:" .. CWD .. "/CLAUDE.md- worktrees- big-file:" .. MINE .. "-", ids(all))
	local seen: { [string]: boolean } = {}
	local unique = true
	for _, item in all do
		unique = unique and not seen[item.id]
		seen[item.id] = true
	end
	check("ids are unique", unique)
	check("the same probe gives the same checks", ids(Checks.of(probe(), CWD)) == ids(Checks.of(probe(), CWD)))
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
