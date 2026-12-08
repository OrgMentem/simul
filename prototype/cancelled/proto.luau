--!strict
-- PROTOTYPE (cancelled ask, 2026-12-08; the user: "i'd like to improve the
-- experience of cancelling an ask tool in simul. currently the card
-- disappears and re-enters the queue, but with no context"). The fixture
-- scenario `cancelled` holds two cards whose question you cancelled: MAIL
-- (it said why it asks, then asked) and DEPS (all of it in its form, as the
-- ADMIN card of the report).
--   0 today     the cancelled bubble alone, nothing of what it asked
--   A kept      your prompt on top, what the agent said, the question in a
--               dashed box headed "Question cancelled · You · 10m"
--   B folded    today's bubble on top, what the agent said, the box folded
--               to its first question (a tap opens it)
-- lib/v_cancelled.luau draws them; this file only sets its design from the
-- bar. The card staying in Needs you (lib/simul.luau `finished`) is not
-- behind the bar. Delete this folder with the prototype.
local Bar = require("./protobar")
local VCancelled = require("../../lib/v_cancelled")

local P = {}

Bar.setup({
	name = "cancelled ask",
	kv = "proto_cancelled",
	default = "a",
	designs = {
		{ key = "today", letter = "0", label = "today" },
		{ key = "a", letter = "A", label = "question kept" },
		{ key = "b", letter = "B", label = "question folded" },
	},
})

local enabled = tern ~= nil and Bar.enabled() and tern.getenv("SIMUL_FIXTURE") == "1"

-- Before each render: the design the card draws.
function P.apply()
	if enabled then
		VCancelled.design = Bar.design()
	end
end

-- True when the event was the bar's.
function P.event(ev: any, rerender: () -> ()): boolean
	if not enabled or ev.ev ~= "action" or type(ev.act) ~= "string" or string.sub(ev.act, 1, 4) ~= "tpb-" then
		return false
	end
	local used = Bar.act(ev.act, ev.value, rerender)
	if used then
		rerender()
	end
	return used
end

function P.key(key: any, rerender: () -> ()): boolean
	if enabled and Bar.key(key, rerender) then
		rerender()
		return true
	end
	return false
end

-- The view's dock with the bar under it (Tern draws the dock below `main`).
function P.dock(dock: any?, rerender: () -> ()): any?
	if not enabled then
		return dock
	end
	return Bar.dock(dock, rerender)
end

function P.resized(rerender: () -> ())
	if enabled then
		Bar.resized(rerender)
	end
end

return P
