--!strict
-- What a field held when its typing ended and Simul could not save it (a
-- value that names nothing, a full outbox; a field saves when its typing
-- ends: lib/v_sheets.luau `leave`). Opening the same field for the same
-- target shows it again, caret at the end, with its error. One draft per key
-- (`settings:model`, `settings:quick:new`, `page:<project>`) for each owner
-- table (a roster's `ui`, or the model row's api), in memory only: a reload
-- drops them and nothing goes to kv. Reply drafts are another thing
-- (`ui.drafts`, by pane).
--
-- Callers: lib/model_pick.luau, lib/v_sheets.luau (`leave`), roster.luau
-- (`begin_quick`).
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

-- A quick action's key: all it holds, so a draft follows its action when the
-- list moves; `new` for the one the last row starts.
function Drafts.quick_key(a: { label: string, prompt: string, when: { string }, mode: string? }?): string
	return "settings:quick:" .. (if a ~= nil then a.label .. "\0" .. a.prompt .. "\0" .. table.concat(a.when, ",") .. "\0" .. (a.mode or "") else "new")
end

return Drafts
