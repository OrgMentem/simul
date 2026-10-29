--!strict
-- Window-side list builder (wave 1, Model slice). Turns one poll's agents and
-- facts into the schema-2 `List` and the window `Summary`
-- (lib/contracts.luau). Pure apart from its inputs, so tests/model.test.luau
-- covers it with plain `luau`; window.luau publishes the result.

local C = require("./contracts")

local WModel = {}

export type Input = {
	window: string, -- Contracts.window_name(cx:window_key())
	gen: string, -- the window half's OWNER token
	now: number,
	agents: { any }, -- this window's radar.Agent rows (window.luau make_agent)
	queue: { any }, -- radar.attention(agents, now)
	turns: C.Turns?, -- kv turns_v2 (host facts)
	cache: { [number]: any }, -- cache.state(...) per pane
	versions: { [number]: any }?, -- omp version per pane
	latest: string?, -- the newest omp
	parked: { any }?, -- the host's parked panes (radar.parked_panes)
	others: { C.Other },
	error: string?,
	synced: number?,
}

-- The list (rev and at are set by the publisher in window.luau).
function WModel.build(input: Input): C.List
	error("not built yet: WModel.build (wave 1, Model slice)")
end

-- The semantic change key: no ages, no `at`, no `rev`; a new key means a write.
function WModel.key(list: C.List): string
	error("not built yet: WModel.key (wave 1, Model slice)")
end

-- This window's summary for other windows' notes.
function WModel.summary(list: C.List): C.Summary
	error("not built yet: WModel.summary (wave 1, Model slice)")
end

-- Splits an omp session title into its icon glyph, its lowercase tag and the
-- rest: "<icon> LEDGER: Review inbox" -> icon, "ledger", "Review inbox".
function WModel.split_title(title: string): (string?, string?, string)
	error("not built yet: WModel.split_title (wave 1, Model slice)")
end

return WModel
