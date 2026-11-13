--!strict
-- Run with: luau tests/saving.test.luau
-- lib/saving.luau: a note sent from the card shows under its option at once,
-- over lists that do not show it yet, until omp's list does (user,
-- 2026-11-13: a fast save showed the note's field again, empty).
local C = require("../lib/contracts")
local Saving = require("../lib/saving")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function form(step: C.AskStep, notes: { [string]: string }?): C.Dialog
	local live: C.Live = { step = step, multi = false, picked = {}, other = false, form = if step == "question" then true else nil }
	if step == "question" then
		live.fields = { { label = "Channel", kind = "one", options = { "Beta", "Stable" }, picked = { false, true }, other = false, open = false, notes = notes } }
	end
	return { question = "Plan. Channel", options = {}, live = live }
end

local function agent_with(dialog: C.Dialog?): C.Agent
	return { pane = 7, state = "waiting_input", dialog = dialog } :: any
end

local function list_of(agent: C.Agent): C.List
	return { agents = { agent } } :: any
end

local function find(list: C.List?, pane: number?): C.Agent?
	for _, agent in (if list ~= nil then list.agents else {}) do
		if agent.pane == pane then
			return agent
		end
	end
	return nil
end

local function note_of(dialog: C.Dialog?): string?
	local live = if dialog ~= nil then dialog.live else nil
	local field = if live ~= nil and live.fields ~= nil then live.fields[1] else nil
	return if field ~= nil and field.notes ~= nil then field.notes["2"] else nil
end

local base = form("question")
local line = Saving.line("only\n  on arm")
check("the note is one line, as the list shows it", line == "only on arm", line)
local function held(): C.Ui
	return { saving = { ["7"] = { id = "r1", question = base.question, n = 2, group = 1, text = line, base = base, at = 100 } } } :: any
end

-- The list still shows the options without the note: the card shows it.
local ui = held()
local agent = agent_with(form("question"))
Saving.sync(ui, list_of(agent), find, 101)
check("over options without it, the note shows under its option", note_of(agent.dialog) == "only on arm" and (agent.dialog :: any).saving == true)

-- omp's note step shows (the text not saved yet): the options stand in.
agent = agent_with(form("note"))
Saving.sync(ui, list_of(agent), find, 101)
check("over omp's note step, the options stand in with the note", agent.dialog ~= nil and (agent.dialog :: C.Dialog).live ~= nil
	and ((agent.dialog :: C.Dialog).live :: C.Live).step == "question" and note_of(agent.dialog) == "only on arm")

-- The list shows the note: it goes, and the card shows the list.
local truth = form("question", { ["2"] = "only on arm" })
agent = agent_with(truth)
Saving.sync(ui, list_of(agent), find, 102)
check("once the list shows it, the list's dialog shows", agent.dialog == truth and ui.saving == nil)

-- Acked done, but the list never shows it the same way: SETTLE_S after the ack.
ui = held()
Saving.on_ack(ui, nil, find, 7, "r1", "done", 200)
agent = agent_with(form("question"))
Saving.sync(ui, list_of(agent), find, 200 + Saving.SETTLE_S - 1)
check("just after its ack, the note still shows", note_of(agent.dialog) == "only on arm")
local later = form("question")
agent = agent_with(later)
Saving.sync(ui, list_of(agent), find, 200 + Saving.SETTLE_S)
check("SETTLE_S after its ack, the list's dialog shows", agent.dialog == later and ui.saving == nil)

-- A refused note: the card shows the list's dialog again.
ui = held()
local before = form("question")
agent = agent_with(before)
local list = list_of(agent)
Saving.sync(ui, list, find, 101)
Saving.on_ack(ui, list, find, 7, "r1", "refused", 102)
check("a refused note goes, and the list's dialog shows again", agent.dialog == before and ui.saving == nil)

-- Another question, or a pane that asks nothing: it goes.
ui = held()
local other = form("question")
other.question = "Plan. Targets"
agent = agent_with(other)
Saving.sync(ui, list_of(agent), find, 101)
check("a list at another question drops it", agent.dialog == other and ui.saving == nil)

-- An answer that follows keeps what the card shows (roster.luau send_answer).
ui = held()
agent = agent_with(form("question"))
list = list_of(agent)
Saving.sync(ui, list, find, 101)
local shown = agent.dialog
Saving.drop(ui, list, find, 7, true)
check("an answer after it keeps the note shown, for its own flow", agent.dialog == shown and ui.saving == nil)

-- A plain ask: one note per question.
local plain: C.Dialog = { question = "Ship?", options = { "Now", "Later" }, live = { step = "question", multi = false, picked = { false, false }, other = false } }
local noted = Saving.with_note(plain, nil, 2, "after lunch")
check("a plain ask's note is the question's note on that option", noted ~= nil and noted.live ~= nil and (noted.live :: C.Live).note ~= nil
	and ((noted.live :: C.Live).note :: any).n == 2 and plain.live ~= nil and (plain.live :: C.Live).note == nil)
check("an option the dialog lacks gives nothing", Saving.with_note(plain, nil, 5, "x") == nil and Saving.with_note(base, 1, 9, "x") == nil)

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
