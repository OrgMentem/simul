--!nonstrict
-- Run with: luau tests/images.test.luau
local Fake = require("./helpers/fake_ui")
local Images = require("../lib/images")
local U = require("../lib/ui")
U.use(Fake.ui)

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function list(t: { string }): string
	return "[" .. table.concat(t, ", ") .. "]"
end

-- A paste that names one image file is that image; anything else is text.
check("a pasted image path is an image", Images.pasted_path("/Users/me/Shot 1.PNG\n") == "/Users/me/Shot 1.PNG")
check("a relative path is text", Images.pasted_path("shot.png") == nil)
check("a path that is no image is text", Images.pasted_path("/tmp/notes.txt") == nil)
check("two paths are text", Images.pasted_path("/tmp/a.png\n/tmp/b.png") == nil)
check("a sentence with a path is text", Images.pasted_path("see /tmp/a.png") == nil)

-- The mention stands alone: omp reads `@` only at a word's start.
check("a mention after a word gets a space", Images.mention("look at", "/tmp/a.png") == " @/tmp/a.png ")
check("a mention after a space or at the start does not", Images.mention("look ", "/tmp/a.png") == "@/tmp/a.png " and Images.mention("", "/tmp/a.png") == "@/tmp/a.png ")
check("a mention after a line break does not", Images.mention("look\n", "/tmp/a.png") == "@/tmp/a.png ")
check("a path with a space is quoted", Images.mention("", "/Users/me/Shot 1.png") == '@"/Users/me/Shot 1.png" ')

-- Which images a text mentions.
local text = "fix @/tmp/a.png and @/tmp/b.jpg, also @/tmp/a.png mail@/tmp/c.png @/tmp/d.txt @\"/Users/me/Shot 1.png\" end"
local found = Images.mentioned(text)
check("mentions in order, each once, quoted ones too", list(found) == "[/tmp/a.png, /tmp/b.jpg, /Users/me/Shot 1.png]", list(found))
check("an @ inside a word is no mention", table.find(found, "/tmp/c.png") == nil, list(found))
check("a sentence's comma is not part of the path", Images.without("see @/tmp/b.jpg, then", "/tmp/b.jpg") == "see , then")
check("a file that is no image is no image mention", table.find(found, "/tmp/d.txt") == nil, list(found))

-- The × takes every mention of its image out, with the space after it.
check("without drops the mention and its space", Images.without("see @/tmp/a.png now @/tmp/a.png", "/tmp/a.png") == "see now ", Images.without("see @/tmp/a.png now @/tmp/a.png", "/tmp/a.png"))
check("without keeps other images", Images.without("@/tmp/a.png @/tmp/b.png", "/tmp/a.png") == "@/tmp/b.png")
check("without takes a quoted mention out", Images.without('x @"/Users/me/Shot 1.png" y', "/Users/me/Shot 1.png") == "x y")
local pasted = "hi" .. Images.mention("hi", "/tmp/a.png")
check("a pasted mention comes out whole", Images.without(pasted, "/tmp/a.png") == "hi ", Images.without(pasted, "/tmp/a.png"))

-- The thumbnails: only images with a blob, each × naming its field and place.
local ctx: any = { images = { ["/tmp/b.jpg"] = "blob-b", ["/tmp/a.png"] = "blob-a" } }
local strip = Images.strip(ctx, "@/tmp/a.png @/tmp/gone.png @/tmp/b.jpg", "r42")
local acts: { string } = {}
local blobs: { string } = {}
Fake.walk(strip, function(n)
	local act = Fake.act(n)
	if act ~= nil then
		table.insert(acts, act)
	end
	if n.k == "image" then
		table.insert(blobs, n.p.blob)
	end
end)
check("a thumbnail for each image with a blob", list(blobs) == "[blob-a, blob-b]", list(blobs))
check("each × names its field and its place among the mentions", list(acts) == "[unattach=r42|1, unattach=r42|3]", list(acts))
check("no strip without images", Images.strip(ctx, "plain text", "f") == nil and Images.strip({}, "@/tmp/a.png", "f") == nil)

if failures > 0 then
	print(string.format("%d failure(s)", failures))
end
