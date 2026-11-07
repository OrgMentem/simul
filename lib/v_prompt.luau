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
-- (cards.css `.ar-has-prompt` scroll-padding-top).

local C = require("./contracts")
local U = require("./ui")
local Model = require("./model")

local Prompt = {}

-- Which scroller of each pane holds the prompt in the last render.
local where: { [number]: string } = {}
-- The card, turn and view the anchor was last revealed for.
local revealed: string? = nil

-- Card.member: the open card's `body` or `scroll` child, before it is wrapped.
function Prompt.decorate(ctx: C.ViewCtx, agent: C.Agent, child: any)
	local detail = ctx.detail
	if detail == nil or detail.pane ~= agent.pane or detail.stream == nil then
		return
	end
	local stream = detail.stream
	local prompt = stream.prompt
	if prompt == nil or string.find(prompt, "%S") == nil then
		return
	end
	local when = if stream.started ~= nil then Model.age(math.max(0, ctx.now - stream.started)) else nil
	local ago = if when == nil then "" elseif when == "now" then " · just now" else " · " .. when .. " ago"
	local kids = child.c or {}
	table.insert(kids, 1, U.div("ar-prompt", {
		U.div("ar-prompt-b", { U.md(prompt, "md") }, "b"),
		U.text("ar-prompt-meta", "you" .. ago, "meta"),
	}, "p-prompt"))
	table.insert(kids, 2, U.el("span", { key = "p-after", class = "ar-prompt-after" }))
	child.c = kids
	child.p.class = (child.p.class or "") .. " ar-has-prompt"
	where[agent.pane] = child.p.key
end

-- After the roster's render: the dot path to reveal ("start") when a card
-- opened, its turn or lane changed, the view changed or the window resized
-- (Prompt.reset); nil otherwise. `path_of` gives the card's path.
function Prompt.reveal(ctx: C.ViewCtx, agent: C.Agent?, path_of: (C.Agent) -> string): string?
	if agent == nil then
		revealed = nil
		return nil
	end
	local detail = ctx.detail
	local box = where[agent.pane]
	if box == nil or detail == nil or detail.pane ~= agent.pane or detail.stream == nil or detail.stream.prompt == nil then
		return nil
	end
	local key = table.concat({ tostring(agent.pane), agent.lane, tostring(detail.stream.started or 0), ctx.ui.view }, ":")
	if key == revealed then
		return nil
	end
	revealed = key
	return path_of(agent) .. "." .. box .. ".inner.p-after"
end

-- A new window size lays the card out again: reveal the anchor again.
function Prompt.reset()
	revealed = nil
end

return Prompt
