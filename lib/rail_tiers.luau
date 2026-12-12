--!strict
-- The warm/cold edge on the rails (0.392.0; user, 2026-12-12, of the
-- prototype/rail-tiers designs: "i also want to see some separator in the
-- rail between warm and cold … so both have the best UX", then "C"). In the
-- needs-you rail (lib/rail.luau) and the idle rail (lib/snooze.luau), each
-- run of warm pips sits in a faint warm sleeve (rail.css `.ar-rail-trk`),
-- rounded at the run's ends, with a small gap before the first pip after
-- the edge. A pip is warm when its card's cache deadline is still ahead
-- (in needs you the agent of the card's cache line; in idle a pip with
-- cache left); an unknown cache counts as cold, as the queue ranks it
-- (simul.luau QUEUE_RANK). The working rail has no sleeve: it sorts by
-- time. The sleeve shows every warm pip, also when the whole rail is warm,
-- and leaves the pips' own colours and dimming alone.

local U = require("./ui")

local RailTiers = {}

-- The classes of pip `i` of a rail whose pips are warm or not (`warms`).
function RailTiers.classes(warms: { boolean }, i: number): string
	local warm = warms[i]
	local prev, after = warms[i - 1], warms[i + 1]
	local out = if warm then " is-warm" else ""
	if prev ~= nil and prev ~= warm then
		out ..= " is-tier-start"
	end
	if warm and prev ~= true then
		out ..= " is-run-first"
	end
	if warm and after ~= true then
		out ..= " is-run-last"
	end
	return out
end

-- A pip's children: the sleeve behind a warm pip's bar, then `inner`.
function RailTiers.kids(warm: boolean, inner: any): { any }
	return if warm then { U.div("ar-rail-trk", nil, "trk"), inner } else { inner }
end

return RailTiers
