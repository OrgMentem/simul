--!strict
-- Keeps Tern from hibernating the agents in Needs you (the `keep_awake`
-- setting). Tern sleeps a pane whose program is idle, and a finished turn is
-- idle; only an open question keeps one awake by itself. `tern keep-awake PANE
-- on|off` pins a pane. The pin is one boolean that says nothing about who set
-- it, survives a restart of Tern, and neither wakes nor sleeps a pane.
--
-- Each window stores the panes of its cards in Needs you (`Keep.publish`). The
-- primary host compares them with each `tern inspect` look (`Keep.look`) and
-- pins or unpins. It keeps the pins it set in a file, written before the
-- command runs, so it never takes back a pin the user set and a reload, a
-- crash or a failed command leaves none behind. Not in kv: another process's
-- write of kv.json can drop a key for a moment (lib/kv.luau), and a reload in
-- that moment would make Simul's pins look like the user's.
local C = require("./contracts")
local Kv = require("./kv")
local Whole = require("./whole_file")
local simul = require("./simul")

local Keep = {}

-- How long the commands may run. Until they answered, a look that started
-- before this is over may show the pane as it was before them.
Keep.TIMEOUT_S = 10
Keep.FILE_BYTES = 1024 * 1024
-- A pane no window lists is closed, or on its way to another window.
Keep.GONE_S = 3600
-- After an unload, how long a new host has to take over before the pins go.
Keep.RELEASE_S = 60

-- `window`: the key `tern --window` takes. `at`: when `want` was sent, or when
-- its command answered, epoch s. `declined`: the user took the pin off while
-- the card needs them, so it stays off until the card leaves Needs you.
export type Pin = { window: string, want: "on" | "off", at: number, declined: boolean?, gone: number? }

-- This tenure's (Keep.claim): the pins, as the file holds them; those known
-- to be on; when the newest look that listed each pane started; and the token
-- in the owner file.
local pins: { [string]: Pin } = {}
local seen: { [string]: boolean } = {}
local placed: { [string]: number } = {}
local token: string? = nil
-- A batch of commands runs: two could reach Tern in the wrong order.
local busy = false

local function needs_key(name: string): string
	return "needs_panes_v1:" .. name
end

local function owner_file(api: any): string
	return api.plugin.data .. "/keep-awake-owner"
end

local function pins_file(api: any): string
	return api.plugin.data .. "/keep-awake.json"
end

local function save(api: any)
	Whole.write(api, pins_file(api), api.json.encode(pins), Keep.FILE_BYTES)
end

-- The host became the primary: takes the pins over, and tells a child that an
-- earlier host's unload left (Keep.unload) to leave them.
function Keep.claim(api: any)
	pins, seen, placed, token, busy = {}, {}, {}, nil, false
	-- A file that cannot be read raises: the next look claims again.
	local saved, broken = Whole.read(api, pins_file(api), Keep.FILE_BYTES)
	if saved ~= nil then pins = saved end
	if broken then
		api.log.warn("simul: cannot decode the list of panes kept awake; a copy is in keep-awake.json.broken. "
			.. "A pane Simul pinned stays awake until `tern keep-awake PANE off`.")
	end
	local mine = string.format("%x.%x", os.time(), math.random(0, 0x7fffffff))
	api.fs.write(owner_file(api), mine)
	token = mine
end

-- The panes of a list's cards in Needs you: each agent that needs you, and
-- the lead of a crew whose card is there for a member.
function Keep.panes(list: C.List): { [string]: boolean }
	local out: { [string]: boolean } = {}
	for _, agent in list.agents do
		if agent.lane == "needs" or agent.own_lane == "needs" then
			out[tostring(agent.pane)] = true
		end
	end
	return out
end

-- Window half: stores its panes when they changed; none while the setting is
-- off. A closed window's last panes stand, as its cards still need you.
local stored: { [string]: any } = {}
function Keep.publish(api: any, window: string, list: C.List, on: boolean)
	local name = C.window_name(window)
	local panes = if on then Keep.panes(list) else {}
	if stored[name] ~= nil and Kv.equal(stored[name], panes) then return end
	local value = if next(panes) ~= nil then panes else nil
	if not Kv.equal(api.kv.get(needs_key(name)), value) then
		Kv.set(api, needs_key(name), value)
	end
	stored[name] = panes
end

-- Arguments: the Tern CLI, the window key, then `on:PANE` or `off:PANE` each.
-- Prints each PANE that took.
Keep.SCRIPT = [==[
cli=$1 key=$2 failed=0; shift 2
for a in "$@"; do
  "$cli" keep-awake "${a#*:}" "${a%%:*}" --window "$key" >/dev/null && echo "${a#*:}" || failed=1
done
exit $failed
]==]

-- One window's part of a look. `rows`: its panes; `started`: when the look
-- started, epoch s. Raises when a read or the file's write does, before any
-- command runs.
function Keep.look(rt: any, api: any, cli: string?, window: string, rows: { any }, started: number, owns: () -> boolean, warn: (key: string, ...any) -> ())
	if cli == nil or busy or not owns() then return end
	if token == nil then Keep.claim(api) end
	local on = simul.settings(api.kv.get("settings")).keep_awake
	if not on and next(pins) == nil then return end
	local needs = if on then api.kv.get(needs_key(C.window_name(window))) else nil
	if type(needs) ~= "table" then needs = {} end

	local now = os.time()
	local changed = false
	local send: { string } = {}
	local function put(id: string, want: "on" | "off")
		pins[id] = { window = window, want = want, at = now }
		seen[id] = nil
		changed = true
		table.insert(send, want .. ":" .. id)
	end
	local listed: { [string]: boolean } = {}
	for _, row in rows do
		-- An older Tern has no pin.
		if type(row) ~= "table" or type(row.pane) ~= "number" or type(row.keep_awake) ~= "boolean" or row.exited ~= nil then continue end
		local id = string.format("%d", row.pane)
		-- A look of another window that started later has the pane already.
		if started < (placed[id] or 0) then continue end
		placed[id] = started
		listed[id] = true
		local pin = pins[id]
		local wanted = needs[id] == true
		if pin == nil then
			-- A pin that is on already is the user's. While Tern's hibernation
			-- is off, no pane can sleep, and none needs a pin.
			if wanted and row.can_sleep == true and not row.keep_awake then put(id, "on") end
			continue
		end
		if pin.gone ~= nil or pin.window ~= window then
			pin.gone, pin.window, changed = nil, window, true
		end
		local settled = started > pin.at + (if seen[id] then 0 else Keep.TIMEOUT_S)
		if pin.declined then
			if not wanted then
				pins[id], changed = nil, true
			end
		elseif wanted and pin.want == "off" then
			put(id, "on")
		elseif not wanted and pin.want == "on" then
			put(id, "off")
		elseif not settled then
			continue
		elseif wanted then
			if row.keep_awake then
				seen[id] = true
			elseif seen[id] then
				pin.declined, changed = true, true
			else
				put(id, "on")
			end
		elseif row.keep_awake then
			put(id, "off")
		else
			pins[id], changed = nil, true
		end
	end
	for id, pin in pins do
		if pin.window == window and not listed[id] then
			if pin.gone == nil then
				pin.gone, changed = now, true
			elseif now - pin.gone > Keep.GONE_S then
				pins[id], changed = nil, true
			end
		end
	end
	if changed then save(api) end
	if #send == 0 then return end
	local args = { "/bin/sh", "-c", Keep.SCRIPT, "sh", cli, window }
	table.move(send, 1, #send, #args + 1, args)
	local batch = pins
	busy = true
	-- `cwd`: the plugin's folder may be gone (an update, a removal).
	local started_ok, why = pcall(require("./deadline").run, rt, args, { timeout_ms = Keep.TIMEOUT_S * 1000, cwd = "/" }, function(result: any)
		-- A new tenure took over.
		if pins ~= batch then return end
		busy = false
		if result.status ~= 0 then
			-- A later look sends again what did not take.
			warn("keep-awake", "tern keep-awake failed", result.status, result.stderr)
		end
		if not owns() then return end
		-- Done: from here on a change of the pin is the user's.
		for id in string.gmatch(result.stdout, "%d+") do
			local pin = pins[id]
			if pin == nil then continue end
			pin.at = os.time()
			if pin.want == "on" then seen[id] = true else pins[id] = nil end
		end
		save(api)
	end)
	if not started_ok then
		busy = false
		error(why, 0)
	end
end

-- Arguments: the seconds to wait, the owner file, this run's token, the Tern
-- CLI, then `<window key>:PANE` for each pin. A host that took over (a reload)
-- wrote its own token.
Keep.RELEASE = [==[
wait=$1 file=$2 token=$3 cli=$4; shift 4
(
  sleep "$wait"
  for a in "$@"; do
    now=$(cat "$file" 2>/dev/null)
    [ -z "$now" ] || [ "$now" = "$token" ] || exit 0
    "$cli" keep-awake "${a##*:}" off --window "${a%:*}"
  done
) </dev/null >/dev/null 2>&1 &
]==]

-- The primary host unloads. A reload and turning Simul off look the same here,
-- so a child waits for the next host and takes the pins off when none comes.
-- The file stays: a host that comes later sends again or forgets each pin.
function Keep.unload(rt: any, api: any, cli: string?, owns: () -> boolean)
	if cli == nil or token == nil or not owns() then return end
	local args = { "/bin/sh", "-c", Keep.RELEASE, "sh", tostring(Keep.RELEASE_S), owner_file(api), token :: string, cli }
	local fixed = #args
	for id, pin in pins do
		if not pin.declined then table.insert(args, pin.window .. ":" .. id) end
	end
	if #args == fixed then return end
	rt.process.run(args, { timeout_ms = 5000, cwd = "/" }, function() end)
end

return Keep
