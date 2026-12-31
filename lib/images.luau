--!strict
-- Pasted images in the reply and new-agent fields (user, 2026-11-04: "I'd
-- like to be able to paste images into the response and new agent fields,
-- including iOS"). Tern hands a block no image: a paste of one arrives as a
-- `paste` key with empty text, and a copied file as its path (Tern 0.9.11,
-- probed in a sandbox). So the roster saves the Mac's clipboard image to a
-- file (tools/clip-image.sh: a new file under a unique name in this user's
-- own folder, tools/private-dir.sh), the field gets a token, and the text sent
-- names the file with an `@<path>` mention: omp
-- attaches an image file that a prompt names after an `@` (its file
-- mentions), and an agent that gets the text another way can still read the
-- file. The field shows a token in place of the path and each image as a
-- tile with an ×.

local C = require("./contracts")
local LogoImage = require("./logo_image")
local Pastes = require("./pastes")
local U = require("./ui")

local Images = {}


-- Thumbnails read at most this much of a file.
Images.MAX_BYTES = 8 * 1024 * 1024

local MIME: { [string]: string } = {
	png = "image/png",
	jpg = "image/jpeg",
	jpeg = "image/jpeg",
	gif = "image/gif",
	webp = "image/webp",
}

-- The image type a path's extension names, or nil.
function Images.mime(path: string): string?
	local ext = string.match(path, "%.([%w]+)$")
	return if ext ~= nil then MIME[string.lower(ext)] else nil
end

export type Shown = { blob: string, size: string? }

-- The blob of block `cx` for an image file, read once (`blobs` keeps it, false
-- when it does not read). `ask`: the question of omp's record that shows it. An
-- agent can write the file again for its next question, so each question reads
-- its pictures once, as omp's own form does.
function Images.load(blobs: { [string]: Shown | false }, cx: any, path: string, ask: string?): Shown?
	local key = if ask ~= nil then ask .. "\0" .. path else path
	local shown = blobs[key]
	if shown == nil then
		if not LogoImage.ready(cx, path) then
			return nil
		end
		shown = false
		local mime = Images.mime(path)
		if mime ~= nil then
			local ok, bytes = pcall(tern.fs.read, path, Images.MAX_BYTES)
			if ok and type(bytes) == "string" and bytes ~= "" then
				local made, blob = pcall(function()
					return cx:blob(bytes, mime)
				end)
				if made and type(blob) == "string" then
					shown = { blob = blob, size = Images.size(bytes) }
				end
			end
		end
		blobs[key] = shown
	end
	return if shown then shown else nil
end

-- The image file a pasted text names: one absolute path with an image
-- extension and nothing else (a file copied in Finder pastes its path).
function Images.pasted_path(text: string): string?
	local path = string.match(text, "^%s*(/[^\n\r]-)%s*$")
	if path == nil or Images.mime(path) == nil then
		return nil
	end
	return path
end

-- The notice for a paste that tools/clip-image.sh could not save. The script
-- says why on stderr when its private folder fails (tools/private-dir.sh names
-- the folder and what is wrong with it): that line is shown, with what to do.
-- The script's own `clip-image:` lines name no folder.
-- A failure that says nothing gets the plain notice.
function Images.save_failure(stderr: string): string
	local why = string.match(stderr, "^%s*(%S[^\n]*)")
	if why == nil then
		return "Could not save the clipboard's image"
	end
	local own = string.match(why, "^clip%-image: (.*)")
	if own ~= nil then
		return "Could not save the clipboard's image: " .. string.sub(own, 1, 200) .. ". Paste the image file instead."
	end
	return "Could not save the clipboard's image: " .. string.sub(why, 1, 200) .. ". Check that folder's owner and mode, or paste the image file instead."
end

-- Each image mention in a text: its path and where the mention starts and
-- ends (bytes, the end with the one space that follows it), in order. A
-- mention starts a word; punctuation that ends a sentence is not part of an
-- unquoted path.
local function mentions(text: string): { { path: string, first: number, last: number } }
	local out = {}
	local at = 1
	while true do
		local first = string.find(text, "@", at, true)
		if first == nil then
			break
		end
		at = first + 1
		if first == 1 or string.match(string.sub(text, first - 1, first - 1), "%s") ~= nil then
			local quoted, after = string.match(text, '^"([^"\n]+)"()', first + 1)
			local path, last = quoted, after
			if path == nil then
				local raw, raw_after = string.match(text, "^(/[^%s]+)()", first + 1)
				if raw ~= nil then
					local trimmed = string.gsub(raw :: string, "[%.,;:!%?%)%]}'\"]+$", "")
					path, last = trimmed, (raw_after :: number) - (#(raw :: string) - #trimmed)
				end
			end
			if path ~= nil and string.sub(path :: string, 1, 1) == "/" and Images.mime(path :: string) ~= nil then
				local stop = (last :: number) - 1
				if string.match(string.sub(text, stop + 1, stop + 1), "[ \t]") ~= nil then
					stop += 1
				end
				table.insert(out, { path = path :: string, first = first, last = stop })
				at = stop + 1
			end
		end
	end
	return out
end

-- The image files a text mentions, in order, each once.
function Images.mentioned(text: string): { string }
	local out: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, found in mentions(text) do
		if not seen[found.path] then
			seen[found.path] = true
			table.insert(out, found.path)
		end
	end
	return out
end

-- `text` without its mentions of `path` (and the space after each).
function Images.without(text: string, path: string): string
	local parts: { string } = {}
	local at = 1
	for _, found in mentions(text) do
		if found.path == path then
			table.insert(parts, string.sub(text, at, found.first - 1))
			at = found.last + 1
		end
	end
	table.insert(parts, string.sub(text, at))
	return table.concat(parts)
end

-- Pasted images as tokens (user, 2026-11-04: "can you replace the image link
-- like Tern does in its own composer?"): the field holds an image glyph and
-- `#<n>` in place of the path, `buf.images[n]` holds the path, and the text
-- that is sent names each image as omp's mention (`Images.expand`). A token
-- that loses a character is plain text again and sends no image.
Images.ICON = "\u{f03e}"

local function token(n: number): string
	return Images.ICON .. "#" .. tostring(n)
end

-- The text to put at the cursor for an image pasted into `buf` (its number
-- once per path), given the text before the cursor: a space first unless
-- the cursor starts a word, and a space after.
function Images.attach(buf: any, before: string, path: string): string
	local images = buf.images or {}
	buf.images = images
	local n = table.find(images, path)
	if n == nil then
		table.insert(images, path)
		n = #images
	end
	local lead = if before == "" or string.match(before, "%s$") ~= nil then "" else " "
	return lead .. token(n :: number) .. " "
end

-- The image numbers a text's tokens name, in order, each once.
function Images.tokens(text: string): { number }
	local out: { number } = {}
	for digits in string.gmatch(text, Images.ICON .. "#(%d+)") do
		local n = tonumber(digits) :: number
		if not table.find(out, n) then
			table.insert(out, n)
		end
	end
	return out
end

-- What a send or a Save says while a pasted image is still being saved: it
-- would go without the image.
Images.PASTING = "The image is still being saved: try again in a moment"

-- Counts a file on its way to the field `buf` (`pasting`: the roster's count,
-- which every send and Save reads); call the result once it ended.
function Images.hold(pasting: { [any]: number }, buf: any): () -> ()
	pasting[buf] = (pasting[buf] or 0) + 1
	return function()
		local left = (pasting[buf] or 1) - 1
		pasting[buf] = if left > 0 then left else nil
	end
end

-- `text` as it is sent: each token of a known image becomes its mention.
function Images.expand(text: string, images: { string }?): string
	if images == nil or #images == 0 then
		return text
	end
	-- A callback that returns nil keeps the match (an unknown number).
	local out = (string.gsub :: any)(text, Images.ICON .. "#(%d+)", function(digits: string): string?
		local path = images[tonumber(digits) :: number]
		if path == nil then
			return nil
		end
		return "@" .. (if string.find(path, "%s") ~= nil then '"' .. path .. '"' else path)
	end)
	return out
end

-- What a cut or copy of `text` from the field `buf` puts on the clipboard:
-- each image as its mention and each long paste as its text, so a token never
-- names another field's image or paste. A paste whose file is gone keeps its
-- own token.
function Images.copied(text: string, buf: any): string
	return Pastes.expand_each(Images.expand(text, buf.images), buf.pastes)
end

-- `text` without the tokens of image `n` (and the space after each).
function Images.without_token(text: string, n: number): string
	local out = string.gsub(text, Images.ICON .. "#" .. tostring(n) .. "%f[%D] ?", "")
	return out
end

local function utf16(text: string): number
	local count = 0
	for _, code in utf8.codes(text) do
		count += if code > 0xFFFF then 2 else 1
	end
	return count
end

-- The editor decorations that draw each token in the accent colour (UTF-16
-- offsets, as the editor's `decor` takes them), a long paste's too
-- (lib/pastes.luau). With the field's `buf`, each token also says what Tern's
-- own cut or copy puts on the clipboard for it (`plain`).
function Images.decor(text: string, buf: any?): { any }?
	local out: { any }? = nil
	local at = 1
	while true do
		local first, last = string.find(text, Images.ICON .. "#%d+", at)
		if first == nil then
			break
		end
		local from = utf16(string.sub(text, 1, first - 1))
		local list = out or {}
		local found = string.sub(text, first, last :: number)
		local plain = if buf ~= nil then Images.expand(found, buf.images) else found
		table.insert(list, { from = from, to = from + utf16(found), s = "accent", plain = if plain ~= found then plain else nil })
		out = list
		at = (last :: number) + 1
	end
	return Pastes.decor(text, out, if buf ~= nil then buf.pastes else nil)
end

-- A PNG's size from its header ("721x1568"), or nil.
function Images.size(bytes: string): string?
	if string.sub(bytes, 1, 8) ~= "\137PNG\r\n\26\n" or #bytes < 24 then
		return nil
	end
	local w, h = (string.unpack :: any)(">I4>I4", bytes, 17)
	return string.format("%dx%d", w :: number, h :: number)
end

local function tile(ctx: C.ViewCtx, path: string, label: string, act: string, key: string): any?
	local shown = if ctx.images ~= nil then ctx.images[path] else nil
	if shown == nil then
		return nil
	end
	local meta: { any } = { U.text("ar-attach-n", label, "n") }
	if shown.size ~= nil then
		table.insert(meta, U.text("ar-attach-size", shown.size, "size"))
	end
	return U.div("ar-attach" .. (if shown.fresh then " is-new" else ""), {
		U.node("image", { blob = shown.blob, aria = path }),
		U.div("ar-attach-meta", meta, "meta"),
		if string.match(act, "^unattach=r%d+") ~= nil
			then U.keep_tap(U.ibutton("x", "x", "Remove this image", nil, "ar-attach-x"), act)
			else U.ibutton("x", "x", "Remove this image", act, "ar-attach-x"),
	}, key)
end

-- The tiles of the images a field holds, as Tern's composer shows them: a
-- thumbnail, the image's number and its size. Its tokens' images first
-- (`unattach=<field>|t<n>` drops one), then the image files its text names
-- with `@` (`|m<n>`, the n-th mention), then a spinning tile for each paste
-- still being saved from the clipboard (`ctx.pasting`), then its long pastes
-- (lib/pastes.luau). `field` names the field; nil when there are none.
function Images.strip(ctx: C.ViewCtx, buf: any, field: string): any?
	local pending = if ctx.pasting ~= nil then ctx.pasting[buf] or 0 else 0
	local texts = Pastes.tiles(buf, field)
	if ctx.images == nil and pending == 0 and #texts == 0 then
		return nil
	end
	local text: string = buf.text
	local tiles: { any } = {}
	local images = buf.images or {}
	for _, n in Images.tokens(text) do
		local path = images[n]
		local node = if path ~= nil then tile(ctx, path, "#" .. n, "unattach=" .. field .. "|t" .. n, "t" .. n) else nil
		if node ~= nil then
			table.insert(tiles, node)
		end
	end
	for n, path in Images.mentioned(text) do
		local node = tile(ctx, path, "@" .. (string.match(path, "[^/]+$") or path), "unattach=" .. field .. "|m" .. n, "m" .. n)
		if node ~= nil then
			table.insert(tiles, node)
		end
	end
	for i = 1, pending do
		table.insert(tiles, U.el("div", {
			key = "p" .. i,
			class = "ar-attach is-loading",
			attrs = { role = "status", ["aria-label"] = "Getting the image from the clipboard" },
		}, { U.div("ar-attach-wait", { U.busy_spinner() }, "wait") }))
	end
	for _, node in texts do
		table.insert(tiles, node)
	end
	if #tiles == 0 then
		return nil
	end
	if string.match(field, "^r%d+$") ~= nil then
		return U.keep_scroll("ar-attachments ar-reply-images", tiles, "images", ctx.ui ~= nil and ctx.ui.editing ~= nil)
	end
	return U.div("ar-attachments", tiles, "images")
end

-- Every image path a field's buffer holds (its tokens' and its mentions').
-- `away`: the field of an agent on another host. A mention there can come
-- from its prompt and names a file of that host, so only the tokens' count.
function Images.paths(buf: any, away: boolean?): { string }
	local out: { string } = {}
	local images = buf.images or {}
	for _, n in Images.tokens(buf.text) do
		if images[n] ~= nil and not table.find(out, images[n]) then
			table.insert(out, images[n])
		end
	end
	for _, path in if away then {} else Images.mentioned(buf.text) do
		if not table.find(out, path) then
			table.insert(out, path)
		end
	end
	return out
end

-- The images a sent prompt names with `@`, as thumbnails over its bubble
-- (user, 2026-11-23: "can simul render images in user messages?"), and the
-- text without the mentions they stand for. A file that no longer reads
-- (macOS clears old files in /tmp) keeps its mention as text.
function Images.sent(ctx: C.ViewCtx, text: string): (any?, string)
	if ctx.images == nil then
		return nil, text
	end
	local thumbs: { any } = {}
	for n, path in Images.mentioned(text) do
		local shown = ctx.images[path]
		if shown ~= nil then
			table.insert(thumbs, U.node("image", { key = "i" .. n, blob = shown.blob, aria = path }))
			text = Images.without(text, path)
		end
	end
	if #thumbs == 0 then
		return nil, text
	end
	return U.div("ar-prompt-imgs", thumbs, "imgs"), text
end

return Images
