--!strict
-- Focus data decision (brief 2b1a, contract 2b9e8c9).
-- 1. Each window poll reads immediately before committing `agents = list`,
--    without a safe point between the snapshot and that assignment. Real
--    and fixture polls call the same step. Other publishes and exports reuse
--    this matching pair, even during a yielded poll. WModel.build carries
--    list.focus and each agent's cached domains; renders never read a file.
--    No new poll starts across a safe point. The existing switch-off call
--    order stays unchanged. No filter or visual change here.
--    An off poll clears the snapshot before committing its agents. The keys
--    appear with the first poll after the switch goes on, within one poll.
-- 2. Each window reads independently. Normally their focus differs by at most
--    one 3 s poll; registry changes can add Store.CACHE_MS (1.5 s). A paused
--    or sleeping window has no finite bound. The lease holder's snapshot is
--    the export's; merged rows keep their originating window's domains.
-- 3. The host needs no focus. Its stale export has no focus key. Its repos
--    roots respect base:false regardless of the switch.
-- 4. Only an enabled poll calls D.which, cached by cwd + the main-checkout
--    anchor from project_of/radar.repo. Registry content changes clear the
--    cache. A quiet poll and a render make zero calls. Remote agents have
--    no domains: registry paths describe this Mac, not another host's disk.
-- 5. Live schema 2 adds focus:{mode:string|null,view:[names]|null}; nil view
--    means everything. Every queue row adds domains:[names], deepest first,
--    including [] for no match. Off or live:false adds no keys. Semantic
--    keys include focus/domains only when enabled; there is no timer write
--    beyond the existing heartbeat. The readers remain unchanged.
-- On-route: radar.settings({domain_focus=true}); no Sheets.SETTINGS row.
-- Tests inject file IO into the poll boundary. The fixture-only sandbox
-- route uses AGENT_RADAR_DOMAIN_FOCUS=1 and AGENT_RADAR_FIXTURE_EXPORT=1,
-- temp XDG_CONFIG_HOME/XDG_STATE_HOME, and a sketchybar stub first on PATH.
-- Radar never writes focus.json. prototype/focus/run owns manual fixture
-- writes. The default path performs no focus IO or domain computation.

local D = require("./domains")
local J = require("./ojson")
local Store = require("./domains_file")
local F = {}

F.current = nil :: any
local registry_key: string? = nil
local which_cache: { [string]: { string } } = {}
local runtime_io: any = nil
local focus_text: string? = nil
local focus_value: any = nil

-- Contract §1. Fixtures fail closed unless their state directory is temporary.
function F.path(getenv: (string) -> string?): string?
	local state = getenv("XDG_STATE_HOME")
	if getenv("AGENT_RADAR_FIXTURE") ~= nil then
		if state == nil or not (string.match(state, "^/tmp/.") or string.match(state, "^/private/tmp/.")
			or string.match(state, "^/var/folders/.") or string.match(state, "^/private/var/folders/.")) then return nil end
	end
	if state == nil or state == "" then
		local home = getenv("HOME") or ""
		if home == "" then return nil end
		state = home .. "/.local/state"
	end
	return state .. "/agent-domains/focus.json"
end

-- The only production entry point that computes domains. Tests inject IO;
-- the runtime creates it only on the first enabled poll, never on a render.
function F.poll(on: boolean, agents: { any }, io: any?, locals: { [number]: boolean }?)
	if not on then
		F.current = nil
		return
	end
	if io == nil then
		if runtime_io == nil then runtime_io = Store.io() end
		io = runtime_io
	end
	local home = io.getenv("HOME") or ""
	local reg = Store.view(io, {}, home).reg
	local key = if reg.tree ~= nil then J.encode(reg.tree) else ""
	local registry_changed = key ~= registry_key
	if key ~= registry_key then
		registry_key = key
		which_cache = {}
	end
	local domains: { [number]: { string } } = {}
	local used: { [string]: { string } } = {}
	for _, agent in agents do
		if locals ~= nil and locals[agent.pane] ~= true then
			domains[agent.pane] = {}
		else
			local anchor = (agent.cwd or "") .. "\0" .. (agent.home or "")
			local hit = which_cache[anchor]
			if hit == nil then
				local anchors = { agent.cwd or "" }
				if agent.home ~= nil then table.insert(anchors, agent.home) end
				hit = D.which(anchors, reg, home).domains
			end
			domains[agent.pane] = hit
			used[anchor] = hit
		end
	end
	which_cache = used
	local path = F.path(io.getenv)
	local ok, text = false, nil
	if path ~= nil then ok, text = pcall(io.fs.read, path, 64 * 1024) end
	text = if ok and type(text) == "string" then text else nil
	if focus_value == nil or registry_changed or text ~= focus_text then
		focus_text = text
		local focus = D.focus(text, reg)
		local raw = if text ~= nil then J.decode(text) else nil
		if not J.is_obj(raw) or J.number(J.get(raw, "version")) ~= 1 then raw = nil end
		local by, at = J.get(raw, "by"), J.number(J.get(raw, "at"))
		focus_value = {
			mode = focus.mode, view = focus.view, how = focus.how,
			known = D.known(text), looks = D.looks(text),
			by = if type(by) == "string" then by else nil, at = at,
		}
	end
	F.current = { domains = domains, focus = focus_value }
end

return F
