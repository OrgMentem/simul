--!strict
-- What a form held when it closed without a save (esc, the phone's pull, a
-- tap outside, another sheet; user, 2026-12-14: "keep drafts on reopen, then
-- drop Cancel"). Opening the same form for the same target shows it again,
-- caret at the end; a save is the one way to drop it. One draft per key
-- (`settings:model`, `settings:quick:2`, `page:<project>`) for each owner
-- table (a roster's `ui`, or the model row's api), in memory only: a reload
-- drops them and nothing goes to kv. Reply drafts are another thing
-- (`ui.drafts`, by pane).
--
-- Callers: lib/model_pick.luau, lib/page_appearance.luau, lib/v_sheets.luau
-- (`park`), roster.luau (`begin_quick`).
local Drafts = {}

local store: { [any]: { [string]: any } } = setmetatable({}, { __mode = "k" }) :: any

-- Keeps `value` under `key`; nil forgets it.
function Drafts.put(owner: any, key: string, value: any)
	local drafts = store[owner]
	if drafts == nil then
		if value == nil then return end
		drafts = {}
		store[owner] = drafts
	end
	drafts[key] = value
end

-- The draft under `key`, now the form's again: the store forgets it, so a
-- save needs no second step and a later close puts it back.
function Drafts.take(owner: any, key: string): any
	local drafts = store[owner]
	if drafts == nil then return nil end
	local value = drafts[key]
	drafts[key] = nil
	return value
end

-- A quick action's key: its place in the list, or `new` for the one the
-- last row starts.
function Drafts.quick_key(n: number, saved: boolean): string
	return "settings:quick:" .. (if saved then tostring(n) else "new")
end

return Drafts
