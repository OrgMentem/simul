-- Path tests used at admission, stop and resume.
local Paths = {}

function Paths.canon(path)
	if type(path) ~= "string" then return path end
	if path == "/private/tmp" or path == "/private/var" or path:sub(1, 13) == "/private/tmp/" or path:sub(1, 13) == "/private/var/" then
		return path:sub(9)
	end
	return path
end

function Paths.under(path, root)
	path, root = Paths.canon(path), Paths.canon(root)
	return type(path) == "string" and type(root) == "string" and string.sub(root, 1, 1) == "/"
		and (path == root or string.sub(path, 1, #root + 1) == root .. "/")
end

function Paths.path(path, from, to)
	if type(to) ~= "string" or string.sub(to, 1, 1) ~= "/" or not Paths.under(path, from) then return nil end
	return to .. string.sub(Paths.canon(path), #Paths.canon(from) + 1)
end

return Paths
