--!strict
-- The Mac's own Focus, read by Simul (0.232.0). macOS keeps it in two
-- private files under ~/Library/DoNotDisturb/DB: ModeConfigurations.json
-- names every Focus (built-in and the ones a person makes, with their
-- symbol and tint) and Assertions.json holds the active ones. The folder is
-- TCC-protected: Tern needs Full Disk Access, and every plugin and child
-- process in Tern then has it (spike, 2026-11-25: host and window halves
-- read both files; an iPhone change showed in about 2 s, a Control Center
-- change in about 1 s). User, 2026-11-25: Hammerspoon keeps the hotkeys
-- only; Simul follows the Focus itself.
--
-- Parsing (moved from connectors/hammerspoon/simul.lua, brief 2b3): every
-- modeConfigurations entry with a name is a Focus, whatever its identifier
-- (a person's own Focus has one like com.apple.donotdisturb.mode.<symbol>).
-- Names sort; a repeated name keeps the lowest identifier's look. A mode
-- Apple draws with its own glyph names it in symbolDescriptorImageName
-- (Reduce Interruptions: "_gm"); symbolImageName then holds a stand-in moon.
-- Of several active assertions the greatest assertionStartDateTimestamp
-- wins; a missing date sorts last. That is a deterministic policy, not a
-- proved Apple rule. Wrong types count as absent.
--
-- The result is focus file text (version 1, `by` "this Mac", no `at`), so
-- lib/focus.luau reads it exactly as a written focus file. A read or parse
-- that fails after a good one keeps the good one: Apple may be mid-write,
-- and a 3 s flash of "no Focus" would show every agent.

local J = require("./ojson")

local M = {}

M.BY = "this Mac"
M.MAX_BYTES = 1024 * 1024

export type Look = { symbol: string?, tint: string? }
export type Snapshot = { mode: string?, modes: { string }, looks: { [string]: Look }, error: string? }

local function name(v: any): string?
	return if type(v) == "string" and v ~= "" then v else nil
end

local function obj(v: any): any
	return if J.is_obj(v) then v else nil
end

-- `data[1]` of an Apple store file, or nil.
local function store(root: any): any
	local data = J.get(obj(root), "data")
	if not J.is_arr(data) then return nil end
	return obj(data.items[1])
end

-- `assertions`, `configurations`: decoded trees (lib/ojson.luau), or nil.
function M.parse(assertions: any, configurations: any): Snapshot
	local out: Snapshot = { modes = {}, looks = {} }
	local modes = obj(J.get(store(configurations), "modeConfigurations"))
	if modes == nil then
		out.error = "configurations"
		return out
	end
	local ids = table.clone(modes.keys)
	table.sort(ids)
	local seen: { [string]: boolean } = {}
	for _, id in ids do
		local mode = obj(J.get(obj(modes.map[id]), "mode"))
		local label = name(J.get(mode, "name"))
		if label ~= nil and not seen[label] then
			seen[label] = true
			table.insert(out.modes, label)
			local symbol = name(J.get(mode, "symbolDescriptorImageName")) or name(J.get(mode, "symbolImageName"))
			local tint = name(J.get(mode, "tintColorName"))
			if symbol ~= nil or tint ~= nil then out.looks[label] = { symbol = symbol, tint = tint } end
		end
	end
	table.sort(out.modes)
	local active = store(assertions)
	if active == nil then
		out.error = "assertions"
		return out
	end
	local records = J.get(active, "storeAssertionRecords")
	local latest, stamp = nil, -math.huge
	for _, record in (if J.is_arr(records) then records.items else {}) do
		if J.is_obj(record) then
			local date = J.number(J.get(record, "assertionStartDateTimestamp"))
			if date == nil or date ~= date then date = -math.huge end
			if latest == nil or (date :: number) > stamp then latest, stamp = record, date :: number end
		end
	end
	if latest ~= nil then
		local id = name(J.get(obj(J.get(latest, "assertionDetails")), "assertionDetailsModeIdentifier"))
		local label = if id ~= nil then name(J.get(obj(J.get(obj(modes.map[id]), "mode")), "name")) else nil
		if label == nil then out.error = "unknown" else out.mode = label end
	end
	return out
end

-- Focus file text for a snapshot.
function M.text(s: Snapshot): string
	local root = J.obj()
	J.set(root, "version", J.num(1))
	J.set(root, "mode", s.mode or J.null)
	J.set(root, "modes", J.arr(table.clone(s.modes) :: { any }))
	local looks = J.obj()
	for _, label in s.modes do
		local look = s.looks[label]
		if look ~= nil then
			local node = J.obj()
			if look.symbol ~= nil then J.set(node, "symbol", look.symbol) end
			if look.tint ~= nil then J.set(node, "tint", look.tint) end
			J.set(looks, label, node)
		end
	end
	J.set(root, "looks", looks)
	J.set(root, "by", M.BY)
	return J.encode(root)
end

-- The folder: ~/Library/DoNotDisturb/DB. A sandbox (SIMUL_FIXTURE) reads
-- only SIMUL_MAC_FOCUS_DB, and only under a temp folder, so no fixture run
-- follows the real Focus.
function M.folder(getenv: (string) -> string?): string?
	if getenv("SIMUL_FIXTURE") ~= nil then
		local dir = getenv("SIMUL_MAC_FOCUS_DB")
		if dir == nil or not (string.match(dir, "^/tmp/.") or string.match(dir, "^/private/tmp/.")
			or string.match(dir, "^/var/folders/.") or string.match(dir, "^/private/var/folders/.")) then return nil end
		return dir
	end
	local home = getenv("HOME")
	if home == nil or home == "" then return nil end
	return home .. "/Library/DoNotDisturb/DB"
end

-- Why a read failed: "denied" (TCC: Tern has no Full Disk Access),
-- "absent" (no such files: not a Mac, or no Focus yet), else "error".
function M.reason(err: any): string
	local text = string.lower(tostring(err))
	if string.find(text, "not permitted", 1, true) or string.find(text, "permission denied", 1, true) then return "denied" end
	if string.find(text, "no such file", 1, true) or string.find(text, "not found", 1, true) then return "absent" end
	return "error"
end

local last_raw: string? = nil
local last_text: string? = nil

-- Focus file text from the Mac, or nil and why. `fs`: tern.fs or a fake.
function M.read(fs: any, getenv: (string) -> string?): (string?, string?)
	local dir = M.folder(getenv)
	if dir == nil then return nil, "absent" end
	local ok_c, c = pcall(fs.read, dir .. "/ModeConfigurations.json", M.MAX_BYTES)
	local ok_a, a = pcall(fs.read, dir .. "/Assertions.json", M.MAX_BYTES)
	if not ok_c or not ok_a or type(c) ~= "string" or type(a) ~= "string" then
		local why = M.reason(if not ok_c then c else a)
		-- Denied or gone is news; a passing fault keeps the last good read.
		if why ~= "error" or last_text == nil then
			last_raw, last_text = nil, nil
			return nil, why
		end
		return last_text, nil
	end
	local raw = c .. "\0" .. a
	if raw == last_raw and last_text ~= nil then return last_text, nil end
	local s = M.parse(J.decode(a), J.decode(c))
	if s.error ~= nil and last_text ~= nil then return last_text, nil end
	if s.error == "configurations" then return nil, "error" end
	last_raw, last_text = raw, M.text(s)
	return last_text, nil
end

-- Tests start from a clean cache.
function M.reset()
	last_raw, last_text = nil, nil
end

return M
