--!strict
-- A dialog answered with the keys, as omp's own dialog takes them (user,
-- 2026-11-13: "the same behaviour as a normal response"): ⇥ on a card that
-- shows a dialog puts a cursor on its options; j k ↑ ↓ move it, h l ← → (and
-- ⇥ ⇧⇥) go to the previous or next question, space picks or checks the
-- option under it, and the Return key setting's send key sends. Pure: the
-- roster keeps `ui.ask_keys` and turns a stop into its answer act.
local C = require("./contracts")

local AskKeys = {}

-- One place the cursor stops: an option (`fi` names a form's field), or a
-- field of your own (`other`: Other… of a plain ask; `field`: a form's text
-- field or its choice's own answer).
export type Stop = { kind: "option" | "other" | "field", n: number?, fi: number? }

-- The stops of the dialog's step, top to bottom as the card draws them. The
-- Review and a hidden question have none: their one key is send. Nor does a
-- swipe deck: the card draws omp's deck, which shows no cursor, so its keys
-- are omp's own ← ↑ → ⌫ (lib/route.luau), ⌃1–⌃3 and its buttons.
function AskKeys.stops(dialog: C.Dialog, live: C.Live): { Stop }
	local out: { Stop } = {}
	if live.step ~= "question" or live.deck ~= nil then
		return out
	end
	if live.form then
		for fi, field in (live.fields or {}) :: { C.FormField } do
			for i in field.options do
				local n = if field.at ~= nil then field.at[i] else i
				if field.disabled == nil or not field.disabled[n] then
					table.insert(out, { kind = "option", fi = fi, n = n } :: Stop)
				end
			end
			if field.kind == "text" or field.other then
				table.insert(out, { kind = "field", fi = fi } :: Stop)
			end
		end
		return out
	end
	for n in dialog.options do
		table.insert(out, { kind = "option", n = n } :: Stop)
	end
	if live.other then
		table.insert(out, { kind = "other" } :: Stop)
	end
	return out
end

-- Where the cursor starts on a question: the recommended option, else the
-- first one picked, else the top.
local function start(live: C.Live): number
	if not live.form then
		if live.recommended ~= nil then
			return live.recommended
		end
		for n, on in live.picked do
			if on then
				return n
			end
		end
	end
	return 1
end

-- Whether the card of `agent` takes the dialog keys now.
function AskKeys.active(ui: C.Ui, agent: C.Agent?): boolean
	local held = ui.ask_keys
	return held ~= nil and agent ~= nil and held.pane == agent.pane and agent.dialog ~= nil and C.open_pane(ui) == agent.pane
end

-- A question that is no form, with the call an approval is for.
local function asked(dialog: C.Dialog, live: C.Live): string
	return if live.key ~= nil then dialog.question .. "\n" .. live.key else dialog.question
end

-- What the cursor's stop belongs to: a form's tab by its number, or a form
-- without tabs by its card in omp (the card's copy of a form may word its
-- question otherwise than omp, and a note on it swaps the copy for omp's
-- dialog, whose note step has no fields), else the question, with the call an approval is for.
local function place(dialog: C.Dialog, live: C.Live): string
	if live.form or live.step == "note" then
		return if live.at ~= nil then "tab " .. live.at else "form " .. (if type(dialog.tree) == "table" then tostring((dialog.tree :: any).id) else "")
	end
	return asked(dialog, live)
end

-- The cursor's stop number on the dialog the card shows, or nil when the
-- card does not take the dialog keys or the step has no stops. A new
-- question (the next one, another tab) starts the cursor again.
function AskKeys.at(ui: C.Ui, agent: C.Agent, dialog: C.Dialog, live: C.Live): number?
	if not AskKeys.active(ui, agent) then
		return nil
	end
	local stops = AskKeys.stops(dialog, live)
	if #stops == 0 then
		return nil
	end
	local held = ui.ask_keys :: C.AskKeys
	if held.question ~= place(dialog, live) then
		return math.clamp(start(live), 1, #stops)
	end
	local row = held.row
	if row ~= nil then
		for at, stop in stops do
			if stop.kind == row.kind and stop.n == row.n and stop.fi == row.fi then
				return at
			end
		end
	end
	return math.clamp(held.at, 1, #stops)
end

-- The cursor's place as text: the card, its question and the stop.
function AskKeys.where(ui: C.Ui, agent: C.Agent, dialog: C.Dialog, live: C.Live): string?
	local at = AskKeys.at(ui, agent, dialog, live)
	return if at ~= nil then agent.pane .. ":" .. at .. ":" .. place(dialog, live) else nil
end

local function fingerprint(text: string): string
	local a, b = 5381, 52711
	for i = 1, #text do
		local byte = string.byte(text, i)
		a = (a * 33 + byte) % 2147483647
		b = (b * 131 + byte) % 2147483629
	end
	return string.format("%x-%x", a, b)
end

-- Which question an option or button was drawn for: an approval's call key,
-- else a fingerprint of the question and its options.
function AskKeys.id(dialog: C.Dialog, live: C.Live): string
	return live.key or fingerprint(dialog.question .. "\0" .. table.concat(dialog.options, "\0"))
end

-- The field numbers in a tap belong to this ask, tab and ordered set of
-- fields. Before the card starts its store there is no `dialog.form` yet.
-- Never put the answers in a node key: the path must hold as you type.
function AskKeys.field_id(dialog: C.Dialog, live: C.Live): string
	local parts = { C.ask_id(dialog) or "", dialog.form or "", live.step, tostring(live.at), live.tab or "", dialog.question }
	if live.form then
		for _, field in live.fields or {} do
			table.insert(parts, field.kind)
			table.insert(parts, field.label)
			table.insert(parts, if field.other then "other" else "")
			table.insert(parts, table.concat(field.options, "\0"))
			if field.at ~= nil then table.insert(parts, table.concat(field.at, ",")) end
		end
	else
		table.insert(parts, table.concat(dialog.options, "\0"))
	end
	return "-q" .. fingerprint(table.concat(parts, "\1"))
end

-- Whether the keys were given to a card that now asks something else: another
-- call to approve (or more or less of the same one), or a question that no
-- answer of the card's (`answered`: one is on its way) led to. The caller takes
-- them back, so a key pressed for the old rows never lands on the new ones. A
-- form's tabs are the card's own. A note's step does not say whether its question
-- is a form, so it keeps keys given to either.
function AskKeys.stale(ui: C.Ui, dialog: C.Dialog, answered: boolean): boolean
	local held, live = ui.ask_keys, dialog.live
	return held ~= nil and live ~= nil and (live.key ~= nil or (not live.form and not answered))
		and held.question ~= place(dialog, live) and not (live.step == "note" and held.question == asked(dialog, live))
end

-- The cursor moved by `delta` stops (it stops at the ends), kept for the
-- question shown.
function AskKeys.move(ui: C.Ui, agent: C.Agent, dialog: C.Dialog, live: C.Live, delta: number)
	local at = AskKeys.at(ui, agent, dialog, live)
	if at == nil then
		return
	end
	local stops = AskKeys.stops(dialog, live)
	local to = math.clamp(at + delta, 1, #stops)
	ui.ask_keys = { pane = agent.pane, question = place(dialog, live), at = to, row = stops[to] }
end

-- The keys go to the dialog of `agent`, the cursor at its start.
function AskKeys.focus(ui: C.Ui, agent: C.Agent, dialog: C.Dialog, live: C.Live)
	ui.ask_keys = { pane = agent.pane, question = place(dialog, live), at = start(live) }
end

return AskKeys
