--!strict
-- Runs lib/omp_words.luau on what omp drew, for tools/omp-canary-screen/check.ts:
--   luau tools/omp-canary-screen/eval.luau -a '[{"fn":"queue_text","args":["a\nb"]}, {"fn":"DECK_PIP"}]'
-- A function entry is called with `args`; a constant entry gives its value.
-- {"fn":"Ask.read","args":[tree]} runs lib/ask.luau's reader on a drawn tree
-- and gives what the canary checks (null when none read): `deck`
-- {"at":..,"of":..,"done":..}, `step`, the note step's `note_for`, `field`,
-- `save` and `keep` (the ids its events go to), `notes` ("<field>.<option>"
-- from 1 to a saved note) and `editors` (each field with an open editor).
-- Prints one JSON value per call, in order (null for nil).
local json = require("../../tests/helpers/json")
local OmpWords = require("../../lib/omp_words") :: any
local Ask = require("../../lib/ask")

-- JSON of strings, numbers, booleans and string-keyed tables (keys sorted).
local function encode(value: any): string
	if type(value) == "string" then
		return json.quote(value)
	elseif type(value) == "number" or type(value) == "boolean" then
		return tostring(value)
	elseif type(value) ~= "table" then
		return "null"
	end
	local keys: { string } = {}
	for key in value do
		table.insert(keys, key)
	end
	table.sort(keys)
	local parts: { string } = {}
	for _, key in keys do
		table.insert(parts, json.quote(key) .. ":" .. encode(value[key]))
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

local calls = json.decode((...) :: string)
for _, call in calls do
	if call.fn == "Ask.read" then
		local read = Ask.read(call.args[1])
		if read == nil then
			print("null")
			continue
		end
		local notes: { [string]: string } = {}
		local editors: { [string]: boolean } = {}
		for j, field in read.fields or {} do
			for _, item in field.items do
				if item.note ~= nil and item.n ~= nil then
					notes[j .. "." .. item.n] = item.note
				end
			end
			if field.editor ~= nil then
				editors[tostring(j)] = true
			end
		end
		print(encode({
			deck = if read.deck ~= nil then { at = read.deck.at, of = read.deck.of, done = read.deck.done } else nil,
			step = read.step,
			note_for = read.note_for,
			field = read.field,
			save = read.buttons["save-note"],
			keep = read.buttons.cancel,
			notes = notes,
			editors = editors,
		}))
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
