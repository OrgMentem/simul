--!strict
-- Run with: luau tests/saving.test.luau
-- lib/saving.luau: a note sent from the card on a plain ask shows under its
-- option at once, over lists that do not show it yet, until omp's list does
-- (user, 2026-11-13: a fast save showed the note's field again, empty).
local C = require("../lib/contracts")
local Saving = require("../lib/saving")

local T = require("./helpers/check")
local check = T.check

local function ask(step: C.AskStep, note: { n: number, text: string }?): C.Dialog
	return { question = "Ship?", options = { "Now", "Later" }, live = { step = step, multi = false, picked = { false, false }, other = false, note = note } }
end

local function agent_with(dialog: C.Dialog?): C.Agent
	return { pane = 7, state = "waiting_input", since = 95, turn_started = 90, exact_session = "s1", dialog = dialog } :: any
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
	return if live ~= nil and live.note ~= nil and live.note.n == 2 then live.note.text else nil
end

local base = ask("question")
local line = Saving.line("after\n  lunch")
check("the note is one line, as the list shows it", line == "after lunch", line)
local function held(): C.Ui
	local ui = {} :: any
	Saving.start(ui, agent_with(base), base, 2, line, "r1", 100)
	return ui
end

-- The list still shows the options without the note: the card shows it.
local ui = held()
local agent = agent_with(ask("question"))
Saving.sync(ui, list_of(agent), find, 101)
check("over options without it, the note shows under its option", note_of(agent.dialog) == "after lunch" and (agent.dialog :: any).saving == true)

-- omp's note step shows (the text not saved yet): the options stand in.
agent = agent_with(ask("note"))
Saving.sync(ui, list_of(agent), find, 101)
check("over omp's note step, the options stand in with the note", agent.dialog ~= nil and (agent.dialog :: C.Dialog).live ~= nil
	and ((agent.dialog :: C.Dialog).live :: C.Live).step == "question" and note_of(agent.dialog) == "after lunch")

-- The list shows the note: it goes, and the card shows the list.
local truth = ask("question", { n = 2, text = "after lunch" })
agent = agent_with(truth)
Saving.sync(ui, list_of(agent), find, 102)
check("once the list shows it, the list's dialog shows", agent.dialog == truth and ui.saving == nil)

-- Acked done, but the list never shows it the same way: SETTLE_S after the ack.
ui = held()
Saving.on_ack(ui, nil, find, 7, "r1", "done", 200)
agent = agent_with(ask("question"))
Saving.sync(ui, list_of(agent), find, 200 + Saving.SETTLE_S - 1)
check("just after its ack, the note still shows", note_of(agent.dialog) == "after lunch")
local later = ask("question")
agent = agent_with(later)
Saving.sync(ui, list_of(agent), find, 200 + Saving.SETTLE_S)
check("SETTLE_S after its ack, the list's dialog shows", agent.dialog == later and ui.saving == nil)

-- A refused note: the card shows the list's dialog again.
ui = held()
local before = ask("question")
agent = agent_with(before)
local list = list_of(agent)
Saving.sync(ui, list, find, 101)
Saving.on_ack(ui, list, find, 7, "r1", "refused", 102)
check("a refused note goes, and the list's dialog shows again", agent.dialog == before and ui.saving == nil)

-- Another question: it goes.
ui = held()
local other = ask("question")
other.question = "Merge?"
agent = agent_with(other)
Saving.sync(ui, list_of(agent), find, 101)
check("a list at another question drops it", agent.dialog == other and ui.saving == nil)

for _, step in { "question", "note" } do
	ui = held()
	local changed = ask(step :: C.AskStep)
	changed.options[2] = "Never"
	agent = agent_with(changed)
	Saving.sync(ui, list_of(agent), find, 101)
	check("the same words with another option drop the note over " .. step, agent.dialog == changed and ui.saving == nil)
end

do
	local changed = ask("question")
	changed.options[1] = "Tomorrow"
	ui = {} :: any
	agent = agent_with(changed)
	Saving.start(ui, agent, base, 2, line, "r1", 100)
	check("a different ask before the send also drops the note, even with the same second option", agent.dialog == changed and ui.saving == nil)

	local reordered = ask("question")
	reordered.options = { "Later", "Now" }
	ui = held()
	agent = agent_with(reordered)
	Saving.sync(ui, list_of(agent), find, 101)
	local shown = agent.dialog
	local note = if shown ~= nil and shown.live ~= nil then shown.live.note else nil
	check("a reorder keeps the list's order and puts the note on the same option",
		shown ~= nil and shown.options[1] == "Later" and note ~= nil and note.n == 1 and note.text == line)
	local received = ask("question", { n = 1, text = line })
	received.options = reordered.options
	agent = agent_with(received)
	Saving.sync(ui, list_of(agent), find, 102)
	check("the note settles at the new position", agent.dialog == received and ui.saving == nil)
end

do
	local repeated = ask("question")
	repeated.options = { "Now", "Later", "Later" }
	ui = {} :: any
	Saving.start(ui, agent_with(repeated), repeated, 2, line, "r1", 100)
	local moved = ask("question")
	moved.options = { "Later", "Later", "Now" }
	agent = agent_with(moved)
	Saving.sync(ui, list_of(agent), find, 101)
	check("a reorder with two matching labels cannot move the note to either one", agent.dialog == moved and ui.saving == nil)
end

do
	ui = held()
	local editor = ask("note")
	editor.options = {}
	local live = editor.live :: C.Live
	live.note_for = "Later"
	agent = agent_with(editor)
	Saving.sync(ui, list_of(agent), find, 101)
	check("the note editor can name the option without showing the list", note_of(agent.dialog) == line)
	live.note_for = "Now"
	agent = agent_with(editor)
	Saving.sync(ui, list_of(agent), find, 102)
	check("another option's editor stays visible", agent.dialog == editor and ui.saving == nil)
end

for _, field in { "since", "turn_started", "exact_session" } do
	ui = held()
	local same = ask("question")
	agent = agent_with(same);
	(agent :: any)[field] = if field == "exact_session" then "s2" else 99
	Saving.sync(ui, list_of(agent), find, 101)
	check("a new " .. field .. " drops the note on an otherwise identical ask", agent.dialog == same and ui.saving == nil)
end

-- An answer that follows keeps what the card shows (roster.luau send_answer).
ui = held()
agent = agent_with(ask("question"))
list = list_of(agent)
Saving.sync(ui, list, find, 101)
local shown = agent.dialog
Saving.drop(ui, list, find, 7, true)
check("an answer after it keeps the note shown, for its own flow", agent.dialog == shown and ui.saving == nil)

check("an option the dialog lacks gives nothing", Saving.with_note(base, 5, "x") == nil)

T.done()
