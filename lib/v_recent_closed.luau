--!strict
-- The idle lane's closed sessions (0.354.0; user, 2026-12-06: "show recently
-- closed sessions in the idle lane, so there's a visual indicator and the
-- user can resume the session if they missed the Undo countdown"; of the
-- prototype's designs: "C with the fold"). One quiet line at the lane's foot
-- ("3 closed · 4m ›"); a tap unfolds a row per session, in the look of
-- Find's History rows, and a tap on a row resumes it. Nothing draws under a
-- search (Find's History lists closed sessions then), outside the idle lane,
-- or with no closed session. CSS: lanes.css `.ar-rc-*`.

local C = require("./contracts")
local Card = require("./v_card")
local Model = require("./model")
local U = require("./ui")

local V = {}

local function row(ctx: C.ViewCtx, entry: any): any
	local resumes = ctx.ui.resumes
	local busy = resumes ~= nil and resumes[entry.file] ~= nil
	local lead = { if busy then U.wait_spinner("Resuming", "icon")
		else U.el("span", { key = "icon", class = "ar-hist-icon" }, { U.icon("history") }) }
	local trail = {
		U.text("ar-card-project", string.match(entry.cwd, "([^/]+)/*$") or "", "project"),
		U.text("ar-card-time", Model.age(math.max(0, ctx.now - entry.at)), "time"),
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
	local out: { any } = { U.el("button", { key = "rc-fold", class = "ar-rc-fold" .. (if rc.open then " is-open" else ""),
		title = if rc.open then "Fold the closed sessions" else "Show the sessions closed in the last 30 minutes",
		actions = { click = "rc-fold" } }, {
		U.el("span", { key = "icon", class = "ar-rc-fold-icon" }, { U.icon("history") }),
		U.text("ar-rc-fold-t", tostring(#list) .. " closed", "t"),
		U.text("ar-rc-fold-age", Model.age(math.max(0, ctx.now - list[1].at)), "age"),
		U.el("span", { key = "chev", class = "ar-rc-fold-chev" }, { U.icon("chev") }),
	}) }
	if rc.open then
		for i, entry in list do
			if i > 5 then
				break
			end
			table.insert(out, row(ctx, entry))
		end
	end
	return out
end

return V
