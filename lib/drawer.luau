--!strict
-- What omp's drawer in the open card does (lib/v_drawer.luau draws it): its
-- acts (`drawer-<what>=<pane>[:<n>]`, from roster.luau `perform`), a select on
-- its rows and tabs, a focus on its fields, and after any input, omp's tab to
-- the card's (`Drawer.after`). Each control does the card's own act: a form's
-- answers stay on the card until Submit (lib/form_answers.luau), a plain ask's
-- pick answers at once, Cancel is omp's own (lib/ask.luau `Ask.plan` payload
-- `cancel`: the agent hears that the question was cancelled), and Hide folds
-- the drawer on the card only. A deck of omp's record (lib/questions.luau)
-- keeps its verdicts on the card too, until its Submit.

local C = require("./contracts")
local AskKeys = require("./ask_keys")
local Model = require("./model")
local VDrawer = require("./v_drawer")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Drawer = {}
Drawer.STALE = "Not answered: the agent asks something else now"

-- The roster's functions the drawer's controls call (roster.luau `wire`, after
-- `perform`).
type Hooks = {
	perform: (roster: any, act: string, value: string?, n: number?, key: any?) -> (),
	form_change: (roster: any, agent: any, change: { [string]: any }) -> string?,
	send_answer: (roster: any, agent: any, dialog: any, live: any, payload: { [string]: any }, pick: any?, note: number?) -> boolean,
	make_action: (roster: any, act: string, pane: number?, identity: any, payload: any, quiet: boolean?) -> any?,
	identity: (agent: any) -> any,
	answer_form_field: (roster: any, agent: any, fi: number) -> (),
	open_field: (roster: any, agent: any) -> (),
	-- The card's open form field into the card's answers (roster.luau
	-- `form_text`); false when no form field is open.
	commit: (roster: any, agent: any) -> boolean,
	-- A recorded deck's verdicts changed: the card draws them and the block
	-- saves them.
	verdict: (roster: any) -> (),
	find_agent: (list: any, pane: number?) -> any?,
	notice: (roster: any, text: string) -> (),
	blocked: (roster: any, agent: any) -> (),
}
local hooks: Hooks? = nil

function Drawer.wire(given: Hooks)
	hooks = given
end

local function agent_of(roster: any, pane: number?): C.Agent?
	if hooks == nil or pane == nil then
		return nil
	end
	return (hooks :: Hooks).find_agent(roster.list, pane)
end

-- The question of omp's record (lib/questions.luau) that the card of `agent`
-- draws as `dialog`, or nil: the answer then goes the window's way. The one this
-- roster last took in counts, not the newest of the record, so an answer is
-- always for what the card showed.
function Drawer.asked(roster: any, agent: C.Agent, dialog: C.Dialog?): any?
	local asked = if roster.asked ~= nil then roster.asked[agent.pane] else nil
	return if asked ~= nil and asked.id == C.ask_id(dialog) then asked else nil
end

-- The verdicts on the recorded deck `asked`, while they are the ones that the
-- card shows: another roster can have moved the deck since.
local function verdicts(asked: any, agent: C.Agent, live: C.Live): any?
	local deck = require("./questions").shared():deck(agent.pane)
	return if deck ~= nil and deck.id == asked.id and live.deck ~= nil and live.deck.at == #deck.to + 1 then deck else nil
end

-- What omp's extension takes for `payload`, an answer to the recorded question
-- `asked` other than a form's Submit; nil when it is no answer to it.
function Drawer.answer(asked: any, agent: C.Agent, live: C.Live, payload: { [string]: any }): any?
	if asked.kind == "approval" then
		return if type(payload.pick) == "number" then require("./question_view").approval(asked, payload.pick, tern.sha256) else nil
	elseif payload.cancel == true then
		return "cancel"
	elseif payload.submit == true then
		local deck = verdicts(asked, agent, live)
		return if deck ~= nil then require("./deck_answers").answer(deck, tern.json) else nil
	end
	return nil
end

-- An answer that goes to omp from the host half: the window clears Tern's alert
-- for this wait, as it does when it sends an answer itself. The card counts as
-- read (lib/read.luau), and one that already does has no alert left.
function Drawer.read(roster: any, agent: C.Agent)
	local sent = roster.read.sent[agent.pane]
	if agent.seen or (sent ~= nil and sent.since == agent.since and sent.state == agent.state) then
		return
	end
	if (hooks :: Hooks).make_action(roster, "read", agent.pane, nil, { at = agent.since, state = agent.state }, true) ~= nil then
		roster.read.sent[agent.pane] = { since = agent.since, state = agent.state }
	end
end

-- A field can disappear between the touch and its focus event. Keep typing
-- off the shortcuts without taking the keys from another editor.
function Drawer.missed(roster: any, pane: number)
	local ui = roster.ui
	if ui.editing == nil and not ui.search_open and ui.sheet == nil and ui.page == nil then
		require("./text_leave").typed(roster, pane, tern.now())
	end
end

-- Two taps can come from the draw before the first pick made a store.
-- The store checks the pane's field and option numbers when it reads
-- them. Accept that draw only on the store's copy of that very tab.
local function same_field(roster: any, agent: C.Agent, dialog: C.Dialog, live: C.Live, stamp: string?): boolean
	if stamp == AskKeys.field_id(agent, dialog, live) then return true end
	local store = if dialog.form ~= nil and roster.forms ~= nil then roster.forms[agent.pane] else nil
	local truth = if store ~= nil and store.key == dialog.form then store.truth else nil
	local before = if truth ~= nil then truth.live else nil
	local root = C.ask_id(truth)
	return before ~= nil and before.form == true and live.form == true and live.step == "question" and before.step == live.step
		and before.at == live.at and before.of == live.of and root ~= nil and root == C.ask_id(dialog)
		and stamp == AskKeys.field_id(agent, truth, before)
end

-- Check before committing any open field: even the last render's paths may
-- still name a different question. Only a drawer requires an open card.
function Drawer.current_field(roster: any, pane: number, stamp: string?, drawer: boolean): boolean
	local agent = agent_of(roster, pane)
	if agent == nil or (drawer and not C.card_on_screen(roster.ui, pane)) then return false end
	local dialog, live = Model.live(agent)
	return dialog ~= nil and live ~= nil and (not drawer or not VDrawer.question_folded(roster.ui, pane, dialog, live))
		and same_field(roster, agent, dialog, live, stamp)
end

-- A drawer button and the card's own Go use the same form stamp. Cancel
-- also works on a folded drawer, unlike a tap on a field.
function Drawer.current_button(roster: any, agent: C.Agent, dialog: C.Dialog?, live: C.Live?, drawn: string): boolean
	if dialog ~= nil and live ~= nil and (if live.form then same_field(roster, agent, dialog, live, drawn)
		else drawn == AskKeys.id(dialog, live)) then return true end
	(hooks :: Hooks).notice(roster, Drawer.STALE)
	return false
end

-- omp's drawer keeps typed text where it is: a field of the card's own that is
-- open (a text field, Other's answer, a note), with the keys or not, goes into
-- the card's answers before anything acts on card `pane`. A caller that opens a
-- field passes `any`: another card's field goes too. The field (`key`, `group`)
-- of `pane` stays open. False when its text could not be kept (the answers are
-- on their way, a paste is gone): the caller stops, and the card of another
-- pane's such field opens (`blocked`).
function Drawer.commit_open(roster: any, pane: number, key: string?, group: number?, any: boolean?): boolean
	local held = roster.ui.answer_input
	if held == nil or (held.pane ~= pane and not any) or (held.pane == pane and held.key == key and held.group == group) then
		return true
	end
	local agent = agent_of(roster, held.pane)
	if agent == nil or not Model.form_field_open(roster.ui, agent) then
		return true
	end
	-- No form left to take the text (none can start, or another one): it stays
	-- in its draft, and only its own card stops. A tap that goes on says
	-- nothing: the notice would name no card, and nothing stopped.
	local said = roster.ui.notice
	if not (hooks :: Hooks).commit(roster, agent) then
		if held.pane == pane then
			return false
		end
		roster.ui.notice = said
		return true
	end
	if not Model.form_field_open(roster.ui, agent) then
		return true
	end
	if held.pane ~= pane then
		(hooks :: Hooks).blocked(roster, agent)
	end
	return false
end

-- The dialog the pane shows (a form store's truth, else the list's own).
local function truth(roster: any, agent: C.Agent): (C.Dialog?, C.Live?)
	local store = roster.forms[agent.pane]
	local dialog = if store ~= nil and store.truth ~= nil then store.truth else agent.dialog
	return dialog, if dialog ~= nil then dialog.live else nil
end

-- The row a note goes on (omp's Note notes the highlighted answer): the row the
-- dialog keys' cursor is on, else the row a tap touched last (in whichever
-- field), else the first choice field's pick, else its first row.
local function note_target(ui: C.Ui, agent: C.Agent, dialog: C.Dialog, live: C.Live): (number?, number?)
	local at = AskKeys.at(ui, agent, dialog, live)
	local stop = if at ~= nil then AskKeys.stops(dialog, live)[at] else nil
	if stop ~= nil and stop.kind == "option" then
		return if live.form then stop.fi else nil, stop.n
	end
	local j, row = VDrawer.last_touched(ui, agent.pane)
	if type(row) == "number" then
		local field = if live.form and live.fields ~= nil and j ~= nil then live.fields[j] else nil
		if field == nil or field.disabled == nil or not field.disabled[row] then
			return if live.form then j else nil, row
		end
	end
	if live.form then
		for fi, field in live.fields or {} do
			if field.kind ~= "text" then
				local first: number? = nil
				for i in field.options do
					local n = if field.at ~= nil then field.at[i] else i
					if field.disabled == nil or not field.disabled[n] then
						if field.picked[i] then return fi, n end
						first = first or n
					end
				end
				if first ~= nil then return fi, first end
			end
		end
		return nil, nil
	end
	for n, on in live.picked do
		if on then
			return nil, n
		end
	end
	return nil, 1
end

-- A swipe deck's Undo and Start over (user, 2026-12-09: "restart (forget
-- state) and faster undos"). Each Undo is one answer, and each tap sends at
-- once, without waiting for the one before it to land: the window holds a
-- queued Undo (`after`) until its own read shows omp drew the one before it
-- (lib/ask.luau Ask.NOT_YET), so the undos go as fast as omp draws them,
-- not at the list's one write a second. One Undo per answer, not several
-- events in one: omp 19.4.9 took only the first of three Undo events sent
-- together (sandbox, 2026-12-09).
--
-- `ui.deck_undo[pane]` remembers the queue while the list has not caught up:
-- `next`, the card omp shows once the queued undos land. A tap goes on from
-- there, Start over down to the first card. Verdicts wait for it. A queue
-- begun behind another answer starts on the card the list still shows
-- (`behind`), which the list reads until that answer lands.
local UNDO_HOLD_S = 10 -- a queue the list never caught up with (refused undos) is let go

-- The pane's queued undos, while they are still on their way.
local function undo_queue(roster: any, pane: number, live: C.Live?, ask: string?): { ask: string, next: number, all: boolean?, behind: number?, at: number }?
	local held = roster.ui.deck_undo
	local key = tostring(pane)
	local entry = if held ~= nil then held[key] else nil
	if held == nil or entry == nil then
		return nil
	end
	local deck = if live ~= nil then live.deck else nil
	local agent = agent_of(roster, pane)
	-- On `behind` with the answer still on its way, the list has not moved.
	local waits = deck ~= nil and entry.behind == deck.at and agent ~= nil and Model.answering(roster.ui, agent) ~= nil
	if deck == nil or ask == nil or entry.ask ~= ask or (deck.at <= entry.next and not waits) or os.time() - entry.at > UNDO_HOLD_S then
		held[key] = nil
		return nil
	end
	return entry
end

-- Undo (one card back) or Start over (back to the first card), from where
-- the queue left omp, else from the list's card; while another answer to
-- the deck is on its way, from the card it leads to. Older lists without
-- a root id cannot queue undos.
local function send_undos(roster: any, agent: C.Agent, dialog: C.Dialog, live: C.Live, ask: string?, all: boolean)
	local deck = live.deck :: C.Deck
	if ask == nil then
		if Model.answering(roster.ui, agent) == nil then
			(hooks :: Hooks).send_answer(roster, agent, dialog, live, { undo = true, at = deck.at }, nil)
		end
		return
	end
	local queued = undo_queue(roster, agent.pane, live, ask)
	local behind = queued ~= nil or Model.answering(roster.ui, agent) ~= nil
	local from = if queued ~= nil then queued.next elseif behind then deck.at + 1 else deck.at
	local to = if all then 2 else from
	if from <= 1 or to > from then
		return
	end
	local held = roster.ui.deck_undo or {}
	roster.ui.deck_undo = held
	local key = tostring(agent.pane)
	held[key] = { ask = ask, next = to - 1, all = all or (queued ~= nil and queued.all) or nil,
		behind = if queued ~= nil then queued.behind elseif behind then deck.at else nil, at = os.time() }
	for at = from, to, -1 do
		local payload: { [string]: any } = { undo = true, at = at, ask = ask, after = if behind or at < from then true else nil }
		if not (hooks :: Hooks).send_answer(roster, agent, dialog, live, payload, nil) then
			held[key] = nil
			return
		end
	end
end

-- A question the card's Hide folded is shown, not answered: true. The keys
-- and the dock's hints go through here (roster.luau `ask_focus`, `answer_go`).
function Drawer.unfold(ui: C.Ui, agent: C.Agent, dialog: C.Dialog, live: C.Live): boolean
	if not VDrawer.question_folded(ui, agent.pane, dialog, live) then
		return false
	end
	VDrawer.hide(ui, agent.pane, nil)
	return true
end

-- The drawer's acts. True when `act` is one (handled or moot).
function Drawer.act(roster: any, act: string, value: string?): boolean
	if hooks == nil then
		return false
	end
	local h = hooks :: Hooks
	local pane = tonumber(string.match(value or "", "^(%d+)"))
	local agent = agent_of(roster, pane)
	local typing = act == "drawer-other" or act == "drawer-note"
	if typing and pane ~= nil then
		local bare, stamp = string.match(value or "", "^(.-)(%-q%x+%-%x+)$")
		if stamp ~= nil and not Drawer.current_field(roster, pane, stamp, true) then
			Drawer.missed(roster, pane)
			return true
		end
		value = bare or value
	end
	if agent == nil or pane == nil then
		if typing and pane ~= nil then Drawer.missed(roster, pane) end
		return true
	end
	local dialog, live = Model.live(agent)
	if typing and (dialog == nil or live == nil) then
		Drawer.missed(roster, pane)
		return true
	end
	-- A swipe deck's act names the card on top and the ask it was drawn for
	-- (lib/v_drawer.luau `deck_tail`; no other drawer act has two places):
	-- unless the pane still shows that deck it is dropped, so a stale
	-- Cancel or Submit never reaches the ask that replaced it; another card
	-- refuses it in the window (lib/ask.luau `deck_plan`).
	local ask = C.ask_id(dialog)
	local deck_at, deck_ask = string.match(value or "", "^%d+:(%d+):(.+)$")
	if deck_ask ~= nil and (live == nil or live.deck == nil or ask ~= deck_ask) then
		return true
	end
	-- No window checks the place of a recorded deck's act.
	local asked = Drawer.asked(roster, agent, dialog)
	if asked ~= nil and live ~= nil and live.deck ~= nil and deck_at ~= nil and tonumber(deck_at) ~= live.deck.at then
		return true
	end
	if deck_ask == nil and (act == "drawer-next" or act == "drawer-submit" or act == "drawer-cancel") then
		local drawn = string.match(value or "", "^%d+:(.+)$")
		if drawn ~= nil then
			if not Drawer.current_button(roster, agent, dialog, live, drawn) then return true end
			-- Committing a field can reword the form. The forwarded Go is
			-- now a local action on the tab we just checked.
			if live ~= nil and live.form then value = tostring(pane) end
		end
	end
	local field = tonumber(string.match(value or "", "^%d+:(%d+)$"))
	-- Typed text in the card's open field stays: it goes into the answers
	-- first, as omp's drawer keeps it.
	local kept = Drawer.commit_open(roster, pane, if act == "drawer-other" and field ~= nil then "f" .. field else nil)
	if not kept and act ~= "drawer-hide" and act ~= "drawer-show" and act ~= "drawer-cancel" then
		return true
	end
	dialog, live = Model.live(agent)
	if act == "drawer-hide" then
		local tree = if dialog ~= nil then dialog.tree else nil
		VDrawer.hide(roster.ui, pane, if tree ~= nil then tostring(tree.id) else nil)
		-- The keys answer no question that is hidden.
		if roster.ui.ask_keys ~= nil and roster.ui.ask_keys.pane == pane then
			roster.ui.ask_keys = nil
		end
	elseif act == "drawer-show" then
		VDrawer.hide(roster.ui, pane, nil)
	elseif dialog == nil or live == nil then
		return true
	elseif act == "drawer-cancel" then
		local d, l = truth(roster, agent)
		-- Keep the answers until the window confirms that this ask ended.
		if d ~= nil and l ~= nil and Model.answering(roster.ui, agent) == nil then
			h.send_answer(roster, agent, d, l, { cancel = true, ask = ask, at = tonumber(deck_at) }, nil)
		end
	elseif act == "drawer-other" then
		VDrawer.touch(roster.ui, pane, field or 0, "other")
		if field ~= nil then
			h.answer_form_field(roster, agent, field)
		else
			h.perform(roster, "answer-other", tostring(pane))
		end
	elseif act == "drawer-note" then
		local j, n = note_target(roster.ui, agent, dialog, live)
		if n ~= nil then
			h.perform(roster, "answer-note", if j ~= nil then string.format("%d:%d:%d", pane, j, n) else string.format("%d:%d", pane, n))
		end
	elseif act == "drawer-next" then
		h.perform(roster, "answer-go", value)
		local next_dialog, next_live = Model.live(agent)
		if live.form and next_dialog ~= nil and next_live ~= nil and next_live.step == "question" and next_live.at ~= live.at then
			for fi, field in next_live.fields or {} do
				if field.kind == "text" then
					h.answer_form_field(roster, agent, fi)
					local want, at = VDrawer.wanted_tab(agent)
					if want ~= at then
						-- The stale tab does not have the new editor's node yet.
						roster.drawer_focus = { pane = pane, at = next_live.at, question = next_dialog.question, key = "f" .. fi }
					end
					break
				end
			end
		end
	elseif act == "drawer-enter" then
		-- A tap in the open card's text or deck enters the deck (lib/deck_fill.luau).
		if live.deck ~= nil then
			require("./deck_fill").enter(roster, agent, dialog, live, false)
		end
	elseif asked ~= nil and live.deck ~= nil and (act == "drawer-yes" or act == "drawer-no" or act == "drawer-skip" or act == "drawer-undo" or act == "drawer-restart") then
		-- A recorded deck: the card's own verdicts move, and its Submit sends them.
		if Model.answering(roster.ui, agent) == nil and verdicts(asked, agent, live) ~= nil then
			local reader = require("./questions").shared()
			local moved = if act == "drawer-undo" then reader:undo(pane, asked.id)
				elseif act == "drawer-restart" then reader:restart(pane, asked.id)
				else reader:decide(pane, asked.id, string.sub(act, #"drawer-" + 1))
			require("./deck_fill").enter(roster, agent, dialog, live, moved)
			if moved then
				-- You moved the deck yourself: its next card takes a key at once
				-- (lib/model.luau `call_refusal`).
				if roster.ui.calls ~= nil then roster.ui.calls[tostring(pane)] = nil end
				h.verdict(roster)
			end
		end
	elseif act == "drawer-yes" or act == "drawer-no" or act == "drawer-skip" then
		-- A swipe deck's verdict on its card on top (a button, or the card
		-- swiped): omp's own, at once (lib/ask.luau `deck_plan`). The act
		-- names the card and the ask it was drawn for, so a swipe the list
		-- overtook refuses; and one answer at a time: a second while the
		-- first is on its way (the same question), or while undos are
		-- queued, does nothing. Any act on the deck enters it (lib/deck_fill.luau).
		if live.deck ~= nil then
			require("./deck_fill").enter(roster, agent, dialog, live, true)
		end
		if live.deck ~= nil and Model.answering(roster.ui, agent) == nil and undo_queue(roster, pane, live, ask) == nil then
			local payload: { [string]: any } = { verdict = string.sub(act, #"drawer-" + 1) }
			payload.at, payload.ask = tonumber(deck_at) or live.deck.at, ask
			h.send_answer(roster, agent, dialog, live, payload, nil)
		end
	elseif act == "drawer-undo" or act == "drawer-restart" then
		-- Undo, or Start over (every verdict back), at once (`send_undos`).
		if live.deck ~= nil then
			require("./deck_fill").enter(roster, agent, dialog, live, true)
			send_undos(roster, agent, dialog, live, ask, act == "drawer-restart")
		end
	elseif act == "drawer-submit" then
		if live.deck ~= nil then
			-- A deck's Submit sends the verdicts so far, at any card: not while
			-- undos are on their way, which would leave omp's verdicts unknown.
			if Model.answering(roster.ui, agent) == nil and undo_queue(roster, pane, live, ask) == nil then
				h.send_answer(roster, agent, dialog, live, { submit = true, at = tonumber(deck_at), ask = ask }, nil)
			end
		elseif live.form and live.step == "question" and (live.of or 1) > 1 then
			-- omp's Submit on the last tab: the Review, then its Submit.
			if h.form_change(roster, agent, { go = true }) == "changed" then
				h.form_change(roster, agent, { submit = true })
			end
		else
			h.perform(roster, "answer-go", value)
		end
	elseif act == "drawer-tab" then
		local index = tonumber(string.match(value or "", ":(%d+)$"))
		if index == nil then
			return true
		end
		if live.form then
			local at = if live.step == "review" then (live.of or 1) + 1 else live.at or 1
			local step = if index > at then 1 else -1
			for _ = 1, math.abs(index - at) do
				if h.form_change(roster, agent, { tab = step }) ~= "changed" then
					break
				end
			end
		else
			h.send_answer(roster, agent, dialog, live, { tab_to = index }, nil)
		end
	else
		return false
	end
	return true
end

-- A `select` on the drawer: a row (a pick, a check, Other…) or a tab. True when
-- it was the drawer's.
function Drawer.select(roster: any, ev: any): boolean
	if hooks == nil or type(ev.id) ~= "string" then
		return false
	end
	local h = hooks :: Hooks
	local pane, node, row = VDrawer.target(roster.ui, ev.id, if type(ev.item) == "string" then ev.item else nil)
	if pane == nil or node == nil then
		-- A row or list of options that another question's replaced.
		if string.match(ev.id, "%.opts%.m[%w_]*%-q%x[%x%-]*$") ~= nil then
			if type(ev.item) == "string" and string.match(ev.item, "_other$") then
				local was = tonumber(string.match(ev.id, "%.ask%-(%d+)%.") or string.match(ev.id, "%.a(%d+)%."))
				if was ~= nil then Drawer.missed(roster, was) end
			end
			h.notice(roster, Drawer.STALE)
			return true
		end
		return false
	end
	if node.kind == "tabs" then
		local index = table.find(node.ids or {}, tostring(ev.item))
		if index ~= nil then
			Drawer.act(roster, "drawer-tab", string.format("%d:%d", pane, index))
		end
		return true
	end
	if row == nil then
		return true
	end
	if not Drawer.current_field(roster, pane, string.match(ev.id, "(%-q%x+%-%x+)$"), true) then
		if row.other then Drawer.missed(roster, pane) end
		h.notice(roster, Drawer.STALE)
		return true
	end
	local agent = agent_of(roster, pane)
	if agent == nil then
		return true
	end
	if row.other then
		Drawer.act(roster, "drawer-other", if row.form then string.format("%d:%d", pane, row.field :: number) else tostring(pane))
		return true
	end
	if not Drawer.commit_open(roster, pane) then
		return true
	end
	VDrawer.touch(roster.ui, pane, row.field or 0, row.n :: number)
	if row.form then
		h.perform(roster, "answer-field", string.format("%d:%d:%d", pane, row.field :: number, row.n :: number))
	else
		h.perform(roster, if row.multi then "answer-check" else "answer", string.format("%d:%d", pane, row.n :: number))
	end
	return true
end

-- A focus on one of the drawer's fields: the card's own field opens there, as
-- a tap on the card's own field does (roster.luau `on_focus`). True when it
-- was the drawer's.
function Drawer.focus(roster: any, id: string): boolean
	if hooks == nil then
		return false
	end
	local h = hooks :: Hooks
	local pane, key, group = VDrawer.focus_target(roster.ui, id)
	if pane == nil or key == nil then
		return false
	end
	local agent = agent_of(roster, pane)
	if agent == nil or Model.live(agent) == nil then
		return true
	end
	local ui = roster.ui
	if ui.editing == pane and Model.answer_field(ui, agent) and Model.answer_input_key(ui, agent) == key
		and (string.match(key, "^note") == nil or Model.answer_input_group(ui, agent) == group) then
		return true
	end
	local field = tonumber(string.match(key, "^f(%d+)$"))
	local note = tonumber(string.match(key, "^note(%d+)$"))
	if field ~= nil then
		h.answer_form_field(roster, agent, field)
	elseif note ~= nil and group ~= nil then
		h.perform(roster, "answer-note", string.format("%d:%d:%d", pane, group, note))
	elseif Model.answer_field(ui, agent) then
		h.open_field(roster, agent)
	elseif key == "other" then
		h.perform(roster, "answer-other", tostring(pane))
	elseif note ~= nil then
		h.perform(roster, "answer-note", string.format("%d:%d", pane, note))
	end
	return true
end

-- After any input and each new list: a deck's undo queue the list caught up
-- with goes (`undo_queue`). And the open card's form shows a tab omp
-- does not draw, so omp's tab moves to it (a quiet `answer` record: the card
-- does not wait for it, and a refusal says nothing), and the next read draws
-- that tab. The record goes again at once when omp's dialog changed since it
-- went (one made from an older read is refused), else at most every 3 s.
type Moves = { [number]: { tab: number, at: number, seen: string } }
-- The host VM serves all rosters. A closed roster takes its retry state with it.
local moves: { [any]: Moves } = setmetatable({}, { __mode = "k" }) :: any
function Drawer.after(roster: any)
	-- The open card's conversation is read here, before the draw.
	require("./v_history").tick(roster)
	if hooks == nil then
		return
	end
	local h = hooks :: Hooks
	local queues = roster.ui.deck_undo
	if queues ~= nil then
		local panes: { number } = {}
		for key in queues do
			table.insert(panes, tonumber(key) :: number)
		end
		for _, pane in panes do
			local agent = agent_of(roster, pane)
			local dialog, live = nil :: C.Dialog?, nil :: C.Live?
			if agent ~= nil then
				dialog, live = Model.live(agent)
			end
			undo_queue(roster, pane, live, C.ask_id(dialog))
		end
	end
	local moving: Moves? = moves[roster]
	-- The moves of agents that no longer show a form are over.
	if moving ~= nil then
		for pane in moving do
			local agent = agent_of(roster, pane)
			local live: C.Live? = nil
			if agent ~= nil then
				local _, shown = Model.live(agent)
				live = shown
			end
			if live == nil or live.form ~= true then
				moving[pane] = nil
			end
		end
	end
	local pane = C.open_pane(roster.ui)
	local agent = agent_of(roster, pane)
	if agent == nil or pane == nil then
		roster.drawer_focus = nil
		return
	end
	local dialog, live = Model.live(agent)
	if live == nil or live.form ~= true or Model.answering(roster.ui, agent) ~= nil then
		roster.drawer_focus = nil
		return
	end
	local want, at = VDrawer.wanted_tab(agent)
	local pending = roster.drawer_focus
	if pending ~= nil then
		local ui = roster.ui
		if pending.pane ~= pane or pending.at ~= live.at or dialog == nil or pending.question ~= dialog.question
			or ui.editing ~= pane or Model.answer_input_key(ui, agent) ~= pending.key then
			roster.drawer_focus = nil
		elseif want == at then
			roster.drawer_focus = nil
			h.open_field(roster, agent)
		end
	end
	if want == nil or at == nil or want == at then
		if moving ~= nil then
			moving[pane] = nil
		end
		return
	end
	local d, l = truth(roster, agent)
	if d == nil or l == nil then
		return
	end
	local seen = d.question .. "\1" .. l.step
	local held = if moving ~= nil then moving[pane] else nil
	local now = tern.now()
	if held ~= nil and held.tab == want and held.seen == seen and now - held.at < 3000 then
		return
	end
	local move = { tab = want, at = now, seen = seen }
	if moving ~= nil then
		moving[pane] = move
	else
		moves[roster] = { [pane] = move }
	end
	h.make_action(roster, "answer", pane, h.identity(agent), { tab_to = want, question = d.question, step = l.step })
end

return Drawer
