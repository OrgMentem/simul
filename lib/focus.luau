--!strict
-- Focus data decision (brief 2b1a, contract 2b9e8c9).
-- 1. Each window poll reads immediately before committing `agents = list`,
--    without a safe point between the snapshot and that assignment. Real
--    and fixture polls call the same step. Other publishes and exports reuse
--    this matching pair, even during a yielded poll. WModel.build carries
--    list.focus and each agent's cached spheres; renders never read a file.
--    No new poll starts across a safe point. The keys appear with the
--    window's first poll (Simul 0.229.0: spheres and Focus are no longer behind
--    a setting).
-- 2. Each window reads independently. Normally their focus differs by at most
--    one 3 s poll; spheres file changes can add Store.CACHE_MS (1.5 s). A paused
--    or sleeping window has no finite bound. The lease holder's snapshot is
--    the export's; merged rows keep their originating window's spheres.
-- 3. A stale export has no focus key. Repository discovery uses spheres
--    with a projects folder.
-- 4. Only a poll calls Spheres.which, cached by cwd + the main-checkout
--    anchor from project_of/simul.repo. Spheres file content or resolved policy
--    changes clear the cache. A quiet poll and a render make zero calls. Remote agents have
--    no spheres: spheres file paths describe this Mac, not another host's disk.
-- 5. Schema 3 live exports include the Focus mode and view when known.
--    Every queue item names its display sphere or has an empty list for Other.
--    Export keys distinguish changes to the Focus and the display sphere.
-- Tests inject file IO into the poll boundary. The fixture sandbox route
-- uses SIMUL_FIXTURE_EXPORT=1, temp XDG_CONFIG_HOME/XDG_STATE_HOME, and a
-- sketchybar stub first on PATH. Simul never writes focus.json (in Simul's
-- own state folder): any script may (docs/guide/spheres-and-focus.md). With
-- no focus file, Simul reads the Mac's own Focus (lib/mac_focus.luau): a
-- written file wins, so a person's own writer overrides the Mac. `source`
-- says which ("file" or "mac"); `blocked` says why neither was read
-- ("denied": Tern has no Full Disk Access), so Settings › Projects and the
-- Spheres menu can say what to do. prototype/focus/run owns manual fixture writes.

-- Focus reach decision (brief 2b1b). References below name the 66887ce tree;
-- function names remain the anchors when implementation moves the lines.
-- Q1. Consumer inventory (80 rows). "View" means focus first, search second
-- where search already applies. "Raw" means no focus filtering of the work.
-- | # | Consumer (file:line) | Input | Reason |
-- | 1 | Search.derive, lib/search.luau:61 | view | Search cannot find hidden items. |
-- | 2 | lane_orders/idle tier navigation, roster.luau:293,957,4752 | view | Keys follow drawn cards. |
-- | 3 | Model.lane/Lanes.render, lib/model.luau:752; lib/v_lanes.luau:281,346 | view | All four lanes hide excluded agents. |
-- | 4 | Top.counts/lane headers, lib/v_top.luau:19; lib/v_lanes.luau:287 | view | Counts describe drawn agents. |
-- | 5 | Row.lane_rows/lane_toggle, lib/v_row.luau:166,203 | view | Toggle and hold counts agree. |
-- | 6 | Projects.layout/summary/order, lib/v_projects.luau:220,345,697 | view | Project cards, folded counts and navigation agree. |
-- | 7 | Projects.repos_of, lib/v_projects.luau:289 | view | Repos without agents also have spheres. |
-- | 8 | NewAgent.projects/rows, lib/new_agent.luau:29,79 | view | New-agent choices hide excluded projects. |
-- | 9 | Page.project/folders/primary, lib/v_page.luau:102,114,125,137 | view | A project page cannot expose hidden folders. |
-- | 10 | Sessions.list/selected, lib/v_sessions.luau:40,69 | view | Past sessions inherit their folder's spheres. |
-- | 11 | Arrival.lane_node, lib/arrival.luau:186 | view | Recent arrival cards cannot leak hidden agents. |
-- | 12 | Row.recent rows, lib/v_row.luau:147 | view | Recent-agent hold lists only visible agents. |
-- | 13 | Crew.card/rows, lib/v_crew.luau | view | Hidden crew members cannot leak through roots or tabs. |
-- | 14 | background lane rows, lib/v_lanes.luau:281 | view | Closed-window agents obey the same match. |
-- | 15 | roster title, roster.luau:5385 | view | The title counts needs in view. |
-- | 16 | all-clear/empty/care/lane facts, lib/v_lanes.luau:280,344; lib/model.luau:964 | view | No hidden counts or care messages. |
-- | 17 | Top.note/Row.other rows, lib/v_top.luau:83; lib/v_row.luau:260 | view | Other-window counts use this refresh's view. |
-- | 18 | Rail/Snooze/Carousel drawing, lib/v_lanes.luau:309; lib/carousel.luau:84 | view | No hidden pip or adjacent card. |
-- | 19 | sender link, lib/v_card.luau:327 | view | Hidden senders have no clickable name. |
-- | 20 | Route.selected/project_cwd/context, lib/route.luau:198,217,319 | view | Keys and dock actions cannot target a hidden selection. |
-- | 21 | confirmation sheets and ask popover, lib/v_sheets.luau:403,496; roster.luau:5473 | view + engaged pin | Keep an engaged agent sheet drawn until the user leaves. |
-- | 22 | project-wide dismiss/restart choices, roster.luau:2727,4696; window.luau:3037 | view | A bulk action only offers the visible scope. |
-- | 23 | SpheresEditor.held/projects, lib/spheres_editor.luau:198,220 | raw | Spheres file editor labels retain all known projects. |
-- | 24 | new-project default, lib/spheres_editor.luau:405 | view | One sphere with a projects folder overrides last-used only on entry. |
-- | 25 | widget queue, window.luau:778,801 | view | Its head must equal the export head. |
-- | 26 | chrome lane counts, window.luau:798 | view | Chrome counts the file's view, never a roster search. |
-- | 27 | WModel.summary/read_others, lib/wmodel.luau:840; window.luau:1561 | view | Summary needs count matches the file's view. |
-- | 28 | announce, window.luau:999,2155,3319 | view | Only visible transitions are announced (Simul shows no wait or finish toast since 0.124.0). |
-- | 29 | announce sound, window.luau:986 | view | No sound for a hidden transition. |
-- | 30 | state jump, window.luau:2583 | view | Waiting and idle jumps stay inside the view. |
-- | 31 | next attention jump, window.luau:2597 | view | Queue cycling matches the bar. |
-- | 32 | head chord, window.luau:2618 | view | Hammerspoon lands on the visible head. |
-- | 33 | previous attention jump, window.luau:2635 | view | Reverse cycling matches the bar. |
-- | 34 | marker jump, window.luau:2651 | view | Marker positions refer to the visible queue. |
-- | 35 | recent/back jumps, window.luau:2668; history commands | view | History stays raw; target selection respects focus. |
-- | 36 | jump after dismiss, window.luau:2737 | view | Dismiss never jumps to a hidden successor. |
-- | 37 | export queue/active, lib/simul.luau:1697,1789; window.luau:1785 | view | The bar lists the lease holder's visible queue only. |
-- | 38 | lease n, window.luau:1786,1793; lib/simul.luau:1891 | view | Hidden queues cannot win over visible work. |
-- | 39 | export elsewhere, window.luau:1785; simul.queue_key | raw | Count own hidden needs once by subtracting visible needs. |
-- | 40 | list/queue transport and keys, lib/wmodel.luau:364,556; lib/model.luau:554 | raw | Rosters must retain hidden agents and their metadata. |
-- | 41 | merged lists/owner routes, window.luau:640,683; lib/wmodel.luau:708 | raw | A later roster view can reveal every original agent. |
-- | 42 | snooze wake timer, roster.luau:5429; lib/snooze.luau:362 | raw | Hidden snoozes still expire. |
-- | 43 | held close timer, lib/close_undo.luau:71 | raw | Deliver a confirmed close even while its card hides. |
-- | 44 | claims, window.luau:953,976 | raw | Claim hidden transitions so they never sound on return. |
-- | 45 | since/finish/dismiss/placement, window.luau:1977,2059,2686,3233 | raw | Preserve lifecycle and action correctness. |
-- | 46 | prev/newly_waiting, window.luau:2105,2125 | raw | View changes are not agent transitions. |
-- | 47 | recent/back history storage, window.luau:2113,2447 | raw | A view change never destroys navigation history. |
-- | 48 | lease listed/heartbeat/watchdog, window.luau:1850,1818; host.luau:2313 | raw | Liveness and ownership still describe real windows. |
-- | 49 | merged_at/merged_until, window.luau:705-728 | raw | Keep the existing shared-roster freshness fence and fallback. |
-- | 50 | report_omp/transcript linking, window.luau:1327; host.luau:313,338 | raw | Hidden agents still have reliable facts. |
-- | 51 | feed/tails/cache/classifier/turns, host.luau:568,717,927,1175,1453,1536,2358 | raw | Focus never stops agent accounting. |
-- | 52 | versions/parked/background discovery, host.luau:475,1704,1924 | raw | Hidden state stays current. |
-- | 53 | past/layer/probe stores, host.luau:2040,2117,2244,2788 | raw | Stored data survives focus changes. |
-- | 54 | raw project_dirs/Past.want/Layers.want, roster.luau:1005,1016,1268 | raw | A hidden project's history stays ready on return. |
-- | 55 | drafts/forms/answers/save synchronization, roster.luau:1073,1204-1249; lib/native.luau:145 | raw | Retain text, picks and identities; no focus-triggered send. |
-- | 56 | selection/open/editor repair, roster.luau:909,938,975,1262 | raw + engaged pin | Keep an engaged editor/form drawn and routed to its original target until the user leaves. |
-- | 57 | first-tap guard, roster.luau:4127,5071-5146 | raw + engaged pin | Keep pane, tap time and keyboard routing while the target leaves focus. |
-- | 58 | CloseUndo.view/held, lib/close_undo.luau:155,174 | raw | Keep undo records; only visible cards draw their lines. |
-- | 59 | outbox/acks/send_stopped/actions, roster.luau:1473,1533,3485; window.luau:4239 | raw | Already accepted work completes without changing scope. |
-- | 60 | full text/subs/feed detail, roster.luau:1735,1766,2173 | raw | Keep the selected agent's data, hide its presentation. |
-- | 61 | arrival hold/fx bookkeeping, lib/arrival.luau:628; roster.luau:1197-1200 | raw | A view change must not become an arrival or remove state. |
-- | 62 | window session/place ownership, window.luau:1620,1654,2099 | raw | Focus does not move sessions or change where actions run. |
-- | 63 | slash-command union, window.luau:797; lib/v_quick.luau:95 | raw | Capability facts are not a hidden-agent list. |
-- | 64 | health/revive/ack heartbeat, roster.luau:1839,2109 | raw | A window with no visible agent is still alive. |
-- | 65 | explicit action identity lookup, roster.luau:2501,3318,3516; window.luau:3757 | raw | Validate delivered actions against real agent identity. |
-- | 66 | project-index actions, roster.luau:2618,5044; lib/v_projects.luau:756 | view | Resolve indices against the same focus list as drawing. |
-- | 67 | project page and sessions state, roster.luau:1893,1910; lib/v_page.luau:137 | raw + engaged pin | Keep page/sheet choices; an engaged sheet stays drawn. |
-- | 68 | note_arrivals/dismissed_note, roster.luau:1134,1193 | view | A hidden change produces no visible count pop or notice. |
-- | 69 | advance_resumes selection, roster.luau:1042-1051 | view | Keep raw claims, but never clear focus to reveal a resumed agent. |
-- | 70 | roster jump_to/reveal alignment, roster.luau:432,4110 | view | A delayed click cannot reveal an excluded target. |
-- | 71 | root_class/new readiness, roster.luau:5346; lib/v_new.luau:456 | view | Derived classes and readiness use the drawn list. |
-- | 72 | ctx_of, roster.luau:507 | view | All views receive a cached focus-only list; raw work uses roster.list. |
-- | 73 | publish.channel, window.luau:193; lib/publish.luau:77 | raw | Atomic delivery and heartbeat never depend on visibility. |
-- | 74 | Hammerspoon read_state/go, connectors/hammerspoon/simul.lua:131,166 | view | Existing reader consumes the filtered export unchanged. |
-- | 75 | SketchyBar jq, connectors/sketchybar/plugins/simul.sh:121 | view | Existing reader consumes the filtered export unchanged. |
-- | 76 | Crew.sync/crew_active, roster.luau:508,808,1250 | view | Active input follows the projected crew, not a hidden raw member. |
-- | 77 | card_path crew resolution, roster.luau:675,684 | view | Editor and reveal paths name the card that actually draws. |
-- | 78 | on_focus reply/dialog/clear fields, roster.luau:4924,5072,5114,5129,5142 | view | A tap edits or clears only the member whose field draws. |
-- | 79 | select_pane/crew-step/crew-pick, roster.luau:741,4285,4292 | view | Crew navigation cannot select a hidden member. |
-- | 80 | crew clear/ask actions, roster.luau:3250,3474,3546,4168,4265 | view | Recompute active crew input from the drawn members after an action. |
--
-- Q2. lease_step n is the visible queue length; listed is raw. The merged
-- freshness fence (merged_at/merged_until) gates shared-roster reads only.
-- It does not delay takeover or change either queue. Merge transport remains
-- raw and each receiving roster filters it.
-- Q3. Search.derive accepts an explicit view. It first derives a focus-only
-- list, then applies existing search. Brief 2b2b resolves roster.focus_view
-- before every roster projection; the window still uses F.current.
-- Contracts.in_view matches the display sphere. A nil view or Other always matches.
-- Directory spheres are cached by spheres file text and anchors on data changes:
-- poll-owned places/background use the window snapshot; roster-only repos
-- and past directories use its spheres file snapshot. No render calls Spheres.which.
-- Q4. Six retained states: ui.cursor (selection), ui.drafts (reply buffers),
-- roster.forms/ui.checks/ui.answers (form choices), roster.close_undo (close
-- and timer), ui.open/open_in_projects/folded (card state), roster.tap and
-- ui.editing/answer_input (first-tap field state). Keep these against the raw
-- list. An engaged editor/form/agent sheet stays drawn outside the view until
-- the user leaves; draft keys keep editing that target, never act on the roster.
-- Other hidden state stays stored. Confirmed closes and accepted work continue.
-- Q5. No sound when focus reveals an existing need. Claims and the
-- transition baseline stay raw; only delivery of a newly claimed notice
-- takes the view. Hidden needs appear in lane counts and export on return.
-- Export adds top-level elsewhere only in enabled live files and includes
-- it in queue_key. It counts the lease holder's OWN hidden needs, not all
-- windows or background sessions. Schema stays 2; readers stay unchanged.

local Spheres = require("./spheres")
local J = require("./ojson")
local Mac = require("./mac_focus")
local Store = require("./spheres_file")
local C = require("./contracts")
local F = {}

F.current = nil :: any
local spheres_file_key: string? = nil
-- Sphere links resolve after the first read, so the policy can change while the text stays.
local policy_key: string? = nil
local policy_present = false
local which_cache: { [string]: { string } } = {}
type FolderHit = { names: { string }, counterpart: string?, source: string? }
local folder_cache: { [string]: FolderHit } = {}
local runtime_io: any = nil
local focus_text: string? = nil
local focus_blocked: string? = nil
local focus_value: any = nil
local focus_off = false
local file_checked: string? = nil
local file_valid = false
local aliases = Store.path_cache()
local marker_aliases = Store.path_cache()
local config_input: Spheres.SpheresFile? = nil
local config_real: Spheres.SpheresFile? = nil
local config_paths: { string } = {}
local focus_source: string? = nil

local function aliases_changed()
	which_cache, folder_cache, config_real = {}, {}, nil
end

local function collect(reg: Spheres.SpheresFile, path: string?, now: number, batch: { string })
	if reg.present and path ~= nil and path ~= "" then Store.lookup_path(aliases, path, now, batch) end
end

local function marker_resolver(now: number, batch: { string }): (string) -> string?
	return function(path) return Store.lookup_path(marker_aliases, path, now, batch) end
end

local function folder_resolver(now: number, batch: { string }): (string) -> string?
	return function(path) return Store.lookup_path(aliases, path, now, batch) end
end

-- The spheres of a folder that is not known yet; no cache keeps it.
local UNKNOWN: { string } = {}

local function display(cwd: string, counterpart: string?, reg: Spheres.SpheresFile, fs: any, roots: { [string]: Spheres.RootFacts },
	marker_path: ((string) -> string?)?, folder_path: ((string) -> string?)?): { string }
	if #reg.spheres == 0 then return {} end
	local path = aliases.values[cwd] or cwd
	local primary = if counterpart then aliases.values[counterpart] or counterpart else nil
	local misses = fs and fs.misses
	local facts = Spheres.project_facts(path, primary, fs, reg, roots, marker_path, nil, folder_path)
	-- A checkout whose files are not read yet (lib/mount_fs.luau) has no sphere, so no focus hides it.
	if fs and fs.misses ~= misses then return UNKNOWN end
	return Spheres.display_names(facts, reg, reg.home)
end

-- Contract §1. Fixtures fail closed unless their state directory is temporary.
function F.path(getenv: (string) -> string?): string?
	local state = getenv("XDG_STATE_HOME")
	if getenv("SIMUL_FIXTURE") ~= nil then
		if state == nil or not (string.match(state, "^/tmp/.") or string.match(state, "^/private/tmp/.")
			or string.match(state, "^/var/folders/.") or string.match(state, "^/private/var/folders/.")) then return nil end
	end
	if state == nil or state == "" then
		local home = getenv("HOME") or ""
		if home == "" then return nil end
		state = home .. "/.local/state"
	end
	return (state :: string) .. "/simul/focus.json"
end

-- Match on the host without reading macOS Focus or publishing a window list.
-- The window wraps this same matcher in its Focus poll.
function F.memberships(agents: { any }, io: any?, locals: { [number]: boolean }?, view: any?, home: string?): (any, any, boolean)
	if io == nil then
		if runtime_io == nil then runtime_io = Store.io() end
		io = runtime_io
	end
	home = home or io.getenv("HOME") or ""
	view = view or Store.view(io, {}, home)
	local reg, key = view.reg, view.text
	local spheres_file_changed = key ~= spheres_file_key or view.effective_text ~= policy_key or reg.present ~= policy_present
	if spheres_file_changed then
		spheres_file_key, policy_key, policy_present = key, view.effective_text, reg.present
		which_cache, folder_cache = {}, {}
	end
	local spheres: { [number]: { string } } = {}
	local used: { [string]: { string } } = {}
	local awaiting: { string } = {}
	local roots: { [string]: Spheres.RootFacts } = {}
	local runtime = io == runtime_io
	local fs = io.facts_fs or io.fs
	local now = if runtime then io.now() else 0
	local markers: { string } = {}
	local marker_path = if runtime then marker_resolver(now, markers) else nil
	if runtime then
		if config_input ~= reg or config_real == nil then
			config_paths = {}
			config_input, config_real = reg, Spheres.canonical(reg, function(path)
				table.insert(config_paths, path)
				return Store.lookup_path(aliases, path, now, awaiting)
			end)
		else
			for _, path in config_paths do Store.lookup_path(aliases, path, now, awaiting) end
		end
		reg = config_real :: Spheres.SpheresFile
	end
	local dynamic = reg.has_remotes or next(reg.markers) ~= nil
	for _, agent in agents do
		if locals ~= nil and locals[agent.pane] ~= true then
			spheres[agent.pane] = {}
		else
			if runtime then
				collect(reg, agent.cwd, now, awaiting)
				collect(reg, agent.home, now, awaiting)
			end
			local source = if #reg.spheres > 0 then Spheres.checkout_source(aliases.values[agent.cwd or ""] or agent.cwd or "", fs, reg.home, roots,
				if runtime then folder_resolver(now, awaiting) else nil) else nil
			local anchor = (agent.cwd or "") .. "\0" .. (agent.home or "") .. "\0" .. (source or "")
			local hit = used[anchor] or (if dynamic then nil else which_cache[anchor])
			if hit == nil then
				hit = display(agent.cwd or "", agent.home, reg, fs, roots, marker_path,
					if runtime then folder_resolver(now, awaiting) else nil)
			end
			spheres[agent.pane] = hit
			used[anchor] = hit
		end
	end
	for anchor, hit in used do if hit == UNKNOWN then used[anchor] = nil end end
	which_cache = used
	return { spheres = spheres, local_panes = locals, spheres_file = key, home = home, reg = reg, fs = fs,
		roots = roots, real = runtime, dynamic = dynamic, now = now, paths = awaiting, markers = markers }, io, spheres_file_changed
end

-- `off`: retain the Focus mapping without applying it to the window's queue.
function F.poll(agents: { any }, io: any?, locals: { [number]: boolean }?, off: boolean?)
	local snapshot, runtime, spheres_file_changed = F.memberships(agents, io, locals)
	local reg = snapshot.reg
	local path = F.path(runtime.getenv)
	local ok, text = false, nil
	if path ~= nil then ok, text = pcall(runtime.fs.read, path, 64 * 1024) end
	text = if ok and type(text) == "string" then text else nil
	-- A supported Focus file overrides the Mac.
	if text ~= nil and text ~= file_checked then
		file_checked, file_valid = text, Spheres.focus_file(text) ~= nil
	end
	if text ~= nil and not file_valid then text = nil end
	local source, blocked = if text ~= nil then "file" else nil, nil
	if text == nil then
		text, blocked = Mac.read(runtime.fs, runtime.getenv)
		if text ~= nil then source = "mac" end
	end
	if focus_value == nil or spheres_file_changed or text ~= focus_text or source ~= focus_source or blocked ~= focus_blocked or (off == true) ~= focus_off then
		focus_text, focus_source, focus_blocked, focus_off = text, source, blocked, off == true
		local focus = Spheres.focus(text, reg)
		local raw = Spheres.focus_file(text)
		local by, at = J.get(raw, "by"), J.number(J.get(raw, "at"))
		local direct, unknown = nil, {}
		local names = Spheres.focus_direct(raw)
		if J.is_arr(names) then
			direct = {}
			local known = {}
			for _, sphere in reg.spheres do known[sphere.name] = true end
			for _, name in names.items do
				if type(name) == "string" and name ~= "" then
					table.insert(direct, name)
					if not known[name] and table.find(unknown, name) == nil then table.insert(unknown, name) end
				end
			end
		end
		focus_value = {
			mode = focus.mode, view = if off then nil else focus.view, mapped = focus.view, how = focus.how,
			known = Spheres.known(text), looks = Spheres.looks(text),
			known_present = J.is_arr(J.get(raw, "modes")),
			by = if type(by) == "string" then by else nil, at = at,
			direct = direct, unknown = unknown, source = source, blocked = blocked,
		}
	end
	snapshot.focus = focus_value
	F.current = snapshot
end

-- Keep the raw snapshot and its visible projection together. Rows stay shared,
-- so lifecycle updates (dismiss, seen, snooze) remain visible without rebuilding.
function F.visible(agents: { any }): { any }
	local snapshot = F.current
	if snapshot == nil or snapshot.focus.view == nil then return agents end
	if snapshot.raw ~= agents then
		local visible = {}
		for _, agent in agents do
			if C.in_view(snapshot.spheres[agent.pane], snapshot.focus.view) then table.insert(visible, agent) end
		end
		snapshot.raw, snapshot.visible = agents, visible
	end
	return snapshot.visible
end

function F.matches(pane: number): boolean
	local snapshot = F.current
	return snapshot == nil or C.in_view(snapshot.spheres[pane], snapshot.focus.view)
end

-- Poll-owned directories use the exact spheres file already read by poll.
function F.folder_memberships(snapshot: any, places: { any }, background: { any }, anchor: (string) -> string?, repos: { any }?)
	local out: { [string]: { string } } = {}
	local used: { [string]: FolderHit } = {}
	local marker_path = if snapshot.real then marker_resolver(snapshot.now, snapshot.markers) else nil
	for _, rows in { places, background, repos or {} } do
		for _, row in rows do
			local cwd = row.cwd or row.c
			if type(cwd) == "string" and out[cwd] == nil then
				local hit = if snapshot.dynamic then nil else folder_cache[cwd]
				local source = if snapshot.dynamic or #snapshot.reg.spheres == 0 then nil
					else Spheres.checkout_source(aliases.values[cwd] or cwd, snapshot.fs, snapshot.reg.home, snapshot.roots,
						if snapshot.real then folder_resolver(snapshot.now, snapshot.paths) else nil)
				if hit and hit.source ~= source then hit = nil end
				local counterpart = if hit then hit.counterpart else anchor(cwd)
				if snapshot.real then
					collect(snapshot.reg, cwd, snapshot.now, snapshot.paths)
					collect(snapshot.reg, counterpart, snapshot.now, snapshot.paths)
				end
				if hit then
					out[cwd] = hit.names
				else
					out[cwd] = display(cwd, counterpart, snapshot.reg, snapshot.fs, snapshot.roots, marker_path,
						if snapshot.real then folder_resolver(snapshot.now, snapshot.paths) else nil)
				end
				if not snapshot.dynamic and out[cwd] ~= UNKNOWN then used[cwd] = hit or { names = out[cwd], counterpart = counterpart, source = source } end
			end
		end
	end
	if not snapshot.dynamic then folder_cache = used end
	snapshot.folder_spheres = out
	if snapshot.real then
		-- The agents and these folders share one root cache and one probe batch.
		local paths, markers = snapshot.paths, snapshot.markers
		snapshot.paths, snapshot.markers = {}, {}
		Store.refresh_paths(runtime_io, aliases, paths, false, aliases_changed)
		Store.refresh_paths(runtime_io, marker_aliases, markers, true)
	end
end

function F.folders(places: { any }, background: { any }, anchor: (string) -> string?)
	if F.current ~= nil then F.folder_memberships(F.current, places, background, anchor) end
end

return F
