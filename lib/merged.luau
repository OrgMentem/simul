--!strict
-- The export holder computes the shared roster views. Agent polling and verbs
-- remain window-local: Tern's agent API cannot see another window's agents.
local C = require("./contracts")
local WModel = require("./wmodel")
local Model = require("./model")
local Links = require("./links")
local simul = require("./simul")
local Kv = require("./kv")

local M = {}

export type View = { key: string, list: C.List }
-- `times`: when each message of the inputs was sent; a merge depends on its age.
export type Snapshot = { owner: string, rev: number, at: number, windows: { [string]: View }, ledger: any?, times: { number } }

-- Only actual queue entries can change rank. A snapshot keeps the tone
-- the merge used, so the same test works after a clock rollback.
local function queue_changed(list: C.List, now: number): boolean
	for _, agent in list.agents do
		local cache = agent.cache
		if agent.queue ~= nil and cache ~= nil and cache.deadline ~= nil then
			local _, tone = Model.clock(cache, now)
			if tone ~= cache.tone then return true end
		end
	end
	return false
end

-- A reader can cross a message boundary before the holder's next poll.
local function messages_changed(times: { number }, built: number, now: number): boolean
	if now == built then return false end
	for _, at in times do
		if type(at) ~= "number" or Links.fresh(at, now) ~= Links.fresh(at, built) or Links.expired(at, now) ~= Links.expired(at, built) then
			return true
		end
	end
	return false
end

-- Every target gets its own merge: places, background sessions, duplicate-pane
-- precedence and remote action routes must stay relative to that target.
-- Unchanged inputs reuse the previous result, including its revision, until a
-- message changes state or a queue crosses a cache boundary.
function M.build(previous: Snapshot?, owner: string, lists: { C.List }, now: number, ledger: any?): (Snapshot, boolean)
	local keys: { [string]: string } = {}
	local changed = previous == nil or previous.owner ~= owner or not Kv.equal(previous.ledger, ledger)
	for _, list in lists do
		local key = WModel.key(list)
		keys[list.window] = key
		local before = if previous ~= nil then previous.windows[list.window] else nil
		if before == nil or before.key ~= key then
			changed = true
		end
	end
	if previous ~= nil then
		for window in previous.windows do
			if keys[window] == nil then
				changed = true
			end
		end
	end
	if not changed then
		local held = previous :: Snapshot
		changed = messages_changed(held.times, held.at, now)
		if not changed and #lists > 1 and now ~= held.at then
			for _, view in held.windows do
				if queue_changed(view.list, now) then
					changed = true
					break
				end
			end
		end
		if not changed then return held, false end
	end
	local times: { number } = {}
	for _, edge in Links.read(ledger) do
		table.insert(times, edge.at)
	end
	for _, list in lists do
		for _, agent in list.agents do
			for _, hand in agent.hands or {} do
				table.insert(times, hand.at)
			end
		end
	end
	local windows: { [string]: View } = {}
	for _, own in lists do
		local remotes: { C.List } = {}
		for _, other in lists do
			if other.window ~= own.window then
				table.insert(remotes, other)
			end
		end
		windows[own.window] = { key = keys[own.window], list = WModel.merge(own, remotes, now, ledger) }
	end
	return { owner = owner, rev = if previous ~= nil and previous.owner == owner then previous.rev + 1 else 1, at = now, windows = windows, ledger = ledger, times = times }, true
end

-- A fresh lease is not enough: the file must belong to that holder/revision,
-- and must include this window's exact input. A new local agent/state/place
-- therefore falls back immediately instead of disappearing until publication.
function M.select(raw: any, lease: simul.Lease?, own: C.List, now: number, ledger: any?): C.List?
	if not simul.lease_merged_fresh(lease, now) or type(raw) ~= "table" then
		return nil
	end
	local held = lease :: simul.Lease
	if raw.owner ~= held.owner or raw.rev ~= held.rev or type(raw.windows) ~= "table" or not Kv.equal(raw.ledger, ledger)
		or type(raw.at) ~= "number" or type(raw.times) ~= "table" or messages_changed(raw.times, raw.at, now) then
		return nil
	end
	local view = raw.windows[own.window]
	if type(view) ~= "table" or view.key ~= WModel.key(own) then
		return nil
	end
	local list = Model.read(view.list)
	if list == nil or list.window ~= own.window or list.gen ~= own.gen or queue_changed(list, now) then
		return nil
	end
	-- Lists stored for a roster use that window's current beat and own revision.
	list.at, list.rev = own.at, own.rev
	return list
end

return M
