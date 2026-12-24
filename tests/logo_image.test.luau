--!nonstrict
-- Run with: luau tests/logo_image.test.luau
-- Which files a logo can be, what Tern gets of them and which need a ground
-- (lib/logo_image.luau).
local Logo = require("../lib/logo_image")

local function check(message, condition)
	assert(condition, message)
	print("ok " .. message)
end
local function is(bytes, mime, w, h)
	local a, b, c = Logo.check(bytes)
	return a == mime and b == w and c == h
end

-- `color`: the colour type (2: no transparency, 6: with it); `chunks`: before the pixels.
local function png(color, chunks)
	return "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\1\0\0\0\0\128\8" .. string.char(color) .. "\0\0\0crc4" .. (chunks or "")
		.. "\0\0\0\20IDAT" .. string.rep("x", 24) .. "\0\0\0\0IEND\174\66\96\130"
end
check("a whole PNG is one, with its size", is(png(2), "image/png", 256, 128))
check("a PNG whose first chunk has another length is none", is(string.gsub(png(2), "\0\13IHDR", "\0\12IHDR"), nil))
check("a cut one is not, and neither is one that is too large for Tern", is(string.sub(png(2), 1, -5), nil) and is(string.gsub(png(2), "IHDR\0\0", "IHDR\0\1"), nil))

local frame = "\255\192\0\11\8\0\64\0\32\1\1\17\0"
local scan = "\255\218\0\8\1\1\0\0\63\0" .. string.rep("ab\255\0\255\208", 900)
local thumbnail = "\255\225\0\60Exif\0\0\255\216" .. frame .. "\255\218\0\8\1\1\0\0\63\0ab\255\217" .. string.rep("x", 23)
check("a whole JPEG is one, with its own size and not its thumbnail's", is("\255\216" .. thumbnail .. string.gsub(frame, "\0\32", "\0\64") .. scan .. "\255\217", "image/jpeg", 64, 64))
check("a little after its end does no harm, nor do fill bytes", is("\255\216\255\255" .. frame .. scan .. "\255\255\217\0\0", "image/jpeg", 32, 64))
check("a second scan counts", is("\255\216" .. frame .. scan .. "\255\196\0\4\255\217" .. scan .. "\255\217", "image/jpeg", 32, 64))
check("a JPEG cut in its picture is none, though its thumbnail is near its end", is("\255\216" .. thumbnail, nil) and is("\255\216" .. thumbnail .. frame .. scan, nil))
check("a JPEG cut anywhere in its first bytes is none", (function()
	local whole = "\255\216" .. thumbnail .. frame .. "\255\218\0\8\1\1\0\0\63\0ab\255\217"
	for i = 1, #whole - 1 do if Logo.check(string.sub(whole, 1, i)) then return false end end
	return Logo.check(whole) == "image/jpeg"
end)())

local function webp(chunk, body) return "RIFF" .. string.pack("<I4", 12 + #body) .. "WEBP" .. chunk .. string.pack("<I4", #body) .. body end
local extended = webp("VP8X", "\16\0\0\0\127\0\0\63\0\0" .. string.rep("x", 20))
check("a WebP of each kind is one", is(extended, "image/webp", 128, 64)
	and is(webp("VP8L", "\47" .. string.pack("<I4", 99 + 49 * 16384 + 268435456) .. string.rep("x", 20)), "image/webp", 100, 50)
	and is(webp("VP8 ", "abc\157\1\42\200\0\100\0" .. string.rep("x", 20)), "image/webp", 200, 100))
check("a cut WebP is none", is(string.sub(extended, 1, -2), nil))

local svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 8 4"><path d="M0 0h8v8z"/></svg>\n'
for name, text in {
	plain = svg,
	["with a byte order mark and an XML declaration"] = "\239\187\191<?xml version=\"1.0\"?>\n" .. svg,
	["with a comment that names <html>"] = "<!-- from <html> -->\n" .. svg,
	["with a doctype"] = '<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/x.dtd">\n' .. svg,
	["with its first element over two lines"] = string.gsub(svg, "<svg ", "<svg\n", 1),
	["with a prefix on its elements"] = '<s:svg xmlns:s="http://www.w3.org/2000/svg" viewBox=\'0,0,8,4\'><s:path d="M0 0"/></s:svg >',
	["with a width and a height"] = '<svg width="8px" height=" 4 " viewBox="0 0 99 99"></svg>',
	["with sizes in other units"] = '<svg width="6pt" height="4px" viewBox="0 0 99 99"></svg>',
	["with its size in powers of ten"] = '<svg viewBox="0 -1e+1 8e+0 40E-1"></svg>',
	["with a width of its place"] = '<svg width="100%" height="100%" viewBox="0 0 8 4"></svg>',
} do
	check("an SVG " .. name .. " is one", is(text, "image/svg+xml", 8, 4))
end
for name, text in {
	["a cut SVG"] = string.sub(svg, 1, 60), ["a page that holds an SVG"] = "<html><body>" .. svg .. "</body></html>",
	["a comment that never ends"] = "<!-- " .. svg, ["plain text"] = "logo", ["an empty file"] = "", ["another element"] = '<svgx viewBox="0 0 1 1"></svg>',
	["an SVG of no height"] = '<svg viewBox="0 0 8 0"></svg>',
	["an SVG that declares entities, which Tern does not draw"] = '<!DOCTYPE svg [ <!ENTITY a "b"> ]>\n' .. svg,
} do
	check(name .. " is none", is(text, nil))
end

-- A long run of spaces before a stray mark costs one pass, not one per space.
local long = '<svg width="1' .. string.rep(" ", 32000) .. '!" height="1"></svg>'
local from = os.clock()
check("a width with something after it counts as none, and reads fast", is(long, "image/svg+xml", 100, 100) and os.clock() - from < 0.5)
check("an SVG without a size gets Tern's", is("<svg width='100%'></svg>", "image/svg+xml", 100, 100))
check("base64", Logo.base64("a") == "YQ==" and Logo.base64("ab") == "YWI=" and Logo.base64("\0\255\254hello") == "AP/+aGVsbG8=" and Logo.base64("") == "")
local clear = png(6)
check("a logo goes to Tern as its file is; an SVG with a word that keeps Tern from adding a ground", Logo.plain(clear, "image/png") == clear
	and Logo.plain(svg, "image/svg+xml") == svg .. "<!--prefers-color-scheme-->" and is(Logo.plain(svg, "image/svg+xml"), "image/svg+xml", 8, 4))
local full = '<svg viewBox="0 0 1 1">' .. string.rep(" ", Logo.BYTES - 30) .. "</svg>"
check("an SVG with no room for the word stays within Tern's limit", Logo.plain(full, "image/svg+xml") == full)
local sent = Logo.grounded(clear, "image/png", 256, 128)
check("a PNG that needs a ground goes in an SVG of its size", is(sent, "image/svg+xml", 256, 128)
	and string.find(sent, 'href="data:image/png;base64,' .. Logo.base64(clear) .. '"', 1, true) ~= nil)
check("one too large for that gets none", Logo.grounded(png(6, string.rep("x", 200000)), "image/png", 1, 1) == nil)
check("an SVG that asks for the colour scheme loses the question", Logo.grounded("<svg>@media (prefers-color-scheme: dark)<text>prefers-color-scheme</text></svg>", "image/svg+xml", 1, 1)
	== "<svg>@media (x-color-scheme: dark)<text>prefers-color-scheme</text></svg>")

-- What sips writes: 10 by 10 pixels, the first `count` of them `ink` (blue, green, red, alpha).
local function bmp(count, ink, more, rest)
	local head = "BM" .. string.pack("<I4I4I4I4i4i4I2I2", 554, 0, 154, 140, 10, -10, 1, 32) .. string.rep("\0", 124)
	return head .. string.rep(string.char(table.unpack(ink)), count) .. string.rep(string.char(table.unpack(rest or { 0, 0, 0, 0 })), more or 0)
		.. string.rep("\0\0\0\0", 100 - count - (more or 0))
end
for name, case in {
	["a red one"] = { 40, { 46, 74, 214, 255 } }, ["a grey one"] = { 24, { 110, 110, 110, 255 } }, ["a yellow one"] = { 30, { 0, 200, 250, 255 } },
	["a blue one"] = { 30, { 230, 70, 60, 255 } }, ["a dark red one"] = { 30, { 20, 20, 170, 255 } }, ["one half dark, half clear"] = { 20, { 40, 25, 20, 255 }, 20, { 230, 70, 80, 255 } },
	["a black tile that fills its place"] = { 90, { 0, 0, 0, 255 } }, ["an empty picture"] = { 0, { 0, 0, 0, 0 } },
} do
	check(name .. " is not hidden", Logo.hidden(bmp(table.unpack(case))) == false)
end
for name, case in {
	["a black one"] = { 30, { 0, 0, 0, 255 } }, ["a navy one"] = { 30, { 112, 48, 0, 255 } }, ["a dark grey one"] = { 30, { 57, 57, 57, 255 } }, ["a white one"] = { 30, { 255, 255, 255, 255 } },
	["a dark one with a small bright part"] = { 30, { 57, 57, 57, 255 }, 4, { 26, 106, 202, 255 } }, ["a thin dark drawing"] = { 20, { 10, 10, 10, 60 } },
} do
	check(name .. " is hidden", Logo.hidden(bmp(table.unpack(case))) == true)
end
local opaque = bmp(30, { 0, 0, 0, 255 })
check("a picture without transparency is not hidden", Logo.hidden(string.sub(opaque, 1, 28) .. "\24\0" .. string.sub(opaque, 31)) == false)
check("other output says nothing", Logo.hidden("") == nil and Logo.hidden("BM") == nil and Logo.hidden(string.rep("x", 200)) == nil
	and Logo.hidden(string.sub(opaque, 1, 28) .. "\8\0" .. string.sub(opaque, 31)) == nil)

local files = { ["/home/me/a.png"] = svg, ["/x"] = "no" }
local fs = { read = function(path, max)
	assert(max == Logo.BYTES)
	return files[path] or error("none")
end }
local bytes, kind, w, h = Logo.read(fs, "~/a.png", "/home/me")
check("the content names the type, not the file's name", bytes == svg and kind == "image/svg+xml" and w == 8 and h == 4)
check("a missing file, a file of another type and a path with a line break give none",
	Logo.read(fs, "/none", nil) == nil and Logo.read(fs, "/x", nil) == nil and Logo.read(fs, "/a\nb", nil) == nil)
print("all checks passed")
