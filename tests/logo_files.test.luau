--!nonstrict
-- Run with: luau tests/logo_files.test.luau
-- Which images a sphere's sheet and a project's page offer for a logo
-- (lib/logo_files.luau).
local Files = require("../lib/logo_files")

local function check(message, condition)
	assert(condition, message)
	print("ok " .. message)
end
local function rank(paths, roots, own, others)
	return table.concat(Files.rank(table.concat(paths, "\0") .. "\0", roots, own, others or {}, 3), " ")
end

check("each project's best image comes before any project's second",
	rank({ "/w/a/x/logo.png", "/w/a/logo.png", "/w/b/docs/assets/icon.png" }, { "/w" }, "/w") == "/w/a/logo.png /w/b/docs/assets/icon.png /w/a/x/logo.png")
check("of one icon in several sizes only the largest stays",
	rank({ "/w/a/icon16.png", "/w/a/icon128.png", "/w/a/icon48.png" }, { "/w" }, "/w") == "/w/a/icon128.png")
check("two marks with numbers of their own both stay",
	rank({ "/w/a/team1-logo64.png", "/w/a/team2-logo128.png" }, { "/w" }, "/w") == "/w/a/team1-logo64.png /w/a/team2-logo128.png")
check("a year is no size", rank({ "/w/a/logo.png", "/w/a/logo-2024.png" }, { "/w" }, "/w") == "/w/a/logo.png /w/a/logo-2024.png")
check("width by height is a size", rank({ "/w/a/favicon-192x192.png", "/w/a/favicon-512x512.png" }, { "/w" }, "/w") == "/w/a/favicon-512x512.png")
check("four folders deep in a project counts, five do not, with and without a projects folder",
	rank({ "/w/a/1/2/3/4/logo.png", "/w/b/1/2/3/4/5/logo.png" }, { "/w" }, "/w") == "/w/a/1/2/3/4/logo.png"
		and rank({ "/p/1/2/3/4/5/logo.png" }, { "/p" }, nil) == "")
check("a project placed by hand from another sphere's folder keeps its images",
	rank({ "/w/forks/app/logo.png", "/w/forks/x/logo.png" }, { "/w", "/w/forks/app" }, "/w", { "/w/forks" }) == "/w/forks/app/logo.png")
check("an SVG stands in for the rasters of the same picture",
	rank({ "/w/a/icon.svg", "/w/a/icon-512x512.png", "/w/b/logo.png", "/w/b/logo.svg", "/w/b/logo-dark.png" }, { "/w" }, "/w")
		== "/w/b/logo.svg /w/a/icon.svg /w/b/logo-dark.png")
check("a JPEG stands in only without a PNG", rank({ "/w/a/logo.jpg", "/w/a/logo.png", "/w/b/Logo.JPEG" }, { "/w" }, "/w") == "/w/a/logo.png /w/b/Logo.JPEG")
check("a small favicon is left out; a version number is no size",
	rank({ "/w/a/favicon-32.png", "/w/a/logo-2.png" }, { "/w" }, "/w") == "/w/a/logo-2.png")
check("one project gives at most three images",
	select(2, string.gsub(rank({ "/w/a/1/logo.png", "/w/a/2/logo.png", "/w/a/3/logo.png", "/w/a/4/logo.png" }, { "/w" }, "/w"), "logo", "")) == 3)
check("a folder of another sphere inside this one is left out",
	rank({ "/w/forks/x/logo.png", "/w/a/logo.png" }, { "/w" }, "/w", { "/w/forks" }) == "/w/a/logo.png")
check("a project of this sphere inside another's folder stays",
	rank({ "/o/p/logo.png" }, { "/o/p" }, nil, { "/o" }) == "/o/p/logo.png")
check("no output gives no images", #Files.rank("", { "/w" }, "/w", {}, 3) == 0)

-- A search of `roots` with HOME /home/me: its argv, or nil when it does not run.
local function searched(roots)
	local got = nil
	local api = { runtime = { os = "macos" }, getenv = function() return "/home/me" end,
		process = { run = function(argv) got = argv end } }
	local search = Files.search(api, roots, nil, {}, 3, function() end)
	return got, search
end
local home_argv, home_search = searched({ "/home/me", "/home", "/" })
check("the home folder and the folders above it are never searched", home_argv == nil and home_search.finding == nil)
local used = Files.choices(nil, { { path = "art/a.png", blob = "a", label = "a" }, { path = "~/b.png", blob = "b", label = "b" } }, nil, "/home/me", nil)
check("a logo in use with a relative path stays on offer as it is", #used == 2 and used[1].path == "art/a.png" and used[2].path == "/home/me/b.png")
-- The labels offered for `found` (each its own blob), after one logo in use.
local function offered(found, current)
	local got = {}
	local search = { found = found, blobs = {}, later = function() end }
	for _ = 1, 4 do
		got = Files.choices(search, { { path = "/u.png", blob = "u", label = "/u.png" } }, current, "", function(path) return path end)
	end
	local out = {}
	for _, choice in got do table.insert(out, choice.path) end
	return table.concat(out, " ")
end
check("a pick leaves its tile in place", offered({ "/a.png", "/b.png" }, nil) == "/u.png /a.png /b.png"
	and offered({ "/a.png", "/b.png" }, { path = "/b.png", blob = "/b.png", label = "own" }) == "/u.png /a.png /b.png")
check("a saved logo from elsewhere comes last", offered({ "/a.png" }, { path = "/x.png", blob = "x", label = "own" }) == "/u.png /a.png /x.png")
local many = {}
for i = 1, 20 do many[i] = "/" .. i .. ".png" end
check("a full list still shows it", select(2, string.gsub(offered(many, { path = "/x.png", blob = "x", label = "own" }), "%.png", "")) == 12
	and string.sub(offered(many, { path = "/x.png", blob = "x", label = "own" }), -6) == "/x.png")
check("a copy of the saved logo shows as it", offered({ "/a.png" }, { path = "/x.png", blob = "u", label = "own" }) == "/x.png /a.png")
local mixed = searched({ "/home/me", "/home/me/app" })
check("a project beside a home root is still searched", mixed ~= nil and mixed[3] == "/home/me/app" and mixed[4] == "-mindepth")
print("all checks passed")
