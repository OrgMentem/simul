--!strict
-- What a field held when its typing ended and Simul could not save it (a
-- value that names nothing, a full outbox; a field saves when its typing
-- ends: lib/v_sheets.luau `leave`). Opening the same field for the same
-- target shows it again, caret at the end, with its error. Quick actions can
-- have several edits for the same field; the block saves them with its view.
-- Other fields keep one draft per key in memory. Reply drafts are another
-- thing (`ui.drafts`, by pane).
--
-- Callers: lib/model_pick.luau, lib/v_sheets.luau (`leave`), lib/v_quick.luau
-- (`other_quick`), roster.luau (`begin_quick`, `qa-draft`).
local C = require("./contracts")
local Drafts = {}

local store: { [any]: { [string]: any } } = setmetatable({}, { __mode = "k" }) :: any
local quick: { [any]: { any } } = setmetatable({}, { __mode = "k" }) :: any
local PREFIX = "settings:quick:"

-- Keep submission order, not receipt order. An outstanding save reserves
-- its place, but reopening the editor takes only drafts, newest first.
local function keep(owner: any, entry: any)
	local entries = quick[owner] or {}
	quick[owner] = entries
	table.insert(entries, 1, entry)
	-- Two drafts per possible field in total, plus the one outstanding save.
	if #entries > 2 * (C.LIMIT.actions + 1) + 1 then
		table.remove(entries, if entries[#entries].id then #entries - 1 else #entries)
	end
end

-- Whether a quick draft holds these texts, states (a set) and mode.
local function same(draft: any, label: string, prompt: string, when: any, mode: string?): boolean
	if draft.label ~= label or draft.prompt ~= prompt or draft.mode ~= mode then return false end
	for state, on in when do
		if on and not draft.when[state] then return false end
	end
	for state, on in draft.when do
		if on and not when[state] then return false end
	end
	return true
end

-- Keeps `value` under `key`; nil forgets it. `from`: the quick action's key
-- when its editor opened. If another window changed the action since, its
-- other drafts move to `key` too.
function Drafts.put(owner: any, key: string, value: any, from: string?)
	if string.sub(key, 1, #PREFIX) == PREFIX then
		local entries = quick[owner]
		if entries then
			if from ~= nil and from ~= key then
				for _, entry in entries do
					if not entry.id and entry.key == from then entry.key = key end
				end
			end
			for i = #entries, 1, -1 do
				local entry = entries[i]
				if not entry.id and entry.key == key and (value == nil
					or same(entry.draft, value.label, value.prompt, value.when, value.mode)) then
					table.remove(entries, i)
				end
			end
		end
		if value ~= nil then keep(owner, { key = key, draft = value }) end
		return
	end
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
	local entries = quick[owner]
	if entries then
		for i, entry in entries do
			if not entry.id and entry.key == key then
				table.remove(entries, i)
				return entry.draft
			end
		end
	end
	local drafts = store[owner]
	if drafts == nil then return nil end
	local value = drafts[key]
	drafts[key] = nil
	return value
end

-- Whether `owner` (nil: none) has a draft.
function Drafts.holds(owner: any): boolean
	local drafts = if owner ~= nil then store[owner] else nil
	return (drafts ~= nil and next(drafts) ~= nil) or (quick[owner] ~= nil and #quick[owner] > 0)
end

function Drafts.quick_entries(owner: any): { any }?
	local entries = quick[owner]
	return if entries and #entries > 0 then entries else nil
end

function Drafts.restore_quick(owner: any, entries: any)
	if type(entries) == "table" then quick[owner] = entries end
end

-- A quick action's key: all it holds, so a draft follows its action when the
-- list moves; `new` for the one the last row starts.
function Drafts.quick_key(a: { label: string, prompt: string, when: { string }, mode: string? }?): string
	return PREFIX .. (if a ~= nil then a.label .. "\0" .. a.prompt .. "\0" .. table.concat(a.when, ",") .. "\0" .. (a.mode or "") else "new")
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

-- The oldest draft of the action open in `edit` that differs from what the
-- editor holds, by its place in the list.
local function other(owner: any, edit: any): number?
	local entries = quick[owner]
	if entries == nil or #entries == 0 then return nil end
	local key = Drafts.quick_key(edit.was)
	for i = #entries, 1, -1 do
		local entry = entries[i]
		if not entry.id and entry.key == key
			and not same(entry.draft, edit.label.text, edit.prompt.text, edit.when, edit.mode) then
			return i
		end
	end
	return nil
end

function Drafts.other_quick(owner: any, edit: any): boolean
	return other(owner, edit) ~= nil
end

-- Whether `edit` holds only what its action does (a new one: no text).
local function untouched(edit: any): boolean
	local was = edit.was
	if was == nil then return edit.label.text == "" and edit.prompt.text == "" end
	if edit.label.text ~= was.label or edit.prompt.text ~= was.prompt or (edit.mode == "after") ~= (was.mode == "after") then return false end
	local count = 0
	for _, state in was.when do
		if not edit.when[state] then return false end
		count += 1
	end
	for _, on in edit.when do
		if on then count -= 1 end
	end
	return count == 0
end

-- Takes the draft that `other_quick` found and keeps the editor's typing in
-- its stead, so repeated calls go through every version. Saves nothing.
function Drafts.next_quick(owner: any, edit: any, why: string?): any
	local at = other(owner, edit)
	if at == nil then return nil end
	-- Out first: a full list must not drop it for the one that goes in.
	local draft = table.remove(quick[owner], at).draft
	if not untouched(edit) then
		Drafts.put(owner, Drafts.quick_key(edit.was), {
			label = edit.label.text, prompt = edit.prompt.text, when = table.clone(edit.when), mode = edit.mode, error = why,
		})
	end
	return draft
end

function Drafts.pending(owner: any): any
	local entries = quick[owner]
	if entries then
		for _, entry in entries do
			if entry.id then return entry end
		end
	end
	return nil
end

local function copies(actions: { any }, sent: any): number
	local key, count = Drafts.quick_key(sent), 0
	for _, a in actions do
		if Drafts.quick_key(a) == key then count += 1 end
	end
	return count
end

-- The last successful deletion (or reset), plus later operations awaiting an
-- answer. Receipts can arrive out of order. Undo is itself an operation:
-- a refusal exposes the previous entry again, not a second copy of its action.
local function show_undo(sheet: any)
	local history = sheet.qa_history
	local last = history[#history]
	sheet.removed, sheet.reset = if last then last.removed else nil, if last then last.reset else nil
	if not last or not last.id then sheet.qa_history = nil end
end

function Drafts.submitted(owner: any, id: string, actions: { any }, typed: any, change: any)
	if typed then
		keep(owner, {
			id = id, sent = typed.sent, was = typed.was, count = copies(actions, typed.sent),
			draft = { label = typed.label, prompt = typed.prompt, when = typed.when, mode = typed.mode },
		})
	end
	if change then
		local sheet = owner.sheet
		if not sheet.qa_history then
			sheet.qa_history = {}
			if sheet.removed or sheet.reset then
				table.insert(sheet.qa_history, { removed = sheet.removed, reset = sheet.reset })
			end
		end
		change.id, change.expected = id, C.built_on("actions", actions)
		table.insert(sheet.qa_history, change)
		show_undo(sheet)
	end
end

-- With no receipt (reload or expiry), check the stored result. Counting
-- identical actions distinguishes an added duplicate from one already there.
function Drafts.finish(owner: any, id: string, actions: { any }, done: boolean?, why: string): boolean
	local sheet = owner.sheet
	if sheet and sheet.qa_history then
		local history = sheet.qa_history
		for i, change in history do
			if change.id ~= id then continue end
			if done or (done == nil and C.built_on("actions", actions) == change.expected) then
				change.id, change.expected = nil, nil
				for _ = 1, i - 1 do table.remove(history, 1) end
			else
				table.remove(history, i)
			end
			show_undo(sheet)
			break
		end
	end
	local typed = Drafts.pending(owner)
	if not typed or typed.id ~= id then return false end
	local saved = done or (done == nil and copies(actions, typed.sent) >= typed.count)
	local was = if saved then typed.sent else Drafts.quick_target(actions, typed.was)
	local key = Drafts.quick_key(was)
	local from = Drafts.quick_key(if saved then typed.was else typed.sent)
	local edit = if sheet and sheet.field == "quick" then sheet.edit else nil
	local draft = typed.draft
	local discard = saved
	if not saved and edit and edit.was and Drafts.quick_key(edit.was) == from then
		edit.was, sheet.qa_error = was, why
		discard = same(draft, edit.label.text, edit.prompt.text, edit.when, edit.mode)
	end
	local entries = quick[owner]
	local index = 0
	for i, entry in entries do
		if entry == typed then
			index = i
			continue
		end
		-- A successful edit renames the target of older drafts. A refusal
		-- moves only typing on the optimistic action, never its older twin.
		if entry.key == from and (if saved then typed.was ~= nil else index == 0) then entry.key = key end
		if index == 0 and entry.key == key and same(entry.draft, draft.label, draft.prompt, draft.when, draft.mode) then
			discard = true
		end
	end
	if discard then
		table.remove(entries, index)
	else
		typed.id, typed.was, typed.sent, typed.count = nil, nil, nil, nil
		typed.key, draft.error = key, why
	end
	return not saved
end

function Drafts.reload(owner: any, actions: { any }, acks: any): boolean
	local function settle(id: string): boolean
		local ack = acks[id]
		local status = if type(ack) == "table" then ack.status else nil
		local done = if status == "done" then true elseif status == "refused" or status == "failed" then false else nil
		return Drafts.finish(owner, id, actions, done, "Simul reloaded. Check the quick action before saving again")
	end
	local sheet = owner.sheet
	while sheet and sheet.qa_history do
		local history = sheet.qa_history
		settle(history[#history].id)
	end
	local typed = Drafts.pending(owner)
	return typed ~= nil and settle(typed.id)
end

return Drafts
