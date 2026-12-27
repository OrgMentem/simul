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
--
-- Where the card holds the conversation (lib/v_history.luau), the turn's work
-- up to the question stands over it, one scroll up, as the working card showed
-- it (`VAskPosts.work`). The fold over the question then has only the `out://`
-- posts, and one at the start of the work the messages older than the items
-- that the stream keeps.

local C = require("./contracts")
local Model = require("./model")
local U = require("./ui")
local Stream = require("./v_stream")
local trim = require("./trim")
local require = require("./once")(function(path: string): any return (require(path)) end)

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

-- The posts on one line, which opens to them.
local function fold(ctx: C.ViewCtx, agent: C.Agent, posts: { C.AskPost }): any
	local n = #posts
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
		for i, post in posts do
			local items: { any } = {}
			if post.at ~= nil then
				table.insert(items, U.text("ar-aposts-at", Model.age(ctx.now - post.at, true), "at"))
			end
			table.insert(items, U.agent_md(agent, post.text, "md", false))
			table.insert(kids, U.div("ar-apost", items, "p" .. i))
		end
	end
	return U.div("ar-aposts" .. (if open then " is-open" else ""), kids, "posts")
end

-- The turn's stream when its work stands over the question; nil when it does not.
local function over(agent: C.Agent, detail: C.Detail?): C.Stream?
	local stream = if detail ~= nil and detail.pane == agent.pane then detail.stream else nil
	if stream == nil or #stream.items == 0 or agent.state ~= "waiting_input" or not require("./v_history").can(agent) then return nil end
	return stream
end

-- A stream message's text, without the mark of a cut one.
local function head_of(item: C.StreamItem): string
	local text = item.text or ""
	return if U.clipped(text, C.LIMIT.stream_text) then string.sub(text, 1, -#"…" - 1) else text
end

-- The messages that `stream` does not show: a post starts with its first text.
local function unseen(posts: { C.AskPost }, stream: C.Stream): { C.AskPost }
	local out: { C.AskPost } = {}
	for _, post in posts do
		local seen = post.said ~= true
		for _, item in stream.items do
			local head = if item.k == "text" then head_of(item) else ""
			if string.find(head, "%S") ~= nil and string.sub(post.text, 1, #head) == head then
				seen = true
				break
			end
		end
		if not seen then table.insert(out, post) end
	end
	return out
end

-- The text that stays open right over the question, which its work leaves out.
local function kept(detail: C.Detail): string?
	local posts = detail.posts
	if posts == nil or #posts == 0 then return detail.text end
	local last = posts[#posts]
	return if last.own == true and detail.form_context ~= true then last.text else nil
end

-- The turn's work before the open question, for the text over it: each node
-- carries `ar-ask-work` (lib/v_history.luau). None where the card cannot hold it.
function VAskPosts.work(ctx: C.ViewCtx, agent: C.Agent, kit: Stream.Kit): { any }
	local stream = over(agent, ctx.detail)
	if stream == nil then return {} end
	local detail = ctx.detail :: C.Detail
	local own = kept(detail) or ""
	local older = unseen(detail.posts or {}, stream)
	-- The message that asks ends the stream, but for the call that asked.
	local drop: { [number]: boolean } = {}
	if own ~= "" then
		for i = #stream.items, 1, -1 do
			local item = stream.items[i]
			if item.k == "text" then
				if string.find(own, head_of(item), 1, true) == nil then break end
				drop[i] = true
			elseif item.k == "call" and next(drop) ~= nil then
				break
			end
		end
	end
	if next(drop) ~= nil then
		local items: { C.StreamItem } = {}
		for i, item in stream.items do
			if not drop[i] then table.insert(items, item) end
		end
		stream = table.clone(stream)
		stream.items = items
	end
	local nodes = Stream.nodes(ctx, agent, stream, kit, false)
	if #older > 0 then table.insert(nodes, if stream.omitted > 0 then 2 else 1, fold(ctx, agent, older)) end
	for _, node in nodes do node.p.class ..= " ar-ask-work" end
	return nodes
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
	local stream = over(agent, detail)
	local folded = table.move(posts, 1, if keep then #posts - 1 else #posts, 1, {})
	if stream ~= nil then
		for i = #folded, 1, -1 do
			if folded[i].said then table.remove(folded, i) end
		end
	end
	local out: { any } = {}
	if #folded > 0 then table.insert(out, fold(ctx, agent, folded)) end
	if keep then
		table.insert(out, U.agent_md(agent, last.text, "text", false))
	end
	return out
end

return VAskPosts
