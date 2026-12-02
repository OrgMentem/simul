--!strict
-- Signals for project roots, collected without disk reads in the view.
local Spheres = require("./spheres")
local Edits = require("./sphere_edits")

export type Signals = { root: string, remotes: { string }, orgs: { string }, markers: { string }, kata: string? }

export type Project = {
	id: string, -- card identity, not the key written to the spheres file
	root: string, -- active checkout; linked checkouts may have distinct markers
	primary: string?,
	key: string,
	which: Spheres.Which?, -- nil while the facts needed for membership are unknown
}
type Changed = () -> ()
type Pending = { path: string, changed: { [Changed]: boolean }, settled: { [Changed]: boolean }? }
type Cached = { value: Signals, until_at: number, complete: boolean }

local TTL_MS = 15000 -- same as the spheres path cache
local BATCH = 8 -- keep even a batch of full-size configs within the process output cap
local TIMEOUT_MS = 3000

local function collect(root: string, obsidian: string, remotes: { string }, manifest_name: string): Signals
	local orgs, seen_org = {}, {}
	for _, raw in remotes do
		local remote = Spheres.normal_remote(raw)
		if remote == nil then continue end
		-- Only offer prefixes that the spheres file can use as remote patterns.
		local prefix = string.match(remote, "^([^/@:%s\\*]+/[^/*]+)/[^/]")
		if prefix ~= nil and not seen_org[prefix] and Edits.valid_remote_pattern(prefix .. "/*") then
			seen_org[prefix] = true
			table.insert(orgs, prefix .. "/*")
		end
	end
	table.sort(remotes)
	table.sort(orgs)
	local markers = if obsidian == "1" then { ".obsidian" } else {}
	local kata = if manifest_name ~= "" then manifest_name else nil
	if kata ~= nil then table.insert(markers, "kata:" .. kata) end
	return { root = root, remotes = remotes, orgs = orgs, markers = markers, kata = kata }
end

local function same(a: Signals, b: Signals): boolean
	if #a.remotes ~= #b.remotes or #a.markers ~= #b.markers then return false end
	for i, remote in a.remotes do if remote ~= b.remotes[i] then return false end end
	for i, marker in a.markers do if marker ~= b.markers[i] then return false end end
	return true
end

local function new(api: any)
	local cache: { [string]: Cached } = {}
	local pending: { [string]: Pending } = {}
	local queue: { string } = {}
	local at = 1
	local busy = false
	local schedule: () -> ()

	local function flush()
		local roots, paths = {}, {}
		for i = at, math.min(at + BATCH - 1, #queue) do
			local root = queue[i]
			table.insert(roots, root)
			table.insert(paths, pending[root].path)
			at += 1
		end
		if at > #queue then table.clear(queue); at = 1 end
		local function finish(result: any)
			local fields = string.gmatch(if result then result.stdout else "", "([^%z]*)%z")
			local expires = api.now() + TTL_MS
			local changed: { [Changed]: boolean } = {}
			local settled = {}
			for _, root in roots do
				local req = pending[root]
				pending[root] = nil
				if req.settled then for callback in req.settled do table.insert(settled, callback) end end
				local obsidian = fields()
				local remotes = {}
				local entry = fields()
				while entry ~= nil and entry ~= "" do
					-- Git -z separates each key from its value with the first LF.
					local split = string.find(entry, "\n", 1, true)
					table.insert(remotes, if split then string.sub(entry, split + 1) else entry)
					entry = fields()
				end
				local manifest_name = fields()
				local old = cache[root]
				if (obsidian ~= "0" and obsidian ~= "1") or entry == nil or manifest_name == nil then
					-- Keep the last values for display, but do not use them for decisions.
					if old == nil or not old.complete then continue end
					old.complete = false
				else
					local value = collect(root, obsidian, remotes, manifest_name)
					if old ~= nil and same(old.value, value) then
						old.until_at = expires
						if old.complete then continue end
						old.complete = true
					else
						cache[root] = { value = value, until_at = expires, complete = true }
					end
				end
				for callback in req.changed do changed[callback] = true end
			end
			busy = false
			schedule()
			for callback in changed do callback() end
			for _, callback in settled do callback() end
		end
		local argv = { "/bin/sh", api.plugin.dir .. "/tools/sphere-signals.sh" }
		local ok = pcall(api.process.run, argv, { stdin = table.concat(paths, "\0") .. "\0", timeout_ms = TIMEOUT_MS }, finish)
		if not ok then finish(nil) end
	end

	function schedule()
		if not busy and #queue > 0 then
			busy = true
			api.timer(0, flush)
		end
	end

	local function want(projects: { Project }, changed: Changed?, done: Changed?)
		if api == nil or #projects == 0 then if done then done() end; return end
		local left = 0
		local function settled()
			left -= 1
			if left == 0 and done then done() end
		end
		local now = api.now()
		local home: string? = nil
		for _, project in projects do
			local root = project.root
			local old = cache[root]
			if old ~= nil and now < old.until_at then continue end
			local req = pending[root]
			if req == nil then
				if home == nil then home = api.getenv("HOME") or "" end
				local path = Spheres.norm(root, home :: string)
				if path == nil then continue end
				req = { path = path, changed = {} }
				pending[root] = req
				table.insert(queue, root)
			end
			if changed then req.changed[changed] = true end
			if done then
				local waiting = req.settled or {}
				req.settled = waiting
				if not waiting[settled] then waiting[settled] = true; left += 1 end
			end
		end
		schedule()
		if left == 0 and done then done() end
	end

	local function of(root: string): Signals?
		local hit = cache[root]
		return if hit then hit.value else nil
	end
	local function available(root: string): boolean
		local hit = cache[root]
		return hit ~= nil and hit.complete
	end
	local function complete(root: string): boolean
		local hit = cache[root]
		return hit ~= nil and hit.complete and pending[root] == nil and api.now() < hit.until_at
	end
	return { of = of, want = want, complete = complete, available = available }
end

local cache = new(tern)
return { of = cache.of, want = cache.want, complete = cache.complete, available = cache.available, new = new }
