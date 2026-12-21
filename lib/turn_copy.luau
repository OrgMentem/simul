--!strict
-- What a hold menu copies of an agent's current turn (lib/menus.luau): the
-- prompt that began it as its sender wrote it, your answers to its newest
-- `ask`, and the whole turn as Markdown. The host half keeps the turn
-- (lib/transcript.luau); the fixture gives its own streams (`from_stream`).

local C = require("./contracts")
local Transcript = require("./transcript")

local TurnCopy = {}

export type Source = {
	-- The prompt (envelope and prefix included) and whether it is whole.
	prompt: (pane: number) -> (string?, boolean),
	answers: (pane: number) -> { C.Answer }?,
}

TurnCopy.source = { prompt = Transcript.prompt, answers = Transcript.answers } :: Source

-- A source read from whole streams (the fixture's).
function TurnCopy.from_stream(stream: (pane: number) -> C.Stream?)
	TurnCopy.source = {
		prompt = function(pane: number): (string?, boolean)
			local s = stream(pane)
			local prompt = if s ~= nil then s.prompt else nil
			return prompt, prompt ~= nil and (utf8.len(prompt) or #prompt) < C.LIMIT.prompt
		end,
		answers = function(pane: number): { C.Answer }?
			local s = stream(pane)
			return if s ~= nil and s.answers ~= nil and #s.answers > 0 then s.answers else nil
		end,
	}
end

-- A prompt's sender and its words: another pane's envelope gives way to its
-- message, a "[NAME session]" prefix is cut off. `from` is nil for yours.
function TurnCopy.body(prompt: string): (string?, string)
	local envelope = Transcript.envelope(prompt)
	if envelope ~= nil then
		local from = if string.find(envelope.from_title, "%S") then envelope.from_title else "Pane " .. envelope.from_pane
		return from, Transcript.message_body(prompt) or ""
	end
	local from = Transcript.prefix(prompt)
	if from ~= nil then
		prompt = string.gsub(prompt, "^%s*%[[^%]\n]+ session%]%s*", "", 1)
	end
	return from, prompt
end

-- The prompt's words, and whether they are whole; nil when there is none.
function TurnCopy.prompt(pane: number): (string?, boolean)
	local prompt, whole = TurnCopy.source.prompt(pane)
	if prompt == nil then
		return nil, false
	end
	local _, body = TurnCopy.body(prompt)
	if string.find(body, "%S") == nil then
		return nil, false
	end
	return body, whole
end

-- Your answers, each question over its answer, a blank line between them;
-- nil for none.
function TurnCopy.answers(pane: number): string?
	local answers = TurnCopy.source.answers(pane)
	if answers == nil then
		return nil
	end
	local parts: { string } = {}
	for _, one in answers do
		local answer = if string.find(one.answer, "%S") ~= nil then one.answer else "(No answer)"
		table.insert(parts, one.question .. "\n" .. answer)
	end
	return table.concat(parts, "\n\n")
end

-- Which turn copies a menu can offer: a prompt, answers. Cheap, for every
-- card's menu: a prompt of an envelope alone still counts.
function TurnCopy.has(pane: number): (boolean, boolean)
	local prompt = TurnCopy.source.prompt(pane)
	return prompt ~= nil and string.find(prompt, "%S") ~= nil, TurnCopy.source.answers(pane) ~= nil
end

-- The turn as Markdown: the prompt, your answers, the response.
function TurnCopy.turn(prompt: string, answers: string?, response: string): string
	local parts = { "## Prompt\n\n" .. prompt }
	if answers ~= nil then
		table.insert(parts, "## Answers\n\n" .. answers)
	end
	table.insert(parts, "## Response\n\n" .. response)
	return table.concat(parts, "\n\n")
end

return TurnCopy
