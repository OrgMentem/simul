--!strict
-- The palette (0.73.0; setting `palette`, Contracts.CHOICES): one function
-- gives each reason its tone and glyph, for the rail's pips, the card's reason
-- pill and the projects view's reason glyph. Pure: no `tern` calls.
--
-- A reason has a kind (C.ReasonKind). A classified `asks` also has a main
-- request, and its group (Contracts.REQUEST_KINDS[...].group) is what the card
-- says ("decide", "tell", "sign in", "do", "wait"). The tone is a class
-- (`is-t-<tone>`) whose colour carbonfox-style tokens give in carousel.css's
-- palette block; the palettes only decide which tone a reason gets:
--
--   signal       stuck (failed, undrawn, blocked) is the failure tone; "your
--                answer" (dialog, waiting, asks, offers, and the groups
--                decide, tell and sign in) is the needs-you tone; the rest is
--                muted. The rail shows each card's glyph.
--   multicolour  stuck is the failure tone; dialog and waiting the needs-you
--                tone; decide, tell and sign in one hue (ask); do another;
--                done its own (ok); the rest is muted. The rail shows bars.
--   mono         only stuck has a colour. The rail shows bars.
--
-- Tones: stuck, you, now, ask, do, done, mute.

local C = require("./contracts")

local Palette = {}

export type Mark = {
	tone: string,
	-- The request group of a classified `asks` (its main request's), else nil.
	group: string?,
	glyph: string,
}

Palette.NAMES = { "signal", "multicolour", "mono" }

-- The glyphs of the reason kinds (the first six are plan 3.1's; ◌ is an agent
-- Tern no longer draws) and of the request groups (0.73.0). They draw in
-- Tern's fonts (checked in the sandbox, 2026-11-08).
Palette.GLYPH = {
	undrawn = "◌",
	dialog = "◇",
	waiting = "⏸",
	failed = "✕",
	blocked = "◷",
	asks = "?",
	offers = "→",
	done = "✓",
	unsure = "?",
	finished = "•",
	awaits = "◷",
	not_taken = "!",
	unanswered = "?",
	-- The request groups (a classified `asks`).
	decide = "⑂",
	tell = "✎",
	sign_in = "⚿",
	step = "▷",
	wait = "◔",
} :: { [string]: string }

-- `value` when it is a palette, else "signal".
function Palette.read(value: any): string
	return C.read_choice("palette", value) or "signal"
end

local GROUP_OF: { [string]: string } = {}
local RANK: { [string]: number } = {}
for _, kind in C.REQUEST_KINDS do
	GROUP_OF[kind.id] = kind.group
end
for i, group in C.REQUEST_GROUPS do
	RANK[group] = i
end

-- The group of a request kind (C.RequestKind), or nil for an unknown one.
function Palette.group_of(kind: string): string?
	return GROUP_OF[kind]
end

-- A classified turn's main request: the first request (in the agent's order)
-- of the earliest group in Contracts.REQUEST_GROUPS, and its group. Nil, nil
-- when the reason has no requests.
function Palette.main(reason: C.Reason?): (C.Request?, string?)
	local requests = if reason ~= nil then reason.requests else nil
	if requests == nil then
		return nil, nil
	end
	local best: C.Request? = nil
	local best_group: string? = nil
	local best_rank = math.huge
	for _, request in requests do
		local group = GROUP_OF[request.kind]
		local rank = if group ~= nil then RANK[group] or math.huge else math.huge
		if group ~= nil and rank < best_rank then
			best, best_group, best_rank = request, group, rank
		end
	end
	return best, best_group
end

-- The group a card shows for its reason: the main request's group of a
-- classified `asks`, else nil.
function Palette.group(reason: C.Reason?): string?
	if reason == nil or reason.kind ~= "asks" then
		return nil
	end
	local _, group = Palette.main(reason)
	return group
end

local STUCK: { [string]: boolean } = { failed = true, undrawn = true, blocked = true }
local YOU: { [string]: boolean } = { dialog = true, waiting = true, asks = true, offers = true }
local ANSWER: { [string]: boolean } = { decide = true, tell = true, sign_in = true }

-- The tone of a reason kind (and a group) in a palette.
function Palette.tone(palette: string?, kind: string, group: string?): string
	local name = Palette.read(palette)
	if STUCK[kind] then
		return "stuck"
	elseif name == "mono" then
		return "mute"
	end
	if name == "signal" then
		if group ~= nil then
			return if ANSWER[group] then "you" else "mute"
		end
		return if YOU[kind] then "you" else "mute"
	end
	-- multicolour
	if group ~= nil then
		if ANSWER[group] then
			return "ask"
		end
		return if group == "step" then "do" else "mute"
	end
	if kind == "dialog" or kind == "waiting" then
		return "now"
	elseif kind == "asks" or kind == "offers" then
		return "ask"
	end
	return if kind == "done" then "done" else "mute"
end

-- The mark of a reason (nil: an agent with no reason, drawn muted with a dot).
function Palette.mark(palette: string?, reason: C.Reason?): Mark
	if reason == nil then
		return { tone = "mute", glyph = Palette.GLYPH.finished }
	end
	local group = Palette.group(reason)
	return {
		tone = Palette.tone(palette, reason.kind, group),
		group = group,
		glyph = Palette.GLYPH[group or reason.kind] or Palette.GLYPH.finished,
	}
end

return Palette
