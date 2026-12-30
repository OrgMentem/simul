--!strict
-- Run with: luau tests/layers.test.luau
-- The shared layer store: validated facts, partial polls, revisions, the
-- complete repo discovery, roster wants, and the layer providers'
-- answers (docs/reference/layer-providers.md).
local C = require("../lib/contracts")
local Layers = require("../lib/layers")
require("../lib/layer_act").sha256 = require("./helpers/fake_sha256")

local T = require("./helpers/check")
local check = T.check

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

-- A long run of spaces inside a text is cut like any other, in one pass.
do
	local s = "a" .. string.rep(" ", 200000) .. "b"
	T.fast("merge: a subject with 200000 spaces inside is cut to 200 characters, fast", 5, function()
		Layers.reset()
		Layers.merge({ git = { ["/work/a"] = { b = "main", def = true, d = 0, a = 0, t = 200, s = s } }, forge = {}, repos = {} }, GIT)
		return Layers.view().git["/work/a"].s == "a" .. string.rep(" ", 198) .. "…"
	end)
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
	Layers.merge({ repos = { { n = "active", c = "/work/active", t = 0, session_at = 1000 } }, repos_partial = true }, REPOS)
	check("merge retains exact session activity and marks a partial feed",
		Layers.view().repos[1].session_at == 1000 and Layers.view().repos_partial == true)
	Layers.merge({ repos = {}, repos_partial = false }, REPOS)
	check("a complete empty feed clears both the cards and partial mark",
		#Layers.view().repos == 0 and Layers.view().repos_partial == nil)
end

do
	Layers.reset()
	Layers.merge({ forge = { ["/work/a"] = { pr = 0, is = 0, u = "github.com/acme/a" }, ["/work/b"] = { pr = 1, is = 0, u = "github.com/acme/../b" }, ["/bad/pr"] = { pr = -1, is = 0 }, ["/bad/is"] = { pr = 1, is = "2" }, ["/bad/missing"] = { pr = 1 } } }, FORGE)
	local forge = Layers.view().forge
	check("merge: zero forge counts stay, bad or missing counts drop the folder", forge["/work/a"] ~= nil and forge["/work/a"].pr == 0 and forge["/bad/pr"] == nil and forge["/bad/is"] == nil and forge["/bad/missing"] == nil)
	check("merge: Simul's own forge read keeps a repository of three plain parts only", forge["/work/a"].u == "github.com/acme/a" and forge["/work/b"] ~= nil and forge["/work/b"].u == nil)
	Layers.merge({ git = { ["/work/a"] = { b = "a1b2c3d", def = false, d = 0, a = 0, t = 0 } }, forge = {} }, GIT)
	check("merge: a git poll leaves the forge counts", Layers.view().forge["/work/a"] ~= nil)
	check("merge: detached commit names and zero counts stay", Layers.view().git["/work/a"].b == "a1b2c3d" and not Layers.view().git["/work/a"].def)
end

do
	Layers.reset()
	Layers.merge({ forge = { ["/work/p"] = { pr = 1, is = 0, u = "git.example.test:3000/acme/p" }, ["/work/q"] = { pr = 1, is = 0, u = "git.example.test:/acme/q" },
		["/work/r"] = { pr = 1, is = 0, u = "git.example.test:3x/acme/r" } } }, FORGE)
	local ported = Layers.view().forge
	check("merge: a repository on an https port keeps it; a bare or bad port drops the repository",
		ported["/work/p"].u == "git.example.test:3000/acme/p" and ported["/work/q"].u == nil and ported["/work/r"].u == nil)
end

do
	Layers.reset()
	local raw = facts()
	local g = raw.git["/work/a"]
	local f = raw.forge["/work/a"]
	local clipped = string.rep("界", 199) .. "…"
	g.s = string.rep("界", 201)
	g.f = { { x = "bad", p = "ignored" }, { x = "AM", p = "" }, { x = ".M", p = "  src\tfile  " } }
	g.c = { { h = "not a hash", s = "Ignored" }, { h = "abc0000", s = "" }, { h = "abc0009", s = "  First\ncommit  " } }
	f.prs = { { n = 0, t = "Ignored", u = "https://example.test/0" }, { n = 1.5, t = "Ignored", u = "https://example.test/1" } }
	f.iss = {
		{ n = 1, t = "HTTP", u = "http://example.test/issue/1" },
		{ n = 2, t = "Bad host", u = "https://user@example.test/issue/2" },
		{ n = 3, t = false, u = "https://example.test/issue/3" },
		{ n = 4, t = " Issue\ntitle ", u = "https://example.test/issue/4" },
	}
	for i = 1, 9 do
		table.insert(g.f, { x = "??", p = "path" .. i })
		table.insert(g.c, { h = "abc000" .. i, s = "Commit " .. i })
		table.insert(f.prs, { n = i + 10, t = string.rep("界", 201), u = "https://example.test/pull/" .. i })
	end
	Layers.merge(raw, ALL)
	local git = Layers.view().git["/work/a"]
	local forge = Layers.view().forge["/work/a"]
	local paths, commits, prs, iss = git.f or {}, git.c or {}, forge.prs or {}, forge.iss or {}
	check("git details: keep a cleaned subject and the first eight valid paths in order",
		git.s == clipped and #paths == 8 and paths[1].x == ".M" and paths[1].p == "src file" and paths[8].p == "path7")
	check("git details: keep the first eight valid commits in order, with cleaned subjects",
		#commits == 8 and commits[1].h == "abc0009" and commits[1].s == "First commit" and commits[8].s == "Commit 7")
	check("forge lists: keep valid HTTPS page URLs, clean titles, preserve order and cap at eight",
		#prs == 8 and prs[1].t == clipped and prs[8].n == 18
			and #iss == 1 and iss[1].n == 4 and iss[1].t == "Issue title" and iss[1].u == "https://example.test/issue/4")
	local rev = Layers.rev()
	Layers.merge(raw, ALL)
	check("read details: equal lists do not change the revision", Layers.rev() == rev)
	g.c[3].s = "New subject"
	Layers.merge(raw, GIT)
	check("git details: a change in a commit line changes the revision", Layers.rev() == rev + 1)
	f.iss[4].t = "New title"
	Layers.merge(raw, FORGE)
	check("forge lists: a change in an issue line changes the revision", Layers.rev() == rev + 2)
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
	Layers.set_have({})
	Layers.set_have({ forge = 0 })
	check("have: a malformed answer keeps the last", Layers.view().have.forge and Layers.rev() == 1)
	Layers.merge(facts(), ALL)
	check("have: a facts poll keeps it", Layers.view().have.forge)
	Layers.set_have({ forge = false })
	check("have: an explicit false removes the source", not Layers.view().have.forge)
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
		table.insert(dirs, string.format("/work/%04d", i))
	end
	Layers.want(1, { git = true }, dirs)
	local _, wanted, provider = Layers.wanted()
	check("wanted: git gets every folder; only the provider request has a safety cap",
		#wanted == #dirs and #provider == 1000 and provider[1] == "/work/0001" and provider[#provider] == "/work/1000")
	local repo_dirs = {}
	for _, dir in dirs do repo_dirs[dir] = true end
	local promoted = string.format("/work/%04d", Layers.MAX_DIRS + 3)
	-- The first roster shows two repo-only cards. The second shows an
	-- existing project and also holds `promoted` as a hidden project.
	Layers.want(1, { git = true }, dirs, nil, nil, repo_dirs, nil, nil, { [promoted] = true, ["/work/0002"] = true })
	Layers.want(2, { forge = true }, { "/z/shown", "/z/hidden", promoted }, nil, nil, nil, nil, nil, { ["/z/shown"] = true })
	local _, mixed, capped, shown = Layers.wanted()
	check("wanted: any roster can supply each priority; paths break ties within each group",
		#mixed == #dirs + 2 and #capped == 1000 and shown == 3
			and table.concat(capped, ",", 1, 5) == promoted .. ",/z/shown,/work/0002,/z/hidden,/work/0001")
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
	local bits = { { text = "a\nb" }, { text = string.rep("界", 201), tone = "loud" } }
	for i = 3, 65 do table.insert(bits, { text = tostring(i) }) end
	raw.dirs["/work/long"] = { bits = bits }
	raw.dirs["/work/calm"] = { bits = { { text = "2 open" } }, quiet = true }
	raw.dirs["/work/odd"] = { bits = { { text = "1 open" } }, quiet = "yes" }
	check("provider: a valid answer is taken", Layers.provider_take("tracker", raw, true) == nil)
	local p = Layers.provider("tracker") :: C.LayerProvider
	check("provider: label, icon, title and every", p.label == "Tracker" and p.icon == "list-checks" and p.title == "Open tickets" and p.every == 120)
	check("provider: relative folders and folders with no facts drop",
		p.dirs["relative/dir"] == nil and p.dirs["/work/empty"] == nil and p.dirs["/work/blank"] == nil and p.dirs["/work/a"] ~= nil)
	local long = p.dirs["/work/long"]
	check("provider: keep the first 64 facts in order", long ~= nil and #long.bits == 64 and long.bits[64].text == "64")
	check("provider: replace controls, cut long UTF-8 text at a character boundary, drop an unknown tone",
		long.bits[1].text == "a b" and long.bits[2].text == string.rep("界", 199) .. "…" and long.bits[2].tone == nil)
	check("provider: a known tone stays", p.dirs["/work/a"].bits[1].tone == "bad")
	check("provider: quiet only when exactly true", p.dirs["/work/calm"].quiet == true and p.dirs["/work/odd"].quiet == nil and p.dirs["/work/a"].quiet == nil)
	local rev = Layers.rev()
	Layers.provider_take("tracker", raw, true)
	check("provider: the same answer changes nothing", Layers.rev() == rev)
	check("provider: a malformed folder map is not an answer of no folders",
		Layers.provider_take("tracker", { simul_layer = 1, label = "Tracker", dirs = false }, true, nil, true) ~= nil
			and Layers.provider("tracker").dirs["/work/a"] ~= nil and Layers.rev() == rev)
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
	for i = 1, 70 do
		Layers.provider_take("p" .. i, answer(), false)
	end
	check("provider: registration has no count cap", #Layers.view().providers == 71 and Layers.provider("p70") ~= nil)
end

-- Forge counts a provider fills: only the folders asked, Simul's own win. -------
do
	Layers.reset()
	Layers.want(1, { forge = true }, { "/work/a", "/work/b", "/work/c", "/work/new" })
	check("forge: no folder is missing before Simul's own read", #Layers.forge_missing({ "/work/a", "/work/b" }) == 0)
	Layers.merge({ forge = { ["/work/a"] = { pr = 1, is = 1 } } }, { git = false, forge = true, repos = false, dirs = { "/work/a", "/work/b", "/work/c" } })
	local missing = Layers.forge_missing({ "/work/a", "/work/b", "/work/c", "/work/new" })
	check("forge: the folders Simul's read covered and did not answer are missing; a folder it has not read is not",
		table.concat(missing, ",") == "/work/b,/work/c")
	local raw = answer()
	raw.forge = { ["/work/a"] = { pr = 9, is = 9 }, ["/work/b"] = { pr = 2, is = 0, u = "github.com/acme/b" }, ["/work/x"] = { pr = 5, is = 5 } }
	raw.forge["/work/b"].prs = { { n = 1, t = "Provider PR", u = "https://github.com/acme/b/pull/1" } }
	raw.forge["/work/b"].iss = { { n = 2, t = "Provider issue", u = "https://github.com/acme/b/issues/2" } }
	Layers.provider_take("tracker", raw, false)
	check("forge: a provider that answers forge turns the chip on", Layers.view().have.forge and Layers.provider("tracker").forge)
	check("forge: a describe answer fills no counts", Layers.view().forge["/work/b"] == nil)
	Layers.provider_take("tracker", raw, true, missing)
	local forge = Layers.view().forge
	check("forge: Simul's own count wins", forge["/work/a"].pr == 1)
	check("forge: the provider fills an asked folder, without a repository or lists", forge["/work/b"] ~= nil
		and forge["/work/b"].pr == 2 and forge["/work/b"].u == nil and forge["/work/b"].prs == nil and forge["/work/b"].iss == nil)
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

-- A forge read that failed keeps the folder's last counts (tools/layers.sh
-- names such folders in `forge_failed`); the folders answered take the new ones.
do
	Layers.reset()
	local asked = { git = false, forge = true, repos = false, dirs = { "/work/a", "/work/b", "/work/c" } }
	Layers.want(1, { forge = true }, { "/work/a", "/work/b", "/work/c" })
	Layers.merge({ forge = { ["/work/a"] = { pr = 3, is = 5 }, ["/work/b"] = { pr = 1, is = 1 } } }, asked)
	Layers.merge({ forge = { ["/work/b"] = { pr = 9, is = 9 } }, forge_failed = { "/work/a" } }, asked)
	local forge = Layers.view().forge
	check("forge_failed: the folder keeps its counts, the others take the new ones", forge["/work/a"] ~= nil and forge["/work/a"].pr == 3 and forge["/work/a"].is == 5 and forge["/work/b"].pr == 9)
	Layers.merge({ forge = { ["/work/b"] = { pr = 9, is = 9 } } }, asked)
	check("forge_failed: a folder neither answered nor named failed loses its counts", Layers.view().forge["/work/a"] == nil and Layers.view().forge["/work/b"].pr == 9)
	Layers.merge({ forge = {}, forge_failed = { "/work/b", 7 } }, asked)
	check("forge_failed: a failed read with no answer at all changes nothing", Layers.view().forge["/work/b"].pr == 9)
	Layers.want(1, { forge = true }, { "/work/a", "/work/b", "/work/c", "/work/d" })
	Layers.merge({ forge = {}, forge_failed = { "/work/d" } }, { git = false, forge = true, repos = false, dirs = { "/work/d" } })
	check("forge_failed: a folder that never answered is not offered to the providers' fallback", table.concat(Layers.forge_missing({ "/work/c", "/work/d" }), ",") == "/work/c")
end

-- Toggle the last polling chip without a new Forge read. Both sources'
-- counts return at once for folders an open roster still holds.
do
	Layers.reset()
	local own, fallback, departed = "/own", "/fallback", "/departed"
	local dirs = { own, fallback, departed }
	Layers.want(1, { forge = true }, dirs)
	Layers.merge({ forge = { [own] = { pr = 3, is = 0 }, [departed] = { pr = 9, is = 0 } } },
		{ git = false, repos = false, forge = true, dirs = dirs })
	Layers.provider_take("tracker", { simul_layer = 1, label = "Tracker", forge = { [fallback] = { pr = 2, is = 0 } } },
		true, Layers.forge_missing(dirs))
	Layers.want(1, {}, { own })
	Layers.want(2, {}, { fallback })
	local _, polls = Layers.wanted()
	check("forge: turning off the last chip stops polling", #polls == 0)
	local on = { forge = true, agents = false, history = false }
	Layers.want(1, on, { own })
	Layers.wanted()
	local cells = require("../lib/facts").columns({ layers = Layers.view(), on = on, now = 1 } :: any)[1].cells
	check("forge: both counts reappear without a read; the departed folder stays absent",
		cells[own] ~= nil and cells[own].bits[1].text == "3 PRs" and cells[fallback] ~= nil
			and cells[fallback].bits[1].text == "2 PRs" and cells[departed] == nil)
end

do
	Layers.reset()
	local a, b, c = "/work/a", "/work/b", "/work/c"
	local batch = { dirs = { a, b, c }, git = true, forge = true, repos = false }
	Layers.want(1, { git = true, forge = true }, batch.dirs)
	Layers.merge(facts(), ALL)
	Layers.merge({
		git = { [a] = { b = "incomplete" }, [b] = { b = "topic", def = false, d = 0, a = 0, t = 0 } },
		forge = { [a] = { pr = 1 }, [b] = { pr = 0, is = 0 }, [c] = false },
	}, batch)
	local view = Layers.view()
	check("batch: bad rows keep old counts, valid zero and false replace them",
		view.git[a].d == 3 and view.forge[a].pr == 3 and view.git[b].d == 0 and view.git[b].def == false and view.forge[b].is == 0)
	check("batch: a malformed first read is not a confirmed forge miss", #Layers.forge_missing({ c }) == 0)
	Layers.merge({ git = {}, forge = {} }, batch)
	check("batch: a confirmed empty read clears old facts and allows fallback",
		view.git[a] == nil and view.forge[a] == nil and #Layers.forge_missing(batch.dirs) == 3)
end

-- A partial forge answer updates just its current batch. Both shown and
-- hidden folders eventually get a read even if the shown group exceeds 64.
do
	Layers.reset()
	local dirs, shown_dirs = {}, {}
	for i = 1, 171 do
		local dir = string.format("/work/%03d", i)
		table.insert(dirs, dir)
		if i <= 81 then shown_dirs[dir] = true end
	end
	Layers.want(1, { forge = true }, dirs, nil, nil, nil, nil, nil, shown_dirs)
	local _, ordered, _provider, shown = Layers.wanted()
	local seen, scheduled = {}, {}
	for run = 1, 8 do
		local batch = Layers.forge_batch(ordered, shown)
		check("forge: batch " .. run .. " uses exactly the API budget", #batch == 64)
		local rows, unique = {}, {}
		for _, dir in batch do
			assert(not unique[dir])
			unique[dir], seen[dir] = true, true
			if run == 1 then assert(shown_dirs[dir]) end
			if dir ~= dirs[2] then rows[dir] = { pr = run, is = 0 } end
		end
		Layers.merge({ forge = rows }, { git = false, repos = false, forge = true, dirs = batch })
		if run == 1 then
			check("forge: fallback waits for coverage", table.concat(Layers.forge_missing(dirs), ",") == dirs[2])
		end
		scheduled = batch
	end
	local all = true
	for _, dir in dirs do
		all = all and seen[dir] == true and (dir == dirs[2] or Layers.view().forge[dir] ~= nil)
	end
	check("forge: both groups rotate without losing earlier counts", all)
	Layers.merge({ forge = {} }, { git = false, forge = true, repos = false, dirs = { dirs[1] } })
	check("forge: an unanswered reread clears only the queried count",
		Layers.view().forge[dirs[1]] == nil and Layers.view().forge[dirs[3]] ~= nil and Layers.forge_missing({ dirs[1] })[1] == dirs[1])
	local fallback = { simul_layer = 1, label = "Tracker", forge = { [dirs[2]] = { pr = 8, is = 0 } } }
	Layers.provider_take("tracker", fallback, true, { dirs[2] })
	check("forge: a previously covered miss still accepts fallback", Layers.view().forge[dirs[2]].pr == 8)
	Layers.want(1, { forge = true }, { dirs[3] })
	local departed = scheduled[#scheduled]
	Layers.merge({ forge = { [departed] = { pr = 99, is = 0 } } }, { git = false, forge = true, repos = false, dirs = scheduled })
	Layers.provider_take("tracker", fallback, true, { dirs[2] })
	check("forge: a late batch and a late provider answer cannot restore departed rows",
		Layers.view().forge[departed] == nil and Layers.view().forge[dirs[2]] == nil and #Layers.forge_missing({ dirs[2] }) == 0)
	Layers.want(1, { forge = true }, dirs)
	Layers.wanted()
	check("forge: a returning folder needs a new read before fallback", #Layers.forge_missing({ dirs[2] }) == 0)
end

-- Values and views (docs/reference/layer-providers.md): optional, checked,
-- and dropped rather than refused when out of shape.
do
	Layers.reset()
	local trend: { number } = {}
	for i = 1, 500 do table.insert(trend, i) end
	trend[500] = 500.125
	local raw: any = {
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
	check("values: clamp the meter and ignore unknown values", vals.cost == 23.5 and vals.cache == 1 and vals.other == nil)
	local days = vals.days
	check("trend: 500 points yield 29 history averages and the exact latest reading", #days == 30 and days[1] == 9
		and days[2] == 26 and days[29] == 490.5 and days[30] == 500.125)
	table.insert(trend, 501)
	Layers.provider_take("usage", raw, true)
	days = (Layers.provider("usage") :: any).dirs["/w/a"].vals.days
	check("trend: average only the newest 500 readings", #days == 30 and days[1] == 10 and days[30] == 501)
	table.clear(trend)
	for i = 1, 30 do trend[i] = i * i end
	Layers.provider_take("usage", raw, true)
	days = (Layers.provider("usage") :: any).dirs["/w/a"].vals.days
	check("trend: a drawable series stays unchanged", table.concat(days, ",") == table.concat(trend, ","))
	raw.dirs["/w/a"].vals.days = { 12, math.huge, 15 }
	Layers.provider_take("usage", raw, true)
	days = (Layers.provider("usage") :: any).dirs["/w/a"].vals.days
	check("trend: a nonfinite point ends the usable history", #days == 1 and days[1] == 12)
	local extremes = table.create(59, 1.7e308)
	extremes[2] = -extremes[1]
	raw.dirs["/w/a"].vals.days = extremes
	Layers.provider_take("usage", raw, true)
	days = (Layers.provider("usage") :: any).dirs["/w/a"].vals.days
	check("trend: bucket averages stay finite for opposite and equal extremes", days[1] == 0 and days[2] == extremes[3])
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

-- Safety bounds count entries and UTF-8 characters, not screen space or bytes.
do
	Layers.reset()
	local text = string.rep("界🌱", 100)
	local key = string.rep("🔑", 200)
	local clipped = string.rep("界🌱", 99) .. "界…"
	local raw: any = { simul_layer = 2, label = text, cols = {}, totals = {}, actions = {}, options = {}, view = {}, dirs = {} }
	local cell: any = { bits = { { text = text } }, vals = {}, items = {} }
	local picks: { string } = {}
	local values = { text .. "x", text }
	for i = 1, 65 do
		local id = string.format("c%02d", i)
		raw.cols[i] = { id = id, label = text }
		cell.vals[id] = i
		raw.totals[i] = { label = text, value = text, sub = text .. "x" }
		raw.actions[i] = { kind = "refresh", key = if i == 1 then key else id, label = text }
		cell.items[i] = { text = text, key = if i == 1 then key else id, sub = text }
		raw.options[id] = { label = text, values = values, default = text }
		table.insert(values, id)
		table.insert(picks, 1, id)
	end
	raw.view = { facts = picks, head = picks }
	cell.items[1].actions = raw.actions
	cell.actions = raw.actions
	raw.dirs["/work/a"] = cell
	Layers.provider_take("wide", raw, true)
	local p = Layers.provider("wide") :: any
	local a = p.dirs["/work/a"]
	check("provider: 64 cols and their values, no value for the 65th", #p.cols == 64 and p.cols[64].id == "c64"
		and a.vals.c64 == 64 and a.vals.c65 == nil)
	check("provider: row and header keep all 64 available picks in their requested order", #p.view.facts == 64
		and p.view.facts[1] == "c64" and p.view.facts[64] == "c01" and table.concat(p.view.head, ",") == table.concat(p.view.facts, ","))
	check("provider: accept 64 totals and 64 items", #p.totals == 64 and #a.items == 64 and a.items[64].key == "c64")
	check("provider: accept 64 actions at each level", #p.actions == 64 and #a.actions == 64 and #a.items[1].actions == 64)
	check("provider: 64 options by id, each with the first 64 valid choices", #p.options == 64 and p.options[64].id == "c64"
		and #p.options[1].values == 64 and p.options[1].values[64] == "c63")
	check("provider: keep 200 UTF-8 characters in labels, facts, and figures", p.label == text and p.cols[1].label == text
		and a.bits[1].text == text and p.totals[1].label == text and p.totals[1].value == text and p.totals[1].sub == clipped)
	check("provider: keep 200 UTF-8 characters in items, keys, and option values", a.items[1].text == text and a.items[1].sub == text
		and a.items[1].key == key and p.actions[1].key == key and p.actions[1].label == text and p.options[1].label == text
		and p.options[1].values[1] == text and p.options[1].default == text)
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
	Layers.provider_take("ctx", { simul_layer = 2, label = "Ctx", wants = { "spheres", "checks", "carded" } }, false)
	Layers.want(1, { ctx = true }, dirs, nil, nil, { [repo] = true }, { [app] = "apps" })
	local function snapshot(budget: number?): (any, string)
		return Layers.context("ctx", dirs, function() error("unexpected past read") end, probes, budget)
	end
	local ctx, key = snapshot(nil)
	local summary = ctx.checks[app]
	check("context: only completed probe summaries, keyed by the request folder", summary ~= nil and summary.total == 100
		and summary.shared == 70 and summary.own == 30 and summary.above == 0 and summary.at == 77
		and summary.failing == 0 and summary.baseline == nil and summary.config_here == nil and ctx.checks[repo] == nil)
	check("context: a repo-only folder is not carded; omit folders with no sphere", ctx.carded[app] == true and ctx.carded[repo] == false
		and ctx.spheres[app] == "apps" and ctx.spheres[repo] == nil)
	check("a provider may ask for only spheres", (function()
		Layers.provider_take("sphere-only", { simul_layer = 1, label = "Sphere only", wants = { "spheres" } }, false)
		local request = Layers.context("sphere-only", dirs, function() error("unexpected past read") end) :: any
		return request.spheres[app] == "apps" and request.spheres[repo] == nil and next(request, "spheres") == nil
	end)())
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
	check("context: the lowest roster's named sphere wins and a move changes the key", moved.spheres[app] == "tools" and moved_key ~= promoted_key)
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
	a.tap, a.title = run, "3 open tickets"
	raw.dirs["/work/b"].tap = { kind = "refresh" }
	raw.actions = { run }
	a.actions = { { kind = "draft", prompt_from = "run" }, run }
	a.items = {
		{ key = "issue", text = "Issue", tap = { kind = "open", label = "Read issue", path = "/work/a/issue" }, actions = { run } },
		{ text = "Missing key", tap = { kind = "draft", prompt_from = "run" } },
		{ text = "Invalid path", tap = { kind = "open", path = "relative" } },
		{ text = "Refresh", tap = { kind = "refresh" } },
		{ text = "Explain", tap = run },
		{ text = "Blank draft", tap = { kind = "draft", cwd = "/work/b" }, actions = {{ kind = "draft", cwd = "/work/b" }} },
		{ key = "web", text = "Web", tap = { kind = "link", url = "https://github.com/acme/a/issues/7" } },
		{ text = "Plugin", tap = { kind = "link", url = "rumen-project:atlas" } },
		{ text = "Script", tap = { kind = "link", url = "javascript:alert(1)" } },
		{ text = "File", tap = { kind = "link", url = "file:///etc/passwd" } },
		{ text = "User part", tap = { kind = "link", url = "https://evil@host/x" } },
		{ text = "Space", tap = { kind = "link", url = "https://host/a b" } },
	}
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
	local folder = p.dirs["/work/a"]
	check("v2: a folder and item keep their tap without adding a button", folder.tap.key == "explain" and folder.tap.prompt_from == "run"
		and folder.items[1].tap.path == "/work/a/issue" and folder.items[1].tap.title == "Read issue" and #folder.actions == 1)
	check("v2: with a tap, the facts' tooltip is the folder's title and what the tap does",
		(string.find(col.cells["/work/a"].title, "^3 open tickets · ")) ~= nil and folder.tap.title == "New agent with this prompt", col.cells["/work/a"].title)
	check("v2: a refresh tap has a default tooltip", p.dirs["/work/b"].tap.title == "Ask the layer again")
	check("v2: invalid taps do not remove the lines", folder.items[2].tap == nil and folder.items[3].tap == nil)
	local blank = folder.items[6]
	check("v2: a tap and a button can open a blank draft in another folder",
		blank.tap.kind == "draft" and blank.tap.prompt == nil and blank.tap.cwd == "/work/b" and blank.actions[1].cwd == blank.tap.cwd)
	check("v2: a link keeps a web address with a host or a plugin's scheme",
		folder.items[7].tap.url == "https://github.com/acme/a/issues/7" and folder.items[7].tap.icon == "open"
			and folder.items[7].tap.title == "Open the link" and folder.items[8].tap.url == "rumen-project:atlas")
	check("v2: a script, file, user-part or spaced link is dropped, not the line",
		folder.items[9].tap == nil and folder.items[10].tap == nil and folder.items[11].tap == nil and folder.items[12].tap == nil and #folder.items == 12)
	do
		local LayerAct = require("../lib/layer_act")
		local opened: { string } = {}
		local hooks = { columns = function() return { col } end, open_new = function() end, open_file = function() end,
			open_url = function(url: string) table.insert(opened, url) end }
		local id = LayerAct.tap_id("tracker", "/work/a", "web", folder.items[7].tap)
		LayerAct.run("layer-act", string.sub(id, #"layer-act=" + 1), hooks)
		check("v2: a link tap opens its url", opened[1] == "https://github.com/acme/a/issues/7", tostring(opened[1]))
		check("phone: a file, a link, Git and Forge act only on the Mac; a draft and a page do not",
			LayerAct.mac_only(nil, "link") and LayerAct.mac_only(nil, "open") and LayerAct.mac_only("git=/w", nil)
				and LayerAct.mac_only("open-url=https://h/x", nil) and not LayerAct.mac_only(nil, "draft")
				and not LayerAct.mac_only("page-at=checks:/w", nil) and not LayerAct.mac_only("agent-needs=/w", nil)
				and not LayerAct.mac_only(nil, "open", "run"))
	end
	for _, bad in { 0.5, -1, 4, "3" } do
		a.weight = bad
		Layers.provider_take("tracker", raw, true)
		check("v2: an invalid weight falls back to the tone: " .. tostring(bad), (Layers.provider("tracker") :: any).dirs["/work/a"].weight == nil)
	end
	Layers.provider_take("tracker", raw, true, nil, true, true)
	local pushed = Layers.provider("tracker") :: any
	check("pushed: a deferred draft is absent at every level", pushed.actions == nil and pushed.dirs["/work/a"].actions == nil
		and pushed.dirs["/work/a"].items[1].actions == nil)
	local pushed_folder = pushed.dirs["/work/a"]
	check("pushed: folder and item taps cannot ask the program to run", pushed_folder.tap == nil and pushed.dirs["/work/b"].tap == nil
		and pushed_folder.items[4].tap == nil and pushed_folder.items[5].tap == nil and pushed_folder.items[1].tap.kind == "open")
	raw.simul_layer = 1
	Layers.provider_take("tracker", raw, true)
	local legacy = (Layers.provider("tracker") :: any).dirs["/work/b"]
	check("v1: kind and weight do not change the legacy look or order", legacy.bits[1].kind == nil and legacy.weight == nil)
	check("v1: the folder and its items have no tap", legacy.tap == nil and (Layers.provider("tracker") :: any).dirs["/work/a"].items == nil)
end

-- A changed file opens by its name; a quoted name, one that was not UTF-8
-- (U+FFFD) and one cut or trimmed for drawing name no file.
do
	Layers.reset()
	local Sources = require("../lib/layer_sources")
	local raw = facts()
	raw.git["/work/a"].f = { { x = "??", p = "Überblick.md" }, { x = "??", p = "bad\239\191\189name" }, { x = "??", p = '"ta\\tb"' },
		{ x = "??", p = string.rep("a", 400) }, { x = "??", p = "trailing " } }
	Layers.merge(raw, { git = true }, { dirs = { "/work/a" } } :: any)
	local git = Sources.list(nil)[2]
	local answer = git.answer({ layers = Layers.view(), ui = {}, working = function() return 0 end, age = tostring } :: any) :: any
	local lines = answer.dirs["/work/a"].lines.changed
	check("changed files: a name beyond ASCII opens; a quoted, non-UTF-8, cut or trimmed one does not",
		#lines == 5 and lines[1].tap.path == "/work/a/Überblick.md" and lines[2].tap == nil and lines[3].tap == nil
			and lines[4].tap == nil and lines[5].tap == nil)
	Layers.merge({ git = Layers.view().git }, { git = true }, { dirs = { "/work/a" } } :: any)
	check("a cut path stays cut when its own rows are read again", (Layers.view().git["/work/a"].f :: any)[4].cut == true)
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
	check("provider: simul_layer 4 is refused", Layers.provider_take("rumen", v2(4), true) ~= nil)
	check("v2: a version 2 answer is taken", Layers.provider_take("rumen", v2(2), true) == nil)
	local p = Layers.provider("rumen") :: C.LayerProvider
	local cols = p.cols :: { C.LayerCol }
	check("v2: a stack of two amounts is kept", table.concat(cols[1].stack or {}, ",") == "own,above")
	check("v2: a trend or another stack cannot be a stack part", cols[5].stack == nil and cols[6].stack == nil)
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
	local stacks = v2(2)
	local parts: { string } = {}
	stacks.cols = {}
	for i = 1, 9 do
		local id = "part" .. i
		stacks.cols[i] = { id = id, label = id }
		table.insert(parts, id)
	end
	local eight = table.clone(parts)
	table.remove(eight)
	stacks.cols[10] = { id = "eight", label = "Eight", stack = eight }
	stacks.cols[11] = { id = "nine", label = "Nine", stack = parts }
	stacks.cols[12] = { id = "one", label = "One", stack = { parts[1] } }
	Layers.provider_take("rumen", stacks, true)
	local parsed = (Layers.provider("rumen") :: C.LayerProvider).cols :: { C.LayerCol }
	check("v2: an eight-part stack keeps its order; nine parts and a single part do not form stacks",
		table.concat(parsed[10].stack or {}, ",") == "part1,part2,part3,part4,part5,part6,part7,part8" and parsed[11].stack == nil and parsed[12].stack == nil)
	Layers.provider_take("rumen", v2(1), true)
	local old = Layers.provider("rumen") :: C.LayerProvider
	local old_cell = old.dirs["/work/a"]
	check("v2: a version 1 answer drops items, actions, stacks and the mark", old.actions == nil and old_cell.items == nil and old_cell.actions == nil and (old.cols :: { C.LayerCol })[1].stack == nil and (old.view :: C.LayerView).mark == nil)
	local src = Sources.provider(old)
	check("v2: a provider's refresh is asked for once", not Layers.kicked("rumen") and (function() (src.refresh :: any)({ "/work/a" }); return true end)() and Layers.kicked("rumen") and not Layers.kicked("rumen"))
	local refresh = src.refresh :: any
	refresh({ "/work/a" })
	Layers.provider_drop("rumen")
	Layers.provider_take("rumen", v2(2), false)
	check("v2: a replacement program does not inherit a queued refresh", not Layers.kicked("rumen"))
	local odd: any = v2(2)
	local spaces = string.rep(" ", 200000)
	odd.dirs["/work/a"].vals = { total = 10, own = -10, above = 20 }
	odd.view.mark = { value = 1.75e308, label = "Huge" }
	odd.dirs["/work/a"].items = { { key = "fix", text = "One", actions = {
		{ kind = "draft", label = "Old", prompt = "a" .. spaces .. "b" .. spaces, key = " fix" },
		{ kind = "draft", label = "New", prompt = "c", key = "fix" },
	} } }
	-- Watch the bytes passed to whitespace matching, not the machine's speed.
	local env = getfenv(Layers.provider_take)
	local work = 0
	local scan = table.clone(string)
	for _, name in { "find", "match", "gsub" } do
		scan[name] = function(s, ...)
			work += #s
			return string[name](s, ...)
		end
	end
	env.string = scan
	Layers.provider_take("rumen", odd, true)
	env.string = nil
	local cell_odd = (Layers.provider("rumen") :: C.LayerProvider).dirs["/work/a"]
	local acts_odd = ((cell_odd.items or {})[1] or {} :: any).actions or {}
	check("v2: a prompt with a long run of spaces is cut, then trimmed", work < #spaces
		and acts_odd[1] ~= nil and acts_odd[1].prompt == "a…", tostring(work) .. " bytes scanned")
	check("v2: keys that differ only in spaces stay two actions", #acts_odd == 2 and acts_odd[1].key == " fix" and acts_odd[2].key == "fix")
	local full_prompt = string.rep("界", Layers.MAX_PROMPT)
	odd.actions = {
		{ kind = "draft", cwd = "/work", prompt = full_prompt },
		{ kind = "draft", cwd = "/work", prompt = full_prompt .. "x" },
	}
	Layers.provider_take("rumen", odd, true)
	local drafts = (Layers.provider("rumen") :: C.LayerProvider).actions or {}
	check("v2: only an overlong prompt gives its last character to the ellipsis",
		drafts[1].prompt == full_prompt and drafts[2].prompt == string.rep("界", Layers.MAX_PROMPT - 1) .. "…")
	check("v2: a stacked col whose part is below 0 shows no part and no total", (cell_odd.vals or {}).own == nil and (cell_odd.vals or {}).above == nil and (cell_odd.vals or {}).total == nil)
	check("v2: a mark too large for the bars' scale is dropped", ((Layers.provider("rumen") :: C.LayerProvider).view :: C.LayerView).mark == nil)
	local sums: any = v2(2)
	sums.dirs["/work/a"].vals = { total = 5000, own = 1000, above = 2000 }
	Layers.provider_take("rumen", sums, true, nil, true)
	local sums_vals = (Layers.provider("rumen") :: C.LayerProvider).dirs["/work/a"].vals or {}
	check("v2: a stacked total its parts do not add up to goes with its parts", sums_vals.total == nil and sums_vals.own == nil and sums_vals.above == nil)
	table.insert(sums.cols, { id = "extra", label = "Extra" })
	table.insert(sums.cols, { id = "second", label = "Second", stack = { "own", "extra" } })
	sums.dirs["/work/a"].vals.extra = 500
	sums.dirs["/work/a"].vals.second = 1500
	Layers.provider_take("rumen", sums, true, nil, true)
	local shared = (Layers.provider("rumen") :: C.LayerProvider).dirs["/work/a"].vals or {}
	check("v2: an invalid stack keeps the part another valid stack needs",
		shared.total == nil and shared.above == nil and shared.own == 1000 and shared.extra == 500 and shared.second == 1500)
	Layers.provider_take("rumen", { simul_layer = 2, label = "Rumen", forge = {} }, true, { "/work/b" }, false)
	check("v2: a forge-only run without dirs keeps the project facts", (Layers.provider("rumen") :: C.LayerProvider).dirs["/work/a"] ~= nil)
	Layers.provider_take("rumen", { simul_layer = 2, label = "Rumen" }, true, nil, true)
	check("v2: a run for folders without dirs leaves no facts, so no old action can run", next((Layers.provider("rumen") :: C.LayerProvider).dirs) == nil)
end

-- Version 3: the row form of a column is an ordered list of items.
do
	Layers.reset()
	local raw = answer()
	local a = raw.dirs["/work/a"]
	raw.simul_layer = 3
	raw.cols = { { id = "checks", label = "Checks", lines = true }, { id = "plain", label = "Plain" },
		{ id = "malformed", label = "Malformed", lines = "true" } }
	raw.view = { head = { "checks" }, facts = { "checks", "plain" } }
	a.vals = { checks = 2, plain = 1 }
	a.items = { { text = "Existing item" } }
	a.actions = { { kind = "refresh" } }
	a.lines = {
		checks = {
			{ key = "lint", text = " Lint\nfails ", tone = "bad", sub = "src/main", tap = { kind = "refresh" },
				actions = { { kind = "draft", key = "fix", prompt_from = "run" } } },
			{ key = "lint", text = "Duplicate" },
			{ key = "empty" },
			{ text = "Read the log", tap = { kind = "open", path = "/work/a/log" } },
		},
		plain = { { text = "Not enabled" } },
		malformed = { { text = "Not true" } },
		undeclared = { { text = "No column" } },
	}
	for i = 3, Layers.MAX_ITEMS + 1 do table.insert(a.lines.checks, { text = "Line " .. i }) end
	check("v3: a version 3 answer is taken", Layers.provider_take("tracker", raw, true) == nil)
	local p = Layers.provider("tracker") :: any
	local cell = p.dirs["/work/a"]
	local lines = cell.lines.checks
	check("v3: a column keeps its value and gains a list of cleaned, capped items in order",
		p.cols[1].lines == true and p.view.head[1] == "checks" and cell.vals.checks == 2 and #lines == Layers.MAX_ITEMS
			and lines[1].text == "Lint fails" and lines[1].sub == "src/main" and lines[1].tone == "bad"
			and lines[2].key == "Read the log" and lines[Layers.MAX_ITEMS].text == "Line " .. Layers.MAX_ITEMS)
	check("v3: drop lists from unmarked, malformed and undeclared columns",
		p.cols[2].lines == nil and p.cols[3].lines == nil and cell.lines.plain == nil and cell.lines.malformed == nil and cell.lines.undeclared == nil)
	check("v3: keep existing items and actions, and apply item action rules to lines",
		cell.items[1].text == "Existing item" and cell.actions[1].kind == "refresh" and lines[1].tap.kind == "refresh"
			and lines[1].actions[1].prompt_from == "run" and lines[2].tap.path == "/work/a/log")
	local delivered = ""
	local run: Layers.PromptRun = { act = { key = "fix", dir = "/work/a", item = "lint" }, cwd = "/work/a",
		current = function() return true end, deliver = function(_, text) delivered = text end }
	Layers.ask_prompt("tracker", run)
	check("v3: a deferred draft may answer with version 3",
		Layers.finish_prompt("tracker", run, { simul_layer = 3, prompt = "Fix lint" }) == nil and delivered == "Fix lint")
	Layers.provider_take("tracker", { simul_layer = 3, label = "Tracker", forge = {} }, true, { "/work/b" }, false)
	p = Layers.provider("tracker") :: any
	check("v3: a forge-only run keeps the lines with their columns", p.cols[1].lines == true and p.dirs["/work/a"].lines.checks == lines)
	Layers.ask_prompt("tracker", run)
	Layers.run_started("tracker", { window = "7d" })
	Layers.provider_take("tracker", raw, true, nil, true, true)
	Layers.finish_prompt("tracker", run, { simul_layer = 3, prompt = "Late draft" })
	check("v3: a pushed layer cannot inherit an old program's pending draft or options",
		delivered == "Fix lint" and Layers.last_options("tracker") == nil)
	lines = (Layers.provider("tracker") :: any).dirs["/work/a"].lines.checks
	check("v3: pushed lines use the same runnable rules as pushed items",
		lines[1].tap == nil and lines[1].actions == nil and lines[2].tap.path == "/work/a/log")
	raw.simul_layer = 2
	Layers.provider_take("tracker", raw, true)
	p = Layers.provider("tracker") :: any
	check("v3: a version 2 answer ignores lines and their column flag but keeps version 2 items",
		p.cols[1].lines == nil and p.dirs["/work/a"].lines == nil and p.dirs["/work/a"].items[1].text == "Existing item")
end

-- A pushed layer (a file, not a program): no context, options or forge,
-- and its source has no refresh, so its refresh buttons are left out.
do
	Layers.reset()
	local Sources = require("../lib/layer_sources")
	local raw = {
		simul_layer = 2, label = "CI", wants = { "lanes" }, forge = {},
		options = { window = { values = { "1d", "7d" } } },
		actions = { { kind = "refresh", key = "act", label = "Run" }, { kind = "draft", key = "act", label = "Triage", prompt = "x", cwd = "/work" } },
		dirs = { ["/work/a"] = { bits = { { text = "red", tone = "bad" } } } },
	}
	check("pushed: a file's answer is taken", Layers.provider_take("ci", raw, true, nil, true, true) == nil)
	local p = Layers.provider("ci") :: C.LayerProvider
	check("pushed: it takes no context, options or forge", p.pushed == true and p.wants == nil and p.options == nil and p.forge == false)
	check("pushed: an unavailable refresh does not displace a draft with the same key",
		p.dirs["/work/a"] ~= nil and p.actions ~= nil and #p.actions == 1 and p.actions[1].prompt == "x")
	check("pushed: its source cannot refresh", Sources.provider(p).refresh == nil)
	Layers.provider_take("ci", { simul_layer = 1, label = "CI program" }, false)
	local program = Layers.provider("ci") :: C.LayerProvider
	check("pushed: a program with the same id inherits none of the file's facts or actions", program.pushed == nil and next(program.dirs) == nil and program.actions == nil and Sources.provider(program).refresh ~= nil)
end

-- A solo fact stands alone in a header, out of the stacked pairs: a bit's
-- `solo` and a col's, both since version 2; only `true` counts.
do
	Layers.reset()
	local raw = {
		simul_layer = 2, label = "Deploy",
		cols = { { id = "env", label = "Environment", solo = true }, { id = "n", label = "Builds", solo = "yes" } },
		dirs = { ["/work/a"] = { bits = { { text = "production-eu-west", solo = true }, { text = "3 builds", solo = 1 } }, vals = { env = 1, n = 3 } } },
	}
	check("solo: the answer is taken", Layers.provider_take("deploy", raw, true) == nil)
	local p = Layers.provider("deploy") :: any
	local bits = p.dirs["/work/a"].bits
	check("solo: a bit and a col keep `solo = true` and drop any other value",
		bits[1].solo == true and bits[2].solo == nil and p.cols[1].solo == true and p.cols[2].solo == nil)
	raw.simul_layer = 1
	Layers.provider_take("deploy", raw, true)
	p = Layers.provider("deploy") :: any
	check("solo: a version 1 answer ignores it", p.dirs["/work/a"].bits[1].solo == nil and p.cols[1].solo == nil)
end

Layers.reset()

T.done()
