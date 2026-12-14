--!strict
-- The inbox: a folder whose image files Simul offers in the field being
-- typed (lib/inbox_offer.luau). Another tool puts the files there (a
-- folder watcher that moves Taildrop's files, a screenshot tool, a
-- script); Simul reads the folder, moves a file it sent or one that waited
-- too long to the Trash, and touches nothing else.
--
-- The folder: SIMUL_INBOX_DIR, else `<export_dir>/inbox` (lib/publish.luau
-- `dir`, where attention.json goes). A fixture (SIMUL_FIXTURE=1) without
-- SIMUL_INBOX_DIR has no inbox, so a sandbox never reads the real one.
-- The Trash: `/usr/bin/trash` (macOS 14 and later); SIMUL_INBOX_TRASH
-- names a plain folder that takes the files instead (the sandbox's and the
-- tests' fixture trash). A fixture without SIMUL_INBOX_TRASH moves nothing.

local Images = require("./images")

local Inbox = {}

-- Seconds a file waits in the inbox before it leaves the offer for the
-- Trash, counted from its modification time.
Inbox.MAX_AGE = 30 * 60

local TRASH = "/usr/bin/trash"
local STAT = "/usr/bin/stat"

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

-- Whether `path` is a file directly inside the inbox.
function Inbox.owns(path: string): boolean
	local dir = Inbox.dir()
	if dir == nil or string.sub(path, 1, #dir + 1) ~= dir .. "/" then
		return false
	end
	local name = string.sub(path, #dir + 2)
	return name ~= "" and string.find(name, "/", 1, true) == nil
end

-- The image files in the inbox (names). A dot file is a copy still being
-- written. No folder lists nothing.
function Inbox.list(): { string }
	local dir = Inbox.dir()
	if dir == nil then
		return {}
	end
	local ok, names = pcall(tern.fs.list, dir)
	if not ok or type(names) ~= "table" then
		return {}
	end
	local out: { string } = {}
	for _, name in names :: { string } do
		if string.sub(name, 1, 1) ~= "." and Images.mime(name) ~= nil then
			table.insert(out, name)
		end
	end
	return out
end

-- Reads the modification times (seconds) of inbox files by name; `done`
-- gets the times it could read. tern.fs gives no file times.
function Inbox.ages(names: { string }, done: ({ [string]: number }) -> ())
	local dir = Inbox.dir()
	if dir == nil or #names == 0 then
		done({})
		return
	end
	local argv = { STAT, "-f", "%m %N", "--" }
	for _, name in names do
		table.insert(argv, dir .. "/" .. name)
	end
	local ok, err = pcall(tern.process.run, argv, { timeout_ms = 10000 }, function(result: ProcessResult)
		local out: { [string]: number } = {}
		for line in string.gmatch(result.stdout or "", "[^\n]+") do
			local secs, path = string.match(line, "^(%d+) (.+)$")
			if secs ~= nil and path ~= nil and string.sub(path, 1, #dir + 1) == dir .. "/" then
				out[string.sub(path, #dir + 2)] = tonumber(secs) :: number
			end
		end
		done(out)
	end)
	if not ok then
		warn_once("cannot read file times", tostring(err))
		done({})
	end
end

-- Moves an inbox file to the Trash (never a file outside the inbox).
function Inbox.trash(path: string)
	if not Inbox.owns(path) then
		return
	end
	local folder = tern.getenv("SIMUL_INBOX_TRASH")
	local argv: { string }
	if folder ~= nil and folder ~= "" then
		argv = { "/bin/sh", "-c", 'mkdir -p "$1" && mv -n "$2" "$1/"', "sh", folder, path }
	elseif fixture() then
		return
	elseif not tern.fs.exists(TRASH) then
		warn_once("no " .. TRASH .. ": inbox files stay where they are")
		return
	else
		argv = { TRASH, path }
	end
	local ok, err = pcall(tern.process.run, argv, { timeout_ms = 10000 }, function(result: ProcessResult)
		if result.status ~= 0 then
			warn_once("could not move a file to the Trash", path, result.stderr)
		end
	end)
	if not ok then
		warn_once("cannot run the Trash move", tostring(err))
	end
end

-- Fixture: the window half's palette commands (window.luau) -----------------

local arrived = 0

-- `n` new images arrive, as a folder watcher leaves them: Simul's own
-- screenshots copied under a new name (a dot name first, then renamed, so
-- the roster never reads half a file).
function Inbox.arrive(n: number)
	local dir = Inbox.dir()
	if dir == nil then
		return
	end
	local shots = { "phone-keyboard", "phone-new-agent-project", "phone-side-idle" }
	local stamp = os.date("%Y-%m-%d at %H.%M.%S") :: string
	for _ = 1, n do
		arrived += 1
		local src = tern.plugin.dir .. "/docs/assets/screenshots/" .. shots[(arrived - 1) % #shots + 1] .. ".png"
		local name = "Screenshot " .. stamp .. " (" .. arrived .. ").png"
		pcall(tern.process.run, { "/bin/sh", "-c", 'mkdir -p "$1" && cp "$2" "$1/.$3" && mv "$1/.$3" "$1/$3"', "sh", dir, src, name },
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
