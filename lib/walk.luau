--!strict
-- The folders a regex can match in Settings › Projects (Spheres). The walk runs
-- breadth first from the home folder, 3 levels, at most 2000 folders; hidden
-- folders, ~/Library and node_modules are left out, and a git repository (a
-- folder with `.git`) is listed but not walked into (a project's inside holds
-- no projects folder). Count omp sessions by file name, without reading them.
-- tern.fs has no lstat, so a link to a folder is walked like a
-- folder; the 3 levels bound it.
--
-- Pure: the file calls come in as `Fs` (tern.fs's exists and list).

local Cache = require("./cache")

local Walk = {}

Walk.DEPTH = 3
Walk.MAX = 2000

export type Fs = { exists: (string) -> boolean, list: (string) -> { string } }
export type Folder = {
	path: string, depth: number, repo: boolean, sessions: number,
	-- Sessions in the folder and every walked folder below it.
	all_sessions: number,
}
export type Result = { home: string, folders: { Folder }, by_path: { [string]: Folder }, cut: boolean }

local function is_dir(fs: Fs, path: string): boolean
	local ok, yes = pcall(fs.exists, path .. "/.")
	return ok and yes == true
end

-- The folders under `home`, breadth first (the home folder itself first).
function Walk.run(fs: Fs, home: string): Result
	local root: Folder = { path = home, depth = 0, repo = false, sessions = 0, all_sessions = 0 }
	local out: Result = { home = home, folders = { root }, by_path = { [home] = root }, cut = false }
	local head = 1
	local count = 0
	while head <= #out.folders do
		local folder = out.folders[head]
		head += 1
		if folder.depth < Walk.DEPTH and not folder.repo then
			local ok, names = pcall(fs.list, folder.path)
			if ok then
				for _, name in names :: { string } do
					local skip = string.sub(name, 1, 1) == "." or name == "node_modules" or (folder.depth == 0 and name == "Library")
					if not skip then
						local path = folder.path .. "/" .. name
						if is_dir(fs, path) then
							if count >= Walk.MAX then
								out.cut = true
								break
							end
							count += 1
							local ok_git, git = pcall(fs.exists, path .. "/.git")
							local child: Folder = { path = path, depth = folder.depth + 1, repo = ok_git and git == true, sessions = 0, all_sessions = 0 }
							table.insert(out.folders, child)
							out.by_path[path] = child
						end
					end
				end
			end
		end
		if out.cut then
			break
		end
	end
	return out
end

-- Count each folder's session files once before adding the counts to its parents.
function Walk.sessions(fs: Fs, result: Result, sessions_dir: string, platform: string?)
	local canon = Cache.session_path(platform)
	local ok, names = pcall(fs.list, sessions_dir)
	local have: { [string]: boolean } = {}
	if ok then
		for _, name in names :: { string } do
			have[name] = true
		end
	end
	local function count(path: string): number
		for _, slug in Cache.slugs(path, result.home, canon) do
			if have[slug] then
				local listed, files = pcall(fs.list, sessions_dir .. "/" .. slug)
				if listed then
					local n = 0
					for _, file in files :: { string } do
						if string.sub(file, 1, 1) ~= "." and string.sub(file, -6) == ".jsonl" then
							n += 1
						end
					end
					return n
				end
			end
		end
		return 0
	end
	for _, folder in result.folders do
		folder.sessions = count(folder.path)
		folder.all_sessions = folder.sessions
	end
	-- The walk is breadth first: in reverse order, children come before parents.
	for i = #result.folders, 2, -1 do
		local f = result.folders[i]
		local parent = result.by_path[string.match(f.path, "^(.*)/[^/]+$") or ""]
		if parent then parent.all_sessions += f.all_sessions end
	end
end

function Walk.below(result: Result, path: string): number
	local f = result.by_path[path]
	if f then return f.all_sessions end
	local n = 0
	local prefix = if path == "/" then path else path .. "/"
	for _, folder in result.folders do
		if string.sub(folder.path, 1, #prefix) == prefix then n += folder.sessions end
	end
	return n
end

return Walk
