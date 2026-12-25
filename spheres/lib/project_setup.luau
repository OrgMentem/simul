--!nonstrict
local Editor = require("./v_spheres_edit")
local Kit = require("./kit_state")
local Model = require("./kit_model")
local J = require("./ojson")
local Spheres = require("./spheres")
local Store = require("./spheres_file")
local Text = require("./textedit")
local U = require("./view_ui")

local Setup = {}
local Mode = Editor.mode

function Setup.remember(kit, id, undo, save)
	local previous, operation, inverse = kit.recover_id, kit.recover_op, kit.undo
	kit.recover_id, kit.recover_op = id, if id then "apply" else nil
	if undo then kit.undo = { id = undo, op = "new-sphere" } end
	local ok, result = pcall(save)
	if ok and result ~= false then return true end
	kit.recover_id, kit.recover_op, kit.undo = previous, operation, inverse
	return false
end

local function durable(s, id, undo)
	if not s.record then return true end
	local ok, saved = pcall(s.record, id, undo)
	if ok and saved ~= false then return true end
	s.error = "Kit cannot save the journal reference"
	return false
end
-- An enrolled owner can write through Kit when the shell editor cannot.
-- Opening the composer grants nothing; only the CLI may issue an applicable plan.
function Setup.can_plan(view)
	return view and not view.link_issue and #view.reg.problems == 0
		and (view.writable or (view.reg.present and view.reg.owner == "hand"))
end

function Setup.open(options)
	options.phase = "folder"
	options.command = options.command or function(...) Kit.command(tern, ...) end
	return options
end

local function request(s, cmd, args, input, done)
	local ticket = {}
	s.pending, s.error = ticket, nil
	s.command(cmd, args, input, function(result, why)
		if s.pending ~= ticket or not s.active() then return end
		s.pending = nil
		done(result, why)
		s.render()
	end)
end

-- Compare two CLI results only when the draft changes. Keep an unapproved gain
-- visible across Adjust until a later draft closes that same list or item.
local function show(s, draft, previous)
	s.plan = draft
	if not draft then return end
	s.reviewed, s.name_conflict = draft, nil
	if not previous then s.gains, s.notice = nil, nil; return end
	local old, new, labels, seen = {}, {}, {}, {}
	local function entries(proposal, visit)
		for _, name in proposal.sphere.allow or {} do visit("list\0" .. name, name) end
		for _, pair in (proposal.summary and proposal.summary.active) or {} do visit(pair[1] .. "\0" .. pair[2], pair[1]) end
	end
	entries(previous.proposal, function(key) old[key] = true end)
	entries(draft.proposal, function(key, name)
		if old[key] and not (s.gains and s.gains[key]) then return end
		new[key] = true
		if not seen[name] then seen[name] = true; table.insert(labels, name) end
	end)
	local git = draft.proposal.gitGains or {}
	for _, member in draft.proposal.gains or {} do
		if not seen[member] then
			seen[member] = true
			local when = if draft.proposal.gitScope and not table.find(git, member) then " without Git" else ""
			table.insert(labels, member .. when)
		end
	end
	for _, member in git do
		if not seen[member] then table.insert(labels, member .. " with Git") end
	end
	s.gains = new
	s.notice = if #labels > 0 then "Now allowed: " .. table.concat(labels, " · ") else nil
end

local function pending_roots(view)
	if not view or not view.pending or not next(view.pending) then return nil end
	local roots = {}
	for _, row in J.get(view.reg.tree, "spheres").items do
		local name = J.get(row, "name")
		if view.pending[name] then table.insert(roots, { name = name, projects_folder = J.get(row, "projects_folder") }) end
	end
	return roots
end

local function review_view(s, seeds)
	local view = s.view and s.view()
	local unavailable = s.guard and s.guard(view)
	if unavailable then s.error = unavailable; return false end
	if seeds then s.seeds = pending_roots(view) end
	return true, view
end

local function folder_claimed(s, name)
	s.plan, s.folder_conflict, s.error = nil, name, "Folder belongs to " .. name
end

local function found_existing(s, view, folder, initial)
	local row = view and not view.link_issue and Spheres.find_projects_folder(view.reg.tree, folder, s.home)
	if not row then s.folder_conflict = nil; return false end
	local name = J.get(row, "name")
	if initial then s.finish(folder, name) else folder_claimed(s, name) end
	return true
end

local function keep_adjustments(s, view, missing)
	if not s.adjusted or not s.template or (not missing and (not view or Spheres.find(view.reg.tree, s.template))) then return false end
	s.plan, s.template_conflict, s.need_guess, s.error = nil, true, nil, "Template gone: " .. s.template
	return true
end

local function review_latest(s, seeds)
	if s.adjusted then Store.forget_text() end
	local ready, view = review_view(s, seeds)
	return ready and not found_existing(s, view, s.folder, false) and not keep_adjustments(s, view)
end

local guess
local function refresh_refusal(s, result)
	if not result then return false end
	if result.folderClaimedBy then
		folder_claimed(s, result.folderClaimedBy)
		return true
	end
	if result.nameClaimed then
		s.plan, s.name_conflict, s.error = nil, result.nameClaimed, "A sphere has the name " .. result.nameClaimed
		return true
	end
	if not s.template or result.missingTemplate ~= s.template then return false end
	if not keep_adjustments(s, nil, true) then
		s.plan, s.guess, s.template, s.adjust_from, s.need_guess = nil, nil, nil, nil, "pick"
		Store.forget_text()
		guess(s)
	end
	return true
end

function Setup.plan(s, name)
	local previous = s.reviewed or s.plan
	s.pending, s.plan = nil, nil
	s.name = name
	if not Spheres.valid_name(name) then s.error = "Use a sphere name"; return end
	if not review_latest(s, true) then return end
	request(s, "plan", { "-" }, { op = "new-sphere", name = name, destination = s.folder,
		projectFolder = if s.project then s.folder .. "/" .. s.project else nil,
		createFolder = if s.standalone then true else nil,
		template = s.template, adjusted = s.adjusted, adjustFrom = s.adjust_from, reviewFrom = previous and previous.id, seeds = s.seeds }, function(result, why)
		show(s, if why then nil else result, previous)
		s.error = why
		if why and not refresh_refusal(s, result) and s.adjusted then review_latest(s, true) end
	end)
end


guess = function(s, retried)
	local ready, view = review_view(s, true)
	if not ready then return end
	local pick_template = s.need_guess == "pick"
	local initial = pick_template and s.reviewed == nil
	if found_existing(s, view, s.folder, initial) then return end
	request(s, "project-template", { s.folder }, nil, function(result, err)
		if not result or err then s.error = err; return end
		-- Another window can claim the folder or delete a template before this reply.
		Store.forget_text()
		local current, live = review_view(s, true)
		if not current or found_existing(s, live, s.folder, initial) then return end
		if keep_adjustments(s, live) then return end
		if live then
			local function exists(name)
				return not name or Spheres.find(live.reg.tree, name) ~= nil
			end
			if not exists(s.template) then
				s.template, s.adjust_from, s.adjusted = nil, nil, nil
				s.need_guess = "pick"
			end
			if not exists(result.template) or pick_template ~= (s.need_guess == "pick") then
				if not retried then guess(s, true) else s.error = "The template changed. Try again." end
				return
			end
			local choices = {}
			for _, name in result.templates do if exists(name) then table.insert(choices, name) end end
			result.templates = choices
		end
		for _, seed in s.seeds or {} do
			if not table.find(result.templates, seed.name) then table.insert(result.templates, seed.name) end
		end
		s.guess, s.need_guess = result, nil
		if pick_template then s.template = result.template end
		Setup.plan(s, s.name)
	end)
end

function Setup.choose_folder(s, value)
	if s.pending then return end
	if string.match(value, "^%s*$") then s.error = "Enter a folder, such as ~/clients"; return end
	local short, why = Store.valid_folder(value, s.home)
	if not short then s.error = why; return end
	local folder = Spheres.norm(short, s.home)
	local view = s.view()
	if found_existing(s, view, folder, true) then return end
	s.folder, s.phase = folder, "sphere"
	s.guess, s.plan, s.adjust_from, s.adjusted, s.template = nil, nil, nil, nil, nil
	s.template_conflict, s.name_conflict = nil, nil
	s.reviewed, s.gains, s.notice = nil, nil, nil
	s.picked_none = false
	s.name = s.name_for(folder, view.reg)
	s.set_name(s.name)
	s.need_guess = "pick"
	if not s.can_create then
		s.error = s.unavailable or "Sphere creation is unavailable on this host"
		return
	end
	guess(s)
end

function Setup.pick(s, name, template)
	if s.applying or s.recovery then return end
	if s.template_conflict then
		if template ~= "@keep-edits" and template ~= "@discard-edits" then return end
		s.template, s.adjust_from, s.template_conflict = nil, nil, nil
		if template == "@keep-edits" then
			s.picked_none = true
			Setup.plan(s, name)
		else
			s.adjusted, s.guess, s.need_guess, s.name = nil, nil, "pick", name
			guess(s)
		end
		return
	end
	if not s.guess then return end
	if template ~= "" and not table.find(s.guess.templates, template) then return end
	s.template, s.adjusted, s.adjust_from, s.plan = if template == "" then nil else template, nil, nil, nil
	s.picked_none = template == ""
	Setup.plan(s, name)
end

function Setup.adjust(s)
	local shown = s.plan or ((s.folder_conflict or s.template_conflict or s.name_conflict) and s.reviewed)
	if s.pending or not shown or s.recovery then return end
	local view = s.view()
	local tree = J.copy(view.reg.tree or Spheres.fresh())
	local row = if s.plan then shown.proposal.sphere else s.adjusted or shown.proposal.sphere
	local proposal = J.decode(tern.json.encode(row))
	local taken = {}
	for _, sphere in view.reg.spheres do taken[sphere.name] = true end
	if s.folder_conflict then taken[s.folder_conflict] = true end
	if s.name_conflict then taken[s.name_conflict] = true end
	local edited_name = Spheres.free_name(if Spheres.valid_name(s.name) then s.name else J.get(proposal, "name"), taken)
	J.set(proposal, "name", edited_name)
	local why = Spheres.insert(tree, proposal)
	if why then s.error = why; return end
	s.focus("main.app")
	s.editor = Mode.adjust({ ui = s.ui, home = s.home, render = s.render, focus = s.focus,
		standalone = s.standalone, discovery = s.discovery, template = s.template }, Spheres.read(J.encode(tree), s.home), edited_name, function(node, name, folder)
		local normalized = Spheres.norm(folder, s.home)
		if not normalized then return "Choose a projects folder" end
		s.editor = nil
		s.adjust_from = if s.template then shown.id else nil
		s.adjusted = tern.json.decode(J.encode(node))
		local moved = normalized ~= s.folder
		s.folder = normalized
		s.set_name(name)
		if moved then
			s.name, s.guess, s.plan, s.need_guess = name, nil, nil, "retain"
			guess(s)
		else Setup.plan(s, name) end
		return nil
	end, function() s.editor = nil end)
end

local function recovery_result(s, raw)
	if raw.phase == "pending" then s.choices = raw.actions; return end
	local done = raw.phase == "done" and type(raw.parent) ~= "string" and type(raw.undo) ~= "string"
	if not durable(s, nil, if done then raw.id else nil) then s.choices = nil; return end
	s.recovery, s.choices, s.plan = nil, nil, nil
	if done then
		s.finish(s.folder, s.name, raw.id)
	else
		s.error = if raw.phase == "kept" then nil else "Review the result and continue"
	end
	if raw.keptFolders and #raw.keptFolders > 0 then
		s.error = "Kept folder: " .. table.concat(raw.keptFolders, " · ")
	end
end

local function inspect_recovery(s, reason)
	s.choices = nil
	request(s, "recover", { s.recovery }, nil, function(raw, why)
		s.error = why or reason
		if raw and not why then recovery_result(s, raw) end
	end)
end

function Setup.recover(s, choice)
	if s.pending or not s.recovery or not table.find(s.choices or {}, choice) then return end
	if choice ~= "keep" and s.write_guard then
		local why = s.write_guard()
		if why then s.error = why; return end
	end
	s.applying = true
	request(s, "recover", { s.recovery, if choice == "finish Undo" then "finish" else choice, "--yes" }, nil, function(raw, why)
		s.applying = nil
		if raw and not why then recovery_result(s, raw) else inspect_recovery(s, why) end
	end)
end

function Setup.submit(s, value)
	if s.phase == "folder" then Setup.choose_folder(s, value); return end
	if s.pending then return end
	if s.recovery then
		local choice = if table.find(s.choices or {}, "finish Undo") then "finish Undo" else "finish"
		if table.find(s.choices or {}, choice) then Setup.recover(s, choice) else inspect_recovery(s) end
		return
	end
	if s.can_create == false then s.error = s.unavailable or "Sphere creation is unavailable on this host"; return end
	local blocked = s.write_guard and s.write_guard()
	if blocked then s.error = blocked; return end
	if s.need_guess then s.name = value; guess(s); return end
	if not review_latest(s) then s.name = value; return end
	local p = s.plan and s.plan.proposal
	if not p or not p.sphere or s.name ~= value or p.sphere.name ~= value
		or Spheres.norm(p.sphere.projects_folder, s.home) ~= s.folder or (p.link and p.link.sphere) ~= s.template then
		Setup.plan(s, value); return
	end
	if s.outstanding and s.outstanding() then s.error = "Finish the change in Kit first"; return end
	if not durable(s, s.plan.id) then return end
	local attempted = s.plan.id
	s.applying = true
	request(s, "apply", { s.plan.id, s.plan.effect, "--yes" }, nil, function(result, why)
		s.applying = nil
		if result and result.draft then
			show(s, result.draft, s.plan)
			if durable(s, nil) then s.error = "The result changed. Review it and continue."
			else s.recovery, s.choices = attempted, nil end
		elseif why then
			s.error = why
			s.recovery = if result and result.phase == "pending" then result.id elseif not result then s.plan.id else nil
			if s.recovery then inspect_recovery(s, why)
			elseif not durable(s, nil) then s.recovery, s.choices = attempted, nil
			elseif not refresh_refusal(s, result) and s.adjusted then review_latest(s) end
		elseif result and result.phase == "done" then
			if durable(s, nil, result.id) then s.finish(s.folder, s.name, result.id)
			else s.recovery, s.choices = result.id, nil end
		end
	end)
end

function Setup.cancel(s)
	if s.applying or s.recovery then return end
	s.pending = nil
	if s.phase == "sphere" then
		s.phase, s.plan, s.error = "folder", nil, nil
		s.set_name(Spheres.short(s.folder, s.home))
	else s.close() end
end

function Setup.once(s)
	if not s.applying and not s.recovery and s.folder then
		s.pending = nil
		s.finish(s.folder)
	end
end

function Setup.layer(s, ctx)
	return if s and s.editor then Editor.layer(s.editor, ctx) else nil
end

function Setup.editor_event(s, ev)
	if not s or not s.editor then return false end
	if ev.ev == "action" and type(ev.act) == "string" and string.sub(ev.act, 1, 4) == "sph:" then
		Mode.act(s.editor, ev.act, ev.value, ev)
		return true
	end
	return Mode.event(s.editor, ev)
end

function Setup.editor_key(s, key)
	return s and s.editor and Mode.key(s.editor, key) or false
end

local function estimate_parts(estimate, scope, sphere)
	local parts = {}
	if estimate and estimate.skills > 0 then table.insert(parts, estimate.skills .. (if estimate.skills == 1 then " skill" else " skills")) end
	for _, mcp in estimate and estimate.mcp or {} do table.insert(parts, mcp) end
	for _, list in (scope or sphere).allow or {} do table.insert(parts, list .. " allowed") end
	for _, list in (scope or sphere).deny or {} do table.insert(parts, list .. " denied") end
	if estimate and estimate.tokens > 0 then table.insert(parts, "≈" .. math.round(estimate.tokens / 100) / 10 .. "k") end
	return if #parts > 0 then table.concat(parts, " · ") else nil
end

local function result(s)
	local p = s.plan and s.plan.proposal
	if not p then return "Checking kit…", nil end
	local kit = p.summary
	local parts = {}
	if kit and kit.unknown then
		local estimate = estimate_parts(p.estimate, p.scope, p.sphere)
		if p.gitEstimate then
			local git = estimate_parts(p.gitEstimate, p.gitScope, p.sphere)
			return "Kit estimate with Git: " .. (git or "no known items"), kit.unchecked,
				"Without Git: " .. (estimate or "no known items")
		end
		return if estimate then "Kit estimate: " .. estimate else "Sphere kit unchecked", kit.unchecked
	end
	if kit then
		if kit.skills > 0 then table.insert(parts, kit.skills .. (if kit.skills == 1 then " skill" else " skills")) end
		for _, mcp in kit.mcp do table.insert(parts, mcp) end
	end
	for _, list in (kit and kit.deny) or p.sphere.deny or {} do table.insert(parts, list .. " denied") end
	if kit and kit.tokens > 0 then table.insert(parts, "≈" .. math.round(kit.tokens / 100) / 10 .. "k") end
	local attached = not kit or kit.attached ~= false
	local lead = if not attached then nil elseif s.template then s.template .. "’s kit" elseif s.adjusted then "the adjusted kit" elseif p.own then "this folder’s .agents" else nil
	if attached and p.own and (s.template or s.adjusted) then lead ..= " + .agents" end
	for _, name in (kit and kit.also) or {} do
		if name ~= s.template then lead = if lead then lead .. " + " .. name else name .. "’s kit" end
	end
	if lead == nil and #parts == 0 then return if kit and not kit.unchecked then "No sphere kit" else "Sphere kit unchecked", kit and kit.unchecked end
	return "Agents here get " .. (lead or "") .. (if lead and #parts > 0 then ": " else "") .. table.concat(parts, " · "), kit and kit.unchecked
end

function Setup.body(s, keep)
	local function button(key, text, action, class, typed)
		local node = U.button(key, text, action, { class = class })
		return if keep and typed and action then U.keep_tap(node, action) else node
	end
	local kids = {}
	if s.phase == "folder" then
		table.insert(kids, U.text("ar-pnp-h", if s.project then "Folder for " .. s.project else "Projects folder", "h"))
		local options = s.folders or {}
		local rows = {}
		for i, option in options do
			table.insert(rows, button("folder-" .. i, Spheres.short(option, s.home), "bx-folder=" .. option, "ar-pnp-row", true))
		end
		if #rows > 0 then table.insert(kids, U.div("ar-pnp-rows", rows, "rows")) end
	else
		table.insert(kids, U.text("ar-pnp-h", "New sphere", "h"))
		table.insert(kids, U.text("ar-pnp-path", Spheres.short(s.folder, s.home), "path"))
		if s.can_create == false and not s.recovery then
			table.insert(kids, U.text("ar-pnp-state is-bad", s.unavailable or "Sphere creation is unavailable on this host", "error"))
			if s.project then table.insert(kids, button("once", "Only for this project", "bx-once", "ar-pnp-link")) end
			return U.div("ar-naf-making ar-pnp is-sphere", kids, "making")
		end
		local guess = s.guess
		if guess and #guess.projects > 0 then
			local count = #guess.projects
			local names = table.concat(guess.projects, ", ", 1, math.min(3, count))
			local note = count .. (if count == 1 then " project: " elseif guess.capped then "+ projects: " else " projects: ") .. names
			if count > 3 then note ..= " and " .. (count - 3) .. " more" end
			table.insert(kids, U.text("ar-pnp-state", note, "join"))
		end
		local link = s.plan and s.plan.proposal.link
		local n = link and link.changes or 0
		local reason = if n > 0 then "Like " .. s.template .. ", " .. n .. (if n == 1 then " change" else " changes")
			elseif s.template and guess and guess.template == s.template then "Like " .. s.template .. ": " .. guess.reason
			elseif s.template then "Based on " .. s.template
			elseif not s.picked_none and guess and not guess.template then guess.reason else "No template"
		if guess then table.insert(kids, U.text("ar-pnp-reason", reason, "reason")) end
		local line, unchecked, without_git = result(s)
		local summary = s.plan and s.plan.proposal.summary
		if unchecked and summary and summary.project then unchecked = Spheres.short(summary.project, s.home) .. " · " .. unchecked end
		if s.plan or s.pending then
			table.insert(kids, U.el("div", { key = "result", class = "ar-pnp-result", title = unchecked, text = line }))
		end
		if unchecked then table.insert(kids, U.text("ar-pnp-state", unchecked, "unchecked")) end
		if without_git then table.insert(kids, U.text("ar-pnp-state", without_git, "without-git")) end
		if s.plan then
			if s.notice then
				table.insert(kids, U.text("ar-pnp-state", s.notice .. (if summary and summary.unknown then " · Not checked" else ""), "gains"))
			end
			for i, change in s.plan.proposal.sourceChanges or {} do
				local other = change.project and change.project ~= (summary and summary.project)
				local scope = if other then Spheres.short(change.project, s.home) .. ": " else ""
				table.insert(kids, U.text("ar-pnp-state", scope .. Model.source_change(change, s.home, other or not unchecked), "source-" .. i))
			end
			for i, order in s.plan.proposal.sourceOrders or {} do
				local other = order.project and order.project ~= (summary and summary.project)
				local scope = if other then Spheres.short(order.project, s.home) .. ": " else ""
				local title, before, after = Model.source_order(order, s.home, other or not unchecked)
				table.insert(kids, U.text("ar-pnp-state", scope .. title, "order-" .. i))
				table.insert(kids, U.text("ar-pnp-state", before, "before-order-" .. i))
				table.insert(kids, U.text("ar-pnp-state", after, "after-order-" .. i))
			end
			local seeds = s.plan.proposal.seeded
			if seeds and #seeds > 0 then table.insert(kids, U.text("ar-pnp-state", "Also add: " .. table.concat(seeds, ", "), "seeded")) end
			for i, change in s.plan.proposal.policyChanges or {} do
				table.insert(kids, U.text("ar-pnp-state", (if change.after.open then "Allows " else "Denies ") .. change.member .. " · Not checked", "policy-" .. i))
			end
			local difference = s.plan.proposal.gitDifference
			if difference then
				for _, setting in { { "With Git", difference.withGit }, { "Without Git", difference.withoutGit } } do
					if #setting[2] > 0 then table.insert(kids, U.text("ar-pnp-state",
						setting[1] .. " allows " .. table.concat(setting[2], " · "), "git-" .. setting[1])) end
				end
				for i, change in difference.patterns do
					table.insert(kids, U.text("ar-pnp-state", Model.pattern_change(change) .. " · With Git", "git-pattern-" .. i))
				end
			end
			local patterns = {}
			local function pattern(change, when)
				local label = Model.pattern_change(change)
				if not patterns[label] then
					patterns[label] = true
					table.insert(kids, U.text("ar-pnp-state", label .. when, "pattern-" .. #kids))
				end
			end
			for _, change in s.plan.proposal.patternChanges or {} do pattern(change, "") end
			local git = {}
			for _, change in s.plan.proposal.gitReviewPatterns or {} do git[Model.pattern_change(change)] = true end
			for _, change in s.plan.proposal.reviewPatterns or {} do
				local when = if s.plan.proposal.gitScope and not git[Model.pattern_change(change)] then " · Without Git" else ""
				pattern(change, when)
			end
			for _, change in s.plan.proposal.gitReviewPatterns or {} do pattern(change, " · With Git") end
			for i, warning in s.plan.proposal.ownerWarnings or {} do
				table.insert(kids, U.text("ar-pnp-state", warning, "owner-" .. i))
			end
			for i, step in s.plan.steps do
				if step.command then
					local command = table.concat(step.command, " ")
					table.insert(kids, U.el("div", { class = "ar-pnp-state ar-pnp-command", key = "command-" .. i, title = command, text = command }))
				elseif step.type == "mkdir" and Spheres.under(s.folder, step.paths[1]) then
					table.insert(kids, U.text("ar-pnp-state", "Create folder: " .. Spheres.short(step.paths[1], s.home), "mkdir-" .. i))
				end
			end
		end
		if guess and not s.recovery and not s.template_conflict then
			local templates = {}
			for i, template in guess.templates do
				table.insert(templates, button("template-" .. i, template, "bx-template=" .. template,
					"ar-pnp-chip" .. (if s.template == template then " is-on" else ""), true))
			end
			table.insert(templates, button("nothing", "Nothing", "bx-template=", "ar-pnp-chip" .. (if not s.template then " is-on" else ""), true))
			table.insert(kids, U.div("ar-pnp-templates", templates, "templates"))
		end
		if s.template_conflict then
			table.insert(kids, U.div("ar-pnp-actions", {
				button("keep-edits", "Keep edits", "bx-template=@keep-edits", "ar-pnp-chip", true),
				button("discard-edits", "Discard edits", "bx-template=@discard-edits", "ar-pnp-link", true),
			}, "template-conflict"))
		end
		if s.recovery then
			local choices = {}
			for _, choice in s.choices or {} do
				if choice == "keep" or choice == "put-back" or choice == "cancel-put-back" then
					table.insert(choices, button(choice, if choice == "keep" then "Keep as is" elseif choice == "put-back" then "Put back" else "Cancel Put back",
						if s.pending then nil else "bx-recover=" .. choice, "ar-pnp-link"))
				end
			end
			if #choices > 0 then table.insert(kids, U.div("ar-pnp-actions", choices, "recovery"))
			else table.insert(kids, U.text("ar-pnp-state", "Select Recover to finish", "recover")) end
		end
		if not s.recovery then
			local buttons = { button("once", "Only for this project", if not s.applying and s.project then "bx-once" else nil, "ar-pnp-link") }
			if not s.project then table.clear(buttons) end
			local can_adjust = s.plan or s.reviewed and (s.folder_conflict or s.template_conflict or s.name_conflict)
			table.insert(buttons, button("adjust", "Adjust…", if can_adjust and not s.pending then "bx-adjust" else nil, "ar-pnp-adjust"))
			table.insert(kids, U.div("ar-pnp-actions", buttons, "actions"))
		end
		table.insert(kids, U.text("ar-pnp-field-label", "Sphere name", "field-label"))
	end
	if s.error then table.insert(kids, U.text("ar-pnp-state is-bad", s.error, "error")) end
	return U.div("ar-naf-making ar-pnp is-" .. s.phase, kids, "making")
end

return Setup
