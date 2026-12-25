--!strict
-- Your leave or join choice (CONTEXT.md: leave crew, join crew), in the
-- agent's own kv key (one omp session each, so two windows never merge a
-- shared map): every window's next poll draws the crews again from it. A
-- leave cancels the lead's messages to the worker that are open now (their
-- keys, not a time: Luau has no sub-second clock), and a join keeps that
-- list. roster.luau's `crew-leave` and `crew-join`, and a reply you send a
-- released worker (roster.luau do_send).
local C = require("./contracts")
local Links = require("./links")
local require = require("./once")(function(path: string): any return (require(path)) end)

local CrewChoice = {}

-- Saves the choice for `agent`, a child with a lineage and an omp session.
-- `api` is `tern`; `notice` says why nothing was saved; `moved` runs once it
-- is saved (the crew card moves at the next poll: your act).
function CrewChoice.save(api: any, list: C.List?, agent: C.Agent, leaving: boolean, notice: (string) -> (), moved: () -> ()): boolean
	if agent.omp_session == nil or agent.lineage == nil then
		return false
	end
	if not leaving then
		-- With its parent closed there is no crew to join, and its omp would
		-- tell it to report to an agent that is gone.
		-- A parked parent runs on, and only the host's facts name one that
		-- another window shows; without facts the join goes on.
		local session = agent.lineage.parent_session
		local parent = Links.lead_of(if list ~= nil then list.agents else {}, session, agent.pane)
		local turns = if parent == nil then require("./store").get(api, C.TURNS_KEY) else nil
		if turns ~= nil and not Links.sessions(turns.panes)[session] then
			notice("Its parent is closed: there is no crew to join")
			return false
		end
	end
	local key = C.report_key(agent.omp_session :: string)
	local Kv = require("./kv")
	local ok, raw = Kv.fresh(api, key)
	if not ok then
		notice("Could not read the crew choice, try again")
		return false
	end
	-- With none of its own yet, the one it took from a session it continues.
	local old = C.read_report(raw) or C.choice(api.kv.get, agent.omp_session :: string, agent.forked_from)
	local cancelled: { string } = if old ~= nil and old.cancelled ~= nil then table.clone(old.cancelled) else {}
	if leaving then
		-- Every open message to the worker: the host's ledger (the parent
		-- may be in a window this list does not show) and this list's
		-- crew edges. Other senders' keys are harmless: L.cancelled
		-- drops only messages from the parent's session.
		local function add(e: { to: number, id: string?, at: number })
			local k = Links.edge_key(e)
			if e.to == agent.pane and table.find(cancelled, k) == nil then table.insert(cancelled, k) end
		end
		local ok_ledger, ledger = pcall(api.kv.get, C.LINKS_KEY)
		if not ok_ledger then
			notice("Could not read the open messages, try again")
			return false
		end
		for _, e in Links.read(ledger) do add(e) end
		for _, crew in (if list ~= nil then list.crews else nil) or {} do
			for _, e in crew.edges do add(e) end
		end
	end
	-- Rounded up: a choice must order after a lineage stamped in the same second.
	local row = { reports_to = if leaving then "user" else "parent", at = os.time() + 1,
		cancelled = if #cancelled > 0 then cancelled else nil }
	if not pcall(Kv.shared, api, key, row) then
		notice("Could not save the crew change")
		return false
	end
	moved()
	return true
end

return CrewChoice
