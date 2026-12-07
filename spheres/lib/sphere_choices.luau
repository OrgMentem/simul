--!strict
-- Discovery choices and folder matches shared by the editor and roster.

local Spheres = require("./spheres")
local J = require("./ojson")

local RP = {}

export type Choices = {
	inc: { [string]: boolean }, -- folders taken in although not active
	out: { [string]: boolean }, -- folders left out although active
}

local IN, OUT = "repo-in:", "repo-out:"

-- The choices in a spheres file's tree (absent or malformed: none).
function RP.read(tree: any, home: string, macos: boolean?): Choices
	local out: Choices = { inc = {}, out = {} }
	local mine = J.get(J.get(tree, "editors"), Spheres.EDITOR)
	if not J.is_obj(mine) then return out end
	for _, key in (mine :: any).keys do
		if J.get(mine, key) ~= true then continue end
		local target, offset
		if string.sub(key, 1, #IN) == IN then
			target, offset = out.inc, #IN + 1
		elseif string.sub(key, 1, #OUT) == OUT then
			target, offset = out.out, #OUT + 1
		end
		if target ~= nil and offset ~= nil then
			local folder = Spheres.norm(string.sub(key, offset), home)
			if folder ~= nil then
				if macos then
					local top = string.match(folder, "^/([^/]+)")
					if top == "tmp" or top == "var" or top == "etc" then folder = "/private" .. folder end
				end
				target[folder] = true
			end
		end
	end
	return out
end

-- The sphere whose projects folder or folder auto-add holds `path` most
-- closely (nil: none, so the card shows in Other). /private/tmp and /tmp
-- count as one place (Spheres.place_key).
function RP.sphere_of(reg: Spheres.SpheresFile, path: string, home: string): Spheres.Sphere?
	path = Spheres.place_key(path)
	local best: Spheres.Sphere?, depth = nil, -1
	for _, sphere in reg.spheres do
		local function try(folder: string?)
			if folder == nil then return end
			folder = Spheres.place_key(folder)
			if Spheres.under(path, folder) and Spheres.depth(folder) > depth then
				best, depth = sphere, Spheres.depth(folder)
			end
		end
		try(Spheres.projects_folder(sphere, home))
		for _, add in sphere.auto_adds do
			if add.kind == "folder" then try(add.value) end
		end
	end
	return best
end

return RP

