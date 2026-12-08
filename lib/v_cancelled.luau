--!strict
-- The question you cancelled, on the open card of the turn it ended (user,
-- 2026-12-08: "currently the card disappears and re-enters the queue, but with
-- no context"). omp aborts the turn when you cancel its `ask`, so the turn has
-- no final message: the card showed only its "Question cancelled" bubble, and
-- an ask whose text was all in its form showed nothing of what it asked. The
-- card now shows what the agent said with the question (the roster's
-- `detail.text`), then the question itself, dimmed, in a box headed by the
-- cancel (Transcript.cancelled_ask): the form's text, each question and its
-- options, in the order omp drew them. You can still answer it in your own
-- words in the reply field.
--
-- PROTOTYPE (cancelled ask): `VCancelled.design` picks how the card draws it
-- (prototype/cancelled/proto.luau sets it from the bar):
--   today   today's card: the cancelled bubble alone, nothing of the ask
--   a       the question kept: your prompt's bubble on top, what the agent
--           said, the question box headed "Question cancelled · You · 2m"
--   b       folded: today's bubble on top, what the agent said, the box
--           folded to its first question (a tap opens it)

local C = require("./contracts")
local Model = require("./model")
local U = require("./ui")

local VCancelled = {}

VCancelled.design = "a"

-- Whether the card shows the cancelled ask in place of today's bubble alone.
function VCancelled.shows(detail: C.Detail?): boolean
	return VCancelled.design ~= "today" and detail ~= nil and detail.cancelled ~= nil
end

-- Whether the prompt's bubble stays on top (design a): the box says the cancel.
function VCancelled.keeps_prompt(detail: C.Detail?): boolean
	return VCancelled.design == "a" and VCancelled.shows(detail)
end

-- Markdown's own characters in the form's plain text, escaped so the text
-- shows as written.
local function escape(text: string): string
	return (string.gsub(text, "([\\`*_%[%]<>#|])", "\\%1"))
end

local function spans_md(spans: { any }?): string
	local out: { string } = {}
	for _, span in spans or {} do
		local text = if type(span.text) == "string" then span.text else ""
		if text == "" then continue end
		local style = span.style
		if style == "code" then
			table.insert(out, "`" .. string.gsub(text, "`", "'") .. "`")
		elseif style == "strong" then
			table.insert(out, "**" .. escape(text) .. "**")
		elseif style == "em" then
			table.insert(out, "*" .. escape(text) .. "*")
		else
			table.insert(out, escape(text))
		end
	end
	return (string.gsub(table.concat(out), "%s+", " "))
end

local function trim(text: string): string
	return string.match(text, "^%s*(.-)%s*$") or text
end

-- One field as Markdown: its question in bold (unless the section's title
-- said it), then its options as a list, or a text field's placeholder.
local function field_md(field: any, title: string): { string }
	local out: { string } = {}
	local question = trim(field.question or "")
	if question ~= "" and question ~= title then
		table.insert(out, "**" .. escape(question) .. "**")
	end
	if field.kind == "text" then
		local hint = trim(field.placeholder or "")
		table.insert(out, "*" .. (if hint ~= "" then escape(hint) else "Your own words") .. "*")
	else
		local items: { string } = {}
		for _, option in field.options or {} do
			local label = trim(option.label or "")
			if label ~= "" then
				table.insert(items, "- " .. escape(label))
			end
		end
		if #items > 0 then
			table.insert(out, table.concat(items, "\n"))
		end
	end
	return out
end

-- The form as omp drew it (Form.parse_parts): each section's title, its text
-- and lists, and its fields with their options. A `<pre>`, a table or a
-- picture shows in omp's pane only.
local function form_md(form: any): string
	local out: { string } = {}
	for _, tab in form.tabs or {} do
		for _, part in tab.parts or {} do
			local title = trim(spans_md(part.title))
			if title ~= "" and part.start == 0 then
				table.insert(out, "**" .. title .. "**")
			end
			for _, block in part.blocks or {} do
				if block.kind == "text" then
					local line = trim(spans_md(block.spans))
					if line ~= "" then
						table.insert(out, if block.heading then "**" .. line .. "**" else line)
					end
				elseif block.kind == "list" then
					local items: { string } = {}
					for i, item in block.items or {} do
						local line = trim(spans_md(item))
						if line ~= "" then
							table.insert(items, (if block.ordered then tostring(i) .. ". " else "- ") .. line)
						end
					end
					if #items > 0 then
						table.insert(out, table.concat(items, "\n"))
					end
				elseif block.kind == "field" and block.field ~= nil then
					local field = form.fields[block.field]
					if field ~= nil then
						for _, line in field_md(field, title) do
							table.insert(out, line)
						end
					end
				end
			end
		end
	end
	return table.concat(out, "\n\n")
end

local function dialog_md(dialog: C.Dialog): string
	local out = { "**" .. escape(trim(dialog.question)) .. "**" }
	local items: { string } = {}
	for _, option in dialog.options do
		table.insert(items, "- " .. escape(option))
	end
	if #items > 0 then
		table.insert(out, table.concat(items, "\n"))
	end
	return table.concat(out, "\n\n")
end

-- The question's first line for the folded box: the form's first question.
local function first_question(cancelled: C.CancelledAsk): (string?, number)
	local form = cancelled.form
	if form ~= nil and form.fields ~= nil and #form.fields > 0 then
		return trim(form.fields[1].question or ""), #form.fields - 1
	end
	if cancelled.dialog ~= nil then
		return trim(cancelled.dialog.question), 0
	end
	return nil, 0
end

-- The box under what the agent said, or nil when the ask left nothing to
-- show (an ask of a kind the card cannot read: a swipe deck).
function VCancelled.block(ctx: C.ViewCtx, agent: C.Agent, cancelled: C.CancelledAsk): any?
	local text = if cancelled.form ~= nil then form_md(cancelled.form)
		elseif cancelled.dialog ~= nil then dialog_md(cancelled.dialog)
		else ""
	if text == "" then
		return nil
	end
	local when = if cancelled.at ~= nil then "You · " .. Model.age(math.max(0, ctx.now - cancelled.at), true) else "You"
	if VCancelled.design == "b" then
		local id = "cxl"
		local key = tostring(agent.pane) .. ":" .. id
		local open = ctx.ui.folds ~= nil and ctx.ui.folds[key] == true
		local question, more = first_question(cancelled)
		local head = U.el("div", { key = "h", class = "ar-cxl-h is-tap", actions = { click = "stream-toggle=" .. key } }, {
			U.icon(if open then "chev" else "chev-r"),
			U.text("ar-cxl-l", if open or question == nil or question == "" then "The question you cancelled"
				else question .. (if more > 0 then " · " .. U.plural(more, "more question", "more questions") else ""), "l"),
		})
		return U.div("ar-cxl is-b" .. (if open then " is-open" else " is-folded"), {
			head,
			if open then U.div("ar-cxl-b", { U.md(text, "md", agent.cwd) }, "b") else nil,
		}, "cxl")
	end
	return U.div("ar-cxl", {
		U.div("ar-cxl-h", {
			U.icon("minus"),
			U.text("ar-cxl-l", "Question cancelled", "l"),
			U.text("ar-cxl-when", when, "when"),
		}, "h"),
		U.div("ar-cxl-b", { U.md(text, "md", agent.cwd) }, "b"),
	}, "cxl")
end

return VCancelled
