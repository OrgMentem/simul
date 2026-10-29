--!strict
-- Run with: luau tests/tones.test.luau
-- The cache vectors of tests/samples/tones.json through Model.clock. Plain luau
-- cannot read a file, so the vectors are listed here too; tests/tones.test.sh
-- runs `luau tests/tones.test.luau -a dump`, compares that list with the JSON
-- and runs the same JSON through the bar script. So the Luau model and the
-- bar's jq give the same tone for the same vector.
local C = require("../lib/contracts")
local Model = require("../lib/model")

type Vector = {
	name: string,
	left: number?, -- seconds from now; nil: no deadline
	ttl: number?,
	state: string,
	seen: boolean,
	tone: C.Tone,
	fill: number,
}

local function v(name: string, left: number?, ttl: number?, state: string, seen: boolean, tone: C.Tone, fill: number): Vector
	return { name = name, left = left, ttl = ttl, state = state, seen = seen, tone = tone, fill = fill }
end

local VECTORS: { Vector } = {
	v("warm, full lifetime left", 300, 300, "warm", false, "warm", 1),
	v("warm, half left", 150, 300, "warm", false, "warm", 0.5),
	v("warm, three fifths left", 180, 300, "warm", false, "warm", 0.6),
	v("warm, one second above the last quarter", 76, 300, "warm", false, "warm", 0.25),
	v("expiring, exactly the last quarter", 75, 300, "expiring", false, "expiring", 0.25),
	v("expiring, 45 s left", 45, 300, "expiring", false, "expiring", 0.15),
	v("expiring, 15 s left", 15, 300, "expiring", false, "expiring", 0.05),
	v("expiring, last second", 1, 300, "expiring", false, "expiring", 0),
	v("cold, deadline now", 0, 300, "cold", false, "cold", 0),
	v("cold, deadline passed", -120, 300, "cold", false, "cold", 0),
	v("warm, more left than the lifetime", 400, 300, "warm", false, "warm", 1),
	v("warm, a stale cold state with time left", 200, 300, "cold", false, "warm", 0.65),
	v("unknown, no deadline", nil, 300, "unknown", false, "unknown", 1),
	v("unknown, no deadline and no lifetime", nil, nil, "unknown", false, "unknown", 1),
	v("cold, the state says cold and there is no deadline", nil, 300, "cold", false, "cold", 0),
	v("warm, no lifetime", 120, nil, "warm", false, "warm", 1),
	v("warm, a lifetime of zero", 100, 0, "warm", false, "warm", 1),
	v("cold, no lifetime", -5, nil, "cold", false, "cold", 0),
	v("expiring, one hour lifetime, exactly the last quarter", 900, 3600, "expiring", false, "expiring", 0.25),
	v("warm, one hour lifetime, one second above the last quarter", 901, 3600, "warm", false, "warm", 0.25),
	v("warm, seen", 150, 300, "warm", true, "warm", 0.5),
	v("expiring, seen", 75, 300, "expiring", true, "expiring", 0.25),
	v("cold, seen", 0, 300, "cold", true, "cold", 0),
	v("unknown, seen", nil, nil, "unknown", true, "unknown", 1),
}

local function text(value: any): string
	return if value == nil then "null" else tostring(value)
end

local args = { ... }
if args[1] == "dump" then
	-- The list tones.test.sh compares with the JSON: one line per vector, the
	-- fill as a whole percentage.
	for _, vec in VECTORS do
		print(table.concat({
			vec.name, text(vec.left), text(vec.ttl), vec.state, text(vec.seen), vec.tone,
			string.format("%d", math.floor(vec.fill * 100 + 0.5)),
		}, "|"))
	end
	return
end

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local NOW = 1793260000

for _, vec in VECTORS do
	local cache: C.Cache = {
		tone = vec.state :: C.Tone,
		left_s = nil,
		deadline = if vec.left ~= nil then NOW + vec.left else nil,
		ttl = vec.ttl,
		seen = vec.seen,
	}
	local fill, tone = Model.clock(cache, NOW)
	check(
		"clock: " .. vec.name,
		tone == vec.tone and math.abs(fill - vec.fill) < 1e-9,
		string.format("got %s %g, want %s %g", tone, fill, vec.tone, vec.fill)
	)
end

-- A cache the agent does not have reads as unknown with a full line.
do
	local fill, tone = Model.clock(nil, NOW)
	check("clock: no cache is unknown and full", tone == "unknown" and fill == 1)
end

-- The time left comes from the deadline, never from the list's `left_s`.
do
	local cache: C.Cache = { tone = "warm", left_s = 240, deadline = NOW + 20, ttl = 300, seen = false }
	local fill, tone = Model.clock(cache, NOW)
	check("clock: left_s is a snapshot, the deadline decides", tone == "expiring" and math.abs(fill - 0.05) < 1e-9, string.format("%s %g", tone, fill))
	local later, later_tone = Model.clock(cache, NOW + 20)
	check("clock: the same cache is cold at its deadline", later_tone == "cold" and later == 0)
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
