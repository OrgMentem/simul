--!strict
-- Drafts and the reply editor, block side. One draft per agent in the roster's
-- UI state (lib/contracts.luau `Draft`), edited with lib/textedit.luau. Only
-- ⌘⏎ (or the send button) sends the typed text. A quick reply button (or
-- ⌃1..⌃4) sends its own prompt at once through the same draft: the send
-- takes the draft's place in flight, and the typed text stays. A failed send
-- keeps the text.

local C = require("./contracts")
local Images = require("./images")
local TextEdit = require("./textedit")

local Reply = {}

-- States in which the send is in flight: the draft neither sends again nor
-- loses its id.
local IN_FLIGHT: { [string]: boolean } = { sending = true, queued = true, confirming = true }

-- States an ack can leave on a draft whose send did not go through.
local KEPT: { [string]: string } = {
	not_sent = "not sent: the agent changed",
	unconfirmed = "delivery not confirmed",
	refused = "not sent: the agent changed",
	failed = "not sent",
}

local STATES: { [string]: boolean } = { draft = true, sent = true, not_sent = true, not_delivered = true, unconfirmed = true, refused = true, failed = true, done = true }
for state in IN_FLIGHT do
	STATES[state] = true
end

-- How a working agent takes a reply (C.Mode).
local MODES: { [string]: boolean } = { steer = true, follow_up = true, interrupt = true }

local function blank(text: string): boolean
	return string.find(text, "%S") == nil
end

-- A change of the text after a failed or finished send makes it a plain draft
-- again, and an edited prediction is your own text from then on.
local function touched(draft: C.Draft)
	draft.predicted = nil
	if not IN_FLIGHT[draft.state] and draft.state ~= "draft" then
		draft.state, draft.detail = "draft", nil
	end
end

-- omp's prediction (`agent.prediction`, its composer's ghost text) in the
-- field (user, 2026-11-04: "I want that string pre-filled in the reply box,
-- ready to send without a tab, but styled differently"). It fills an empty
-- field that is not sending, unless it is the prediction last cleared or
-- sent (`dropped`); while unedited it follows the agent's prediction, and the
-- field empties when the prediction goes (the agent works again). An edit
-- (`touched`) keeps the text as your own.
function Reply.sync(draft: C.Draft, prediction: string?)
	local offered = if prediction ~= nil and not blank(prediction) then prediction else nil
	if offered == nil then
		draft.dropped = nil
	end
	if IN_FLIGHT[draft.state] or draft.stopping then
		return
	end
	if draft.predicted ~= nil and draft.buf.text ~= draft.predicted then
		draft.predicted = nil
	end
	if draft.predicted ~= nil then
		if offered ~= draft.predicted then
			TextEdit.set(draft.buf, offered or "")
			draft.predicted = offered
		end
	elseif offered ~= nil and offered ~= draft.dropped and draft.buf.text == "" then
		TextEdit.set(draft.buf, offered)
		draft.predicted = offered
	end
end

-- Empties the field (the × in it); a prediction there stays out of it, and a
-- text held for "interrupt and send" is not sent.
function Reply.clear(draft: C.Draft)
	if draft.predicted ~= nil then
		draft.dropped = draft.predicted
	end
	draft.stopping = nil
	TextEdit.set(draft.buf, "")
	draft.buf.images = nil
	touched(draft)
end

-- Puts `text` at the cursor (a pasted image's mention): an edit like typing.
function Reply.insert(draft: C.Draft, text: string)
	TextEdit.insert(draft.buf, text)
	touched(draft)
end

-- Replaces the whole text (an image's mention taken out by its ×).
function Reply.replace(draft: C.Draft, text: string)
	TextEdit.set(draft.buf, text)
	touched(draft)
end

-- The text you typed: none while the field holds only the prediction.
function Reply.typed(draft: C.Draft): string
	return if draft.predicted ~= nil then "" else draft.buf.text
end

-- The agent's draft, created on first use with the identity the block sees.
function Reply.draft(ui: C.Ui, agent: C.Agent, now: number): C.Draft
	local key = tostring(agent.pane)
	local draft = ui.drafts[key]
	if not draft then
		local created: C.Draft = {
			pane = agent.pane,
			identity = { pane = agent.pane, cwd = agent.cwd, session = agent.session, state = agent.state, since = agent.since },
			buf = { text = "", cursor = 0 },
			state = "draft",
			at = now,
		}
		draft = created
		ui.drafts[key] = created
	end
	-- The identity the user sees is the one the window checks at send time, so a
	-- draft that is not in flight follows the agent. A send in flight keeps the
	-- identity it was made with.
	if not IN_FLIGHT[draft.state] then
		draft.identity = { pane = agent.pane, cwd = agent.cwd, session = agent.session, state = agent.state, since = agent.since }
	end
	Reply.sync(draft, agent.prediction)
	return draft
end

-- The quick reply number a key asks for (⌃1..⌃4), or nil.
local function quick_number(key: any): number?
	if key.ctrl and not key.meta and not key.alt then
		local n = tonumber(key.name)
		if n and n >= 1 and n <= C.LIMIT.quick and n == math.floor(n) then return n end
	end
	return nil
end

-- An editor key. Returns "send", "leave", "quick:<n>" (⌃1..⌃4: the block
-- sends that quick reply and the draft stays), "cut" (⌘X; the second value is
-- the cut text, for the clipboard), or nil when the editor handled the key itself.
function Reply.key(draft: C.Draft, key: any): (string?, string?)
	local name = key.name
	if name == "enter" and key.meta then
		return (if blank(draft.buf.text) then nil else "send"), nil
	end
	if name == "escape" or name == "esc" then return "leave", nil end

	local n = quick_number(key)
	if n then
		return "quick:" .. n, nil
	end

	-- omp's guess is text in the field like any other: typing edits or adds
	-- to it, and the edit makes it your own text (`touched`). The × clears it
	-- (user, 2026-11-04: "the user may want to edit or append the guess and
	-- send it").
	if name == "enter" and not key.ctrl and not key.alt then
		TextEdit.insert(draft.buf, "\n")
		touched(draft)
		return nil, nil
	end

	local before = draft.buf.text
	-- TextEdit.key returns `"cut", text` for ⌘X; its inferred type has one value.
	local result, payload = (TextEdit.key :: any)(draft.buf, key, true)
	if draft.buf.text ~= before then touched(draft) end
	if result == "cut" then return "cut", payload end
	return nil, nil
end

-- The draft's text.
function Reply.text(draft: C.Draft): string
	return draft.buf.text
end

-- The send action for the outbox (id from ui.gen and ui.counter, which it
-- advances); nil for an empty text or a draft already sending. `text` sends a
-- quick reply's prompt instead of the typed text, which stays in the editor.
-- With `answer` (the dialog's question and step as the card shows them), the
-- typed text is an answer of your own to the agent's dialog (act `answer`).
-- `mode` is how a working agent takes it (C.Mode). A prediction sent from
-- the field does not fill it again.
function Reply.action(ui: C.Ui, draft: C.Draft, roster_pane: number, now: number, text: string?, answer: { question: string, step: string }?, mode: C.Mode?): C.Action?
	-- `sent_text` is the field's own text (its image tokens), which `sent`
	-- clears; the payload names the images as omp's mentions (Images.expand).
	local sent = text or draft.buf.text
	if blank(sent) or IN_FLIGHT[draft.state] then return nil end
	local wire = if text == nil then Images.expand(sent, draft.buf.images) else sent
	local id = roster_pane .. "." .. ui.gen .. "." .. ui.counter
	ui.counter += 1
	draft.id, draft.state, draft.detail, draft.sent_text, draft.mode = id, "sending", nil, sent, mode
	if text == nil and draft.predicted ~= nil then
		draft.dropped = draft.predicted
	end
	local payload: { [string]: any } = { text = wire, draft = id, mode = mode }
	if answer ~= nil then
		payload.question, payload.step = answer.question, answer.step
	end
	return {
		id = id,
		gen = ui.gen,
		act = if answer ~= nil then "answer" else "send",
		pane = draft.pane,
		identity = draft.identity,
		payload = payload,
		at = now,
	}
end

-- Applies an ack to its draft: sending, queued, confirming, sent (the draft
-- clears), not_sent, not_delivered, unconfirmed (the text stays; no retry).
-- An ack whose dispatch names another draft id changes nothing.
function Reply.on_ack(draft: C.Draft, ack: C.Ack)
	if draft.id == nil then return end
	if ack.dispatch and ack.dispatch.draft ~= draft.id then return end
	local status = ack.status
	if IN_FLIGHT[status] then
		draft.state, draft.detail = status, nil
	elseif status == "sent" or status == "done" then
		local sent = draft.sent_text or ack.text or draft.buf.text
		-- Text typed while the send was in flight stays.
		if draft.buf.text == sent then
			TextEdit.set(draft.buf, "")
			draft.buf.images = nil
		end
		draft.last_sent, draft.state, draft.detail = sent, "sent", nil
	elseif status == "not_delivered" then
		draft.state = status
		draft.detail = if ack.detail then "not delivered: " .. ack.detail else "not delivered"
	elseif KEPT[status] then
		draft.state = status
		draft.detail = if status == "failed" and ack.detail then ack.detail else KEPT[status]
	end
end

-- True when the draft's text is the text of its last send: a resend warns.
function Reply.duplicate(draft: C.Draft): boolean
	return draft.last_sent ~= nil and draft.buf.text == draft.last_sent
end

-- A plain table for the block's `save`.
function Reply.dump(draft: C.Draft): { [string]: any }
	local id = draft.identity
	return {
		pane = draft.pane,
		text = draft.buf.text,
		cursor = draft.buf.cursor,
		images = draft.buf.images,
		identity = { pane = id.pane, cwd = id.cwd, session = id.session, state = id.state, since = id.since },
		id = draft.id,
		state = draft.state,
		detail = draft.detail,
		last_sent = draft.last_sent,
		sent_text = draft.sent_text,
		predicted = draft.predicted,
		dropped = draft.dropped,
		mode = draft.mode,
		stopping = draft.stopping,
		at = draft.at,
	}
end

-- The paths of a saved draft's images (lib/images.luau), or nil.
local function read_images(raw: any): { string }?
	if type(raw) ~= "table" then return nil end
	local out: { string } = {}
	for i, path in raw do
		if type(i) ~= "number" or type(path) ~= "string" then return nil end
		out[i] = path
	end
	return if #out > 0 then out else nil
end

-- Validates a saved value; nil when it is not a draft. A draft saved in
-- sending, queued or confirming comes back as it was, so the block can wait
-- for its ack.
function Reply.restore(raw: any): C.Draft?
	if type(raw) ~= "table" then return nil end
	local id = raw.identity
	if type(raw.pane) ~= "number" or type(raw.text) ~= "string" or type(id) ~= "table" then return nil end
	if type(id.pane) ~= "number" or type(id.cwd) ~= "string" or type(id.state) ~= "string" or type(id.since) ~= "number" then return nil end
	if type(raw.state) ~= "string" or not STATES[raw.state] then return nil end
	if raw.id ~= nil and type(raw.id) ~= "string" then return nil end
	if IN_FLIGHT[raw.state] and raw.id == nil then return nil end
	local cursor = if type(raw.cursor) == "number" then raw.cursor else utf8.len(raw.text) or #raw.text
	-- `raw` is untyped saved data; every field was checked above.
	local restored: C.Draft = {
		pane = raw.pane,
		identity = { pane = id.pane, cwd = id.cwd, session = if type(id.session) == "number" then id.session else nil, state = id.state, since = id.since },
		buf = { text = raw.text, cursor = cursor, images = read_images(raw.images) },
		id = raw.id,
		state = raw.state,
		detail = if type(raw.detail) == "string" then raw.detail else nil,
		at = if type(raw.at) == "number" then raw.at else 0,
		last_sent = if type(raw.last_sent) == "string" then raw.last_sent else nil,
		sent_text = if type(raw.sent_text) == "string" then raw.sent_text else nil,
		predicted = if type(raw.predicted) == "string" and raw.predicted == raw.text then raw.predicted else nil,
		dropped = if type(raw.dropped) == "string" then raw.dropped else nil,
		mode = if type(raw.mode) == "string" and MODES[raw.mode] then raw.mode else nil,
		stopping = if raw.stopping == true then true else nil,
	} :: any
	return restored
end

return Reply
