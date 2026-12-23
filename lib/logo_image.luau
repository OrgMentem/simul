--!strict
-- A project's or a sphere's logo: a PNG, JPEG, WebP or SVG file, read on the
-- block's own machine. The bounded read rejects oversized files, symlinks and
-- nonregular files before it reads their bytes.
local Logo = {}

Logo.PATH_BYTES = 1024 -- bytes in a logo path
Logo.BYTES = 262144 -- a logo file read from disk; also the largest SVG Tern draws
Logo.FORMATS = "a PNG, JPEG, WebP or SVG image of at most 256 KiB"
local SIDE = 4096 -- the largest side Tern decodes

-- The whole number at `at`, as `format` of string.unpack stores it.
local function number(format: string, bytes: string, at: number): number
	return (string.unpack(format, bytes, at)) :: any
end

local function png_size(bytes: string): (number?, number?)
	if #bytes < 57 or string.sub(bytes, 9, 16) ~= "\0\0\0\13IHDR" or string.sub(bytes, -12) ~= "\0\0\0\0IEND\174\66\96\130" then return nil, nil end
	return number(">I4", bytes, 17), number(">I4", bytes, 21)
end

-- Walks the markers: a thumbnail in the metadata has an end marker of its
-- own, which says nothing about the image around it.
local function jpeg_size(bytes: string): (number?, number?)
	local at, w, h = 3, nil :: number?, nil :: number?
	while true do
		-- Any number of 255 bytes can come before the marker's type.
		local from = string.find(bytes, "[^\255]", at)
		if from == nil or from == at then return nil, nil end
		local marker = string.byte(bytes, from)
		at = from + 1
		if marker == 217 then return w, h end -- the end
		if at + 6 > #bytes then return nil, nil end
		if marker >= 192 and marker <= 207 and marker ~= 196 and marker ~= 200 and marker ~= 204 then
			h, w = number(">I2", bytes, at + 3), number(">I2", bytes, at + 5)
		end
		at += math.max(2, number(">I2", bytes, at))
		if marker == 218 then
			-- The scan's data: 255 0 and restart markers belong to it.
			local after = string.find(bytes, "\255[^\0\208-\215\255]", at)
			if after == nil then return nil, nil end
			at = after
		end
	end
end

local function webp_size(bytes: string): (number?, number?)
	if #bytes < 30 or #bytes < number("<I4", bytes, 5) + 8 then return nil, nil end
	local chunk = string.sub(bytes, 13, 16)
	if chunk == "VP8X" then
		return number("<I3", bytes, 25) + 1, number("<I3", bytes, 28) + 1
	elseif chunk == "VP8L" then
		local bits = number("<I4", bytes, 22)
		return bit32.band(bits, 16383) + 1, bit32.band(bit32.rshift(bits, 14), 16383) + 1
	elseif chunk == "VP8 " then
		return bit32.band(number("<I2", bytes, 27), 16383), bit32.band(number("<I2", bytes, 29), 16383)
	end
	return nil, nil
end

-- An attribute of an opening tag.
local function attribute(tag: string, name: string): string?
	return string.match(tag, "%s" .. name .. '%s*=%s*"([^"]*)"') or string.match(tag, "%s" .. name .. "%s*=%s*'([^']*)'")
end

local UNITS: { [string]: number } = { [""] = 1, px = 1, ["in"] = 96, cm = 96 / 2.54, mm = 96 / 25.4, pt = 96 / 72, pc = 16 }

-- The size of an SVG document: its first element, after the XML declaration,
-- comments and a doctype, is <svg>, and the file has its end. A doctype that
-- declares entities (old Illustrator files) is refused: Tern does not draw
-- those. One that gives no size gets Tern's own, 100 by 100.
local function svg_size(text: string): (number?, number?)
	local at = if string.sub(text, 1, 3) == "\239\187\191" then 4 else 1
	while true do
		at = string.match(text, "^%s*()", at) :: any
		local close: number? = nil
		if string.sub(text, at, at + 1) == "<?" then
			close = select(2, string.find(text, "?>", at, true)) :: any
		elseif string.sub(text, at, at + 3) == "<!--" then
			close = select(2, string.find(text, "-->", at, true)) :: any
		elseif string.sub(text, at, at + 8) == "<!DOCTYPE" then
			close = select(2, string.find(text, "^<!DOCTYPE[^%[>]*>", at)) :: any
		else
			break
		end
		if close == nil then return nil, nil end
		at = close + 1
	end
	local root = string.match(text, "^<([%w_%-]*:?svg)[%s>]", at)
	if root == nil or root ~= "svg" and string.sub(root, -4) ~= ":svg" then return nil, nil end
	local tag = string.match(text, "^[^>]*", at) :: string
	if string.find(text, "</" .. string.gsub(root, "%-", "%%-") .. "%s*>", at) == nil then return nil, nil end
	local function length(name: string): number?
		local digits, unit = string.match(attribute(tag, name) or "", "^%s*([%d%.]+)%s*(%a*)%s*$")
		local value, by = tonumber(digits or ""), UNITS[unit or ""]
		return if value and by then value * by else nil
	end
	local w, h = length("width"), length("height")
	if w == nil or h == nil then
		local box: { number } = {}
		for value in string.gmatch(attribute(tag, "viewBox") or "", "[%-%+%d%.eE]+") do table.insert(box, tonumber(value) or 0) end
		w, h = box[3] or 100, box[4] or 100
	end
	if w :: number <= 0 or h :: number <= 0 then return nil, nil end
	return w, h
end

-- The image type and size of whole file `bytes`, whatever its name says; nil
-- for a file that Tern would not draw: another type, one cut short, no size.
function Logo.check(bytes: string): (string?, number?, number?)
	local mime, w, h
	if string.sub(bytes, 1, 8) == "\137PNG\r\n\26\n" then
		mime, w, h = "image/png", png_size(bytes)
	elseif string.sub(bytes, 1, 3) == "\255\216\255" then
		mime, w, h = "image/jpeg", jpeg_size(bytes)
	elseif string.sub(bytes, 1, 4) == "RIFF" and string.sub(bytes, 9, 12) == "WEBP" then
		mime, w, h = "image/webp", webp_size(bytes)
	else
		w, h = svg_size(bytes)
		if w == nil then return nil, nil, nil end
		return "image/svg+xml", w, h
	end
	if w == nil or h == nil or w < 1 or h < 1 or w > SIDE or h > SIDE then return nil, nil, nil end
	return mime, w, h
end

-- The file's bytes, image type and size; nil when `path` holds no whole image
-- within the limits. `home` is what a leading `~/` stands for.
function Logo.read(fs: any, path: string, home: string?): (string?, string?, number?, number?)
	if path == "" or #path > Logo.PATH_BYTES or string.find(path, "%c") then return nil, nil, nil, nil end
	if string.sub(path, 1, 2) == "~/" then
		if not home then return nil, nil, nil, nil end
		path = home .. string.sub(path, 2)
	end
	local ok, bytes = pcall(function() return fs.read(path, Logo.BYTES) end)
	if not ok or type(bytes) ~= "string" then return nil, nil, nil, nil end
	local mime, w, h = Logo.check(bytes)
	if mime == nil then return nil, nil, nil, nil end
	return bytes, mime, w, h
end

local DIGITS = buffer.fromstring("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
function Logo.base64(bytes: string): string
	local from = buffer.fromstring(bytes)
	local size = #bytes
	local out = buffer.create(math.ceil(size / 3) * 4)
	buffer.fill(out, 0, 61) -- "="
	local at = 0
	for i = 0, size - 1, 3 do
		local left = size - i
		local bits = buffer.readu8(from, i) * 65536 + (if left > 1 then buffer.readu8(from, i + 1) * 256 else 0)
			+ (if left > 2 then buffer.readu8(from, i + 2) else 0)
		buffer.writeu8(out, at, buffer.readu8(DIGITS, bits // 262144))
		buffer.writeu8(out, at + 1, buffer.readu8(DIGITS, bits // 4096 % 64))
		if left > 1 then buffer.writeu8(out, at + 2, buffer.readu8(DIGITS, bits // 64 % 64)) end
		if left > 2 then buffer.writeu8(out, at + 3, buffer.readu8(DIGITS, bits % 64)) end
		at += 4
	end
	return buffer.tostring(out)
end

-- Whether a PNG or WebP can have transparent pixels.
local function transparent(bytes: string, mime: string): boolean
	if mime == "image/png" then
		local color = string.byte(bytes, 26)
		return color == 4 or color == 6 or string.find(string.sub(bytes, 1, (string.find(bytes, "IDAT", 34, true) or 34)), "tRNS", 34, true) ~= nil
	elseif mime == "image/webp" then
		local chunk = string.sub(bytes, 13, 16)
		return chunk == "VP8X" and bit32.btest(string.byte(bytes, 21), 16) or chunk == "VP8L" and bit32.btest(string.byte(bytes, 25), 16)
	end
	return false
end

-- What to send Tern. It puts a transparent SVG on the light or dark ground
-- that shows it when the theme's own ground hides it (a black logo in a dark
-- theme), but no other image: a transparent one goes inside an SVG. It leaves
-- out an SVG that asks for the colour scheme, yet draws it in its first
-- colours, so that question goes.
function Logo.drawn(bytes: string, mime: string, w: number, h: number): (string, string)
	if mime == "image/svg+xml" then
		return (string.gsub(bytes, "%(%s*prefers%-color%-scheme%s*:", "(x-color-scheme:")), mime
	elseif transparent(bytes, mime) and #bytes * 4 / 3 + 300 < Logo.BYTES then
		return string.format('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 %d %d"><image width="%d" height="%d" href="data:%s;base64,', w, h, w, h, mime)
			.. Logo.base64(bytes) .. '"/></svg>', "image/svg+xml"
	end
	return bytes, mime
end

-- The file as an image blob id of the block.
function Logo.load(cx: BlockCx, path: string, home: string?): string?
	local bytes, mime, w, h = Logo.read(tern.fs, path, home)
	if bytes == nil then return nil end
	local made, id = pcall(function() return cx:blob(Logo.drawn(bytes, mime :: string, w :: number, h :: number)) end)
	return if made and type(id) == "string" then id else nil
end

return Logo
