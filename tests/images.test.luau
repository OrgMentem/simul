--!nonstrict
-- Run with: luau tests/images.test.luau
local Fake = require("./helpers/fake_ui")
local Images = require("../lib/images")
local U = require("../lib/ui")
U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local function list(t: { string }): string
	return "[" .. table.concat(t, ", ") .. "]"
end

-- A paste that names one image file is that image; anything else is text.
check("a pasted image path is an image", Images.pasted_path("/Users/me/Shot 1.PNG\n") == "/Users/me/Shot 1.PNG")
check("a relative path is text", Images.pasted_path("shot.png") == nil)
check("a path that is no image is text", Images.pasted_path("/tmp/notes.txt") == nil)
check("two paths are text", Images.pasted_path("/tmp/a.png\n/tmp/b.png") == nil)
check("a sentence with a path is text", Images.pasted_path("see /tmp/a.png") == nil)

-- A paste that could not be saved says why when the script did (its private folder).
check("a save failure with nothing on stderr gets the plain notice", Images.save_failure("") == "Could not save the clipboard's image" and Images.save_failure("  \n") == "Could not save the clipboard's image")
check("the script's own failure asks for the image file, not a folder check", Images.save_failure("clip-image: cannot read the clipboard\n") == "Could not save the clipboard's image: cannot read the clipboard. Paste the image file instead.")
local refused = Images.save_failure("/var/folders/x/T/simul-501 is not this user's own folder (a folder of uid 501, mode 700)\nmore\n")
check("a save failure shows the folder and why", string.find(refused, "/var/folders/x/T/simul-501 is not this user's own folder", 1, true) ~= nil and string.find(refused, "more", 1, true) == nil, refused)
check("a save failure says what to do", string.find(refused, "owner and mode", 1, true) ~= nil and string.find(refused, "paste the image file", 1, true) ~= nil, refused)

-- A pasted image is a token in the field: the glyph and its number.
local I = Images.ICON
local buf: any = { text = "", cursor = 0 }
check("a token after a word gets a space", Images.attach(buf, "look at", "/tmp/a.png") == " " .. I .. "#1 ")
check("a token at the start or after a space does not", Images.attach(buf, "", "/tmp/b.png") == I .. "#2 " and Images.attach(buf, "x\n", "/tmp/c.png") == I .. "#3 ")
check("the same image pasted again keeps its number", Images.attach(buf, "", "/tmp/a.png") == I .. "#1 " and #buf.images == 3)
local typed = "see " .. I .. "#1 and " .. I .. "#3, not " .. I .. "#9 or #2"
check("the tokens a text holds, in order, each once", table.concat(Images.tokens(typed .. " " .. I .. "#1"), ",") == "1,3,9")
check("the sent text names each known image as omp's mention", Images.expand(typed, buf.images) == "see @/tmp/a.png and @/tmp/c.png, not " .. I .. "#9 or #2", Images.expand(typed, buf.images))
check("a path with a space is quoted when sent", Images.expand(I .. "#1", { "/Users/me/Shot 1.png" }) == '@"/Users/me/Shot 1.png"')
check("a text without images is sent as it is", Images.expand(typed, nil) == typed)
check("#1 typed by hand is no token", Images.expand("issue #1", buf.images) == "issue #1")
check("the × takes its token and the space after it out", Images.without_token("a " .. I .. "#1 b " .. I .. "#12 c", 1) == "a b " .. I .. "#12 c")
local decor = Images.decor("é😀 " .. I .. "#2 x")
check("a token is drawn in the accent colour at its UTF-16 offsets", decor ~= nil and #decor == 1 and decor[1].from == 4 and decor[1].to == 7 and decor[1].s == "accent", decor and (decor[1].from .. "-" .. decor[1].to) or "nil")
check("a PNG's size comes from its header", Images.size("\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\2\209\0\0\6\32") == "721x1568")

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

-- The tiles: the tokens' images, then the mentions', only those with a blob,
-- each × naming its field and its kind and number.
local ctx: any = { images = { ["/tmp/b.jpg"] = { blob = "blob-b" }, ["/tmp/a.png"] = { blob = "blob-a", size = "721x1568" } } }
local strip = Images.strip(ctx, { text = I .. "#1 " .. I .. "#2 @/tmp/b.jpg", images = { "/tmp/a.png", "/tmp/gone.png" } }, "r42")
local acts: { string } = {}
local blobs: { string } = {}
Fake.walk(strip, function(n)
	local act = if type(n.p.key) == "string" then string.match(n.p.key, "^keep%-(unattach=.*)$") else nil
	if act ~= nil then
		table.insert(acts, act)
	end
	if n.k == "image" then
		table.insert(blobs, n.p.blob)
	end
end)
check("a tile for each image with a blob", list(blobs) == "[blob-a, blob-b]", list(blobs))
check("each × names its field, kind and number", list(acts) == "[unattach=r42|t1, unattach=r42|m1]", list(acts))
check("image removal has no duplicate click action", #Fake.all(strip, function(n) return Fake.act(n) ~= nil end) == 0)
check("a token's tile shows its number and the PNG's size", string.find(Fake.text(strip), "#1", 1, true) ~= nil and string.find(Fake.text(strip), "721x1568", 1, true) ~= nil, Fake.text(strip))
local fresh_ctx: any = { images = { ["/tmp/a.png"] = { blob = "blob-a", fresh = true }, ["/tmp/b.jpg"] = { blob = "blob-b" } } }
local fresh_strip = Images.strip(fresh_ctx, { text = I .. "#1 @/tmp/b.jpg", images = { "/tmp/a.png" } }, "r42")
check("a tile pasted a moment ago scales in; the others are just there", fresh_strip ~= nil and Fake.has_class(Fake.by_key(fresh_strip, "t1"), "is-new") and not Fake.has_class(Fake.by_key(fresh_strip, "m1"), "is-new"))
check("no strip without images", Images.strip(ctx, { text = "plain text" }, "f") == nil and Images.strip({}, { text = I .. "#1", images = { "/tmp/a.png" } }, "f") == nil)
-- A paste still being saved from the clipboard: a spinning tile for that
-- field only, before any image of it has a blob.
local waiting: any = { text = "" }
local other: any = { text = "" }
local wait_strip = Images.strip({ pasting = { [waiting] = 2 } }, waiting, "f")
check("each paste being saved shows a spinning tile, with no image yet", wait_strip ~= nil
	and #Fake.all(wait_strip, function(n) return n.k == "spinner" end) == 2
	and Fake.has_class(Fake.by_key(wait_strip, "p1"), "is-loading"))
check("another field's paste gives this field no tile", Images.strip({ pasting = { [waiting] = 1 } }, other, "f") == nil)

T.done()
