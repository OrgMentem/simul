--!strict
-- What omp's drawer in the open card does (lib/v_drawer.luau draws it): its
-- acts (`drawer-<what>=<pane>[:<n>]`, from roster.luau `perform`), a select on
-- its rows and tabs, a focus on its fields, and after any input, omp's tab to
-- the card's (`Drawer.after`). Each control does the card's own act: a form's
-- answers stay on the card until Submit (lib/form_answers.luau), a plain ask's
-- pick answers at once, Cancel is omp's own (lib/ask.luau `Ask.plan` payload
-- `cancel`: the agent hears that the question was cancelled), and Hide folds
-- the drawer on the card only.

local C = require("./contracts")
local AskKeys = require("./ask_keys")
local Model = require("./model")
local VDrawer = require("./v_drawer")

local Drawer = {}

-- The roster's functions the drawer's controls call (roster.luau `wire`, after
-- `perform`).
type Hooks = {
	perform: (roster: any, act: string, value: string?, n: number?, key: any?) -> (),
	form_change: (roster: any, agent: any, change: { [string]: any }) -> string?,
	send_answer: (roster: any, agent: any, dialog: any, live: any, payload: { [string]: any }, pick: any?, note: number?) -> boolean,
	make_action: (roster: any, act: string, pane: number?, identity: any, payload: any) -> any?,
	identity: (agent: any) -> any,
	answer_form_field: (roster: any, agent: any, fi: number) -> (),
	open_field: (roster: any, agent: any) -> (),
	-- The card's open form field into the card's answers (roster.luau
	-- `form_text`); false when no form field is open.
	commit: (roster: any, agent: any) -> boolean,
	find_agent: (list: any, pane: number?) -> any?,
	drop_form: (roster: any, pane: number, agent: any?) -> (),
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

-- omp's drawer keeps typed text where it is: a field of the card's own that is
-- open (a text field, Other's answer, a note) goes into the card's answers
-- before anything else the drawer does, except going on in that same field.
local function commit_open(roster: any, agent: C.Agent, keep: string?)
	local ui = roster.ui
	if hooks == nil or ui.editing ~= agent.pane or not Model.answer_field(ui, agent) then
		return
	end
	if keep ~= nil and Model.answer_input_key(ui, agent) == keep then
		return
	end
	(hooks :: Hooks).commit(roster, agent)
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
	-- omp 19's card: only its open field shows rows, so the note goes there,
	-- on the row a tap touched in it, else its pick, else its first row.
	local open = if live.all == true then VDrawer.opened(ui, agent.pane) else nil
	local shown = if open ~= nil and live.fields ~= nil then live.fields[open] else nil
	if open ~= nil and shown ~= nil and shown.kind ~= "text" then
		local row = VDrawer.touched(ui, agent.pane, open)
		if type(row) == "number" then
			return open, row
		end
		for n, on in shown.picked do
			if on then
				return open, n
			end
		end
		return open, 1
	end
	local at = AskKeys.at(ui, agent, dialog, live)
	local stop = if at ~= nil then AskKeys.stops(dialog, live)[at] else nil
	if stop ~= nil and stop.kind == "option" then
		return if live.form then stop.fi else nil, stop.n
	end
	local j, row = VDrawer.last_touched(ui, agent.pane)
	if type(row) == "number" then
		return if live.form then j else nil, row
	end
	if live.form then
		for fi, field in live.fields or {} do
			if field.kind ~= "text" then
				for n, on in field.picked do
					if on then
						return fi, n
					end
				end
				return fi, 1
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

-- The drawer's acts. True when `act` is one (handled or moot).
function Drawer.act(roster: any, act: string, value: string?): boolean
	if hooks == nil then
		return false
	end
	local h = hooks :: Hooks
	local pane = tonumber(string.match(value or "", "^(%d+)"))
	local agent = agent_of(roster, pane)
	if agent == nil or pane == nil then
		return true
	end
	local field = tonumber(string.match(value or "", "^%d+:(%d+)$"))
	-- Typed text in the card's open field stays: it goes into the answers
	-- first, as omp's drawer keeps it.
	commit_open(roster, agent, if act == "drawer-other" and field ~= nil then "f" .. field else nil)
	local dialog, live = Model.live(agent)
	if act == "drawer-hide" then
		local tree = if dialog ~= nil then dialog.tree else nil
		VDrawer.hide(roster.ui, pane, if tree ~= nil then tostring(tree.id) else nil)
	elseif act == "drawer-show" then
		VDrawer.hide(roster.ui, pane, nil)
	elseif dialog == nil or live == nil then
		return true
	elseif act == "drawer-open" then
		-- omp 19's card: a folded field opens in the card only.
		local tree = dialog.tree
		if field ~= nil and tree ~= nil then
			VDrawer.open(roster.ui, pane, field, tostring(tree.id))
		end
	elseif act == "drawer-pick" then
		-- A folded field's pill: the pick or check goes into the card's
		-- answers, as a tap on its row does, and the field stays folded.
		local j, n = string.match(value or "", "^%d+:(%d+):(%d+)$")
		if j ~= nil and n ~= nil then
			VDrawer.touch(roster.ui, pane, tonumber(j) :: number, tonumber(n) :: number)
			h.perform(roster, "answer-field", value)
		end
	elseif act == "drawer-cancel" then
		local d, l = truth(roster, agent)
		if d ~= nil and l ~= nil and h.send_answer(roster, agent, d, l, { cancel = true }, nil) then
			h.drop_form(roster, pane, agent)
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
		h.perform(roster, "answer-go", tostring(pane))
	elseif act == "drawer-submit" then
		if live.form and live.step == "question" and (live.of or 1) > 1 then
			-- omp's Submit on the last tab: the Review, then its Submit.
			if h.form_change(roster, agent, { go = true }) == "changed" then
				h.form_change(roster, agent, { submit = true })
			end
		else
			h.perform(roster, "answer-go", tostring(pane))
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
	local agent = agent_of(roster, pane)
	if agent == nil then
		return true
	end
	if row.other then
		Drawer.act(roster, "drawer-other", if row.form then string.format("%d:%d", pane, row.field :: number) else tostring(pane))
		return true
	end
	commit_open(roster, agent, nil)
	VDrawer.touch(roster.ui, pane, row.field or 0, row.n :: number)
	if row.form then
		local j, n = row.field :: number, row.n :: number
		h.perform(roster, "answer-field", string.format("%d:%d:%d", pane, j, n))
		-- omp 19's card: a pick in its open one-answer field opens the next
		-- field (VDrawer.advance); a check, a refused pick or the 18.22
		-- drawer's form stays.
		local dialog, live = Model.live(agent)
		local fields = if live ~= nil and live.all == true and live.step == "question" then live.fields else nil
		local field = if fields ~= nil then fields[j] else nil
		if not row.multi and dialog ~= nil and dialog.tree ~= nil and field ~= nil and field.picked[n] == true and VDrawer.opened(roster.ui, pane) == j then
			VDrawer.advance(roster.ui, pane, fields :: { C.FormField }, j, tostring(dialog.tree.id))
		end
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
	if agent == nil then
		return true
	end
	local ui = roster.ui
	if ui.editing == pane and Model.answer_field(ui, agent) and Model.answer_input_key(ui, agent) == key then
		return true
	end
	local field = tonumber(string.match(key, "^f(%d+)$"))
	local note = tonumber(string.match(key, "^note(%d+)$"))
	-- A field of the form that is open elsewhere keeps its text first.
	if field ~= nil or (note ~= nil and group ~= nil) then
		commit_open(roster, agent, key)
	end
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

-- After any input and each new list: the open card's form shows a tab omp
-- does not draw, so omp's tab moves to it (a quiet `answer` record: the card
-- does not wait for it, and a refusal says nothing), and the next read draws
-- that tab. The record goes again at once when omp's dialog changed since it
-- went (one made from an older read is refused), else at most every 3 s.
local moving: { [number]: { tab: number, at: number, seen: string } } = {}
function Drawer.after(roster: any)
	if hooks == nil then
		return
	end
	local h = hooks :: Hooks
	-- The moves of agents that no longer show a form are over.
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
	local pane = C.open_pane(roster.ui)
	local agent = agent_of(roster, pane)
	if agent == nil or pane == nil then
		return
	end
	local _, live = Model.live(agent)
	if live == nil or live.form ~= true or Model.answering(roster.ui, agent) ~= nil then
		return
	end
	local want, at = VDrawer.wanted_tab(agent)
	if want == nil or at == nil or want == at then
		moving[pane] = nil
		return
	end
	local d, l = truth(roster, agent)
	if d == nil or l == nil then
		return
	end
	local seen = d.question .. "\1" .. l.step
	local held = moving[pane]
	if held ~= nil and held.tab == want and held.seen == seen and tern.now() - held.at < 3000 then
		return
	end
	moving[pane] = { tab = want, at = tern.now(), seen = seen }
	h.make_action(roster, "answer", pane, h.identity(agent), { tab_to = want, question = d.question, step = l.step })
end

return Drawer
