--!strict
-- The Mac dock's key hints (0.262.0; user, 2026-11-26: "I don't think the
-- keys bar should be permanently there. What's a better way to reduce
-- clutter when the user knows basic nav and can access the menu
-- themselves?", then design A of prototype/hints "with the tour"). The
-- `key_hints` setting (Contracts.CHOICES):
--   learn   (default) a hint goes once its key has done its work LEARN
--           times while the hint showed (`?` once). Once the base keys are
--           learned (h l, j k, ?), the views' other hints go with them (the
--           card verbs x d s g r …: they stay in the keys sheet and on the
--           card's menu, so a key you never use does not hold the dock up
--           for good). A new focus (a sheet, the reply field, a dialog's
--           keys) brings its own hints until those are learned too.
--   always  every hint valid now.
--   off     none: the dock shows only while a notice lasts, as on the phone.
-- In every mode the dock leaves out the keys the foot row already shows with
-- their caps (each fact once), and a dock with nothing to say folds away
-- (lib/v_dock.luau, sheets.css `is-folded`).
--
-- The counts live in kv `hints_learned` (`{ ["scope|label"] = uses }`),
-- written with Kv.shared: a roster's block can run in the daemon and in the
-- app at once (skill runtime.md, kv). Settings › Display › Start over
-- forgets them.
local Kv = require("./kv")

local Hints = {}

Hints.LEARN = 3
Hints.KEY = "hints_learned"

-- The foot row draws these with their caps (lib/v_row.luau).
local IN_ROW: { [string]: boolean } = {
	["view-agents"] = true, ["view-projects"] = true, search = true,
	["sheet-new"] = true, ["new-here"] = true, ["sheet-settings"] = true,
}

local KEYS_ID = "views|Keys"
-- The base keys of the views: learned, they take the views' other hints.
local CORE = { "agents|Lane (also ← →)", "agents|Card (also ↑ ↓)", KEYS_ID }
local VIEW_SCOPES: { [string]: boolean } = { views = true, cards = true, agents = true, projects = true, focus = true }

export type Counts = { [string]: number }

local function id(row: any): string
	return row.scope .. "|" .. row.label
end

local function needed(key: string): number
	return if key == KEYS_ID then 1 else Hints.LEARN
end

local function learned(counts: Counts, key: string): boolean
	return (counts[key] or 0) >= needed(key)
end

local function counts_of(raw: any): Counts
	if type(raw) ~= "table" then
		return {}
	end
	local out: Counts = {}
	for key, n in raw do
		if type(key) == "string" and type(n) == "number" then
			out[key] = n
		end
	end
	return out
end

-- The counts kv holds now (another window or process may have added some).
function Hints.counts(api: any): Counts
	local ok, raw = pcall(function() return api.kv.get(Hints.KEY) end)
	return counts_of(if ok then raw else nil)
end

-- Whether the dock shows this KEYS row in `mode` (Settings.key_hints).
function Hints.keep(row: any, mode: string?, counts: Counts): boolean
	if mode == "off" or (row.act ~= nil and IN_ROW[row.act]) then
		return false
	end
	if mode == "always" then
		return true
	end
	if learned(counts, id(row)) then
		return false
	end
	if VIEW_SCOPES[row.scope] then
		for _, key in CORE do
			if not learned(counts, key) then
				return true
			end
		end
		return false
	end
	return true
end

-- Whether the views' own hints never show in `mode` (`off`, or `learn` once
-- the base keys are learned): at rest the dock has nothing to say, and only
-- a new focus (Find, a reply, a sheet) would unfold it. The Mac then draws
-- the hints in the foot row's free middle (lib/v_dock.luau `Dock.row`), so
-- the row never moves (user, 2026-12-04: "when I use the find/filter, the
-- bottom navrow moves up one line").
function Hints.quiet(mode: string?, counts: Counts): boolean
	if mode == "off" then
		return true
	end
	if mode == "always" then
		return false
	end
	for _, key in CORE do
		if not learned(counts, key) then
			return false
		end
	end
	return true
end

-- Key matching ---------------------------------------------------------------------

local NAMES: { [string]: string } = {
	enter = "⏎", ["return"] = "⏎", escape = "esc", esc = "esc", tab = "⇥", up = "↑", down = "↓",
	left = "←", right = "→", space = "space", backspace = "⌫", delete = "⌫",
}
local MODS: { [string]: string } = { ["⌃"] = "ctrl", ["⌥"] = "alt", ["⌘"] = "meta", ["⇧"] = "shift" }
-- A row whose label says "(also …)" takes the other spelling too.
local ALSO: { [string]: string } = { ["←"] = "h", ["→"] = "l", ["↑"] = "k", ["↓"] = "j", h = "←", l = "→", k = "↑", j = "↓" }

-- The cap a key shows, and whether it is a named key (⏎, esc, arrows).
local function cap_of(key: any): (string?, boolean)
	local name = key.name
	if type(name) == "string" and NAMES[name] ~= nil then
		return NAMES[name], true
	end
	local text = key.text
	local k = if type(text) == "string" and text ~= "" then text else name
	if type(k) ~= "string" then
		return nil, false
	end
	if key.shift == true and #k == 1 then
		k = string.upper(k)
	end
	return k, false
end

-- A digit inside a range cap ("1–4").
local function in_range(cap: string, digit: string): boolean
	local lo, hi = string.match(cap, "^(%d)–(%d)$")
	local n = tonumber(digit)
	if lo == nil or hi == nil or n == nil then
		return false
	end
	return n >= (tonumber(lo) :: number) and n <= (tonumber(hi) :: number)
end

-- Whether `key` is one the KEYS row shows: its modifiers exactly, then one of
-- its caps (a range's digit, one arrow of "↑↓", the other spelling of an
-- "(also …)" row). Shift counts only where the row shows ⇧ or the key is a
-- named one (⇧⏎ is not ⏎); a capital or `?` carries its own shift.
function Hints.matches(row: any, key: any): boolean
	local need = { ctrl = false, alt = false, meta = false, shift = false }
	local caps: { string } = {}
	for _, c in row.keys do
		local mod = MODS[c]
		if mod ~= nil then
			need[mod] = true
		else
			table.insert(caps, c)
		end
	end
	if (key.ctrl == true) ~= need.ctrl or (key.alt == true) ~= need.alt or (key.meta == true) ~= need.meta then
		return false
	end
	local cap, named = cap_of(key)
	if cap == nil then
		return false
	end
	if need.shift then
		if key.shift ~= true then
			return false
		end
	elseif named and key.shift == true then
		return false
	end
	local also = string.find(row.label, "(also", 1, true) ~= nil
	for _, c in caps do
		if c == cap or in_range(c, cap)
			or (string.match(c, "^[\128-\255]+$") ~= nil and string.find(c, cap, 1, true) ~= nil)
			or (also and ALSO[cap] == c) then
			return true
		end
	end
	return false
end

-- A key the block took: each hint the dock showed for it counts one use.
-- `rows` are the hints in sight before the key acted (lib/v_dock.luau
-- `Dock.shown`). Writes only when a count moved, so at most LEARN times a
-- hint. A read-modify-write: when the daemon's and the app's copy of the
-- block count at the same moment one use can be lost, and a use counted
-- during Start over can bring old counts back; either costs a hint a few
-- more presses, never a lost setting, so the counts take no single writer.
function Hints.learn(api: any, rows: { any }, key: any, mode: string?)
	if mode ~= "learn" or type(key) ~= "table" then
		return
	end
	-- A failed read writes nothing: an empty map would forget what is learned.
	local read, raw = Kv.fresh(api, Hints.KEY)
	if not read then
		return
	end
	local counts = counts_of(raw)
	local changed = false
	for _, row in rows do
		if Hints.keep(row, mode, counts) and Hints.matches(row, key) then
			local key_id = id(row)
			counts[key_id] = (counts[key_id] or 0) + 1
			changed = true
		end
	end
	if changed then
		pcall(Kv.shared, api, Hints.KEY, counts)
	end
end

-- Settings › Display › Start over: every hint shows again.
function Hints.reset(api: any)
	pcall(Kv.shared, api, Hints.KEY, nil)
end

return Hints
