--!strict
-- Window-only recommender bridge. Each roster writes one request; only the
-- window that owns the named agent runs it. Late/cancelled answers do nothing.
local Cold = require("./cold")
local Feed = require("./feed")
local Kv = require("./kv")
local Window = {}
local seen: { [number]: string } = {}

function Window.request_key(pane: number): string return "cold_request_v1:" .. tostring(pane) end
function Window.result_key(pane: number): string return "cold_result_v1:" .. tostring(pane) end

function Window.poll(api: any, roster: number, window: string, agents: { any }, turns: any, fixture: any)
	local ok, request = pcall(api.kv.get, Window.request_key(roster))
	if not ok or type(request) ~= "table" or type(request.id) ~= "string" or seen[roster] == request.id
		or request.window ~= window or type(request.at) ~= "number" or os.time() - request.at > 12
		or type(request.message) ~= "string" or #request.message > 1048576 then return end
	local agent = nil
	for _, row in agents do if row.pane == request.pane then agent = row; break end end
	if agent == nil then return end
	seen[roster] = request.id
	local facts = if type(turns) == "table" and type(turns.panes) == "table" then turns.panes[tostring(request.pane)] else nil
	local feed = if type(facts) == "table" then facts.feed else nil
	local compaction = if Feed.fresh(feed, os.time()) then Cold.summary(feed.compaction) else nil
	local done = false
	local function current(): boolean
		local read, value = pcall(api.kv.get, Window.request_key(roster))
		return read and type(value) == "table" and value.id == request.id
	end
	local function finish(jev: any)
		if done or not current() then return end
		done = true
		-- The block rechecks its current session, compaction and draft too.
		Kv.shared(api, Window.result_key(roster), { id = request.id,
			decision = Cold.decide(compaction or request.compaction, request.message, jev) })
	end
	if compaction == nil or feed.session_id ~= request.session_id or compaction.id ~= request.compaction_id
		or feed.session_file ~= request.session_file then
		-- A stale request cannot send: return a cancellation, not a keep verdict.
		Kv.shared(api, Window.result_key(roster), { id = request.id, cancelled = true })
		return
	end
	if fixture.enabled then
		api.timer(250, function() finish(fixture.cold_recommend(request.message)) end)
		return
	end
	api.timer(8000, function() finish(nil) end)
	-- The decisions model is omp's `judge` role, as the user set it (kv
	-- `model_roles`, from the feed); tools/cold_recommend.py checks it.
	local read, roles = pcall(api.kv.get, "model_roles")
	local judge = if read and type(roles) == "table" and type(roles.judge) == "string" then roles.judge else nil
	local started = pcall(api.process.run, { "/bin/bash", api.plugin.dir .. "/tools/cold-recommend" }, {
		stdin = api.json.encode({ session_file = feed.session_file, compaction_id = compaction.id, message = request.message, judge = judge }),
		timeout_ms = 20000,
	}, function(result: any)
		if done or not current() then return end
		local decoded, jev = pcall(api.json.decode, result.stdout or "")
		finish(if result.status == 0 and decoded then jev else nil)
	end)
	if not started then finish(nil) end
end

return Window
