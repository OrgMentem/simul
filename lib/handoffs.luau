--!strict
-- The agents whose /handoff, sent from a roster, omp still works on (window
-- half). omp's handoff runs for minutes with no turn, so Tern lists the agent
-- idle; the window counts it as working until the handoff's outcome, so its
-- card leaves the needs-you lane at the send, as a reply's card does.
-- Kept here, not in window.luau, whose top-level locals are at Luau's limit.

local C = require("./contracts")

local Handoffs = {}

-- By ack key: the agent panes whose handoff dispatch is still confirming.
local by_key: { [string]: { [number]: boolean } } = {}

-- Takes roster `key`'s acks as they are now (nil: none).
function Handoffs.note(key: string, acks: C.Acks?)
	local panes: { [number]: boolean }? = nil
	for _, ack in if acks ~= nil then acks.acks else {} do
		local d = ack.dispatch
		local command = if d ~= nil then d.command else nil
		if d ~= nil and d.state == "confirming" and command ~= nil and command.name == "handoff" then
			local found = panes or {}
			found[d.pane] = true
			panes = found
		end
	end
	by_key[key] = panes
end

-- Whether omp works on a handoff of agent `pane` that a roster sent.
function Handoffs.running(pane: number): boolean
	for _, panes in by_key do
		if panes[pane] then
			return true
		end
	end
	return false
end

return Handoffs
