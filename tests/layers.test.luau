--!strict
-- Run with: luau tests/layers.test.luau
-- The shared layer store: validated facts, partial polls, revisions, the
-- complete repo discovery, roster wants, and the layer providers'
-- answers (docs/reference/layer-providers.md).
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

local ALL: C.LayersAsk = { git = true, forge = true, repos = true }
local OFF: C.LayersAsk = { git = false, forge = false, repos = false }
local GIT: C.LayersAsk = { git = true, forge = false, repos = false }
local FORGE: C.LayersAsk = { git = false, forge = true, repos = false }
local REPOS: C.LayersAsk = { git = false, forge = false, repos = true }

local function facts(): any
	return {
		git = { ["/work/a"] = { b = "topic", def = false, d = 3, a = 2, t = 100 } },
		forge = { ["/work/a"] = { pr = 3, is = 5 } },
		repos = { { n = "a", c = "/work/a", t = 100, s = 3, l = "2026-11-21" } },
	}
end

-- A provider's answer in the documented shape.
local function answer(): any
	return {
		simul_layer = 1,
		label = "Tracker",
		icon = "list-checks",
		title = "Open tickets",
		every = 120,
		dirs = {
			["/work/a"] = { bits = { { text = "P0 1", tone = "bad" }, { text = "8 open", tone = "strong" } }, title = "8 open tickets" },
		},
	}
end

-- Each poll replaces only the parts it asked for. --------------------------------
do
	Layers.reset()
	Layers.merge(facts(), ALL)
	local forge, repos = Layers.view().forge, Layers.view().repos
	Layers.merge({ git = { ["/work/b"] = { b = "main", def = true, d = 0, a = 0, t = 200 } }, forge = {}, repos = {} }, GIT)
	local view = Layers.view()
	check("merge: asked git replaces the old folders", view.git["/work/a"] == nil and view.git["/work/b"].def)
	check("merge: parts not asked keep their facts", view.forge == forge and view.repos == repos and view.forge["/work/a"].pr == 3 and #view.repos == 1)
	local git = view.git
	Layers.merge({ git = {}, forge = {}, repos = {} }, FORGE)
	check("merge: an asked empty part clears it, not the other parts", next(Layers.view().forge) == nil and Layers.view().git == git and Layers.view().repos == repos)
	Layers.merge({ git = false, forge = "bad", repos = 10 }, ALL)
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
	table.insert(raw.repos, { n = "relative", c = "work/relative", t = 100 })
	table.insert(raw.repos, { n = "negative", c = "/negative", t = -1 })
	table.insert(raw.repos, { n = "text time", c = "/text", t = "100" })
	table.insert(raw.repos, { n = "", c = "/empty-name", t = 100 })
	table.insert(raw.repos, { n = 1, c = "/number-name", t = 100 })
	table.insert(raw.repos, { n = "bad folder", c = false, t = 100 })
	table.insert(raw.repos, "not a record")
	Layers.merge(raw, ALL)
	local view = Layers.view()
	local git_count = 0
	for _ in view.git do
		git_count += 1
	end
	check("merge: bad git entries drop, valid facts stay", git_count == 1 and view.git["/work/a"].a == 2)
	check("merge: bad repo entries and relative paths drop", #view.repos == 1 and view.repos[1].c == "/work/a")
	check("merge: repo session count and newest day survive", view.repos[1].s == 3 and view.repos[1].l == "2026-11-21")
	for _, bad in { -1, 1.5, "1", math.huge } do
		raw.repos = { { n = "a", c = "/work/a", t = 100, s = bad, l = "2026-11-21T12" } }
		Layers.merge(raw, REPOS)
		local repo = Layers.view().repos[1]
		check("merge: invalid optional session facts drop, not their repo: " .. tostring(bad), repo ~= nil and repo.s == nil and repo.l == nil)
	end
	raw.repos = { { n = "a", c = "/work/a", t = 100, s = 0 } }
	Layers.merge(raw, REPOS)
	check("merge: zero sessions need no day", Layers.view().repos[1].s == 0 and Layers.view().repos[1].l == nil)
end

do
	Layers.reset()
	Layers.merge({ forge = { ["/work/a"] = { pr = 0, is = 0 }, ["/bad/pr"] = { pr = -1, is = 0 }, ["/bad/is"] = { pr = 1, is = "2" }, ["/bad/missing"] = { pr = 1 } } }, FORGE)
	local forge = Layers.view().forge
	check("merge: zero forge counts stay, bad or missing counts drop the folder", forge["/work/a"] ~= nil and forge["/work/a"].pr == 0 and forge["/bad/pr"] == nil and forge["/bad/is"] == nil and forge["/bad/missing"] == nil)
	Layers.merge({ git = { ["/work/a"] = { b = "a1b2c3d", def = false, d = 0, a = 0, t = 0 } }, forge = {} }, GIT)
	check("merge: a git poll leaves the forge counts", Layers.view().forge["/work/a"] ~= nil)
	check("merge: detached commit names and zero counts stay", Layers.view().git["/work/a"].b == "a1b2c3d" and not Layers.view().git["/work/a"].def)
end

-- Whether the machine can read a forge: only true counts, a change bumps the revision.
do
	Layers.reset()
	check("have: nothing before the first answer", not Layers.view().have.forge)
	Layers.set_have({ forge = "yes" })
	check("have: only true counts", not Layers.view().have.forge and Layers.rev() == 0)
	Layers.set_have({ forge = true })
	check("have: true turns the forge chip on", Layers.view().have.forge and Layers.rev() == 1)
	Layers.set_have({ forge = true })
	check("have: the same answer changes nothing", Layers.rev() == 1)
	Layers.set_have("garbage")
	check("have: a malformed answer keeps the last", Layers.view().have.forge and Layers.rev() == 1)
	Layers.merge(facts(), ALL)
	check("have: a facts poll keeps it", Layers.view().have.forge)
end

-- The directory limit for a facts query must not hide repos from Settings. -----
do
	Layers.reset()
	local repos: { C.LayerRepo } = {}
	for i = 1, Layers.MAX_DIRS + 5 do
		table.insert(repos, { n = "repo-" .. i, c = "/work/repo-" .. i, t = i })
	end
	Layers.merge({ repos = repos }, REPOS)
	local view = Layers.view().repos
	check("repos: the oldest remains available even beyond the query limit", #view == #repos and view[#view].t == 1)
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
	Layers.merge({ git = false, forge = 1, repos = "bad" }, ALL)
	Layers.merge(facts(), OFF)
	Layers.merge({ git = {}, forge = {}, repos = {} }, ALL)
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
	Layers.merge({ git = {}, forge = {}, repos = {} }, ALL)
	check("rev: clearing existing facts counts once", Layers.rev() == 5)
	Layers.merge({ git = {}, forge = {}, repos = {} }, ALL)
	check("rev: clearing empty facts changes nothing", Layers.rev() == 5)
end

-- The host reads the union of the open rosters' requests. -----------------------
do
	Layers.reset()
	Layers.want(1, { git = true }, { "/work/b", "/work/a", "/work/a", "relative", "" })
	Layers.want(2, { tracker = true }, { "/work/c", "/work/a" })
	Layers.want(3, { repos = true }, { "/work/d" })
	Layers.want(4, { forge = true }, { "/work/e" })
	local on, dirs = Layers.wanted()
	check("wanted: chips and the repo discovery flag combine across owners", on.git and on.tracker and on.forge and on.repos)
	check("wanted: folders sort and dedupe, relative folders drop", table.concat(dirs, ",") == "/work/a,/work/b,/work/c,/work/d,/work/e")
	Layers.want(4, nil)
	Layers.want(1, nil)
	on, dirs = Layers.wanted()
	check("wanted: a provider's chip alone asks for its folders", not on.git and on.tracker and on.repos and table.concat(dirs, ",") == "/work/a,/work/c,/work/d")
	Layers.want(2, nil)
	on, dirs = Layers.wanted()
	check("wanted: repos alone asks for no card folders", not on.git and not on.tracker and on.repos and #dirs == 0)
	Layers.want(3, { git = false, repos = false }, { "/work/d" })
	on, dirs = Layers.wanted()
	check("wanted: all chips off asks for nothing", next(on) == nil and #dirs == 0)
	Layers.want(3, { git = true })
	on, dirs = Layers.wanted()
	check("wanted: replacing an owner's request forgets its old folders", on.git and #dirs == 0)
end

do
	Layers.reset()
	local dirs: { string } = {}
	for i = Layers.MAX_DIRS + 5, 1, -1 do
		table.insert(dirs, string.format("/work/%03d", i))
	end
	Layers.want(1, { git = true }, dirs)
	local _, wanted = Layers.wanted()
	check("wanted: sorted before the directory cap", #wanted == Layers.MAX_DIRS and wanted[1] == "/work/001" and wanted[#wanted] == string.format("/work/%03d", Layers.MAX_DIRS))
	local repo_dirs = {}
	for _, dir in dirs do repo_dirs[dir] = true end
	Layers.want(1, { git = true }, dirs, nil, nil, repo_dirs)
	local promoted = string.format("/work/%03d", Layers.MAX_DIRS + 3)
	Layers.want(2, { forge = true }, { "/z/project", promoted })
	local _, mixed = Layers.wanted()
	check("wanted: an existing project on any roster takes priority over repository projects",
		#mixed == Layers.MAX_DIRS and mixed[1] == promoted and mixed[2] == "/z/project"
			and mixed[3] == "/work/001" and mixed[#mixed] == string.format("/work/%03d", Layers.MAX_DIRS - 2))
end

-- Provider ids: a file name part a roster may save, never a built-in. ----------
do
	check("ids: lower case, digits, - and _", Layers.valid_id("rumen") and Layers.valid_id("ci-2") and Layers.valid_id("my_tracker"))
	check("ids: a built-in, upper case, a leading - or a long name is refused",
		not Layers.valid_id("git") and not Layers.valid_id("forge") and not Layers.valid_id("repos") and not Layers.valid_id("Rumen")
			and not Layers.valid_id("-x") and not Layers.valid_id(string.rep("a", 33)) and not Layers.valid_id(""))
	check("ids: a roster saves built-ins and provider ids only", Layers.is_name("git") and Layers.is_name("rumen") and not Layers.is_name("Bad name") and not Layers.is_name(7))
	check("ids: the repo discovery flag is not a chip name", not Layers.is_name("repos"))
end

-- A provider's answer: validated, cut to its bounds, its folders replaced. -----
do
	Layers.reset()
	check("provider: no simul_layer = 1 is refused", Layers.provider_take("tracker", { label = "x" }, true) ~= nil and Layers.provider("tracker") == nil)
	check("provider: no label is refused", Layers.provider_take("tracker", { simul_layer = 1 }, true) ~= nil and Layers.provider("tracker") == nil)
	check("provider: a built-in name is refused", Layers.provider_take("git", answer(), true) ~= nil and Layers.provider("git") == nil)
	local raw = answer()
	raw.dirs["relative/dir"] = { bits = { { text = "1" } } }
	raw.dirs["/work/empty"] = { bits = {} }
	raw.dirs["/work/blank"] = { bits = { { text = "   " }, { text = 3 } } }
	raw.dirs["/work/long"] = { bits = {
		{ text = "a\nb" }, { text = string.rep("x", 40), tone = "loud" }, { text = "3" }, { text = "4" }, { text = "5" },
	} }
	raw.dirs["/work/calm"] = { bits = { { text = "2 open" } }, quiet = true }
	raw.dirs["/work/odd"] = { bits = { { text = "1 open" } }, quiet = "yes" }
	check("provider: a valid answer is taken", Layers.provider_take("tracker", raw, true) == nil)
	local p = Layers.provider("tracker") :: C.LayerProvider
	check("provider: label, icon, title and every", p.label == "Tracker" and p.icon == "list-checks" and p.title == "Open tickets" and p.every == 120)
	check("provider: relative folders and folders with no facts drop",
		p.dirs["relative/dir"] == nil and p.dirs["/work/empty"] == nil and p.dirs["/work/blank"] == nil and p.dirs["/work/a"] ~= nil)
	local long = p.dirs["/work/long"]
	check("provider: at most MAX_BITS facts", long ~= nil and #long.bits == Layers.MAX_BITS)
	check("provider: control characters become spaces, long text is cut, an unknown tone drops",
		long.bits[1].text == "a b" and utf8.len(long.bits[2].text) == Layers.MAX_BIT and string.sub(long.bits[2].text, -3) == "…" and long.bits[2].tone == nil)
	check("provider: a known tone stays", p.dirs["/work/a"].bits[1].tone == "bad")
	check("provider: quiet only when exactly true", p.dirs["/work/calm"].quiet == true and p.dirs["/work/odd"].quiet == nil and p.dirs["/work/a"].quiet == nil)
	local rev = Layers.rev()
	Layers.provider_take("tracker", raw, true)
	check("provider: the same answer changes nothing", Layers.rev() == rev)
	Layers.provider_take("tracker", { simul_layer = 1, label = "Tracker", icon = "list-checks", title = "Open tickets", every = 120 }, false)
	check("provider: a describe answer keeps the folders' facts", Layers.provider("tracker").dirs["/work/a"] ~= nil and Layers.rev() == rev)
	Layers.provider_take("tracker", { simul_layer = 1, label = "Tracker", dirs = {} }, true)
	check("provider: a run that answers no folders clears them", next(Layers.provider("tracker").dirs) == nil and Layers.rev() == rev + 1)
	Layers.provider_take("tracker", { simul_layer = 1, label = "Tracker", icon = "Bad Icon!", every = 5 }, false)
	check("provider: a bad icon falls back, every is clamped", Layers.provider("tracker").icon == "plug" and Layers.provider("tracker").every == Layers.EVERY_MIN)
	Layers.provider_take("alpha", answer(), false)
	check("provider: providers sort by id", Layers.view().providers[1].id == "alpha" and Layers.view().providers[2].id == "tracker")
	Layers.provider_drop("tracker")
	check("provider: a dropped provider leaves the store", Layers.provider("tracker") == nil and #Layers.view().providers == 1)
	for i = 1, Layers.MAX_PROVIDERS do
		Layers.provider_take("p" .. i, answer(), false)
	end
	check("provider: no more than MAX_PROVIDERS", #Layers.view().providers == Layers.MAX_PROVIDERS)
end

-- Forge counts a provider fills: only the folders asked, Simul's own win. -------
do
	Layers.reset()
	check("forge: no folder is missing before Simul's own read", #Layers.forge_missing({ "/work/a", "/work/b" }) == 0)
	Layers.merge({ forge = { ["/work/a"] = { pr = 1, is = 1 } } }, { git = false, forge = true, repos = false, dirs = { "/work/a", "/work/b", "/work/c" } })
	local missing = Layers.forge_missing({ "/work/a", "/work/b", "/work/c", "/work/new" })
	check("forge: the folders Simul's read covered and did not answer are missing; a folder it has not read is not",
		table.concat(missing, ",") == "/work/b,/work/c")
	local raw = answer()
	raw.forge = { ["/work/a"] = { pr = 9, is = 9 }, ["/work/b"] = { pr = 2, is = 0 }, ["/work/x"] = { pr = 5, is = 5 } }
	Layers.provider_take("tracker", raw, false)
	check("forge: a provider that answers forge turns the chip on", Layers.view().have.forge and Layers.provider("tracker").forge)
	check("forge: a describe answer fills no counts", Layers.view().forge["/work/b"] == nil)
	Layers.provider_take("tracker", raw, true, missing)
	local forge = Layers.view().forge
	check("forge: Simul's own count wins", forge["/work/a"].pr == 1)
	check("forge: the provider fills an asked folder", forge["/work/b"] ~= nil and forge["/work/b"].pr == 2)
	check("forge: a folder not asked stays empty", forge["/work/x"] == nil)
	local rev = Layers.rev()
	Layers.merge({ forge = { ["/work/a"] = { pr = 1, is = 1 } } }, { git = false, forge = true, repos = false, dirs = { "/work/a", "/work/b", "/work/c" } })
	raw.forge["/work/a"] = { pr = 3, is = 3 }
	Layers.provider_take("tracker", raw, true, { "/work/a", "/work/b" })
	check("forge: a provider count that Simul's own count hides renders nothing new", Layers.rev() == rev and Layers.view().forge["/work/a"].pr == 1)
	Layers.provider_take("tracker", answer(), false)
	check("forge: a provider that stops answering forge takes its counts and the chip's source with it",
		Layers.view().forge["/work/b"] == nil and not Layers.view().have.forge and not Layers.provider("tracker").forge)
	Layers.provider_drop("tracker")
	check("forge: dropping the provider drops its counts and its source", Layers.view().forge["/work/b"] == nil and not Layers.view().have.forge)
end

-- Values and views (docs/reference/layer-providers.md): optional, checked,
-- and dropped rather than refused when out of shape.
do
	Layers.reset()
	local trend: { number } = {}
	for i = 1, 40 do table.insert(trend, i) end
	local raw = {
		simul_layer = 1, label = "Usage",
		cols = { { id = "cost", label = "7 days", kind = "money" }, { id = "cache", label = "Cache", kind = "meter" }, { id = "days", label = "Per day", kind = "trend" },
			{ id = "Bad Id", label = "x" }, { id = "cost", label = "again" }, { id = "nolabel" }, { id = "-own", label = "Mark" } },
		totals = { { label = "Today", value = "$4.30", sub = "+56%", tone = "warn" }, { label = "no value" } },
		view = { shape = "bars", span = 2, bar = "cost", place = "line" },
		dirs = { ["/w/a"] = { bits = { { text = "$23.50" } }, vals = { cost = 23.5, cache = 1.4, days = trend, other = 1 } } },
	}
	check("values: a provider with cols, totals and a view is taken", Layers.provider_take("usage", raw, true) == nil)
	local p = Layers.provider("usage") :: any
	local ids: { string } = {}
	for _, c in p.cols do table.insert(ids, c.id) end
	check("values: cols keep valid, unique, labelled ids", table.concat(ids, ",") == "cost,cache,days")
	check("values: a total needs a label and a value", #p.totals == 1 and p.totals[1].tone == "warn")
	check("values: the view is kept, its bar naming a col; an old span is ignored", p.view.shape == "bars" and (p.view :: any).span == nil and p.view.bar == "cost" and p.view.place == "line")
	local vals = p.dirs["/w/a"].vals
	check("values: a meter is clamped, a trend keeps its last points, unknown values go",
		vals.cost == 23.5 and vals.cache == 1 and #vals.days == Layers.MAX_TREND and vals.days[1] == 11 and vals.other == nil)
	raw.view = { shape = "pie", span = 7, bar = "nope", place = "head" }
	raw.cols = "x"
	Layers.provider_take("usage", raw, true)
	p = Layers.provider("usage") :: any
	check("values: a view out of shape is dropped; no cols, no vals", p.view == nil and p.cols == nil and p.dirs["/w/a"].vals == nil)
	check("values: agents and history are no provider's to take", not Layers.valid_id("agents") and not Layers.valid_id("history"))
end

-- Facts from values, header defaults and options (0.196.0).
do
	Layers.reset()
	local raw = {
		simul_layer = 1, label = "omp",
		cols = { { id = "cost", label = "Cost", kind = "money", unit = "dollars" }, { id = "sessions", label = "Sessions", unit = "sessions", unit_one = "session" },
			{ id = "days", label = "Per day", kind = "trend" } },
		view = { facts = { "days", "sessions", "cost", "sessions", "nope" }, head = { "cost" } },
		options = { window = { label = "Window", values = { "24h", "7d", "30d", "7d" }, default = "7d" }, alone = { values = { "x" } }, bad = { values = { "a", "b" }, default = "z" } },
		dirs = { ["/w/a"] = { vals = { cost = 4, sessions = 1 }, tones = { cost = "warn", sessions = "loud" } } },
	}
	check("values: a provider with values, facts and options is taken", Layers.provider_take("omp", raw, false) == nil)
	local p = Layers.provider("omp") :: any
	check("values: unit and unit_one follow a number; money takes no unit", p.cols[1].unit == nil and p.cols[2].unit == "sessions" and p.cols[2].unit_one == "session")
	check("values: view.facts keeps known cols once, never a trend; view.head the same", table.concat(p.view.facts, ",") == "sessions,cost" and table.concat(p.view.head, ",") == "cost")
	local ids: { string } = {}
	for _, o in p.options do table.insert(ids, o.id) end
	check("options: one value is no choice; a bad default is the first value; in id order", table.concat(ids, ",") == "bad,window" and p.options[1].default == "a")
	check("options: values once each", table.concat(p.options[2].values, ",") == "24h,7d,30d")
	Layers.provider_take("omp", raw, true)
	local a = (Layers.provider("omp") :: any).dirs["/w/a"]
	check("values: a folder with values and no bits shows; only known tones stay", a ~= nil and #a.bits == 0 and a.tones.cost == "warn" and a.tones.sessions == nil)
	local opts, key = Layers.options("omp")
	check("options: with no choice, the defaults", (opts :: any).window == "7d" and key == "bad=1:a&window=2:7d")
	Layers.want(2, { omp = true }, {}, nil, { omp = { window = "30d" } })
	Layers.want(1, { omp = true }, {}, nil, { omp = { window = "24h" } })
	check("options: the lowest roster pane's choice wins", (Layers.options("omp") :: any).window == "24h")
	Layers.want(1, { omp = true }, {}, nil, { omp = { window = "1y" } })
	check("options: a value the provider does not offer gives way to the next roster's", (Layers.options("omp") :: any).window == "30d")
	raw.options = nil
	Layers.provider_take("omp", raw, true)
	check("options: a run keeps the describe answer's options", (Layers.provider("omp") :: any).options ~= nil)
	Layers.provider_take("omp", { simul_layer = 1, label = "omp" }, false)
	local kept = Layers.provider("omp") :: any
	check("values: a describe call keeps the last run's cols and view with its folders", kept.cols ~= nil and #kept.cols == 3 and kept.view.facts ~= nil and kept.dirs["/w/a"] ~= nil)
	Layers.provider_take("lead", { simul_layer = 1, label = "Lead", cols = { { id = "_cost", label = "Cost" } } }, false)
	check("values: a col id may start with _ (version 1)", (Layers.provider("lead") :: any).cols[1].id == "_cost")
end

-- Context: what a provider asks for in `wants`, for its folders. ----------------
do
	Layers.reset()
	local function past(): { [string]: { C.PastSession } }
		return { ["/work/a"] = { { file = "x", title = "Fix\nthe build", at = 500 }, { file = "y", title = "Old", at = 100 } } }
	end
	Layers.provider_take("plain", { simul_layer = 1, label = "Plain" }, false)
	check("context: a provider that wants nothing gets none", Layers.context("plain", { "/work/a" }, past) == nil and Layers.provider("plain").wants == nil)
	Layers.provider_take("ctx", { simul_layer = 1, label = "Ctx", wants = { "past", "lanes", "weather", "git", "lanes", 3 } }, false)
	check("context: known kinds only, once each, sorted", table.concat(Layers.provider("ctx").wants :: { string }, ",") == "git,lanes,past")
	Layers.set_context_git({ git = { ["/work/a"] = { b = "topic", def = false, d = 2, a = 1, t = 400 } } })
	Layers.merge({ git = { ["/work/a"] = { b = "chip", def = false, d = 9, a = 0, t = 1 } } }, { git = true, forge = false, repos = false })
	Layers.want(1, { ctx = true }, { "/work/a", "/work/b" }, { ["/work/a"] = { needs = 1, working = 0, idle = 2 } })
	Layers.want(2, { ctx = true }, { "/work/a" }, { ["/work/a"] = { needs = 0, working = 3, idle = 1 } })
	local ctx, key = Layers.context("ctx", { "/work/a", "/work/b" }, past)
	local a = (ctx :: any).lanes["/work/a"]
	check("context: lanes take the most any roster counts; a folder with no agent counts zero",
		a.needs == 1 and a.working == 3 and a.idle == 2 and (ctx :: any).lanes["/work/b"].needs == 0)
	local g = (ctx :: any).git["/work/a"]
	check("context: git names its fields", g.branch == "topic" and g.default == false and g.changed == 2 and g.ahead == 1 and g.last_commit == 400 and (ctx :: any).git["/work/b"] == nil)
	Layers.want(3, { git = true }, {})
	local chip = Layers.context("ctx", { "/work/a" }, past)
	check("context: with the git chip on, git comes from the chip's read; else from the providers' own", (chip :: any).git["/work/a"].branch == "chip")
	Layers.want(3, nil)
	local p = (ctx :: any).past["/work/a"]
	check("context: past gives the count and the last session", p.sessions == 2 and p.last_at == 500 and p.last_title == "Fix the build")
	local _, same = Layers.context("ctx", { "/work/a", "/work/b" }, past)
	Layers.want(2, { ctx = true }, { "/work/a" }, { ["/work/a"] = { needs = 0, working = 4, idle = 1 } })
	local _, moved = Layers.context("ctx", { "/work/a", "/work/b" }, past)
	check("context: the key stays for the same context and moves with it", same == key and moved ~= key)
	check("context: a provider that wants git and is on makes the host read git", Layers.wants_git({ ctx = true }) and not Layers.wants_git({ plain = true }))
	Layers.provider_take("ctx", { simul_layer = 1, label = "Ctx", dirs = {} }, true)
	check("context: a run without wants keeps what the describe answer asked for", table.concat(Layers.provider("ctx").wants :: { string }, ",") == "git,lanes,past")
end

do
	Layers.reset()
	local app, repo = "/private/tmp/app", "/work/repo"
	local dirs = { app, repo }
	local probe: any = { total = 100, at = 77, ok = true, baseline = 70, config_here = true }
	local probes = { ["/tmp/app"] = probe }
	Layers.provider_take("ctx", { simul_layer = 2, label = "Ctx", wants = { "areas", "checks", "carded" } }, false)
	Layers.want(1, { ctx = true }, dirs, nil, nil, { [repo] = true }, { [app] = "apps" })
	local function snapshot(budget: number?): (any, string)
		return Layers.context("ctx", dirs, function() error("unexpected past read") end, probes, budget)
	end
	local ctx, key = snapshot(nil)
	local summary = ctx.checks[app]
	check("context: only completed probe summaries, keyed by the request folder", summary ~= nil and summary.total == 100
		and summary.shared == 70 and summary.own == 30 and summary.above == 0 and summary.at == 77
		and summary.failing == 0 and summary.baseline == nil and summary.config_here == nil and ctx.checks[repo] == nil)
	check("context: a repo-only folder is not carded; omit folders with no area", ctx.carded[app] == true and ctx.carded[repo] == false
		and ctx.areas[app] == "apps" and ctx.areas[repo] == nil)
	local over, budget_key = snapshot(99)
	check("context: a changed check count changes the key without a new probe", over.checks[app].failing == 1 and budget_key ~= key)
	probe.busy = true
	local busy, busy_key = snapshot(nil)
	check("context: a running probe gives no summary", busy.checks[app] == nil and busy_key ~= key)
	probe.busy = nil
	Layers.want(2, { ctx = true }, { repo }, nil, nil, nil, { [app] = "other" })
	local promoted, promoted_key = snapshot(nil)
	check("context: a card on another roster takes priority", promoted.carded[repo] and promoted_key ~= key)
	Layers.want(1, { ctx = true }, dirs, nil, nil, { [repo] = true }, { [app] = "tools" })
	local moved, moved_key = snapshot(nil)
	check("context: the lowest roster's named area wins and a move changes the key", moved.areas[app] == "tools" and moved_key ~= promoted_key)
end

do
	Layers.reset()
	local raw = answer()
	raw.simul_layer = 2
	local a = raw.dirs["/work/a"]
	a.weight = 0
	a.bits = { { text = "first", kind = "branch" }, { text = "second", kind = "branch", tone = "bad" }, { text = "plain", kind = "nonsense" } }
	raw.dirs["/work/b"] = { bits = { { text = "review", kind = "pr" } }, weight = 3 }
	local run = { kind = "draft", key = "explain", prompt_from = "run" }
	raw.actions = { run }
	a.actions = { { kind = "draft", prompt_from = "run" }, run }
	a.items = { { key = "issue", text = "Issue", actions = { run } } }
	Layers.provider_take("tracker", raw, true)
	local p = Layers.provider("tracker") :: any
	local Facts = require("../lib/facts")
	local col = Facts.columns({ layers = Layers.view(), on = { agents = false, history = false, tracker = true }, now = 1 } :: any)[1]
	local lines = Facts.lines(col, { "/work/a", "/work/b" })
	check("v2: an explicit weight, even zero, takes priority over a bit tone", lines[1].cwd == "/work/b" and lines[2].cell.weight == 0)
	require("../lib/ui").use(require("./helpers/fake_ui").ui)
	local nodes = require("../lib/v_projects").bit_nodes(col.cells["/work/a"])
	check("v2: repeated looks draw both bits with distinct keys; an unknown look stays plain",
		nodes[1].p.class == "ar-lb is-branch" and nodes[2].p.class == "ar-lb is-branch is-bad"
		and nodes[1].p.key == "br" and nodes[2].p.key ~= "br" and nodes[3].p.class == "ar-lb")
	check("v2: a deferred draft needs a key, even on a folder", #p.dirs["/work/a"].actions == 1 and p.dirs["/work/a"].actions[1].key == "explain"
		and p.actions[1].prompt_from == "run" and p.dirs["/work/a"].items[1].actions[1].prompt_from == "run")
	for _, bad in { 0.5, -1, 4, "3" } do
		a.weight = bad
		Layers.provider_take("tracker", raw, true)
		check("v2: an invalid weight falls back to the tone: " .. tostring(bad), (Layers.provider("tracker") :: any).dirs["/work/a"].weight == nil)
	end
	Layers.provider_take("tracker", raw, true, nil, true, true)
	local pushed = Layers.provider("tracker") :: any
	check("pushed: a deferred draft is absent at every level", pushed.actions == nil and pushed.dirs["/work/a"].actions == nil
		and pushed.dirs["/work/a"].items[1].actions == nil)
	raw.simul_layer = 1
	Layers.provider_take("tracker", raw, true)
	local legacy = (Layers.provider("tracker") :: any).dirs["/work/b"]
	check("v1: kind and weight do not change the legacy look or order", legacy.bits[1].kind == nil and legacy.weight == nil)
end

-- Version 2: items, actions, a stacked col and a mark; version 1 drops them.
do
	Layers.reset()
	local Sources = require("../lib/layer_sources")
	local function v2(version: number): any
		return {
			simul_layer = version,
			label = "Rumen",
			cols = {
				{ id = "total", label = "Total", kind = "tokens", stack = { "own", "above" } },
				{ id = "own", label = "Own", kind = "tokens" },
				{ id = "above", label = "Above", kind = "tokens" },
				{ id = "days", label = "Days", kind = "trend" },
				{ id = "bad", label = "Bad", stack = { "own", "days" } },
				{ id = "many", label = "Many", stack = { "own", "above", "total", "days" } },
			},
			view = { shape = "bars", bar = "total", mark = { value = 24000, label = "Budget 24k" } },
			actions = {
				{ kind = "refresh", label = "Run all" },
				{ kind = "draft", label = "No folder", prompt = "x" },
				{ kind = "draft", label = "Triage", prompt = "Triage\n\tall", cwd = "/work" },
			},
			dirs = {
				["/work/a"] = {
					bits = { { text = "2 open", tone = "bad" } },
					vals = { total = 3000, own = 1000, above = 2000 },
					actions = { { kind = "open", path = "/work/a/RUMEN.md" }, { kind = "open", path = "RUMEN.md" }, { kind = "launch", label = "x" } },
					items = {
						{ key = "f1", text = "Fix the flaky test", sub = "tests/a.sh", tone = "bad", actions = {
							{ kind = "draft", label = "Fix", prompt = "Fix f1", key = "fix" },
							{ kind = "draft", label = "Again", prompt = "dup", key = "fix" },
							{ kind = "draft", label = "Elsewhere", prompt = "x", cwd = "work/b" },
						} },
						{ text = "Read the log" },
						{ key = "f1", text = "Same key" },
						{ key = "nothing" },
					},
				},
			},
		}
	end
	check("v2: simul_layer 3 is refused", Layers.provider_take("rumen", (function() local r = v2(1); r.simul_layer = 3; return r end)(), true) ~= nil)
	check("v2: a version 2 answer is taken", Layers.provider_take("rumen", v2(2), true) == nil)
	local p = Layers.provider("rumen") :: C.LayerProvider
	local cols = p.cols :: { C.LayerCol }
	check("v2: a stack of two amounts is kept", table.concat(cols[1].stack or {}, ",") == "own,above")
	check("v2: a stack with a trend part or more than three parts is dropped", cols[5].stack == nil and cols[6].stack == nil)
	check("v2: the mark comes with a stacked col", p.view ~= nil and p.view.mark ~= nil and p.view.mark.value == 24000 and p.view.mark.label == "Budget 24k")
	local head = p.actions or {}
	check("v2: the header keeps a refresh and a draft with its own folder, not one without", #head == 2 and head[1].kind == "refresh" and head[1].icon == "refresh" and head[2].cwd == "/work")
	check("v2: a draft's prompt keeps its line breaks and tabs", head[2].prompt == "Triage\n\tall")
	local cell = p.dirs["/work/a"]
	local acts = cell.actions or {}
	check("v2: an open needs an absolute path; an unknown kind is dropped", #acts == 1 and acts[1].path == "/work/a/RUMEN.md" and acts[1].icon == "file" and acts[1].title == "Open /work/a/RUMEN.md")
	local items = cell.items or {}
	check("v2: items keep their order, a key defaults to the text, a taken key or no text drops one", #items == 2 and items[1].key == "f1" and items[1].tone == "bad" and items[1].sub == "tests/a.sh" and items[2].key == "Read the log")
	local item_acts = items[1].actions or {}
	check("v2: an item's second action with the same key and a draft with a relative folder are dropped", #item_acts == 1 and item_acts[1].key == "fix")
	Layers.provider_take("rumen", { simul_layer = 2, label = "Rumen" }, false)
	check("v2: a describe answer keeps the last run's header actions", #((Layers.provider("rumen") :: C.LayerProvider).actions or {}) == 2)
	local many: any = v2(2)
	many.dirs["/work/a"].items = {}
	for n = 1, 12 do table.insert(many.dirs["/work/a"].items, { text = "item " .. n }) end
	many.dirs["/work/a"].actions = { { kind = "refresh" }, { kind = "refresh" }, { kind = "refresh" }, { kind = "refresh" } }
	Layers.provider_take("rumen", many, true)
	local big = (Layers.provider("rumen") :: C.LayerProvider).dirs["/work/a"]
	check("v2: at most 8 items and 3 actions", #(big.items or {}) == 8 and #(big.actions or {}) == 3)
	Layers.provider_take("rumen", v2(1), true)
	local old = Layers.provider("rumen") :: C.LayerProvider
	local old_cell = old.dirs["/work/a"]
	check("v2: a version 1 answer drops items, actions, stacks and the mark", old.actions == nil and old_cell.items == nil and old_cell.actions == nil and (old.cols :: { C.LayerCol })[1].stack == nil and (old.view :: C.LayerView).mark == nil)
	local src = Sources.provider(old)
	check("v2: a provider's refresh is asked for once", not Layers.kicked("rumen") and (function() (src.refresh :: any)({ "/work/a" }); return true end)() and Layers.kicked("rumen") and not Layers.kicked("rumen"))
	local odd: any = v2(2)
	local spaces = string.rep(" ", 200000)
	odd.dirs["/work/a"].vals = { total = 10, own = -10, above = 20 }
	odd.view.mark = { value = 1.75e308, label = "Huge" }
	odd.dirs["/work/a"].items = { { key = "fix", text = "One", actions = {
		{ kind = "draft", label = "Old", prompt = "a" .. spaces .. "b" .. spaces, key = " fix" },
		{ kind = "draft", label = "New", prompt = "c", key = "fix" },
	} } }
	local t0 = os.clock()
	Layers.provider_take("rumen", odd, true)
	local spent = os.clock() - t0
	local cell_odd = (Layers.provider("rumen") :: C.LayerProvider).dirs["/work/a"]
	local acts_odd = ((cell_odd.items or {})[1] or {} :: any).actions or {}
	check("v2: a prompt with a long run of spaces is cut, then trimmed, fast", spent < 0.5 and acts_odd[1] ~= nil and acts_odd[1].prompt == "a…", tostring(spent))
	check("v2: keys that differ only in spaces stay two actions", #acts_odd == 2 and acts_odd[1].key == " fix" and acts_odd[2].key == "fix")
	check("v2: a stacked col whose part is below 0 shows no part and no total", (cell_odd.vals or {}).own == nil and (cell_odd.vals or {}).above == nil and (cell_odd.vals or {}).total == nil)
	check("v2: a mark too large for the bars' scale is dropped", ((Layers.provider("rumen") :: C.LayerProvider).view :: C.LayerView).mark == nil)
	local sums: any = v2(2)
	sums.dirs["/work/a"].vals = { total = 5000, own = 1000, above = 2000 }
	Layers.provider_take("rumen", sums, true, nil, true)
	local sums_vals = (Layers.provider("rumen") :: C.LayerProvider).dirs["/work/a"].vals or {}
	check("v2: a stacked total its parts do not add up to goes with its parts", sums_vals.total == nil and sums_vals.own == nil and sums_vals.above == nil)
	Layers.provider_take("rumen", { simul_layer = 2, label = "Rumen", forge = {} }, true, { "/work/b" }, false)
	check("v2: a forge-only run without dirs keeps the project facts", (Layers.provider("rumen") :: C.LayerProvider).dirs["/work/a"] ~= nil)
	Layers.provider_take("rumen", { simul_layer = 2, label = "Rumen" }, true, nil, true)
	check("v2: a run for folders without dirs leaves no facts, so no old action can run", next((Layers.provider("rumen") :: C.LayerProvider).dirs) == nil)
end

-- A pushed layer (a file, not a program): no context, options or forge,
-- and its source has no refresh, so its refresh buttons are left out.
do
	Layers.reset()
	local Sources = require("../lib/layer_sources")
	local raw = {
		simul_layer = 2, label = "CI", wants = { "lanes" }, forge = {},
		options = { window = { values = { "1d", "7d" } } },
		actions = { { kind = "refresh", label = "Run" }, { kind = "draft", label = "Triage", prompt = "x", cwd = "/work" } },
		dirs = { ["/work/a"] = { bits = { { text = "red", tone = "bad" } } } },
	}
	check("pushed: a file's answer is taken", Layers.provider_take("ci", raw, true, nil, true, true) == nil)
	local p = Layers.provider("ci") :: C.LayerProvider
	check("pushed: it takes no context, options or forge", p.pushed == true and p.wants == nil and p.options == nil and p.forge == false)
	check("pushed: its facts and actions stay", p.dirs["/work/a"] ~= nil and #(p.actions or {}) == 2)
	check("pushed: its source cannot refresh", Sources.provider(p).refresh == nil)
	Layers.provider_take("ci", { simul_layer = 1, label = "CI program" }, false)
	local program = Layers.provider("ci") :: C.LayerProvider
	check("pushed: a program with the same id inherits none of the file's facts or actions", program.pushed == nil and next(program.dirs) == nil and program.actions == nil and Sources.provider(program).refresh ~= nil)
end

Layers.reset()
if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
