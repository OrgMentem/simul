--!strict
-- The spheres file is the source of truth. A view caches one read briefly.
-- Editor writes compare the original text under the lock, then retry on change.
-- A sandbox needs a temporary config folder before it can reach the file.

local J = require("./ojson")
local Spheres = require("./spheres")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Store = {}

Store.MAX_BYTES = 1024 * 1024
Store.CACHE_MS = 1500
Store.RETRY_MS = 2000 -- a transient resolver failure reads again after this
Store.TRIES = 5
Store.SCRIPT = "tools/spheres-write.sh"

export type Io = {
	getenv: (string) -> string?,
	fs: any, -- tern.fs: exists, read, write, mkdir, remove
	facts_fs: any?, -- for Spheres.project_facts and a caller that compares `misses` (lib/mount_fs.luau)
	run: (argv: { string }, opts: any, cb: (result: any) -> ()) -> (),
	now: () -> number, -- milliseconds
	plugin_dir: string,
}

export type Paths = { spheres_file: string, lock: string, dir: string }

-- Whether a sandbox folder is a temp folder (the rule lib/focus.luau F.path uses).
local function temp_folder(path: string?): boolean
	return path ~= nil and (string.match(path, "^/tmp/.") ~= nil or string.match(path, "^/private/tmp/.") ~= nil
		or string.match(path, "^/private/var/folders/.") ~= nil or string.match(path, "^/var/folders/.") ~= nil)
end

-- The spheres file's path from the environment (§1), or nil and why it is off.
function Store.paths(getenv: (string) -> string?, fs: any?): (Paths?, string?)
	local home = getenv("HOME") or ""
	local config = getenv("XDG_CONFIG_HOME")
	local fixture = getenv("SIMUL_FIXTURE") ~= nil
	if fixture then
		if not temp_folder(config) then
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
	local state = getenv("XDG_STATE_HOME")
	if state == nil or state == "" then state = if home ~= "" then home .. "/.local/state" else nil end
	-- A sandbox never reads the real state tree: it probes the journal only in a temp state folder.
	if fixture and not temp_folder(state) then state = nil end
	if fs ~= nil and state ~= nil then
		local journal = state .. "/simul/kit-journal"
		local ok, origin = pcall(function() return J.decode(fs.read(journal .. "/.policy-origin", 16384)) end)
		if ok and origin == (Spheres.norm(file, home) or file) then
			dir, file = journal, journal .. "/.policy-file"
		end
	end
	return { spheres_file = file, lock = file .. ".lock", dir = dir }, nil
end

-- Sandbox views use a private home for path display and matching.
function Store.home(getenv: (string) -> string?): string
	local fake = getenv("SIMUL_SPHERES_HOME")
	if fake ~= nil and getenv("SIMUL_FIXTURE") ~= nil
		and (string.match(fake, "^/tmp/.") ~= nil or string.match(fake, "^/private/tmp/.") ~= nil) then
		return fake
	end
	return getenv("HOME") or ""
end

-- A projects folder is not the home folder, the filesystem root or a relative path.
function Store.valid_folder(text: string, home: string): (string?, string?)
	local typed = string.match(text, "^%s*(.-)%s*$") :: string
	if typed == "" then return nil, "empty" end
	if string.find(typed, "%c") ~= nil then return nil, "one line, no control characters" end
	if not (typed == "~" or string.sub(typed, 1, 2) == "~/" or string.sub(typed, 1, 1) == "/") then
		return nil, "a folder is ~/… or a full path from /"
	end
	local p = string.gsub(typed, "/+$", "")
	if string.find(p .. "/", "/%.%.?/") ~= nil then return nil, "no . or .. in a folder" end
	local n = Spheres.norm(p, home)
	if p == "" or n == "/" then return nil, "not the top folder /" end
	if p == "~" or n == home then
		return nil, "not the home folder itself: every folder in it would join this sphere"
	end
	return Spheres.short(n :: string, home), nil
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
	effective_text: string?,
	link_issue: string?,
	link_pending: boolean?,
	link_retryable: boolean?,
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
local graph: any = nil
-- What each spheres path names after its links, checked at `at`. `real` is
-- nil when the resolver failed; `link` says the leaf itself is a link.
type Link = { real: string?, link: boolean, at: number }
local resolved: { [string]: Link } = {}
local resolving: { [string]: { (real: string?) -> () } } = {}
-- Views to redraw when a path's resolution finishes, each once.
local waiting: { [string]: { [() -> ()]: boolean } } = {}
local function wait_link(path: string, changed: (() -> ())?)
	if changed == nil then return end
	local set = waiting[path]
	if set == nil then set = {}; waiting[path] = set end
	set[changed] = true
end

local function command(io: Io, ...: string): { string }
	return { "/bin/sh", io.plugin_dir .. "/" .. Store.SCRIPT, ... }
end

local function link_script(io: Io): string
	local path = io.plugin_dir .. "/src/based-on-write.ts"
	return if io.fs.exists(path) then path else io.plugin_dir .. "/spheres/src/based-on-write.ts"
end

function Store.preview_links(io: Io, before: string, after: string, done: (any, string?) -> (), rename: { string }?)
	local args = require("./folder_move").bun_args(link_script(io), { "--preview" })
	local ok = pcall(io.run, args, { timeout_ms = 3000, stdin = tern.json.encode({ before = before, after = after, rename = rename }) }, function(res: any)
		local read, result = pcall(tern.json.decode, res.stdout or "")
		if res.status == 0 and read and type(result) == "table" then done(result, nil)
		else done(nil, string.match(res.stdout or "", "[^\n]+") or "Cannot resolve the sphere links") end
	end)
	if not ok then done(nil, "Cannot start the sphere link resolver") end
end

-- A resolver failure in words, for every page that shows it. The pointer stays
-- so the person can go to it; the resolver's state name never reaches the page.
function Store.link_text(issue: string): string
	return (string.gsub(issue, "([%a][%w_]*) at ", function(code)
		if code == "based_on_cycle" then return "Sphere links form a cycle at " end
		if code == "invalid_based_on" then return "A sphere link is not valid at " end
		return code .. " at "
	end))
end

-- Keep the raw compare-and-swap bytes separate from the CLI's effective rows.
-- `force` reads again over a cached transient failure; a read already in flight
-- is joined, never duplicated.
local function read_graph(io: Io, text: string, done: (string?, string?) -> (), force: boolean?)
	if graph and graph.text == text and (graph.waiters ~= nil or not force) then
		if graph.waiters then table.insert(graph.waiters, done)
		else done(graph.effective, graph.error) end
		return
	end
	local read: any = { text = text, waiters = { done }, display = if graph and graph.text == text then graph.effective or graph.display else nil }
	graph, cache = read, nil
	local args = require("./folder_move").bun_args(link_script(io), { "--resolve" })
	local function finish(effective: string?, why: string?, temporary: boolean?, bad: { Spheres.Problem }?)
		read.effective, read.error, read.transient, read.at, read.bad = effective, why, temporary == true, io.now(), bad
		local waiters = read.waiters
		read.waiters = nil
		cache = nil
		for _, cb in waiters do pcall(cb, effective, why) end
	end
	local started = pcall(io.run, args, { timeout_ms = 3000, stdin = text }, function(res: any)
		local out = res.stdout or ""
		if res.timed_out then finish(nil, "The sphere link check timed out", true); return end
		local result = if string.sub(out, 1, 1) == "{" then J.decode(out) else nil
		if not J.is_obj(result) or not J.is_arr(J.get(result, "spheres")) then
			finish(nil, "Cannot read the sphere link result", true)
		else
			local why = string.match(res.stderr or "", "[^\n]+") or "Cannot resolve the sphere links"
			-- With status 0, stderr names a linked child's own values that the
			-- resolved rows replace: the links resolve, but edits stop.
			local bad: { Spheres.Problem } = {}
			if res.status == 0 then
				for code, at in string.gmatch(res.stderr or "", "([%a_]+) at (/spheres/%d+/[%a_]+)") do
					table.insert(bad, { code = code, at = at })
				end
			end
			finish(out, if res.status == 0 then nil else why, false, bad)
		end
	end)
	if not started then finish(nil, "Cannot start the sphere link resolver", true) end
end

local function resolve_link(io: Io, path: string, done: (string?, boolean?) -> ())
	local started = pcall(io.run, command(io, "--resolve", path), { timeout_ms = 3000 }, function(result: any)
		local real, kind = string.match(result.stdout or "", "^([^\n]+)\n(%a+)\n$")
		if result.status == 0 and real then done(real, kind == "link") else done(nil) end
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
	local function finish(real: string?, link: boolean?)
		resolving[path] = nil
		local old = resolved[path]
		resolved[path] = { real = real, link = link == true, at = io.now() }
		local moved = old == nil or old.real ~= real or old.link ~= (link == true)
		if moved then cache = nil end
		for _, callback in callbacks do callback(real) end
		local views = waiting[path]
		waiting[path] = nil
		if moved and views then
			for view in views do view() end
		end
	end
	resolve_link(io, path, finish)
end

-- Tern's bounded read refuses a link, and `exists` follows one, so a linked
-- or dangling file looks unreadable or absent. When the plain read gives no
-- text, follow the path, then read the target with the same bound. A known
-- target is checked again after Store.PATH_MS, so a moved link shows. The
-- third result is true while the first resolution runs; `changed` runs once
-- when it finishes or when the target moves.
local function read_current(io: Io, path: string, changed: (() -> ())?, again: boolean?): (boolean, any, boolean?)
	local ok, text = pcall(Store.read_text, io.fs, path)
	if ok and text ~= nil then return ok, text end
	local known = resolved[path]
	local fresh = known == nil or known.real == nil or io.now() - known.at >= Store.PATH_MS
	if fresh then
		wait_link(path, changed)
		refresh_link(io, path)
		known = resolved[path]
	end
	if known == nil then return true, nil, true end
	local real = known.real
	if real == nil then return false, "cannot follow the link at " .. path end
	local found = io.fs.exists(real)
	local read, value = false, nil
	if found then read, value = pcall(Store.read_text, io.fs, real) end
	if not fresh and not again and not (read and value ~= nil) and (known.link or found or not ok) then
		-- A cached link target that fails may have moved: look again now. A
		-- plain absent file waits for PATH_MS, so a first run starts no process.
		wait_link(path, changed)
		refresh_link(io, path)
		return read_current(io, path, changed, true)
	end
	if not found then
		if known.link then return false, "the link at " .. path .. " points to " .. real .. ", which does not exist" end
		return true, nil
	end
	return read, value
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
	-- Paths in the ovnfs mount go last: the helper stops at a mount that stands
	-- still, and only the records before it arrive.
	local late: { string }, kept = {}, 0
	for _, path in batch do
		if Spheres.in_mount(path) then
			table.insert(late, path)
		else
			kept += 1
			batch[kept] = path
		end
	end
	table.move(late, 1, #late, kept + 1, batch)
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

function Store.forget_text()
	cache = nil
end

-- A linked row also depends on filesystem identities, not just policy bytes.
-- An explicit Refresh discards a completed result even when the text is unchanged.
function Store.forget()
	cache = nil
	if graph and not graph.waiters and (graph.transient or not graph.error) then graph.expired = true end
end

-- What the spheres file holds now, for the editor, the pills and the repos
-- layer. Read again after Store.CACHE_MS, so a change another program made
-- shows within a moment.
function Store.view(io: Io, entries: { any }, home: string, changed: (() -> ())?): View
	local now = io.now()
	local key = J.encode(J.arr(entries))
	if cache ~= nil and cache.key == key and now - cache.at < Store.CACHE_MS then
		if cache.reading then wait_link(cache.reading, changed) end
		return cache.view
	end
	local reading: string? = nil
	local paths, off = Store.paths(io.getenv, io.fs)
	local view: View = {
		path = if paths ~= nil then paths.spheres_file else nil, off = off, exists = false, reg = Spheres.read(nil, home),
		writable = false, readonly = off, pending = {}, seeded = false, mode = "list", pattern = "", last = nil,
	}
	if paths ~= nil then
		local file = paths.spheres_file
		local ok, text, pending = read_current(io, file, changed)
		if pending then
			-- The same waiting state as a based-on read, so every page shows loading.
			reading = file
			view.exists, view.link_pending = true, true
			view.link_issue = "Reading the spheres file link…"
			view.readonly = view.link_issue
			view.reg = Spheres.read(nil, home, view.readonly)
		elseif not ok then
			view.exists = true
			view.readonly = "Simul cannot read the file (" .. tostring(text) .. ")"
			-- No policy at all: pages that act on placements stop, as while loading.
			view.link_issue = view.readonly
			view.reg = Spheres.read(nil, home, view.readonly)
		else
			view.exists = text ~= nil
			view.text = text
			view.reg = Spheres.read(text, home)
			if text and Spheres.based_on(view.reg.tree) then
				local stale = graph and not graph.waiters and (graph.expired or (graph.transient and now - graph.at >= Store.RETRY_MS)
					or (graph.effective and not graph.error and now - graph.at >= Store.PATH_MS))
				if not graph or graph.text ~= text or stale then
					read_graph(io, text, function() if changed then changed() end end, stale == true)
				end
				view.link_pending = graph.waiters ~= nil
				view.link_retryable = graph.transient
				view.effective_text = graph.effective or (if view.link_pending or graph.transient then graph.display else nil)
				view.link_issue = graph.error or (if not graph.effective then "Reading sphere links…" else nil)
				view.readonly = view.link_issue and Store.link_text(view.link_issue)
				if view.effective_text then
					view.reg = Spheres.read(view.effective_text, home)
					for _, problem in graph.bad or {} do table.insert(view.reg.problems, problem) end
				else
					view.reg = Spheres.read(nil, home, view.readonly)
				end
			end
			if view.readonly == nil then view.writable, view.readonly = Spheres.writable(text, view.reg) end
			local tree = view.reg.tree
			if tree ~= nil then
				view.seeded = Spheres.editor_value(tree, "seeded") ~= nil
				local mode = Spheres.editor_value(tree, "mode")
				view.mode = if mode == "pattern" then "pattern" else "list"
				view.pattern = Spheres.editor_value(tree, "pattern") or ""
				local last = Spheres.editor_value(tree, "last")
				view.last = if type(last) == "string" then last else nil
			end
			if view.writable and not view.seeded and #entries > 0 then
				local merged, added = Store.seed(tree, entries, home)
				if #added > 0 then
					view.reg = Spheres.read(J.encode(merged), home)
					for _, problem in (if view.effective_text and graph then graph.bad else nil) or {} do table.insert(view.reg.problems, problem) end
					for _, name in added do
						view.pending[name] = true
					end
				end
			end
		end
	end
	cache = { at = now, key = key, view = view, reading = reading }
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
	local paths, off = Store.paths(io.getenv, io.fs)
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
	local reg = Spheres.read(text, job.home)
	if text and Spheres.based_on(reg.tree) then
		local retry = graph and graph.text == text and graph.transient and not job.retried_graph
		local fresh = job.checked_graph ~= text
		if retry then job.retried_graph = true end
		if fresh or not graph or graph.text ~= text or graph.waiters or retry then
			read_graph(io, text, function(resolved_text, err)
				if (resolved_text and not err) or (graph and graph.text == text and graph.transient and not job.retried_graph) then
					if resolved_text and not err then job.checked_graph = text end
					attempt_safe(io, job, tries)
				else finish(false, err) end
			end, fresh or retry == true)
			return
		end
		if graph.error or not graph.effective then finish(false, graph.error); return end
		reg = Spheres.read(graph.effective, job.home)
	end
	local writable, why = Spheres.writable(text, reg)
	if not writable then
		finish(false, why)
		return
	end
	if text then
		-- A rewrite keeps only the last of a repeated key: the person's other value would go.
		local _, _, duplicate = J.decode(text, true)
		if duplicate then
			local key = string.gsub(string.gsub(string.match(duplicate, "[^/]*$") :: string, "~1", "/"), "~0", "~")
			finish(false, "the key " .. J.quote(key) .. " is there twice in the spheres file; remove one, then try again")
			return
		end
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
	if Spheres.has_link_graph(reg.tree) or Spheres.has_link_graph(tree) then
		table.insert(argv, link_script(io))
		if job.rename then table.move(job.rename, 1, #job.rename, #argv + 1, argv) end
	end
	local started, start_err = pcall(io.run, argv, { stdin = text or "", timeout_ms = 10000 }, function(result: any)
		local status = result.status
		if status == 0 then
			finish(true, nil)
		elseif status == 4 and tries < Store.TRIES then
			attempt_safe(io, job, tries + 1)
		elseif status == 4 then
			finish(false, "another program keeps changing the spheres file; try again")
		elseif status == 3 then
			-- Only digits are a process. Other text says what the person must do.
			local words = string.match(result.stdout or "", "^%s*(.-)%s*$") or ""
			if words ~= "" and words ~= "?" and not string.match(words, "^%d+$") then
				finish(false, words)
			else
				local holder = if string.match(words, "^%d+$") then "process " .. words else "another program"
				finish(false, "the spheres file is locked by " .. holder .. " (" .. paths.lock .. "); try again when it is done")
			end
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
function Store.change(io: Io, entries: { any }, home: string, change: (tree: any) -> string?, done: (ok: boolean, why: string?) -> (), rename: { string }?)
	local job = { entries = entries, home = home, change = change, done = done, rename = rename }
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
	graph = nil
	table.clear(resolved)
	table.clear(resolving)
	table.clear(waiting)
end

-- The production io: the plugin's own process and file calls.
function Store.io(): Io
	local t: any = tern
	return {
		getenv = function(name: string): string?
			return t.getenv(name)
		end,
		fs = t.fs,
		facts_fs = require("./mount_fs").of(t),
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
