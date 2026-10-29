--!strict
-- Drafts and the reply editor, block side. One draft per agent in the roster's
-- UI state (lib/contracts.luau `Draft`), edited with lib/textedit.luau. A quick
-- reply only fills the draft; only ⌘⏎ (or the send button) makes a send
-- action. Typed text is never lost: a quick reply or ⇥ replaces the draft only
-- when it is empty or still holds an unchanged quick reply, and a failed send
-- keeps the text.
--
-- The quick replies come from the caller (settings.quick; Contracts.QUICK when
-- a caller passes none) as the optional `quick_texts` argument of `quick` and
-- `key`.

local C = require("./contracts")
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

-- ⌥1..⌥4 type these characters on a Mac layout when Tern sends them as text.
local OPTION_DIGIT: { [string]: number } = { ["¡"] = 1, ["™"] = 2, ["£"] = 3, ["¢"] = 4 }

local function texts_of(quick_texts: { string }?): { string }
	return quick_texts or C.QUICK
end

local function blank(text: string): boolean
	return string.find(text, "%S") == nil
end

local function index_of(texts: { string }, text: string): number?
	for i, value in texts do
		if value == text then return i end
	end
	return nil
end

-- A quick reply may replace the draft when nothing typed would be lost.
local function replaceable(draft: C.Draft, texts: { string }): boolean
	local text = draft.buf.text
	return text == "" or index_of(texts, text) ~= nil
end

-- A change of the text after a failed or finished send makes it a plain draft again.
local function touched(draft: C.Draft)
	if not IN_FLIGHT[draft.state] and draft.state ~= "draft" then
		draft.state, draft.detail = "draft", nil
	end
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
	return draft
end

-- Fills the draft with a quick reply (Mac: the editor; phone: the review line).
function Reply.quick(draft: C.Draft, text: string, quick_texts: { string }?)
	local texts = texts_of(quick_texts)
	if replaceable(draft, texts) then
		TextEdit.set(draft.buf, text)
		draft.quick_i = index_of(texts, text)
	else
		TextEdit.insert(draft.buf, text)
		draft.quick_i = nil
	end
	touched(draft)
end

local function cycle(draft: C.Draft, step: number, texts: { string }): string?
	if #texts == 0 or not replaceable(draft, texts) then return nil end
	local current = if draft.buf.text == "" then 0 else (index_of(texts, draft.buf.text) or 0)
	local next_i = (current - 1 + step) % #texts + 1
	if current == 0 and step < 0 then next_i = #texts end
	TextEdit.set(draft.buf, texts[next_i])
	draft.quick_i = next_i
	touched(draft)
	return if step > 0 then "cycle:+1" else "cycle:-1"
end

-- The quick reply number a key asks for (⌥1..⌥4), or nil.
local function quick_number(key: any): number?
	local text = key.text
	if type(text) == "string" and OPTION_DIGIT[text] then return OPTION_DIGIT[text] end
	if key.alt and not key.meta and not key.ctrl then
		local n = tonumber(key.name)
		if n and n >= 1 and n <= C.LIMIT.quick and n == math.floor(n) then return n end
	end
	return nil
end

-- An editor key. Returns "send", "leave", "quick:<n>" (⌥1..⌥4), "cycle:+1",
-- "cycle:-1", "cut" (⌘X; the second value is the cut text, for the clipboard),
-- or nil when the editor handled the key itself.
function Reply.key(draft: C.Draft, key: any, quick_texts: { string }?): (string?, string?)
	local texts = texts_of(quick_texts)
	local name = key.name
	if name == "enter" and key.meta then
		return (if blank(draft.buf.text) then nil else "send"), nil
	end
	if name == "escape" or name == "esc" then return "leave", nil end

	local n = quick_number(key)
	if n then
		local text = texts[n]
		if text == nil then return nil, nil end
		Reply.quick(draft, text, texts)
		return "quick:" .. n, nil
	end

	if name == "tab" and not key.meta and not key.alt and not key.ctrl then
		return cycle(draft, if key.shift then -1 else 1, texts), nil
	end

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
-- advances); nil for an empty draft or one already sending.
function Reply.action(ui: C.Ui, draft: C.Draft, roster_pane: number, now: number): C.Action?
	local text = draft.buf.text
	if blank(text) or IN_FLIGHT[draft.state] then return nil end
	local id = roster_pane .. "." .. ui.gen .. "." .. ui.counter
	ui.counter += 1
	draft.id, draft.state, draft.detail, draft.sent_text = id, "sending", nil, text
	return {
		id = id,
		gen = ui.gen,
		act = "send",
		pane = draft.pane,
		identity = draft.identity,
		payload = { text = text, draft = id },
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
		if draft.buf.text == sent then TextEdit.set(draft.buf, "") end
		draft.last_sent, draft.state, draft.detail, draft.quick_i = sent, "sent", nil, nil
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
		identity = { pane = id.pane, cwd = id.cwd, session = id.session, state = id.state, since = id.since },
		id = draft.id,
		state = draft.state,
		detail = draft.detail,
		last_sent = draft.last_sent,
		sent_text = draft.sent_text,
		at = draft.at,
	}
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
		buf = { text = raw.text, cursor = cursor },
		id = raw.id,
		state = raw.state,
		detail = if type(raw.detail) == "string" then raw.detail else nil,
		at = if type(raw.at) == "number" then raw.at else 0,
		last_sent = if type(raw.last_sent) == "string" then raw.last_sent else nil,
		sent_text = if type(raw.sent_text) == "string" then raw.sent_text else nil,
	} :: any
	return restored
end

return Reply
