--!strict
-- A project's or a sphere's logo, read on the block's own machine. The
-- bounded read rejects oversized files, symlinks and nonregular files before
-- it reads their bytes.
local Png = {}

Png.PATH_BYTES = 1024 -- bytes in a logo path
Png.BYTES = 262144 -- a logo PNG read from disk

-- The PNG's bytes; nil when `path` holds no whole PNG within the limits.
-- `home` is what a leading `~/` stands for.
function Png.read(fs: any, path: string, home: string?): string?
	if path == "" or #path > Png.PATH_BYTES or string.find(path, "%c") then return nil end
	if string.sub(path, 1, 2) == "~/" then
		if not home then return nil end
		path = home .. string.sub(path, 2)
	end
	local ok, bytes = pcall(function() return fs.read(path, Png.BYTES) end)
	-- A signature alone would accept a truncated file. Check its first and
	-- last chunks before handing the bytes to Tern as an image.
	if not ok or type(bytes) ~= "string" or #bytes < 57
		or string.sub(bytes, 1, 16) ~= "\137PNG\r\n\26\n\0\0\0\13IHDR"
		or string.sub(bytes, -12) ~= "\0\0\0\0IEND\174\66\96\130" then return nil end
	return bytes
end

-- The PNG as an image blob id of the block.
function Png.load(cx: BlockCx, path: string, home: string?): string?
	local bytes = Png.read(tern.fs, path, home)
	if bytes == nil then return nil end
	local made, id = pcall(function() return cx:blob(bytes, "image/png") end)
	return if made and type(id) == "string" then id else nil
end

return Png
