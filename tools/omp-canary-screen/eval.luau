--!strict
-- Runs lib/omp_words.luau on what omp drew, for tools/omp-canary-screen/check.ts:
--   luau tools/omp-canary-screen/eval.luau -a '[{"fn":"queue_text","args":["a\nb"]}, {"fn":"DECK_PIP"}]'
-- A function entry is called with `args`; a constant entry gives its value.
-- {"fn":"Ask.read","args":[tree]} runs lib/ask.luau's reader on a drawn tree
-- and gives its deck as {"at":..,"of":..,"done":..} (null when none read).
-- Prints one JSON value per call, in order (null for nil).
local json = require("../../tests/helpers/json")
local OmpWords = require("../../lib/omp_words") :: any
local Ask = require("../../lib/ask")

local calls = json.decode((...) :: string)
for _, call in calls do
	if call.fn == "Ask.read" then
		local read = Ask.read(call.args[1])
		local deck = if read ~= nil then read.deck else nil
		print(if deck == nil then "null" else string.format('{"at":%d,"of":%d,"done":%s}', deck.at, deck.of, tostring(deck.done)))
		continue
	end
	local entry = OmpWords[call.fn]
	local value: any = entry
	if type(entry) == "function" then
		value = entry(table.unpack(call.args or {}))
	end
	if value == nil then
		print("null")
	elseif type(value) == "boolean" then
		print(tostring(value))
	else
		print(json.quote(tostring(value)))
	end
end
