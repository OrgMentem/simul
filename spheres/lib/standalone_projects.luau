--!nonstrict
local Spheres = require("./spheres")
local Projects = {}
local EMPTY = {}

local function collect(reg, home)
	local folders, fixed = {}, {}
	for path in reg.placements do fixed[path] = true end
	for _, sphere in reg.spheres do
		local folder = Spheres.projects_folder(sphere, home)
		if folder then folders[folder] = true end
		for _, add in sphere.auto_adds do
			if add.kind == "folder" then fixed[add.value] = true end
		end
	end
	return folders, fixed
end

local function cards(fixed, folders, stdout, home)
	for path in string.gmatch(stdout, "([^%z]+)%z") do fixed[path] = true end
	local paths, seen = {}, {}
	for path in fixed do
		local normal = Spheres.norm(path, home)
		local key = normal and Spheres.place_key(normal)
		if key and not seen[key] and not folders[normal] and normal ~= home and normal ~= "/" then
			seen[key] = true
			table.insert(paths, normal)
		end
	end
	table.sort(paths)
	local out = {}
	for _, path in paths do
		local name = string.match(path, "([^/]+)$")
		table.insert(out, { project = { name = name, cwd = path }, primary = path, folders = { path }, worktrees = EMPTY })
	end
	return out
end

function Projects.read(ctx, reg, home, text)
	local scan = ctx.scan
	if scan.pending or (scan.text == text and ctx.now_ms < (scan.next or 0)) then return scan.cards or EMPTY end
	local roots, fixed = collect(reg, home)
	local dirs = {}
	for dir in roots do table.insert(dirs, dir) end
	scan.text, scan.next = text, ctx.now_ms + 5000
	local function finish(stdout)
		scan.pending = false
		local out = cards(fixed, roots, stdout, home)
		local old = scan.cards
		if old and #old == #out then
			local same = true
			for i, fact in out do if fact.primary ~= old[i].primary then same = false; break end end
			if same then return end
		end
		scan.cards = out
		if #dirs > 0 then ctx.rerender() end
	end
	if #dirs == 0 then finish(""); return scan.cards or EMPTY end
	scan.pending = true
	local ok = pcall(tern.process.run, { "/bin/bash", tern.plugin.dir .. "/tools/projects-folders.sh" },
		{ stdin = table.concat(dirs, "\0") .. "\0", timeout_ms = 3000 }, function(result) finish(result.stdout or "") end)
	if not ok then scan.pending = false end
	return scan.cards or EMPTY
end

return Projects
