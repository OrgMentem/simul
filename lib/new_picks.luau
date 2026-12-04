--!strict
-- What the new-agent form's order is worth: one JSON line per agent the form
-- started, in the plugin's data folder (`new-agent-picks.jsonl`, the newest
-- KEEP lines): when, how step 1 was used and where the picked card sat
-- (lib/new_agent.luau `pick_of`). `tools/new-picks` sums it up. Nothing
-- leaves the Mac, and no folder or text is kept.
local Picks = {}

Picks.FILE = "new-agent-picks.jsonl"
Picks.KEEP = 1000
-- A file grown past this (KEEP lines are about 80 KB) is started again.
Picks.MAX_BYTES = 256 * 1024

-- `old` with `line` added, its newest `keep` lines kept.
function Picks.append(old: string, line: string, keep: number): string
	local lines: { string } = {}
	for each in string.gmatch(old, "[^\n]+") do table.insert(lines, each) end
	table.insert(lines, line)
	return table.concat(lines, "\n", math.max(1, #lines - keep + 1)) .. "\n"
end

-- Records `pick` (nil: a start the form did not track) at `at`, epoch s.
-- A failure costs the line only.
function Picks.record(api: any, pick: { [string]: any }?, at: number)
	if type(pick) ~= "table" or type(pick.how) ~= "string" then return end
	pcall(function()
		local path = api.plugin.data .. "/" .. Picks.FILE
		local old = ""
		if api.fs.exists(path) then
			local ok, text = pcall(api.fs.read, path, Picks.MAX_BYTES)
			if ok and type(text) == "string" then old = text end
		end
		local line = api.json.encode({ v = 1, at = at, how = pick.how, rank = pick.rank, of = pick.of, cursor = pick.cursor })
		api.fs.write(path, Picks.append(old, line, Picks.KEEP))
	end)
end

return Picks
