--!strict
-- A project's or a sphere's logo: a PNG, JPEG or SVG file, read on the
-- block's own machine. The bounded read rejects oversized files, symlinks and
-- nonregular files before it reads their bytes.
local Logo = {}

Logo.PATH_BYTES = 1024 -- bytes in a logo path
Logo.BYTES = 262144 -- a logo file read from disk

-- Whether `text` is an SVG document: its first element, after the XML
-- declaration, comments and a doctype, is <svg>, and the file has its end. A
-- doctype that declares entities (old Illustrator files) is refused: Tern
-- does not draw those.
local function is_svg(text: string): boolean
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
			local root = string.match(text, "^<([%w_%-]*:?svg)[%s>]", at)
			return (root == "svg" or root ~= nil and string.sub(root, -4) == ":svg") and string.find(text, "</" .. string.gsub(root, "%-", "%%-") .. "%s*>", at) ~= nil
		end
		if close == nil then return false end
		at = close + 1
	end
end

-- The image type of whole file `bytes`, whatever its name says, or nil. A
-- signature alone would accept a truncated file, which Tern cannot draw, so
-- each type is also checked for its end.
function Logo.mime(bytes: string): string?
	if string.sub(bytes, 1, 16) == "\137PNG\r\n\26\n\0\0\0\13IHDR" then
		return if #bytes >= 57 and string.sub(bytes, -12) == "\0\0\0\0IEND\174\66\96\130" then "image/png" else nil
	elseif string.sub(bytes, 1, 3) == "\255\216\255" then
		-- Cameras can write a little after the end marker.
		return if string.find(bytes, "\255\217", math.max(4, #bytes - 4096), true) then "image/jpeg" else nil
	end
	return if is_svg(bytes) then "image/svg+xml" else nil
end

-- The file's bytes and image type; nil when `path` holds no whole image
-- within the limits. `home` is what a leading `~/` stands for.
function Logo.read(fs: any, path: string, home: string?): (string?, string?)
	if path == "" or #path > Logo.PATH_BYTES or string.find(path, "%c") then return nil, nil end
	if string.sub(path, 1, 2) == "~/" then
		if not home then return nil, nil end
		path = home .. string.sub(path, 2)
	end
	local ok, bytes = pcall(function() return fs.read(path, Logo.BYTES) end)
	if not ok or type(bytes) ~= "string" then return nil, nil end
	local mime = Logo.mime(bytes)
	if mime == nil then return nil, nil end
	return bytes, mime
end

-- The file as an image blob id of the block.
function Logo.load(cx: BlockCx, path: string, home: string?): string?
	local bytes, mime = Logo.read(tern.fs, path, home)
	if bytes == nil then return nil end
	local made, id = pcall(function() return cx:blob(bytes, mime :: string) end)
	return if made and type(id) == "string" then id else nil
end

return Logo
