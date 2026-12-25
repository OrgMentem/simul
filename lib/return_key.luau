--!strict
-- Pane size is a heuristic: a Mac pane narrower than 65 cells or shorter
-- than 25 rows counts as touch (`ui.return_touch`, which the phone layouts
-- read too). The Return key setting overrides that guess.
--
-- Tern gives the pane the size of the client that used it last, and it can
-- leave a phone's size there after the phone has gone: the iOS app's link
-- times out when iOS suspends it, and the pane kept the iPhone's 85 × 21
-- (landscape) with only the Mac attached (user, 2026-12-04: "enter on mac was
-- meant to send, but it now gives me new line instead"). So for the Return
-- key (ReturnKey.key_touch) a phone's size counts as touch only until a
-- `tern inspect` that started after the pane took that size lists no client
-- that can be a phone. The host looks every ten seconds (host.luau
-- `run_inspect`), every 1.5 seconds while a pane has a phone's size and no
-- phone was found (ReturnKey.watch: a phone that comes back with the same
-- size sends no resize), and at most once a second while keys or taps come
-- at a phone's size (ReturnKey.check).
local ReturnKey = {}

-- What the host's looks found. `phone`: whether the last look listed a client
-- that can be a phone (nil before the first answer and after a look that
-- failed: the size guess stands then); `at`: when that look started
-- (tern.now() ms); `look`: the host's way to look now, false when a look is
-- under way (nil in a VM without one); `asked`: when ReturnKey.check or
-- ReturnKey.watch last started a look;
-- `macs`: the connections that are windows of this machine, by the last look
-- that listed any (ReturnKey.away);
-- `small`: the rosters' `ui` tables whose pane has a phone's size
-- (Contracts.note_size); `changed`: runs when a look changes the Return key
-- of such a pane, so its roster draws the new hints before the next key.
local clients: {
	phone: boolean?,
	macs: { [number]: boolean }?,
	at: number,
	look: (() -> boolean)?,
	asked: number,
	small: { [any]: boolean },
	changed: (() -> ())?,
} = {
	phone = nil,
	macs = nil,
	at = -math.huge,
	look = nil,
	asked = -math.huge,
	small = setmetatable({}, { __mode = "k" }) :: any,
	changed = nil,
}
ReturnKey.clients = clients

-- ReturnKey.check asks for a look at most this often (ms).
local ASK_MS = 1000
-- ReturnKey.watch asks for a look at most this often (ms).
local WATCH_MS = 1500

function ReturnKey.touch(cols: number, rows: number): boolean
	return cols < 65 or rows < 25
end

-- Whether a `tern inspect --json` answer lists a client that can be a phone:
-- one that is neither a window nor the CLI (the iOS app comes through
-- `tern remote`), or a second client of one window (a web client shares its
-- window's key). nil when the answer has no client list.
function ReturnKey.phone_attached(info: any): boolean?
	if type(info) ~= "table" or type(info.clients) ~= "table" then
		return nil
	end
	local windows: { [string]: boolean } = {}
	for _, client in info.clients do
		if type(client) == "table" then
			if client.kind == "window" then
				local key = tostring(client.window)
				if windows[key] then
					return true
				end
				windows[key] = true
			elseif client.kind ~= "cli" then
				return true
			end
		end
	end
	return false
end

-- The connections a `tern inspect --json` answer lists that are windows of
-- this machine. Two windows of one key: one is a web client and nothing says
-- which, so neither counts. nil when the answer has no client list.
function ReturnKey.mac_windows(info: any): { [number]: boolean }?
	if type(info) ~= "table" or type(info.clients) ~= "table" then
		return nil
	end
	local by_key: { [string]: { number } } = {}
	for _, client in info.clients do
		if type(client) == "table" and client.kind == "window" and type(client.conn) == "number" then
			local key = tostring(client.window)
			by_key[key] = by_key[key] or {}
			table.insert(by_key[key], client.conn)
		end
	end
	local out: { [number]: boolean } = {}
	for _, conns in by_key do
		if #conns == 1 then
			out[conns[1]] = true
		end
	end
	return out
end

-- Whether a tap or key came from a phone (or a web client) rather than a
-- window of this machine. `client`: the connection Tern names on the event. A
-- connection no look has listed yet counts as away: a phone gets a new one
-- each time it comes back. Before the first look, and without a name, the
-- pane's size and an attached phone say it.
function ReturnKey.away(client: any, ui: any): boolean
	if type(client) == "number" and clients.macs ~= nil then
		return clients.macs[client] ~= true
	end
	return clients.phone == true and ui.return_touch == true
end

-- Notes what a look that started at `at` found (ReturnKey.phone_attached and
-- ReturnKey.mac_windows; nil when the look failed: known windows then stay),
-- and runs `changed` when it changes the Return key of a pane with a phone's
-- size.
function ReturnKey.note(attached: boolean?, at: number, macs: { [number]: boolean }?)
	if at < clients.at then
		return
	end
	clients.macs = macs or clients.macs
	local before: { [any]: boolean } = {}
	for ui in clients.small do
		before[ui] = ReturnKey.key_touch(ui)
	end
	clients.phone, clients.at = attached, at
	if clients.changed == nil then
		return
	end
	for ui, was in before do
		if ReturnKey.key_touch(ui) ~= was then
			pcall(clients.changed)
			return
		end
	end
end

-- Whether a phone's size, on the pane since `since` (tern.now() ms), was left
-- by a phone that has gone: a look that started later listed no phone.
function ReturnKey.stale(since: number?): boolean
	return since ~= nil and clients.phone == false and clients.at > since
end

-- The Return key's touch guess for a roster's `ui` (Contracts.Ui): its pane
-- has a phone's size, and that size was not left by a phone that has gone.
function ReturnKey.key_touch(ui: any): boolean
	return ui.return_touch == true and not ReturnKey.stale(ui.touch_since)
end

-- A key or a tap while the pane has a phone's size: look again, at most once
-- a second, so a Mac left with a phone's size sends from its next keys on,
-- and a phone that came back counts as touch by the time it types.
function ReturnKey.check(now: number)
	if clients.look ~= nil and now - clients.asked >= ASK_MS and clients.look() then
		clients.asked = now
	end
end

-- The host's timer (every half second): while a pane has a phone's size and
-- no look has found a phone, look every 1.5 seconds, so a phone that comes
-- back with the size it left (no resize, no key yet) counts as touch within
-- about two seconds, whatever look a key started in between. A
-- look under way holds the next one back; `asked` stays, so the next tick
-- tries again.
function ReturnKey.watch(now: number)
	if clients.phone ~= true and next(clients.small) ~= nil and clients.look ~= nil
		and now - clients.asked >= WATCH_MS and clients.look() then
		clients.asked = now
	end
end

function ReturnKey.read(value: any): string
	return if value == "send" or value == "newline" then value else "auto"
end

function ReturnKey.sends(mode: string?, touch: boolean?): boolean
	return mode == "send" or (ReturnKey.read(mode) == "auto" and touch ~= true)
end

function ReturnKey.submit(key: any, sends: boolean): boolean
	return key.name == "enter" and not key.ctrl and not key.alt
		and (key.meta == true or (not key.shift and sends))
end

return ReturnKey
