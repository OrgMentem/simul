--!strict
-- omp's idle compaction in Settings (user, 2026-11-17: "I don't see any
-- mention in settings"; "the settings page is ambiguous. It's got the pills
-- for 200k and remote with no real clarity"): a read-only row on Settings ›
-- Replies, under Cold cache. One sentence says what omp will do, with omp's own values and words
-- (its settings "Idle Compaction" and "Idle Compaction Threshold", the method
-- "Server compaction"); a key draws the card's cache line in short pieces;
-- the last line says where to change it in omp. The values come from the
-- feeds' `idle_compaction` (C.Facts `idle`, lib/wmodel.luau).

local Idle = require("./idle")
local U = require("./ui")

local V = {}

-- omp's names for its compaction methods (session/compaction-methods.ts).
local METHOD: { [string]: string } = {
	remote = "server compaction", snapcompact = "snapcompact", handoff = "a handoff", soft = "soft compaction", shake = "shake",
}

local function tokens(n: number): string
	if n >= 1e6 then
		return (if n % 1e6 == 0 then tostring(n // 1e6) else string.format("%.1f", n / 1e6)) .. "M"
	end
	return tostring(math.floor(n / 1000)) .. "K"
end

-- A short piece of the card's cache line (cards.css): "full" solid, "kept"
-- dashed, "mark" both, meeting at the mark.
local function swatch(kind: string): any
	local parts: { any } = if kind == "full" then { { value = 1 } }
		elseif kind == "kept" then { { value = 1, hatch = true } }
		else { { value = 0.5, hatch = true }, { value = 0.5 } }
	local props: { [string]: any } = { key = "m", role = "ar.cache", style = "bar", value = 1, parts = parts }
	if kind == "mark" then
		props.marks = { { at = 0.5 } }
	end
	return U.div("ar-idle-swatch", { U.node("meter", props) }, "sw")
end

local function key_row(kind: string, text: string, icon: string?): any
	local kids: { any } = { swatch(kind) }
	if icon ~= nil then
		table.insert(kids, U.icon(icon))
	end
	table.insert(kids, U.text("ar-idle-key-t", text, "t"))
	return U.div("ar-idle-key-r", kids, kind)
end

-- The row for Settings › Replies (lib/v_sheets.luau, the Cold cache group).
function V.settings_row(ctx: any): any
	local idle = if ctx.list ~= nil and ctx.list.facts ~= nil then ctx.list.facts.idle else nil
	local on = idle ~= nil and idle.enabled and idle.threshold > 0
	local state: string
	local say: string
	if idle == nil then
		state, say = "–", "omp has not said yet whether it compacts idle agents"
	elseif not on then
		state, say = "Off", "omp leaves idle agents as they are: their full context stays, and their cache goes cold."
	else
		state = "On"
		local method = METHOD[idle.methods[1] or ""] or idle.methods[1]
		say = string.format("When an idle agent has over %s tokens, omp compacts it %d min before its 1-hour cache goes cold%s. Until cold, a reply in Simul restores the full context first.",
			tokens(idle.threshold), math.floor((Idle.lead(3600) :: number) / 60), if method ~= nil then ", by " .. method .. " first" else "")
	end
	local body: { any } = { U.text("ar-set-l", "Idle compaction", "l"), U.text("ar-set-h", say, "h") }
	if on then
		table.insert(body, U.div("ar-idle-key", {
			key_row("full", "Full context in cache"),
			key_row("mark", "omp compacts here", "context.compaction"),
			key_row("kept", "Compacted · full context still cached"),
		}, "key"))
	end
	table.insert(body, U.text("ar-set-h ar-idle-where", "Set in omp: /settings › Context › Idle Compaction", "where"))
	return U.div("ar-set ar-idle-setting", {
		U.div("ar-set-b", body, "b"),
		U.div("ar-set-r ar-idle-r", { U.text("ar-idle-state", state, "state"), U.text("ar-set-d", "in omp", "d") }, "r"),
	}, "idle-compaction")
end

return V
