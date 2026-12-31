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
-- `kinds`: what the connections are, by the last look that listed any
-- (ReturnKey.kinds);
-- `seen`: runs after each look, with the connections it listed;
-- `small`: the rosters' `ui` tables whose pane has a phone's size
-- (Contracts.note_size); `changed`: runs when a look changes the Return key
-- of such a pane, so its roster draws the new hints before the next key.
local clients: {
	phone: boolean?,
	kinds: { [number]: string }?,
	at: number,
	look: (() -> boolean)?,
	asked: number,
	small: { [any]: boolean },
	changed: (() -> ())?,
	seen: ((conns: { number }) -> ())?,
} = {
	phone = nil,
	kinds = nil,
	at = -math.huge,
	look = nil,
	asked = -math.huge,
	small = setmetatable({}, { __mode = "k" }) :: any,
	changed = nil,
	seen = nil,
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

-- What each connection of a `tern inspect --json` answer is: "window" (one of
-- this machine) or "remote" (a phone, or a Tern elsewhere). Two windows of one
-- key are left out: one is a web client, and nothing says which. nil when the
-- answer has no client list.
function ReturnKey.kinds(info: any): { [number]: string }?
	if type(info) ~= "table" or type(info.clients) ~= "table" then
		return nil
	end
	local out: { [number]: string } = {}
	local of_key: { [string]: number } = {}
	for _, client in info.clients do
		if type(client) ~= "table" or type(client.conn) ~= "number" then
			continue
		end
		if client.kind == "remote" then
			out[client.conn] = "remote"
		elseif client.kind == "window" then
			local key = tostring(client.window)
			local other = of_key[key]
			if other == nil then
				of_key[key] = client.conn
				out[client.conn] = "window"
			else
				out[other] = nil
			end
		end
	end
	return out
end

-- The connections of a `tern inspect --json` answer that can show a block.
function ReturnKey.conns(info: any): { number }
	local out: { number } = {}
	for _, client in if type(info) == "table" and type(info.clients) == "table" then info.clients else {} do
		if type(client) == "table" and type(client.conn) == "number" and client.kind ~= "cli" then table.insert(out, client.conn) end
	end
	return out
end

-- Whether a tap or key came from a phone rather than a window of this machine.
-- `client`: the connection that sent it; nil (a key nobody can place) counts
-- as this machine's. The pane's size decides for a connection that no look has
-- told: a phone gets a new one each time it comes back.
function ReturnKey.away(client: number?, ui: any): boolean
	if client == nil then
		return false
	end
	local kind = if clients.kinds ~= nil then clients.kinds[client] else nil
	if kind == nil then
		return ui.return_touch == true
	end
	return kind == "remote"
end

-- Tern names the connection on a tap, never on a key. So a key is the last
-- tap's client's while the pane keeps the phone's size of that tap: another
-- client's key gives the pane its own size first.
-- `at`: when it tapped (tern.now() ms).
local taps: { [any]: { client: number, since: number?, at: number? } } = setmetatable({}, { __mode = "k" }) :: any

function ReturnKey.tapped(ui: any, client: any, now: number?)
	taps[ui] = if type(client) == "number" then { client = client, since = ui.touch_since, at = now } else nil
end

-- Whether the last tap came from a connection that is no known window of this
-- machine, and no look has started since: a phone that came back with the
-- size it left has a new connection. The next look tells.
local function unplaced(ui: any): boolean
	local tap = taps[ui]
	return tap ~= nil and tap.at ~= nil and tap.since == ui.touch_since and tap.at >= clients.at
		and (clients.kinds == nil or clients.kinds[tap.client] ~= "window")
end

function ReturnKey.typing(ui: any): number?
	local tap = taps[ui]
	return if tap ~= nil and ui.return_touch == true and tap.since == ui.touch_since then tap.client else nil
end

-- Notes what a look that started at `at` found (ReturnKey.phone_attached and
-- ReturnKey.kinds; nil when the look failed: the known kinds then stay), and
-- runs `changed` when it changes the Return key of a pane with a phone's size.
function ReturnKey.note(attached: boolean?, at: number, kinds: { [number]: string }?)
	if at < clients.at then
		return
	end
	clients.kinds = kinds or clients.kinds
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
-- has a phone's size, and that size was not left by a phone that has gone, or
-- a client that can be that phone tapped since. So a reply you started on the
-- phone just after it came back does not go at ⏎.
function ReturnKey.key_touch(ui: any): boolean
	return ui.return_touch == true and (not ReturnKey.stale(ui.touch_since) or unplaced(ui))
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
