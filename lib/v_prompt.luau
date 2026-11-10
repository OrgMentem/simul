--!strict
-- The turn's prompt, one scroll up (user, 2026-11-07: "default the card
-- content scrollback starts at the response/work, but the user can scroll up
-- to see their prompt chat-style"; design A of prototype/prompt-scroll, with
-- the peek). The open card's text scroller (`body`: the working stream or a
-- finished card's message; `scroll`: a dialog's message, question and rows)
-- starts with the prompt as a chat bubble on the right, `you · 7m ago` under
-- it, then a zero-height anchor `p-after`. When a card opens, the roster
-- reveals the anchor at the scroller's top ("start"): the response shows
-- first, and the time line and the bubble's foot peek in at the top edge
-- (cards.css `.ar-has-prompt` scroll-padding-top). The working stream is
-- the exception: Tern's scroller holds it at its newest item (lib/v_card.luau),
-- so it draws the bubble and anchor but asks for no reveal. Once the user
-- answered an omp `ask` dialog in the turn, the bubble shows their newest
-- answer instead: that is the last thing they said.

local C = require("./contracts")
local U = require("./ui")
local Model = require("./model")
local Transcript = require("./transcript")

local Prompt = {}

-- Which scroller of each pane got the prompt in the render under way: a
-- roster calls Prompt.begin before its render and Prompt.reveal right after
-- it, in the same call, so two rosters never see each other's anchors. What
-- was revealed lives on each roster (`roster.prompt_shown`).
local where: { [number]: string } = {}

function Prompt.begin()
	where = {}
end

-- Card.member: the open card's `body` or `scroll` child, before it is wrapped.
function Prompt.decorate(ctx: C.ViewCtx, agent: C.Agent, child: any)
	local detail = ctx.detail
	if detail == nil or detail.pane ~= agent.pane or detail.stream == nil then
		return
	end
	local stream = detail.stream
	local answered = stream.answer ~= nil and string.find(stream.answer, "%S") ~= nil
	local said = if answered then stream.answer else stream.prompt
	if said == nil or string.find(said, "%S") == nil then
		return
	end
	local prompt: string = said
	local at = if answered then stream.answer_at else stream.started
	local when = if at ~= nil then Model.age(math.max(0, ctx.now - at)) else nil
	local ago = if when == nil then "" elseif when == "now" then " · just now" else " · " .. when .. " ago"
	-- Agent prompts name their sender and omit the transport metadata.
	local envelope = if answered then nil else Transcript.envelope(prompt)
	local from = if answered then nil else Transcript.prefix(prompt)
	if envelope ~= nil then
		from = if string.find(envelope.from_title, "%S") then envelope.from_title else "pane " .. envelope.from_pane
		prompt = string.match(prompt, "^[^\n]*\n(.*)$") or ""
		local first = string.match(prompt, "^([^\n]*)") or ""
		if string.match(first, "^Answer with handoff%([^\r\n]*%)%.\r?$") then
			prompt = string.match(prompt, "^[^\n]*\n(.*)$") or ""
		end
	elseif from ~= nil then
		prompt = string.gsub(prompt, "^%s*%[[^%]\n]+ session%]%s*", "", 1)
	end
	local kids = child.c or {}
	table.insert(kids, 1, U.div("ar-prompt" .. (if from ~= nil then " is-agent" else ""), {
		U.div("ar-prompt-b", { U.md(prompt, "md") }, "b"),
		U.text("ar-prompt-meta", (from or (if answered then "you answered" else "you")) .. ago, "meta"),
	}, "p-prompt"))
	table.insert(kids, 2, U.el("span", { key = "p-after", class = "ar-prompt-after" }))
	child.c = kids
	child.p.class = (child.p.class or "") .. " ar-has-prompt"
	-- The working stream keeps to its end itself (lib/v_card.luau): no
	-- anchor reveal takes it back to the turn's start.
	if string.find(child.p.class, "ar-s-body", 1, true) == nil then
		where[agent.pane] = child.p.key
	end
end

-- After the roster's render: the dot path to reveal ("start") when a card
-- opened, its turn or lane changed, the view changed or the window resized
-- (the roster clears `shown`), and the key to keep as `shown`. Only an
-- anchor this render drew counts; a card without one (no prompt, held
-- closed by a lane move) keeps nothing, so it reveals once it draws one.
function Prompt.reveal(ctx: C.ViewCtx, agent: C.Agent?, shown: string?, path_of: (C.Agent) -> string): (string?, string?)
	local detail = ctx.detail
	local box = if agent ~= nil then where[agent.pane] else nil
	if agent == nil or box == nil or detail == nil or detail.pane ~= agent.pane or detail.stream == nil then
		return nil, nil
	end
	local key = table.concat({ tostring(agent.pane), agent.lane, tostring(detail.stream.started or 0), tostring(detail.stream.answer_at or 0), ctx.ui.view }, ":")
	if key == shown then
		return nil, shown
	end
	return path_of(agent) .. "." .. box .. ".inner.p-after", key
end

return Prompt
