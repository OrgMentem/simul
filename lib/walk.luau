--!strict
-- Simul's own look at the home folder for settings › Areas: the folders a
-- pattern can match (pattern mode's check and preview) and the folder list
-- the agent button's hidden prompt carries, so the agent needs no tool to
-- look at the disk (areas prototype, round 5, NOTES.md "the walk"):
-- breadth first from the home folder, 3 levels, at most 2000 folders; hidden
-- folders, ~/Library and node_modules are left out, and a git repository (a
-- folder with `.git`) is listed but not walked into (a project's inside holds
-- no projects folder). Each folder also gets its omp session count and the day the
-- newest one started, from the names in omp's session folder (no file is
-- opened). tern.fs has no lstat, so a link to a folder is walked like a
-- folder; the 3 levels bound it.
--
-- Pure: the file calls come in as `Fs` (tern.fs's exists and list).

local Cache = require("../cache")

local Walk = {}

Walk.DEPTH = 3
Walk.MAX = 2000

export type Fs = { exists: (string) -> boolean, list: (string) -> { string } }
export type Folder = {
	path: string, depth: number, repo: boolean, kids: { string }, sessions: number, newest: string?,
	-- Walk.sessions fills these: the folder and every walked folder below it.
	all_sessions: number?, all_newest: string?, projects: number?,
}
export type Result = { home: string, folders: { Folder }, by_path: { [string]: Folder }, cut: boolean, at: number }

local function is_dir(fs: Fs, path: string): boolean
	local ok, yes = pcall(fs.exists, path .. "/.")
	return ok and yes == true
end

-- The folders under `home`, breadth first (the home folder itself first).
function Walk.run(fs: Fs, home: string, at: number?): Result
	local root: Folder = { path = home, depth = 0, repo = false, kids = {}, sessions = 0, newest = nil }
	local out: Result = { home = home, folders = { root }, by_path = { [home] = root }, cut = false, at = at or 0 }
	local queue: { Folder } = { root }
	local head = 1
	local count = 0
	while head <= #queue do
		local folder = queue[head]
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
							local child: Folder = { path = path, depth = folder.depth + 1, repo = ok_git and git == true, kids = {}, sessions = 0, newest = nil }
							table.insert(folder.kids, name)
							table.insert(out.folders, child)
							out.by_path[path] = child
							table.insert(queue, child)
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

-- Adds omp's session counts: for each folder of the walk (and each folder in
-- `extra`, for known projects the walk does not reach), the `.jsonl` files in
-- the session folder omp names after it, and the start day of the newest
-- (from the file name, `2026-11-12T…Z_<id>.jsonl`, in UTC). Returns the
-- counts of the extra folders.
function Walk.sessions(fs: Fs, result: Result, sessions_dir: string, extra: { string }?): { [string]: { n: number, newest: string? } }
	local ok, names = pcall(fs.list, sessions_dir)
	local have: { [string]: boolean } = {}
	if ok then
		for _, name in names :: { string } do
			have[name] = true
		end
	end
	local function count(path: string): (number, string?)
		for _, slug in Cache.slugs(path, result.home) do
			if have[slug] then
				local listed, files = pcall(fs.list, sessions_dir .. "/" .. slug)
				if listed then
					local n, newest = 0, nil
					for _, file in files :: { string } do
						if string.sub(file, 1, 1) ~= "." and string.sub(file, -6) == ".jsonl" then
							n += 1
							local day = string.match(file, "^(%d%d%d%d%-%d%d%-%d%d)T")
							if day ~= nil and (newest == nil or day > newest) then
								newest = day
							end
						end
					end
					return n, newest
				end
			end
		end
		return 0, nil
	end
	for _, folder in result.folders do
		folder.sessions, folder.newest = count(folder.path)
	end
	-- The totals below each folder, children first (the walk is breadth first).
	for _, f in result.folders do
		f.all_sessions, f.all_newest, f.projects = nil, nil, nil
	end
	for i = #result.folders, 1, -1 do
		local f = result.folders[i]
		f.all_sessions = (f.all_sessions or 0) + f.sessions
		f.projects = f.projects or 0
		if f.newest ~= nil and (f.all_newest == nil or f.newest > f.all_newest) then
			f.all_newest = f.newest
		end
		local up = result.by_path[string.match(f.path, "^(.*)/[^/]+$") or ""]
		if up ~= nil and up ~= f then
			up.all_sessions = (up.all_sessions or 0) + f.all_sessions
			up.projects = (up.projects or 0) + f.projects + (if f.repo then 1 else 0)
			if f.all_newest ~= nil and (up.all_newest == nil or f.all_newest > up.all_newest) then
				up.all_newest = f.all_newest
			end
		end
	end
	local more: { [string]: { n: number, newest: string? } } = {}
	for _, path in extra or {} do
		if result.by_path[path] == nil then
			local n, newest = count(path)
			more[path] = { n = n, newest = newest }
		end
	end
	return more
end

-- The sessions in `path` and every walked folder below it, the newest day,
-- and the git repositories below it (Walk.sessions's totals for a walked folder).
function Walk.below(result: Result, path: string): (number, string?, number)
	local f = result.by_path[path]
	if f ~= nil and f.all_sessions ~= nil then
		return f.all_sessions :: number, f.all_newest, f.projects or 0
	end
	local n, newest, projects = 0, nil, 0
	for _, folder in result.folders do
		if folder.path == path or string.sub(folder.path, 1, #path + 1) == path .. "/" then
			n += folder.sessions
			if folder.newest ~= nil and (newest == nil or folder.newest > newest) then
				newest = folder.newest
			end
			if folder.repo and folder.path ~= path then
				projects += 1
			end
		end
	end
	return n, newest, projects
end

return Walk
