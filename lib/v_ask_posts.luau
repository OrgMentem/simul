--!strict
-- The agent's text before an open ask, drawn as its posts (user, 2026-12-09:
-- "much of the text that appears before an ask should probably be collapsed
-- … much of this is like process type responses"). omp's `ask` rules put
-- what you need to decide in the form, so the messages the turn wrote since
-- the last answer (`detail.posts`, lib/transcript.luau `Transcript.ask_posts`)
-- are history: one line folds them, with their count and the first sentence
-- of the newest, and a tap opens them, each under its time. An ask whose form
-- says little of its own (no html, or under Form.has_context's bar) keeps the
-- message that holds the call open under the fold: its text is the context.

local C = require("./contracts")
local Model = require("./model")
local U = require("./ui")
local trim = require("./trim")

local VAskPosts = {}

-- A fold line's summary shows at most two lines (cards.css `.ar-aposts-lead`);
-- this only keeps a huge first line out of the node.
local LEAD_BYTES = 280

-- At most LEAD_BYTES, cut on a character boundary with "…".
local function clip(text: string): string
	if #text <= LEAD_BYTES then
		return text
	end
	local at = LEAD_BYTES - 3
	while at > 0 and bit32.band(string.byte(text, at + 1) or 0, 0xC0) == 0x80 do
		at -= 1
	end
	return string.sub(text, 1, at) .. "…"
end

-- A line without a link's or image's target, bold, `*` italics or code ticks.
local function unmark(line: string): string
	local l = string.gsub(line, "!?%[([^%]]*)%]%([^%)]*%)", "%1")
	l = string.gsub(l, "[*`]", "")
	return (string.gsub(l, "__", ""))
end

-- The first sentence of a post's first line of prose, its Markdown marks
-- gone: a quote or list marker, a link's or image's target, bold, italics
-- with `*` and code ticks. Code fences and what they hold, table rows and
-- rules are skipped; a heading is used only when no prose follows it. ""
-- when the post has no prose.
function VAskPosts.lead(text: string): string
	local fenced = false
	local heading: string? = nil
	for line in string.gmatch(text, "[^\n]+") do
		local l = trim(line)
		if string.sub(l, 1, 3) == "```" or string.sub(l, 1, 3) == "~~~" then
			fenced = not fenced
		elseif not fenced and string.match(l, "^#+%s") ~= nil then
			heading = heading or (string.gsub(l, "^#+%s+", ""))
		elseif not fenced and l ~= "" and string.sub(l, 1, 1) ~= "|" and string.match(l, "^[-=*_ ]+$") == nil then
			l = string.gsub(l, "^>%s*", "")
			l = string.gsub(l, "^[-*+]%s+", "")
			l = string.gsub(l, "^%d+[.)]%s+", "")
			l = unmark(l)
			return clip(string.match(l, "^(.-[%.!?])%s") or l)
		end
	end
	return if heading ~= nil then clip(unmark(heading)) else ""
end

-- The fold's id: the newest folded post's length and head, and how many it
-- folds, so a new post or a new ask starts it closed again.
local function fold_id(text: string, n: number): string
	local h = #text
	for i = 1, math.min(#text, 160) do
		h = (h * 33 + string.byte(text, i)) % 2147483647
	end
	return "q" .. tostring(h) .. "." .. tostring(n)
end

-- The nodes the open asking card shows in place of its whole text; nil when
-- the detail has no posts (a text from the window's read): the card then
-- draws the text whole.
function VAskPosts.nodes(ctx: C.ViewCtx, agent: C.Agent, detail: C.Detail): { any }?
	local posts = detail.posts
	if posts == nil or #posts == 0 then
		return nil
	end
	local last = posts[#posts]
	local keep = last.own == true and detail.form_context ~= true
	local n = if keep then #posts - 1 else #posts
	local out: { any } = {}
	if n > 0 then
		local newest = posts[n]
		local key = tostring(agent.pane) .. ":" .. fold_id(newest.text, n)
		local open = ctx.ui.folds ~= nil and ctx.ui.folds[key] == true
		local head_kids: { any } = {
			U.el("span", { class = "ar-earlier-chev ar-aposts-chev", key = "chev" }, { U.icon(if open then "chev-up" else "chev") }),
			U.text("ar-aposts-n", if n == 1 then "1 message" else tostring(n) .. " messages", "n"),
		}
		local lead = if open then "" else VAskPosts.lead(newest.text)
		if lead ~= "" then
			table.insert(head_kids, U.text("ar-aposts-lead", lead, "lead"))
		end
		local head = U.div("ar-aposts-h", head_kids, "h")
		head.p.actions = { click = "stream-toggle=" .. key }
		local kids: { any } = { head }
		if open then
			for i = 1, n do
				local post = posts[i]
				local items: { any } = {}
				if post.at ~= nil then
					table.insert(items, U.text("ar-aposts-at", Model.age(ctx.now - post.at, true), "at"))
				end
				table.insert(items, U.agent_md(agent, post.text, "md", false))
				table.insert(kids, U.div("ar-apost", items, "p" .. i))
			end
		end
		table.insert(out, U.div("ar-aposts" .. (if open then " is-open" else ""), kids, "posts"))
	end
	if keep then
		table.insert(out, U.agent_md(agent, last.text, "text", false))
	end
	return out
end

return VAskPosts
