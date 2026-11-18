--!strict
-- Simul's widget in Tern's widget bar (Tern 0.9.17,
-- `tern.chrome.widget`): `simul/queue`, what Tern's own Agents widget
-- cannot say. That one counts agents working and agents waiting on you (a
-- question or an approval open in the pane). Simul's queue also holds finished
-- turns that ask, offer or report, orders them by the prompt cache that runs
-- out first, and knows how long that cache stays warm.
--
--   text   "4 need you · W3 dialog · 4m": the queue's length, its head with
--          the head's reason, the minutes left of the head's warm cache, and
--          "· 1 failed" for failed turns behind the head. "all clear" when
--          nothing needs you.
--   ring   (the default style) the head's warm-cache life left: 1 just
--          warmed, 0 cold or unknown.
--   tone   error while a turn in the queue failed, warn while anything else
--          needs you, muted when clear. widget.css fills the ring by tone.
--   click  the head agent (`attention-head`), or Simul when clear.
--
-- The window half keeps its state here (window.luau sits at Luau's 200-local
-- limit): `Cross.Widget`, loaded once. `init` registers the widget at load;
-- `update` runs with each list the poll builds. `render` only returns the view
-- built in `update` (a formatter has 4 ms and is cached per input;
-- `tern.chrome.refresh` redraws it on a change).

local cache = require("../cache")
local simul = require("../simul")
local Model = require("./model")

local W = {}

W.ID = "queue"
-- Queue lines in the tooltip; agent rows in the hover card too.
W.TOOLTIP_ROWS = 6

export type CardButton = {
	id: string,
	label: string,
}

export type CardRow = {
	id: string?,
	label: string?,
	text: string,
	href: string?,
	tone: string?,
	actions: { CardButton }?,
}

export type View = {
	text: string,
	icon: string?,
	tone: string?,
	title: string?,
	command: string?,
	value: number?,
	card: { CardRow }?,
}

export type Counts = { working: number, idle: number }
export type Commands = { head: string, open: string }

-- The reason words of the cards, with shorter words for the widget's head;
-- without a reason, a wait for input "waits" and a finished turn "finished".
local SHORT_LABELS: { [string]: string } = { waiting = "waits" }

-- The agent's short name: its title's tag ("W3"), else its title, clipped.
function W.short(agent: simul.Agent): string
	return simul.short_title(agent.name)
end

function W.reason(agent: simul.Agent): string
	local kind = agent.reason_kind
	local label = if kind ~= nil then SHORT_LABELS[kind] or Model.LABELS[kind] else nil
	if label ~= nil then
		return label
	end
	if agent.undrawn then
		return Model.LABELS.undrawn
	end
	return if agent.state == "waiting_input" then "waits" else "finished"
end

local function failed(agent: simul.Agent): boolean
	return agent.result == "failed" or agent.reason_kind == "failed"
end

-- Clips `text` to `max` characters on a UTF-8 boundary with "…".
local function clip_text(text: string, max: number): string
	local length = utf8.len(text)
	if length == nil then
		return if #text <= max then text else string.sub(text, 1, max - 1) .. "…"
	end
	if length <= max then
		return text
	end
	local cut = utf8.offset(text, max) or (#text + 1)
	return string.sub(text, 1, cut - 1) .. "…"
end

local function warm(state: cache.State): boolean
	return (state.state == "warm" or state.state == "expiring") and state.left ~= nil and state.ttl ~= nil
end

-- The share of the lifetime left, to two places: 1 just warmed, 0 cold or
-- unknown.
function W.life(state: cache.State): number
	if not warm(state) then
		return 0
	end
	local share = (state.left :: number) / math.max(1, state.ttl :: number)
	return math.clamp(math.floor(share * 100 + 0.5) / 100, 0, 1)
end

-- "cache 4 min left", "cache cold" or "" (nothing known).
local function cache_words(state: cache.State): string
	if state.state == "cold" then
		return "cache cold"
	end
	if state.state == "unknown" or state.left == nil then
		return ""
	end
	return string.format("cache %d min left", cache.minutes(state.left))
end

-- Compact cache words for a card row: "4m", "cold" or "".
local function card_cache(state: cache.State): string
	if state.state == "cold" then
		return "cold"
	end
	if state.state == "unknown" or state.left == nil then
		return ""
	end
	return string.format("%dm", cache.minutes(state.left))
end

-- A card row's text clipped to `max` characters on a UTF-8 boundary. Tern
-- squeezes the label first when label + text do not fit its 272 px popover,
-- so this clips the text instead, keeping the id up front.
local function card_text(text: string, max: number): string
	return clip_text(text, max)
end

-- The hover card rows for `W.view`: one row per queued agent (capped at
-- TOOLTIP_ROWS, like the tooltip) plus summary rows for the head's cache,
-- its lifetime, the queue order, the rest count and the totals. Measured
-- Tern 0.9.27 popover: 272 px, ~7.1 px per character; a row with the Go to
-- button keeps label + text within 28 characters, a row without a label
-- within 38, so Tern never squeezes a label. Labels stay short ("#n");
-- the agent's name leads the text, the tone carries the severity, and
-- every clip lands on a UTF-8 boundary.
function W.card(queue: { simul.Agent }, counts: Counts, now: number): { CardRow }
	local rows: { CardRow } = {}
	for i, agent in queue do
		if i > W.TOOLTIP_ROWS then
			break
		end
		local label = "#" .. tostring(i)
		local body = W.short(agent) .. " " .. W.reason(agent)
		local words = card_cache(cache.state(agent.cache, now))
		if words ~= "" then
			body ..= " · " .. words
		end
		table.insert(rows, {
			id = tostring(agent.pane),
			label = label,
			text = card_text(body, 28 - #label),
			tone = if failed(agent) then "error" else "warn",
			actions = { { id = "go", label = "Go to" } },
		})
	end
	if #queue > W.TOOLTIP_ROWS then
		table.insert(rows, {
			text = card_text(string.format("+%d more need you", #queue - W.TOOLTIP_ROWS), 38),
			tone = "muted",
		})
	end
	local head = queue[1]
	if head ~= nil then
		local head_cache = cache.state(head.cache, now)
		local head_text = if head_cache.state == "unknown" then "Head " .. W.short(head) .. " · no cache yet"
			elseif head_cache.state == "cold" then "Head " .. W.short(head) .. " · cache cold"
			else string.format(
				"Head %s · %dm left of %dm",
				W.short(head),
				cache.minutes(head_cache.left :: number),
				math.floor((head_cache.ttl :: number) / 60 + 0.5)
			)
		table.insert(rows, { text = card_text(head_text, 38), tone = "muted" })
		if head_cache.state ~= "unknown" then
			table.insert(rows, {
				text = card_text("Lifetime " .. (string.gsub(cache.basis(head.cache), "^lifetime ", "")), 38),
				tone = "muted",
			})
		end
	end
	table.insert(rows, { text = "Soonest cold cache first", tone = "muted" })
	table.insert(rows, {
		text = card_text(string.format("%d working · %d idle", counts.working, counts.idle), 38),
		tone = "muted",
	})
	table.insert(rows, { text = "Click to go to the head", tone = "muted" })
	return rows
end

-- The widget's view. `queue` is simul.attention's order. The tooltip's
-- `label: value` rows stay for older clients; `card` carries the same
-- information as structured rows on 0.9.27 (the client's card wins).
function W.view(queue: { simul.Agent }, counts: Counts, now: number, commands: Commands): View
	local n = #queue
	local also = string.format("Also: %d working · %d idle", counts.working, counts.idle)
	if n == 0 then
		return {
			text = "All clear",
			tone = "muted",
			title = "Queue: nothing needs you\n" .. also .. "\nClick: show Simul",
			command = commands.open,
			value = 0,
			card = {
				{ text = "Nothing needs you", tone = "muted" },
				{ text = string.format("%d working · %d idle", counts.working, counts.idle), tone = "muted" },
				{ text = "Click shows Simul", tone = "muted" },
			},
		}
	end
	local head = queue[1]
	local name = W.short(head)
	local head_cache = cache.state(head.cache, now)
	local lines: { string } = { string.format("Head: %s · %s", name, W.reason(head)) }
	if head_cache.state == "unknown" then
		table.insert(lines, "Cache: unknown")
	else
		table.insert(lines, "Cache: " .. (string.gsub(cache.describe(head_cache), "^cache ", "")))
		if warm(head_cache) then
			table.insert(lines, string.format("Cold: %s reads its whole context again", name))
		end
		table.insert(lines, "Lifetime: " .. (string.gsub(cache.basis(head.cache), "^lifetime ", "")))
	end
	table.insert(lines, "Order: soonest cold cache first")
	local failures = 0
	for i, agent in queue do
		if failed(agent) then
			failures += 1
		end
		if i <= W.TOOLTIP_ROWS then
			local words = cache_words(cache.state(agent.cache, now))
			table.insert(lines, string.format("%d. %s: %s%s", i, W.short(agent), W.reason(agent), if words ~= "" then " · " .. words else ""))
		end
	end
	if n > W.TOOLTIP_ROWS then
		table.insert(lines, string.format("More: %d", n - W.TOOLTIP_ROWS))
	end
	table.insert(lines, also)
	table.insert(lines, string.format("Click: go to %s", name))
	-- The head's reason already says when its own turn failed; failed turns
	-- behind it are counted, so the error tone always says why.
	local behind = failures - (if failed(head) then 1 else 0)
	local text = string.format("%d %s · %s %s", n, if n == 1 then "needs you" else "need you", name, W.reason(head))
	if warm(head_cache) then
		text ..= string.format(" · %dm", cache.minutes(head_cache.left :: number))
	end
	if behind > 0 then
		text ..= string.format(" · %d failed", behind)
	end
	return {
		text = text,
		tone = if failures > 0 then "error" else "warn",
		title = table.concat(lines, "\n"),
		command = commands.head,
		value = W.life(head_cache),
		card = W.card(queue, counts, now),
	}
end
-- Window-half state ----------------------------------------------------------------

local state = {
	api = nil :: any,
	commands = nil :: Commands?,
	view = nil :: View?,
	key = "",
}

local function card_key(card: { CardRow }?): string
	local parts: { string } = {}
	for _, row in card or {} do
		table.insert(parts, string.format("%s|%s|%s|%s", row.id or "", row.label or "", row.text, row.tone or ""))
		for _, act in row.actions or {} do
			table.insert(parts, string.format("=%s:%s", act.id, act.label))
		end
	end
	return table.concat(parts, "\n")
end

local function view_key(v: View): string
	return string.format("%s|%s|%s|%s|%s|%s", v.text, v.tone or "", v.title or "", v.command or "", tostring(v.value), card_key(v.card))
end

-- The pane id of the widget card's Go to button (`ev.row`): nil unless the
-- row id is a pane number.
function W.action_pane(ev: { widget: string?, row: string?, act: string? }): number?
	if ev.widget ~= W.ID or ev.act ~= "go" then
		return nil
	end
	return tonumber(ev.row or "")
end

-- Offers the widget to the widget bar, once at the window half's load. Never
-- raises: window.luau calls it at load, with no local to catch it in.
function W.init(api: any, commands: Commands)
	state.api, state.commands = api, commands
	local ok, err = pcall(api.chrome.widget, W.ID, {
		name = "Simul: needs you",
		description = "Who needs you first, why, and how long its prompt cache stays warm",
		icon = "app-omp",
		styles = { "ring", "text" },
		render = function(_pane: any): any
			return state.view
		end,
	})
	if not ok then
		pcall(api.log.warn, "simul widget: " .. tostring(err))
	end
end

-- rename transition (Agent Radar → Simul): remove in phase 3
function W.migrate_settings(cx: any, warn: (string) -> ())
	local ok, err = pcall(function()
		local settings = cx.settings
		local widgets = settings:get("widgets")
		if type(widgets) ~= "table" then return end
		local updated: { any }? = nil
		for i, widget in ipairs(widgets) do
			if type(widget) == "table" and widget.id == "agent-radar/queue" then
				-- Tern protects the metatables of the settings tables.
				local changed = updated or (table.create(#widgets) :: { any })
				if updated == nil then
					for index, entry in ipairs(widgets) do changed[index] = entry end
					updated = changed
				end
				local replacement: { [string]: any } = {}
				for key, value in pairs(widget :: { [string]: any }) do replacement[key] = value end
				replacement.id = "simul/" .. W.ID
				changed[i] = replacement
			end
		end
		if updated ~= nil then settings:set("widgets", updated) end
	end)
	if not ok then pcall(warn, "simul widget: cannot migrate preferences: " .. tostring(err)) end
end

-- With each list the poll builds: rebuilds the view from the queue and redraws
-- the widget when it changed.
function W.update(queue: { simul.Agent }, counts: Counts, now: number)
	local commands = state.commands
	if commands == nil then
		return
	end
	local view = W.view(queue, counts, now, commands)
	local key = view_key(view)
	state.view = view
	if key ~= state.key then
		state.key = key
		state.api.chrome.refresh()
	end
end

return W
