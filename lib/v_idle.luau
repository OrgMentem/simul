--!strict
-- omp's idle compaction in Settings (user, 2026-11-17: "I don't see any
-- mention in settings"; "the settings page is ambiguous. It's got the pills
-- for 200k and remote with no real clarity"): a read-only row on Settings ›
-- Replies, under Cold cache. One line says what omp compacts; a key draws
-- the card's cache line in short pieces, and each piece names what omp does
-- there (user, 2026-12-12: show omp's idle order "somewhere relevant -
-- maybe integrate with the compaction indicator explainer"): the methods
-- of `compaction.idleMethodOrder` that need the warm cache sit at the
-- mark, the rest at cold, where they run before your next send. Each step
-- lists its methods in omp's order with "else" between them, since omp
-- tries the next only when one cannot run. Codex, whose cache never
-- expires, gets a line of its own. The last line says where to change it
-- in omp. The values come from the feeds' `idle_compaction` (C.Facts
-- `idle`, lib/wmodel.luau).

local Commands = require("./commands")
local Idle = require("./idle")
local U = require("./ui")

local V = {}

local function tokens(n: number): string
	if n >= 1e6 then
		return (if n % 1e6 == 0 then tostring(n // 1e6) else string.format("%.1f", n / 1e6)) .. "M"
	end
	return tostring(math.floor(n / 1000)) .. "K"
end

-- A key row's words: `lead`, then omp's names of `ids` in the text colour
-- with ", else " between them, so the order stands out from its step.
local function step_text(lead: string, ids: { string }): any
	local kids: { any } = { U.text("", lead, "lead") }
	for i, id in ids do
		if i > 1 then
			table.insert(kids, U.text("", ", else ", "or" .. i))
		end
		table.insert(kids, U.text("ar-idle-m", Commands.method_label(id), "m" .. i))
	end
	return U.el("span", { class = "ar-idle-key-t", key = "t" }, kids)
end

-- A short piece of the card's cache line (cards.css): "full" solid, "kept"
-- dashed, "mark" both, meeting at the mark; "cold" the empty track, as a
-- cold card shows no line.
local function swatch(kind: string): any
	local parts: { any }? = if kind == "full" then { { value = 1 } }
		elseif kind == "kept" then { { value = 1, hatch = true } }
		elseif kind == "mark" then { { value = 0.5, hatch = true }, { value = 0.5 } }
		else nil
	local props: { [string]: any } = { key = "m", role = "ar.cache", style = "bar", value = if parts ~= nil then 1 else 0, parts = parts }
	if kind == "mark" then
		props.marks = { { at = 0.5 } }
	end
	return U.div("ar-idle-swatch is-" .. kind, { U.node("meter", props) }, "sw")
end

-- `text`: plain words, or a step's (step_text).
local function key_row(kind: string, text: string | any, icon: string?): any
	local kids: { any } = { swatch(kind) }
	if icon ~= nil then
		table.insert(kids, U.icon(icon))
	end
	table.insert(kids, if type(text) == "string" then U.text("ar-idle-key-t", text, "t") else text)
	return U.div("ar-idle-key-r", kids, kind)
end

-- The key's rows: the line of an agent above the threshold, piece by piece.
-- Without omp's idle order (omp before 19.5, or an older feed writer) the
-- timer's pieces alone, unnamed.
local function key_rows(idle: Idle.Settings): { any }
	local rows: { any } = { key_row("full", "Full context cached") }
	local steps = Idle.steps(idle)
	local lead = math.floor((Idle.lead(3600) :: number) / 60)
	if steps == nil then
		table.insert(rows, key_row("mark", "Compaction point, " .. lead .. " min before cold", "context.compaction"))
		table.insert(rows, key_row("kept", "Summary · full context still cached"))
		return rows
	end
	if steps.timer[1] ~= nil then
		table.insert(rows, key_row("mark", step_text(lead .. " min before cold: ", steps.timer), "context.compaction"))
		table.insert(rows, key_row("kept", "Summary · full context still cached"))
	end
	table.insert(rows, key_row("cold", if steps.cold[1] ~= nil then step_text("Cold: when you send, ", steps.cold) else "Cold: no compaction"))
	return rows
end

-- The row for Settings › Replies (lib/v_sheets.luau, the Cold cache group).
function V.settings_row(ctx: any): any
	local idle: Idle.Settings? = if ctx.list ~= nil and ctx.list.facts ~= nil then ctx.list.facts.idle else nil
	local on = idle ~= nil and idle.enabled and idle.threshold > 0
	local state: string
	local say: string
	if idle == nil then
		state, say = "–", "Simul has no setting from omp yet"
	elseif not on then
		state, say = "Off", "omp keeps the full context when an agent goes idle"
	else
		state = "On"
		local steps = Idle.steps(idle)
		say = if steps ~= nil and steps.timer[1] == nil and steps.cold[1] == nil
			then "omp's idle method order is empty: it compacts no idle agent"
			else "omp compacts an idle agent above " .. tokens(idle.threshold) .. " tokens:"
	end
	local body: { any } = { U.text("ar-set-l", "Idle compaction", "l"), U.text("ar-set-h", say, "h") }
	if on then
		table.insert(body, U.div("ar-idle-key", key_rows(idle :: Idle.Settings), "key"))
		table.insert(body, U.text("ar-set-h ar-idle-note", "Never on OpenAI Codex: its cache does not expire", "codex"))
	end
	table.insert(body, U.text("ar-set-h ar-idle-where", "omp: /settings › Context › Compaction", "where"))
	return U.div("ar-set ar-idle-setting", {
		U.div("ar-set-b", body, "b"),
		U.div("ar-set-r ar-idle-r", { U.text("ar-idle-state", state, "state"), U.text("ar-set-d", "Read only", "d") }, "r"),
	}, "idle-compaction")
end

return V
