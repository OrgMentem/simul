--!strict
-- `tern inspect --json` for the host half: the Tern CLI's path, and one look
-- through it. The host sets a busy flag before a look and clears it in the
-- look's callback, so a look must always end in its callback: a raise before
-- the callback (the kv read that names the CLI raises when another VM is
-- rewriting kv.json, tern.d.luau) left the flag set for the life of the VM,
-- and no look ran again. `api` is `tern`, or a test's fake (kv, fs, getenv,
-- process, json).

local Inspect = {}

-- The daemon's PATH is short: look for the CLI where the app and its link live.
function Inspect.paths(home: string): { string }
	return {
		"/Applications/Tern.app/Contents/MacOS/tern",
		home .. "/.local/bin/tern",
		"/opt/homebrew/bin/tern",
		"/usr/local/bin/tern",
		"/usr/bin/tern",
	}
end

-- The CLI that installed this package on a host (tools/remote-setup.sh writes
-- the file; no other package has it), while it exists.
local function installer(api: any): string?
	if api.plugin == nil then return nil end
	local ok, path = pcall(api.fs.read, api.plugin.dir .. "/tern-cli", 4096)
	return if ok and type(path) == "string" and string.sub(path, 1, 1) == "/" and api.fs.exists(path) then path else nil
end

-- The Tern CLI: kv `tern`, else the one that installed the package, else the
-- first of Inspect.paths that exists. Raises when the kv read does.
function Inspect.cli(api: any): string?
	local configured = api.kv.get("tern")
	if type(configured) == "string" and configured ~= "" then
		return configured
	end
	local installed = installer(api)
	if installed ~= nil then
		return installed
	end
	for _, path in Inspect.paths(api.getenv("HOME") or "") do
		if api.fs.exists(path) then
			return path
		end
	end
	return nil
end

-- Asks Tern for the transcript of each pane; runs `done(info)` once with the
-- decoded answer, or nil when it could not be had. It never raises: a CLI
-- that cannot be looked up, a spawn that fails and an answer that is no JSON
-- all end in `done(nil)`. `warn(key, ...)` is the host's warn_once. `window`:
-- the window key whose panes it lists, as `tern --window` takes it; nil for
-- the first window's.
function Inspect.run(api: any, timeout_ms: number, warn: (key: string, ...any) -> (), done: (info: any?) -> (), window: string?)
	local looked, cli = pcall(Inspect.cli, api)
	if not looked then
		warn("cli-lookup", "cannot look for the tern binary", tostring(cli))
		done(nil)
		return
	end
	if cli == nil then
		warn("cli", "no tern binary found; only directory matches are possible")
		done(nil)
		return
	end
	local started, err = pcall(function()
		local argv = { cli, "inspect", "--json" }
		if window ~= nil then
			table.insert(argv, "--window")
			table.insert(argv, window)
		end
		api.process.run(argv, { timeout_ms = timeout_ms }, function(result: any, _cx: any)
			if result.status ~= 0 then
				warn("inspect", "tern inspect failed", result.status, result.stderr)
				done(nil)
				return
			end
			local ok, info = pcall(api.json.decode, result.stdout)
			if not ok then
				warn("inspect-json", "tern inspect gave no JSON")
			end
			done(if ok then info else nil)
		end)
	end)
	if not started then
		warn("inspect-spawn", "cannot run", cli, tostring(err))
		done(nil)
	end
end

return Inspect
