--!strict
-- Runs omp/history.ts, which leaves a conversation's index and pages in a
-- folder beside the feed: for lib/history.luau on this machine, and for
-- lib/remote_service.luau on another host.
local Run = { TIMEOUT_MS = 20000 }

function Run.feed_dir(api: any): string
	return api.getenv("SIMUL_FEED_DIR") or ((api.getenv("HOME") or "") .. "/.omp/run/simul")
end

function Run.folder(api: any, session: string): string
	return Run.feed_dir(api) .. "/history/" .. session
end

-- The file `--unit` writes for a unit.
function Run.unit_file(id: string): string
	return "u-" .. (string.gsub(id, "[^A-Za-z0-9_.%-]", "_")) .. ".json"
end

-- `file`: the session's file or its id; `unit`: write this unit whole, too.
-- `done` gets the process's result. Only the outline knows a rewind that
-- nothing followed yet, so every run names it.
function Run.start(api: any, bin: string, session: string, file: string, unit: string?, done: (result: any) -> ()): (boolean, string)
	local argv = { bin, api.plugin.dir .. "/omp/history.ts", file, Run.folder(api, session) }
	if unit ~= nil then
		table.insert(argv, "--unit")
		table.insert(argv, unit)
	end
	local outline = Run.feed_dir(api) .. "/" .. session .. ".outline"
	local known, there = pcall(api.fs.exists, outline)
	if known and there then
		table.insert(argv, "--outline")
		table.insert(argv, outline)
	end
	local started, err = pcall(api.process.run, argv, { env = { BUN_BE_BUN = "1" }, timeout_ms = Run.TIMEOUT_MS }, done)
	return started, tostring(err)
end

return Run
