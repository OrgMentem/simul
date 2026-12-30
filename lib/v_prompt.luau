--!strict
-- The turn's prompt above the response (user, 2026-11-07: "default the card
-- content scrollback starts at the response/work, but the user can scroll up
-- to see their prompt chat-style"; 2026-11-13: "peek uses old scroll up
-- behaviour when response is approx one screen height, else peek is a few
-- lines truncated, tap to expand (like thinking)"). The open card's text
-- scroller (`body`: the working stream or a finished card's message;
-- `scroll`: a dialog's message, question and rows) starts with the prompt as
-- a chat bubble on the right, `you · 7m ago` under it. Two shapes:
--
--   about a box   the response (and a dialog's rows) is at most LONG_LINES
--                 lines: the roster scrolls the text box to its end when the
--                 card opens (Prompt.peek), so the response shows whole and
--                 the bubble's foot peeks in at the top edge, one scroll up.
--   longer        the bubble is cut to CLAMP_LINES lines, a chevron under
--                 it, and nothing scrolls: the card opens at its top. A tap
--                 on the bubble opens it whole, another cuts it again
--                 (`stream-toggle=<pane>:p<turn>`, as a thought opens).
--
-- No `reveal`: a "start" reveal aligns its target in every scrollable
-- ancestor, so an anchor in the card scrolled the lane as well and jammed
-- the open card at the lane's top (0.100.5-0.101.3). A `scroll` op to
-- "end" moves the one scroller it names (sandbox, Tern 0.9.18, 2026-11-13).
-- The working stream is the exception: Tern's scroller holds it at its
-- newest item (lib/v_card.luau), so it draws the bubble and asks for no
-- scroll. Once the user answered an omp `ask` form in the turn, the bubble
-- shows their newest answers instead, laid out as omp's own result: that is
-- the last thing they said. A question they cancelled shows as that, so the
-- agent's text that asked it does not read as a question that failed to load.

local C = require("./contracts")
local Code = require("./code")
local U = require("./ui")
local Model = require("./model")
local Ask = require("./ask")
local Images = require("./images")
local Resend = require("./resend")
local Steps = require("./steps")
local Rewound = require("./rewound")
local RewindPage = require("./rewind_page")
local VCancelled = require("./v_cancelled")
local TurnCopy = require("./turn_copy")

local Prompt = {}

-- A response this many lines or fewer counts as about one text box: the
-- phone's box shows about 16 to 21 lines, the Mac's 17 to 19. Lines are
-- counted at the phone's width (LINE_CHARS), so a Mac card, wider, is
-- shorter than counted and never loses its first line to the scroll.
Prompt.LONG_LINES = 16
-- The cut bubble's lines (cards.css `.ar-prompt.is-cut`), at the bubble's
-- width on the phone (BUBBLE_CHARS).
Prompt.CLAMP_LINES = 3
local LINE_CHARS = 48
local BUBBLE_CHARS = 40

-- The lines a text takes at `width` characters a line (the phone's
-- LINE_CHARS when nil): each of its lines wraps, and an empty line (a
-- paragraph's gap) counts half. lib/v_card.luau counts earlier replies too.
-- A reference definition draws nothing, nor does the gap after it, so
-- neither counts. A fence's lines are code, never definitions: a line that
-- starts with three backticks or tildes opens or closes one (near enough
-- for a count).
function Prompt.text_lines(text: string, width: number?): number
	local w = width or LINE_CHARS
	local n = 0
	local definition = Code.definitions()
	local after_definition, in_fence = false, false
	for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
		local len = utf8.len(line) or #line
		local fence = string.find(line, "^%s*```") ~= nil or string.find(line, "^%s*~~~") ~= nil
		if fence then
			in_fence = not in_fence
			definition(line, true)
		end
		if not fence and not in_fence and definition(line) then
			after_definition = true
		elseif len == 0 and after_definition and not in_fence then
			after_definition = true
		else
			after_definition = false
			n += if len == 0 then 0.5 else math.ceil(len / w)
		end
	end
	return n
end
local text_lines = Prompt.text_lines

-- The words a node draws: Simul's own `text`, or the spans of omp's drawer
-- (lib/v_drawer.luau): a text node's `spans`, a row's or a button's `label`
-- and a row's `detail` after it.
local function node_text(node: any): string?
	local p = node.p
	if type(p.text) == "string" then
		return p.text
	end
	if p.spans ~= nil then
		return Ask.spans_text(p.spans)
	end
	if p.label ~= nil then
		local label = Ask.spans_text(p.label)
		return if p.detail ~= nil then label .. " " .. Ask.spans_text(p.detail) else label
	end
	return nil
end

-- The lines a list of nodes takes at `width` characters a line: their
-- texts, and two lines for each button (a dialog's row, a quick reply, a
-- row of omp's drawer) and field. The fence's own lines stand for the
-- native code head. omp's drawer counts too: its words are spans, and
-- without them a long form counted as a short one, so its card opened at
-- its end, past the response and the question.
local function lines_of(nodes: { any }, width: number): number
	local n = 0
	for _, node in nodes do
		if type(node) == "table" and type(node.p) == "table" then
			local text = node_text(node)
			if text ~= nil and text ~= "" then
				n += text_lines(text, width)
			end
			local p = node.p
			if p.tag == "button" or node.k == "button" or node.k == "item" or node.k == "editor" or node.k == "input" then
				n += 2
			end
			if node.c ~= nil then
				n += lines_of(node.c, width)
			end
		end
	end
	return n
end

-- Which scroller of each pane is to open at its end in the render under
-- way (`top`: at its top instead): a roster calls Prompt.begin before its
-- render and Prompt.peek right after it, in the same call, so two rosters
-- never see each other's. What was scrolled lives on each roster
-- (`view_state.prompt_shown`).
local where: { [number]: string } = {}
local top: { [number]: boolean } = {}
-- The prompt bubble's pen and rewind as hold-menu entries, by pane
-- (Prompt.held), from the same render.
local held: { [number]: { any } } = {}

function Prompt.begin()
	where = {}
	top = {}
	held = {}
end

-- What the open card's prompt bubble of `pane` offers in its hold menu
-- besides its copy (Tern's own chat menu has Edit & resend and Rewind to
-- here… on a prompt): the pen's act and the rewind page. Nil for none.
function Prompt.held(pane: number): { any }?
	return held[pane]
end

local function ago(ctx: C.ViewCtx, at: number?): string
	return if at == nil then "" else "· " .. Model.age(math.max(0, ctx.now - at), true)
end

-- The line under the bubble: who sent it and when. One row at any width: a
-- long sender's name gives way to the time and the buttons after it (user,
-- 2026-12-23, of a rewind button on a row of its own).
-- (An old turn's line comes whole: lib/v_history.luau `meta`.)
local function meta_line(ctx: C.ViewCtx, who: string, at: number?): any
	return U.el("span", { class = "ar-prompt-meta", key = "meta" }, {
		U.el("span", { class = "ar-prompt-who", key = "who", title = who, text = who }),
		U.text("ar-prompt-when", ago(ctx, at), "t"),
	})
end

-- The answers to the turn's newest `ask`, laid out as omp's own result
-- shows them: each question over its answer with a check (a multi-select's
-- labels joined with ", ", typed text as `Other: …`, a textarea's lines as
-- written), `(no answer)` for a field left empty, and omp's note when its
-- timeout submitted the form's preselected values instead of the user.
function Prompt.answers_bubble(answers: { C.Answer }, timed_out: boolean, meta: any): any
	local rows: { any } = {}
	for i, one in answers do
		local given = string.find(one.answer, "%S") ~= nil
		table.insert(rows, U.div("ar-ans", {
			U.text("ar-ans-q", string.gsub(one.question, "%s+", " "), "q"),
			if given
				then U.div("ar-ans-a", { U.icon("check"), U.text("ar-ans-t", one.answer, "t") }, "a")
				else U.text("ar-ans-a is-none", "(No answer)", "a"),
		}, "a" .. i))
	end
	if timed_out then
		table.insert(rows, U.text("ar-ans-note", "omp chose the preset answers", "note"))
	end
	return U.div("ar-prompt is-answers" .. (if timed_out then " is-timed-out" else ""), {
		U.div("ar-prompt-b", rows, "b"),
		meta,
	}, "p-prompt")
end

-- The user cancelled the turn's newest `ask` (omp's Esc or the card's
-- Cancel): the agent got no answer, so its text above may still ask for one
-- (2026-11-27, SWITCH: "why isnt the question loading (i saw it before)?").
-- `minus`, as a cancelled call in the stream (lib/v_stream.luau).
function Prompt.cancelled_bubble(meta: any): any
	return U.div("ar-prompt is-cancelled", {
		U.div("ar-prompt-b", {
			U.div("ar-ans-a is-none", { U.icon("minus"), U.text("ar-ans-t", "Question cancelled", "t") }, "a"),
		}, "b"),
		meta,
	}, "p-prompt")
end

-- The pen beside the time of your own prompt (0.343.0, lib/resend.luau): the
-- message goes to the field for an edit, and nothing reaches omp until the
-- send. Only for an omp at its prompt or working, with no send of the
-- card's on its way or waiting in omp's queue (omp drops its queue when it
-- rewinds), and a message the card holds whole (LIMIT.prompt cuts a longer
-- one). A pane Tern hibernated has it too: the send wakes the agent first.
-- The pen names the turn it stands under (`rewind-edit=<pane>:<turn
-- start>`), so a tap on a card drawn before the next prompt came does
-- nothing. It is lit while you edit (a tap cancels), and breathes while omp
-- rewinds (C11). A keep-typing tap (U.keep_tap): the phone's keyboard comes
-- up with the tap, and stays for the edit in the field. The pen takes the
-- click too (`none`, which keeps the field), so the card body's own click
-- under it (`card=`, a tap that leaves the field) never fires.
local PENDING: { [string]: boolean } = { sending = true, queued = true, confirming = true }

local function edit_pen(ctx: C.ViewCtx, agent: C.Agent, started: number?, whole: boolean): (any?, string?, string?)
	if not whole or (agent.program ~= nil and agent.program ~= "omp") or agent.parked or (agent.state ~= "idle" and agent.state ~= "working") then
		return nil, nil, nil
	end
	local draft = ctx.ui.drafts[tostring(agent.pane)]
	-- A row that omp holds blocks it (lib/reply.luau `newest_held`), but while
	-- you edit, the pen is the way out, beside any row too.
	if draft ~= nil and (PENDING[draft.state] or (draft.resend == nil and require("./reply").newest_held(draft) ~= nil) or draft.stopping or draft.after_turn) then
		return nil, nil, nil
	end
	local resend = if draft ~= nil then draft.resend else nil
	local going = resend ~= nil and resend.going ~= nil
	local label = if going then "Rewinding to before this message"
		elseif resend ~= nil then "Cancel the edit"
		else "Edit this message"
	local act = "rewind-edit=" .. tostring(agent.pane) .. ":" .. string.format("%.3f", started or 0)
	local pen = U.keep_tap(U.ibutton("edit", "pen", label, act, "ar-qbtn" .. (if going then " is-flying" elseif resend ~= nil then " is-on" else "")), act)
	pen.p.actions = { click = "none" }
	return pen, if going then nil else act, label
end

-- Copies the prompt as its sender wrote it, whoever sent it, or your answers
-- where they stand in its place: the hold menu's Copy prompt and Copy
-- answers, one tap away. Its check pops on the button (C11), by
-- the origin its act names (`q<pane>`, lib/fx.luau). While you type it is a
-- keep-typing tap, as the pen (U.keep_tap). Nil when this Mac does not read
-- the agent's turn, or the prompt has no words.
local function copy_button(ctx: C.ViewCtx, agent: C.Agent, part: string): any?
	if (if part == "answers" then TurnCopy.answers(agent.pane) else TurnCopy.prompt(agent.pane)) == nil then
		return nil
	end
	local origin = "q" .. tostring(agent.pane)
	local stamp = if ctx.copied ~= nil then ctx.copied[origin] else nil
	local act = "copy-" .. part .. "=" .. origin .. "|" .. tostring(agent.pane)
	local button = U.ibutton("b", "copy", if part == "answers" then "Copy your answers" else "Copy this message", act, "ar-qbtn")
	if ctx.ui.editing ~= nil or ctx.ui.search_open == true then
		-- The field over it only keeps the typing; the copy is the click, so a
		-- press dragged off the button copies nothing.
		button = U.keep_tap(button, "stay")
		button.p.actions = { click = act }
	end
	local kids: { any } = { button }
	if stamp ~= nil then
		table.insert(kids, U.copied_mark(stamp))
	end
	return U.el("span", { key = "copy", class = "ar-copy-at" }, kids)
end

-- The rewind to before this message (lib/v_history.luau), beside the pen: under
-- the prompt whoever sent it, where omp can go there.
local function rewind_button(ctx: C.ViewCtx, agent: C.Agent): any?
	local drafts = ctx.ui.drafts
	if not RewindPage.can(agent, if drafts ~= nil then drafts[tostring(agent.pane)] else nil) or not require("./v_history").offers(ctx, agent) then
		return nil
	end
	return U.ibutton("rw", "rewind", "Rewind to before this", "hist-rewind=" .. tostring(agent.pane), "ar-qbtn")
end

-- A rewind made in omp's own pane (lib/rewound.luau; the card's field shows
-- the message it gave back): a mark at the end of the text box says so, with
-- Undo, omp 19.4's `/resume` of the session it left (`rewound_undo`). A
-- rewind that stayed in its session (omp 19.5) has no Undo here: omp's own
-- Undo and its rewind page undo it. Not for a card's own resend
-- (`rewound_card`, in every roster), nor once this card sent the message.
-- The Undo names the rewind it stands for (Rewound.key). omp keeps what it
-- left whole (omp 19.4 the old session, omp 19.5 a branch): the words say
-- "a copy".
local function rewind_mark(ctx: C.ViewCtx, agent: C.Agent): any?
	local back = agent.rewound
	if back == nil or agent.rewound_card == true then
		return nil
	end
	local drafts = ctx.ui.drafts
	local draft = if drafts ~= nil then drafts[tostring(agent.pane)] else nil
	if draft ~= nil and (draft.resend ~= nil or (draft.rewound_off == back and draft.state ~= "draft")) then
		return nil
	end
	local quote = U.clip((string.gsub(back, "%s+", " ")), 60)
	local kids: { any } = {
		U.icon("history"),
		U.div("ar-rewind-t", {
			U.text("ar-rewind-h", "Rewound in omp's pane", "h"),
			U.text("ar-rewind-s", "omp went back to before “" .. quote .. "” and keeps a copy", "s"),
		}, "t"),
	}
	if agent.rewound_undo == true then
		table.insert(kids, U.button("undo", "Undo", "rewind-undo=" .. tostring(agent.pane) .. ":" .. Rewound.key(back, agent.rewound_in), { class = "ar-press" }))
	end
	return U.el("div", { class = "ar-rewind", key = "rewind", title = "Undo it in omp's pane, or find the first version on omp's rewind page (Esc Esc)" }, kids)
end

-- The band over a resend's turn (lib/resend.luau): what the send takes out
-- of the conversation, that a working turn stops, and that its file edits
-- stay on disk (omp does not revert files).
local function resend_band(agent: C.Agent, stream: C.Stream, work: C.Work?): any
	local steps, edits, unsure = Resend.counts(stream, work)
	local working = agent.state == "working"
	local replaced = if working and steps ~= nil and steps > 0 then "this message and the " .. U.plural(steps, "step", "steps") .. " after it"
		elseif working then "this message and the work after it"
		else "this message and its reply"
	local rows: { any } = {
		U.div("ar-resend-r", { U.icon("history"), U.text("", "Send replaces " .. replaced .. "; omp keeps a copy", "t") }, "r1"),
	}
	if working then
		table.insert(rows, U.div("ar-resend-r is-warn", { U.icon("stop"), U.text("", "Send stops the current turn", "t") }, "r2"))
	end
	local stay = Steps.edits_stay(edits, unsure)
	if stay ~= nil then
		table.insert(rows, U.div("ar-resend-r", { U.icon("file"), U.text("", stay, "t") }, "r3"))
	end
	return U.div("ar-resend", rows, "resend")
end

-- Card.member: the open card's `body` or `scroll` child, before it is wrapped.
-- Whether it is long (more than about a box), and whether your answers stand
-- between its replies. `over`: a turn that another one follows now, so its
-- message has no buttons here, and no menu (lib/v_history.luau).
function Prompt.decorate(ctx: C.ViewCtx, agent: C.Agent, child: any, over: boolean?): (boolean, boolean)
	local detail = ctx.detail
	if detail == nil or detail.pane ~= agent.pane or detail.stream == nil then
		return false, false
	end
	local stream = detail.stream
	local answers = stream.answers
	local kids = child.c or {}
	-- A rewind in omp's pane ends the text box, after the turn it went back
	-- to, right over the field that holds the message.
	local mark = if over then nil else rewind_mark(ctx, agent)
	if mark ~= nil then
		table.insert(kids, mark)
		child.c = kids
	end
	local long = lines_of(kids, LINE_CHARS) > Prompt.LONG_LINES
	-- Your answers go where you gave them: after the replies omp wrote before
	-- them, and in a turn that runs after its work before them (`ar-pre-ans`,
	-- lib/v_card.luau open_text, lib/v_stream.luau); your prompt goes first.
	local pre_at = 1
	for i, kid in kids do
		if type(kid) == "table" and type(kid.p) == "table" and type(kid.p.class) == "string"
			and string.find(kid.p.class, "ar-pre-ans", 1, true) ~= nil then
			pre_at = i + 1
		end
	end
	local bubble: any
	local id = "p" .. tostring(stream.answers_at or stream.started or 0)
	local opened = ctx.ui.folds ~= nil and ctx.ui.folds[tostring(agent.pane) .. ":" .. id] == true
	local cuttable: boolean
	local thumbs_node: any = nil
	local pen: any = nil
	local rewind: any = nil
	local copy: any = nil
	local pen_act: string?, pen_label: string? = nil, nil
	local edited = false
	local resend: C.Resend? = nil
	-- A cancel the card shows in its question box (lib/v_cancelled.luau)
	-- leaves your prompt on top.
	local answered = true
	if stream.answers_cancelled == true and not VCancelled.shows(detail) then
		bubble = Prompt.cancelled_bubble(meta_line(ctx, "You", stream.answers_at))
		cuttable = false
	elseif answers ~= nil and #answers > 0 then
		local timed_out = stream.answers_timed_out == true
		bubble = Prompt.answers_bubble(answers, timed_out, meta_line(ctx, if timed_out then "Timed out" else "You answered", stream.answers_at))
		copy = if over then nil else copy_button(ctx, agent, "answers")
		cuttable = long and lines_of(bubble.c[1].c, BUBBLE_CHARS) > Prompt.CLAMP_LINES
	else
		answered = false
		local prompt = stream.prompt
		if prompt == nil or string.find(prompt, "%S") == nil then
			return long, false
		end
		local clipped = U.clipped(prompt, C.LIMIT.prompt)
		-- Agent prompts name their sender and omit the transport metadata.
		-- A `/collab` guest chose the name, so "(guest)" keeps it apart from
		-- "You" and from an agent's name.
		local irc = stream.start_irc
		local raw = irc ~= nil or stream.guest ~= nil
		local from: string?
		if irc ~= nil then
			from = irc.label or ("Agent " .. irc.from)
		elseif stream.guest ~= nil then
			from = stream.guest .. " (guest)"
		else
			from, prompt = TurnCopy.body(prompt)
		end
		-- The images it names show as thumbnails over the bubble, in place of
		-- their `@` paths (lib/images.luau). A guest's paths are of another
		-- machine.
		local thumbs: any
		if not raw and agent.remote == nil then
			local text: string
			thumbs, text = Images.sent(ctx, prompt)
			prompt = if thumbs ~= nil then (string.match(text, "^%s*(.-)%s*$") or text) else text
		end
		cuttable = long and text_lines(prompt, BUBBLE_CHARS) > Prompt.CLAMP_LINES
		bubble = U.div("ar-prompt" .. (if from ~= nil then " is-agent" else ""), {
			U.div("ar-prompt-b" .. (if string.find(prompt, "%S") == nil then " is-empty" else ""), {
				U.agent_md(agent, prompt, "md", clipped or (cuttable and not opened) or thumbs ~= nil),
			}, "b"),
			meta_line(ctx, from or "You", stream.started),
		}, "p-prompt")
		thumbs_node = thumbs
		copy = if over then nil else copy_button(ctx, agent, "prompt")
		if from == nil and not over then
			pen, pen_act, pen_label = edit_pen(ctx, agent, stream.started, not clipped)
			local drafts = ctx.ui.drafts
			resend = Resend.live(if drafts ~= nil then drafts[tostring(agent.pane)] else nil, stream)
			edited = Resend.edited(agent.pane, stream)
		end
		if resend ~= nil then
			bubble.p.class ..= " is-resend"
		end
	end
	-- (Under your answers it is lib/v_history.luau's, which knows their place.)
	rewind = if answered or over then nil else rewind_button(ctx, agent)
	-- A tap opens or cuts a long response's bubble of more than CLAMP_LINES
	-- lines; a chevron after its time says which. The pen follows; a message
	-- a resend sent reads "edited".
	if cuttable or pen ~= nil or rewind ~= nil or copy ~= nil or edited then
		local foot: { any } = bubble.c[2].c
		if cuttable then
			bubble.p.class ..= if opened then " is-cuttable is-open" else " is-cuttable is-cut"
			bubble.p.actions = { click = "stream-toggle=" .. tostring(agent.pane) .. ":" .. id }
			table.insert(foot, U.icon(if opened then "chev" else "chev-r"))
		end
		if edited then
			-- Undo: omp 19.4's `/resume` of the session the resend's rewind
			-- left (lib/rewound.luau Rewound.resent_from), once the turn is
			-- over. A resend whose rewind stayed in its session (omp 19.5)
			-- has none (`resend_undo`).
			local badge: { any } = { U.icon("history"), U.text("", "edited", "t") }
			if agent.state ~= "working" and agent.resend_undo == true then
				table.insert(badge, U.button("undo", "Undo", "resend-undo=" .. tostring(agent.pane), { class = "ar-prompt-undo ar-press", title = "Go back to the first version" }))
			end
			table.insert(foot, U.el("span", { key = "edited", class = "ar-prompt-edited", title = "You edited and resent this message; omp keeps the first version. Find it on omp's rewind page (Esc Esc)" }, badge))
		end
		if copy ~= nil then
			table.insert(foot, copy)
		end
		if rewind ~= nil then
			table.insert(foot, rewind)
		end
		if pen ~= nil then
			table.insert(foot, pen)
		end
	end
	if thumbs_node ~= nil then
		table.insert(bubble.c, 1, thumbs_node)
	end
	if over then
		table.insert(kids, if answered then pre_at else 1, bubble)
		child.c = kids
		return long, answered and pre_at > 1
	end
	local extra: { any } = {}
	if pen_act ~= nil then
		table.insert(extra, { id = pen_act, label = if pen_label == "Edit this message" then "Edit & resend" else pen_label })
	end
	if rewind ~= nil then
		table.insert(extra, { id = "hist-rewind=" .. tostring(agent.pane), label = "Rewind to before this…" })
	end
	held[agent.pane] = if #extra > 0 then extra else nil
	if resend ~= nil then
		-- The turn the send takes out of the conversation dims under the
		-- band that says so (lib/resend.luau); each part keeps its path, so a
		-- dialog's field there keeps its focus.
		for _, kid in kids do
			if type(kid) == "table" and type(kid.p) == "table" then
				kid.p.class = (if type(kid.p.class) == "string" then kid.p.class .. " " else "") .. "ar-resend-dim"
			end
		end
		table.insert(kids, 1, resend_band(agent, stream, detail.work))
	end
	table.insert(kids, if answered then pre_at else 1, bubble)
	child.c = kids
	-- About a box of response opens at its end, the prompt one scroll up.
	-- The working stream keeps to its end itself (lib/v_card.luau). Answers
	-- between replies open it at its top instead: the reply above them would
	-- sit past the top edge, out of view. A long box has no peek either way,
	-- so the place you left it in stays (lib/scroll_memory.luau).
	-- A card that holds the whole conversation opens where that rests
	-- (lib/v_history.luau).
	local between = answered and pre_at > 1
	if not long and string.find(child.p.class, "ar-s-body", 1, true) == nil and not require("./v_history").can(agent) then
		where[agent.pane] = child.p.key
		if between then top[agent.pane] = true end
	end
	return long, between
end

-- Why an open card of an agent on another host shows less than a local one,
-- or something older, over its text. Nothing while its feed comes.
local REMOTE: { [string]: string } = {
	offline = "%s is offline. This is what it last sent.",
	silent = "Simul on %s does not answer. This is what it last sent.",
	mute = "Simul on %s does not answer. Install or update it there to see your prompt, to-dos and tools here.",
	here = "Update Tern on this computer to 1.0.3 or later to see your prompt, to-dos and tools here.",
	missing = "Install Simul on %s to see your prompt, to-dos and tools here.",
	old = "Update Simul on %s to see your prompt, to-dos and tools here.",
	tern = "Update Tern on %s to see your prompt, to-dos and tools here.",
	nofeed = "Restart omp on %s with Simul's feed to see your prompt, to-dos and tools here.",
	clock = "The clock on %s is wrong by more than 30 seconds. Correct it to see your prompt, to-dos and tools here.",
}

-- Where the newest turn begins in the card's text (lib/v_history.luau
-- `decorate`): its list and place, or where the messages of other agents since
-- begin when the text is those alone; nil when it ends at an older turn.
-- The text without a conversation is that turn alone.
local function newest_turn(child: any): ({ any }?, number)
	local kids: { any } = child.c or {}
	child.c = kids
	if string.find(child.p.class or "", " ar-hist-e", 1, true) == nil then return kids, 1 end
	for i, node in kids do
		local class = if node.p ~= nil then node.p.class or "" else ""
		if string.find(class, "ar-hist-mine", 1, true) ~= nil then return node.c, 1 end
		if class == "ar-hist-start" then return kids, i + 1 end
		if class == "ar-hist-from" then
			local since = false
			for _, inner in node.c do
				local own = if inner.p ~= nil then inner.p.class or "" else ""
				if string.find(own, "ar-hist-mine", 1, true) ~= nil then return inner.c, 1 end
				since = since or string.find(own, "ar-hist-lead", 1, true) ~= nil
			end
			if since then return node.c, 1 end
		end
	end
	return nil, 1
end

-- It stands at the newest turn, which is what the host last sent. At the top of
-- a text it would stay in view while older turns join under it, and those would
-- push away what you read.
function Prompt.remote(agent: C.Agent, child: any)
	local remote = agent.remote
	local words = if remote ~= nil then REMOTE[remote.state] else nil
	if remote == nil or words == nil then return end
	local list, at = newest_turn(child)
	if list == nil or (list[at] ~= nil and list[at].p ~= nil and list[at].p.key == "remote") then return end
	-- A host's name can hold a `%`: it goes in as the argument, never the pattern.
	table.insert(list, at, U.text("ar-card-note", string.format(words, remote.host), "remote"))
end

-- After the roster's render: the dot path of the open card's text box to
-- scroll to its end (or its top, the third value) when the card opened, its
-- turn or lane changed, its box
-- moved to another place in the agents view (a crew that formed, broke up
-- or changed lanes: Tern's node is new; the projects view draws no crew, and
-- its paths cost a layout), the view changed or the window resized (the
-- roster clears `shown`), and the key to keep as `shown`. A box's place is
-- its card's path and a crew member's key (Card.box_key): a card's own
-- `body` and `scroll` can swap within one turn (a dialog that loads), and
-- that keeps the one peek. Only a box this render marked counts; a card
-- without one (no prompt, a long response, held closed by a lane move)
-- keeps nothing.
function Prompt.peek(ctx: C.ViewCtx, agent: C.Agent?, shown: string?, path_of: (C.Agent) -> string): (string?, string?, string)
	local detail = ctx.detail
	local box = if agent ~= nil then where[agent.pane] else nil
	if agent == nil or box == nil or detail == nil or detail.pane ~= agent.pane or detail.stream == nil then
		return nil, nil, "end"
	end
	local edge = if top[agent.pane] then "start" else "end"
	local place = if ctx.ui.view == "agents" then path_of(agent) .. (if box == "body" or box == "scroll" then "" else "." .. box) else nil
	local key = table.concat({ tostring(agent.pane), agent.lane, tostring(detail.stream.started or 0), tostring(detail.stream.answers_at or 0), ctx.ui.view, place or "", edge }, ":")
	if key == shown then
		return nil, shown, edge
	end
	return path_of(agent) .. "." .. box .. ".inner", key, edge
end

return Prompt
