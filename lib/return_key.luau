--!strict
-- Pane size is a heuristic: a Mac pane narrower than 65 cells or shorter
-- than 25 rows counts as touch while a client that can be a phone is
-- attached. The Return key setting overrides that guess.
--
-- Tern gives the pane the size of the client that used it last, and it can
-- leave a phone's size there after the phone has gone: the iOS app's link
-- times out when iOS suspends it, and the pane kept the iPhone's 85 × 21
-- (landscape) with only the Mac attached (user, 2026-12-04: "enter on mac was
-- meant to send, but it now gives me new line instead"). So a phone's size
-- counts as touch only until a `tern inspect` that started after the pane
-- took that size lists no client that can be a phone (host.luau
-- `run_inspect`, every ten seconds, and at most once a second while keys or
-- taps come at a phone's size: ReturnKey.check).
local ReturnKey = {}

-- What the host's looks found. `phone`: whether the last look listed a client
-- that can be a phone (nil before the first answer); `at`: when that look
-- started (tern.now() ms); `look`: the host's way to look now (nil in a VM
-- without one); `asked`: when ReturnKey.check last asked.
local clients: { phone: boolean?, at: number, look: (() -> ())?, asked: number } = {
	phone = nil,
	at = -math.huge,
	look = nil,
	asked = -math.huge,
}
ReturnKey.clients = clients

-- ReturnKey.check asks for a look at most this often (ms).
local ASK_MS = 1000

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

-- Notes what a look that started at `at` found (ReturnKey.phone_attached).
function ReturnKey.note(attached: boolean?, at: number)
	if attached == nil or at < clients.at then
		return
	end
	clients.phone, clients.at = attached, at
end

-- Whether a phone's size, on the pane since `since` (tern.now() ms), was left
-- by a phone that has gone: a look that started later listed no phone.
function ReturnKey.stale(since: number?): boolean
	return since ~= nil and clients.phone == false and clients.at > since
end

-- A key or a tap while the pane has a phone's size: look again, at most once
-- a second, so a phone that came back with the same size (no resize) counts
-- as touch by the time it types, and a Mac left with a phone's size sends
-- from its next keys on.
function ReturnKey.check(now: number)
	if clients.look ~= nil and now - clients.asked >= ASK_MS then
		clients.asked = now
		clients.look()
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
