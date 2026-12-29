--!strict
-- Your leave or join choice (CONTEXT.md: leave crew, join crew), in the
-- agent's own kv key (one omp session each, so two windows never merge a
-- shared map): every window's next poll draws the crews again from it. A
-- leave cancels the lead's messages to the worker that are open now (their
-- keys, not a time: Luau has no sub-second clock), and a join keeps that
-- list. roster.luau's `crew-leave` and `crew-join`, and a reply you send a
-- released worker (roster.luau do_send).
local C = require("./contracts")
local Feed = require("./feed")
local Links = require("./links")
local require = require("./once")(function(path: string): any return (require(path)) end)

local CrewChoice = {}

-- The host adds panes from other windows. A listed pane can already have
-- exited or changed sessions since the host last published its facts.
local function find_lead(turns: any, list: C.List?, agent: C.Agent, parent: string): C.Agent?
	local agents: { [number]: any } = {}
	for key, facts in (if turns ~= nil then turns.panes else {}) do
		local pane = tonumber(key) :: number
		agents[pane] = { pane = pane, omp_session = facts.omp_session, remote = facts.remote,
			forked_from = C.read_forked_from(facts.forked_from) }
	end
	for _, a in (if list ~= nil then list.agents else {}) do agents[a.pane] = a end
	return Links.lead_of(agents, parent, agent.pane)
end

-- The parent's own requests and those from the sessions that continue it.
local function lead_sessions(api: any, list: C.List?, agent: C.Agent, parent: string): { [string]: boolean }
	local out = { [parent] = true }
	local lead = find_lead(require("./store").get(api, C.TURNS_KEY), list, agent, parent)
	if lead ~= nil and lead.omp_session ~= nil and lead.omp_session ~= parent then
		out[lead.omp_session :: string] = true
		for _, session in lead.forked_from or {} do
			if session == parent then break end
			out[session] = true
		end
	end
	return out
end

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
		if turns ~= nil and find_lead(turns, list, agent, session) == nil then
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
		local function cancel(k: string)
			if table.find(cancelled, k) == nil then table.insert(cancelled, k) end
		end
		local function add(e: { to: number, id: string?, at: number })
			if e.to == agent.pane then cancel(Links.edge_key(e)) end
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
		-- The sender publishes this mark before the inbox message. A receipt
		-- can still be pending after omp took the file. Only read the exact
		-- worker's inbox and only take requests from its lead.
		local session = agent.omp_session :: string
		if session ~= "." and session ~= ".." and string.match(session, "^[A-Za-z0-9._%-]+$") then
			local folder = Feed.dir(api) .. "/inbox/" .. session .. "/.requests"
			local present, exists = pcall(api.fs.exists, folder)
			local listed, names = true, {}
			if present and exists then listed, names = pcall(api.fs.list, folder) end
			if not present or not listed then
				notice("Could not read the open messages, try again")
				return false
			end
			local senders = if #names > 0 then lead_sessions(api, list, agent, agent.lineage.parent_session) else {}
			for _, name in names do
				local id, sender = string.match(name, "^([A-Za-z0-9_%-]+)%.(.+)$")
				if sender ~= nil and senders[sender] and Feed.message_id(id) then
					cancel("id:" .. id)
				end
			end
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
