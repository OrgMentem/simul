--!strict
-- The agent-areas areas file on disk (CONTRACT.md §1, §5, §6): where it is,
-- reading it (cached for a moment in the VM that asks: the file is the one
-- truth, and another program may change it at any time), and Radar's writes.
--
-- A write: read the file, check that a program may write it (a version 1
-- areas file with `"owner": "tools"`, or no file), seed it once (below), apply
-- the editor's change to the tree (lib/areas.luau keeps every key Radar
-- does not own), write the new text to a temp file in the same folder, then
-- tools/areas-write.sh takes the lock, checks under it that the file is
-- still the text read, and renames the temp file over it. A file another
-- program changed in between: read and change again (at most 5 times). A
-- held lock: the script tries for 2 s, then the reason goes to the person.
-- Writes are queued, one at a time per VM. Any window or block may write this
-- way; nothing goes through Radar's kv.
--
-- Seeding (§6): Radar's older store is the new-projects folder setting
-- (`project_root`) and AGENT_RADAR_ROOTS. Until `editors.agent-radar.seeded`
-- is set, each of their folders that is no area's projects folder shows as a pending
-- area (named after the folder, `"from": "seed"`), and the first write
-- (always a person's act in settings › Areas or the new-project step) adds
-- them under the same lock and sets `seeded` to 1. A area deleted after that
-- never comes back. A areas file no program may write is never seeded.
--
-- The real file: a sandbox (AGENT_RADAR_FIXTURE) uses the areas file only when
-- XDG_CONFIG_HOME names a folder under /tmp or /private/tmp or /var/folders;
-- otherwise the areas file is off there, so no fixture run can reach
-- ~/.config/agent-areas/areas.json.

local J = require("./ojson")
local Areas = require("./areas")

local Store = {}

Store.MAX_BYTES = 1024 * 1024
Store.CACHE_MS = 1500
Store.TRIES = 5
Store.SCRIPT = "tools/areas-write.sh"

export type Io = {
	getenv: (string) -> string?,
	fs: any, -- tern.fs: exists, read, write, mkdir, remove
	run: (argv: { string }, opts: any, cb: (result: any) -> ()) -> (),
	now: () -> number, -- milliseconds
	plugin_dir: string,
}

export type Paths = { areas_file: string, lock: string, dir: string }

-- The areas file's path from the environment (§1), or nil and why it is off.
function Store.paths(getenv: (string) -> string?): (Paths?, string?)
	local home = getenv("HOME") or ""
	local config = getenv("XDG_CONFIG_HOME")
	if getenv("AGENT_RADAR_FIXTURE") ~= nil then
		local safe = config ~= nil and (string.match(config, "^/tmp/.") ~= nil or string.match(config, "^/private/tmp/.") ~= nil or string.match(config, "^/private/var/folders/.") ~= nil or string.match(config, "^/var/folders/.") ~= nil)
		if not safe then
			return nil, "a sandbox uses the areas file only when XDG_CONFIG_HOME is a temp folder"
		end
	end
	if config == nil or config == "" then
		if home == "" then
			return nil, "no HOME"
		end
		config = home .. "/.config"
	end
	local dir = (config :: string) .. "/agent-areas"
	local areas_file = dir .. "/areas.json"
	return { areas_file = areas_file, lock = areas_file .. ".lock", dir = dir }, nil
end

-- The file's text: nil when there is none; raises when it is there but
-- cannot be read (a link, a folder, too big).
function Store.read_text(fs: any, path: string): string?
	if not fs.exists(path) then
		return nil
	end
	return fs.read(path, Store.MAX_BYTES)
end

-- Seeding ---------------------------------------------------------------------------------

-- The older store's folders, as seed entries (§6): the new-projects folder
-- setting, then each AGENT_RADAR_ROOTS entry; the home folder itself and
-- repeats are left out (a area at ~ would hold every folder).
function Store.seed_entries(project_root: string?, roots: string?, home: string): { any }
	local out: { any } = {}
	local seen: { [string]: boolean } = {}
	local function add(path: string?)
		if path == nil or path == "" then
			return
		end
		local trimmed = string.gsub(path, "/+$", "")
		local n = Areas.norm(trimmed, home)
		if n == nil or n == home or n == "/" or seen[n] then
			return
		end
		seen[n] = true
		local entry = J.obj()
		J.set(entry, "name", Areas.name_for(trimmed, home))
		J.set(entry, "paths", J.arr({ trimmed }))
		table.insert(out, entry)
	end
	add(project_root)
	for part in string.gmatch(roots or "", "[^:]+") do
		add(part)
	end
	return out
end

-- `tree` with the pending seed applied and `seeded` set; the names it added.
-- A tree that is seeded already comes back as it is.
function Store.seed(tree: any, entries: { any }, home: string): (any, { string })
	if tree ~= nil and Areas.editor_value(tree, "seeded") ~= nil then
		return tree, {}
	end
	local before: { [string]: boolean } = {}
	if tree ~= nil then
		for _, node in J.get(tree, "areas").items do
			-- A area with no name (a reader skips it; the file keeps it) is no key.
			local name = J.get(node, "name")
			if type(name) == "string" then
				before[name] = true
			end
		end
	end
	local merged = Areas.merge(tree, entries, "seed", home)
	if merged == nil then
		return tree, {}
	end
	local added: { string } = {}
	for _, node in J.get(merged, "areas").items do
		local name = J.get(node, "name")
		if type(name) == "string" and not before[name] and J.get(node, "from") == "seed" then
			table.insert(added, name)
		end
	end
	Areas.set_editor(merged, "seeded", 1)
	return merged, added
end

-- Reading ---------------------------------------------------------------------------------

export type View = {
	path: string?, -- the areas file file, nil when off
	off: string?, -- why the areas file is off (a sandbox without a temp XDG_CONFIG_HOME)
	exists: boolean,
	text: string?, -- the file text before any pending seed; nil when absent or unreadable
	reg: Areas.AreasFile, -- what the editor shows: the file, plus the pending seed when it may be written
	writable: boolean,
	readonly: string?, -- why not, for the person
	pending: { [string]: boolean }, -- areas the first write adds (the seed)
	seeded: boolean,
	mode: string, -- editors.agent-radar.mode: "list" | "pattern"
	pattern: string,
	describe: string,
	last: string?,
}

local cache: any = nil -- { at, key, view }

-- Forget the cached read: the next view reads the file again.
function Store.forget()
	cache = nil
end

-- What the areas file holds now, for the editor, the pills and the repos
-- layer. Read again after Store.CACHE_MS, so a change another program made
-- shows within a moment.
function Store.view(io: Io, entries: { any }, home: string): View
	local now = io.now()
	local key = J.encode(J.arr(entries))
	if cache ~= nil and cache.key == key and now - cache.at < Store.CACHE_MS then
		return cache.view
	end
	local paths, off = Store.paths(io.getenv)
	local view: View = {
		path = if paths ~= nil then paths.areas_file else nil, off = off, exists = false, reg = Areas.read(nil),
		writable = false, readonly = off, pending = {}, seeded = false, mode = "list", pattern = "", describe = "", last = nil,
	}
	if paths ~= nil then
		local ok, text = pcall(Store.read_text, io.fs, paths.areas_file)
		if not ok then
			view.exists = true
			view.readonly = "Radar cannot read the file (" .. tostring(text) .. ")"
			view.reg = Areas.read(nil)
			view.reg.why = view.readonly
		else
			view.exists = text ~= nil
			view.text = text
			view.reg = Areas.read(text)
			local writable, why = Areas.writable(text)
			view.writable, view.readonly = writable, why
			local tree = view.reg.tree
			if tree ~= nil then
				view.seeded = Areas.editor_value(tree, "seeded") ~= nil
				local mode = Areas.editor_value(tree, "mode")
				view.mode = if mode == "pattern" then "pattern" else "list"
				view.pattern = Areas.editor_value(tree, "pattern") or ""
				view.describe = Areas.editor_value(tree, "describe") or ""
				local last = Areas.editor_value(tree, "last")
				view.last = if type(last) == "string" then last else nil
			end
			if writable and not view.seeded and #entries > 0 then
				local merged, added = Store.seed(tree, entries, home)
				if #added > 0 then
					view.reg = Areas.read(J.encode(merged))
					for _, name in added do
						view.pending[name] = true
					end
				end
			end
		end
	end
	cache = { at = now, key = key, view = view }
	return view
end

-- Writing ---------------------------------------------------------------------------------

local queue: { any } = {}
local busy = false
local seq = 0

-- One write. `change(tree)` changes the tree in place and returns nil, or
-- why it refuses (then nothing is written). `done(ok, why)`.
local attempt_safe: (io: Io, job: any, tries: number) -> ()

local function attempt(io: Io, job: any, tries: number)
	local function finish(ok: boolean, why: string?)
		job.finished = true
		Store.forget()
		busy = false
		pcall(job.done, ok, why)
		local next_job = table.remove(queue, 1)
		if next_job ~= nil then
			busy = true
			attempt_safe(io, next_job, 1)
		end
	end
	local paths, off = Store.paths(io.getenv)
	if paths == nil then
		finish(false, off)
		return
	end
	local ok_read, text = pcall(Store.read_text, io.fs, paths.areas_file)
	if not ok_read then
		finish(false, "Radar cannot read the file: " .. tostring(text))
		return
	end
	local writable, why = Areas.writable(text)
	if not writable then
		finish(false, why)
		return
	end
	local tree = if text ~= nil then J.decode(text :: string) else nil
	tree = Store.seed(tree, job.entries, job.home)
	if tree == nil then
		tree = Areas.fresh()
	end
	local ok_change, refused = pcall(job.change, tree)
	if not ok_change or refused ~= nil then
		finish(false, if ok_change then refused else "the change failed: " .. tostring(refused))
		return
	end
	local new = J.encode(tree)
	if new == text then
		finish(true, nil)
		return
	end
	seq += 1
	local tmp = paths.dir .. "/.areas.json.radar-" .. string.format("%d-%d", math.floor(io.now()), seq) .. ".tmp"
	local wrote, err = pcall(function()
		io.fs.mkdir(paths.dir)
		io.fs.write(tmp, new)
	end)
	if not wrote then
		pcall(io.fs.remove, tmp)
		finish(false, "Radar cannot write in " .. paths.dir .. ": " .. tostring(err))
		return
	end
	local argv = { "/bin/sh", io.plugin_dir .. "/" .. Store.SCRIPT, paths.areas_file, paths.lock, tmp, if text == nil then "absent" else "present" }
	local started, start_err = pcall(io.run, argv, { stdin = text or "", timeout_ms = 10000 }, function(result: any)
		local status = result.status
		if status == 0 then
			finish(true, nil)
		elseif status == 4 and tries < Store.TRIES then
			attempt_safe(io, job, tries + 1)
		elseif status == 4 then
			finish(false, "another program keeps changing the areas file; try again")
		elseif status == 3 then
			local pid = string.match(result.stdout or "", "%S+") or "?"
			finish(false, "the areas file is locked by " .. (if pid == "?" then "another program" else "process " .. pid) .. " (" .. paths.lock .. "); try again when it is done")
		else
			pcall(io.fs.remove, tmp)
			local words = string.match(result.stdout or "", "^%s*(.-)%s*$") or ""
			finish(false, "the write failed" .. (if words ~= "" then ": " .. words else " (exit " .. tostring(status) .. ")"))
		end
	end)
	if not started then
		pcall(io.fs.remove, tmp)
		finish(false, "the write did not start: " .. tostring(start_err))
	end
end

-- One attempt, and any error in it is a refusal: the queue never stays busy.
function attempt_safe(io: Io, job: any, tries: number)
	local ok, err = pcall(attempt, io, job, tries)
	if not ok and not job.finished then
		job.finished = true
		Store.forget()
		busy = false
		pcall(job.done, false, "the write failed: " .. tostring(err))
		local next_job = table.remove(queue, 1)
		if next_job ~= nil then
			busy = true
			attempt_safe(io, next_job, 1)
		end
	end
end

-- Queues a change; `done(ok, why)` runs when it is written or refused.
-- `entries`: the pending seed (Store.seed_entries).
function Store.change(io: Io, entries: { any }, home: string, change: (tree: any) -> string?, done: (ok: boolean, why: string?) -> ())
	local job = { entries = entries, home = home, change = change, done = done }
	if busy then
		table.insert(queue, job)
		return
	end
	busy = true
	attempt_safe(io, job, 1)
end

-- Whether a write is in flight.
function Store.busy(): boolean
	return busy
end

-- For the tests: a fresh queue.
function Store.reset()
	queue = {}
	busy = false
	cache = nil
end

-- The production io: the plugin's own process and file calls.
function Store.io(): Io
	local t: any = tern
	return {
		getenv = function(name: string): string?
			return t.getenv(name)
		end,
		fs = t.fs,
		run = function(argv: { string }, opts: any, cb: (any) -> ())
			t.process.run(argv, opts, cb)
		end,
		now = function(): number
			return t.now()
		end,
		plugin_dir = t.plugin.dir,
	}
end

return Store
