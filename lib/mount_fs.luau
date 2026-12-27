--!strict
-- File questions about the ovnfs mount (~/checkouts) that never wait. ovnfs
-- serves its checkouts over NFS, and a file call there can wait for minutes
-- while the whole Tern window waits with it: Tern cannot stop a file call.
-- `MountFs.of(tern)` is `tern.fs`, but `exists` and `read` below the mount are
-- answered from memory. One child process at a time, with a limit, fills it.
--
-- A question without an answer yet gives false or an error, as for a missing
-- file, and adds one to `misses`. A caller that keeps or writes what it derives
-- compares `misses` before and after, and asks again later:
--   local before = fs.misses
--   ...
--   if fs.misses == before then keep(result) end
-- Do not give it to code that does not compare: a walk would find no folder.
-- An answer stays while the mount stands still. "Not there" is an answer; a
-- limit that ran out is none. A link from elsewhere into the mount is not seen.
local Spheres = require("./spheres")

local MountFs = {}

MountFs.FRESH_MS = 10000 -- an older answer is asked again when somebody needs it
MountFs.KEEP_MS = 600000 -- an answer that nobody needed for this long goes
MountFs.GONE_MS = 60000 -- "no such folder" goes sooner: a checkout can come back under its name
MountFs.SOURCES_MS = 1000 -- ovnfs's list of checkouts, a local file, is read again after this
MountFs.READ_MS = 3000
MountFs.LOST_MS = 30000 -- Tern can stop a hook: a child or timer that is this late does not come any more
MountFs.BATCH = 256
-- After a child that gave nothing: the next one waits this long, doubled up to PAUSE_MAX_MS.
MountFs.PAUSE_MS, MountFs.PAUSE_MAX_MS = 5000, 30000

-- `kind`: "-" not there, "d" a folder, "f" a file, "o" anything else; nil
-- before the first answer. `text`: a file's content, once somebody read it.
-- `limit`: the most bytes asked for; `size`: what the file had. `used`: the
-- last question, `at`: the last answer, `again`: when a child may ask next.
type Entry = { kind: string?, text: string?, size: number, limit: number, at: number, again: number, used: number, failed: number }

-- For each argument LIMIT:PATH, one line: the kind, the size and the length of
-- the content that follows it. "?" is an error that says nothing about the
-- path. Only a plain file of at most LIMIT bytes is opened.
MountFs.READER = [==[
use Errno qw(ENOENT ENOTDIR EACCES ELOOP ENAMETOOLONG);
my %no = map { $_ => 1 } ENOENT, ENOTDIR, EACCES, ELOOP, ENAMETOOLONG;
$| = 1;
binmode STDOUT;
for (@ARGV) {
	my ($limit, $path) = /^(\d+):(.*)$/s or next;
	if (!stat $path) {
		print $no{$! + 0} ? "- 0 0\n" : "? 0 0\n";
		next;
	}
	my ($kind, $size, $text) = (-d _ ? 'd' : -f _ ? 'f' : 'o', -s _ || 0, '');
	if ($kind eq 'f' && $limit && $size <= $limit) {
		my $ok = open(my $in, '<:raw', $path);
		if ($ok) {
			local $/ = \($limit + 1);
			$! = 0;
			$text = <$in> // '';
			$ok = !$!;
			$size = length $text;
		}
		if (!$ok) { print $no{$! + 0} ? "o 0 0\n" : "? 0 0\n"; next; }
	}
	print $kind, ' ', $size, ' ', length $text, "\n", $text;
}
]==]

type Answer = { kind: string, size: number, text: string }

-- The whole answers in the child's output, in the order of its arguments.
function MountFs.answers(out: string): { Answer }
	local list: { Answer } = {}
	local at = 1
	while true do
		local _, stop, kind, size, bytes = string.find(out, "^([%-dfo?]) (%d+) (%d+)\n", at)
		if stop == nil then return list end
		local last = stop + (tonumber(bytes) :: number)
		if last > #out then return list end
		table.insert(list, { kind = kind :: string, size = tonumber(size) :: number, text = string.sub(out, stop + 1, last) })
		at = last + 1
	end
end

local made: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

-- `api`: `tern`, or in a test its `fs`, `getenv`, `now`, `timer` and `process`.
function MountFs.of(api: any): any
	local disk = api.fs
	if disk == nil then return nil end
	if made[disk] ~= nil then return made[disk] end
	local user_home = (api.getenv and api.getenv("HOME")) or ""
	local mount = Spheres.mount_dir(user_home, api.getenv)
	local entries: { [string]: Entry } = {}
	local waiting: { () -> () } = {}
	local reading: number? = nil -- when the running child started
	local planned: number? = nil -- when the next child may start
	local pause, paused_until, swept = 0, 0, 0
	-- `news`: called after a child that gave the first answer to a question.
	local out: any = { misses = 0, news = nil :: (() -> ())? }

	local function inside(path: string): boolean
		if mount == nil then return false end
		if Spheres.under(path, mount) then return true end
		local real = Spheres.known_mount(mount)
		return real ~= mount and Spheres.under(path, real)
	end

	local function busy(now: number): boolean
		return reading ~= nil and now - reading < MountFs.LOST_MS
	end

	local plan: (number) -> ()
	local function start()
		local now = api.now()
		if busy(now) then return end
		if now < paused_until then return plan(paused_until - now) end
		if now - swept > MountFs.KEEP_MS then
			swept = now
			for path, entry in entries do
				if now - entry.used > MountFs.KEEP_MS then entries[path] = nil end
			end
		end
		local due: { string } = {}
		for path, entry in entries do
			-- Only what somebody needed since its last answer.
			if entry.used >= entry.at and now >= entry.again then table.insert(due, path) end
		end
		if #due == 0 then return end
		-- A path that stopped a child goes last, so that the others get their answer.
		table.sort(due, function(x: string, y: string): boolean
			local fx, fy = entries[x].failed, entries[y].failed
			if fx ~= fy then return fx < fy end
			-- The oldest answer first, so that a slow mount gets round to every path.
			local ax, ay = entries[x].at, entries[y].at
			return if ax ~= ay then ax < ay else x < y
		end)
		local more = #due > MountFs.BATCH
		local argv = { "/usr/bin/perl", "-e", MountFs.READER, "--" }
		local asked: { { path: string, entry: Entry, limit: number } } = {}
		for i = 1, math.min(#due, MountFs.BATCH) do
			local entry = entries[due[i]]
			table.insert(asked, { path = due[i], entry = entry, limit = entry.limit })
			table.insert(argv, string.format("%d:%s", entry.limit, due[i]))
		end
		local function fail(entry: Entry, at: number)
			entry.failed += 1
			entry.again = at + math.min(MountFs.PAUSE_MS * 2 ^ (entry.failed - 1), MountFs.PAUSE_MAX_MS)
		end
		reading = now
		local started = now
		-- The user's Perl settings could stop the reader or change what it prints.
		local env = { PERL5LIB = "", PERL5OPT = "", PERL_UNICODE = "0" }
		local ok = pcall(require("./deadline").run, api, argv, { timeout_ms = MountFs.READ_MS, cwd = "/", env = env }, function(result: any)
			if reading == started then reading = nil end
			local at = api.now()
			local got = MountFs.answers(if type(result.stdout) == "string" then result.stdout else "")
			local first = false
			for i, answer in got do
				local ask = asked[i]
				if ask == nil then break end
				local entry = ask.entry
				if answer.kind == "?" then
					fail(entry, at)
					continue
				end
				first = first or entry.kind == nil
				entry.kind, entry.size, entry.at, entry.failed = answer.kind, answer.size, at, 0
				entry.text = if answer.kind == "f" and ask.limit > 0 and answer.size <= ask.limit then answer.text else nil
				-- Somebody asked for more of it while the child ran.
				-- A folder that is gone can come back: its card says so.
				local gone = answer.kind == "-" and string.sub(ask.path, -2) == "/."
				entry.again = if entry.limit > ask.limit then 0 else at + (if gone then 2000 else MountFs.FRESH_MS)
			end
			local stuck = asked[#got + 1]
			-- The limit is the batch's: only a child that gave nothing blames its first path, with the rest of that checkout.
			if stuck ~= nil and #got == 0 then
				local checkout = out.checkout(stuck.path)
				for _, other in asked do
					if out.checkout(other.path) == checkout then fail(other.entry, at) end
				end
				pause = math.min(math.max(pause * 2, MountFs.PAUSE_MS), MountFs.PAUSE_MAX_MS)
				paused_until = at + pause
			else
				pause = 0
			end
			if #got > 0 then
				local tell = waiting
				waiting = {}
				for _, fn in tell do fn() end
			end
			if first and out.news then out.news() end
			if stuck ~= nil or more then plan(0) end
		end)
		if not ok then
			reading = nil
			paused_until = now + MountFs.PAUSE_MAX_MS
		end
	end
	-- The questions of one poll or render go to the child together, after it.
	plan = function(ms: number)
		local at = api.now() + ms
		if planned ~= nil and planned <= at and api.now() - planned < MountFs.LOST_MS then return end
		planned = at
		local ok = pcall(function()
			api.timer(ms, function()
				-- An earlier plan took the place of this one.
				if planned ~= at then return end
				planned = nil
				start()
			end)
		end)
		if not ok then planned = nil end
	end

	local function ask(path: string, limit: number): Entry
		local now = api.now()
		local entry = entries[path]
		if entry == nil then
			entry = { size = 0, limit = limit, at = 0, again = 0, used = now, failed = 0 }
			entries[path] = entry
		end
		if now - entry.used > (if entry.kind == "-" and string.sub(path, -2) == "/." then MountFs.GONE_MS else MountFs.KEEP_MS) then
			entry.kind, entry.text, entry.again = nil, nil, 0
		end
		entry.used = now
		if limit > entry.limit then
			entry.limit = limit
			if entry.kind == "f" and entry.text == nil then entry.again = 0 end
		end
		if not busy(now) and (now >= entry.again or entry.kind == nil) then
			plan(math.max(entry.again, paused_until, now) - now)
		end
		return entry
	end

	function out.exists(path: string): boolean
		if not inside(path) then return disk.exists(path) end
		-- Who looks for a .git reads it next: one child gives both.
		local kind = ask(path, if string.sub(path, -5) == "/.git" then 4096 else 0).kind
		if kind == nil then out.misses += 1 end
		return kind ~= nil and kind ~= "-"
	end

	function out.read(path: string, limit: number?): string
		if not inside(path) then return disk.read(path, limit) end
		local most = limit or 1024 * 1024
		local entry = ask(path, most)
		if entry.kind == "f" and entry.size <= most and entry.text ~= nil then return entry.text end
		if entry.kind == nil or (entry.kind == "f" and entry.size <= most) then
			out.misses += 1
			error("not read yet: " .. path, 0)
		end
		error("cannot read " .. path, 0)
	end

	-- Whether a direct file call on `path` is fair now: outside the mount, or when
	-- the mount answered a question about it a moment ago. For a file that a
	-- draw reads once and that is too big to keep here, such as a picture.
	-- Without an answer, `fn` runs after the next one.
	function out.ready(path: string, fn: (() -> ())?): boolean
		if not inside(path) then return true end
		local entry = ask(path, 0)
		if entry.kind ~= nil and api.now() - entry.at <= MountFs.FRESH_MS then return true end
		-- The answer can be old and its next question not due yet.
		if entry.kind ~= nil then
			local now = api.now()
			-- After an error its own wait stays.
			if entry.failed == 0 then entry.again = math.min(entry.again, now) end
			if not busy(now) then plan(math.max(entry.again, paused_until, now) - now) end
		end
		if fn ~= nil then out.wait(fn) end
		return false
	end

	-- The name of the checkout that holds `path`; nil outside the mount. It is
	-- also the project's name, except below a repository inside the checkout
	-- and in a checkout without Git.
	function out.checkout(path: string): (string?, string?)
		if mount == nil then return nil, nil end
		local root = if Spheres.under(path, mount) then mount else Spheres.known_mount(mount)
		local name = if Spheres.under(path, root) then string.match(string.sub(path, #root + 2), "^[^/]+") else nil
		return name, if name then root .. "/" .. name else nil
	end

	-- Forgets the answers below `folder`: its name can come back as another folder.
	function out.forget(folder: string)
		for path in entries do
			if Spheres.under(path, folder) then entries[path] = nil end
		end
	end

	-- The place of `path` in the folder that its checkout was opened on; nil
	-- outside the checkouts. ovnfs's own list says it, so the mount is not asked.
	-- For a folder that only the checkout has, the source folder itself.
	local roots, roots_at = {}, nil :: number?
	function out.source(path: string): string?
		local now = api.now()
		if roots_at == nil or now - roots_at >= MountFs.SOURCES_MS then
			roots, roots_at = {}, now
		end
		local source = Spheres.checkout_source(path, out, user_home, roots)
		if source == nil or out.exists(source .. "/.") then return source end
		local _, folder = out.checkout(path)
		return if folder ~= nil then Spheres.checkout_source(folder, out, user_home, roots) else nil
	end

	-- The mount as spelled and behind links, and each checkout's source folder
	-- by name: what tools/layers.sh `repos` needs to do the same as `source`.
	function out.checkouts(): { mounts: { string }, sources: { [string]: string } }
		local at, sources = Spheres.checkouts(out, user_home)
		return { mounts = { at, Spheres.known_mount(at) }, sources = sources }
	end

	-- `repo` (lib/simul.luau `repo`) of a folder: the project's name, the same
	-- place in the main checkout, whether this is known, and whether it can be
	-- kept, with a refresh time for a fallback. A checkout is its source
	-- folder's project, as a linked worktree is
	-- its main checkout's. For one that ovnfs does not list, its own .git
	-- decides, and until that is read the checkout's name stands in. Nothing
	-- about a checkout is kept: its name can come back with another source.
	function out.repo(cwd: string, repo: (string, (string) -> boolean, (string) -> string?) -> (string, string?)): (string, string?, boolean, boolean, number?)
		local misses = out.misses
		local source = out.source(cwd)
		local checkout = out.checkout(cwd)
		local function has_git(dir: string): boolean
			local ok, found = pcall(out.exists, dir .. "/.git")
			return ok and found == true
		end
		local function git_file(dir: string): string?
			-- A linked worktree's `gitdir:` line; a folder or a missing file does not read.
			local ok, text = pcall(out.read, dir .. "/.git", 1024)
			return if ok and type(text) == "string" and string.sub(text, 1, 7) == "gitdir:" then text else nil
		end
		local dir = source or cwd
		local name, home = repo(dir, has_git, git_file)
		-- For a linked worktree, direct or through ovnfs, use the nearest folder in the main checkout.
		local at: string? = dir
		while at ~= nil and home ~= nil and not out.exists(home .. "/.") do
			at = string.match(at, "^(.+)/[^/]+$")
			home = if at ~= nil then select(2, repo(at, has_git, git_file)) else nil
		end
		local sure = out.misses == misses
		if not sure and source == nil then return checkout or name, nil, false, false, nil end
		-- A missing subfolder may appear while the worktree stays open.
		local refresh = if checkout == nil and at ~= dir then api.now() + MountFs.FRESH_MS else nil
		return name, home or source, sure, checkout == nil, refresh
	end

	function out.forget_checkout(path: string)
		roots_at = nil
		local _, folder = out.checkout(path)
		if folder ~= nil then out.forget(folder) end
	end

	-- Calls `fn` once, after the next answers.
	function out.wait(fn: () -> ())
		if not table.find(waiting, fn) then table.insert(waiting, fn) end
	end

	setmetatable(out, { __index = disk })
	made[disk] = out
	return out
end

return MountFs
