--!strict
-- The inbox: a folder whose image files Simul offers in the field being
-- typed (lib/inbox_offer.luau). Another tool puts the files there (a
-- folder watcher that moves Taildrop's files, a screenshot tool, a
-- script). A tap TAKES them: tools/inbox.sh moves each into Simul's private
-- paste folder, and the field attaches the new path, as a pasted clipboard
-- image. A file older than Inbox.MAX_AGE goes to the Trash.
--
-- The folder: SIMUL_INBOX_DIR, else `<export_dir>/inbox` (lib/publish.luau
-- `dir`, where attention.json goes). A fixture (SIMUL_FIXTURE=1) without
-- SIMUL_INBOX_DIR has no inbox, so a sandbox never reads the real one.
-- The Trash: `/usr/bin/trash`; SIMUL_INBOX_TRASH names a plain folder that
-- takes the files instead (the sandbox's fixture trash). A fixture without
-- SIMUL_INBOX_TRASH moves nothing to a trash.

local Images = require("./images")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Inbox = {}

-- Seconds a file waits in the inbox (from its modification time) before it
-- leaves the offer for the Trash.
Inbox.MAX_AGE = 30 * 60

local warned: { [string]: boolean } = {}
local function warn_once(what: string, ...: any)
	if warned[what] then
		return
	end
	warned[what] = true
	tern.log.warn("simul inbox: " .. what, ...)
end

local function fixture(): boolean
	return tern.getenv("SIMUL_FIXTURE") == "1"
end

local function script(): string
	return tern.plugin.dir .. "/tools/inbox.sh"
end

-- The inbox folder, or nil when there is none.
function Inbox.dir(): string?
	local env = tern.getenv("SIMUL_INBOX_DIR")
	if env ~= nil and env ~= "" then
		return (string.gsub(env, "/+$", ""))
	end
	if fixture() then
		return nil
	end
	return require("./publish").dir() .. "/inbox"
end

-- The image file names in the inbox, sorted, or nil when there is no
-- folder. A dot file is a copy still being written.
function Inbox.list(): { string }?
	local dir = Inbox.dir()
	if dir == nil then
		return nil
	end
	local ok, names = pcall(tern.fs.list, dir)
	if not ok or type(names) ~= "table" then
		return nil
	end
	local out: { string } = {}
	for _, name in names :: { string } do
		if string.sub(name, 1, 1) ~= "." and Images.mime(name) ~= nil then
			table.insert(out, name)
		end
	end
	return out
end

-- Where an expired file goes: `trash`, `keep` or the fixture trash folder.
local function trash_arg(): string
	local folder = tern.getenv("SIMUL_INBOX_TRASH")
	if folder ~= nil and folder ~= "" then
		return folder
	end
	return if fixture() then "keep" else "trash"
end

local function lines(out: string?): { string }
	local found: { string } = {}
	for line in string.gmatch(out or "", "[^\n]+") do
		table.insert(found, line)
	end
	return found
end

-- Moves the expired files to the Trash and reads the times of the others:
-- `done` gets their names, newest first. A refused folder gives none.
function Inbox.scan(done: ({ string }) -> ())
	local dir = Inbox.dir()
	if dir == nil then
		done({})
		return
	end
	local argv = { "/bin/bash", script(), "scan", dir, tostring(Inbox.MAX_AGE), trash_arg() }
	local ok, err = pcall(tern.process.run, argv, { timeout_ms = 20000 }, function(result: ProcessResult)
		if result.stderr ~= nil and result.stderr ~= "" then
			warn_once("scan: " .. (string.match(result.stderr, "^[^\n]*") or ""))
		end
		local rows: { { t: number, name: string } } = {}
		for _, line in lines(result.stdout) do
			local t, name = string.match(line, "^(%d+)\t(.+)$")
			if t ~= nil and name ~= nil then
				table.insert(rows, { t = tonumber(t) :: number, name = name })
			end
		end
		table.sort(rows, function(a, b)
			if a.t ~= b.t then
				return a.t > b.t
			end
			return a.name > b.name
		end)
		local names: { string } = {}
		for _, row in rows do
			table.insert(names, row.name)
		end
		done(names)
	end)
	if not ok then
		warn_once("cannot run inbox.sh", tostring(err))
		done({})
	end
end

-- One file a take moved: its new path and its name in the inbox.
export type Taken = { path: string, name: string }

-- Takes the named files out of the inbox into the private paste folder:
-- `done` gets the files moved, in the order given, without the ones that
-- were gone or taken by another roster, and `failed` (what the script said)
-- when the take did not work.
function Inbox.take(names: { string }, done: ({ Taken }, failed: string?) -> ())
	local dir = Inbox.dir()
	if dir == nil or #names == 0 then
		done({})
		return
	end
	local argv = { "/bin/bash", script(), "take", dir }
	for _, name in names do
		table.insert(argv, name)
	end
	local ok, err = pcall(tern.process.run, argv, { timeout_ms = 20000 }, function(result: ProcessResult)
		if result.status ~= 0 then
			warn_once("take failed", result.stderr)
		end
		local moved: { Taken } = {}
		for _, line in lines(result.stdout) do
			local path, name = string.match(line, "^(/[^\t]+)\t(.+)$")
			if path ~= nil and name ~= nil then
				table.insert(moved, { path = path, name = name })
			end
		end
		done(moved, if result.status ~= 0 then result.stderr or "" else nil)
	end)
	if not ok then
		warn_once("cannot run inbox.sh", tostring(err))
		done({}, tostring(err))
	end
end

-- Puts taken files back in the inbox under their names (the field they
-- were for closed while they moved), or copies of them (`copy`: removed
-- from the field, the file may still go with a send).
function Inbox.give_back(files: { Taken }, copy: boolean?)
	local dir = Inbox.dir()
	if dir == nil or #files == 0 then
		return
	end
	local argv = { "/bin/bash", script(), if copy then "copy" else "return", dir }
	for _, file in files do
		table.insert(argv, file.path)
		table.insert(argv, file.name)
	end
	local ok, err = pcall(tern.process.run, argv, { timeout_ms = 20000 }, function(result: ProcessResult)
		if result.status ~= 0 then
			warn_once("return failed", result.stderr)
		end
	end)
	if not ok then
		warn_once("cannot run inbox.sh", tostring(err))
	end
end

-- Fixture: the window half's palette commands (window.luau) -----------------

local arrived = 0

-- `n` new images arrive, as a folder watcher leaves them: Simul's own
-- screenshots copied under a new name (a dot name first, then renamed).
-- `age` minutes back-dates them (the expiry shot).
function Inbox.arrive(n: number, age: number?)
	local dir = Inbox.dir()
	if dir == nil then
		return
	end
	local shots = { "phone-keyboard", "phone-new-agent-project", "phone-side-idle" }
	local stamp = os.date("%Y-%m-%d at %H.%M.%S") :: string
	local touch = if age ~= nil then os.date("%Y%m%d%H%M.%S", os.time() - age * 60) :: string else ""
	for _ = 1, n do
		arrived += 1
		local src = tern.plugin.dir .. "/docs/assets/screenshots/" .. shots[(arrived - 1) % #shots + 1] .. ".png"
		local name = "Screenshot " .. stamp .. " (" .. arrived .. ").png"
		pcall(tern.process.run, { "/bin/sh", "-c", 'mkdir -p "$1" && cp "$2" "$1/.$3" && { [ -z "$4" ] || touch -t "$4" "$1/.$3"; } && mv "$1/.$3" "$1/$3"', "sh", dir, src, name, touch },
			{ timeout_ms = 10000 }, function(_result: ProcessResult) end)
	end
end

-- Empties the fixture inbox and the fixture trash.
function Inbox.reset()
	local dir = Inbox.dir()
	local trash = tern.getenv("SIMUL_INBOX_TRASH")
	if dir == nil or trash == nil or trash == "" or not fixture() then
		return
	end
	pcall(tern.process.run, { "/bin/sh", "-c", 'rm -rf "$1" "$2"; mkdir -p "$1" "$2"', "sh", dir, trash }, { timeout_ms = 10000 }, function(_result: ProcessResult) end)
end

return Inbox
