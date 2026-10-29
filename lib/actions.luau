--!strict
-- Window-side actions for one roster (wave 2, Actions slice). Reads the block's
-- outbox, checks identity and state again, acts, and writes acks with durable
-- dispatch records (lib/contracts.luau). Acts: jump, dismiss, send
-- (cx.agents:ask; never to waiting_input), interrupt, close (cx.agents:stop),
-- start (cx.agents:start, then cx.layout:move_to_new_tab into the project's
-- session without focus), unpark, restart, full text, settings, refresh.

local C = require("./contracts")

local Actions = {}

-- The calls that reach agents and panes. The window builds them from the
-- callback's fresh `cx` (cx.agents:ask, transcript, interrupt, stop, start;
-- cx.layout:move_to_new_tab; the listed agent's `delivery_error`), or from
-- fixture.verbs in the fixture. A call that raises returns false and the error.
export type Verbs = {
	ask: (cx: any, pane: number, text: string) -> (boolean, string?),
	transcript: (cx: any, pane: number, last: number) -> { { role: string, text: string } }?,
	interrupt: (cx: any, pane: number) -> (boolean, string?),
	stop: (cx: any, pane: number) -> (boolean, string?),
	start: (cx: any, prompt: string, cwd: string) -> (number?, string?),
	move_to_new_tab: (cx: any, pane: number, session: number?) -> (boolean, string?),
	delivery_error: (cx: any, pane: number) -> string?,
}

export type Ctx = {
	window: string,
	gen: string, -- this window half's OWNER token
	now: number,
	roster_pane: number,
	agents: { any }, -- this poll's radar.Agent rows (after radar.pairs)
	project_sessions: { [string]: number }?, -- cwd -> the session holding most of its agents
	verbs: Verbs,
	-- The window's own 0.13 verbs, which the matching acts call:
	jump: (cx: any, pane: number, session: number?) -> (),
	dismiss: (cx: any, pane: number) -> (),
	restart: (cx: any, panes: { number }) -> (),
	unpark: (cx: any, pane: number) -> boolean,
	settings: (cx: any, name: string, value: any) -> (),
	refresh: (cx: any) -> (),
}

-- Handles the outbox's new records; returns the acks to write. A record runs at
-- most once: its id is acked before the effect, and a dispatched send is never
-- sent again (a reload adopts it read-only).
function Actions.handle(cx: any, outbox: C.Outbox?, acks: C.Acks?, ctx: Ctx): C.Acks
	error("not built yet: Actions.handle (wave 2, Actions slice)")
end

-- One receipt step: checks at most one pending dispatch against the transcript
-- (Contracts.TIME.receipt_last messages); returns the acks to write.
function Actions.tick(cx: any, acks: C.Acks, ctx: Ctx): C.Acks
	error("not built yet: Actions.tick (wave 2, Actions slice)")
end

-- Whether a listed agent still matches what the block saw; why not, otherwise.
function Actions.identity_ok(agent: any?, id: C.Identity): (boolean, string?)
	error("not built yet: Actions.identity_ok (wave 2, Actions slice)")
end

-- A short fingerprint of a text: its length and a hash.
function Actions.fingerprint(text: string): string
	error("not built yet: Actions.fingerprint (wave 2, Actions slice)")
end

-- Whether the user messages now show `text_fp` as new after `baseline` (lists
-- aligned by their overlap); nil when that cannot be told (no overlap).
function Actions.delivered(baseline: { string }?, users: { string }, text_fp: string): boolean?
	error("not built yet: Actions.delivered (wave 2, Actions slice)")
end

return Actions
