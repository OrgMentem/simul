--!strict
-- The session explorer (0.53.0; user, 2026-11-05, after the radar-trio
-- prototype: "B explorer for older"): a sheet (kind `sessions`, CSS in
-- sheets.css) over the projects view with every past session of one project
-- directory (ctx.past: the folder's whole history, lib/archive.luau
-- `histories`), newest first, each with its title, age and turn count. The
-- selected session's summary (ctx.summaries, read from its file on demand by
-- the host half, lib/past.luau) shows on the right: how long ago, how long it
-- ran, its turns and model, what it was asked, its outcome and the files it
-- edited. At 520 px and narrower the sheet shows the list, and a tap on a row
-- shows that session's summary in its place with a back control. The list
-- shows PAGE rows at a time: a `Show more` row (`sessions-more`) adds a page,
-- and the cursor moving past the last row shown adds one too.
--
-- It opens from a project card's `N older ›` button (`older=<dir>`) or `o` on
-- the cursor's card, on the cursor's session when that is one of the project's.
-- j/k and ↑/↓ move (`sheet-move`), ⏎ and the primary `resume` button resume
-- the selected session through the resume act and close the sheet
-- (`sheet-change`), esc closes it. A tap on a row selects it
-- (`sessions-pick=<file>`; on the phone it also shows the summary),
-- `sessions-back` goes back to the list.
--
-- The list is made again on every render from the live past store, and a
-- session can join it or leave it while the sheet is open. So the selection
-- is its session's file (`sel_file`); `sel`, the row it shows on, follows
-- that file (`sync`), and a move or a pick sets both.
--
-- Node keys: layer > scrim > sheet > head | body > list > row-<n> | pane > d<n>
-- > detail; foot > resume | close.

local C = require("./contracts")
local Keys = require("./keys")
local Model = require("./model")
local Route = require("./route")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Sessions = {}

-- The longest first prompt the detail shows; the rest is cut with `…`.
local PROMPT_CHARS = 1200
-- File chips the detail shows; the rest is `+N more`.
local FILE_CHIPS = 12
-- Rows the list shows at a time.
local PAGE = 50
-- Rows around the selection whose summaries the host reads (the turn counts).
local ASK_BEFORE, ASK_AFTER = 10, 20

-- The sessions the sheet lists: its directory's in ctx.past (none once the
-- directory has none).
function Sessions.list(ctx: C.ViewCtx, sheet: C.Sheet): { C.PastSession }
	local cwd = Route.extra(sheet).cwd
	if cwd == nil or ctx.past == nil then
		return {}
	end
	return ctx.past[cwd] or {}
end

-- Selects row `i` of `list` (clamped): its row and its session's file.
local function select(sheet: C.Sheet, list: { C.PastSession }, i: number)
	sheet.sel = math.clamp(i, 1, math.max(1, #list))
	local session = list[sheet.sel]
	Route.extra(sheet).sel_file = if session ~= nil then session.file else nil
end

-- The directory's sessions, or nil while the store has not loaded it.
local function loaded(ctx: C.ViewCtx, sheet: C.Sheet): { C.PastSession }?
	local cwd = Route.extra(sheet).cwd
	return if cwd ~= nil and ctx.past ~= nil then ctx.past[cwd] else nil
end

-- Puts the selection back on its session's row in the list as it is now. A
-- session gone from the list leaves the row where it was, on its neighbour.
-- A directory the store has not loaded keeps both: a reload restores the
-- file before the sessions arrive.
function Sessions.sync(ctx: C.ViewCtx, sheet: C.Sheet): { C.PastSession }
	local list = loaded(ctx, sheet)
	if list == nil then
		return {}
	end
	local file = Route.extra(sheet).sel_file
	local at = sheet.sel
	if file ~= nil then
		for i, session in list do
			if session.file == file then at = i; break end
		end
	end
	select(sheet, list, at)
	return list
end

-- A new explorer for `cwd`, on the cursor's session when it is one of the
-- directory's (`cursor_file`).
function Sessions.open(ctx: C.ViewCtx, cwd: string): C.Sheet
	local sheet = Route.sheet("sessions")
	local extra = Route.extra(sheet)
	extra.cwd = cwd
	extra.detail = false
	Sessions.choose(ctx, sheet, ctx.ui.cursor_file)
	return sheet
end

-- Selects the session `file` when the list holds it; true when it does.
function Sessions.choose(ctx: C.ViewCtx, sheet: C.Sheet, file: string?): boolean
	local list = Sessions.list(ctx, sheet)
	for i, session in list do
		if session.file == file then
			select(sheet, list, i)
			return true
		end
	end
	return false
end

-- `sheet-move`: `step` rows from the selected session's row. Before the
-- directory loads there is nothing to move over: the saved selection stays.
function Sessions.move(ctx: C.ViewCtx, sheet: C.Sheet, step: number)
	if loaded(ctx, sheet) == nil then return end
	local list = Sessions.sync(ctx, sheet)
	select(sheet, list, sheet.sel + step)
end

-- How many rows the cursor moves over.
function Sessions.rows(ctx: C.ViewCtx, sheet: C.Sheet): number
	return #Sessions.list(ctx, sheet)
end

-- How many rows the list shows: at least a page, every page up to the
-- selection's, at most the whole list.
function Sessions.shown(sheet: C.Sheet, n: number): number
	local pages = math.max(Route.extra(sheet).pages or 1, math.ceil(sheet.sel / PAGE))
	return math.min(n, pages * PAGE)
end

-- The sessions whose summaries the open explorer wants: the shown rows
-- around the selection (a folder can hold hundreds of sessions).
function Sessions.asked(ctx: C.ViewCtx, sheet: C.Sheet): { C.PastSession }
	local list = Sessions.sync(ctx, sheet)
	local last = Sessions.shown(sheet, #list)
	local sel = math.clamp(sheet.sel, 1, math.max(1, last))
	local out: { C.PastSession } = {}
	for i = math.max(1, sel - ASK_BEFORE), math.min(last, sel + ASK_AFTER) do
		table.insert(out, list[i])
	end
	return out
end

-- The selected session, or nil when the list is empty.
function Sessions.selected(ctx: C.ViewCtx, sheet: C.Sheet): C.PastSession?
	return Sessions.sync(ctx, sheet)[sheet.sel]
end

-- The node path of row `n`, for the reveal inside the list's scroller.
function Sessions.row_path(n: number): string
	return "layer.scrim.sheet.body.list.row-" .. tostring(n)
end

-- A tap in the sheet: `sessions-pick` selects the session whose file is
-- `value` and shows its summary (the phone's second step; nothing when that
-- session left the list); `sessions-back` goes back to the list;
-- `sessions-more` shows the next page of rows. Returns whether the act was
-- the explorer's.
function Sessions.act(ctx: C.ViewCtx, sheet: C.Sheet?, act: string, value: string?): boolean
	if sheet == nil or sheet.kind ~= "sessions" then
		return false
	end
	local extra = Route.extra(sheet)
	if act == "sessions-pick" then
		if Sessions.choose(ctx, sheet, value) then extra.detail = true end
		return true
	elseif act == "sessions-back" then
		extra.detail = false
		return true
	elseif act == "sessions-more" then
		local list = Sessions.sync(ctx, sheet)
		extra.pages = math.ceil(Sessions.shown(sheet, #list) / PAGE) + 1
		return true
	end
	return false
end

-- Parts -----------------------------------------------------------------------------

local function basename(path: string): string
	return string.match(path, "([^/]+)/*$") or path
end

-- The time from a session's first entry to its last, resumed days included: `25 min`,
-- `1 h 14 min`, `2 d 3 h`.
function Sessions.ran(seconds: number): string
	local m = math.floor(seconds / 60 + 0.5)
	if m < 60 then
		return tostring(math.max(m, 1)) .. " min"
	end
	local h = m // 60
	if h < 24 then
		local rest = m % 60
		return if rest == 0 then tostring(h) .. " h" else string.format("%d h %d min", h, rest)
	end
	local d, hours = h // 24, h % 24
	return if hours == 0 then tostring(d) .. " d" else string.format("%d d %d h", d, hours)
end

-- The facts line of a summary: `1d ago · spanned 25 min · 4 turns · claude-opus-5-5`.
function Sessions.facts(session: C.PastSession, summary: C.PastSummary, now: number): string
	local parts = { Model.age(math.max(now - session.at, 0), true) }
	local started, ended = summary.started, summary.ended
	if started ~= nil and ended ~= nil and ended >= started then
		table.insert(parts, "spanned " .. Sessions.ran(ended - started))
	end
	if summary.turns ~= nil then
		table.insert(parts, U.plural(summary.turns, "turn", "turns"))
	end
	if summary.model ~= nil then
		table.insert(parts, summary.model)
	end
	return table.concat(parts, " · ")
end

-- The summary of a session as the ctx has it: the summary, `false` (none),
-- or nil while the host reads it.
local function summary_of(ctx: C.ViewCtx, session: C.PastSession): C.PastSummary | false | nil
	local sums = ctx.summaries
	return if sums ~= nil then sums[session.file] else nil
end

local function cut(text: string, chars: number): string
	if (utf8.len(text) or #text) <= chars then
		return text
	end
	local stop = utf8.offset(text, chars + 1)
	return if stop ~= nil then string.sub(text, 1, stop - 1) .. "…" else text
end

local function list_row(ctx: C.ViewCtx, session: C.PastSession, i: number, on: boolean): any
	local sub = Model.age(math.max(ctx.now - session.at, 0))
	local summary = summary_of(ctx, session)
	if summary and summary.turns ~= nil then
		sub ..= " · " .. U.plural(summary.turns, "turn", "turns")
	end
	return U.el("button", {
		key = "row-" .. tostring(i),
		class = "ar-ses-row" .. (if on then " is-sel" else ""),
		title = session.title,
		actions = { click = "sessions-pick=" .. session.file },
	}, {
		U.el("span", { class = "ar-picon", key = "i" }, if i == 1 then { U.icon("history") } else nil),
		U.div("ar-ses-row-t", {
			U.text("ar-ses-row-title", session.title, "title"),
			U.text("ar-ses-row-sub", sub, "sub"),
		}, "t"),
		U.el("span", { class = "ar-ses-row-go", key = "go" }, { U.icon("chev-r") }),
	})
end

local function detail(ctx: C.ViewCtx, session: C.PastSession?, cwd: string): any
	if session == nil then
		return U.div("ar-ses-detail", { U.text("ar-ses-none", "No past sessions", "none") }, "detail")
	end
	local kids: { any } = {
		U.el("button", { key = "back", class = "ar-ses-back", title = "Back to the list", actions = { click = "sessions-back" } }, {
			U.icon("arrow-left"),
			U.text("ar-ses-back-l", "Sessions", "l"),
		}),
		U.text("ar-ses-title", session.title, "title"),
	}
	local summary = summary_of(ctx, session)
	if summary == nil then
		table.insert(kids, U.text("ar-ses-facts", Model.age(math.max(ctx.now - session.at, 0), true), "facts"))
		table.insert(kids, U.div("ar-ses-none", { U.wait_spinner("Reading the session") }, "none"))
	elseif summary == false then
		table.insert(kids, U.text("ar-ses-facts", Model.age(math.max(ctx.now - session.at, 0), true), "facts"))
		table.insert(kids, U.text("ar-ses-none", "No summary", "none"))
	else
		table.insert(kids, U.text("ar-ses-facts", Sessions.facts(session, summary, ctx.now), "facts"))
		local prompt = summary.prompt
		if prompt ~= nil then
			table.insert(kids, U.text("ar-ses-k", "First prompt", "k-prompt"))
			table.insert(kids, U.text("ar-ses-prompt", cut(prompt, PROMPT_CHARS), "prompt"))
		end
		local outcome = summary.outcome
		if outcome ~= nil then
			table.insert(kids, U.text("ar-ses-k", "Last reply", "k-outcome"))
			table.insert(kids, U.div("ar-ses-outcome", { U.md(outcome, "md", cwd, summary.outcome_cut) }, "outcome"))
		elseif summary.tail_cut == true then
			-- The read covered only the file's tail and found no reply (one may cross
			-- its cut): say so, not nothing.
			table.insert(kids, U.text("ar-ses-k", "Last reply", "k-outcome"))
			table.insert(kids, U.text("ar-ses-none", string.format("no reply found in the last %d MB read; resume it to read all of it", C.LIMIT.summary_tail_max // 1048576), "cut"))
		end
		local files = summary.files
		if files ~= nil and #files > 0 then
			table.insert(kids, U.text("ar-ses-k", "Files", "k-files"))
			local chips: { any } = {}
			for i, path in files do
				if i > FILE_CHIPS then
					break
				end
				local target = if string.sub(path, 1, 1) == "/" then path else cwd .. "/" .. path
				table.insert(chips, U.el("button", {
					class = "ar-ses-file is-glimpse", key = "f" .. tostring(i),
					text = basename(path), title = target, actions = { click = "session-glimpse=" .. target },
				}))
			end
			local more = #files - math.min(#files, FILE_CHIPS)
			if more > 0 or summary.more == true then
				table.insert(chips, U.text("ar-ses-more", if more > 0 then "+" .. tostring(more) .. (if summary.more == true then "+" else "") .. " more" else "More", "more"))
			end
			table.insert(kids, U.div("ar-ses-files", chips, "files"))
		end
	end
	return U.div("ar-ses-detail", kids, "detail")
end

local function caps(act: string): Keys.Key?
	for _, row in Keys do
		if row.act == act and row.when == "sheet:sessions" then
			return row
		end
	end
	return nil
end

-- The sheet's node (the layer adds the scrim).
function Sessions.render(ctx: C.ViewCtx, sheet: C.Sheet): any
	-- Loaded at render time: v_sheets dispatches sessions to this module.
	local Sheets = require("./v_sheets")
	local extra = Route.extra(sheet)
	local list = Sessions.sync(ctx, sheet)
	local rows: { any } = {}
	local shown = Sessions.shown(sheet, #list)
	for i = 1, shown do
		table.insert(rows, list_row(ctx, list[i], i, i == sheet.sel))
	end
	local left = #list - shown
	if left > 0 then
		table.insert(rows, U.el("button", {
			key = "more",
			class = "ar-ses-row is-more",
			actions = { click = "sessions-more" },
		}, {
			U.el("span", { class = "ar-picon", key = "i" }),
			U.div("ar-ses-row-t", {
				U.text("ar-ses-row-title", "Show " .. tostring(math.min(left, PAGE)) .. " more", "title"),
				U.text("ar-ses-row-sub", tostring(left) .. " older not shown", "sub"),
			}, "t"),
		}))
	end
	local current = list[sheet.sel]
	local name = basename(extra.cwd or "")
	local body = U.div("ar-ses-panes", {
		U.div("ar-ses-list", rows, "list"),
		-- Keyed by the selection, so a new one starts at the top of the pane.
		U.div("ar-ses-pane", { detail(ctx, current, extra.cwd or "") }, "d" .. tostring(sheet.sel)),
	}, "body")
	local buttons = {
		U.button("resume", "Resume", if current ~= nil then "sheet-change" else nil, {
			class = "is-primary" .. (if current == nil then " is-off" else ""),
			caps = caps("sheet-change"),
			title = "Resume the selected session in a new tab",
		}),
	}
	-- Opened from the new-agent form, Back (and esc) goes back to it. No
	-- Close otherwise: a tap outside, esc and the phone's pull close it.
	if extra.back ~= nil then
		table.insert(buttons, U.button("close", "Back", "sheet-cancel", { caps = caps("sheet-cancel") }))
	end
	local foot = Sheets.foot(buttons, nil)
	return Sheets.panel(ctx, "sessions", "history", name .. " · past sessions",
		U.plural(#list, "session", "sessions") .. ", newest first", body, foot)
end

return Sessions
