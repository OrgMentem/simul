--!strict
-- How far another host's clock is from this machine's, from answers that
-- carry its whole-second time (omp/FEED.md §10). A slow answer only ever makes
-- the difference look larger, so a smaller one counts at once, and a larger
-- one only when several answers in a row agree. Rounding moves a sample by one
-- second either way. A smaller move counts only if repeated samples put the
-- clock on the other side of the limit for using the feed.
local Clock = { MOVE_S = 2, AGREE = 5, SKEW_S = 30 }

export type Clock = { value: number?, low: number?, seen: number }

function Clock.new(): Clock
	return { value = nil, low = nil, seen = 0 }
end

-- `sample`: this machine's time less the host's, as an answer arrived.
function Clock.note(clock: Clock, sample: number)
	local value = clock.value
	if value == nil or sample <= value - Clock.MOVE_S then
		clock.value, clock.low, clock.seen = sample, nil, 0
	elseif sample >= value + Clock.MOVE_S or (math.abs(sample) > Clock.SKEW_S) ~= (math.abs(value) > Clock.SKEW_S) then
		if clock.low ~= nil and (clock.low < value) ~= (sample < value) then
			clock.low, clock.seen = nil, 0
		end
		clock.low = math.min(clock.low or sample, sample)
		clock.seen += 1
		if clock.seen >= Clock.AGREE then
			clock.value, clock.low, clock.seen = clock.low, nil, 0
		end
	else
		clock.low, clock.seen = nil, 0
	end
end

return Clock
