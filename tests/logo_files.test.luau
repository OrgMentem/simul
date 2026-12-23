--!nonstrict
-- Run with: luau tests/logo_files.test.luau
-- Which images a sphere's sheet offers for its logo (lib/logo_files.luau).
local Files = require("../lib/logo_files")

local function check(message, condition)
	assert(condition, message)
	print("ok " .. message)
end
local function rank(paths, roots, own, others)
	return table.concat(Files.rank(table.concat(paths, "\0") .. "\0", roots, own, others or {}), " ")
end

check("each project's best image comes before any project's second",
	rank({ "/w/a/x/logo.png", "/w/a/logo.png", "/w/b/docs/assets/icon.png" }, { "/w" }, "/w") == "/w/a/logo.png /w/b/docs/assets/icon.png /w/a/x/logo.png")
check("of one icon in several sizes only the largest stays",
	rank({ "/w/a/icon16.png", "/w/a/icon128.png", "/w/a/icon48.png" }, { "/w" }, "/w") == "/w/a/icon128.png")
check("two marks with numbers of their own both stay",
	rank({ "/w/a/team1-logo64.png", "/w/a/team2-logo128.png" }, { "/w" }, "/w") == "/w/a/team1-logo64.png /w/a/team2-logo128.png")
check("width by height is a size", rank({ "/w/a/favicon-192x192.png", "/w/a/favicon-512x512.png" }, { "/w" }, "/w") == "/w/a/favicon-512x512.png")
check("four folders deep in a project counts, five do not, with and without a projects folder",
	rank({ "/w/a/1/2/3/4/logo.png", "/w/b/1/2/3/4/5/logo.png" }, { "/w" }, "/w") == "/w/a/1/2/3/4/logo.png"
		and rank({ "/p/1/2/3/4/5/logo.png" }, { "/p" }, nil) == "")
check("a project placed by hand from another sphere's folder keeps its images",
	rank({ "/w/forks/app/logo.png", "/w/forks/x/logo.png" }, { "/w", "/w/forks/app" }, "/w", { "/w/forks" }) == "/w/forks/app/logo.png")
check("a small favicon is left out; a version number is no size",
	rank({ "/w/a/favicon-32.png", "/w/a/logo-2.png" }, { "/w" }, "/w") == "/w/a/logo-2.png")
check("one project gives at most three images",
	select(2, string.gsub(rank({ "/w/a/1/logo.png", "/w/a/2/logo.png", "/w/a/3/logo.png", "/w/a/4/logo.png" }, { "/w" }, "/w"), "logo", "")) == 3)
check("a folder of another sphere inside this one is left out",
	rank({ "/w/forks/x/logo.png", "/w/a/logo.png" }, { "/w" }, "/w", { "/w/forks" }) == "/w/a/logo.png")
check("a project of this sphere inside another's folder stays",
	rank({ "/o/p/logo.png" }, { "/o/p" }, nil, { "/o" }) == "/o/p/logo.png")
check("no output gives no images", #Files.rank("", { "/w" }, "/w", {}) == 0)
print("all checks passed")
