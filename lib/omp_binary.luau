--!strict
-- The newest omp of this machine, for the host half and for the service on
-- another host (lib/remote_service.luau).

-- Where Tern keeps its configuration, and so its managed omp: the test
-- Tern's `TERN_CONFIG_DIR`, else the platform's default folder.
local function managed(api: any, home: string): { string }
	local out: { string } = {}
	local configured = api.getenv("TERN_CONFIG_DIR")
	if configured ~= nil and configured ~= "" then
		table.insert(out, configured .. "/omp/bin/omp")
	end
	if api.runtime.os == "macos" then
		table.insert(out, home .. "/Library/Application Support/Tern/omp/bin/omp")
	else
		local xdg = api.getenv("XDG_CONFIG_HOME")
		table.insert(out, (if xdg ~= nil and xdg ~= "" then xdg else home .. "/.config") .. "/tern/omp/bin/omp")
	end
	return out
end

-- kv `omp_bin`, else Tern's managed omp, else the first omp in the usual
-- places. Tern links `omp/bin/omp` to the build it installed last and names
-- that build in `omp/state.json` (`installed.version`): the second value is
-- that file for a managed omp, nil for any other binary.
return function(api: any): (string?, string?)
	local configured = api.kv.get("omp_bin")
	if type(configured) == "string" and configured ~= "" then
		return configured, nil
	end
	local home = api.getenv("HOME") or ""
	for _, path in managed(api, home) do
		if api.fs.exists(path) then
			return path, string.sub(path, 1, #path - #"/bin/omp") .. "/state.json"
		end
	end
	for _, path in { home .. "/.local/bin/omp", home .. "/.bun/bin/omp", "/opt/homebrew/bin/omp", "/usr/local/bin/omp", "/usr/bin/omp" } do
		if api.fs.exists(path) then
			return path, nil
		end
	end
	return nil, nil
end
