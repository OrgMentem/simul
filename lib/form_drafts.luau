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

-- Whether `owner` (nil: none) has a draft: they live in memory only.
function Drafts.holds(owner: any): boolean
	local drafts = if owner ~= nil then store[owner] else nil
	return drafts ~= nil and next(drafts) ~= nil
end

-- A quick action's key: all it holds, so a draft follows its action when the
-- list moves; `new` for the one the last row starts.
function Drafts.quick_key(a: { label: string, prompt: string, when: { string }, mode: string? }?): string
	return "settings:quick:" .. (if a ~= nil then a.label .. "\0" .. a.prompt .. "\0" .. table.concat(a.when, ",") .. "\0" .. (a.mode or "") else "new")
end

-- The action of `actions` that typing for `a` belongs to now: the same one,
-- else one with its texts (another window changed its states). Nil: none, so
-- the typing waits as a new action's.
function Drafts.quick_target(actions: { any }, a: any): any
	if a == nil then return nil end
	local exact, texts = Drafts.quick_key(a), nil
	for _, x in actions do
		if Drafts.quick_key(x) == exact then return x end
		if texts == nil and x.label == a.label and x.prompt == a.prompt then texts = x end
	end
	return texts
end

-- A quick action's save the window refused. `typed`: the action as sent
-- (`sent`), the one the edit opened on (`was`) and the fields' texts.
-- `actions`: the stored list. The editor open on the sent action takes it back,
-- with what you typed there since; else the texts wait for the action's
-- editor, unless newer typing waits there.
function Drafts.quick_refused(owner: any, extra: any, actions: { any }, typed: any, why: string)
	local was = Drafts.quick_target(actions, typed.was)
	local edit = if extra ~= nil then extra.edit else nil
	if edit ~= nil and edit.was ~= nil and Drafts.quick_key(edit.was) == Drafts.quick_key(typed.sent) then
		edit.was, extra.qa_error = was, why
		return
	end
	local key = Drafts.quick_key(was)
	-- A later edit you left waits under the action as sent, which goes.
	Drafts.put(owner, key, Drafts.take(owner, Drafts.quick_key(typed.sent)) or Drafts.take(owner, key)
		or { label = typed.label, prompt = typed.prompt, when = typed.when, mode = typed.mode, error = why })
end

return Drafts
