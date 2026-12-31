--!nonstrict
local Edit = require("./textedit")
local Write = require("./kit_write")
local S = {}
local STACK_LABELS = { nextjs = "Next.js", tanstack = "TanStack", typescript = "TypeScript", javascript = "JavaScript",
	rust = "Rust", go = "Go", python = "Python" }

function S.init(st, lease)
	st.sources = { by_id = {}, by_bundle = {}, by_sphere = {}, notices = {}, serial = 0, drawn = {}, draws = 0,
		lease = if type(lease) == "string" and lease ~= st.recover_id then lease else nil }
end

function S.screen(st)
	return st.sources and st.sources.form and st.sources.form.screen
end

local function call(st, verb, input, done)
	st.write_cli("source", { verb }, input, done)
end

local function remember(st, id)
	st.sources.lease = id
	if st.callbacks.save then st.callbacks.save() end
end

function S.restore(st)
	local s = st.sources
	local id = s.lease
	if not id or id == st.recover_id or s.form or s.busy or s.closing or Write.read_only(st) then return end
	s.closing = true
	call(st, "close", { draft = id }, function(raw)
		s.closing = nil
		if raw and raw.closed and s.lease == id then remember(st, nil) end
	end)
end

local function repaint(st)
	if st.active then st.callbacks.render() end
end

local function projects(st)
	local paths, seen = {}, {}
	for _, col in st.model.columns do
		if col.project and not seen[col.project] then
			seen[col.project] = true
			table.insert(paths, col.project)
		end
	end
	local extra = st.sources.project
	if extra and not seen[extra] then table.insert(paths, extra) end
	return if #paths > 0 then paths else nil
end

function S.refresh(st, lazy)
	local s = st.sources
	if s.loading or s.busy or not st.active then return end
	local now = os.time()
	if lazy and s.last_read and now - s.last_read < 30 then return end
	s.last_read = now
	S.restore(st)
	s.loading, s.reload = true, nil
	local paths = if S.screen(st) == "import" then projects(st) else nil
	call(st, "list", { projects = paths }, function(raw, why)
		s.loading = nil
		if not st.active then return end
		-- A write or a change of project overtook this list. Do not offer actions from its old snapshot.
		if s.reload then S.refresh(st); return end
		if raw and not why and raw.sources and raw.notices and raw.imports and raw.spheres then
			s.serial += 1
			s.by_id, s.by_bundle, s.by_sphere, s.notices = {}, {}, {}, {}
			s.orphaned_recovery = {}
			-- Another host manages this Kit: its source verbs (Update, a notice's action) write, so they
			-- show as text here (kit_source_view). A change of owner lists the sources again (kit_state).
			local managed = if st.model and st.model.managed_on then true else nil
			for _, source in raw.sources do
				source.managed = managed
				-- A number for this source in the state its details show: Remove and the sphere chips name it, so a
				-- click captured from another source, or before the details changed, does nothing.
				local shown = table.concat({ source.generation or "", table.concat(source.spheres or {}, ","),
					table.concat(source.attached or {}, ",") }, "\31")
				local drawn = s.drawn[source.id]
				if not drawn or drawn.shown ~= shown then
					s.draws += 1
					drawn = { shown = shown, version = s.draws }
					s.drawn[source.id] = drawn
				end
				source.version = drawn.version
				s.by_id[source.id], s.by_bundle[source.bundle] = source, source
			end
			for i, notice in raw.notices do
				local key = s.serial .. ":" .. i
				s.notices[key] = notice
				local source = s.by_bundle[notice.bundle]
				local entry = { key = key, notice = notice, managed = managed }
				if source then
					source.notices = source.notices or {}
					table.insert(source.notices, entry)
					if notice.kind == "recovery" then source.recovery = true end
				elseif notice.kind == "recovery" then table.insert(s.orphaned_recovery, entry) end
				if type(notice.sphere) == "string" then
					local entries = s.by_sphere[notice.sphere] or {}
					table.insert(entries, entry)
					s.by_sphere[notice.sphere] = entries
				end
			end
			s.imports, s.spheres, s.list_error = raw.imports, raw.spheres, nil
			-- A sphere chip in a source's details shows its new state until the list does, or until that change
			-- is no longer the last one (Undo took it back): then the list's state is the one to show.
			local form = s.form
			local flip = form and form.flip
			local flipped = flip and s.by_id[form.id]
			if flipped and not s.busy and ((table.find(flipped.spheres, flip.sphere) ~= nil) == flip.on
				or flip.id and not (st.undo and st.undo.id == flip.id)) then form.flip = nil end
		else s.list_error = why or "Kit could not list the sources" end
		repaint(st)
	end)
end

local function refresh_after(st)
	if st.sources.loading or st.sources.busy then st.sources.reload = true else S.refresh(st) end
end
S.refresh_after = refresh_after

local function request(st, verb, input, done)
	local s, form = st.sources, st.sources.form
	if s.busy then return end
	s.busy = verb
	if form then form.error = nil end
	call(st, verb, input, function(raw, why)
		s.busy = nil
		if verb == "close" and raw and raw.closed and s.lease == input.draft then remember(st, nil) end
		if s.form == form and st.active then
			if why and form then form.error = why end
			if done then done(raw, why) end
		elseif raw and raw.draft and type(raw.draft.id) == "string" and raw.draft.id ~= st.recover_id then
			remember(st, raw.draft.id)
			S.restore(st)
		elseif not s.form then S.restore(st) end
		if why and input.generation then refresh_after(st)
		elseif s.reload and not s.loading then S.refresh(st) end
		repaint(st)
	end)
end

local function buffer(value)
	local buf = { text = "", cursor = 0 }
	Edit.set(buf, value or "")
	return buf
end

-- The Source text of an Add source closed without Find skills (esc, the
-- phone's pull, a tap outside) waits for the same target: plain Add source,
-- or one stack suggestion. Find skills that resolves clears it.
local function paste_key(notice)
	return if notice then "source-paste\0" .. notice.sphere .. "\0" .. (notice.stack_key or notice.stack) else "source-paste"
end

local function keep_paste(st, form)
	if form.screen ~= "paste" and form.screen ~= "resolve-login" then return end
	local notice, text = form.stack_notice, form.input.text
	-- An empty field, or a suggestion's own text, is no draft.
	st.drafts[paste_key(notice)] = if text ~= "" and not (notice and text == notice.input) then text else nil
end

local function available(st)
	return not (st.write_busy or st.recover_id or st.recovery or st.consent_pending
		or st.write.form or st.write.request or st.write.plan or st.write.parked or st.write.picked)
end

-- True while `kit-s-new` and `kit-s-import` open their form (S.act refuses them otherwise).
function S.idle(st)
	return available(st) and not st.sources.busy
end

local function show(st, form)
	st.sources.form = form
	st.selected, st.find, st.display, st.project_focus = nil, nil, nil, nil
	if st.callbacks.focus then st.callbacks.focus("main.app") end
end

local function release(st, form, next_screen)
	if not form.draft then
		if next_screen then form.screen = next_screen else show(st, nil) end
		return
	end
	request(st, "close", { draft = form.draft.id }, function(raw, why)
		if why or not raw then return end
		form.draft, form.files, form.choices, form.file = nil, nil, nil, nil
		if next_screen then form.screen = next_screen else show(st, nil) end
	end)
end

function S.leave(st)
	local s = st.sources
	s.form = nil
	-- A quick return can meet the old visit's list, or a command that prevented the new visit from listing.
	if s.loading or s.busy then s.reload = true end
	if s.busy ~= "apply" and s.busy ~= "undo" then S.restore(st) end
end

local function detail(st, id)
	local source = st.sources.by_id[id]
	if not source then return end
	show(st, { screen = "detail", id = id })
	if source.log and source.log.unread and not Write.read_only(st) then
		request(st, "open", { id = id, generation = source.generation }, function(_, why)
			if not why then refresh_after(st) end
		end)
	end
end

local function selected(set, rows, key)
	local out = {}
	for _, row in rows do
		local value = if key then row[key] else row
		if set[value] then table.insert(out, value) end
	end
	return out
end

local function stage(st, form, raw, screen)
	if not (raw and raw.draft and raw.draft.source) then return end
	local draft = raw.draft
	form.screen, form.draft = screen, draft
	form.id = draft.source.id
	form.files = {}
	for _, file in draft.source.files or {} do form.files[file.key] = file end
	if form.choices then
		for key in form.choices do
			if not form.files[key] or not form.files[key].conflict then form.choices[key] = nil end
		end
	end
	form.reviewed_choices, form.choices_dirty = form.choices and table.clone(form.choices), nil
	form.additions, form.additions_dirty = {}, nil
	for _, path in draft.source.additions or {} do form.additions[path] = true end
	remember(st, draft.id)
end

-- An Add or a Use in names its result: a draft whose `surprises` list is empty applies at once.
local function direct(draft)
	return type(draft.surprises) == "table" and #draft.surprises == 0 and type(draft.effect) == "string"
end

-- A sphere chip's draft in a source's details (`toggle_use`): its Apply keeps the details open, and a failed
-- Apply shows it on the Use in / Stop using screen. Any other draft there (Remove) is its own.
local function chip_draft(form, draft)
	return form.stay == true and draft ~= nil and (draft.op == "source-attach" or draft.op == "source-detach")
end

-- The chip's draft ended: the details' next draft is not one of its own.
local function end_chip(form)
	form.stay, form.sphere, form.detach = nil, nil, nil
end

local apply

-- The last change attached or detached this source for this sphere: a tap that turns it back takes that change
-- back, about 1 s, instead of a new plan.
local function takes_back(st, id, sphere, on)
	local last = st.undo and st.undo.gesture
	return last ~= nil and st.undo.id ~= nil and last.source == id and last.sphere == sphere and last.on ~= on
end

-- Runs that change's Undo, only if the disk still holds what it wrote. A refusal before any write plans the tap
-- as usual (`planned`).
local function take_back(st, form, planned)
	local s, id = st.sources, st.undo.id
	s.busy = "undo"
	Write.undo_source(st, id, function(raw, why)
		s.busy = nil
		if raw and not why and st.local_undo and st.local_undo.older then st.local_undo = nil end
		-- A refused Undo cannot start a replacement plan on a page that has since closed.
		if why and raw and raw.id == id and not raw.retryable and s.form == form and st.active and not Write.read_only(st) then
			planned()
			return
		end
		if s.form == form then
			if form.quiet then s.form = nil
			elseif why then form.flip, form.use_error = nil, why
			else form.applied, form.stay, form.sphere, form.detach = nil, nil, nil, nil end
		end
		refresh_after(st)
	end, true)
end

local USE_IN_WAITS = "Kit has picks or a change open. Close this, finish them, then tap Use in again"

-- Use in: the existing source joins one more sphere's Also use. With no surprise it
-- applies at once and shows no sheet; a surprise or a refusal opens the attach draft.
-- Kit stays in use while the attach plan runs, so a pick, form or plan made since
-- also opens the draft: the apply would replace them. That sheet closes as usual,
-- and its Apply says what it waits for (S.act).
local function use_in(st, id, sphere, notice)
	local s = st.sources
	if not available(st) or s.busy or s.form then return end
	-- A refusal can refresh the source out of the list. Give has no stack notice to name it then.
	local source = s.by_id[id]
	local form = { screen = "attach", id = id, sphere = sphere, stack_notice = notice, quiet = true,
		source_name = if source then source.name else notice.stack }
	s.form = form
	local function planned()
		request(st, "attach", { id = id, generation = source and source.generation, spheres = { sphere } }, function(raw, why)
			if not why then stage(st, form, raw, "attach") end
			if not why and form.draft and direct(form.draft) and available(st) then apply(st, form)
			else
				form.quiet = nil
				show(st, form)
			end
		end)
	end
	if takes_back(st, id, sphere, true) then take_back(st, form, planned) else planned() end
end

-- Give's Also use for an item of a Git source (kit_write `give_run`): the same Use in.
Write.use_source = function(st, id, sphere) use_in(st, id, sphere) end

-- Why Give's Also use for a Git source's item cannot start now, or nil. Use in replaces Kit's write state, so it
-- waits for picks, a draft or a change in flight; Give's own sheet is no obstacle (it closes as Use in starts).
Write.use_source_blocked = function(st)
	local w, s = st.write, st.sources
	if w.picked and #w.picked > 0 then return "Clear the picks first" end
	if st.write_busy or st.recover_id or st.recovery or st.consent_pending or w.request or w.plan or w.parked or s.busy or s.form then
		return "Finish the open change first"
	end
	return nil
end

function S.review_stack(st, notice)
	local s = st.sources
	if not available(st) or s.busy or s.form then return end
	if notice.existing_source then use_in(st, notice.existing_source, notice.sphere, notice)
	else
		show(st, { screen = "paste", input = buffer(st.drafts[paste_key(notice)] or notice.input), spheres = {}, stack_notice = notice })
	end
end

-- Reads the credential helpers for the consent sheet. Its confirm sends their mark back, so the
-- approval holds for this list only. The read does not make the sources busy: Turn off and Back
-- work while it runs, and a reply for a sheet that has gone is dropped.
local function ask_login(st, form, screen, input)
	local asking = {}
	form.screen, form.consent, form.error, form.asking = screen, nil, nil, asking
	call(st, "helpers", input, function(raw, why)
		if st.sources.form ~= form or form.asking ~= asking then return end
		form.asking = nil
		if form.screen ~= screen then return end
		if why then form.error = why elseif raw and raw.helpers then form.consent = raw end
		repaint(st)
	end)
end

local function resolve(st, form, login)
	if form.input.text:match("^%s*$") then return end
	local notice = form.stack_notice
	local hint = if notice and notice.input == form.input.text then notice.source_hint else nil
	request(st, "resolve", { input = form.input.text, login = login, helpers = if login then form.consent.approve else nil, sourceHint = hint }, function(raw, why)
		form.screen = "paste"
		if why or not (raw and raw.candidate and raw.skills) then return end
		st.drafts[paste_key(notice)] = nil
		-- Kit has this remote already: its details offer Use in for each sphere, not a second Add.
		if type(raw.existing) == "string" and st.sources.by_id[raw.existing] then
			detail(st, raw.existing)
			st.sources.form.known = true
			return
		end
		form.resolved, form.screen, form.focus = raw, "skills", nil
		-- The skill the source names, or its only skill, starts ticked; so do the suggested spheres.
		form.skills = if raw.selected then { [raw.selected] = true }
			elseif #raw.skills == 1 then { [raw.skills[1].path] = true } else {}
		form.spheres, form.suggestions = {}, {}
		for _, suggestion in raw.suggestedSpheres or {} do
			local projects = {}
			for _, path in suggestion.projects do table.insert(projects, path:gsub("/+$", ""):match("[^/]+$") or path) end
			if #projects == 0 then continue end
			local stacks = {}
			for i, tag in suggestion.stacks do stacks[i] = STACK_LABELS[tag] or tag end
			form.suggestions[suggestion.sphere] = (if #stacks == 0 then "" else table.concat(stacks, ", ") .. ": ") .. table.concat(projects, ", ")
			form.spheres[suggestion.sphere] = true
		end
	end)
end

local function stage_add(st, form)
	local spheres = selected(form.spheres, st.sources.spheres or {})
	if #spheres == 0 then return end
	if form.install then
		request(st, "adopt", { lock = form.install.lock, name = form.install.name, spheres = spheres }, function(raw, why)
			if not why then stage(st, form, raw, "add") end
		end)
	else
		local skills = selected(form.skills, form.resolved.skills, "path")
		if #skills == 0 then return end
		request(st, "add", { candidate = form.resolved.candidate, skills = skills, spheres = spheres }, function(raw, why)
			if why then return end
			-- No surprise: Add applies from this screen. A surprise shows the draft with Apply.
			stage(st, form, raw, if raw and raw.draft and direct(raw.draft) then "skills" else "add")
			if form.screen == "skills" and form.draft then apply(st, form) end
		end)
	end
end

function apply(st, form)
	local s, draft = st.sources, form.draft
	if not draft or form.additions_dirty or form.choices_dirty or (draft.source.unresolved or 0) > 0 or type(draft.effect) ~= "string" then return end
	s.busy, form.error = "apply", nil
	Write.apply_source(st, draft, function(raw, why)
		s.busy = nil
		if s.form == form then
			if not why and raw and raw.phase == "done" then
				if st.undo and st.undo.id == draft.id then Write.name_undo(st, draft) end
				-- A sphere chip in the source's details keeps the details open (`toggle_use`), with its Undo. Its
				-- mark stays until the list shows the change (`form.flip`).
				if chip_draft(form, draft) then
					form.draft, form.screen, form.applied = nil, "detail", draft.id
					if form.flip then form.flip.id = draft.id end
					end_chip(form)
				elseif form.quiet then s.form = nil else show(st, nil) end
				remember(st, nil)
			elseif st.recover_id then
				-- The ordinary Kit journal now owns this operation and its recovery.
				if form.quiet then s.form = nil else show(st, nil) end
				remember(st, nil)
			else
				-- An Add, a Use in or a Remove that applied at once and failed shows its draft, the cause and Apply.
				local screen = if form.screen == "skills" then "add" elseif chip_draft(form, draft) then "attach"
					elseif draft.op == "source-remove" then "remove" else form.screen
				form.flip = nil
				if raw and raw.draft and raw.draft.source then stage(st, form, raw, screen) else form.screen = screen end
				form.error = why or "Kit could not apply the draft"
				if form.quiet then form.quiet = nil; show(st, form) end
			end
		end
		if s.form ~= form and s.lease == draft.id and not st.recover_id then S.restore(st) end
		refresh_after(st)
	end)
end

-- Also use in a source's details: a sphere chip adds the source to that sphere or takes it out, at once with
-- Undo, and the details stay open. The chip shows its new state while Kit plans and applies (`form.flip`). A
-- surprise shows the draft with Apply (the attach screen); a refusal shows under the chips (`use_error`, C17).
-- A sphere that gets the source only through another sphere has no chip to tap.
local function toggle_use(st, form, source, sphere)
	-- A chip whose change the list does not show yet takes no tap: its state is not known.
	if form.flip or not table.find(st.sources.spheres or {}, sphere) then return end
	local on = table.find(source.spheres, sphere) ~= nil
	if on and not table.find(source.attached or {}, sphere) then return end
	form.flip, form.use_error, form.sphere, form.detach, form.stay = { sphere = sphere, on = not on }, nil, sphere, on, true
	local function planned()
		request(st, if on then "detach" else "attach", { id = source.id, generation = source.generation, spheres = { sphere } }, function(raw, why)
			if why then form.flip, form.use_error, form.error = nil, why, nil; return end
			stage(st, form, raw, "detail")
			if form.draft and direct(form.draft) and available(st) then apply(st, form)
			else form.flip, form.screen = nil, "attach" end
		end)
	end
	if takes_back(st, source.id, sphere, not on) and available(st) then take_back(st, form, planned) else planned() end
end

local function review_or_check(st, form, verb, input)
	request(st, verb, input, function(raw, why)
		if verb == "check" then
			if raw and raw.skipped and table.find(raw.skipped, form.id) then
				form.error = "Kit skipped this check. Close any open source draft and make sure updates are on."
			end
			refresh_after(st)
		elseif not why then stage(st, form, raw, "diff") end
	end)
end

local function run_notice(st, key)
	local s = st.sources
	local notice = s.notices[key]
	local source = notice and s.by_bundle[notice.bundle]
	local action = notice and notice.action
	if not action then return end
	if notice.kind == "recovery" and action.verb == "recover" and type(action.request.id) == "string" then
		show(st, nil)
		Write.recover_source(st, action.request.id)
		return
	end
	if not source then return end
	if action.verb == "open" then detail(st, source.id)
	else
		local form = { screen = "detail", id = source.id, notice = notice }
		show(st, form)
		if action.verb == "review" or action.verb == "follow" or action.verb == "clash" or action.verb == "check" then
			review_or_check(st, form, action.verb, action.request)
		end
	end
end

-- An absolute project folder path (`~/` expands), "" for none, or nil when the text is not one.
function S.project_path(st, text)
	local path = text:match("^%s*(.-)%s*$")
	if path:sub(1, 2) == "~/" then path = st.model.home .. path:sub(2) end
	return if path == "" or path:sub(1, 1) == "/" then path else nil
end

-- Follow default branch and Pin commit apply on their tap; the ref field applies on ⏎, or
-- when Back or a close leaves it with a ref typed since then. `after`: the screen to
-- show once it applied (nil closes the sheet). A refusal stays at the field it came from.
-- `prev`: the choice a tapped one replaced, shown again if Kit refuses it.
local function pin(st, form, ref, after, prev)
	if Write.read_only(st) then return end
	form.error_at = if ref and ref ~= "HEAD" then "ref" else nil
	local typed = form.input.text
	request(st, "pin", { id = form.id, generation = form.generation, ref = ref }, function(_, why)
		-- Return, Back or Close applied the earlier text, not a second edit since then.
		if form.input.text ~= typed then
			form.ref_dirty, form.error, form.error_at = true, nil, nil
			if not why then refresh_after(st) end
			return
		end
		if why then
			form.ref_dirty = nil
			if prev then form.tracking = prev end
			return
		end
		form.ref_dirty, form.error_at = nil, nil
		if after then form.screen = after else show(st, nil) end
		refresh_after(st)
	end)
end

local function typed_ref(form)
	return form.input.text:match("^%s*(.-)%s*$")
end

local function leave_pin(st, form, after)
	local ref = typed_ref(form)
	if form.ref_dirty and ref ~= "" then pin(st, form, ref, after)
	elseif after then form.screen, form.error_at = after, nil
	else show(st, nil) end
end

-- Tab left the ref field: a typed ref applies, as when Back leaves it, and the sheet stays.
function S.leave_ref(st)
	local form = st.sources.form
	if form and form.screen == "pin" and form.ref_dirty and not st.sources.busy and typed_ref(form) ~= "" then
		pin(st, form, typed_ref(form), "pin")
	end
end

function S.act(st, act, value)
	local s = st.sources
	local form = s.form
	-- A quiet Use in draws nothing, so it takes no act that is not its own.
	-- A source's details leave Undo and Keep in Kit's foot working: its sphere chips apply at once there.
	-- A recovery's sheet draws over any form, so its buttons pass.
	if act == "kit-w-recover" or act == "kit-w-recover-choice" or act == "kit-w-stage-again" then return false end
	if act:sub(1, 6) ~= "kit-s-" then
		return form ~= nil and not form.quiet and not (form.screen == "detail" and not s.busy and (act == "kit-w-undo" or act:match("^kit%-w%-history")
			or st.wide and (act == "kit-column" or act == "kit-column-all" or act == "kit-column-step")))
	end
	local verb = act:sub(7)
	if s.busy then return true end
	if Write.read_only(st) then
		-- A changed owner also blocks closing a journal draft. Keep its lease for the next writable visit.
		if form and verb == "close" then keep_paste(st, form); show(st, nil); return true end
		if verb ~= "detail" and verb ~= "open-skill" then return true end
	end
	if not available(st) then
		-- A Use in that met a pick, form or plan made while it planned shows its draft:
		-- it closes, and its Apply says why it waits.
		if form and form.screen == "attach" and verb == "apply" then form.error = USE_IN_WAITS end
		if not (form and form.screen == "attach" and verb == "close") then
			-- The picks' bar says why a source's button did nothing. Beside a draft set
			-- aside the bar says it already, and the error's sheet could not close.
			if not form and st.write.picked and not st.write.parked and not st.write_busy then st.write.error = "Clear the picks first" end
			return true
		end
	end
	if form and form.draft and (verb == "detail" or verb == "update" or verb == "follow" or verb == "notice" or verb == "new" or verb == "import") then return true end
	if verb == "new" then show(st, { screen = "paste", input = buffer(st.drafts[paste_key()]), spheres = {} })
	elseif verb == "import" then
		show(st, { screen = "import", input = buffer(s.project) })
		refresh_after(st)
	elseif verb == "detail" then detail(st, value)
	elseif verb == "notice" then run_notice(st, value)
	elseif (verb == "update" or verb == "follow") and s.by_id[value] then
		form = { screen = "detail", id = value }
		show(st, form)
		review_or_check(st, form, if verb == "follow" then "follow" else "review", { id = value })
	elseif not form then return true
	elseif verb == "close" and form.screen == "pin" then leave_pin(st, form, nil)
	elseif verb == "close" and form.stay and form.screen == "attach" then release(st, form, "detail")
	elseif verb == "close" then
		keep_paste(st, form)
		release(st, form)
	elseif verb == "local-skills" and form.stack_notice and form.error and not form.draft then
		st.proactive_panel = form.stack_notice
		show(st, nil)
	elseif verb == "back" then
		form.error, form.focus = nil, nil
		local back = ({ skills = "paste", spheres = "import", add = if form.install then "spheres" else "skills",
			pin = "detail", remove = "detail", diff = "detail", file = "diff", login = "detail", ["resolve-login"] = "paste" })[form.screen]
		if back == "import" then show(st, { screen = "import", input = buffer(s.project) }); refresh_after(st)
		elseif form.screen == "file" then form.screen = "diff"
		elseif form.screen == "pin" then leave_pin(st, form, "detail")
		elseif back then release(st, form, if form.launch and form.screen == "diff" then nil else back) end
	elseif verb == "resolve" and form.screen == "paste" then resolve(st, form)
	elseif verb == "resolve-login" and form.screen == "paste" and form.error then ask_login(st, form, "resolve-login", { input = form.input.text })
	elseif verb == "resolve-confirm" and form.screen == "resolve-login" and form.consent then resolve(st, form, true)
	elseif verb == "example" and form.screen == "paste" then Edit.set(form.input, value); resolve(st, form)
	elseif verb == "pick" and form.screen == "skills" and not form.draft then form.skills[value] = not form.skills[value] or nil
	elseif verb == "sphere" and (form.screen == "skills" or form.screen == "spheres") and not form.draft then
		form.spheres[value] = not form.spheres[value] or nil
	elseif verb == "next" and (form.screen == "skills" or form.screen == "spheres") and not form.draft then stage_add(st, form)
	elseif verb == "project" and form.screen == "import" then
		local path = S.project_path(st, form.input.text)
		if path then s.project, form.error = if path ~= "" then path else nil, nil; refresh_after(st) end
	elseif verb == "move-to-kit" and form.screen == "import" then
		local serial, index = (value or ""):match("^(%d+):(%d+)$")
		local item = tonumber(serial) == s.serial and s.imports[tonumber(index)]
		-- Every sphere that gets the skill now starts ticked: Move to Kit keeps it there.
		if item and not item.problem then
			local spheres = {}
			for _, name in item.spheres or {} do spheres[name] = true end
			show(st, { screen = "spheres", install = item, spheres = spheres })
		end
	elseif verb == "apply" then
		local draft = form.draft
		if draft and value == tostring(draft.id) .. "/" .. tostring(draft.effect) then apply(st, form) end
	elseif verb == "file" and form.screen == "diff" and form.files[value] then
		form.file, form.screen, form.preview = value, "file", {}
		local file = form.files[value]
		for _, side in { "mine", "theirs" } do
			local path = file[side]
			if type(path) == "string" and path:sub(1, 1) == "/" then
				local ok, bytes = pcall(st.api.fs.read, path, 16384)
				if ok and not bytes:find("\0", 1, true) and utf8.len(bytes) then form.preview[side] = bytes end
			end
		end
	elseif (verb == "mine" or verb == "theirs") and form.draft and form.files[value] and form.files[value].conflict then
		form.choices = form.choices or {}
		form.choices[value] = if form.choices[value] == verb then nil else verb
		form.choices_dirty = nil
		for key, file in form.files do
			if file.conflict and form.choices[key] ~= (form.reviewed_choices and form.reviewed_choices[key]) then
				form.choices_dirty = true
				break
			end
		end
	elseif verb == "addition" and form.screen == "diff" and form.draft then
		local source = form.draft.source
		for _, skill in source.available or {} do
			if skill.path == value then
				form.additions[value] = not form.additions[value] or nil
				form.additions_dirty = nil
				for _, option in source.available do
					local was_selected = table.find(source.additions or {}, option.path) ~= nil
					if (form.additions[option.path] == true) ~= was_selected then form.additions_dirty = true; break end
				end
				break
			end
		end
	elseif verb == "resolve-conflicts" and form.screen == "diff" and (form.choices or form.additions_dirty) then
		local paths = if form.additions_dirty then st.api.json.array(selected(form.additions, form.draft.source.available, "path")) else nil
		local choices = if form.choices and next(form.choices) then form.choices else nil
		review_or_check(st, form, "review", { id = form.id, draft = form.draft.id, choices = choices, additions = paths })
	elseif verb == "both" and form.draft and form.files[value] then
		local file = form.files[value]
		for _, path in { file.mine, file.theirs } do
			if type(path) == "string" and path:sub(1, 1) == "/" then st.callbacks.open(path) end
		end
	elseif verb == "skip" and form.screen == "diff" and form.draft and value == form.draft.id then
		request(st, "skip", { id = form.id, draft = form.draft.id }, function(_, why)
			if not why then
				if form.launch then show(st, nil) else form.draft, form.screen = nil, "detail" end
				remember(st, nil)
				refresh_after(st)
			end
		end)
	elseif verb == "open-skill" and form.screen == "detail" then form.skill = if form.skill == value then nil else value
	else
		local source = s.by_id[form.id]
		if not source then return true end
		local function configure(input)
			input.id = source.id
			request(st, "configure", input, function(_, why)
				if not why then form.screen = "detail"; refresh_after(st) end
			end)
		end
		if verb == "setting" and form.screen == "detail" and value ~= source.setting then configure({ setting = value })
		elseif verb == "login" and form.screen == "detail" then
			-- A grant whose helper list changed is not in force: a tap asks again instead of turning it off.
			if source.login and not (source.health and source.health.kind == "login-changed") then configure({ login = false })
			else ask_login(st, form, "login", { id = source.id }) end
		elseif verb == "login-off" and form.screen == "login" and source.login then
			-- Drops the read in flight: its spinner goes, and a late failure says nothing.
			form.asking = nil
			configure({ login = false })
		elseif verb == "login-confirm" and form.screen == "login" and form.consent then
			configure({ login = true, helpers = form.consent.approve })
		elseif verb == "use" and form.screen == "detail" and value then
			local version, sphere = value:match("^(%d+)/(.*)$")
			if version == tostring(source.version) then toggle_use(st, form, source, sphere) end
		elseif verb == "check" and form.screen == "detail" then
			review_or_check(st, form, "check", { id = source.id })
		elseif verb == "undo" and form.screen == "detail" and source.undo and source.undo == value then
			s.busy, form.error = "undo", nil
			Write.undo_source(st, source.undo, function(raw, why)
				s.busy = nil
				if s.form == form then
					if (not why and raw) or st.recover_id then show(st, nil) else form.error = why end
				end
				refresh_after(st)
			end)
		elseif verb == "pin" and form.screen == "detail" then
			-- The sheet opens on what the source tracks now: its commit, or its branch or tag in the field.
			local pinned = source.ref.kind == "commit"
			form.generation = source.generation
			form.screen, form.input, form.tracking = "pin", buffer(if pinned then nil else source.ref.name), if pinned then "commit" else "ref"
			form.ref_dirty, form.error_at = nil, nil
		elseif verb == "track" and form.screen == "pin" and (value == "head" or value == "commit") and value ~= form.tracking then
			local prev = form.tracking
			form.tracking = value
			pin(st, form, if value == "head" then "HEAD" else nil, "detail", prev)
		elseif verb == "remove" and form.screen == "detail" and value == tostring(source.version) then
			end_chip(form)
			-- `spheres`: those these details show as using it, so a sphere linked since makes a draft.
			request(st, "remove", { id = source.id, generation = source.generation, spheres = source.spheres }, function(raw, why)
				if why then return end
				-- With no surprise it applies from the details; a surprise shows the Remove source draft.
				local now = raw and raw.draft and direct(raw.draft) and available(st)
				stage(st, form, raw, if now then "detail" else "remove")
				if now then apply(st, form) end
			end)
		end
	end
	return true
end

-- Typing ends the last refusal; in the pin sheet it chooses the ref field.
local function edited(form)
	form.error, form.error_at = nil, nil
	if form.screen == "pin" then form.tracking, form.ref_dirty = "ref", true end
end

function S.event(st, ev)
	local form = st.sources.form
	if not form or not form.input or not ev.id:match("%.kit%-source%.body%.[^.]+%.editor$") then return false end
	if ev.ev == "focus" then form.focus = true; st.callbacks.focus(ev.id); return true end
	if ev.ev == "edit" then
		if (not st.sources.busy or st.sources.busy == "pin") and Edit.native(form.input, ev, true) == "changed" then edited(form) end
		return true
	end
	return false
end

function S.key(st, key)
	local form = st.sources.form
	if not form or form.quiet then return false end
	local plain = not key.ctrl and not key.meta and not key.alt
	if plain and key.name == "escape" then S.act(st, "kit-s-close"); return true end
	if plain and key.name == "tab" then return false end
	if form.screen == "paste" or form.screen == "import" or (form.screen == "pin" and form.focus) then
		if plain and key.name == "enter" then
			if form.screen ~= "pin" then S.act(st, if form.screen == "paste" then "kit-s-resolve" else "kit-s-project")
			elseif not st.sources.busy and form.ref_dirty and typed_ref(form) ~= "" then pin(st, form, typed_ref(form), "detail") end
		elseif key.name ~= "enter" and (not st.sources.busy or st.sources.busy == "pin")
			and #(key.text or "") <= 2048 and Edit.key(form.input, key) == "changed" then
			edited(form)
		end
	end
	return plain
end

return S
