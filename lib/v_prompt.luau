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
-- answered an omp `ask` form in the turn, the bubble shows their newest
-- answers instead, laid out as omp's own result: that is the last thing
-- they said.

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

local function ago(ctx: C.ViewCtx, at: number?): string
	return if at == nil then "" else " · " .. Model.age(math.max(0, ctx.now - at), true)
end

-- The answers to the turn's newest `ask`, laid out as omp's own result
-- shows them: each question over its answer with a check (a multi-select's
-- labels joined with ", ", typed text as `Other: …`, a textarea's lines as
-- written), `(no answer)` for a field left empty, and omp's note when its
-- timeout submitted the form's preselected values instead of the user.
local function answers_bubble(ctx: C.ViewCtx, answers: { C.Answer }, at: number?, timed_out: boolean): any
	local rows: { any } = {}
	for i, one in answers do
		local given = string.find(one.answer, "%S") ~= nil
		table.insert(rows, U.div("ar-ans", {
			U.text("ar-ans-q", string.gsub(one.question, "%s+", " "), "q"),
			if given
				then U.div("ar-ans-a", { U.icon("check"), U.text("ar-ans-t", one.answer, "t") }, "a")
				else U.text("ar-ans-a is-none", "(no answer)", "a"),
		}, "a" .. i))
	end
	if timed_out then
		table.insert(rows, U.text("ar-ans-note", "auto-selected after timeout — not a user choice", "note"))
	end
	return U.div("ar-prompt is-answers" .. (if timed_out then " is-timed-out" else ""), {
		U.div("ar-prompt-b", rows, "b"),
		U.text("ar-prompt-meta", (if timed_out then "timed out" else "you answered") .. ago(ctx, at), "meta"),
	}, "p-prompt")
end
-- The drawn height of a node list, overestimated: 31 characters a line
-- (the narrowest card; bytes, so wide glyphs count more) and 20 px a
-- line, a floor per text block, and fixed floors for fields, images,
-- icons and buttons. `Prompt.decorate` uses it to skip the anchor on a
-- card whose text box shows all of it anyway.
local function est_px(nodes: { any }): number
	local px = 0
	for _, node in nodes do
		if type(node) == "table" then
			local p = node.p
			if type(p) == "table" then
				local text = p.text
				if type(text) == "string" and #text > 0 then
					for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
						px += math.ceil((#line + 30) / 31) * 20 + 10
					end
				end
				local class = p.class
				if type(class) == "string" and (string.find(class, "ar-row", 1, true) ~= nil or string.find(class, "ar-btn", 1, true) ~= nil) then
					px += 44
				end
				if p.actions ~= nil or p.act ~= nil then
					px += 44
				end
				local kind = node.k
				if kind == "editor" or kind == "input" or (kind == "el" and p.tag == "input") then
					px += 200
				elseif p.blob ~= nil or p.image ~= nil or kind == "image" then
					px += 300
				elseif kind == "icon" then
					px += 20
				elseif kind == "meter" or kind == "spinner" or kind == "kbd" then
					px += 30
				end
			end
			if node.c ~= nil then
				px += est_px(node.c) + 8
			end
		end
	end
	return px
end

function Prompt.decorate(ctx: C.ViewCtx, agent: C.Agent, child: any)
	local detail = ctx.detail
	if detail == nil or detail.pane ~= agent.pane or detail.stream == nil then
		return
	end
	local stream = detail.stream
	local answers = stream.answers
	local kids = child.c or {}
	if answers ~= nil and #answers > 0 then
		table.insert(kids, 1, answers_bubble(ctx, answers, stream.answers_at, stream.answers_timed_out == true))
	else
		local prompt = stream.prompt
		if prompt == nil or string.find(prompt, "%S") == nil then
			return
		end
		-- Agent prompts name their sender and omit the transport metadata.
		local envelope = Transcript.envelope(prompt)
		local from = Transcript.prefix(prompt)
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
		table.insert(kids, 1, U.div("ar-prompt" .. (if from ~= nil then " is-agent" else ""), {
			U.div("ar-prompt-b", { U.md(prompt, "md") }, "b"),
			U.text("ar-prompt-meta", (from or "you") .. ago(ctx, stream.started), "meta"),
		}, "p-prompt"))
	end
	table.insert(kids, 2, U.el("span", { key = "p-after", class = "ar-prompt-after" }))
	child.c = kids
	child.p.class = (child.p.class or "") .. " ar-has-prompt"
	-- The working stream keeps to its end itself (lib/v_card.luau): no
	-- anchor reveal takes it back to the turn's start.
	if string.find(child.p.class, "ar-s-body", 1, true) ~= nil then
		return
	end
	-- A "start" reveal aligns the anchor at the start of every scrollable
	-- ancestor (Tern 0.9.18): the card's text scroller, which is the peek,
	-- and then the lane, which jams the open card at the lane's top with
	-- its header cut until the roster's next reveal puts it back (0.101.1,
	-- the user: "the whole card janks to the top then back down to position").
	-- A card whose text box shows all of it anyway is skipped here: the
	-- anchor could only scroll the lane there, so no anchor, no jank. The
	-- estimate overcounts (31 characters a line, the narrowest card), so a
	-- skipped card truly fits.
	if est_px(kids) < 240 then
		return
	end
	where[agent.pane] = child.p.key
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
	local key = table.concat({ tostring(agent.pane), agent.lane, tostring(detail.stream.started or 0), tostring(detail.stream.answers_at or 0), ctx.ui.view }, ":")
	if key == shown then
		return nil, shown
	end
	return path_of(agent) .. "." .. box .. ".inner.p-after", key
end

return Prompt
