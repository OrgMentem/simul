--!nonstrict
-- Run with: luau tests/logo_files.test.luau
-- Which images a sphere's sheet and a project's page offer for a logo
-- (lib/logo_files.luau).
local Files = require("../lib/logo_files")

local function check(message, condition)
	assert(condition, message)
	print("ok " .. message)
end
-- The first file of each picture.
local function firsts(pictures)
	local out = {}
	for i, files in pictures do out[i] = files[1] end
	return table.concat(out, " ")
end
local function rank(paths, roots, own, others)
	return firsts(Files.rank(table.concat(paths, "\0") .. "\0", roots, own, others or {}, 3))
end

check("each project's best image comes before any project's second",
	rank({ "/w/a/x/logo.png", "/w/a/logo.png", "/w/b/docs/assets/icon.png" }, { "/w" }, "/w") == "/w/a/logo.png /w/b/docs/assets/icon.png /w/a/x/logo.png")
check("of one icon in several sizes the smallest that is sharp on a phone comes first",
	rank({ "/w/a/icon16.png", "/w/a/icon1024.png", "/w/a/icon64@2x.png", "/w/a/icon48.png" }, { "/w" }, "/w") == "/w/a/icon64@2x.png")
check("the other files of a picture stand by", table.concat(Files.rank("/a/logo.jpg\0/a/logo.svg\0/a/logo-64.png\0/a/logo-256.png\0", { "/a" }, nil, {}, 3)[1], " ")
	== "/a/logo.svg /a/logo-256.png /a/logo.jpg /a/logo-64.png")
check("two marks with numbers of their own both stay",
	rank({ "/w/a/team1-logo64.png", "/w/a/team2-logo128.png" }, { "/w" }, "/w") == "/w/a/team2-logo128.png /w/a/team1-logo64.png")
check("a year is no size", rank({ "/w/a/logo.png", "/w/a/logo-2024.png" }, { "/w" }, "/w") == "/w/a/logo.png /w/a/logo-2024.png")
check("width by height is a size", rank({ "/w/a/favicon-192x192.png", "/w/a/favicon-512x512.png" }, { "/w" }, "/w") == "/w/a/favicon-192x192.png")
check("five folders deep in a project counts, six do not, with and without a projects folder",
	rank({ "/w/a/1/2/3/4/5/logo.png", "/w/b/1/2/3/4/5/6/logo.png" }, { "/w" }, "/w") == "/w/a/1/2/3/4/5/logo.png"
		and rank({ "/p/1/2/3/4/5/6/logo.png" }, { "/p" }, nil) == "")
check("a project placed by hand from another sphere's folder keeps its images",
	rank({ "/w/forks/app/logo.png", "/w/forks/x/logo.png" }, { "/w", "/w/forks/app" }, "/w", { "/w/forks" }) == "/w/forks/app/logo.png")
check("an SVG stands in for the rasters of the same picture",
	rank({ "/w/a/icon.svg", "/w/a/icon-512x512.png", "/w/b/logo.png", "/w/b/logo.svg", "/w/b/logo-dark.png" }, { "/w" }, "/w")
		== "/w/a/icon.svg /w/b/logo.svg /w/b/logo-dark.png")
check("a JPEG stands in only without a PNG", rank({ "/w/a/logo.jpg", "/w/a/logo.png", "/w/b/Logo.JPEG" }, { "/w" }, "/w") == "/w/a/logo.png /w/b/Logo.JPEG")
check("an image in a repository inside the project is that repository's",
	rank({ "/w/a/.git", "/w/a/logo.png", "/w/a/sub/.git", "/w/a/sub/logo.png", "/w/a/subway/logo.png" }, { "/w" }, "/w") == "/w/a/logo.png /w/a/subway/logo.png"
		and rank({ "/p/x/.git", "/p/x/logo.png", "/p/logo.png" }, { "/p" }, nil) == "/p/logo.png")
local crowd = {}
for i = 1, 4100 do crowd[i] = "/p/a" .. i .. "/logo.png" end
crowd[1], crowd[4101] = "/p/docs/logo.png", "/p/docs/.git"
check("a repository listed after very many images still counts", string.find(rank(crowd, { "/p" }, nil), "/p/docs/", 1, true) == nil)
check("a small favicon is left out; a version number is no size",
	rank({ "/w/a/favicon-32.png", "/w/a/logo-2.png" }, { "/w" }, "/w") == "/w/a/logo-2.png")
check("one project gives at most three images",
	select(2, string.gsub(rank({ "/w/a/1/logo.png", "/w/a/2/logo.png", "/w/a/3/logo.png", "/w/a/4/logo.png" }, { "/w" }, "/w"), "logo", "")) == 3)
check("a folder of another sphere inside this one is left out",
	rank({ "/w/forks/x/logo.png", "/w/a/logo.png" }, { "/w" }, "/w", { "/w/forks" }) == "/w/a/logo.png")
check("a project of this sphere inside another's folder stays",
	rank({ "/o/p/logo.png" }, { "/o/p" }, nil, { "/o" }) == "/o/p/logo.png")

-- What is surely a project's own logo: real files of public repositories.
local function sure(project, paths)
	for i, path in paths do paths[i] = "/w/" .. project .. "/" .. path end
	return (string.gsub(firsts(Files.rank(table.concat(paths, "\0") .. "\0", { "/w/" .. project }, nil, {}, 6, true)), "/w/" .. string.gsub(project, "%p", "%%%0") .. "/", ""))
end
for _, case in {
	{ "uBlock", "src/img/ublock.svg" }, { "numpy", "branding/logo/primary/numpylogo.svg" }, { "zed", "assets/images/zed_logo.svg" },
	{ "duckdb", "logo/DuckDB_Logo-stacked.svg" }, { "deno", "cli/tools/jupyter/resources/deno-logo-svg.svg" }, { "expo", ".github/resources/expo.svg" },
	{ "cpython-docs", "docs/logox128.png" }, { "Maccy", "Maccy/Assets.xcassets/AppIcon.appiconset/AppIcon (Big Sur)-128w.png" },
	{ "Signal-Android", "app/src/main/res/mipmap-hdpi/ic_launcher.png" }, { "excalidraw", "public/apple-touch-icon.png" },
	{ "acme.com", "hosts/one/acme-logo.png" }, { "bun", "packages/bun-vscode/assets/icon-128.png" }, { "excalidraw", "public/android-chrome-192x192-icon.png" },
} do
	check("sure: " .. case[1] .. "/" .. case[2], sure(case[1], { case[2] }) == case[2])
end
for _, case in {
	{ "scikit-learn", "doc/images/inria-logo.jpg" }, { "pandas", "doc/source/_static/logo_sas.svg" }, { "vscode", "extensions/ipynb/media/icon.png" },
	{ "jellyfin", "MediaBrowser.Providers/Plugins/ListenBrainz/Configuration/ListenBrainz_logo.svg" }, { "vite", "playground/hmr/icon.png" },
	{ "darkreader", "src/ui/assets/images/icon-apple-white.svg" }, { "mastodon", "public/web-push-icon_reblog.png" }, { "appwrite", "docs/assets/icons.svg" },
	{ "homelab", "hosts/one/portals/jellyseerr-logo.svg" }, { "signal", "app/res/ic_launcher_foreground.png" }, { "extensions", "letta/icon.png" },
	{ "docs", "sponsors/docs-logo.png" }, { "electron", "default_app/icon.png" }, { "site", "tests/icon.png" },
} do
	check("not sure: " .. case[1] .. "/" .. case[2], sure(case[1], { case[2] }) == "")
end
check("the neutral logo comes before the ones for one theme, the mark before the wordmark",
	sure("helix", { "logo_dark.svg", "logo-wordmark.svg", "logo_light.svg", "logo.svg" }) == "logo.svg logo_dark.svg logo_light.svg logo-wordmark.svg")
check("either file of a picture makes it sure", sure("a", { "iconlight.png", "IconLight.svg" }) == "IconLight.svg" and sure("a", { "iconlight.png" }) == "iconlight.png")
check("JetBrains' project icon comes first of all", sure("a", { "logo.svg", ".idea/icon.svg" }) == ".idea/icon.svg logo.svg")
check("an app icon set is one picture", sure("Stats", { "Stats/Assets.xcassets/AppIcon.appiconset/16.png", "Stats/Assets.xcassets/AppIcon.appiconset/512.png",
	"Stats/Assets.xcassets/AppIcon.appiconset/256-1.png", "Stats/Assets.xcassets/AppIcon.appiconset/128.png" }) == "Stats/Assets.xcassets/AppIcon.appiconset/128.png")
check("Xcode's names for sizes", sure("R", { "R/Assets.xcassets/AppIcon.appiconset/mac016pts1x.png", "R/Assets.xcassets/AppIcon.appiconset/mac032pts2x.png",
	"R/Assets.xcassets/AppIcon.appiconset/mac512pts2x.png", "R/Assets.xcassets/AppIcon.appiconset/mac128pts1x.png" }) == "R/Assets.xcassets/AppIcon.appiconset/mac128pts1x.png"
	and sure("R", { "R/Assets.xcassets/AppIcon.appiconset/Icon-App-20x20@2x.png", "R/Assets.xcassets/AppIcon.appiconset/Icon-App-60x60@3x.png",
		"R/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png" }) == "R/Assets.xcassets/AppIcon.appiconset/Icon-App-60x60@3x.png")
check("the project's name counts beside its folder's", #Files.rank("/w/tree1/art/acme-logo.png\0", { "/w/tree1" }, nil, {}, 6, true, { "acme" }) == 1
	and #Files.rank("/w/tree1/art/acme-logo.png\0", { "/w/tree1" }, nil, {}, 6, true) == 0)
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
	local pictures = {}
	for i, path in found do pictures[i] = if type(path) == "table" then path else { path } end
	local search = { found = pictures, blobs = {}, later = function() end }
	for _ = 1, 4 do
		got = Files.choices(search, { { path = "/u.png", blob = "u", label = "/u.png" } }, current, "", function(path) return if string.find(path, "cut", 1, true) then nil else path end)
	end
	local out = {}
	for _, choice in got do table.insert(out, choice.path) end
	return table.concat(out, " ")
end
check("a pick leaves its tile in place", offered({ "/a.png", "/b.png" }, nil) == "/u.png /a.png /b.png"
	and offered({ "/a.png", "/b.png" }, { path = "/b.png", blob = "/b.png", label = "own" }) == "/u.png /a.png /b.png")
check("a damaged SVG does not hide the PNG beside it", offered({ { "/cut.svg", "/logo.png" }, { "/cut2.svg", "/cut2.png" }, "/b.png" }, nil) == "/u.png /logo.png /b.png")
check("a picture whose other file is in use shows once", offered({ { "/u.svg", "/u.png" }, "/a.png" }, nil) == "/u.png /a.png")
check("a saved logo stands for its picture", offered({ "/a.png", { "/icon.svg", "/icon.png" } }, { path = "/icon.png", blob = "x", label = "own" }) == "/u.png /a.png /icon.png")
check("a saved logo from elsewhere comes last", offered({ "/a.png" }, { path = "/x.png", blob = "x", label = "own" }) == "/u.png /a.png /x.png")
local many = {}
for i = 1, 20 do many[i] = "/" .. i .. ".png" end
check("a full list still shows it", select(2, string.gsub(offered(many, { path = "/x.png", blob = "x", label = "own" }), "%.png", "")) == 12
	and string.sub(offered(many, { path = "/x.png", blob = "x", label = "own" }), -6) == "/x.png")
check("a copy of the saved logo shows as it", offered({ "/a.png" }, { path = "/x.png", blob = "u", label = "own" }) == "/x.png /a.png")
local mixed = searched({ "/home/me", "/home/me/app" })
check("a project beside a home root is still searched", mixed ~= nil and mixed[3] == "/home/me/app" and mixed[4] == "-mindepth")
print("all checks passed")
