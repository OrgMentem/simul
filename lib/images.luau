--!strict
-- Pasted images in the reply and new-agent fields (user, 2026-11-04: "I'd
-- like to be able to paste images into the response and new agent fields,
-- including iOS"). Tern hands a block no image: a paste of one arrives as a
-- `paste` key with empty text, and a copied file as its path (Tern 0.9.11,
-- probed in a sandbox). So the roster saves the Mac's clipboard image to a
-- file (tools/clip-image.sh) and the field gets an `@<path>` mention: omp
-- attaches an image file that a prompt names after an `@` (its file
-- mentions), and an agent that gets the text another way can still read the
-- file. The field shows each image it names as a thumbnail with an ×.

local C = require("./contracts")
local U = require("./ui")

local Images = {}

-- Where pasted images go; macOS clears old files in /tmp by itself.
Images.DIR = "/tmp/agent-radar"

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

-- The image file a pasted text names: one absolute path with an image
-- extension and nothing else (a file copied in Finder pastes its path).
function Images.pasted_path(text: string): string?
	local path = string.match(text, "^%s*(/[^\n\r]-)%s*$")
	if path == nil or Images.mime(path) == nil then
		return nil
	end
	return path
end

-- Where a new paste goes, without its extension (tools/clip-image.sh adds
-- the one of the type it saves): its day and time and a counter, so two
-- pastes in a second do not meet, short enough for a phone's field.
function Images.base_for(now: number, n: number): string
	return string.format("%s/%s-%d", Images.DIR, os.date("%m%d-%H%M%S", now), n)
end

-- The text that mentions `path` at the cursor, given the text before it: a
-- space first unless the cursor starts a word, and a space after, so the
-- mention stands alone (omp reads `@` only at a word's start).
-- A path with a space is quoted, as omp's mentions allow.
function Images.mention(before: string, path: string): string
	local lead = if before == "" or string.match(before, "%s$") ~= nil then "" else " "
	local named = if string.find(path, "%s") ~= nil then '"' .. path .. '"' else path
	return lead .. "@" .. named .. " "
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

-- The thumbnails of the images a field's text mentions, those with a blob in
-- `ctx.images`; nil when there are none. `field` names the field in the ×'s
-- action: `unattach=<field>|<n>` drops the n-th mentioned image.
function Images.strip(ctx: C.ViewCtx, text: string, field: string): any?
	local blobs = ctx.images
	if blobs == nil then
		return nil
	end
	local tiles: { any } = {}
	for n, path in Images.mentioned(text) do
		local blob = blobs[path]
		if blob ~= nil then
			table.insert(tiles, U.div("ar-attach", {
				U.node("image", { blob = blob, aria = path }),
				U.ibutton("x", "x", "remove this image", "unattach=" .. field .. "|" .. n, "ar-attach-x"),
			}, "i" .. n))
		end
	end
	if #tiles == 0 then
		return nil
	end
	return U.div("ar-attachments", tiles, "images")
end

return Images
