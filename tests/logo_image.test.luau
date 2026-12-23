--!nonstrict
-- Run with: luau tests/logo_image.test.luau
-- Which files a logo can be (lib/logo_image.luau).
local Logo = require("../lib/logo_image")

local function check(message, condition)
	assert(condition, message)
	print("ok " .. message)
end

local png = "\137PNG\r\n\26\n\0\0\0\13IHDR" .. string.rep("x", 40) .. "\0\0\0\0IEND\174\66\96\130"
check("a whole PNG is one, a cut one is not", Logo.mime(png) == "image/png" and Logo.mime(string.sub(png, 1, -5)) == nil)

local jpeg = "\255\216\255\224" .. string.rep("x", 5000) .. "\255\217"
check("a whole JPEG is one, with or without a little after its end", Logo.mime(jpeg) == "image/jpeg" and Logo.mime(jpeg .. "\0\0") == "image/jpeg")
check("a JPEG cut after its thumbnail is none", Logo.mime("\255\216\255\225\255\216\255\217" .. string.rep("x", 5000)) == nil)

local svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 8 8"><path d="M0 0h8v8z"/></svg>\n'
for name, text in {
	plain = svg,
	["with a byte order mark and an XML declaration"] = "\239\187\191<?xml version=\"1.0\"?>\n" .. svg,
	["with a comment that names <html>"] = "<!-- from <html> -->\n" .. svg,
	["with a doctype"] = '<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/x.dtd">\n' .. svg,
	["with a prefix on its elements"] = '<s:svg xmlns:s="http://www.w3.org/2000/svg"><s:path d="M0 0"/></s:svg >',
	["with its first element over two lines"] = string.gsub(svg, "<svg ", "<svg\n", 1),
} do
	check("an SVG " .. name .. " is one", Logo.mime(text) == "image/svg+xml")
end
for name, text in {
	["a cut SVG"] = string.sub(svg, 1, 60), ["a page that holds an SVG"] = "<html><body>" .. svg .. "</body></html>",
	["a comment that never ends"] = "<!-- " .. svg, ["plain text"] = "logo", ["an empty file"] = "", ["another element"] = "<svgx></svg>",
	["an SVG that declares entities, which Tern does not draw"] = '<!DOCTYPE svg [ <!ENTITY a "b"> ]>\n' .. svg,
} do
	check(name .. " is none", Logo.mime(text) == nil)
end

local files = { ["/home/me/a.png"] = svg, ["/x"] = "no" }
local fs = { read = function(path, max)
	assert(max == Logo.BYTES)
	return files[path] or error("none")
end }
local bytes, mime = Logo.read(fs, "~/a.png", "/home/me")
check("the content names the type, not the file's name", bytes == svg and mime == "image/svg+xml")
check("a missing file, a file of another type and a path with a line break give none",
	Logo.read(fs, "/none", nil) == nil and Logo.read(fs, "/x", nil) == nil and Logo.read(fs, "/a\nb", nil) == nil)
print("all checks passed")
