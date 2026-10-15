--!strict
-- Hands `attention.json` to the SketchyBar item: writes the file atomically,
-- then runs `sketchybar --trigger agent_radar_changed`. Both halves use it: the
-- window that holds the export lease writes the queue head, and the host half
-- marks the file stale when no window does.
--
-- The write is a temporary file in the same folder moved over the real one, so a
-- reader never sees half a file. One write is in flight at a time; sends made
-- meanwhile collapse into one write of the latest payload. The spawn is
-- asynchronous, which keeps a window hook far inside its 50 ms budget.

local publish = {}

publish.EVENT = "agent_radar_changed"
publish.FILE = "attention.json"

-- Neither the daemon nor a window is guaranteed a PATH that reaches Homebrew:
-- look for SketchyBar where it is installed.
local SKETCHYBAR_PATHS = { "/opt/homebrew/bin/sketchybar", "/usr/local/bin/sketchybar" }

-- Moves the temporary file into place, then triggers the event when a
-- SketchyBar binary was found. Positional arguments: nothing is parsed by the
-- shell. Exit 1: the move failed; 2: SketchyBar did not take the trigger
-- (usually: it is not running).
local SCRIPT = 'mv -f "$1" "$2" || exit 1; [ -n "$3" ] || exit 0; "$3" --trigger "$4" >/dev/null 2>&1 || exit 2'

-- Where `attention.json` goes: kv `export_dir`, else `$XDG_STATE_HOME/agent-radar`,
-- else `~/.local/state/agent-radar`. The item and the hotkey read the same path
-- (`AGENT_RADAR_STATE` there, and the same two defaults).
function publish.dir(): string
	local configured = tern.kv.get("export_dir")
	if type(configured) == "string" and configured ~= "" then
		return configured
	end
	local xdg = tern.getenv("XDG_STATE_HOME")
	if xdg ~= nil and xdg ~= "" then
		return xdg .. "/agent-radar"
	end
	return (tern.getenv("HOME") or "") .. "/.local/state/agent-radar"
end

-- The SketchyBar binary: kv `sketchybar`, else the first Homebrew path that
-- exists, else nil (the file is still written).
function publish.sketchybar(): string?
	local configured = tern.kv.get("sketchybar")
	if type(configured) == "string" and configured ~= "" then
		return configured
	end
	for _, path in SKETCHYBAR_PATHS do
		if tern.fs.exists(path) then
			return path
		end
	end
	return nil
end

-- The decoded `attention.json` of `dir`, or nil when it is missing or not JSON.
function publish.read(dir: string): any?
	local ok, value = pcall(function()
		return tern.json.decode(tern.fs.read(dir .. "/" .. publish.FILE, 64 * 1024))
	end)
	return if ok then value else nil
end

export type Channel = {
	-- Writes `payload` to `dir`, when no write is in flight; else once it ends.
	send: (dir: string, payload: any) -> (),
}

-- A channel with one write in flight at a time.
function publish.channel(): Channel
	local busy = false
	local pending: { dir: string, body: string }? = nil
	local warned = false

	local flush
	flush = function()
		if busy or pending == nil then
			return
		end
		local job = pending :: { dir: string, body: string }
		pending = nil
		local final = job.dir .. "/" .. publish.FILE
		-- Unique per VM: two windows and the host may publish at once.
		local tmp = string.format("%s/.%s.%d.%d.tmp", job.dir, publish.FILE, math.random(1, 2 ^ 30), math.floor(tern.now()))
		local ok, err = pcall(function()
			tern.fs.mkdir(job.dir)
			tern.fs.write(tmp, job.body)
		end)
		if not ok then
			tern.log.warn("agent-radar: cannot write", final, err)
			pcall(tern.fs.remove, tmp)
			return
		end
		busy = true
		local started, spawn_err = pcall(function()
			tern.process.run(
				{ "/bin/sh", "-c", SCRIPT, "sh", tmp, final, publish.sketchybar() or "", publish.EVENT },
				{ timeout_ms = 5000 },
				function(result: ProcessResult, _cx: WindowCx?)
					busy = false
					if result.status == 1 then
						tern.log.warn("agent-radar: cannot move", tmp, "to", final, result.stderr)
						pcall(tern.fs.remove, tmp)
					elseif result.status ~= 0 and not warned then
						-- Expected while SketchyBar is not running; said once per VM.
						warned = true
						tern.log.info("agent-radar: sketchybar did not take", publish.EVENT, result.status)
					end
					flush()
				end
			)
		end)
		if not started then
			busy = false
			tern.log.warn("agent-radar: cannot run /bin/sh", spawn_err)
			pcall(tern.fs.remove, tmp)
		end
	end

	return {
		send = function(dir: string, payload: any)
			pending = { dir = dir, body = tern.json.encode(payload) }
			flush()
		end,
	}
end

return publish
