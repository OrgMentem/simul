--!strict
-- Edit and resend your newest message from its card (0.343.0). 0.340.0's
-- pen rewound omp at once, also in the middle of a turn (user, 2026-12-05:
-- "it lacks any visual cues that tell a user what just happened. it also
-- interrupts and rewinds a working session with no warning to the user,
-- losing work"); design B of prototype/edit-cues, "edit first, rewind on
-- send", replaced it.
--
-- The pen beside your message puts it in the card's field, above any draft,
-- and nothing reaches omp yet: the message reads as being edited, the turn
-- under it dims, and a band says what the send takes out of the conversation,
-- that a working turn stops, and that the turn's file edits stay
-- (lib/v_prompt.luau). Cancel, esc or the pen again put the field back.
-- The send (Rewind and send, or Stop, rewind and send; the field's arrow and
-- keys too) asks omp to rewind (act `edit-turn`); once omp gave the message
-- back (Reply.sync_rewound) the edited text goes in its place as a plain
-- reply that takes omp's copy out of its composer (roster.luau
-- `send_stopped`, Dispatch.rewound), and the new message reads "edited".

local C = require("./contracts")
local TextEdit = require("./textedit")
local Rewound = require("./rewound")

local Resend = {}

local function blank(text: string): boolean
	return string.find(text, "%S") == nil
end

-- What the turn under the message did: its calls, and the file edits among
-- them (omp keeps those on disk when it rewinds).
function Resend.counts(stream: C.Stream?): (number, number)
	local steps, edits = 0, 0
	for _, item in (if stream ~= nil then stream.items else {}) do
		if item.k == "call" then
			steps += 1
			local name = string.lower(item.name or "")
			if name == "edit" or name == "write" or name == "ast_edit" then
				edits += 1
			end
		end
	end
	return steps, edits
end

-- The pen: the message goes above the field's own text (a guess is no text
-- of yours: it goes).
function Resend.start(draft: C.Draft, prompt: string, turn: string)
	local own = if draft.predicted ~= nil then "" else draft.buf.text
	draft.resend = { prompt = prompt, turn = turn, before = own }
	if draft.predicted ~= nil then
		draft.dropped, draft.predicted = draft.predicted, nil
	end
	TextEdit.set(draft.buf, if blank(own) then prompt else prompt .. "\n" .. own)
	draft.buf.cursor = utf8.len(prompt) or #prompt
	draft.armed, draft.rewound = nil, nil
	if draft.state ~= "draft" then
		draft.state, draft.detail = "draft", nil
	end
end

-- Cancel, esc or the pen again, before the send: the field gets back what
-- it held.
function Resend.cancel(draft: C.Draft)
	local resend = draft.resend
	if resend == nil or resend.going ~= nil then
		return
	end
	draft.resend = nil
	TextEdit.set(draft.buf, resend.before)
	if draft.state ~= "draft" then
		draft.state, draft.detail = "draft", nil
	end
end

-- The resend the open card draws: its message is the turn the card shows.
function Resend.live(draft: C.Draft?, stream: C.Stream?): C.Resend?
	local resend = if draft ~= nil then draft.resend else nil
	if resend == nil or stream == nil or string.format("%.3f", stream.started or 0) ~= resend.turn then
		return nil
	end
	return resend
end

-- The messages a resend sent, by pane, while the card may show them (not
-- saved): their bubble reads "edited".
local edited: { [number]: { text: string, at: number } } = {}

function Resend.sent(pane: number, text: string, now: number)
	edited[pane] = { text = text, at = now }
end

-- Whether the turn's message (`stream.prompt`) is one a resend sent.
function Resend.edited(pane: number, stream: C.Stream): boolean
	local one = edited[pane]
	local prompt = stream.prompt
	return one ~= nil and type(prompt) == "string" and (stream.started or 0) >= one.at - 5
		and Rewound.matches(one.text, prompt)
end

return Resend
