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
MountFs.READ_MS = 3000
MountFs.BATCH = 256
-- After a child that gave nothing: the next one waits this long, doubled up to PAUSE_MAX_MS.
MountFs.PAUSE_MS, MountFs.PAUSE_MAX_MS = 5000, 60000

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
	local mount = Spheres.mount_dir((api.getenv and api.getenv("HOME")) or "", api.getenv)
	local entries: { [string]: Entry } = {}
	local waiting: { () -> () } = {}
	local reading = false
	local planned: number? = nil -- when the next child may start
	local pause, paused_until, swept = 0, 0, 0
	local out: any = { misses = 0 }

	local function inside(path: string): boolean
		if mount == nil then return false end
		if Spheres.under(path, mount) then return true end
		local real = Spheres.known_mount(mount)
		return real ~= mount and Spheres.under(path, real)
	end

	local plan: (number) -> ()
	local function start()
		if reading then return end
		local now = api.now()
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
		reading = true
		-- The user's Perl settings could stop the reader or change what it prints.
		local env = { PERL5LIB = "", PERL5OPT = "", PERL_UNICODE = "0" }
		local ok = pcall(require("./deadline").run, api, argv, { timeout_ms = MountFs.READ_MS, cwd = "/", env = env }, function(result: any)
			reading = false
			local at = api.now()
			local got = MountFs.answers(if type(result.stdout) == "string" then result.stdout else "")
			for i, answer in got do
				local ask = asked[i]
				if ask == nil then break end
				local entry = ask.entry
				if answer.kind == "?" then
					fail(entry, at)
					continue
				end
				entry.kind, entry.size, entry.at, entry.failed = answer.kind, answer.size, at, 0
				entry.text = if answer.kind == "f" and ask.limit > 0 and answer.size <= ask.limit then answer.text else nil
				-- Somebody asked for more of it while the child ran.
				entry.again = if entry.limit > ask.limit then 0 else at + MountFs.FRESH_MS
			end
			local stuck = asked[#got + 1]
			-- The limit is the batch's: only a child that gave nothing blames its first path.
			if stuck ~= nil and #got == 0 then
				fail(stuck.entry, at)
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
			if stuck ~= nil or more then plan(0) end
		end)
		if not ok then
			reading = false
			paused_until = now + MountFs.PAUSE_MAX_MS
		end
	end
	-- The questions of one poll or render go to the child together, after it.
	plan = function(ms: number)
		local at = api.now() + ms
		if planned ~= nil and planned <= at then return end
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
		entry.used = now
		if limit > entry.limit then
			entry.limit = limit
			if entry.kind == "f" and entry.text == nil then entry.again = 0 end
		end
		if not reading then
			if now >= entry.again then plan(0) elseif entry.kind == nil then plan(entry.again - now) end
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

	-- The name of the checkout that holds `path`; nil outside the mount. It is
	-- also the project's name, except in a repository inside the checkout.
	function out.checkout(path: string): string?
		if mount == nil then return nil end
		local root = if Spheres.under(path, mount) then mount else Spheres.known_mount(mount)
		return if Spheres.under(path, root) then string.match(string.sub(path, #root + 2), "^[^/]+") else nil
	end

	-- Forgets the answers below `folder`: its name can come back as another folder.
	function out.forget(folder: string)
		for path in entries do
			if Spheres.under(path, folder) then entries[path] = nil end
		end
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
