--!strict
-- The text fields of a card, each with a draft of its own. The agent's reply
-- is `ui.drafts`; a question's field (a form's text field, Other…, a note,
-- omp's own field) has one draft for each pane, question and field
-- (`ui.fields`). So what goes into the reply (omp's guess, a rewound prompt, a
-- command that failed, a message taken back, an image saved late) never
-- reaches an answer, and an answer never turns into a reply: when its question
-- ends, what you typed waits in a row above the reply field.
-- A console's answer is typed in the reply field, for that console only by its
-- text (Reply.bind_console).
local C = require("./contracts")
local Model = require("./model")
local Reply = require("./reply")

local Field = {}

-- The question's field the card of `agent` offers now, as its key in
-- `ui.fields`; nil for the reply field.
function Field.key(ui: C.Ui, agent: C.Agent): (string?, C.Asked?)
	local dialog, live = Model.live(agent)
	if dialog == nil or live == nil or live.step == "console" or not Model.answer_field(ui, agent) then
		return nil, nil
	end
	if live.form ~= true then
		-- omp has one field for a question, and a note's text is no answer.
		-- (`answer_input` names one card's field only.)
		local pending = Model.answering(ui, agent)
		local note = live.step == "note" or (live.step == "question" and pending ~= nil and pending.pick == "note")
		return table.concat({ tostring(agent.pane), dialog.question, "", "", if note then "note" else "custom", "" }, "\1"), { question = dialog.question }
	end
	local held = ui.answer_input
	if held ~= nil and held.pane == agent.pane and Model.holds(held, dialog) then
		return table.concat({ tostring(agent.pane), held.question, held.card or "", held.form or "", held.key, tostring(held.group or "") }, "\1"),
			{ question = held.question, form = held.form, card = held.card }
	end
	return nil, nil
end

-- The draft of the field the card offers now, made on first use (then the
-- second value is true): the question's, else the reply.
function Field.of(ui: C.Ui, agent: C.Agent, now: number): (C.Draft, boolean)
	local key, asked = Field.key(ui, agent)
	if key == nil or asked == nil then
		return Reply.draft(ui, agent, now), false
	end
	local fields = ui.fields or {}
	ui.fields = fields
	local draft, made = fields[key], false
	if draft == nil then
		draft, made = Reply.blank(agent, now), true
		if asked.form ~= nil then require("./form_answers").bind(asked, agent) end
		draft.asked_by = asked
		fields[key] = draft
	end
	Reply.follow(draft, agent)
	return draft, made
end

-- The same draft, but none is made.
function Field.get(ui: C.Ui, agent: C.Agent): C.Draft?
	local key = Field.key(ui, agent)
	if key == nil then return ui.drafts[tostring(agent.pane)] end
	return if ui.fields ~= nil then ui.fields[key] else nil
end

-- What you typed for questions of `pane` and did not save; no password.
function Field.typed(ui: C.Ui, pane: number): string
	for _, draft in ui.fields or {} do
		if draft.pane == pane and not draft.secret and draft.buf.text ~= (draft.seed or "") and string.find(draft.buf.text, "%S") ~= nil then
			return draft.buf.text
		end
	end
	return ""
end

-- Every draft of the roster: the replies and the questions' fields.
function Field.all(ui: C.Ui): { C.Draft }
	local out: { C.Draft } = {}
	for _, draft in ui.drafts do table.insert(out, draft) end
	for _, draft in ui.fields or {} do table.insert(out, draft) end
	return out
end

-- Whether `draft` still is a field's: its question or its card may have gone
-- while an image was saved.
function Field.alive(ui: C.Ui, draft: C.Draft): boolean
	return table.find(Field.all(ui), draft) ~= nil
end

-- Whether a question's field of `pane` has a send on its way.
function Field.sending(ui: C.Ui, pane: number): boolean
	for _, draft in ui.fields or {} do
		if draft.pane == pane and Reply.in_flight(draft) then return true end
	end
	return false
end

-- The field the card offers (or `key`, one it offered) closes with its text,
-- kept in the card's answers or given up. A send on its way still needs its
-- draft.
function Field.close(ui: C.Ui, agent: C.Agent, key: string?)
	key = key or Field.key(ui, agent)
	local draft = if key ~= nil and ui.fields ~= nil then ui.fields[key] else nil
	if key ~= nil and draft ~= nil and not Reply.in_flight(draft) then
		(ui.fields :: { [string]: C.Draft })[key] = nil
	end
end

-- A question's field that is over: typed text goes above the reply field as a
-- row that did not go. Not a password, nor the text the field opened with.
-- Whether there was such text.
local function over(ui: C.Ui, key: string, draft: C.Draft): boolean
	(ui.fields :: { [string]: C.Draft })[key] = nil
	if draft.secret or draft.buf.text == (draft.seed or "") then return false end
	local reply = ui.drafts[tostring(draft.pane)]
	if reply == nil then
		reply = Reply.blank(draft.identity :: any, draft.at)
		ui.drafts[tostring(draft.pane)] = reply
	end
	return Reply.keep_answer(reply, draft)
end

-- Ends the fields of questions that ended: the agent asks nothing or something
-- else now. A look that misses the question or the agent ends nothing. Returns
-- the panes, each once and with whether typed text is left: the caller takes
-- the keys away at once. A draft whose send is on its way waits for the
-- outcome under a key that no field has (`settle`), so that the next question
-- never opens with it. `recorded`: the questions of omp's record on the cards,
-- by pane.
function Field.sync(ui: C.Ui, find: (pane: number) -> C.Agent?, recorded: { [number]: any }?): { [number]: boolean }
	local ended: { [number]: boolean } = {}
	for key, draft in table.clone(ui.fields or {}) do
		local agent = find(draft.pane)
		if draft.ended or agent == nil then continue end
		local dialog = Model.live(agent)
		local asked = draft.asked_by :: C.Asked
		local open = if recorded ~= nil then recorded[draft.pane] else nil
		if open ~= nil and open.id == asked.card and C.ask_id(dialog) == open.id then
			-- A record's id never comes twice: whatever the sources now say of the
			-- wait, `bind` takes it as this question's.
			asked.since, asked.session, asked.feed = nil, nil, nil
		end
		if agent.state == "waiting_input" and (dialog == nil or Model.holds(asked, dialog))
			and (asked.form == nil or require("./form_answers").bind(asked, agent)) then continue end
		local typed: boolean
		if Reply.in_flight(draft) then
			local fields = ui.fields :: { [string]: C.Draft }
			draft.ended = true
			fields[key], fields["ended\1" .. tostring(draft.id)] = nil, draft
			typed = not draft.secret and draft.buf.text ~= (draft.sent_text or "")
		else
			typed = over(ui, key, draft)
		end
		ended[draft.pane] = typed or ended[draft.pane] or false
	end
	return ended
end

-- The answers whose outcome came after their question ended: what is left of
-- the text becomes a row. The panes with such a row.
function Field.settle(ui: C.Ui): { [number]: boolean }
	local kept: { [number]: boolean } = {}
	for key, draft in table.clone(ui.fields or {}) do
		if draft.ended and not Reply.in_flight(draft) and over(ui, key, draft) then kept[draft.pane] = true end
	end
	return kept
end

-- The questions' fields of `pane`, whose card moves, or whose form changed:
-- what was typed goes with its reply. Whether there was such text. An answer
-- on its way waits for its outcome; with its agent `closed`, none comes.
function Field.leave(ui: C.Ui, pane: number, closed: boolean?): boolean
	local typed = false
	for key, draft in table.clone(ui.fields or {}) do
		if draft.pane ~= pane then continue end
		if Reply.in_flight(draft) then
			if not closed then continue end
			draft.state, draft.detail = "unconfirmed", nil
		end
		if over(ui, key, draft) then typed = true end
	end
	return typed
end

-- An answer went: an edit of a sent message not started ends with it, or the
-- next reply would rewind the turn you answered.
function Field.answered(ui: C.Ui, pane: number, id: string)
	local reply = ui.drafts[tostring(pane)]
	if reply ~= nil then Reply.end_edit(reply, id) end
end

-- What you typed on a form's card and its question took to its end (`words`)
-- waits as a field's text does.
local function keep(ui: C.Ui, pane: number, agent: any, words: string, status: C.Status)
	local now = os.time()
	local who = agent or { pane = pane, cwd = "", state = "idle", since = now }
	local reply = ui.drafts[tostring(pane)] or Reply.blank(who, now)
	ui.drafts[tostring(pane)] = reply
	local typed = Reply.blank(who, now)
	typed.buf.text, typed.state = words, status
	Reply.keep_answer(reply, typed)
end

-- The question of a form with answers on the card ended (lib/form_answers.luau
-- `sync`, `restore` with the saved `words`), or its agent closed. Unsent text becomes a row; a Submit on its way
-- tells first (`form_ack`). Whether a row was made.
function Field.form_ended(roster: any, pane: number, state: any, agent: any): boolean
	-- A later wait can show the same question under the same root. The
	-- receipt still settles the old text, but must not lock the new form.
	local answers = roster.ui.answers
	local key = tostring(pane)
	if state.sent_id ~= nil and answers ~= nil and answers[key] ~= nil and answers[key].id == state.sent_id then answers[key] = nil end
	local words = if state.went then nil else state.words or require("./form_answers").words(state)
	if words == nil then return false end
	if state.sent_id ~= nil then
		roster.forms_out = roster.forms_out or {}
		roster.forms_out[state.sent_id] = { pane = pane, agent = agent, words = words }
		return false
	end
	keep(roster.ui, pane, agent, words, if state.unsure then "unconfirmed" else "draft")
	roster.rows_seen[pane] = true
	return true
end

-- The outcome of a form's Submit, the record `id`.
function Field.form_ack(roster: any, pane: number, id: string, status: string)
	if Reply.in_flight({ state = status } :: any) then return end
	local state = roster.forms[pane]
	if state ~= nil and state.sent_id == id then
		state.sent_id, state.went = nil, if status == "done" then true else nil
	end
	local out = if roster.forms_out ~= nil then roster.forms_out[id] else nil
	if out == nil then return end
	roster.forms_out[id] = nil
	if status == "done" then return end
	keep(roster.ui, pane, out.agent, out.words, if status == "unconfirmed" then "unconfirmed" else "draft")
	roster.rows_seen[pane] = true
end

-- For the saved state: no password. An empty field is saved too: what is typed
-- in it after a reload is told by the text it opened with (`seed`).
function Field.dump(ui: C.Ui): { any }
	local out: { any } = {}
	for key, draft in ui.fields or {} do
		if not draft.secret then
			table.insert(out, { key = key, asked_by = draft.asked_by, seed = draft.seed, ended = draft.ended, anchor = draft.buf.anchor, draft = Reply.dump(draft) })
		end
	end
	return out
end

function Field.restore(ui: C.Ui, raw: any)
	for _, saved in if type(raw) == "table" then raw else {} do
		local asked = if type(saved) == "table" then saved.asked_by else nil
		local draft = if type(asked) == "table" and type(asked.question) == "string" and type(saved.key) == "string" then Reply.restore(saved.draft) else nil
		if draft ~= nil then
			draft.asked_by = {
				question = asked.question,
				form = if type(asked.form) == "string" then asked.form else nil,
				card = if type(asked.card) == "string" then asked.card else nil,
				since = if type(asked.since) == "number" then asked.since else nil,
				session = if type(asked.session) == "string" then asked.session else nil,
				feed = if type(asked.feed) == "string" then asked.feed else nil,
			}
			draft.seed = if type(saved.seed) == "string" then saved.seed else nil
			draft.ended = if saved.ended == true then true else nil
			if type(saved.anchor) == "number" then
				draft.buf.anchor = math.clamp(saved.anchor, 0, utf8.len(draft.buf.text) or #draft.buf.text)
			end
			local fields = ui.fields or {}
			ui.fields = fields
			fields[saved.key] = draft
		end
	end
end

-- Up to 0.485.0 an open question's field held its text in the reply's draft.
-- Once the list shows that question (`ui.old_input`), the text goes to its
-- field; with the question gone it stays a reply that you typed.
function Field.adopt_old(ui: C.Ui, find: (pane: number) -> C.Agent?)
	local held = ui.old_input
	local agent = if held ~= nil then find(held.pane) else nil
	if held == nil or agent == nil then return end
	local dialog = Model.live(agent)
	if agent.state == "waiting_input" and dialog == nil then return end
	ui.old_input = nil
	local reply = ui.drafts[tostring(held.pane)]
	if reply == nil or dialog == nil or not Model.holds(held, dialog) then return end
	ui.answer_input = held
	local key = Field.key(ui, agent)
	if key == nil then
		ui.answer_input = nil
		return
	end
	local draft = Field.of(ui, agent, os.time())
	draft.seed = held.seed
	Reply.move_text(reply, draft)
end

return Field
