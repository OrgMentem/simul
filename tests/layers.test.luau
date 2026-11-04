--!strict
-- Run with: luau tests/layers.test.luau
-- The shared layer store: validated facts, partial polls, revisions, the
-- newest repos under the cap, roster wants and the ages the view displays.
local C = require("../lib/contracts")
local Layers = require("../lib/layers")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local ALL: C.LayersOn = { git = true, rumen = true, forge = true, repos = true }
local OFF: C.LayersOn = { git = false, rumen = false, forge = false, repos = false }
local GIT: C.LayersOn = { git = true, rumen = false, forge = false, repos = false }
local RUMEN: C.LayersOn = { git = false, rumen = true, forge = false, repos = false }
local FORGE: C.LayersOn = { git = false, rumen = false, forge = true, repos = false }
local REPOS: C.LayersOn = { git = false, rumen = false, forge = false, repos = true }

local function facts(): C.Layers
	return {
		git = { ["/work/a"] = { b = "topic", def = false, d = 3, a = 2, t = 100 } },
		rumen = { ["/work/a"] = { o = 8, p0 = 1, p1 = 2, n7 = 4 } },
		forge = { ["/work/a"] = { pr = 3, is = 5 } },
		repos = { { n = "a", c = "/work/a", t = 100 } },
		have = { rumen = true, forge = true },
	}
end

-- Each poll replaces only the parts it asked for. --------------------------------
do
	Layers.reset()
	Layers.merge(facts(), ALL)
	local rumen, repos = Layers.view().rumen, Layers.view().repos
	Layers.merge({ git = { ["/work/b"] = { b = "main", def = true, d = 0, a = 0, t = 200 } }, rumen = {}, repos = {} }, GIT)
	local view = Layers.view()
	check("merge: asked git replaces the old folders", view.git["/work/a"] == nil and view.git["/work/b"].def)
	check("merge: parts not asked keep their facts", view.rumen == rumen and view.repos == repos and view.rumen["/work/a"].o == 8 and #view.repos == 1)
	local git = view.git
	Layers.merge({ git = {}, rumen = {}, repos = {} }, RUMEN)
	check("merge: an asked empty part clears it, not the other parts", next(Layers.view().rumen) == nil and Layers.view().git == git and Layers.view().repos == repos)
	Layers.merge({ git = false, rumen = "bad", repos = 10 }, ALL)
	check("merge: malformed parts keep the stored parts", Layers.view().git == git and Layers.view().repos == repos)
end

-- Bad entries never reach a consumer. ------------------------------------------
do
	Layers.reset()
	local raw: any = facts()
	raw.git["/bad/type"] = "not a record"
	raw.git["/bad/branch"] = { b = 12, def = false, d = 0, a = 0, t = 0 }
	raw.git["/bad/empty"] = { b = "", def = false, d = 0, a = 0, t = 0 }
	raw.git[1] = raw.git["/work/a"]
	for _, field in { "d", "a", "t" } do
		local negative: any = table.clone(raw.git["/work/a"])
		negative[field] = -1
		raw.git["/bad/negative/" .. field] = negative
		local text: any = table.clone(raw.git["/work/a"])
		text[field] = "1"
		raw.git["/bad/text/" .. field] = text
	end
	raw.rumen["/bad/type"] = false
	raw.rumen[1] = raw.rumen["/work/a"]
	for _, field in { "o", "p0", "p1", "n7" } do
		local negative: any = table.clone(raw.rumen["/work/a"])
		negative[field] = -1
		raw.rumen["/bad/negative/" .. field] = negative
		local text: any = table.clone(raw.rumen["/work/a"])
		text[field] = "1"
		raw.rumen["/bad/text/" .. field] = text
	end
	table.insert(raw.repos, { n = "relative", c = "work/relative", t = 100 })
	table.insert(raw.repos, { n = "negative", c = "/negative", t = -1 })
	table.insert(raw.repos, { n = "text time", c = "/text", t = "100" })
	table.insert(raw.repos, { n = "", c = "/empty-name", t = 100 })
	table.insert(raw.repos, { n = 1, c = "/number-name", t = 100 })
	table.insert(raw.repos, { n = "bad folder", c = false, t = 100 })
	table.insert(raw.repos, "not a record")
	Layers.merge(raw, ALL)
	local view = Layers.view()
	local git_count, rumen_count = 0, 0
	for _ in view.git do
		git_count += 1
	end
	for _ in view.rumen do
		rumen_count += 1
	end
	check("merge: bad git entries drop, valid facts stay", git_count == 1 and view.git["/work/a"].a == 2)
	check("merge: bad rumen entries drop, valid facts stay", rumen_count == 1 and view.rumen["/work/a"].p0 == 1)
	check("merge: bad repo entries and relative paths drop", #view.repos == 1 and view.repos[1].c == "/work/a")
end

do
	Layers.reset()
	Layers.merge({ forge = { ["/work/a"] = { pr = 0, is = 0 }, ["/bad/pr"] = { pr = -1, is = 0 }, ["/bad/is"] = { pr = 1, is = "2" }, ["/bad/missing"] = { pr = 1 } } }, FORGE)
	local forge = Layers.view().forge
	check("merge: zero forge counts stay, bad or missing counts drop the folder", forge["/work/a"] ~= nil and forge["/work/a"].pr == 0 and forge["/bad/pr"] == nil and forge["/bad/is"] == nil and forge["/bad/missing"] == nil)
	Layers.merge({ rumen = { ["/work/a"] = { o = 1, p0 = 0, p1 = 0, n7 = 0 } }, forge = {} }, RUMEN)
	check("merge: a rumen poll leaves the forge counts", Layers.view().forge["/work/a"] ~= nil)
	Layers.merge({ git = { ["/work/a"] = { b = "a1b2c3d", def = false, d = 0, a = 0, t = 0 } } }, GIT)
	check("merge: detached commit names and zero counts stay", Layers.view().git["/work/a"].b == "a1b2c3d" and not Layers.view().git["/work/a"].def)
end

-- Which chips the machine can fill: only true counts, a change bumps the revision.
do
	Layers.reset()
	check("have: nothing before the first answer", not Layers.view().have.rumen and not Layers.view().have.forge)
	Layers.set_have({ rumen = "yes", forge = true })
	check("have: only true counts", not Layers.view().have.rumen and Layers.view().have.forge and Layers.rev() == 1)
	Layers.set_have({ rumen = false, forge = true })
	check("have: the same answer changes nothing", Layers.rev() == 1)
	Layers.set_have("garbage")
	check("have: a malformed answer keeps the last", Layers.view().have.forge and Layers.rev() == 1)
	Layers.merge(facts(), ALL)
	check("have: a facts poll keeps it", Layers.view().have.forge and not Layers.view().have.rumen)
end

-- Sorting precedes the cap, including repos at the end of the input. ------------
do
	Layers.reset()
	local repos: { C.LayerRepo } = {}
	for i = 1, Layers.MAX_REPOS + 5 do
		table.insert(repos, { n = "repo-" .. i, c = "/work/repo-" .. i, t = i })
	end
	Layers.merge({ repos = repos }, REPOS)
	local view = Layers.view().repos
	check("repos: capped at MAX_REPOS", #view == Layers.MAX_REPOS)
	check("repos: newest after the input cap survives", view[1].t == Layers.MAX_REPOS + 5 and view[#view].t == 6)
	local sorted = true
	for i = 2, #view do
		sorted = sorted and view[i - 1].t > view[i].t
	end
	check("repos: newest first throughout", sorted)
end

do
	Layers.reset()
	Layers.merge({ repos = { { n = "b", c = "/work/b", t = 10 }, { n = "a", c = "/work/a", t = 10 } } }, REPOS)
	check("repos: equal ages sort by folder", Layers.view().repos[1].c == "/work/a")
end

-- Only a change in consumer-visible facts advances the revision. ----------------
do
	Layers.reset()
	Layers.merge(nil, ALL)
	Layers.merge("not JSON", ALL)
	Layers.merge({ git = false, rumen = 1, repos = "bad" }, ALL)
	Layers.merge(facts(), OFF)
	Layers.merge({ git = {}, rumen = {}, repos = {} }, ALL)
	check("rev: no accepted change leaves the revision alone", Layers.rev() == 0)
	Layers.merge(facts(), ALL)
	check("rev: one merge changes several parts once", Layers.rev() == 1)
	Layers.merge(facts(), ALL)
	check("rev: equal facts in new tables change nothing", Layers.rev() == 1)
	local changed = facts()
	changed.git["/work/a"].def = true
	Layers.merge(changed, GIT)
	check("rev: a default-branch change counts", Layers.rev() == 2)
	changed.forge["/work/a"].pr = 4
	Layers.merge(changed, FORGE)
	check("rev: a forge count change counts", Layers.rev() == 3)
	changed.repos[1].t = 200
	Layers.merge(changed, REPOS)
	check("rev: a repo commit time change counts", Layers.rev() == 4)
	Layers.merge({ git = {}, rumen = {}, repos = {} }, ALL)
	check("rev: clearing existing facts counts once", Layers.rev() == 5)
	Layers.merge({ git = {}, rumen = {}, repos = {} }, ALL)
	check("rev: clearing empty facts changes nothing", Layers.rev() == 5)
end

-- The host reads the union of the open rosters' requests. -----------------------
do
	Layers.reset()
	Layers.want(1, GIT, { "/work/b", "/work/a", "/work/a", "relative", "" })
	Layers.want(2, RUMEN, { "/work/c", "/work/a" })
	Layers.want(3, REPOS, { "/work/d" })
	Layers.want(4, FORGE, { "/work/e" })
	local on, dirs = Layers.wanted()
	check("wanted: chips union across owners", on.git and on.rumen and on.forge and on.repos)
	check("wanted: folders sort and dedupe, relative folders drop", table.concat(dirs, ",") == "/work/a,/work/b,/work/c,/work/d,/work/e")
	Layers.want(4, nil)
	on, dirs = Layers.wanted()
	Layers.want(1, nil)
	on, dirs = Layers.wanted()
	check("wanted: forgetting an owner removes its chips and exclusive folders", not on.git and on.rumen and on.repos and table.concat(dirs, ",") == "/work/a,/work/c,/work/d")
	Layers.want(2, nil)
	on, dirs = Layers.wanted()
	check("wanted: repos alone asks for no card folders", not on.git and not on.rumen and on.repos and #dirs == 0)
	Layers.want(3, OFF, { "/work/d" })
	on, dirs = Layers.wanted()
	check("wanted: all chips off asks for nothing", not on.git and not on.rumen and not on.repos and #dirs == 0)
	Layers.want(3, GIT)
	on, dirs = Layers.wanted()
	check("wanted: replacing an owner's request forgets its old folders", on.git and #dirs == 0)
end

do
	Layers.reset()
	local dirs: { string } = {}
	for i = Layers.MAX_DIRS + 5, 1, -1 do
		table.insert(dirs, string.format("/work/%03d", i))
	end
	Layers.want(1, GIT, dirs)
	local _, wanted = Layers.wanted()
	check("wanted: sorted before the directory cap", #wanted == Layers.MAX_DIRS and wanted[1] == "/work/001" and wanted[#wanted] == string.format("/work/%03d", Layers.MAX_DIRS))
end

-- Displayed ages round down, with a one-minute minimum. -------------------------
do
	Layers.reset()
	local now = 20000000
	local cases = {
		{ age = -60, text = "1m" },
		{ age = 0, text = "1m" },
		{ age = 59, text = "1m" },
		{ age = 60, text = "1m" },
		{ age = 120, text = "2m" },
		{ age = 3599, text = "59m" },
		{ age = 3600, text = "1h" },
		{ age = 86399, text = "23h" },
		{ age = 86400, text = "1d" },
		{ age = 30 * 86400, text = "30d" },
		{ age = 60 * 86400 - 1, text = "59d" },
		{ age = 60 * 86400, text = "2mo" },
		{ age = 120 * 86400, text = "4mo" },
	}
	for _, case in cases do
		local actual = Layers.ago(now - case.age, now)
		check("ago: " .. case.age .. " seconds", actual == case.text, actual)
	end
end

Layers.reset()
if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
