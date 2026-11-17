--!strict
-- The fixture's `idle-lapse` scenario (prototype/fixture.luau): the cards of
-- `idle-compact`, and "Split the importer" (pane 9232) plays its 1-hour cache
-- from 17 min left to cold in 45 s: grey, red at 15 min (the last quarter),
-- omp's idle compaction at 6 min 5 s left (lib/idle.luau Idle.lead), then
-- its full context still cached until cold. The clock slows around the
-- compaction, so the line's dashes, its mark, the moment and the context
-- line's note can be watched without waiting (user, 2026-11-17: "I want to
-- be able to see that without having to wait in the sandbox"). For the
-- moment after the compaction (Idle.MOMENT_S) it runs at the real pace, so
-- the summary's time on the cache's clock (fixture.cold_compaction) is the
-- real one while the moment plays. The window's 3 s poll moves it, and the
-- meter's own transition smooths each step. The scenario's palette command
-- plays it again.

local Idle = require("../lib/idle")

local L = {}

L.PANE = 9232
L.TTL = 3600
-- Cache left when omp compacts it: 365 s.
L.AT = Idle.lead(L.TTL) :: number

-- (seconds since the scenario began, cache left): straight lines between.
local KEYS = { { 0, 17 * 60 }, { 6, 15 * 60 }, { 15, 8 * 60 }, { 27, L.AT }, { 27 + Idle.MOMENT_S, L.AT - Idle.MOMENT_S }, { 45, 0 } }

-- Seconds of cache left `t` seconds after the scenario began; negative once cold.
function L.left(t: number): number
	if t <= 0 then
		return KEYS[1][2]
	end
	for i = 2, #KEYS do
		local a, b = KEYS[i - 1], KEYS[i]
		if t <= b[1] then
			return a[2] + (b[2] - a[2]) * (t - a[1]) / (b[1] - a[1])
		end
	end
	return -(t - KEYS[#KEYS][1])
end

-- Seconds after the scenario began when omp compacts the card.
function L.compacted(): number
	for i = 2, #KEYS do
		local a, b = KEYS[i - 1], KEYS[i]
		if L.AT <= a[2] and L.AT >= b[2] then
			return a[1] + (b[1] - a[1]) * (a[2] - L.AT) / (a[2] - b[2])
		end
	end
	return 0
end

return L
