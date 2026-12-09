--!strict
local Inspect = require("./lib/inspect")
local Launch = {}

function Launch.command(api: any, folder: string, fenced: (string) -> boolean): (string?, string?)
	if folder:sub(1, 1) ~= "/" or folder:find("%c") or not api.fs.exists(folder .. "/.") or fenced(folder) then
		return nil, "The projects folder is not available"
	end
	local ok, cli = pcall(Inspect.cli, api)
	if not ok or not cli then return nil, "Open omp needs the Tern CLI on this host" end
	return cli, nil
end

-- Use the block host's daemon even when a physical phone sent the tap. Tern
-- resolves the pane to its window's session; no desktop route is involved.
function Launch.open(api: any, cx: any, folder: string, fenced: (string) -> boolean)
	local cli, why = Launch.command(api, folder, fenced)
	if not cli then cx:toast("error", why); return end
	local ok = pcall(api.process.run, { cli, "new", "tab", "--cwd", folder, "--", "omp" },
		{ env = { TERN_PANE = tostring(cx.pane) }, timeout_ms = 5000 }, function(result: any)
			if result.status ~= 0 then cx:toast("error", "Tern could not open omp on this host", result.stderr) end
		end)
	if not ok then cx:toast("error", "Tern could not open omp on this host") end
end

return Launch
