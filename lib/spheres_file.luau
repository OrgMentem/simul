--!strict
-- The spheres file is the source of truth. A view caches one read briefly.
-- Editor writes compare the original text under the lock, then retry on change.
-- A migration holds the old lock and the new lock during the Luau conversion.
-- A sandbox needs a temporary config folder before it can reach either file.

local J = require("./ojson")
local Spheres = require("./spheres")

local Store = {}

Store.MAX_BYTES = 1024 * 1024
Store.CACHE_MS = 1500
Store.TRIES = 5
Store.SCRIPT = "tools/spheres-write.sh"

export type Io = {
	getenv: (string) -> string?,
	fs: any, -- tern.fs: exists, read, write, mkdir, remove
	run: (argv: { string }, opts: any, cb: (result: any) -> ()) -> (),
	spawn: ((argv: { string }, callbacks: any) -> any)?,
	hash: ((text: string) -> string)?,
	warn: ((message: string) -> ())?,
	report: ((entries: { Spheres.MigrationEntry }) -> ())?,
	now: () -> number, -- milliseconds
	plugin_dir: string,
}

export type Paths = { spheres_file: string, lock: string, dir: string, legacy: { string } }

-- The spheres file's path from the environment (§1), or nil and why it is off.
function Store.paths(getenv: (string) -> string?): (Paths?, string?)
	local home = getenv("HOME") or ""
	local config = getenv("XDG_CONFIG_HOME")
	if getenv("SIMUL_FIXTURE") ~= nil then
		local safe = config ~= nil and (string.match(config, "^/tmp/.") ~= nil or string.match(config, "^/private/tmp/.") ~= nil or string.match(config, "^/private/var/folders/.") ~= nil or string.match(config, "^/var/folders/.") ~= nil)
		if not safe then
			return nil, "a sandbox uses the spheres file only when XDG_CONFIG_HOME is a temp folder"
		end
	end
	if config == nil or config == "" then
		if home == "" then
			return nil, "no HOME"
		end
		config = home .. "/.config"
	end
	local dir = (config :: string) .. "/simul"
	local file = dir .. "/spheres.json"
	-- v1 migration sources, in provenance order.
	local legacy = { dir .. "/areas.json", (config :: string) .. "/agent-areas/areas.json" }
	return { spheres_file = file, lock = file .. ".lock", dir = dir, legacy = legacy }, nil
end

-- The file's text: nil when there is none; raises when it is there but
-- cannot be read (a folder, too big).
function Store.read_text(fs: any, path: string): string?
	if not fs.exists(path) then
		return nil
	end
	return fs.read(path, Store.MAX_BYTES)
end

-- Seeding ---------------------------------------------------------------------------------

-- The older store's folders, as seed entries (§6): the new-projects folder
-- setting, then each SIMUL_ROOTS entry; the home folder itself and
-- repeats are left out (a sphere at ~ would hold every folder).
function Store.seed_entries(project_root: string?, roots: string?, home: string): { any }
	local out: { any } = {}
	local seen: { [string]: boolean } = {}
	local function add(path: string?)
		if path == nil or path == "" then
			return
		end
		local trimmed = string.gsub(path, "/+$", "")
		local n = Spheres.norm(trimmed, home)
		if n == nil or n == home or n == "/" or seen[n] then
			return
		end
		seen[n] = true
		local entry = J.obj()
		J.set(entry, "name", Spheres.name_for(trimmed, home))
		J.set(entry, "projects_folder", trimmed)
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
	if tree ~= nil and Spheres.editor_value(tree, "seeded") ~= nil then
		return tree, {}
	end
	local before: { [string]: boolean } = {}
	if tree ~= nil then
		for _, node in J.get(tree, "spheres").items do
			-- A sphere with no name (a reader skips it; the file keeps it) is no key.
			local name = J.get(node, "name")
			if type(name) == "string" then
				before[name] = true
			end
		end
	end
	local merged = Spheres.merge(tree, entries, "seed", home)
	if merged == nil then
		return tree, {}
	end
	local added: { string } = {}
	for _, node in J.get(merged, "spheres").items do
		local name = J.get(node, "name")
		if type(name) == "string" and not before[name] and J.get(node, "from") == "seed" then
			table.insert(added, name)
		end
	end
	Spheres.set_editor(merged, "seeded", 1)
	return merged, added
end

-- Reading ---------------------------------------------------------------------------------

export type View = {
	path: string?, -- the spheres file, nil when off
	off: string?, -- why the spheres file is off (a sandbox without a temp XDG_CONFIG_HOME)
	exists: boolean,
	text: string?, -- the file text before any pending seed; nil when absent or unreadable
	reg: Spheres.SpheresFile, -- what the editor shows: the file, plus the pending seed when it may be written
	writable: boolean,
	readonly: string?, -- why not, for the person
	pending: { [string]: boolean }, -- spheres the first write adds (the seed)
	seeded: boolean,
	mode: string, -- editors.simul.mode: "list" | "pattern"
	pattern: string,
	last: string?,
}

local cache: any = nil
local migration_pending: { [string]: { (result: Migration) -> () } } = {}
local migration_failed: { [string]: Migration } = {}
local resolved: { [string]: string } = {}
local resolving: { [string]: { (real: string?) -> () } } = {}
local warned: { [string]: string } = {}
local divergence: { [string]: string } = {}
local checked_legacy: { [string]: { text: string, sha256: string, original: string } } = {}
local checked_file: { [string]: { text: string, from: any } } = {}

export type Legacy = { path: string, text: string }
export type Migration = {
	effect: string,
	file: any,
	report: { Spheres.MigrationEntry },
	state: string?,
	reason: string?,
	conflict_paths: { string }?,
	problems: { Spheres.Problem }?,
	warnings: { string }?,
	why: string?,
}

local function safe_read(fs: any, path: string): (boolean, any)
	return pcall(Store.read_text, fs, resolved[path] or path)
end

local function command(io: Io, ...: string): { string }
	return { "/bin/sh", io.plugin_dir .. "/" .. Store.SCRIPT, ... }
end

local function old_version_exists(io: Io, paths: Paths): boolean
	return io.fs.exists(paths.legacy[1]) or io.fs.exists(paths.legacy[2])
end

local function refusal(reason: string, why: string): Migration
	return { effect = "refused", file = nil, report = {}, state = "unavailable", reason = reason, why = why }
end

local function check_divergence(tree: any, old: Legacy?, hash: ((string) -> string)?): string?
	local from = J.get(J.get(J.get(tree, "editors"), Spheres.EDITOR), "migrated_from")
	local path, original = J.get(from, "path"), J.get(from, "sha256")
	if old == nil or hash == nil or old.path ~= path or type(original) ~= "string" then return nil end
	local actual = hash(old.text)
	return if actual ~= original then actual else nil
end

-- Decide from a snapshot. The caller takes both locks before obtaining it.
function Store.plan_migration(trigger: string, text: string?, first: Legacy?, second: Legacy?, home: string, at: number, hash: (string) -> string): Migration
	if trigger == "focus" then return { effect = "none", file = nil, report = {} } end
	if text ~= nil then
		local tree = J.decode(text)
		local changed = check_divergence(tree, first, hash) or check_divergence(tree, second, hash)
		return { effect = "existing", file = text, report = {}, warnings = if changed then { "legacy_changed" } else nil }
	end
	local source = first or second
	if source == nil then return { effect = "none", file = nil, report = {} } end
	if first ~= nil and second ~= nil and first.path ~= second.path and first.text ~= second.text then
		local result = refusal("v1_conflict", "the two old files differ: " .. first.path .. " and " .. second.path)
		result.conflict_paths = { first.path, second.path }
		return result
	end
	local tree, report, problem, why = Spheres.convert_v1(source.text, home)
	if tree == nil then
		local result = refusal("migration_refused", source.path .. ": " .. (why or "cannot convert the old file"))
		result.problems = if problem then { problem } else nil
		return result
	end
	if trigger ~= "reader" then
		local stamp = J.obj()
		J.set(stamp, "path", source.path)
		J.set(stamp, "sha256", hash(source.text))
		J.set(stamp, "at", J.num(at))
		J.set(Spheres.editor(tree), "migrated_from", stamp)
	end
	return { effect = if trigger == "reader" then "memory" else "written", file = tree, report = report }
end

local function resolve_link(io: Io, path: string, done: (string?) -> ())
	local started = pcall(io.run, command(io, "--resolve", path), { timeout_ms = 3000 }, function(result: any)
		done(if result.status == 0 then string.match(result.stdout or "", "^(.-)\n$") else nil)
	end)
	if not started then done(nil) end
end

-- A move checks the current policy, not a cached target from an earlier
-- view. Use the same bounded resolver, but take a fresh look at the link.
function Store.read_latest(io: Io, path: string, done: (string?, string?) -> ())
	local ok, text = pcall(Store.read_text, io.fs, path)
	if ok then done(text, nil); return end
	resolve_link(io, path, function(real)
		if real == nil or real == path then done(nil, tostring(text)); return end
		local read, latest = pcall(Store.read_text, io.fs, real)
		if read then done(latest, nil) else done(nil, tostring(latest)) end
	end)
end

local function refresh_link(io: Io, path: string, done: ((string?) -> ())?)
	local pending = resolving[path]
	if pending ~= nil then
		if done then table.insert(pending, done) end
		return
	end
	local callbacks: { (string?) -> () } = if done then { done } else {}
	resolving[path] = callbacks
	local function finish(real: string?)
		resolving[path] = nil
		if real ~= nil and resolved[path] ~= real then resolved[path], cache = real, nil end
		for _, callback in callbacks do callback(real) end
	end
	resolve_link(io, path, finish)
end

local function read_current(io: Io, path: string): (boolean, any)
	local ok, text = pcall(Store.read_text, io.fs, path)
	if ok then return ok, text end
	refresh_link(io, path)
	local real = resolved[path]
	if real and real ~= path then return safe_read(io.fs, path) end
	return ok, text
end

local function note_divergence(io: Io, paths: Paths, text: string)
	local warn, hash = io.warn, io.hash
	if warn == nil or hash == nil then return end
	local file = paths.spheres_file
	local checked = checked_file[file]
	if checked == nil or checked.text ~= text then
		local tree = J.decode(text)
		local from = if J.number(J.get(tree, "version")) == Spheres.VERSION
			then J.get(J.get(J.get(tree, "editors"), Spheres.EDITOR), "migrated_from") else nil
		checked = { text = text, from = from }
		checked_file[file] = checked
	end
	local path, original = J.get(checked.from, "path"), J.get(checked.from, "sha256")
	if type(path) ~= "string" or type(original) ~= "string" then return end
	for _, old in paths.legacy do
		if path ~= old and path ~= resolved[old] then
			if resolved[old] == nil and io.fs.exists(old) then refresh_link(io, old) end
			continue
		end
		local ok, bytes = safe_read(io.fs, old)
		if not ok then refresh_link(io, old); continue end
		if type(bytes) ~= "string" then continue end
		local previous = checked_legacy[path]
		if previous and previous.text == bytes and previous.original == original then return end
		local actual = if previous and previous.text == bytes then previous.sha256 else hash(bytes)
		if actual ~= original and actual ~= divergence[path] then
			warn("The old spheres source changed: " .. path .. ". Simul keeps using spheres.json.")
		end
		divergence[path] = if actual ~= original then actual else nil
		checked_legacy[path] = { text = bytes, original = original, sha256 = actual }
		return
	end
end

-- Resolve each path in a batch. A complete NUL record is valid even if the
-- helper times out before it finishes the rest of the batch.
local function real_paths(io: Io, paths: { string }, markers: boolean, done: ({ [string]: string | false }) -> ())
	local argv = command(io, if markers then "--markers" else "--folders")
	local opts = { timeout_ms = 3000, stdin = table.concat(paths, "\0") .. "\0" }
	local ok = pcall(io.run, argv, opts, function(result: any)
		local out: { [string]: string | false } = {}
		if type(result.stdout) == "string" then
			local i = 1
			for value in string.gmatch(result.stdout, "([^%z]*)%z") do
				local path = paths[i]
				if path == nil then break end
				out[path] = if value ~= "" then value else false
				i += 1
			end
		end
		done(out)
	end)
	if not ok then done({}) end
end

export type PathCache = {
	values: { [string]: string | false },
	until_at: { [string]: number },
	pending: { [string]: boolean },
}
Store.PATH_MS = 15000
local PATH_BATCH = 512

function Store.path_cache(): PathCache
	return { values = {}, until_at = {}, pending = {} }
end

-- Display callers may use the last target. Policy decisions need a fresh one.
function Store.lookup_path(cache: PathCache, path: string, now: number, batch: { string }, fresh_only: boolean?): string?
	local expired = now >= (cache.until_at[path] or 0)
	if expired and not cache.pending[path] then
		cache.pending[path] = true
		table.insert(batch, path)
	end
	if fresh_only and (expired or cache.pending[path]) then return nil end
	return cache.values[path] or nil
end

function Store.refresh_paths(io: Io, cache: PathCache, batch: { string }, markers: boolean, changed: (() -> ())?, notify_initial: boolean?, done: (() -> ())?)
	local start = 1
	local function next_batch()
		if start > #batch then if done then done() end; return end
		local last = math.min(start + PATH_BATCH - 1, #batch)
		local paths: { string } = if last == #batch and start == 1 then batch else table.move(batch, start, last, 1, {})
		start = last + 1
		real_paths(io, paths, markers, function(found)
			local at = io.now() + Store.PATH_MS
			local dirty = false
			for _, path in paths do
				local value = found[path]
				cache.pending[path] = nil
				-- An absent record did not finish. Keep its old value and retry.
				if value == nil then continue end
				local old = cache.values[path]
				cache.values[path], cache.until_at[path] = value, at
				local default = if markers then false else path
				if (notify_initial and old == nil) or (value or default) ~= (old or default) then dirty = true end
			end
			if dirty and changed then changed() end
			next_batch()
		end)
	end
	next_batch()
end

function Store.migrate(io: Io, done: ((Migration) -> ())?)
	local paths = Store.paths(io.getenv)
	if paths == nil then
		if done then done({ effect = "none", report = {} }) end
		return
	end
	local file = paths.spheres_file
	local pending = migration_pending[file]
	if pending then
		if done then table.insert(pending, done) end
		return
	end
	local ok, text = read_current(io, file)
	if ok and text ~= nil then
		migration_failed[file], warned[file] = nil, nil
		note_divergence(io, paths, text)
		if done then done({ effect = "existing", file = text, report = {} }) end
		return
	end
	if not ok then
		if done then
			refresh_link(io, file, function(real)
				if real ~= nil and real ~= file then
					local found, current = pcall(Store.read_text, io.fs, real)
					if found and current ~= nil then
						note_divergence(io, paths, current)
						done({ effect = "existing", file = current, report = {} })
						return
					end
				end
				done(refusal("unreadable", "Simul cannot read the spheres file: " .. tostring(text)))
			end)
		end
		return
	end
	if not old_version_exists(io, paths) then
		if migration_failed[file] then migration_failed[file], warned[file], cache = nil, nil, nil end
		if done then done({ effect = "none", report = {} }) end
		return
	end

	local callbacks: { (Migration) -> () } = if done then { done } else {}
	migration_pending[file] = callbacks
	local function finish(result: Migration)
		migration_pending[file], cache = nil, nil
		migration_failed[file] = if result.state == "unavailable" then result else nil
		if warned[file] ~= result.why then
			warned[file] = result.why
			if io.warn and result.why then io.warn(result.why) end
		end
		if io.report and result.effect == "written" then io.report(result.report) end
		for _, callback in callbacks do callback(result) end
	end
	local spawn, hash = io.spawn, io.hash
	if spawn == nil or hash == nil then
		finish(refusal("migration_refused", "Simul cannot start the spheres migration"))
		return
	end
	local home = io.getenv("HOME") or ""
	local argv = command(io, "--migrate", file, paths.legacy[1], paths.legacy[2])
	local function start(tries: number)
		local child: any
		local result: Migration?
		local error_line: string?
		local started, why = pcall(spawn, argv, {
			stdout = function(line: string)
				line = string.gsub(line, "\r?\n$", "")
				if line == "none" then result = { effect = "none", report = {} }; return end
				local existing = string.match(line, "^existing (.+)$")
				if existing then
					resolved[file] = existing
					result = { effect = "existing", report = {} }
					return
				end
				local work = string.match(line, "^ready (.+)$")
				if work == nil then error_line = line; return end
				local function source(which: string): Legacy?
					local path = io.fs.read(work .. "/" .. which, 64 * 1024)
					return if path ~= "" then { path = path, text = io.fs.read(path, Store.MAX_BYTES) } else nil
				end
				local read, planned = pcall(function()
					local first = source("first")
					local second = source("second")
					return Store.plan_migration("host", nil, first, second, home, os.time(), hash)
				end)
				if read then
					result = planned
					if planned.effect == "written" then
						local wrote, err = pcall(io.fs.write, work .. "/new", J.encode(planned.file))
						if not wrote then result = refusal("migration_refused", tostring(err)) end
					end
				else
					result = refusal("unreadable", "Simul cannot read the old spheres file: " .. tostring(planned))
				end
				local choice = if (result :: Migration).effect == "written" then "commit\n" else "abort\n"
				local written = pcall(function() child:write(choice) end)
				if not written then pcall(function() child:kill() end) end
			end,
			exit = function(exit: any)
				if exit.status == 0 and result ~= nil then
					if result.effect == "existing" then
						local found, current = read_current(io, file)
						if found and current ~= nil then
							result.file = current
							note_divergence(io, paths, current)
						end
					end
					finish(result)
				elseif exit.status == 4 and tries < Store.TRIES then
					start(tries + 1)
				elseif exit.status == 5 then
					local rejected = refusal("migration_refused", error_line or "The volume does not support exclusive creation of the spheres file")
					rejected.problems = { { code = "no_exclusive_create", at = "" } }
					finish(rejected)
				else
					finish(refusal("migration_refused", "Simul cannot migrate the spheres file: "
						.. (if exit.status == 3 then "a file lock is held by " .. (error_line or "another process")
							else error_line or "exit " .. tostring(exit.status))))
				end
			end,
		})
		if started then child = why else finish(refusal("migration_refused", "Simul cannot start the spheres migration: " .. tostring(why))) end
	end
	start(1)
end

-- Forget the cached read: the next view reads the file again.
function Store.forget()
	cache = nil
end

-- What the spheres file holds now, for the editor, the pills and the repos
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
		path = if paths ~= nil then paths.spheres_file else nil, off = off, exists = false, reg = Spheres.read(nil, home),
		writable = false, readonly = off, pending = {}, seeded = false, mode = "list", pattern = "", last = nil,
	}
	if paths ~= nil then
		local file = paths.spheres_file
		local ok, text = read_current(io, file)
		if not ok then
			view.exists = true
			view.readonly = "Simul cannot read the file (" .. tostring(text) .. ")"
			view.reg = Spheres.read(nil, home, view.readonly)
		elseif text == nil and (old_version_exists(io, paths) or migration_failed[file] ~= nil) then
			local migration = migration_failed[file]
			view.readonly = if migration then migration.why else "The Simul host must migrate the spheres file"
			view.reg = Spheres.read(nil, home, view.readonly)
			if migration then view.reg.problems = migration.problems or { { code = migration.reason or "migration_refused", at = "" } } end
		else
			view.exists = text ~= nil
			view.text = text
			view.reg = Spheres.read(text, home)
			local writable, why = Spheres.writable(text, view.reg)
			view.writable, view.readonly = writable, why
			local tree = view.reg.tree
			if tree ~= nil then
				view.seeded = Spheres.editor_value(tree, "seeded") ~= nil
				local mode = Spheres.editor_value(tree, "mode")
				view.mode = if mode == "pattern" then "pattern" else "list"
				view.pattern = Spheres.editor_value(tree, "pattern") or ""
				local last = Spheres.editor_value(tree, "last")
				view.last = if type(last) == "string" then last else nil
			end
			if writable and not view.seeded and #entries > 0 then
				local merged, added = Store.seed(tree, entries, home)
				if #added > 0 then
					view.reg = Spheres.read(J.encode(merged), home)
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
	local read_path: string? = job.read_path
	job.read_path = nil
	local ok_read, text = pcall(Store.read_text, io.fs, read_path or paths.spheres_file)
	if not ok_read then
		if not read_path then
			refresh_link(io, paths.spheres_file, function(real)
				if real ~= nil and real ~= paths.spheres_file then
					job.read_path = real
					attempt_safe(io, job, tries)
				else
					finish(false, "Simul cannot read the file: " .. tostring(text))
				end
			end)
		else
			finish(false, "Simul cannot read the file: " .. tostring(text))
		end
		return
	end
	if text == nil and old_version_exists(io, paths) then
		finish(false, "The Simul host must migrate the spheres file")
		return
	end
	local reg = Spheres.read(text, job.home)
	local writable, why = Spheres.writable(text, reg)
	if not writable then
		finish(false, why)
		return
	end
	local tree = Store.seed(reg.tree, job.entries, job.home)
	if tree == nil then
		tree = Spheres.fresh()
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
	local tmp = paths.dir .. "/.spheres.json.simul-" .. string.format("%d-%d-%06x", math.floor(io.now()), seq, math.random(0, 0xffffff)) .. ".tmp"
	local wrote, err = pcall(function()
		io.fs.mkdir(paths.dir)
		io.fs.write(tmp, new)
	end)
	if not wrote then
		pcall(io.fs.remove, tmp)
		finish(false, "Simul cannot write in " .. paths.dir .. ": " .. tostring(err))
		return
	end
	local argv = command(io, paths.spheres_file, paths.lock, tmp, if text == nil then "absent" else "present")
	local started, start_err = pcall(io.run, argv, { stdin = text or "", timeout_ms = 10000 }, function(result: any)
		local status = result.status
		if status == 0 then
			finish(true, nil)
		elseif status == 4 and tries < Store.TRIES then
			attempt_safe(io, job, tries + 1)
		elseif status == 4 then
			finish(false, "another program keeps changing the spheres file; try again")
		elseif status == 3 then
			local pid = string.match(result.stdout or "", "%S+") or "?"
			finish(false, "the spheres file is locked by " .. (if pid == "?" then "another program" else "process " .. pid) .. " (" .. paths.lock .. "); try again when it is done")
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
	table.clear(migration_failed)
	table.clear(migration_pending)
	table.clear(resolved)
	table.clear(resolving)
	table.clear(warned)
	table.clear(divergence)
	table.clear(checked_legacy)
	table.clear(checked_file)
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
		spawn = function(argv, callbacks)
			return t.process.spawn(argv, callbacks)
		end,
		hash = t.sha256,
		now = function(): number
			return t.now()
		end,
		plugin_dir = t.plugin.dir,
	}
end

-- The host is the only VM that logs migration results and divergence.
function Store.start()
	local t: any = tern
	local io = Store.io()
	io.warn = function(message: string) t.log.warn("simul spheres: " .. message) end
	io.report = function(entries)
		local changes, important = J.arr(), false
		for _, entry in entries do
			local code = entry.code
			if code ~= "version_changed" and code ~= "key_renamed" and code ~= "path_became_projects_folder"
				and code ~= "path_became_auto_add" and code ~= "list_converted" and code ~= "item_converted" then
				important = true
			end
			local node = J.obj()
			J.set(node, "code", entry.code)
			J.set(node, "from", entry.from)
			J.set(node, "to", entry.to or J.null)
			table.insert(changes.items, node)
		end
		local log = if important then t.log.warn else t.log.info
		log("simul spheres: migration report", J.encode(changes))
	end
	local function watch()
		t.timer(3000, watch)
		Store.migrate(io)
	end
	if Store.paths(io.getenv) ~= nil then watch() end
end

return Store
