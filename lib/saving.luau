--!strict
-- A note sent from the card on a plain ask (its text, roster.luau `do_send`)
-- shows under its option at once: the card's field closes and the options
-- stand in, with the note, until omp's list shows it (user, 2026-11-13:
-- "occasionally get a clash if I add, edit fast and save - then get a second
-- prompt, now the note is empty"). Without it the card waited for the list
-- to show omp's note step and then its options; a fast save skips the note
-- step in the list, and the card's field stayed open, emptied by the send's
-- ack. A form's notes stay in the card's own answers (lib/form_answers.luau).
--
-- `ui.saving` holds one note per pane; the roster's dialog (`agent.dialog`)
-- is the list's with the note set (`with_note`), while omp has not shown it.
-- An answer the card sends for the pane drops it (roster.luau `send_answer`):
-- that answer's own flow takes over from the dialog the card shows.
local C = require("./contracts")
local simul = require("./simul")

local Saving = {}

-- How long after the send's ack the card still shows its note over a list
-- that does not: the list follows the ack within a look or two.
Saving.SETTLE_S = 3

-- The note as the list shows it: one line, clipped as Ask.dialog clips it.
function Saving.line(text: string): string
	return simul.clip(text, C.LIMIT.question)
end

-- `dialog`'s options step with `text` as the question's note, on option `n`
-- (omp keeps one note per question), or nil when it has no such option.
function Saving.with_note(dialog: C.Dialog, n: number, text: string): C.Dialog?
	local live = dialog.live
	if live == nil or live.step ~= "question" or dialog.options[n] == nil then
		return nil
	end
	local shown = table.clone(dialog)
	local copy = table.clone(live)
	copy.note = { n = n, text = text }
	shown.live = copy;
	(shown :: any).saving = true
	return shown
end

-- A reordered list must still have exactly the same options. Only a unique
-- label can tell us where the note went when the order changed.
local function option(before: { string }, after: { string }, n: number): number?
	if #before ~= #after or before[n] == nil then return nil end
	for i, label in before do
		if after[i] ~= label then
			local counts: { [string]: number } = {}
			for _, word in before do counts[word] = (counts[word] or 0) + 1 end
			if counts[before[n]] ~= 1 then return nil end
			for _, word in after do
				if (counts[word] or 0) == 0 then return nil end
				counts[word] -= 1
			end
			return table.find(after, before[n])
		end
	end
	return n
end

-- Use the options the note field opened on, including on the first draw:
-- the list can change before the send as well as while it waits for an ack.
local function show(held: C.Saving, agent: C.Agent): boolean
	local base, truth = held.base, agent.dialog
	local before, live = base.live, if truth ~= nil then truth.live else nil
	if agent.state ~= "waiting_input" or agent.since ~= held.since or agent.turn_started ~= held.turn_started
		or (agent.exact_session or agent.omp_session) ~= held.session or truth == nil or live == nil or before == nil
		or truth.question ~= base.question or live.key ~= before.key or truth.form ~= base.form
		or (truth.tree and truth.tree.id) ~= (base.tree and base.tree.id) then
		return false
	end
	if live.step == "question" then
		if live.form or live.bare or live.deck ~= nil or live.multi ~= before.multi or live.other ~= before.other
			or live.at ~= before.at or live.of ~= before.of or live.tab ~= before.tab or live.more ~= before.more or truth.more ~= base.more then
			return false
		end
		local n = option(base.options, truth.options, held.n)
		if n == nil or (live.note ~= nil and live.note.n == n and live.note.text == held.text) then return false end
		held.base, held.n = truth, n
	elseif live.step == "note" then
		-- The note editor can name its option without listing any options.
		if live.note_for ~= nil and live.note_for ~= base.options[held.n] then return false end
		if #truth.options == 0 then
			if live.note_for == nil then return false end
		elseif option(base.options, truth.options, held.n) == nil then
			return false
		end
	else
		return false
	end
	local shown = Saving.with_note(held.base, held.n, held.text)
	if shown == nil then return false end
	held.truth, agent.dialog = truth, shown
	return true
end

function Saving.start(ui: C.Ui, agent: C.Agent, base: C.Dialog, n: number, text: string, id: string, now: number)
	local held: C.Saving = {
		id = id, session = agent.exact_session or agent.omp_session, since = agent.since, turn_started = agent.turn_started,
		base = base, n = n, text = Saving.line(text), at = now,
	}
	if show(held, agent) then
		local saving = ui.saving or {}
		saving[tostring(agent.pane)] = held
		ui.saving = saving
	end
end

-- The roster's dialog for a new list: each note still on its way stands in
-- over the list's dialog of its pane (its options with the note; while omp's
-- note step shows, the last options the list showed). A note goes once the
-- list shows it, the pane asks something else, its ack refused it (`on_ack`),
-- or SETTLE_S after its ack (C.TIME.receipt_timeout_s with no ack).
function Saving.sync(ui: C.Ui, list: C.List, find: (C.List?, number?) -> C.Agent?, now: number)
	local saving = ui.saving
	if saving == nil then
		return
	end
	for key, held in table.clone(saving) do
		local agent = find(list, tonumber(key))
		local late = if held.done_at ~= nil then now - held.done_at >= Saving.SETTLE_S else now - held.at > C.TIME.receipt_timeout_s
		if agent == nil or late or not show(held, agent) then
			saving[key] = nil
		end
	end
	if next(saving) == nil then
		ui.saving = nil
	end
end

-- The ack of the note's send (record `id` for `pane`): done starts SETTLE_S;
-- anything else drops the note, and the card shows the list's dialog again.
function Saving.on_ack(ui: C.Ui, list: C.List?, find: (C.List?, number?) -> C.Agent?, pane: number?, id: string, status: string, now: number)
	local key = if pane ~= nil then tostring(pane) else nil
	local held = if ui.saving ~= nil and key ~= nil then (ui.saving :: { [string]: C.Saving })[key] else nil
	if held == nil or held.id ~= id or key == nil then
		return
	end
	if status == "done" then
		held.done_at = now
		return
	end
	Saving.drop(ui, list, find, pane)
end

-- Drops the note of `pane`. The card shows the list's dialog again (a
-- refused note); with `keep`, what it shows stays for the answer that
-- follows (roster.luau `send_answer`).
function Saving.drop(ui: C.Ui, list: C.List?, find: (C.List?, number?) -> C.Agent?, pane: number?, keep: boolean?)
	local key = if pane ~= nil then tostring(pane) else nil
	local saving = ui.saving
	local held = if saving ~= nil and key ~= nil then saving[key] else nil
	if held == nil or saving == nil or key == nil then
		return
	end
	saving[key] = nil
	if next(saving) == nil then
		ui.saving = nil
	end
	local agent = find(list, pane)
	if keep ~= true and agent ~= nil and agent.dialog ~= nil and (agent.dialog :: any).saving == true and held.truth ~= nil then
		agent.dialog = held.truth
	end
end

return Saving
