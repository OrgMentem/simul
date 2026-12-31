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
-- posts. Older messages fold at the start of the work; a block the stream
-- cut folds in its own place, with the full text inside.

local C = require("./contracts")
local Model = require("./model")
local Progress = require("./progress")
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
local function fold(ctx: C.ViewCtx, agent: C.Agent, posts: { C.AskPost }, work: string?): any
	local n = #posts
	local newest = posts[n]
	local key = tostring(agent.pane) .. ":" .. (if work then "w" .. work else "") .. fold_id(newest.text, n)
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
	return U.div("ar-aposts" .. (if open then " is-open" else ""), kids, work or "posts")
end

-- The turn's stream when its work stands over the question; nil when it does not.
local function over(agent: C.Agent, detail: C.Detail?): C.Stream?
	local stream = if detail ~= nil and detail.pane == agent.pane then detail.stream else nil
	if stream == nil or #stream.items == 0 or agent.state ~= "waiting_input" or not require("./v_history").can(agent) then return nil end
	return stream
end

-- A stream holds a suffix of the turn. Match each retained text block to
-- its position in the same entry, even across calls. A missing id, a gap
-- or different text leaves the full post available, never just a prefix.
local function positions(post: C.AskPost, stream: C.Stream): { number }?
	if post.message == nil then return nil end
	local blocks = post.blocks
	local n = if blocks then #blocks else 1
	local found: { number } = {}
	local previous = 0
	for i, item in stream.items do
		if item.k ~= "text" or item.message ~= post.message then continue end
		local block, text = item.block, item.text
		if block == nil or block < 1 or block > n or text == nil or (previous > 0 and block ~= previous + 1) then return nil end
		local whole = if blocks then blocks[block] else post.text
		if text ~= whole and (not U.clipped(text, C.LIMIT.stream_text) or Progress.clip(whole, C.LIMIT.stream_text) ~= text) then
			return nil
		end
		previous = block
		table.insert(found, i)
	end
	if previous ~= n or #found + stream.omitted < n then return nil end
	return found
end

-- The text items of `stream` that are the blocks of `text`, a message drawn
-- under the work. From the newest back, each must end what is left of the
-- message. omp's feed can leave out the entry ids
-- (`message`: the message's, when known), so the place, the words and the
-- blocks' numbers tell.
local function blocks_at(text: string, stream: C.Stream, message: string?): { number }
	local found: { number } = {}
	local rest: string? = text
	local number: number? = nil
	for i = #stream.items, 1, -1 do
		local item = stream.items[i]
		local block = item.text
		if item.k ~= "text" or block == nil then continue end
		if rest == nil or (message ~= nil and item.message ~= nil and item.message ~= message) then break end
		if number ~= nil and item.block ~= nil and item.block ~= number - 1 then break end
		message = message or item.message
		number = item.block
		-- The first block starts the message, and its text can hold any line.
		local first = number == 1
		if U.clipped(block, C.LIMIT.stream_text) then
			local head = string.sub(block, 1, -#"…" - 1)
			-- Blocks can share a head: the last place is this one's.
			local needle = "\n" .. head
			local last: number? = nil
			local at = if first then nil else string.find(rest, needle, 1, true)
			while at ~= nil do
				last = at
				at = string.find(rest, needle, at + #needle, true)
			end
			if last ~= nil then
				rest = string.sub(rest, 1, last - 1)
			elseif string.sub(rest, 1, #head) == head then
				rest = nil
			else
				break
			end
		elseif rest == block then
			rest = nil
		elseif not first and string.sub(rest, -#block - 1) == "\n" .. block then
			rest = string.sub(rest, 1, -#block - 2)
		else
			break
		end
		table.insert(found, i)
	end
	return found
end

-- The blocks of the reply that omp's question came from, after the turn ended:
-- it has no posts, and the card draws the reply whole under the work.
local function reply_blocks(detail: C.Detail, stream: C.Stream): { number }
	if (detail.posts ~= nil and #detail.posts > 0) or detail.text == nil or detail.text == "" then return {} end
	return blocks_at(detail.text, stream)
end

-- Which of the turn's earlier replies (`detail.earlier`, by place) the work holds
-- whole, before or after your answers as omp wrote them: the text under it leaves
-- them out (v_card.luau open_text). One of several blocks stays there too, as its
-- Markdown can span them, and so does a cut one, of which the card has only the end.
function VAskPosts.held(agent: C.Agent, detail: C.Detail): { [number]: boolean }
	local out: { [number]: boolean } = {}
	local stream, earlier = over(agent, detail), detail.earlier
	if stream == nil or earlier == nil then return out end
	local final = reply_blocks(detail, stream)
	local upto = if #final > 0 then final[#final] - 1 else #stream.items
	for n = #earlier, 1, -1 do
		if earlier[n].cut or U.clipped(earlier[n].text, C.LIMIT.stream_text) then continue end
		for i = upto, 1, -1 do
			local item = stream.items[i]
			if item.k == "text" and item.text == earlier[n].text then
				out[n], upto = true, i - 1
				break
			end
		end
	end
	return out
end

-- The turn's work before the open question, for the text over it: each node
-- carries `ar-ask-work` (lib/v_history.luau). None where the card cannot hold it.
function VAskPosts.work(ctx: C.ViewCtx, agent: C.Agent, kit: Stream.Kit): { any }
	local stream = over(agent, ctx.detail)
	if stream == nil then return {} end
	local detail = ctx.detail :: C.Detail
	local older: { C.AskPost } = {}
	local texts: { [number]: any } = {}
	local posts = detail.posts
	for _, at in reply_blocks(detail, stream) do texts[at] = false end
	if posts ~= nil then
		for i, post in posts do
			if not post.said then continue end
			local keep = i == #posts and post.own == true and detail.form_context ~= true
			local found = positions(post, stream)
			if found == nil then
				if keep then
					for _, at in blocks_at(post.text, stream, post.message) do texts[at] = false end
				else
					table.insert(older, post)
				end
				continue
			end
			local blocks = post.blocks
			if not keep and blocks ~= nil and #blocks > #found then
				table.insert(older, { text = table.concat(blocks, "\n", 1, #blocks - #found), at = post.at })
			end
			for _, at in found do
				local item = stream.items[at]
				if keep then
					texts[at] = false
				elseif U.clipped(item.text :: string, C.LIMIT.stream_text) then
					local full = if blocks then blocks[item.block :: number] else post.text
					texts[at] = fold(ctx, agent, { { text = full, at = post.at } }, "i" .. (stream.omitted + at))
				end
			end
		end
	end
	local nodes = Stream.nodes(ctx, agent, stream, kit, false, texts)
	if #older > 0 then table.insert(nodes, if stream.omitted > 0 then 2 else 1, fold(ctx, agent, older, "older")) end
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
	local folded: { C.AskPost } = {}
	for i = 1, if keep then #posts - 1 else #posts do
		if stream == nil or not posts[i].said then table.insert(folded, posts[i]) end
	end
	local out: { any } = {}
	if #folded > 0 then table.insert(out, fold(ctx, agent, folded)) end
	if keep then
		table.insert(out, U.agent_md(agent, last.text, "text", false))
	end
	return out
end

return VAskPosts
