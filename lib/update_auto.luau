--!strict
-- The decision to install a patch without a prompt and the VM reports that guard it.
local FormDrafts = require("./form_drafts")
local Auto = {}

type View = { phase: string, kind: string?, current: string?, latest: string?, skipped: string? }
type Options = {
	enabled: boolean,
	auto: boolean,
	busy: boolean,
}

local VERSION = "^(%d+)%.(%d+)%.(%d+)$"
local BUSY_DIR = "/update-busy.d"
Auto.BUSY_MARKER = "/update-busy"
local BUSY_MAX_AGE = 15
local BUSY_HEARTBEAT = 5
local VM_ID = string.format("%x.%08x.%08x", os.time(), math.random(0, 0x7fffffff), math.random(0, 0x7fffffff))

local function read_report(fs: any, path: string): string?
	local ok, text = pcall(fs.read, path, 64)
	return if ok then text else nil
end

local function parse_report(text: string?): (boolean, number?)
	if text == nil then return false, nil end
	local busy, at = text:match("^([01]) (%d+)\n?$")
	return busy == "1", tonumber(at)
end

local function fresh(at: number?, now: number): boolean
	return at ~= nil and at <= now and now - at <= BUSY_MAX_AGE
end

local function scan(fs: any, dir: string, now: number, prune: boolean): (boolean, boolean)
	local own, busy = false, false
	for _, id in fs.list(dir) do
		if not id:match("^%x+%.%x+%.%x+$") then continue end
		local path = dir .. "/" .. id
		local text = read_report(fs, path)
		local reported_busy, at = parse_report(text)
		if prune and at ~= nil and not fresh(at, now) then
			local current = read_report(fs, path)
			if current == text then
				pcall(fs.remove, path)
			else
				reported_busy, at = parse_report(current)
			end
		end
		if fresh(at, now) then
			own = own or id == VM_ID
			busy = busy or reported_busy
		end
	end
	return own, busy
end

-- Read again before launch in case another VM reported a change during the save.
function Auto.shared_idle(api: any, now: number): boolean
	local own, busy = scan(api.fs, api.plugin.data .. BUSY_DIR, now, false)
	return own and not busy
end

-- Each VM writes only its own report. The marker gives the update process a
-- quick check; it also checks the reports if two VMs race to change the marker.
function Auto.publish_busy(api: any, now: number, busy: boolean): boolean
	local fs, data = api.fs, api.plugin.data
	local dir = data .. BUSY_DIR
	if not fs.exists(dir) then fs.mkdir(dir) end
	local path = dir .. "/" .. VM_ID
	local was_busy, at = parse_report(read_report(fs, path))
	if at == nil or was_busy ~= busy or at > now or now - at >= BUSY_HEARTBEAT then
		fs.write(path, (if busy then "1 " else "0 ") .. tostring(now) .. "\n")
	end
	local own, any_busy = scan(fs, dir, now, true)
	local marker = data .. Auto.BUSY_MARKER
	local marked = fs.exists(marker)
	if any_busy and not marked then
		fs.write(marker, "")
	elseif not any_busy and marked then
		fs.remove(marker)
	end
	return own and not any_busy
end

-- Another VM can launch the update without saving our rosters. Persist closed
-- quick drafts before reporting idle, not on every heartbeat. A new edit has
-- a new entry; a receipt can also move an older entry to another action.
local saved_quick: { [any]: string } = setmetatable({}, { __mode = "k" }) :: any
local function holds_quick(open: any): boolean
	local entries = FormDrafts.quick_entries(open.ui)
	if not entries then return false end
	if open.excess or FormDrafts.pending(open.ui) then return true end
	for _, entry in entries do
		if saved_quick[entry] ~= entry.key then
			if not pcall(function() open.cx:save() end) then return true end
			for _, saved in entries do saved_quick[saved] = saved.key end
			break
		end
	end
	return false
end

-- Whether a window in `rosters` holds input that a plugin reload would lose.
-- `typed` reads a reply draft; `spheres` gives a window's Edit spheres state.
function Auto.holds(rosters: any, typed: (any) -> string, spheres: (any) -> any): boolean
	for _, open in rosters do
		local ui = open.ui
		-- The new-agent prompt belongs to its sheet.
		if ui.sheet ~= nil or (ui.page ~= nil and ui.page.edit ~= nil) then return true end
		-- Closing a field can leave unsaved text with its owner, in memory only.
		if FormDrafts.holds(open.page_hooks) or FormDrafts.holds(open.mp_api) then return true end
		-- A send on its way, such as a form's between its Submit and the answer.
		-- A roster past the limit reads no acks: its outbox says nothing.
		if not open.excess and #open.outbox > 0 then return true end
		for _, draft in require("./field").all(ui) do
			-- An emptied edit of a sent message too: it has your earlier reply under it.
			if typed(draft) ~= "" or draft.resend ~= nil then return true end
		end
		-- Picks, checks and saved fields of a card form, until its Submit
		-- takes the form away (lib/form_answers.luau).
		for _, store in open.forms do
			for _, field in store.fields do
				if field.ch ~= nil then return true end
			end
		end
		local edit = spheres(ui)
		if edit ~= nil and (edit.draft ~= nil or edit.sheet ~= nil or next(edit.picks) ~= nil) then return true end
		if holds_quick(open) then return true end
	end
	return false
end

-- Whether `a` is a newer minor or patch version than `b`, with the same major.
function Auto.is_minor(a: string?, b: string?): boolean
	if a == nil or b == nil then return false end
	local major_a, minor_a, patch_a = string.match(a, VERSION)
	local major_b, minor_b, patch_b = string.match(b, VERSION)
	if patch_a == nil or patch_b == nil or tonumber(major_a) ~= tonumber(major_b) then return false end
	local ma, mb = tonumber(minor_a) :: number, tonumber(minor_b) :: number
	return ma > mb or (ma == mb and (tonumber(patch_a) :: number) > (tonumber(patch_b) :: number))
end

function Auto.due(view: View, opts: Options): boolean
	return opts.enabled and opts.auto and not opts.busy and view.phase == "available"
		and (view.kind == "pull" or view.kind == "install")
		and view.latest ~= view.skipped and Auto.is_minor(view.latest, view.current)
end

return Auto
