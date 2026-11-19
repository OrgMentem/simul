--!strict
-- Load a project mark on the roster's machine. The bounded read rejects
-- oversized files, symlinks and nonregular files before it reads their bytes.
local C = require("./contracts")
local Png = {}

function Png.load(cx: BlockCx, path: string): string?
	if path == "" or #path > C.LIMIT.logo_path or string.find(path, "%c") then return nil end
	if string.sub(path, 1, 2) == "~/" then
		local home = tern.getenv("HOME")
		if not home then return nil end
		path = home .. string.sub(path, 2)
	end
	local ok, bytes = pcall(tern.fs.read, path, C.LIMIT.logo_bytes)
	-- A signature alone would accept a truncated file. Check its first and
	-- last chunks before handing the bytes to Tern as an image.
	if not ok or type(bytes) ~= "string" or #bytes < 57
		or string.sub(bytes, 1, 16) ~= "\137PNG\r\n\26\n\0\0\0\13IHDR"
		or string.sub(bytes, -12) ~= "\0\0\0\0IEND\174\66\96\130" then return nil end
	local made, id = pcall(function() return cx:blob(bytes, "image/png") end)
	return if made and type(id) == "string" then id else nil
end

return Png
