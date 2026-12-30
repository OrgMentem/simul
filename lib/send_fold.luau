--!strict
-- A send can run a step before its message (lib/v_cold.luau: a compaction or
-- a restore, which can take minutes). The step's command folds the needs-you
-- card (roster.luau `fold_sent`), and the fold lasts until the message goes:
-- the record of the next command, then the message's, takes it over (`take`).
-- lib/fold.luau has the fold itself.

local C = require("./contracts")
local Model = require("./model")
local Search = require("./search")
local require = require("./once")(function(path: string): any return (require(path)) end)

local SendFold = {}

-- A card stays folded this long (s) without an answer to its send.
SendFold.MAX_S = 30

-- roster.luau's `select_pane` (roster.luau wires it).
SendFold.select = nil :: any

-- Before each draw (`now`: tern.now() ms): the folded cards stay folded. A
-- step's card shows once you open it, or once its agent asks something.
function SendFold.keep(roster: any, now: number)
	local ui, list: C.List?, at = roster.ui, roster.list, os.time()
	for id, out in roster.sent_out do
		local pane = out.pane
		if roster.folds[pane] ~= out then
			roster.sent_out[id] = nil
			continue
		end
		if out.step then
			local agent = Model.by_pane(if list ~= nil then list.agents else nil, pane)
			if (ui.view == "agents" and ui.open == pane and ui.open_in_projects ~= true) or (agent ~= nil and agent.state == "waiting_input") then
				roster.sent_out[id] = nil
				require("./fold").clear(roster, pane)
				continue
			end
			if require("./v_cold").held(ui, pane) then out.at = at end
		end
		if at - out.at > SendFold.MAX_S then
			roster.sent_out[id] = nil
		elseif roster.leaving_at[pane] ~= nil then
			roster.leaving_at[pane] = now
		end
	end
end

-- Record `id`, the next step or the held message, goes to `pane`: the fold of
-- the step before it is its fold now. `step`: the record is a step too. A
-- card that shows again folds as any card does (`fold_sent`).
function SendFold.take(roster: any, pane: number, id: string, step: boolean)
	for was, out in roster.sent_out do
		if out.step and out.pane == pane then
			roster.sent_out[was] = nil
			if roster.folds[pane] == out and roster.leaving_at[pane] ~= nil then
				out.at, out.step = os.time(), step
				roster.sent_out[id] = out
			end
			return
		end
	end
end

-- Whether a step's fold hides the card of `pane`.
function SendFold.stepping(roster: any, pane: number): boolean
	local out = roster.folds[pane]
	return out ~= nil and out.step == true
end

-- The held send of `pane` ended with no message (lib/v_cold.luau): the card
-- its step folded shows again, and opens with `reopen` (Fold.restore). True
-- when that card is not on the screen: its reason needs another place.
function SendFold.release(roster: any, pane: number, reopen: boolean): boolean
	for id, out in roster.sent_out do
		if out.step and out.pane == pane then
			roster.sent_out[id] = nil
			if roster.folds[pane] ~= out then return false end
			require("./fold").restore(roster, out, reopen, SendFold.select)
			return not Search.Focus.on_screen(roster, pane)
		end
	end
	return false
end

-- The reason of `pane`'s send, in the dock with its agent's name. It does not
-- replace a notice that still shows.
function SendFold.tell(roster: any, pane: number)
	local ui, list: C.List? = roster.ui, roster.list
	local agent = Model.by_pane(if list ~= nil then list.agents else nil, pane)
	if agent == nil or (ui.notice ~= nil and ui.notice.expires > os.time()) then return end
	local draft = ui.drafts[tostring(pane)]
	local why = if draft ~= nil and (draft.state == "failed" or draft.state == "unconfirmed") then draft.detail else nil
	ui.notice = { text = (why or "Not sent") .. " (" .. agent.title .. ")", expires = os.time() + 4 }
end

return SendFold
