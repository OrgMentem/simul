--!nonstrict
local U = require("./view_ui")
local S = require("./spheres")
local Store = require("./spheres_file")
local canon = S.place_key
local Info = require("./info")
local R = require("./folder_move")
local Requests = require("./move_requests")
local require = require("./once")(function(path: string): any return (require(path)) end)
local V = { run = R }
local views = setmetatable({}, { __mode = "k" })
local pages = setmetatable({}, { __mode = "k" })
local git_roots, git_sample = {}, -1
local root_facts = { home = "", markers = {} }
local paths, path_batch, path_revision = Store.path_cache(), {}, 0
local move_folds = setmetatable({}, { __mode = "k" })

local function bound_action(op, record, detail, parked)
	local id, generation = Requests.identity(record)
	if not id then return nil end
	-- Older parked cards omit the generation but name the native revision.
	local binding = if parked and not record.generation and record.revision then "@" .. record.revision else generation
	return op .. "=" .. id .. ":" .. binding .. (if detail then ":" .. detail else "")
end

local function action_target(value)
	local id, binding, detail = string.match(value or "", "^([^:]+):([^:]+):?(.*)$")
	local revision = binding and tonumber(binding:match("^@(%d+)$"))
	return id, if revision then nil else binding, detail, revision
end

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
	if not owner then return nil end
	local sheet = R.state(nil, owner).sheet
	return if sheet and sheet.owner == owner then sheet else nil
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

local function parked_target(r)
	if not r or not r.disk then return nil end
	local cwd = if r.disk.outcome == "success" then r.to else r.from
	if r.phase == "rollback-blocked" or r.phase == "resume-blocked" then return cwd end
	if r.phase == "finished" then
		for _, row in r.failed or {} do if row.kind == "resume" then return cwd end end
	end
end

local no_parked = {}
local function parked_records(state)
	local active = state.active
	local out = if parked_target(active) then { active } else nil
	for _, r in state.records or no_parked do
		if r.phase ~= "finished" or (active and active.id == r.id) or not parked_target(r) then continue end
		out = out or {}
		table.insert(out, r)
	end
	return out or no_parked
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
	local signature
	if visible or (state.rejected and #state.rejected > 0) then
		signature = tern.json.encode(state)
	else
		local parked = parked_records(state)
		if #parked > 0 then
			local rows = {}
			for _, r in parked do
				table.insert(rows, { id = r.id, revision = r.revision, phase = r.phase, failed = r.failed,
					resume = r.disk.resume, queued = r.queued, offline = r.offline })
			end
			signature = tern.json.encode(rows)
		end
	end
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
	"The search looks in ~/.config, ~/Library/LaunchAgents, Syncthing's and Obsidian's settings, ~/.local/share/chezmoi, the active omp agent folder, ~/bin, your dotfiles and crontab, and your other projects' manifests, remotes and links. Each place gets a share of the time, and the folder itself comes last.",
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
		table.insert(warnings, { id = "unreadable", text = "The search could not read " .. items, heading = "Could not read", paths = unreadable })
	end
	local function stopped(id, prefix, heading, paths)
		if #paths == 0 then return end
		local more = if #paths > 1 then " and " .. (#paths - 1) .. " more" else ""
		table.insert(warnings, { id = id, text = prefix .. short(paths[1]) .. more, heading = heading, paths = paths })
	end
	stopped("timed-out", "The search did not finish ", "Ran out of time", timed_out)
	stopped("chezmoi-probe", "The search could not check whether chezmoi manages ", "chezmoi probe did not finish", chezmoi)
	if searched.incomplete then
		local listed, other = {}, {}
		for _, paths in { unreadable, timed_out, chezmoi } do
			for _, path in paths do listed[path] = true end
		end
		for _, path in searched.incomplete do
			if not listed[path] then table.insert(other, path) end
		end
		stopped("incomplete", "The search could not check ", "Other search failures", other)
	end
	if #warnings == 0 then warnings[1] = { id = "incomplete", text = "The search did not finish" } end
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
	return Info.mark(ui, id, "Where the search looked", text, { align = "end" })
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
-- The second result: false while the files of an ovnfs checkout are not read
-- yet (lib/mount_fs.luau): a draw asks this, and the mount can stand still.
local function redraw() path_revision += 1 end

local function git_root(path, counterpart)
	if not tern then return nil, true end
	local fs = require("./mount_fs").of(tern)
	local sample = math.floor(tern.now() / 1500)
	if sample ~= git_sample then table.clear(git_roots); git_sample = sample end
	local cached = git_roots[path]
	if cached and cached.counterpart == counterpart then return cached.root, true end
	local misses = fs.misses
	local facts = S.project_facts(path, counterpart, fs, root_facts)
	local root = facts.project_keys[2] or facts.project_keys[1]
	if root == path then
		local ok, exists = pcall(fs.exists, root .. "/.git")
		if not ok or not exists then root = nil end
	end
	if fs.misses ~= misses then
		fs.wait(redraw)
		return nil, false
	end
	git_roots[path] = { counterpart = counterpart, root = root }
	return root, true
end

-- Nil also for a folder in a checkout that is not read yet: no page binds to
-- a guess, and no move is offered from it.
function V.root(reg, cwd, counterpart)
	local path = S.norm(cwd, if reg then reg.home else "")
	if not path then return nil end
	local root, known = git_root(path, counterpart)
	if root or not known then return root end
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
	-- A draw asks this, so not the disk itself: without an answer it offers nothing yet.
	local fs = if tern then require("./mount_fs").of(tern) else nil
	local misses = fs and fs.misses
	local offer = R.offer(target, fs)
	if fs and fs.misses ~= misses then
		fs.wait(redraw)
		return nil
	end
	return offer
end

local function known_projects(ctx, reg)
	if not (ctx.raw_list or ctx.list) then return {}, {} end
	local Model = require("./model")
	local out, rows, seen = {}, {}, {}
	for _, project in Model.projects(ctx.raw_list or ctx.list, ctx.now, ctx.raw_repo_projects or ctx.repo_projects) do
		-- A plan needs every project: for a checkout that is not read yet, its own folder.
		local cwd = V.project_root(reg, project, project.cwd)
		if not cwd and project.cwd and tern then
			local _, checkout = require("./mount_fs").of(tern).checkout(canon(project.cwd))
			cwd = checkout or canon(project.cwd)
		end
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
	if not list then R.set_costs({}); return {} end
	local Cold = require("./cold")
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
			local f = Cold.facts(copy, ctx.now, catalog)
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
	if c.kind == "omp_mv" then return "omp sessions and history", "omp mv"
	elseif c.kind == "worktree" then return c.path, "git worktree repair"
	elseif c.kind == "remote" then return c.repo, "git remote"
	elseif c.kind == "provider" then return c.file, c.label
	end
	return c.file or c.path or c.target or c.id, c.tool or "Simul"
end

local function loss(fix, label, action)
	return { label = label, action = action, kind = fix }
end

local function fix_agent(label, path, brief)
	return { kind = "move-agent", label = label, at = path, brief = brief }
end

local MANUAL_TOOLS = { venv = "Python", uv_tool = "uv tool", cmake = "CMake", poetry = "Poetry", pipenv = "Pipenv",
	docker = "Docker", git_pointer = "Git", remote_config = "Git" }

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
	for i, f in fixes do
		f.action = bound_action("page-mv-fix", r, id .. ":" .. i, f.kind == "retry" or f.kind == "recover")
		if r.queued and (((f.kind == "retry" or f.kind == "resume") and r.queued[f.target]) or (f.kind == "recover" and r.queued["recover-open"])) then
			f.action, f.pending = nil, true
			local wait = if r.offline then "Finishes when a desktop window opens" else "Queued"
			sub = if sub then sub .. "\n" .. wait else wait
		end
	end
	table.insert(out, { id = r.id .. ":" .. id, revision = r.revision, icon = icon, text = text, sub = sub, fixes = fixes, command = command })
end

local function add_resume_check(out, r, f)
	add_check(out, r, "failed:" .. f.id, "warn", f.label or "Agent is stopped", f.why,
		{{ kind = "resume", label = "Check again", target = f.id }})
end

local function hold_text(label, why)
	return label .. " holds the move: " .. why
end

local function release_failure(id)
	return string.match(id, "^release:(.+)$")
end

local function add_release_checks(r, out)
	if r.phase ~= "finished" and r.phase ~= "unknown" and r.phase ~= "rollback-blocked" and r.phase ~= "resume-blocked" and r.outcome ~= "unknown" then return end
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
		add_check(out, r, "failed:" .. f.id, "x-circle", (r.controller or "Simul") .. " could not confirm that " .. (label or provider) .. " released its hold",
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
		local recovery = r.disk and r.disk.recovery
		local marker = (r.disk and r.disk.marker) or r.marker
		add("unknown", "warn", (r.controller or "Simul") .. " could not verify the folder move",
			if recovery then r.error or recovery.reason else from .. " → " .. to .. (if marker then " · " .. short(marker) else ""),
			if recovery then {{ kind = "recover", label = "Recover" }} else {})
		return
	end
	for _, f in r.failed or {} do
		if release_failure(f.id) then continue end
		if f.kind == "resume" then add_resume_check(out, r, f); continue end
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
				fix_agent("Fix with agent", at, "I moved " .. from .. " to " .. to .. " with `omp mv`, and " .. (r.controller or "Simul") .. " changed " .. table.concat(done, ", ")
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

function V.checks(reg, cwd, project, ui, records)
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
	for _, r in records or R.state().records do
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
			if r.phase == "finished" and ((outcome == "success" and to_here) or (outcome == "refused" and from_here)) then
				for _, f in r.failed or {} do if f.kind == "resume" then add_resume_check(out, r, f) end end
			end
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
				fixes = { loss("cancel", "Stop the move", bound_action("move-cancel", r)) } })
			locked = true
		elseif r.phase == "rollback-blocked" then
			if bound then bound.preview = nil end
			add_check(out, r, "rollback", "warn", "Restore folder links", short(r.disk.rollback.path), {{ kind = "recover", label = "Review" }})
			locked = true
		elseif r.phase == "resume-blocked" then
			if bound then bound.preview = nil end
			local resume = r.disk and r.disk.resume
			local reasons = if type(resume) == "table" then resume.reasons else nil
			if not reasons or #reasons == 0 then
				add_check(out, r, "resume", "warn", "Agents are stopped", nil, {{ kind = "recover", label = "Check again" }})
			else
				if outcome == "success" then followups(r, out, short, ui) end
				for _, reason in reasons do
					if release_failure(reason.id) or (outcome == "success" and reason.id == "spheres") then continue end
					add_check(out, r, "resume:" .. reason.id, "warn", "Agents are stopped", reason.why, {{ kind = "recover", label = "Check again" }})
				end
			end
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
					if f.kind == "resume" then add_resume_check(out, r, f); continue end
					table.insert(out, { id = "recover-" .. r.id .. ":" .. f.id, icon = "warn",
						text = if f.kind == "recovery" and f.file then f.file else (r.controller or "Simul") .. " could not restore " .. (f.file or f.id),
						sub = f.why, fixes = {} })
				end
			end
		elseif r.phase == "stopping" or r.phase == "moving" or r.phase == "resuming" then
			if bound then bound.preview = nil end
			table.insert(out, { id = "folder", icon = "folder",
				text = "Its folder moves to " .. short(r.to),
				sub = if r.phase == "stopping" then (r.controller or "Simul") .. " stops its agents first"
					elseif r.phase == "resuming" then (r.controller or "Simul") .. " checks its agents and runs" else nil, fixes = {} })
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
	-- One folder moves at a time (`V.page_act`, lib/folder_move.luau).
	local other = R.state().active
	if other and other.from == offer.from then other = nil end
	local enabled = not offer.exists and #asking == 0 and other == nil
	if offer.exists then sub = to .. " already exists"
	elseif other then sub = "Finish or stop the move of " .. short(other.from) .. " first"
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
	local agent = fix_agent("Move folder with agent", offer.home)
	agent.offer = offer
	agent.action = "page-mv-agent=" .. offer.to
	table.insert(out, { id = "folder", text = "Its folder is outside the projects folder of " .. offer.sphere, sub = sub,
		fixes = { loss("open", label, if enabled then "page-mv-open=" .. offer.to else nil), agent } })
	return out, info
end

local function parked_fix(kind)
	return kind == "retry" or kind == "recover" or kind == "copy-release" or kind == "resume"
end

function V.parked_card(controller, shown, home, state)
	state = state or R.state()
	local rejected = state.rejected or {}
	local function notice(req)
		local name = req.project or req.id
		local label = if req.op == "retry" then (if req.label then "Retry " .. req.label else "Retry")
			elseif req.op == "rollback-retry" then "Restore folder links" elseif req.op == "retry-resume" then "Check again" else "Folder move"
		-- The rejected request keeps no paths for the words of a bare engine code (`code_words`); the review says them.
		local why = if type(req.reason) == "string" and string.match(req.reason, "^[a-z_]+$") then "The move cannot start now. Review it again" else req.reason
		return U.div("ar-mv-check", {
			U.div("ar-mv-parked-body", { U.text("ar-mv-parked-label", if name then name .. " · " .. label else label, "name"),
				U.text("ar-mv-parked-detail", why, "reason") }, "body"),
			U.button("dismiss", "Dismiss", "move-dismiss=" .. req.token),
		}, req.token)
	end
	local kids, shown_reason = {}, {}
	for _, r in parked_records(state) do
		local cwd = parked_target(r)
		if (r.controller or "Simul") ~= controller or (shown and canon(shown) == canon(cwd)) then continue end
		local name = r.project or string.match(cwd, "[^/]+$") or cwd
		local path = V.short(cwd, home or (tern and Store.home(tern.getenv)) or "")
		local first = #kids + 1
		for _, check in V.checks(nil, cwd, { name = name }, nil, { r }) do
			local actions, detail = {}, check.sub
			for i, fix in check.fixes do
				if not parked_fix(fix.kind) or (r.phase == "finished" and fix.kind ~= "resume") then continue end
				local value = fix.action and fix.action:match("^page%-mv%-fix=(.+)$")
				if value or fix.pending then table.insert(actions, U.button("f" .. i, fix.label, if value then "move-parked-fix=" .. value else nil)) end
				if fix.kind == "retry" or fix.kind == "resume" then
					for _, req in rejected do
						if req.id ~= r.id or req.change ~= fix.target then continue end
						shown_reason[req.token] = true
						if not detail or not detail:find(req.reason, 1, true) then detail = if detail then detail .. "\n" .. req.reason else req.reason end
						local lead = if fix.kind == "resume" then "Check failed" else "Retry failed"
						if not detail:find(lead, 1, true) then detail = lead .. " · " .. detail end
						table.insert(actions, U.button(req.token, "Dismiss", "move-dismiss=" .. req.token))
					end
				end
			end
			if #actions > 0 then
				table.insert(kids, U.div("ar-mv-check", {
					U.div("ar-mv-parked-body", { U.text("ar-mv-parked-label", check.text, "name"),
						if detail then U.text("ar-mv-parked-detail", detail, "detail") else nil }, "body"),
					U.div("ar-mv-parked-actions", actions, "actions"),
				}, check.id))
			end
		end
		if #kids >= first then
			table.insert(kids, first, U.div("ar-mv-parked-head", {
				U.text("ar-mv-parked-name", name, "name"),
				U.el("span", { class = "ar-mv-parked-path", title = cwd, text = path, key = "path" }),
			}, "project-" .. r.id))
		end
	end
	for _, req in rejected do if not shown_reason[req.token] then table.insert(kids, notice(req)) end end
	if #kids == 0 then return nil end
	return U.div("ar-mv-parked", kids, "parked-move")
end

function V.page_act(ctx, reg, cwd, project, act, value, open_new, owner, parked)
	if not cwd then return end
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
	local id, generation, detail, revision = action_target(value)
	local action = act .. "=" .. (value or "")
	for _, check in V.checks(reg, cwd, project, nil, if parked then { parked } else nil) do
		for _, fix in check.fixes do
			if fix.action ~= action then
				-- The card may load its generation after drawing the tap.
				if not revision or revision ~= check.revision or not fix.action or act ~= "page-mv-fix"
					or (fix.kind ~= "retry" and fix.kind ~= "recover") then continue end
				local actual, _, suffix = action_target(fix.action:match("^page%-mv%-fix=(.+)$"))
				if id ~= actual or detail ~= suffix then continue end
			end
			if parked and not parked_fix(fix.kind) then return end
			if fix.kind == "move-agent" and fix.offer then
				local o, quote = fix.offer, require("./move_panes").shell_quote
				local projects = known_projects(ctx, reg)
				local scope = " --sphere " .. quote(o.sphere) .. " --projects-folder " .. quote(o.home)
				local plan = "printf '%s' " .. quote(tern.json.encode(tern.json.array(projects))) .. " | simul move plan --from " .. quote(o.from)
					.. " --to " .. quote(o.to) .. scope .. ' --projects - --json > "$plan"'
				local apply = 'simul move apply --plan "$plan" --exec-id "$id"' .. scope .. " --json"
				open_new(fix.at, "Review this folder move. Save the plan in a private temporary file:\n\nplan=$(mktemp)\n" .. plan
					.. "\n\nStop if the plan refuses the move. Show me the changes and unchecked paths. List any other references you find."
					.. " Keep the plan and wait for my go-ahead. After approval, set id to a fresh UUID and run:\n\n" .. apply
					.. "\n\nReport the result. Ask before making any further changes.")
			elseif fix.kind == "move-agent" then open_new(fix.at, fix.brief)
			elseif fix.kind == "copy-release" then return fix.text, check.id
			elseif fix.kind == "recover" then R.open_recovery(id, generation, owner, revision)
			elseif fix.kind == "resume" then R.retry_resume(id, generation, fix.target)
			elseif fix.kind == "retry" then R.retry(id, generation, fix.target, revision)
			elseif fix.kind == "mark" then R.mark_done(id, generation, fix.target) end
			return
		end
	end
end

local function heading(key, text) return U.text("ar-sheet-group ar-mv-heading", text, key) end
local function bytes(n)
	for _, unit in { { 1e9, "GB" }, { 1e6, "MB" }, { 1e3, "KB" } } do
		if n >= unit[1] then return string.format("%.3g %s", n / unit[1], unit[2]) end
	end
	return n .. " B"
end

local function sync_consequence(sync)
	local whom = if sync.devices == nil then "your other devices" else U.plural(sync.devices, "other device", "other devices")
	return if sync["end"] == "into" then (if sync.size then bytes(sync.size) else "The whole project") .. " goes to " .. whom
		.. (if (sync.generated or 0) > 0 and #(sync.generated_names or {}) > 0 then ", " .. bytes(sync.generated) .. " of it " .. table.concat(sync.generated_names, " and ") else "")
		else "It leaves the synced folder, so " .. whom .. (if sync.devices == 1 then " removes its copy" else " remove their copy")
end

-- The words for a refusal code of the move engine (spheres/src/move `endpoints`,
-- plan and journal), or nil for a text that has words already.
local function code_words(r, code, short)
	local parent = string.match(r.to, "^(.*)/[^/]*$")
	local at = r.plan and r.plan.refuse_at
	return if code == "exists" then short(r.to) .. " already exists"
		elseif code == "no_parent" and parent then "There is no folder at " .. short(parent) .. ". Make it, then open the move again"
		elseif code == "cross_fs" and parent then short(parent) .. " is on another disk. The move works only within one disk"
		elseif code == "not_dir" then short(r.from) .. " is not a folder now"
		elseif code == "symlink" then "A link stands at " .. short(r.from) .. " or " .. short(r.to) .. ". The move takes only real folders"
		elseif code == "same" then "The folder is already at " .. short(r.to)
		elseif code == "inside" then short(r.to) .. " is inside the folder that would move"
		elseif code == "never_launched" then "The move did not start. The folder is still at " .. short(r.from)
		elseif code == "stale_destination" then "The spheres file changed after the check. Review the move again"
		elseif code == "kit_adoption" then "Finish the bundle move to Kit before moving this folder"
		elseif code == "changes_incomplete" then (r.controller or "Simul") .. " could not check every link and worktree"
			.. (if type(at) == "string" then " in " .. short(at) else "") .. ", so it cannot move the folder"
		else nil
end

local function refusal_reason(r, refusal, short)
	if refusal == "provider" then
		local at = r.plan.refuse_at
		-- Older plans have no path here. A provider's own hold already has a row.
		if not at then
			for _, p in r.plan.providers or {} do if type(p.refuse) == "string" then return nil end end
		end
		local collision
		for _, row in r.plan.manual or {} do
			if row.kind ~= "provider_collision" or (at and row.file ~= at) then continue end
			if collision then return "Kit cannot move this folder until the tools stop trying to change the same files" end
			collision = row
		end
		if collision then return collision.why .. ": " .. short(collision.file) .. ". Kit must update it for the move" end
		return nil
	end
	if not (refusal or r.error) then return nil end
	return if refusal then code_words(r, refusal, short) or (r.controller or "Simul") .. " cannot move this folder: " .. refusal
		else code_words(r, r.error, short) or r.error
end

-- Keep the title and the foot still while the coordinator replaces the checks
-- with the plan. Build the details of a fold only while it is open.
local function grouped_row(key, label, tail, sub, style)
	return U.div("ar-mv-item" .. (if style then " " .. style else ""), {
		U.div("ar-mv-copy ar-mv-label", {
			if type(label) == "string" then U.text("", label, "label") else label,
			if sub then U.text("ar-mv-sub", sub, "why") else nil,
		}, "text"),
		tail,
	}, key)
end

local function path_text(path)
	return U.text("ar-mv-path", path, "path")
end

local function path_phrase(before, path, after)
	return U.el("span", { key = "phrase" }, {
		U.text("", before, "before"), path_text(path), if after then U.text("", after, "after") else nil,
	})
end

local function grouped_tail(text)
	return U.text("ar-mv-sub ar-mv-tag", text, "tail")
end

local function grouped_fold(r, folds, id, label, items, render, remains)
	local open = folds and folds[id] == true
	local button = U.el("button", {
		key = "toggle", class = "ar-mv-item ar-mv-fold" .. (if id == "inside" then " ar-mv-sub" else ""),
		attrs = { ["aria-expanded"] = tostring(open) },
		actions = { click = bound_action("move-fold", r, id) },
	}, { U.text("ar-mv-label", label, "label"), U.icon(if open then "chev-up" else "chev") })
	if not open then return U.div("ar-mv-fold-group", { button }, id) end
	local rows = {}
	for i, item in items do rows[i] = render(i, item) end
	if remains and remains > 0 then
		table.insert(rows, U.text("ar-mv-sub", remains .. " more not listed", "more"))
	end
	return U.div("ar-mv-fold-group", { button, U.div("ar-mv-fold-body", rows, "rows") }, id)
end

local function checked_row(id, label, step, error_text)
	return grouped_row(id, label, if step ~= "done" and not error_text then U.wait_spinner("Check in progress") else nil)
end

local function grouped_changes(r, short, folds, out)
	local plan = r.plan
	table.insert(out, heading("changes", (r.controller or "Simul") .. " changes"))
	if not plan then
		local steps = r.steps or {}
		local providers = steps.providers
		local names = providers and providers.names
		table.insert(out, grouped_row("omp", "omp history"))
		table.insert(out, checked_row("link", "Links and worktrees", steps.links, r.error))
		-- The CLI names the providers it asks; with none named, there is no row to wait on.
		if names and #names > 0 then
			table.insert(out, checked_row("providers", table.concat(names, " · "), providers.state, r.error))
		end
		return
	end

	local groups = { link = {}, worktree = {}, remote = {} }
	local providers = {}
	for _, p in plan.providers or {} do if p.holds then providers[p.id] = p end end
	local provider_rows = {}
	for i, c in plan.changes or {} do
		local group = groups[c.kind]
		if c.kind == "link" and type(c.notice) == "string" and c.notice ~= "" then
			-- A change to the link text needs review, even when the link list is closed.
			table.insert(out, grouped_row("link-notice-" .. i, path_text(short(c.path)), nil, c.notice))
		elseif group then
			table.insert(group, (change(c)))
		elseif c.kind == "omp_mv" then
			table.insert(out, grouped_row("omp", "omp history"))
		elseif c.kind == "spheres_file" then
			table.insert(out, grouped_row("spheres", path_text("spheres.json")))
		elseif c.kind == "provider" then
			local p = providers[c.provider]
			table.insert(provider_rows, grouped_row("p-" .. i, path_text((c.file:match("/%.config/(.+)$") or short(c.file))),
				if p then grouped_tail(p.label .. " holds its runs") else nil))
			providers[c.provider] = nil
		else
			local file = change(c)
			table.insert(out, grouped_row("c-" .. i, path_text(short(file))))
		end
	end
	local function render_path(i, path)
		return grouped_row("p-" .. i, path_text(short(path)))
	end
	for _, kind in { "link", "worktree", "remote" } do
		local items = groups[kind]
		if #items > 0 then
			table.insert(out, grouped_fold(r, folds, kind, U.plural(#items, kind, kind .. "s"), items, render_path))
		end
	end
	for _, p in provider_rows do table.insert(out, p) end
	-- A provider can hold its runs without changing a file.
	for i, p in plan.providers or {} do
		if providers[p.id] then table.insert(out, grouped_row("hold-runs-" .. i, p.label .. " holds its runs")) end
	end
end

local function grouped_followups(r, short, folds, out, warnings)
	local plan = r.plan
	if not plan then
		table.insert(out, checked_row("search", path_phrase("Files that name ", short(r.from)), r.steps and r.steps.search, r.error))
		return 0
	end
	local manual, found = plan.manual or {}, plan.found or {}
	for _, warning in warnings or {} do
		local paths = warning.paths
		local timed_out = warning.id == "timed-out"
		local prefix = if timed_out then "Not searched in time" else warning.heading
		local label = if paths then path_phrase(prefix .. ": ", short(paths[1]), if #paths > 1 then " and " .. (#paths - 1) .. " more" else nil)
			else warning.text
		local longer
		if timed_out and (r.longer or (r.search_ms or 3000) < 15000) then
			longer = U.button("longer", "Search longer", if r.longer then nil else bound_action("move-search-longer", r), {
				class = "ar-mv-longer" .. (if r.longer then " is-busy" else ""),
			})
			table.insert(longer.c, 1, U.icon("search"))
		end
		table.insert(out, grouped_row(warning.id, label, longer, nil, "ar-mv-sub"))
	end
	for i, m in manual do
		-- A mandatory repair blocks Move; it cannot wait until after the move.
		if plan.refuse == "provider" and m.kind == "provider_collision" and m.file == plan.refuse_at then continue end
		local file, tool = manual_label(m, r.from, short)
		local label = if m.kind == "chezmoi" or not m.todo then path_text(file)
			elseif m.provider and m.file and m.kind ~= "provider_unavailable" then path_phrase(m.todo .. " · ", file)
			else m.todo
		table.insert(out, grouped_row("m-" .. i, label, if tool then grouped_tail(tool) else nil, m.why))
	end
	local stop_runs = 0
	for i, m in r.manual or {} do
		if m.kind ~= "run-stop" then continue end
		stop_runs += 1
		local cwd, from = canon(m.file), canon(r.from)
		local path = if cwd and S.under(cwd, from) then r.to .. string.sub(cwd, #from + 1) else r.to
		table.insert(out, grouped_row("stop-run-" .. i, m.todo,
			if r.controller ~= "Spheres" then U.button("stop", "Stop", bound_action("move-stop-run", r, m.run), { title = m.todo }) else nil,
			"Start it again in " .. short(path)))
	end
	local shells = #(r.shells or {})
	if shells > 0 then
		table.insert(out, grouped_row("shells", path_phrase("Run ", "cd -- " .. short(r.to), " in " .. U.plural(shells, "shell", "shells"))))
	end
	local function file_row(i, f)
		return grouped_row("f-" .. i, path_text(short(f.file)), grouped_tail(U.plural(f.lines, "line", "lines")))
	end
	if #found <= 5 then
		for i, f in found do table.insert(out, file_row(i, f)) end
	else
		table.insert(out, grouped_fold(r, folds, "found", U.plural(#found, "file", "files"), found, file_row))
	end
	local inside = plan.inside
	if inside and inside.count > 0 then
		local phrase = U.plural(inside.count, "file", "files") .. " inside " .. (r.from:match("[^/]+$") or short(r.from))
			.. (if inside.count == 1 then " names" else " name") .. " the old path"
		local files = inside.files or {}
		if #files > 0 then
			table.insert(out, grouped_fold(r, folds, "inside", phrase, files, file_row, inside.count - #files))
		else
			table.insert(out, grouped_row("inside", phrase, nil, nil, "ar-mv-sub"))
		end
	elseif #manual + #found + shells + stop_runs == 0 and not warnings then
		table.insert(out, grouped_row("empty", "Nothing else names the folder in the places the search covers.", nil, nil, "ar-mv-sub"))
	end
	return stop_runs
end

-- A centred card on every client; Tern draws it on the phone as a bottom
-- sheet (`.ph`, move.css). `foot` nil: no foot (a tap outside, esc and the phone's pull run `cancel`).
local function move_panel(ctx, title, route, cancel, body, foot, variant)
	local panel = U.node("overlay", {
		key = "sheet", role = "ar.move-folder", head = title, meta = route, icon = "folder-open",
		modal = true, actions = { outside = cancel }, anchor = "center", size = "sm", foot = if foot then "layer.scrim.sheet.foot" else nil,
	}, { U.div("ar-sheet-b ar-mv-body", body, "body"), foot })
	local class = "ar-sheet-layer is-move-folder"
	if variant then class ..= " " .. variant end
	return U.node("col", nil, { U.div(class, { panel }, "scrim") })
end

local function recovery_sheet(ctx, r, short)
	local e = r.recovery
	local keep = e.choice == "keep-old"
	local body = { grouped_row("result", e.reason, nil, if e.expected > 0 then
		e.matched .. " of " .. U.plural(e.expected, "old session", "old sessions") .. " match at the new path" else nil) }
	for _, side in { "old", "new" } do
		local group = e[side]
		table.insert(body, heading(side, if side == "old" then "Old session folders" else "New session folders"))
		if #group.folders == 0 then
			table.insert(body, grouped_row(side .. "-none", path_text(short(group.path)), nil,
				if e.readable then "No session folder found" else "Could not verify this folder"))
		end
		for i, folder in group.folders do
			local now = folder.old + folder.new + folder.unchecked
			local kinds = {}
			if folder.old > 0 then table.insert(kinds, folder.old .. " with the old path") end
			if folder.new > 0 then table.insert(kinds, folder.new .. " with the new path") end
			if folder.unchecked > 0 then table.insert(kinds, folder.unchecked .. " unverified") end
			if not folder.readable then table.insert(kinds, "Folder check incomplete") end
			table.insert(body, grouped_row(side .. "-" .. i, path_text(short(folder.path)), nil,
				(if e.snapshot then folder.before .. " before · " else "") .. now .. " now"
					.. (if #kinds > 0 then " · " .. table.concat(kinds, ", ") else "")))
		end
	end
	local cancel = bound_action("move-cancel", r)
	-- No Cancel or Close: a tap outside, esc and the phone's pull run `cancel`.
	local foot = nil
	if e.confirmation then
		foot = U.div("ar-sheet-f", {
			U.text("ar-mv-sub ar-mv-recovery-note", if keep
				then "Resume stopped agents at the old path without moving session files."
				else "Continue the repairs without moving session files.", "consequence"),
			U.button("go", if keep then "Keep old folder" else "Confirm recovery",
				bound_action("move-confirm", r, e.confirmation),
				{ class = "is-primary" }),
		}, "foot")
	end
	if r.error and r.error ~= e.reason then
		foot = U.div("ar-mv-footer", { U.text("ar-mv-problem", r.error, "error"), foot }, "foot")
	end
	return move_panel(ctx, "Recover folder move", short(r.from) .. " → " .. short(r.to), cancel, body, foot, "is-mv-recover is-mv-evidence")
end

function V.sheet(ctx, home, owner)
	local r = V.owned_sheet(owner)
	if not r then return nil end
	local short = shortener(home())
	if r.rollback then
		local cancel = bound_action("move-cancel", r)
		local path, why = r.rollback.path, r.rollback.why
		if why == "The Kit move bridge changed: " .. path then why = "The link changed" end
		local body = { grouped_row("conflict", path_text(short(path)), nil, why) }
		if r.rollback.target then
			table.insert(body, heading("original", "Original target"))
			table.insert(body, grouped_row("target", path_text(r.rollback.target)))
		else
			table.insert(body, U.text("ar-mv-sub", "Repair the link, then retry.", "repair"))
		end
		if r.error then table.insert(body, U.text("ar-mv-problem", r.error, "error")) end
		local pending = r.queued and r.queued["rollback-retry"]
		if pending then table.insert(body, U.text("ar-mv-sub", if r.offline then "Finishes when a desktop window opens" else "Queued", "pending")) end
		local foot = U.div("ar-sheet-f", {
			U.button("go", "Retry", if pending then nil else bound_action("move-confirm", r), { class = "is-primary" }) }, "foot")
		return move_panel(ctx, "Restore folder links", "Still at " .. short(r.from), cancel, body, foot, "is-mv-recover")
	end
	if r.recovery then return recovery_sheet(ctx, r, short) end
	local standalone = r.controller == "Spheres"
	local body, problems = {}, {}
	local plan, list = r.plan, r.agents or {}
	local _, working, asking = agents(list)
	local wait = #working > 0 and #asking == 0
	local toggles = move_folds[ctx.ui]
	local id, generation = Requests.identity(r)
	local folds = toggles and toggles.id == id and toggles.generation == generation and toggles or nil
	table.insert(body, grouped_row("controller", "Controller: " .. (r.controller or "Simul")))
	if standalone then
		table.insert(body, grouped_row("from", path_phrase("From ", short(r.from))))
		table.insert(body, grouped_row("to", path_phrase("To ", short(r.to))))
		table.insert(body, grouped_row("limits", "Shells stay open. Spheres cannot stop runs or omp outside Tern.", nil,
			"Stop work it cannot control before moving.", "ar-mv-sub"))
		if r.maintenance then
			table.insert(body, grouped_row("maintenance", "Maintenance move", nil,
				"Stop the listed work. Do not start work in either folder until the move ends. Check again before you move."))
		end
	end
	for i, sync in plan and plan.sync or {} do
		table.insert(body, grouped_row("sync-" .. i, path_phrase(sync.service .. " syncs ", short(sync.root)), nil,
			sync_consequence(sync), "ar-mv-sync"))
	end
	if #list > 0 then
		local chips = {}
		for i, a in list do
			local clean = (a.title or "Agent"):gsub("^[^%w]+", "")
			local tag = clean:match("^(%u[%u%d_%-]*):")
			if not tag then tag = if (utf8.len(clean) or #clean) <= 22 then clean else clean:sub(1, (utf8.offset(clean, 22) or 22) - 1) .. "…" end
			local cost = if type(a.cost) == "table" then a.cost.text else a.cost
			local why = if type(a.cost) == "table" then a.cost.why else a.why
			local state = if a.state == "working" then "Working" elseif a.state == "waiting_input" then "Needs an answer" else nil
			local tail = if state and cost then state .. " · " .. cost else state or cost
			chips[i] = U.el("div", { class = "ar-mv-chip", key = "a-" .. i, title = if why then clean .. " — " .. why else clean }, {
				if a.state == "working" then U.agent_spinner()
					else U.el("span", { class = "ar-lamp is-" .. (if a.state == "waiting_input" then "needs" else a.state) }),
				U.text("", tag, "tag"),
				if tail then U.text("ar-mv-sub", tail, "tail") else nil,
			})
		end
		table.insert(body, U.div("ar-mv-agents", {
			U.div("ar-mv-chips", chips, "chips"),
			Info.mark(ctx.ui, "move-agents", "What happens to these agents", {
				if standalone then "Spheres resumes the same sessions at the new path without sending a prompt."
					else "Each resumes in its pane and learns the new path at your next prompt; its jobs stop.",
			}),
		}, "agents"))
	end
	grouped_changes(r, short, folds, body)
	local searched = plan and plan.searched
	local warnings = search_warnings(searched, short)
	local skipped = searched and searched.skipped
	table.insert(body, U.div("ar-mv-group-head", {
		heading("label", "You change after"),
		if warnings or (skipped and #skipped > 0) then search_info(ctx.ui, "move-searched", warnings, short, skipped) else nil,
	}, "left"))
	local stop_runs = grouped_followups(r, short, folds, body, warnings)

	local refusal = if plan and type(plan.refuse) == "string" then plan.refuse else nil
	local message = if refusal == "provider" and r.message == refusal then nil else code_words(r, r.message, short) or r.message
	for i, p in plan and plan.providers or {} do
		if type(p.refuse) ~= "string" then continue end
		local text = hold_text(p.label, p.refuse)
		table.insert(problems, U.text("ar-mv-problem", text, "hold-" .. i))
		if message == text then message = nil end
	end
	if #asking > 0 then table.insert(problems, U.text("ar-mv-problem", "Answer first: " .. names(asking), "asking")) end
	local failure = refusal_reason(r, refusal, short)
	if message and message ~= failure then table.insert(problems, U.text("ar-mv-problem", message, "message")) end
	if failure then table.insert(problems, U.text("ar-mv-problem", failure, "error")) end
	local cancel = bound_action("move-cancel", r)
	local go = if plan and r.digest and not r.longer and not r.error and not refusal and #asking == 0 and stop_runs == 0
		then bound_action(if wait then "move-wait" else "move-confirm", r, r.digest) else nil
	local controls = {}
	local adoption = plan and plan.adoption
	if adoption then
		table.insert(controls, U.button("kit-done", if adoption.phase == "undoing" then "Finish Undo" elseif adoption.remaining then "Continue checks" else "Keep",
			if r.adoption_busy then nil else bound_action("move-kit-done", r, adoption.id)))
		if adoption.phase ~= "undoing" then
			table.insert(controls, U.button("kit-undo", "Undo", if r.adoption_busy then nil else bound_action("move-kit-undo", r, adoption.id)))
		end
		if r.adoption_busy then table.insert(problems, U.wait_spinner(if r.adoption_busy == "undo" then "Putting back the bundle" else "Checking what omp loads")) end
	end
	if standalone and (r.error or stop_runs > 0) and (not refusal or refusal == "provider") then
		table.insert(controls, U.button("maintenance", if r.maintenance then "Check again" else "Maintenance move",
			bound_action("move-maintenance", r), { class = "ar-mv-maintenance" }))
	end
	local label = if wait then "Wait and move" elseif r.maintenance then "Move in maintenance" elseif #list > 0 then "Stop " .. #list .. " and move" else "Move"
	table.insert(controls, U.button("go", label, go, { class = "is-primary" .. (if go then "" else " is-off") }))
	local foot = U.div("ar-sheet-f", controls, "foot")
	if #problems > 0 then foot = U.div("ar-mv-footer", { U.div("ar-mv-problems", problems, "problems"), foot }, "foot") end
	local name = if r.project and r.project ~= "" then r.project else r.from:match("[^/]+$") or short(r.from)
	local from_parent, to_parent = parent(r.from), parent(r.to)
	local route = short(if from_parent and from_parent ~= "" then from_parent else "/")
		.. " → " .. short(if to_parent and to_parent ~= "" then to_parent else "/")
	return move_panel(ctx, "Move " .. name, route, cancel, body, foot)
end

function V.act(ctx: any, act: string, value: string?, owner: string)
	if act == "move-dismiss" and value then return R.dismiss_request(value) end
	local state = R.state()
	local id, generation, detail, revision = action_target(value)
	local target = { id = id, generation = generation, revision = revision }
	if act == "move-parked-fix" then
		for _, r in parked_records(state) do
			if Requests.matches(r, target) then
				return V.page_act(ctx, nil, parked_target(r), { name = r.project }, "page-mv-fix", value, nil, owner, r)
			end
		end
		return
	end
	local sheet, active = state.sheet, state.active
	local owns_sheet = Requests.matches(sheet, target) and sheet.owner == owner
	if act == "move-cancel" then
		if owns_sheet or (active and active.phase == "waiting" and Requests.matches(active, target)) then R.cancel(generation) end
		return
	end
	if not owns_sheet then return end
	if act == "move-search-longer" then
		R.search_longer(id, generation)
	elseif act == "move-maintenance" then
		R.maintenance(id, generation)
	elseif act == "move-kit-done" or act == "move-kit-undo" then
		local adoption = sheet.plan and sheet.plan.adoption
		if adoption and adoption.id == detail and not sheet.adoption_busy then
			R.resolve_adoption(id, generation, detail, if act == "move-kit-undo" or adoption.phase == "undoing" then "undo" else "done")
		end
	elseif act == "move-fold" and detail:match("^%a+$") then
		local folds = move_folds[ctx.ui]
		if not folds or folds.id ~= id or folds.generation ~= generation then
			folds = { id = id, generation = generation }
			move_folds[ctx.ui] = folds
		end
		folds[detail] = not folds[detail]
	elseif act == "move-stop-run" then
		for _, m in sheet.manual or {} do
			if m.kind == "run-stop" and m.run == detail then R.stop_run(id, generation, detail); break end
		end
	elseif act == "move-confirm" or act == "move-wait" then
		if sheet.rollback then
			if act == "move-confirm" and detail == "" then R.retry_rollback(id, generation) end
		elseif sheet.recovery then
			if act == "move-confirm" and sheet.recovery.confirmation == detail then R.confirm_recovery(id, generation, detail) end
		elseif sheet.digest and sheet.digest == detail then
			V.costs(ctx)
			if act == "move-confirm" then R.confirm(id, generation, detail) else R.wait(id, generation, detail) end
		end
	end
end

-- A launch from the standalone card still uses the current roster's project
-- facts when Simul is present. The coordinator checks the placement again.
function V.open_at(ctx, reg, root, owner, project, inventory)
	local state = R.state()
	if state.active or state.sheet then return false, "Finish or cancel the current folder move first." end
	local offer = V.eligible(reg, root)
	if not offer then return false, "This checkout no longer offers a folder move." end
	offer.owner = owner
	offer.project = project or root:match("[^/]+$")
	if inventory then
		offer.controller, offer.projects, offer.project_rows, offer.aliases = "Spheres", {}, {}, {}
		for _, card in inventory do
			local folder = card.root
			for spelling, checkout in card.inventory.aliases or {} do
				if canon(checkout) == canon(root) and canon(spelling) ~= canon(root) then offer.aliases[spelling] = true end
			end
			table.insert(offer.projects, folder)
			table.insert(offer.project_rows, { cwd = folder, name = card.project.name, fixed = true })
		end
	else
		offer.projects, offer.project_rows = known_projects(ctx, reg)
	end
	V.costs(ctx)
	R.open(R.offer(offer))
	return true
end

function V.open_from_link(roster, ctx, root)
	local reg = require("./spheres_editor").view(ctx).reg
	local batch, seen = {}, {}
	local function add(path)
		if path and not seen[path] then seen[path] = true; table.insert(batch, path) end
	end
	add(root)
	for path in reg.placements do add(path) end
	for _, sphere in reg.spheres do add(S.projects_folder(sphere, reg.home)) end
	Store.refresh_paths(Store.io(), paths, batch, false, nil, nil, function()
		local _, rows = known_projects(ctx, reg)
		local name
		for _, row in rows do if canon(row.cwd) == canon(root) then name = row.name; break end end
		local ok, why = V.open_at(ctx, reg, root, V.owner(roster), name)
		if not ok then roster.cx:toast("error", why) end
		roster.cx:render()
	end)
end

local ROUTE = "tern-simul-move://"
local SHELL_ROUTE = "tern-spheres-move-shell://"
local function folder_link(scheme, path)
	return scheme .. (path:gsub("[^%w%-._~/]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function link_path(url, scheme)
	local path = url:sub(#scheme + 1):gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)
	return if path:sub(1, 1) == "/" and not path:find("%c") then path else nil
end

function V.shell_link(path) return folder_link(SHELL_ROUTE, path) end

function V.shell_route(link, cx)
	if link.url:sub(1, #SHELL_ROUTE) ~= SHELL_ROUTE then return nil end
	local path = link_path(link.url, SHELL_ROUTE)
	for _, r in R.state().records do
		if path and r.to == path and r.phase == "finished" and r.disk and r.disk.outcome == "success"
			and not R.fenced(path) and tern.fs.exists(path .. "/.") then
			local away = require("./move_panes").away(cx)
			if away then cx:toast("error", "Could not open a shell in this folder", away)
			elseif not cx.layout:new_tab({ cwd = path }, { focus = true }) then cx:toast("error", "Could not open a shell in this folder") end
			return { handled = true }
		end
	end
	cx:toast("error", "The new folder is unavailable or moving")
	return { handled = true }
end

function V.simul_link(root)
	return folder_link(ROUTE, root)
end

function V.simul_route(link, cx)
	if link.url:sub(1, #ROUTE) ~= ROUTE then return nil end
	local path = link_path(link.url, ROUTE)
	if not path then return { handled = true } end
	for _, pane in cx.session:panes() do
		if pane.block ~= "simul.roster" then continue end
		cx.layout:focus(pane.pane)
		cx.session:event(pane.pane, { ev = "action", id = "main.app", act = "move-checkout", value = path })
		return { handled = true }
	end
	local away = require("./move_panes").away(cx)
	if away then cx:toast("error", "Simul cannot open the folder move", away)
	elseif not cx:new_block("simul.roster", { "move-checkout", path }, "tab") then cx:toast("error", "Open the folder move in Simul") end
	return { handled = true }
end

return V