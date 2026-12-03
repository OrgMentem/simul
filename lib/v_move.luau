--!nonstrict
local U = require("./ui")
local S = require("./spheres")
local Model = require("./model")
local Store = require("./spheres_file")
local canon = require("./probe").canon
local Kv = require("./kv")
local Cold = require("./cold")
local Info = require("./info")
local R = require("./folder_move")
local V = { run = R }
local views = setmetatable({}, { __mode = "k" })
local pages = setmetatable({}, { __mode = "k" })
local git_roots, git_sample = {}, -1
local root_facts = { home = "", markers = {} }
local paths, path_batch, path_revision = Store.path_cache(), {}, 0

local function resolved_folder(path)
	if not path or not tern then return nil end
	local batch = path_batch
	local queued = #batch
	local real = Store.lookup_path(paths, path, tern.now(), batch, true)
	if queued == 0 and #batch > 0 then
		tern.timer(0, function()
			path_batch = {}
			local io = Store.io()
			local started = io.now()
			Store.refresh_paths(io, paths, batch, false, nil, nil, function()
				for _, name in batch do
					if (paths.until_at[name] or 0) > started then
						path_revision += 1
						break
					end
				end
			end)
		end)
	end
	return if real then canon(real) else nil
end

function V.owner(roster)
	-- Tern keeps the block's pane number when its roster VM reloads.
	return tostring(roster.pane)
end

function V.owned_sheet(owner)
	local sheet = R.state().sheet
	return if owner and sheet and sheet.owner == owner then sheet else nil
end

function V.bind(page, cwd, selected)
	if not cwd then return end
	local prior = pages[page]
	if prior then return end
	local older = {}
	for _, r in R.state().records do
		if r.id and (r.phase == "finished" or (r.disk and r.disk.outcome == "success")) then older[r.id] = true end
	end
	pages[page] = { project = page.name, cwd = canon(cwd), selected = selected, older = older }
end

function V.target(page)
	local bound = pages[page]
	return if bound and (bound.selected or bound.moved_from) then bound.cwd else nil
end

function V.destination(page)
	local bound = pages[page]
	return if bound and bound.moved_from then bound.cwd else nil
end

function V.page_path(page, path)
	local bound = pages[page]
	if path and bound and bound.moved_from then
		local current = canon(path)
		local from = if S.under(current, bound.moved_from) then bound.moved_from else bound.moved_source
		if from and S.under(current, from) then return bound.cwd .. string.sub(current, #from + 1) end
	end
	return path
end

function V.poll(roster, on_move, context)
	local ui = roster.ui
	local data = views[ui]
	local initial = data == nil
	if not data then data = { seen = {} }; views[ui] = data end
	local state = R.state()
	local owner = V.owner(roster)
	if context and ((state.sheet and state.sheet.owner == owner)
		or (state.active and state.active.owner == owner and state.active.phase == "waiting")) then
		local ctx, reg = context()
		V.publish(ctx, owner, reg)
	end
	local visible = ui.page ~= nil or (state.sheet and state.sheet.owner == owner)
	local signature = if visible then tern.json.encode(state) else nil
	local changed = signature ~= data.signature or path_revision ~= data.path_revision
	data.signature, data.path_revision = signature, path_revision
	for i = #state.records, 1, -1 do
		local r = state.records[i]
		if r.phase == "finished" and r.id and r.disk and r.disk.outcome == "success" and not data.seen[r.id] then
			data.seen[r.id] = true
			local bound = pages[ui.page]
			local from = canon(r.from)
			local stale = bound and bound.project == r.project and (bound.cwd == from or bound.source == from) and not bound.older[r.id]
			if stale then
				bound.moved_from, bound.moved_source = bound.moved_from or bound.cwd, bound.moved_source or from
				bound.cwd, bound.source, bound.preview = canon(r.to), nil, nil
			end
			if not initial then on_move(r.from, r.to, stale == true) end
			changed = true
		end
	end
	return changed
end

local SEARCHED = {
	"Simul looks in ~/.config, ~/Library/LaunchAgents, Syncthing's and Obsidian's settings, ~/.local/share/chezmoi, the active omp agent folder, ~/bin, your dotfiles and crontab, and your other projects' manifests, remotes and links. Each place gets a share of the time, and the folder itself comes last.",
	"In the folder, it lists settings and manifest files and counts the other files that name the old path.",
	"It leaves out history that keeps the old path (logs, caches, backups, .git, omp's sessions) and tool-managed folders.",
	"A file elsewhere can still name the folder.",
}

function V.short(path, home)
	return S.short(canon(path), canon(home))
end

local function shortener(home)
	local normalized = canon(home)
	return function(path) return S.short(canon(path), normalized) end
end

local function search_warnings(searched, short)
	if not searched or searched.complete then return nil end
	local warnings = {}
	local unreadable, timed_out, chezmoi = searched.unreadable or {}, searched.timed_out or {}, searched.chezmoi_incomplete or {}
	if #unreadable > 0 then
		local items
		if #unreadable <= 3 then
			local names = {}
			for i, path in unreadable do names[i] = short(path) end
			items = table.concat(names, ", ")
		else
			items = #unreadable .. " items"
		end
		table.insert(warnings, { id = "unreadable", text = "Simul could not read " .. items, heading = "Could not read", paths = unreadable })
	end
	local function stopped(id, prefix, heading, paths)
		if #paths == 0 then return end
		local more = if #paths > 1 then " and " .. (#paths - 1) .. " more" else ""
		table.insert(warnings, { id = id, text = prefix .. short(paths[1]) .. more, heading = heading, paths = paths })
	end
	stopped("timed-out", "Simul did not finish searching ", "Ran out of time", timed_out)
	stopped("chezmoi-probe", "Simul could not check whether chezmoi manages ", "chezmoi probe did not finish", chezmoi)
	if searched.incomplete then
		local listed, other = {}, {}
		for _, paths in { unreadable, timed_out, chezmoi } do
			for _, path in paths do listed[path] = true end
		end
		for _, path in searched.incomplete do
			if not listed[path] then table.insert(other, path) end
		end
		stopped("incomplete", "Simul could not check ", "Other search failures", other)
	end
	if #warnings == 0 then warnings[1] = { id = "incomplete", text = "Simul did not finish its search" } end
	return warnings
end

local function search_info(ui, id, warnings, short, skipped)
	local text = SEARCHED
	local has_skips = skipped and #skipped > 0
	if (warnings or has_skips) and Info.open(ui, id) then
		text = {}
		for _, warning in warnings or {} do
			if warning.paths then
				table.insert(text, warning.heading .. ":")
				for _, path in warning.paths do table.insert(text, short(path)) end
			end
		end
		if has_skips then table.insert(text, "Skipped: " .. table.concat(skipped, ", ")) end
		for _, para in SEARCHED do table.insert(text, para) end
	end
	return Info.mark(ui, id, "Where Simul searched", text, { align = "end" })
end

local function parent(path) return string.match(path, "^(.*)/[^/]+$") end
local function title(s) return (string.gsub(string.gsub(s or "Agent", "^[^%w]+", ""), "^%u[%u%d]*:%s*", "")) end

local function spelled_placement(reg, from)
	if not reg then return nil, from end
	local placement = reg.placements[from]
	if placement == nil then
		local normal = canon(from)
		local alias = if from ~= normal then normal else "/private" .. from
		if canon(alias) == normal then
			placement = reg.placements[alias]
			if placement ~= nil then from = alias end
		end
	end
	return placement, from
end

local function resolved_placement(reg, source)
	local placement, blocked
	for key, value in reg.placements do
		local real = resolved_folder(key)
		if real == nil then
			local last = paths.values[key]
			-- Only an unknown placement or one that named this folder can
			-- make the match uncertain while it resolves again.
			if paths.pending[key] and (last == nil or (last and canon(last) == source)) then blocked = true end
		elseif real == source then
			if placement ~= nil and placement ~= value then blocked = true end
			placement = value
		end
	end
	if not blocked then return placement end
	return nil
end

-- Resolve just the Git checkout identity, without reading its remotes or
-- markers. Edit spheres already has the primary identity of linked trees.
local function git_root(path, counterpart)
	if not tern then return nil end
	local sample = math.floor(tern.now() / 1500)
	if sample ~= git_sample then table.clear(git_roots); git_sample = sample end
	local cached = git_roots[path]
	if cached and cached.counterpart == counterpart then return cached.root end
	local facts = S.project_facts(path, counterpart, tern.fs, root_facts)
	local root = facts.project_keys[2] or facts.project_keys[1]
	if root == path then
		local ok, exists = pcall(tern.fs.exists, root .. "/.git")
		if not ok or not exists then root = nil end
	end
	git_roots[path] = { counterpart = counterpart, root = root }
	return root
end

function V.root(reg, cwd, counterpart)
	local path = S.norm(cwd, if reg then reg.home else "")
	if not path then return nil end
	local root = git_root(path, counterpart)
	if root then return root end
	-- A non-Git project can also be named by a hand placement at its
	-- folder, even when the agent starts several levels below that folder.
	local at = path
	while at and reg do
		local placement, key = spelled_placement(reg, at)
		if placement ~= nil then return key end
		at = parent(at)
	end
	return path
end

function V.project_root(reg, project, cwd)
	if not cwd then return nil end
	local path = canon(cwd)
	for _, agent in project.agents do
		if agent.home and canon(agent.cwd) == path then
			return V.root(reg, cwd, agent.home)
		end
	end
	return V.root(reg, cwd)
end

function V.eligible(reg, cwd)
	if not cwd or not reg or next(reg.placements) == nil then return nil end
	local source = resolved_folder(cwd)
	local placement = resolved_placement(reg, source)
	if type(placement) ~= "string" then return nil end
	for _, sphere in reg.spheres do
		if sphere.name ~= placement then continue end
		local home = S.projects_folder(sphere, reg.home)
		local destination = resolved_folder(home)
		if not source or not destination or S.under(source, destination) or S.under(destination, source) then return nil end
		local to = home .. "/" .. (string.match(source, "[^/]+$") or "")
		return { from = source, to = to, sphere = sphere.name, home = home }
	end
	return nil
end

function V.offer(reg, cwd, project)
	local target = project and V.eligible(reg, cwd)
	if not target then return nil end
	target.project = project.name
	return R.offer(target)
end

local function known_projects(ctx, reg)
	local out, rows, seen = {}, {}, {}
	for _, project in Model.projects(ctx.raw_list or ctx.list, ctx.now, ctx.raw_repo_projects or ctx.repo_projects) do
		local cwd = V.project_root(reg, project, project.cwd)
		if cwd then
			table.insert(rows, { name = project.name, cwd = cwd, fixed = not project.repo or #project.agents > 0 })
			if not seen[cwd] then
				seen[cwd] = true
				table.insert(out, cwd)
			end
		end
	end
	table.sort(out)
	return out, rows
end

function V.publish(ctx, owner, reg)
	if not (ctx.raw_list or ctx.list) then return end
	local projects, rows = known_projects(ctx, reg)
	R.publish_projects(owner, projects, rows, V.costs(ctx))
end

function V.costs(ctx)
	local list = ctx.raw_list or ctx.list
	local agents = if list then list.agents else {}
	local costs, catalog = {}, tern.kv.get(Cold.CATALOG_KEY)
	for _, a in agents do
		if Cold.cold(a, ctx.now) then
			costs[tostring(a.pane)] = { text = "cold", why = "Its cache has expired already: the restart adds nothing" }
		else
			local copy = {
				state = a.state, parked = a.parked, undrawn = a.undrawn, compaction = a.compaction,
				model = a.model, model_key = a.model_key, current_model = a.current_model, model_role = a.model_role,
				context = a.context, context_tokens = a.context_tokens, context_total = a.context_total,
				cache = { tone = "cold", ttl = if type(a.cache) == "table" then a.cache.ttl else nil },
			}
			if Cold.model_key(a.model_key) == nil then
				for key, model in if type(catalog) == "table" then catalog.models or {} else {} do
					if model.name == a.model then copy.model_key = key; break end
				end
			end
			local f = Cold.facts(copy, ctx.now, catalog, nil, Cold.settings(nil), nil)
			if f then
				local n = Cold.short(f.tokens)
				local extra = f.here.price and f.here.price - f.tokens * f.here.model.cost.cacheRead / 1e6
				costs[tostring(a.pane)] = { text = if extra and extra > 0 then "+" .. Cold.money(extra) else n,
					why = "Its next turn reads " .. n .. " tokens without the cache" }
			end
		end
	end
	R.set_costs(costs)
	return costs
end

local function agents(list)
	local idle, working, asking = {}, {}, {}
	for _, a in list or {} do
		local group = if a.state == "idle" then idle elseif a.state == "waiting_input" then asking else working
		table.insert(group, title(a.title))
	end
	return idle, working, asking
end

local function names(list)
	return table.concat(list, ", ", 1, math.min(2, #list)) .. (if #list > 2 then " and " .. (#list - 2) .. " more" else "")
end

local function change(c)
	if c.kind == "omp_mv" then return "omp sessions and history", "omp mv", "folder"
	elseif c.kind == "worktree" then return c.path, "git worktree repair", "branch"
	elseif c.kind == "remote" then return c.repo, "git remote", "link"
	elseif c.kind == "provider" then return c.file, c.label, "file"
	end
	return c.file or c.path or c.target or c.id, c.tool or "Simul", "file"
end

local function loss(fix, label, action)
	return { label = label, action = action, kind = fix }
end

local function fix_agent(label, path, brief)
	return { kind = "move-agent", label = label, at = path, brief = brief }
end

local MANUAL_TOOLS = { venv = "Python", uv_tool = "uv tool", cmake = "CMake", poetry = "Poetry", pipenv = "Pipenv" }

local function manual_label(m, from, short)
	local file = m.file or m.todo
	local relative = if S.under(file, from) then string.match(from, "[^/]+$") .. string.sub(file, #from + 1) else short(file)
	return relative, m.label or m.tool or MANUAL_TOOLS[m.kind] or m.kind
end

local function manual_brief(m, from, to, base)
	local child = string.match(m.id, "^[^:]+:(.+)$")
	if m.kind == "venv" and child then
		return base .. "Its Python environment " .. to .. "/" .. child .. " still names the old place in its scripts. Make it again the way this project makes it"
			.. " (uv.lock: `uv sync`; poetry.lock: `poetry install`; else a new venv from its requirements) and check that its commands run. Show me the commands and wait for my go-ahead before you delete the old one."
	elseif (m.kind == "direnv" or m.kind == "mise") and child then
		local cmd = if m.kind == "mise" then "mise trust" else "direnv allow"
		return base .. m.kind .. " trusts " .. child .. " by its path, so it blocks it at the new place. Show me " .. to .. "/" .. child
			.. " and wait for my go-ahead before you run `" .. cmd .. "` there."
	elseif m.kind == "uv_tool" then
		return base .. "The uv tool " .. m.file .. " was installed in editable mode from the old place, so it fails now. Install it again from " .. to
			.. " (`uv tool install --editable " .. to .. " --force`) and check that `" .. m.file .. "` runs. Show me the command and wait for my go-ahead."
	elseif m.kind == "docker" and m.compose and #m.compose == 1 then
		return base .. "The containers of Docker Compose project " .. m.compose[1].project .. " still mount the old place. Check their mounts (`docker inspect`, Mounts[].Source)"
			.. " and read their compose files from the label com.docker.compose.project.config_files; a file under " .. from .. " is now at the same place under "
			.. to .. ", and any other path stays as it is. Show me how you would stop them and start them again with that project name and those files,"
			.. " and wait for my go-ahead before you stop anything."
	elseif m.kind == "chezmoi" then
		return base .. "Its chezmoi source " .. m.file .. " still names " .. from .. ". Change the path in the source to " .. to
			.. ". Show me the diff and wait for my go-ahead before you run `chezmoi apply`."
	elseif m.kind == "provider_unavailable" then
		return base .. m.todo .. ". Find what " .. m.label .. " manages that still names " .. from
			.. ". Show me the list and wait for my go-ahead before you change anything."
	elseif m.provider then
		return base .. m.label .. " left this for me in " .. m.file .. ": " .. m.todo .. ". " .. m.why
			.. ". Show me the diff and wait for my go-ahead before you change the file."
	end
	return base .. (m.todo or m.file) .. ". Show me the change and wait for my go-ahead."
end

local function add_check(out, r, id, icon, text, sub, fixes, command)
	for i, f in fixes do f.action = "page-mv-fix=" .. r.id .. ":" .. id .. ":" .. i end
	table.insert(out, { id = r.id .. ":" .. id, icon = icon, text = text, sub = sub, fixes = fixes, command = command })
end

local function hold_text(label, why)
	return label .. " holds the move: " .. why
end

local function release_failure(id)
	return string.match(id, "^release:(.+)$")
end

local function add_release_checks(r, out)
	if r.phase ~= "finished" and r.phase ~= "unknown" and r.outcome ~= "unknown" then return end
	for _, f in r.failed or {} do
		local provider = release_failure(f.id)
		if f.kind ~= "disk" or not provider then continue end
		local label = f.label
		if not label then
			for _, p in r.plan and r.plan.providers or {} do
				if p.id == provider then label = p.label; break end
			end
		end
		local why, undo = f.why, f.undo
		local fixes = {{ kind = "retry", label = "Retry", target = f.id }}
		if undo then
			local suffix = "\n" .. undo
			if string.sub(why, -#suffix) == suffix then why = string.sub(why, 1, #why - #suffix) end
			fixes[2] = { kind = "copy-release", label = "Copy release command", text = undo }
		end
		add_check(out, r, "failed:" .. f.id, "x-circle", "Simul could not confirm that " .. (label or provider) .. " released its hold",
			why, fixes, undo)
	end
end

local function provider_brief(c, why, base)
	local edits = {}
	for i, edit in c.edits do
		edits[i] = "- " .. edit.key .. ": `" .. edit.from .. "` → `" .. edit.to .. "`"
	end
	return base .. c.label .. " did not change " .. c.file .. ": " .. why .. ". Simul asked " .. c.label
		.. " for these edits:\n" .. table.concat(edits, "\n")
		.. "\nCheck the current values before you propose these edits. Show me the diff and wait for my go-ahead before you change the file."
end

local function followups(r, out, short, ui)
	local from, to = short(r.from), short(r.to)
	local plan = r.check or r.plan or {}
	local marked = r.marked or {}
	local base = "I moved " .. from .. " to " .. to .. " with `omp mv`. "
	local at = parent(r.to)
	local changes = {}
	for _, c in r.plan and r.plan.changes or {} do changes[c.id] = c end
	local function add(id, icon, text, sub, fixes)
		add_check(out, r, id, icon, text, sub, fixes)
	end
	if r.phase == "unknown" or r.outcome == "unknown" then
		local marker = (r.disk and r.disk.marker) or r.marker or (r.to .. "/.project-move-incomplete.json")
		add("unknown", "warn", "Simul could not verify the folder move", from .. " → " .. to .. " · " .. short(marker), {})
		return
	end
	for _, f in r.failed or {} do
		if release_failure(f.id) then continue end
		local c = changes[f.id] or f
		local item, tool = change(c)
		local why = f.why or "no reason given"
		if c.kind == "provider" then
			add("failed:" .. f.id, "x-circle", tool .. " did not change " .. short(item), why, {
				{ kind = "retry", label = "Retry", target = f.id },
				fix_agent("Fix with agent", at, provider_brief(c, why, base)),
			})
			continue
		end
		if f.kind and f.kind ~= "disk" then
			add("failed:" .. f.id, "x-circle", f.file or f.id, why, {})
			continue
		end
		add("failed:" .. f.id, "x-circle", tool .. " did not change " .. item, why, {
			{ kind = "retry", label = "Retry", target = f.id },
			fix_agent("Fix with agent", at, base .. tool .. " did not change " .. item .. ": " .. why
				.. ". Change " .. from .. " to " .. to .. " there, show me the diff, and wait for my go-ahead."),
		})
	end
	local function add_manual(rows)
		for _, m in rows or {} do
			if not marked[m.id] then
				local todo = m.todo or m.file
				add("manual:" .. m.id, "hand", todo, m.why, {
					fix_agent("Fix with agent", at, manual_brief(m, from, to, base)),
					{ kind = "mark", label = "Mark done", target = m.id },
				})
			end
		end
	end
	add_manual(plan.manual)
	add_manual(r.manual)
	local found = plan.found or {}
	local warnings = search_warnings(plan.searched, short)
	for _, warning in warnings or {} do
		if warning.id ~= "unreadable" and warning.id ~= "chezmoi-probe" then
			add("coverage-" .. warning.id, "warn", warning.text, nil, {})
		end
	end
	if #found > 0 and not marked.found then
		local files, counted, done = {}, {}, {}
		for _, hit in found do
			table.insert(files, short(hit.file)); table.insert(counted, hit.file .. " (" .. U.plural(hit.lines, "line", "lines") .. ")")
		end
		for _, id in r.done or {} do if changes[id] then table.insert(done, (change(changes[id]))) end end
		add("found", "hand", U.plural(#files, "file", "files") .. (if #files == 1 then " still names " else " still name ") .. from,
			table.concat(files, ", "), {
				fix_agent("Fix with agent", at, "I moved " .. from .. " to " .. to .. " with `omp mv`, and Simul changed " .. table.concat(done, ", ")
					.. ". These still name " .. from .. ": " .. table.concat(counted, ", ") .. ". Change each one that should follow the move to " .. to
					.. ", and leave history such as logs as it is. Show me each change and wait for my go-ahead before you make it."),
				{ kind = "mark", label = "Mark done", target = "found" },
			})
	end
	local skipped = plan.searched and plan.searched.skipped
	if ui and (warnings or (skipped and #skipped > 0)) then
		return search_info(ui, "move-searched-" .. r.id, warnings, short, skipped)
	end
end

function V.checks(reg, cwd, project, ui)
	local out = {}
	if not cwd or not project then return out end
	local short = shortener(if reg then reg.home else "")
	local offer = V.offer(reg, cwd, project)
	local source = if reg and #reg.spheres > 0 then resolved_folder(cwd) else nil
	cwd = canon(cwd)
	local bound = if ui and ui.page then pages[ui.page] else nil
	local bound_here = bound and bound.cwd == cwd
	if source and bound_here then bound.source = source end
	local info
	local newest, locked, earlier
	for _, r in R.state().records do
		local from, to = canon(r.from), canon(r.to)
		local from_here = from == cwd or from == source or (bound_here and bound.source == from)
		local to_here = to == cwd or to == source
		local outcome = r.disk and r.disk.outcome
		local previous_to = earlier and earlier[to]
		if not from_here and not to_here and not (earlier and earlier[from])
			and not (previous_to and (outcome == "success" or r.phase == "unknown" or r.outcome == "unknown")) then continue end
		-- A release still belongs to this folder after another successful move.
		if r.phase == "finished" and outcome == "success" and (to_here or previous_to) then
			earlier = earlier or {}
			earlier[from] = true
		end
		if newest or not (from_here or to_here) then
			add_release_checks(r, out)
			continue
		end
		newest = true
		if r.phase == "waiting" then
			if bound then bound.preview = nil end
			local _, working, asking = agents(if offer then offer.agents else r.agents)
			local active = if #asking > 0 then asking else working
			table.insert(out, { id = "folder", text = "Its folder moves to " .. short(r.to) .. " when " .. (if #active == 1 then "its agent finishes" else "its agents finish"),
				sub = if #asking > 0 then "Answer its question first: " .. names(asking) elseif #working > 0 then "Still working: " .. names(working) else nil,
				fixes = { loss("cancel", "Cancel", "move-cancel=" .. r.generation) } })
			locked = true
		elseif r.phase == "unknown" or r.outcome == "unknown" then
			if bound then bound.preview = nil end
			followups(r, out, short, ui)
			locked = true
		elseif r.phase == "finished" then
			if outcome == "success" then
				if to_here then info = followups(r, out, short, ui) end
			elseif from_here then
				local refusal = r.disk and r.disk.prepare_refusal
				if refusal then add_check(out, r, "prepare-refusal", "warn", "The folder did not move", hold_text(refusal.label, refusal.why), {}) end
				for _, f in r.failed or {} do
					if release_failure(f.id) then continue end
					table.insert(out, { id = "recover-" .. r.id .. ":" .. f.id, icon = "warn",
						text = if f.kind == "recovery" and f.file then f.file else "Simul could not restore " .. (f.file or f.id),
						sub = f.why, fixes = {} })
				end
			end
		elseif r.phase == "stopping" or r.phase == "moving" or r.phase == "resuming" then
			if bound then bound.preview = nil end
			table.insert(out, { id = "folder", icon = "folder", text = "Its folder moves to " .. short(r.to),
				sub = if r.phase == "stopping" then "Simul stops its agents first"
					elseif r.phase == "resuming" then "Simul checks its agents and runs" else nil, fixes = {} })
			locked = true
		end
		add_release_checks(r, out)
	end
	if locked then return out end
	if not offer then
		if not reg or #reg.spheres == 0 then return out, info end
		for _, sphere in reg.spheres do
			local home = resolved_folder(S.projects_folder(sphere, reg.home))
			if source and home and S.under(source, home) then
				table.insert(out, { id = "folder", ok = true, text = "Its folder is in the projects folder of " .. sphere.name, fixes = {} }); break
			end
		end
		return out, info
	end
	local from, to = short(offer.from), short(offer.to)
	local idle, working, asking = agents(offer.agents)
	local label, sub = "Move folder to " .. to, from .. " · placed by hand"
	local enabled = not offer.exists and #asking == 0
	if offer.exists then sub = to .. " already exists"
	elseif #asking > 0 then sub = "Answer its question first: " .. names(asking)
	elseif #working > 0 then
		sub = "Still working: " .. names(working)
		label = if #working == 1 then "Move folder when it finishes" else "Move folder when they finish"
	elseif #idle > 0 then
		sub = (if #idle == 1 then "Its agent stops and resumes there: " else "Its " .. #idle .. " agents stop and resume there: ") .. names(idle)
	end
	if bound then
		bound.preview, bound.preview_cwd = if enabled then offer else nil, cwd
	end
	local brief = "Move " .. from .. " to " .. to .. ": it is in the " .. offer.sphere .. " sphere by hand, and the projects folder of " .. offer.sphere
		.. " is " .. short(offer.home) .. ". First list what names " .. from .. " outside it: links into or out of it, its git worktrees, and the configs that name it (look in ~/.config, ~/Library/LaunchAgents, the chezmoi source, Syncthing and Obsidian). Show me the list and wait for my go-ahead. Then move it with `omp mv " .. from .. " " .. to
		.. "`, which moves its omp history too and refuses while an omp session is open in it; run `git worktree repair` in it if it has linked worktrees; change its path in the spheres file (~/.config/simul/spheres.json); and fix each item on the list."
	local agent = fix_agent("Move folder with agent", offer.home, brief)
	agent.action = "page-mv-agent=" .. offer.to
	table.insert(out, { id = "folder", text = "Its folder is outside the projects folder of " .. offer.sphere, sub = sub,
		fixes = { loss("open", label, if enabled then "page-mv-open=" .. offer.to else nil), agent } })
	return out, info
end

function V.page_act(ctx, reg, cwd, project, act, value, open_new, owner)
	if act == "page-mv-open" then
		local bound = ctx.ui.page and pages[ctx.ui.page]
		local offer = bound and bound.preview
		if not offer or not project or offer.project ~= project.name or bound.preview_cwd ~= canon(cwd) or offer.to ~= value then return end
		local state = R.state()
		local sheet = state.sheet
		if state.active or (sheet and sheet.from == offer.from and sheet.to == offer.to) then return end
		-- A tap opens a review of the shown offer, even if its cached
		-- paths expire before delivery. The coordinator checks them anew.
		bound.preview = nil
		V.costs(ctx)
		offer.projects, offer.project_rows = known_projects(ctx, reg)
		offer.owner = owner
		R.open(offer)
		return
	end
	for _, check in V.checks(reg, cwd, project) do
		for _, fix in check.fixes do
			if fix.action ~= act .. "=" .. (value or "") then continue end
			if fix.kind == "move-agent" then open_new(fix.at, fix.brief)
			elseif fix.kind == "copy-release" then return fix.text, check.id
			elseif fix.kind == "retry" or fix.kind == "mark" then
				local id = string.match(check.id, "^([^:]+):")
				if fix.kind == "retry" then R.retry(id, fix.target) else R.mark_done(id, fix.target) end
			end
			return
		end
	end
end

local function row(key, icon, label, tail, warn, sub, why)
	local text = if sub or why then U.div("ar-mv-label ar-mv-copy", {
		U.text("", label, "label"),
		if sub then U.text("ar-mv-detail", sub, "sub") else nil,
		if why then U.text("ar-mv-detail", why, "why") else nil,
	}, "text") else U.text("ar-mv-label", label, "text")
	return U.div("ar-mv-row" .. (if warn then " is-warn" else "") .. (if sub or why then " has-detail" else ""), {
		if type(icon) == "string" then U.icon(icon) else icon,
		text, tail,
	}, key)
end

local function detail(key, text) return U.text("ar-mv-detail", text, key) end
local function heading(key, text) return U.text("ar-sheet-group ar-mv-heading", text, key) end
local function bytes(n)
	for _, unit in { { 1e9, "GB" }, { 1e6, "MB" }, { 1e3, "KB" } } do
		if n >= unit[1] then return string.format("%.3g %s", n / unit[1], unit[2]) end
	end
	return n .. " B"
end

function V.sheet(ctx, home, owner)
	local r = V.owned_sheet(owner)
	if not r then return nil end
	local short = shortener(home())
	local Sheets = require("./v_sheets")
	local plan = r.plan
	local list = r.agents or {}
	local _, working, asking = agents(list)
	local wait = #working > 0 and #asking == 0
	local label = if wait then "Move folder when " .. (if #working == 1 then "1 agent finishes" else #working .. " agents finish") .. "?"
		elseif #list > 0 then "Stop " .. U.plural(#list, "agent", "agents") .. " and move folder?" else "Move folder?"
	local body = {}
	for i, sync in plan and plan.sync or {} do
		local whom = if sync.devices == nil then "your other devices" else U.plural(sync.devices, "other device", "other devices")
		local consequence = if sync["end"] == "into" then (if sync.size then bytes(sync.size) else "The whole project") .. " goes to " .. whom
			.. (if (sync.generated or 0) > 0 and #(sync.generated_names or {}) > 0 then ", " .. bytes(sync.generated) .. " of it " .. table.concat(sync.generated_names, " and ") else "")
			else "It leaves the synced folder, so " .. whom .. (if sync.devices == 1 then " removes its copy" else " remove their copy")
		table.insert(body, row("sync-" .. i, "warn", sync.service .. " syncs " .. short(sync.root), nil, true))
		table.insert(body, detail("sync-why-" .. i, consequence))
	end
	for i, a in list do
		local why = if type(a.cost) == "table" then a.cost.why else a.why
		local cost = (if type(a.cost) == "table" then a.cost.text else a.cost) or ""
		if a.state ~= "idle" then cost = "working" .. (if cost == "" then "" else " · " .. cost) end
		local tail = if cost == "" then nil else U.el("span", { key = "cost", class = "ar-mv-tail", text = cost, title = why, attrs = { ["aria-label"] = why } })
		table.insert(body, row("a-" .. i, U.lamp(a.state), title(a.title), tail))
	end
	if #list > 0 then table.insert(body, detail("resume", "Each resumes in its pane and learns the new path at your next prompt; its jobs stop")) end
	if plan then
		table.insert(body, heading("changes", "Simul changes"))
		local ordered = { omp_mv = 1, spheres_file = 2, worktree = 3, remote = 4, provider = 5, link = 6 }
		local changes = if plan.changes then Kv.shallow(plan.changes) else {}
		table.sort(changes, function(a,b) return (ordered[a.kind] or 7) < (ordered[b.kind] or 7) end)
		local worktrees = 0
		for _, c in changes do if c.kind == "worktree" then worktrees += 1 end end
		for i, c in changes do
			if c.kind == "worktree" and worktrees == 0 then continue end
			local text, who, icon = change(c)
			if c.kind == "worktree" then
				text, who = "git worktree repair", U.plural(worktrees, "worktree", "worktrees")
				worktrees = 0
			elseif c.path or c.file or c.repo then
				text = short(text)
			end
			table.insert(body, row("c-" .. i, icon, text, U.text("ar-mv-tail", who, "who"), false, c.what))
		end
		for i, provider in plan.providers or {} do
			if provider.holds then
				table.insert(body, row("pause-" .. i, "pause", provider.label .. " pauses its work in this folder during the move"))
			end
		end
	end
	local manual, found = if plan then plan.manual or {} else {}, if plan then plan.found or {} else {}
	local shells = #(r.shells or {})
	local stop_runs = 0
	for _, m in r.manual or {} do if m.kind == "run-stop" then stop_runs += 1 end end
	local searched = plan and plan.searched
	local complete = searched and searched.complete
	local warnings = search_warnings(searched, short)
	local inside = if plan and plan.inside then plan.inside.count or 0 else 0
	local empty = complete and #manual + #found + shells + stop_runs + inside == 0
	local left = if empty then "No other file in the folders Simul searched names " .. short(r.from) else "Left for you"
	table.insert(body, U.div("ar-mv-row ar-mv-left", { heading("label", left), search_info(ctx.ui, "move-searched", warnings, short, searched and searched.skipped) }, "left"))
	if not plan and not r.error then table.insert(body, U.wait_spinner("Checking the folder move")) end
	for _, warning in warnings or {} do table.insert(body, detail(warning.id, warning.text)) end
	for i, m in manual do
		if m.kind == "provider_unavailable" then
			table.insert(body, row("m-" .. i, "warn", m.todo, nil, true, m.why))
			continue
		elseif m.kind == "chezmoi" then
			table.insert(body, row("m-" .. i, "hand", "Change the path in " .. short(m.file), U.text("ar-mv-tail", m.label, "tool"), false, m.why))
			continue
		end
		local text, tool = manual_label(m, r.from, short)
		if m.provider then
			table.insert(body, row("m-" .. i, "hand", text, U.text("ar-mv-tail", tool, "tool"), false, m.todo, m.why))
			continue
		end
		table.insert(body, row("m-" .. i, "hand", text, U.text("ar-mv-tail", tool, "tool")))
		if m.why then table.insert(body, detail("why-" .. i, m.why)) end
	end
	for i, m in r.manual or {} do
		if m.kind ~= "run-stop" then continue end
		local act = "move-stop-run=" .. r.generation .. ":" .. m.run
		table.insert(body, row("stop-run-" .. i, "terminal", m.todo, U.button("stop", "Stop", act, { title = m.todo })))
		local cwd, from = canon(m.file), canon(r.from)
		local path = if cwd and S.under(cwd, from) then r.to .. string.sub(cwd, #from + 1) else r.to
		table.insert(body, detail("stop-why-" .. i, "Start it again in " .. short(path)))
	end
	for i, f in found do table.insert(body, row("f-" .. i, "hand", short(f.file), U.text("ar-mv-tail", U.plural(f.lines, "line", "lines"), "lines"))) end
	if inside > 0 then
		local name = string.match(r.from, "[^/]+$") or short(r.from)
		table.insert(body, row("inside", "folder", U.plural(inside, "file", "files") .. " inside " .. name .. (if inside == 1 then " names" else " name") .. " the old path"))
		table.insert(body, detail("inside-why", "Notes and logs keep it as history; Simul leaves them as they are"))
	end
	if shells > 0 then
		table.insert(body, row("shells", "terminal", "Run cd -- " .. short(r.to) .. " in " .. U.plural(shells, "shell", "shells")))
	end
	local refusal = if plan and type(plan.refuse) == "string" then plan.refuse else nil
	local message = if refusal == "provider" and r.message == refusal then nil else r.message
	for i, p in plan and plan.providers or {} do
		if type(p.refuse) ~= "string" then continue end
		local text = hold_text(p.label, p.refuse)
		table.insert(body, row("hold-" .. i, "warn", text, nil, true))
		if message == text then message = nil end
	end
	if message then table.insert(body, detail("message", message)) end
	if refusal ~= "provider" and (refusal or r.error) then
		local why = if refusal == "exists" then short(r.to) .. " already exists"
			elseif refusal == "changes_incomplete" then "Simul could not check every link and worktree in " .. short(plan.refuse_at) .. ", so it cannot move the folder"
			elseif refusal then "Simul cannot move this folder: " .. refusal else r.error
		table.insert(body, detail("error", why))
	end
	local go = if plan and r.digest and not r.error and not refusal and #asking == 0 and stop_runs == 0 then "move-" .. (if wait then "wait" else "confirm") .. "=" .. r.generation .. ":" .. r.digest else nil
	local cancel = "move-cancel=" .. r.generation
	local panel = Sheets.panel(ctx, "move-folder", "folder-open", label, short(r.to),
		U.keep_scroll("ar-sheet-b ar-mv-body", body, "body"),
		Sheets.foot({
			U.button("cancel", "Cancel", cancel),
			U.button("go", if wait then "Wait and move folder" elseif #list > 0 then "Stop and move folder" else "Move folder", go,
				{ class = "is-primary" .. (if go then "" else " is-off") }),
		}, nil))
	panel.p.actions.outside = cancel
	return U.node("col", nil, { U.div("ar-sheet-layer is-move-folder", { panel }, "scrim") })
end

function V.act(ctx, act, value, owner)
	local state = R.state()
	local sheet = state.sheet
	if act == "move-cancel" then
		if (sheet and sheet.owner == owner and sheet.generation == value)
			or (state.active and state.active.phase == "waiting" and state.active.generation == value) then
			R.cancel(value)
		end
	elseif act == "move-stop-run" then
		local generation, id = string.match(value or "", "^([^:]+):(.+)$")
		if sheet and sheet.owner == owner and generation == sheet.generation then
			for _, m in sheet.manual or {} do
				if m.kind == "run-stop" and m.run == id then R.stop_run(generation, id); break end
			end
		end
	elseif act == "move-confirm" or act == "move-wait" then
		local generation, digest = string.match(value or "", "^([^:]+):(.+)$")
		if sheet and sheet.owner == owner and generation == sheet.generation and digest then
			V.costs(ctx)
			if act == "move-confirm" then R.confirm(digest, generation) else R.wait(digest, generation) end
		end
	end
end

return V