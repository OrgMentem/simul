--!strict
-- The idle lane's closed sessions (0.354.0; user, 2026-12-06: "show recently
-- closed sessions in the idle lane, so there's a visual indicator and the
-- user can resume the session if they missed the Undo countdown"; of the
-- prototype's designs: "C with the fold"). One quiet line at the lane's foot
-- ("3 closed · 4m ›"); a tap unfolds a row per session, in the look of
-- Find's History rows, and a tap on a row resumes it. Nothing draws under a
-- search (Find's History lists closed sessions then), outside the idle lane,
-- or with no closed session. CSS: lanes.css `.ar-rc-*`.
--
-- 0.358.0 (lib/recent_closed.luau: the host keeps the rows 24 h, from every
-- window): the line is louder (`is-new`) while a row waits that came after
-- the last open fold; the open fold shows SHOWN rows, then "N more" (all of
-- them), and Clear.

local C = require("./contracts")
local Card = require("./v_card")
local Model = require("./model")
local Past = require("./past")
local RecentClosed = require("./recent_closed")
local U = require("./ui")

local V = {}

-- A row whose session a resume claimed, from this pane or another (Past.claim
-- in roster.luau `resume_session`), waits with a spinner and takes no tap.
local function row(ctx: C.ViewCtx, entry: any): any
	local resumes = ctx.ui.resumes
	local busy = (resumes ~= nil and resumes[entry.file] ~= nil) or Past.claimed(entry.file, ctx.now)
	local project = string.match(entry.cwd, "([^/]+)/*$") or ""
	local lead: { any } = {}
	if busy then
		table.insert(lead, U.wait_spinner("Resuming", "icon"))
	else
		local tile = U.tile(project, ctx.logos, C.project_label(ctx.settings, project), ctx.settings)
		if tile ~= nil then
			table.insert(lead, U.el("span", { key = "mark", class = "ar-rc-tile", title = "Project: " .. project }, { tile }))
		end
	end
	-- The rewind glyph shows on hover alone (lanes.css `.ar-rc-go`).
	local trail = {
		U.text("ar-card-time", Model.age(math.max(0, ctx.now - entry.at)), "time"),
		U.el("span", { key = "go", class = "ar-rc-go" }, { U.icon("history") }),
	}
	return U.el("div", { key = "rc:" .. entry.file, class = "ar-card is-row is-closed is-recent" }, {
		Card.head_row({ key = "main", class = "ar-card-main is-row", title = "Resume this session",
			actions = if busy then nil else { click = "resume=" .. entry.file } },
			U.text("ar-card-title", entry.title, "title"), nil, lead, trail, "button"),
	})
end

-- Whether the idle lane draws the fold line (it then stays, with no card).
function V.has(ctx: C.ViewCtx, lane: C.Lane): boolean
	local rc = ctx.recent_closed
	return rc ~= nil and lane == "idle" and #rc.rows > 0 and ctx.matched_projects == nil
		and not (ctx.closed ~= nil and ctx.closed.on)
end

-- The nodes after the lane's cards: the fold line, then the rows when open.
function V.nodes(ctx: C.ViewCtx, lane: C.Lane): { any }
	local rc = ctx.recent_closed
	if rc == nil or not V.has(ctx, lane) then
		return {}
	end
	local list = rc.rows
	local out: { any } = { U.el("button", { key = "rc-fold",
		class = "ar-rc-fold" .. (if rc.open then " is-open" else "") .. (if rc.new then " is-new" else ""),
		title = if rc.open then "Fold the closed sessions" else "Show the sessions closed in the last 24 hours",
		actions = { click = "rc-fold" } }, {
		U.text("ar-rc-fold-t", tostring(#list) .. " closed", "t"),
		U.text("ar-rc-fold-age", Model.age(math.max(0, ctx.now - list[1].at)), "age"),
		U.el("span", { key = "chev", class = "ar-rc-fold-chev" }, { U.icon("chev") }),
	}) }
	if not rc.open then
		return out
	end
	local shown = if rc.all then #list else math.min(#list, RecentClosed.SHOWN)
	for i = 1, shown do
		table.insert(out, row(ctx, list[i]))
	end
	-- The newest row this open fold drew, while Idle shows (a narrow screen
	-- shows one lane): the roster's look marks it seen.
	if not C.narrow(ctx.ui.settings_cols, ctx.ui.settings_rows) or ctx.ui.lane == "idle" then
		ctx.ui.closed_drawn = RecentClosed.top(list, shown)
	end
	local foot: { any } = {}
	if shown < #list then
		table.insert(foot, U.el("button", { key = "more", class = "ar-rc-more", title = "Show every closed session",
			actions = { click = "rc-more" } }, { U.text("ar-rc-more-t", string.format("%d more", #list - shown), "t") }))
	end
	-- Clear takes the rows this line counts, up to the newest it drew.
	table.insert(foot, U.el("button", { key = "clear", class = "ar-rc-clear", title = "Clear the closed sessions from Idle",
		actions = { click = "rc-clear=" .. tostring(RecentClosed.top(list, #list)) } }, { U.text("ar-rc-clear-t", "Clear", "t") }))
	table.insert(out, U.div("ar-rc-foot", foot, "rc-foot"))
	return out
end

return V
