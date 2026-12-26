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
--
-- 0.368.0 (lib/recent_closed.luau, landings): a close of this roster is a row
-- from the moment of the close, before the host's rows have it. Its tap
-- undoes a close in its undo time, waits while the close goes, then resumes.
-- The line lights and its count pops when one lands (`ctx.bumped.closed`;
-- lanes.css `.ar-rc-fold.is-up`), and the open fold's row drops in.

local C = require("./contracts")
local Card = require("./v_card")
local Model = require("./model")
local Past = require("./past")
local RecentClosed = require("./recent_closed")
local U = require("./ui")

local V = {}

-- A row whose session a resume claimed, from this pane or another (Past.claim
-- in roster.luau `resume_session`), waits with a spinner and takes no tap, as
-- a close on its way does. A close in its undo time undoes on a tap.
local function row(ctx: C.ViewCtx, entry: any): any
	local resumes = ctx.ui.resumes
	local held = entry.landing == "held"
	local busy = entry.landing == "sent" or (resumes ~= nil and resumes[entry.file] ~= nil) or Past.claimed(entry.file, ctx.now)
	local project = string.match(entry.cwd, "([^/]+)/*$") or ""
	local lead: { any } = {}
	if busy then
		table.insert(lead, U.wait_spinner(if entry.landing == "sent" then "Closing" else "Resuming", "icon"))
	else
		-- The logo in this folder. One found in another folder of the same
		-- name is not this one's.
		local own = if ctx.closed_logos then ctx.closed_logos[entry.cwd] else nil
		local logos = if own then { [project] = own } elseif ctx.found_logos and ctx.found_logos[project] then nil else ctx.logos
		local tile = U.tile(project, logos, C.project_label(ctx.settings, project), ctx.settings)
		if tile ~= nil then
			table.insert(lead, U.el("span", { key = "mark", class = "ar-rc-tile", title = "Project: " .. project }, { tile }))
		end
	end
	-- The rewind glyph (the undo glyph in the undo time) shows on hover alone
	-- (lanes.css `.ar-rc-go`).
	local trail = {
		U.text("ar-card-time", Model.age(math.max(0, ctx.now - entry.at)), "time"),
		U.el("span", { key = "go", class = "ar-rc-go" }, { U.icon(if held then "undo" else "history") }),
	}
	local act = if busy then nil elseif held then "close-undo=" .. tostring(entry.pane) else "resume=" .. entry.file
	-- One class through a landing's states, so its drop-in plays once.
	return U.el("div", { key = "rc:" .. entry.file, class = "ar-card is-row is-closed is-recent" .. (if entry.landing ~= nil then " is-land" else "") }, {
		Card.head_row({ key = "main", class = "ar-card-main is-row", title = if held then "Undo this close" else "Resume this session",
			actions = if act ~= nil then { click = act } else nil },
			U.text("ar-card-title", entry.title, "title"), nil, lead, trail, "button"),
	})
end

-- Whether the idle lane draws the fold line (it then stays, with no card).
function V.has(ctx: C.ViewCtx, lane: C.Lane): boolean
	local rc = ctx.recent_closed
	return rc ~= nil and lane == "idle" and #rc.rows > 0 and ctx.matched_projects == nil
		and not (ctx.closed ~= nil and ctx.closed.on)
end

-- Puts the cursor on the line, when the idle lane is the cursor's and draws
-- it: the open card closes, so no key acts on it.
function V.select(ctx: C.ViewCtx, roster: any, leave: (any) -> (), reveal: (any, { string }?, string?, string?) -> ()): boolean
	local ui = roster.ui
	if ui.lane ~= "idle" or not V.has(ctx, "idle") then return false end
	leave(roster)
	ui.open, ui.open_in_projects, ui.closed_cursor = nil, nil, true
	reveal(roster, { C.PATH_CLOSED }, nil, "nearest")
	return true
end

-- The rows the line lists, which a Clear takes away (ids; a landing has none,
-- so its pane).
local function listed(list: { any }): string
	local out: { string } = {}
	for _, entry in list do
		table.insert(out, if entry.id == 0 then "p" .. tostring(entry.pane) else tostring(entry.id))
	end
	return table.concat(out, ",")
end

-- The nodes after the lane's cards: the fold line, then the rows when open.
function V.nodes(ctx: C.ViewCtx, lane: C.Lane): { any }
	local rc = ctx.recent_closed
	if rc == nil or not V.has(ctx, lane) then
		return {}
	end
	local list = rc.rows
	-- A close that just landed lights the line and pops its count; the
	-- parity class restarts the pop for the next one (top.css `ar-a`, `ar-b`).
	local up = ctx.bumped ~= nil and ctx.bumped.closed == true
	local pop = if up then " is-up" .. (if #list % 2 == 0 then " is-even" else "") else ""
	local shown = if rc.all then #list else math.min(#list, RecentClosed.SHOWN)
	-- What the line, "N more" and Clear do, for `m` (lib/key_menu.luau) too.
	local menu: { any } = { { id = "rc-fold", label = if rc.open then "Hide the closed sessions" else "Show the closed sessions" } }
	if rc.open and shown < #list then table.insert(menu, { id = "rc-more", label = "Show all " .. #list }) end
	if rc.open then
		table.insert(menu, "-")
		table.insert(menu, { id = "rc-clear=" .. listed(list), label = "Clear them from Idle" })
	end
	table.insert(menu, { id = "copy", hidden = true })
	local out: { any } = { U.el("button", { key = "rc-fold",
		class = "ar-rc-fold" .. (if rc.open then " is-open" else "") .. (if C.on_closed(ctx.ui) then " is-cursor" else "") .. (if rc.new then " is-new" else "") .. pop,
		title = if rc.open then "Fold the closed sessions" else "Show the sessions closed in the last 24 hours",
		actions = { click = "rc-fold", menu = menu } }, {
		U.el("span", { key = "t", class = "ar-rc-fold-t" }, {
			U.text("ar-rc-fold-n" .. pop, tostring(#list), "n"),
			U.text("ar-rc-fold-w", "closed", "w"),
		}),
		U.text("ar-rc-fold-age", Model.age(math.max(0, ctx.now - list[1].at)), "age"),
		U.el("span", { key = "chev", class = "ar-rc-fold-chev" }, { U.icon("chev") }),
	}) }
	if not rc.open then
		return out
	end
	for i = 1, shown do
		table.insert(out, row(ctx, list[i]))
	end
	-- The newest this open fold drew.
	local top = RecentClosed.top(list, shown)
	local drawn: { number } = {}
	for _, entry in list do
		if entry.id ~= 0 and entry.id <= top then
			table.insert(drawn, entry.id)
		end
	end
	-- While Idle shows (a narrow screen shows one lane): the roster's look
	-- marks them seen.
	if not C.narrow(ctx.ui.settings_cols, ctx.ui.settings_rows) or ctx.ui.lane == "idle" then
		ctx.ui.closed_drawn = drawn
	end
	local foot: { any } = {}
	if shown < #list then
		table.insert(foot, U.el("button", { key = "more", class = "ar-rc-more", title = "Show every closed session",
			actions = { click = "rc-more" } }, { U.text("ar-rc-more-t", string.format("%d more", #list - shown), "t") }))
	end
	-- Clear takes the rows this line counts, and no other.
	table.insert(foot, U.el("button", { key = "clear", class = "ar-rc-clear", title = "Clear the closed sessions from Idle",
		actions = { click = "rc-clear=" .. listed(list) } }, { U.text("ar-rc-clear-t", "Clear", "t") }))
	table.insert(out, U.div("ar-rc-foot", foot, "rc-foot"))
	return out
end

return V
