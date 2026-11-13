--!strict
-- A note sent from the card (its text, roster.luau `do_send`) shows under its
-- option at once: the card's field closes and the options stand in, with the
-- note, until omp's list shows it (user, 2026-11-13: "occasionally get a
-- clash if I add, edit fast and save - then get a second prompt, now the
-- note is empty"). Without it the card waited for the list to show omp's
-- note step and then its options; a fast save skips the note step in the
-- list, and the card's field stayed open, emptied by the send's ack.
--
-- `ui.saving` holds one note per pane; the roster's dialog (`agent.dialog`)
-- is the list's with the note set (`with_note`), while omp has not shown it.
-- An answer the card sends for the pane drops it (roster.luau `send_answer`):
-- that answer's own flow takes over from the dialog the card shows.
local C = require("./contracts")
local radar = require("../radar")

local Saving = {}

-- How long after the send's ack the card still shows its note over a list
-- that does not: the list follows the ack within a look or two.
Saving.SETTLE_S = 3

-- The note as the list shows it: one line, clipped as Ask.dialog clips it.
function Saving.line(text: string): string
	return radar.clip(text, C.LIMIT.question)
end

-- `dialog`'s options step with `text` as the note on option `n` (of field
-- `group` of a form's shown tab), or nil when it has no such option.
function Saving.with_note(dialog: C.Dialog, group: number?, n: number, text: string): C.Dialog?
	local live = dialog.live
	if live == nil or live.step ~= "question" then
		return nil
	end
	local shown = table.clone(dialog)
	local copy = table.clone(live)
	if group ~= nil then
		local field = if live.fields ~= nil then live.fields[group] else nil
		if field == nil or field.options[n] == nil then
			return nil
		end
		local fields = table.clone(live.fields :: { C.FormField })
		local changed = table.clone(field)
		local notes = if field.notes ~= nil then table.clone(field.notes) else {}
		notes[tostring(n)] = text
		changed.notes = notes
		fields[group] = changed
		copy.fields = fields
	else
		if dialog.options[n] == nil then
			return nil
		end
		copy.note = { n = n, text = text }
	end
	shown.live = copy;
	(shown :: any).saving = true
	return shown
end

-- Whether the list's `dialog` shows the note `saving` sent.
local function shows(dialog: C.Dialog, saving: C.Saving): boolean
	local live = dialog.live
	if live == nil or live.step ~= "question" then
		return false
	end
	if saving.group ~= nil then
		local field = if live.fields ~= nil then live.fields[saving.group] else nil
		return field ~= nil and field.notes ~= nil and field.notes[tostring(saving.n)] == saving.text
	end
	return live.note ~= nil and live.note.n == saving.n and live.note.text == saving.text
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
		local truth = if agent ~= nil and agent.state == "waiting_input" then agent.dialog else nil
		local live = if truth ~= nil then truth.live else nil
		local late = if held.done_at ~= nil then now - held.done_at >= Saving.SETTLE_S else now - held.at > C.TIME.receipt_timeout_s
		local shown: C.Dialog? = nil
		if agent ~= nil and truth ~= nil and live ~= nil and truth.question == held.question and not late and not shows(truth, held) then
			if live.step == "question" then
				held.base = truth
				shown = Saving.with_note(truth, held.group, held.n, held.text)
			elseif live.step == "note" then
				shown = Saving.with_note(held.base, held.group, held.n, held.text)
			end
		end
		if agent ~= nil and shown ~= nil then
			held.truth = truth
			agent.dialog = shown
		else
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
