--!strict
-- Hands `attention.json` to the SketchyBar item: writes the file atomically,
-- then runs `sketchybar --trigger simul_changed`. Both halves use it: the
-- window that holds the export lease writes the queue, and the host half
-- marks the file stale when no window does.
--
-- The write is a temporary file in the same folder moved over the real one, so a
-- reader never sees half a file; the shell makes the file, so it is private from
-- the first byte. One write is in flight at a time; sends made
-- meanwhile collapse into one write of the latest payload. The spawn is
-- asynchronous, which keeps a window hook far inside its 50 ms budget.

local publish = {}

publish.EVENT = "simul_changed"
publish.FILE = "attention.json"

-- Neither the daemon nor a window is guaranteed a PATH that reaches Homebrew:
-- look for SketchyBar where it is installed.
local SKETCHYBAR_PATHS = { "/opt/homebrew/bin/sketchybar", "/usr/local/bin/sketchybar" }

-- Makes the folder when it is not there, writes the payload from stdin to the
-- temporary file, moves it into place, then triggers the event when a
-- SketchyBar binary was found. Positional arguments: nothing is parsed by the
-- shell. The file holds project names and session titles, so the shell makes
-- it mode 600 (umask 077), in a folder it makes mode 700; a folder that was
-- there keeps its mode, and the file in it is still 600. Exit 1: the folder,
-- the write or the move failed (the temporary file is removed); 2: SketchyBar
-- did not take the trigger (usually: it is not running).
local SCRIPT = 'umask 077; [ -d "$1" ] || mkdir -p "$1" || exit 1; cat > "$2" && mv -f "$2" "$3" || { rm -f "$2"; exit 1; }; [ -n "$4" ] || exit 0; "$4" --trigger "$5" >/dev/null 2>&1 || exit 2'

-- Where `attention.json` goes: kv `export_dir`, else `$XDG_STATE_HOME/simul`,
-- else `~/.local/state/simul`. The item and the hotkey read the same path
-- (`SIMUL_STATE` there, and the same two defaults).
function publish.dir(): string
	local configured = tern.kv.get("export_dir")
	if type(configured) == "string" and configured ~= "" then
		return configured
	end
	local xdg = tern.getenv("XDG_STATE_HOME")
	if xdg ~= nil and xdg ~= "" then
		return xdg .. "/simul"
	end
	return (tern.getenv("HOME") or "") .. "/.local/state/simul"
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

-- A channel with one write in flight at a time. The shell moves the file
-- whether or not its callback runs. Tern pauses a hook that runs over its
-- budget (5 s, up to 5 min) and runs the callbacks that came due afterwards;
-- a pause can be long, so a write with no answer after its timeout counts as
-- ended, and the export goes on from the hooks that still run.
local WRITE_TIMEOUT_MS = 5000

function publish.channel(): Channel
	local busy_at: number? = nil
	local pending: { dir: string, body: string }? = nil
	local warned = false

	local flush
	flush = function()
		if pending == nil or (busy_at ~= nil and tern.now() - busy_at < WRITE_TIMEOUT_MS + 1000) then
			return
		end
		local job = pending :: { dir: string, body: string }
		pending = nil
		local final = job.dir .. "/" .. publish.FILE
		-- Unique per VM: two windows and the host may publish at once.
		local tmp = string.format("%s/.%s.%d.%d.tmp", job.dir, publish.FILE, math.random(1, 2 ^ 30), math.floor(tern.now()))
		local at = tern.now()
		busy_at = at
		local started, spawn_err = pcall(function()
			tern.process.run(
				{ "/bin/sh", "-c", SCRIPT, "sh", job.dir, tmp, final, publish.sketchybar() or "", publish.EVENT },
				{ timeout_ms = WRITE_TIMEOUT_MS, stdin = job.body },
				function(result: ProcessResult, _cx: WindowCx?)
					-- A late answer to a write the channel already gave up on
					-- leaves the newer write alone.
					if busy_at == at then
						busy_at = nil
					end
					if result.status == 1 then
						tern.log.warn("simul: cannot write", final, result.stderr)
					elseif result.status ~= 0 and not warned then
						-- Expected while SketchyBar is not running; said once per VM.
						warned = true
						tern.log.info("simul: sketchybar did not take", publish.EVENT, result.status)
					end
					flush()
				end
			)
		end)
		if not started then
			busy_at = nil
			tern.log.warn("simul: cannot run /bin/sh", spawn_err)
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
