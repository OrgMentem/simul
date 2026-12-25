-- The move row's agents (Move.offer), read in the host from the inventory that
-- the app's window writes: the two monotonic clocks start at different times.
local T = require("./helpers/check")
local check = T.check

for name, Move in { Simul = require("../lib/folder_move"), Spheres = require("../spheres/lib/folder_move") } do
	local function agents(app_now: number, host_now: number, ago: number): number
		local row = { at = app_now - ago * 1000, seen_s = os.time() - ago, shells = {},
			agents = { { pane = 7, cwd = "/w/proj", state = "waiting_input", title = "Asks" } } };
		(getfenv(Move.offer) :: any).tern = {
			now = function() return host_now end,
			fs = { exists = function() return false end },
			kv = { get = function(key: string) return if key == "folder_move_inventory_v1" then { [""] = row } else nil end },
		}
		return #Move.offer({ from = "/w/proj", to = "/s/proj" }).agents
	end
	check(name .. ": a fresh inventory counts when the host started long before the app", agents(5000, 3 * 86400000, 1) == 1)
	check(name .. ": an old one does not when the host started after the app", agents(3 * 86400000, 5000, 7200) == 0)
end
T.done()
