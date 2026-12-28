--!nonstrict
-- Git in the Kit folder (slice 9): the state line in the headings row, the
-- Set up Git sheet, the Git sheet (remote and push), Commit outside changes,
-- and the secret rows that block a commit or a push.
local Edit = require("./textedit")
local Model = require("./kit_model")
local U = require("./view_ui")
local Write = require("./kit_write")
local G = {}

function G.init(st)
	st.git = { status = nil }
end

local function repaint(st)
	if st.active then st.callbacks.render() end
end

local function call(st, args, yes, done)
	local argv = { "git" }
	for _, arg in args do table.insert(argv, arg) end
	table.insert(argv, "--json")
	if yes then table.insert(argv, "--yes") end
	st.write_cli("git", argv, nil, done)
end

local function buffer(value)
	local buf = { text = "", cursor = 0 }
	Edit.set(buf, value or "")
	return buf
end

-- Read `kit git status` again. Only a Kit folder can have Git, and only the
-- host that manages the Kit commits to it.
function G.refresh(st, lazy)
	local g = st.git
	if not st.model or not st.model.kit_folder or st.model.managed_on then g.status = nil; return end
	local now = os.time()
	if lazy and g.last_read and now - g.last_read < 30 then return end
	g.last_read = now
	if g.loading then g.reload = true; return end
	g.loading = true
	call(st, { "status" }, false, function(raw, why)
		g.loading = nil
		if raw and not why and raw.repo ~= nil then g.status, g.error = raw, nil
		elseif why then g.error = why end
		if g.reload then g.reload = nil; G.refresh(st) end
		repaint(st)
	end)
end

function G.short(id)
	return if type(id) == "string" then id:sub(1, 7) else ""
end

local function plural(n, one, many)
	return n .. " " .. (if n == 1 then one else many)
end

-- Spheres file history on this host: one plain line for its state.
function G.policy_text(policy)
	if not policy or policy.owner == "none" then return "No spheres file" end
	if not policy.enabled then return "History off" end
	if policy.secret then return "History on · plaintext secret" end
	if policy.gap then return "History on · changed outside Kit" end
	if (policy.pending or 0) > 0 then return "History on · " .. plural(policy.pending, "change", "changes") .. " not committed" end
	return "History on"
end

-- A commit subject fits one pill line in the history sheet; the pill's title keeps the whole text.
local LOG_WIDTH = 64

function G.clip(text, width)
	if utf8.len(text) <= width then return text end
	return text:sub(1, utf8.offset(text, width) - 1) .. "…"
end

-- A unified diff, one row per line: the +, - or space mark in its own column, so a
-- wrapped line hangs after it. Leading spaces become no-break spaces, so the
-- indentation of the JSON stays. A hunk head (@@) has no mark.
function G.diff_lines(diff)
	local rows = {}
	for i, text in string.split((diff:gsub("\n$", "")), "\n") do
		local mark, spaces, rest = "", "", text
		if text:sub(1, 2) ~= "@@" then mark, spaces, rest = text:match("^([-+ ]?)( *)(.*)$") end
		local body = string.rep("\u{a0}", #spaces) .. rest
		table.insert(rows, U.div("kit-diff-l", {
			U.text("kit-ro is-mono kit-diff-m", if mark == "" or mark == " " then "\u{a0}" else mark, "m"),
			U.text("kit-ro is-mono kit-diff-t", if body == "" then "\u{a0}" else body, "t"),
		}, "l" .. i))
	end
	return rows
end

local OWNERS = { tools = "Kit writes it", chezmoi = "chezmoi writes it", stow = "Stow links it", git = "A Git link writes it", hand = "You edit it by hand" }

-- One state for the headings row: the most urgent one first. After a commit or push, the chip names that
-- result beside the next step (`settle`).
-- Returns { text, label?, act?, title }.
local function state_of(st)
	local s = st.git and st.git.status
	if not s or not st.model or not st.model.kit_folder or st.model.managed_on then return nil end
	if not s.repo then
		if s.inside then
			return { text = "Inside another Git repository", title = "The Kit folder is inside " .. Model.short(s.inside, st.model.home) .. ". Kit does not commit there." }
		end
		return { text = "Not a Git folder", label = "Set up Git", act = "kit-g-setup", title = "The Kit folder has no Git history." }
	end
	local pending = s.pending or {}
	if #pending > 0 then
		-- A retry can commit or settle a record without `review`; for the others the review of outside changes takes
		-- over.
		local first
		for _, row in pending do
			if not row.review then first = row; break end
		end
		local review = not first
		first = first or pending[1]
		return { text = "Applied, not committed", label = if review then "Commit" else "Retry",
			act = if review then "kit-g-outside" else "kit-g-retry=" .. first.id,
			title = first.reason or "Kit applied a change but could not commit it." }
	end
	local policy = s.policy
	if policy and policy.enabled and policy.secret then
		return { text = "Spheres file: plaintext secret", label = "Review", act = "kit-g-outside",
			title = "Kit makes no spheres file commit while the file holds a plaintext secret." }
	end
	if (s.outside or 0) > 0 then
		return { text = "Outside changes: " .. plural(s.outside, "file", "files"), label = "Commit", act = "kit-g-outside",
			title = "Files in the Kit folder that Kit did not commit." }
	end
	if policy and policy.enabled and (policy.pending or 0) > 0 then
		return { text = "Spheres file: " .. plural(policy.pending, "change", "changes") .. " not committed", label = "Commit",
			act = "kit-g-sweep", title = "Kit recorded these spheres file changes and has not committed them yet." }
	end
	if s.remote and (s.ahead or 0) > 0 then
		return { text = plural(s.ahead, "commit", "commits") .. " not pushed", label = "Push", act = "kit-g-push",
			title = "origin does not have " .. plural(s.ahead, "commit", "commits") .. " yet." }
	end
	return { text = (s.branch or "Detached") .. " · " .. (if s.head then G.short(s.head) else "No commits"),
		label = "Git", act = "kit-g-open", quiet = true,
		title = if s.remote then "Remote: " .. s.remote.url else "No remote" }
end

function G.state(st)
	local state = state_of(st)
	local result = st.git and st.git.result
	-- A new problem (outside changes, a commit that failed) speaks first.
	if state and result and (state.quiet or state.act == "kit-g-push") then state.text = result end
	return state
end

local function available(st)
	return not (st.write_busy or st.recover_id or st.recovery or st.consent_pending
		or st.write.form or st.write.request or st.write.plan or st.write.parked
		or (st.sources and st.sources.form))
end

local function show(st, form)
	st.git.form = form
	if form then
		st.selected, st.find, st.display, st.project_focus = nil, nil, nil, nil
		if st.callbacks.focus then st.callbacks.focus("main.app") end
	end
end

function G.screen(st)
	return st.git and st.git.form and st.git.form.screen
end

-- A refusal: keep its words and any blocking secrets on the form.
local function refused(form, raw, why)
	form.error = why
	form.secrets = raw and raw.secrets or nil
	form.push = raw and raw.push or nil
end

local function request(st, form, args, yes, done)
	local g = st.git
	if g.busy then return end
	g.busy, form.error, form.secrets = args[1], nil, nil
	call(st, args, yes, function(raw, why)
		g.busy = nil
		if g.form == form then
			if why then refused(form, raw, why) else done(raw) end
		end
		G.refresh(st)
		repaint(st)
	end)
end

local function remote_url(form)
	return form.remote.text:match("^%s*(.-)%s*$")
end

-- Kit stores no credentials: a user part in an HTTP(S) or FTP URL, or a
-- user:password part in any other, is refused before Git sees it. A
-- `transport::` prefix (Git's explicit helper form) is checked through.
function G.credential_url(url)
	local scheme, user = (url:match("^%a[%w+.-]*::(.*)$") or url):match("^(%a[%w+.-]*)://([^/?#]*)@")
	if not scheme then return false end
	scheme = scheme:lower()
	return scheme == "http" or scheme == "https" or scheme == "ftp" or scheme == "ftps" or user:find(":", 1, true) ~= nil
end

local CREDENTIAL = "Take the name and password out of the URL. Git signs in through its credential store or an SSH agent."
local INCOMPLETE = "Give a whole Git remote: scheme://host/path, host:path, or a folder path that starts with /, ./ or ../"

-- A remote names a host and a path, or a folder: `scheme://host/path` (`file:///path`),
-- `[user@]host:path`, or a path that starts with /, ./ or ../. Kit takes no
-- `transport::` form: Git hands it to a helper program, not to a host.
function G.complete_remote(url)
	if url == "" or url:sub(1, 1) == "-" or url:find("%c") or url:match("^%a[%w+.-]*::") then return false end
	local scheme, rest = url:match("^(%a[%w+.-]*)://(.*)$")
	if scheme then
		local authority, path = rest:match("^([^/?#]*)(.*)$")
		if path:sub(1, 1) ~= "/" or not path:find("[^/]") then return false end
		return scheme:lower() == "file" or (authority:gsub("^.*@", ""):gsub(":%d*$", "")) ~= ""
	end
	local colon, slash = url:find(":", 1, true), url:find("/", 1, true)
	if colon and (not slash or colon < slash) then
		return (url:sub(1, colon - 1):gsub("^.*@", "")) ~= "" and url:sub(colon + 1):find("[^/]") ~= nil
	end
	return (url:match("^%.?%.?/") ~= nil) and url:find("[^./]") ~= nil
end

-- What keeps a typed remote from being saved, or nil.
local function remote_problem(url)
	if G.credential_url(url) then return CREDENTIAL end
	if url ~= "" and not G.complete_remote(url) then return INCOMPLETE end
	return nil
end

local function set_remote(st, form, url, done)
	request(st, form, { "remote", "set", url }, true, done)
end

-- The remote field has no Save: it saves on ⏎, and when a tap leaves it for Push or the
-- history, or closes the sheet, with a URL typed since it opened that differs from the
-- remote. A refused URL keeps its cause at the field; the next close then closes. So
-- does an incomplete one, which Kit refuses itself and never sends.
local function remote_changed(form, s)
	local url = remote_url(form)
	return url ~= "" and not G.credential_url(url) and url ~= (if s and s.remote then s.remote.url else nil)
end

-- An incomplete URL stops the save that leaving would make: its cause shows at the
-- field and the text stays; the next close or tap goes on without it. True when stopped.
local function remote_refused(form)
	local problem = remote_problem(remote_url(form))
	if not problem then return false end
	form.problem, form.remote_dirty = problem, nil
	return true
end

local function save_remote(st, form, after)
	form.remote_dirty = nil
	set_remote(st, form, remote_url(form), function(r)
		form.saved, form.saved_n = r.remote, (form.saved_n or 0) + 1
		if after then after() end
	end)
end

-- Typing ends the last refusal and checks the URL for credentials as it changes; an
-- incomplete URL shows its cause only when Kit would save it.
local function remote_edited(form)
	form.error, form.saved, form.remote_dirty = nil, nil, true
	form.problem = if G.credential_url(remote_url(form)) then CREDENTIAL else nil
end

local function list_outside(st, form)
	request(st, form, { "outside" }, false, function(raw)
		form.files, form.token, form.stale = raw.files or {}, raw.token, nil
	end)
end

-- The first page of the history list, or with `older` the page after the one shown.
local function policy_log(st, form, older)
	local args = { "policy", "log" }
	if older then table.insert(args, "--before"); table.insert(args, form.log_next) end
	request(st, form, args, false, function(raw)
		local commits = raw.commits or {}
		if older then
			for _, entry in commits do table.insert(form.log, entry) end
		else form.log = commits end
		form.log_next = if raw.more and type(raw.next) == "string" then raw.next else nil
	end)
end

-- A commit or push that succeeded closes its sheet: the state chip names the result until the next change or
-- until Kit closes (`G.state`).
local function settle(st, form, result)
	st.git.result = result
	if st.git.form == form then show(st, nil) end
end

local function push(st, form)
	form.screen = "push"
	request(st, form, { "push" }, true, function(raw)
		if raw.pushed then settle(st, form, "Pushed " .. (raw.branch or "") .. " · " .. G.short(raw.commit)) end
	end)
end

function G.act(st, act, value)
	local g = st.git
	if not g then return false end
	local form = g.form
	if act:sub(1, 6) ~= "kit-g-" then
		-- A Git sheet is modal.
		return form ~= nil
	end
	local verb = act:sub(7)
	local s = g.status
	if verb == "close" then
		if g.busy then return true end
		if form and form.screen == "repo" and form.remote_dirty and remote_changed(form, s) then
			if not remote_refused(form) then save_remote(st, form, function() show(st, nil) end) end
		else show(st, nil) end
		return true
	end
	if g.busy then return true end
	if form and form.screen == "repo" and (verb == "push" or verb == "history") and form.remote_dirty and remote_changed(form, s) then
		if not remote_refused(form) then save_remote(st, form, function() G.act(st, act, value) end) end
		return true
	end
	if not form and not available(st) then return true end
	if verb == "setup" and s and not s.repo and not s.inside then
		show(st, { screen = "setup", remote = buffer(s.suggested or ""), suggested = s.suggested ~= nil })
	elseif verb == "open" and s and s.repo then
		show(st, { screen = "repo", remote = buffer(if s.remote then s.remote.url else s.suggested or "") })
	elseif verb == "retry" and s and s.repo and value then
		local entry
		for _, p in s.pending or {} do if p.id == value then entry = p end end
		if not entry then return true end
		local f = { screen = "retry", id = value, reason = entry.reason, secrets = entry.secrets }
		show(st, f)
	elseif verb == "outside" and s and s.repo then
		local f = { screen = "outside" }
		show(st, f)
		list_outside(st, f)
	elseif verb == "sweep" and s and s.repo and s.policy and s.policy.enabled then
		local f = form or { screen = "policy" }
		show(st, f)
		request(st, f, { "policy" }, true, function(raw)
			f.swept = raw.commits or {}
			-- The chip's Commit is done; Spheres file history stays open where it was asked from there, or where
			-- the file holds a secret that Kit did not commit.
			if form or raw.policy and raw.policy.secret then policy_log(st, f)
			else settle(st, f, "Committed " .. plural(#f.swept, "change", "changes")) end
		end)
	elseif verb == "history" and s and s.repo then
		local f = { screen = "policy" }
		show(st, f)
		policy_log(st, f)
	elseif verb == "push" and s and s.repo and s.remote then
		local f = form or { screen = "push" }
		show(st, f)
		push(st, f)
	elseif not form then return true
	elseif verb == "init" and form.screen == "setup" and not form.problem then
		local url = remote_url(form)
		if remote_refused(form) then return true end
		request(st, form, { "init" }, true, function(raw)
			form.screen, form.init = "done", raw
			if url ~= "" then
				set_remote(st, form, url, function(r) form.remote_set = r.remote end)
			end
		end)
	elseif verb == "remote" and form.screen == "repo" then
		if remote_changed(form, s) and not remote_refused(form) then save_remote(st, form) end
	elseif verb == "unremote" and form.screen == "repo" and s and s.remote then
		request(st, form, { "remote", "remove" }, true, function()
			form.saved, form.remote_dirty, form.problem = nil, nil, nil
			Edit.set(form.remote, s.suggested or "")
		end)
	elseif verb == "do-retry" and form.screen == "retry" then
		request(st, form, { "retry", form.id }, true, function(raw)
			local git = raw.git or {}
			if git.state == "not-committed" then
				form.reason, form.secrets = git.reason, git.secrets
				form.error = git.reason or "Kit could not commit the change"
			else settle(st, form, if git.state == "unchanged" then "Already committed" else "Committed · " .. G.short(git.commit)) end
		end)
	elseif verb == "commit" and form.screen == "outside" and form.token then
		request(st, form, { "outside", form.token }, true, function(raw)
			settle(st, form, "Committed " .. plural(#(raw.files or {}), "file", "files") .. " · " .. G.short(raw.commit))
		end)
	elseif verb == "review" and form.screen == "outside" then list_outside(st, form)
	elseif verb == "keep" and form.screen == "policy" and s and s.policy and not s.policy.enabled then
		request(st, form, { "policy", "start" }, true, function(raw)
			-- A Start that finds history on (or finishes one stopped after its commit) returns no commit.
			if raw.policy and raw.policy.enabled then form.started = raw.commit or true
			else refused(form, raw, raw.reason or "Kit could not keep spheres file history") end
		end)
	elseif verb == "stop" and form.screen == "policy" and s and s.policy and s.policy.enabled then
		request(st, form, { "policy", "stop" }, true, function() form.started, form.stopped = nil, true end)
	elseif verb == "older" and form.screen == "policy" and form.log and form.log_next then policy_log(st, form, true)
	elseif verb == "restore" and form.screen == "policy" and value then
		-- Only a commit from the list: Kit never restores a typed ID.
		for _, entry in form.log or {} do
			if entry.commit == value then
				show(st, nil)
				Write.restore_policy(st, value)
				break
			end
		end
	elseif verb == "live" and st.model.policy_path then
		st.callbacks.open(st.model.policy_path)
	elseif verb == "move" and value then
		-- Move to secrets leaves the Git sheet for slice 8's draft, on exactly the field the hit names.
		local field = G.field(st, (form.secrets or {})[tonumber(value) or 0])
		if field and Write.secret_move(st, field) then show(st, nil) end
	elseif verb == "file" and value and st.model.kit_folder then
		st.callbacks.open(st.model.kit_folder .. "/" .. value)
	end
	return true
end

function G.event(st, ev)
	local form = st.git and st.git.form
	if not form or not form.remote or not ev.id:match("%.kit%-git%..-%.remote%.editor$") then return false end
	if ev.ev == "focus" then form.focus = true; st.callbacks.focus(ev.id); return true end
	if ev.ev == "edit" then
		if not st.git.busy and Edit.native(form.remote, ev, true) == "changed" then remote_edited(form) end
		return true
	end
	return false
end

function G.key(st, key)
	local form = st.git and st.git.form
	if not form then return false end
	local plain = not key.ctrl and not key.meta and not key.alt
	if plain and key.name == "escape" then G.act(st, "kit-g-close"); return true end
	if plain and key.name == "tab" then return false end
	if form.remote and (form.screen == "setup" or form.screen == "repo") and not st.git.busy then
		if plain and key.name == "enter" then G.act(st, if form.screen == "setup" then "kit-g-init" else "kit-g-remote")
		elseif key.name ~= "enter" and #(key.text or "") <= 2048 and Edit.key(form.remote, key) == "changed" then remote_edited(form) end
	end
	return plain
end

function G.leave(st)
	if st.git then
		st.git.result = nil
		if not st.git.busy then st.git.form = nil end
	end
end

-- View ----------------------------------------------------------------

local function line(text, key, class)
	return U.text("kit-ro" .. (if class then " " .. class else ""), text, key)
end

local function field(label, value, key, mono)
	return U.div("kit-field", { U.text("kit-fl", label, "label"), U.text("kit-ro" .. (if mono then " is-mono" else ""), value, "value") }, key)
end

-- `problem`: what is wrong with the text, at the field (C17). `saved`: a count that
-- pops a check beside the label once for each save (keyed by it, so a reload plays none).
local function editor(label, buf, key, placeholder, problem, saved)
	return U.div("kit-field", {
		if saved then U.div("kit-fl kit-fl-ok", { U.text("", label, "t"), U.icon("check") }, "label-" .. saved)
			else U.text("kit-fl", label, "label"),
		U.node("editor", {
			key = "editor", role = "kit-in-m", text = buf.text, cursor = Edit.cursor16(buf), anchor = Edit.anchor16(buf),
			placeholder = placeholder,
		}),
		if problem then U.text("kit-write-error", problem, "error") else nil,
	}, key)
end

-- The current MCP field a Git secret hit names, checked again against the
-- secret status: same file, line, server, group and key. Nil for a hit in a
-- past commit, in a file that is not MCP, or with no single field.
function G.field(st, secret)
	if not secret or secret.commit or not secret.server or not st.model.kit_folder then return nil end
	local file = st.model.kit_folder .. "/" .. secret.path
	local status = st.secrets and st.secrets.status
	for _, f in (status and status.findings) or {} do
		if f.path == file and f.line == secret.line and f.server == secret.server
			and f["in"] == secret["in"] and f.key == secret.key then return f end
	end
	return nil
end

-- A secret that blocks a commit or a push: file, line, and the ways out.
-- Move to secrets shows only for a current MCP field the secrets sheet can
-- move; a hit in a past commit says that editing the file cannot remove it.
function G.secret_rows(st, secrets, button)
	local rows = {}
	for i, secret in secrets or {} do
		local where = secret.path .. " · line " .. tostring(secret.line)
			.. (if secret.commit then " · " .. secret.commit else "")
		-- The snapshot is not live: the secret is in the spheres file itself.
		local live = secret.path == "policy/spheres.json" and not secret.commit
		local acts = { button("open", "Open in editor", if live then "kit-g-live" else "kit-g-file=" .. secret.path, "kit-link") }
		if G.field(st, secret) then table.insert(acts, button("move", "Move to secrets", "kit-g-move=" .. i, "kit-link")) end
		local cells = {
			U.text("kit-fl", "Plaintext secret" .. (if secret.category then " · " .. tostring(secret.category):gsub("-", " ") else ""), "label"),
			U.text("kit-ro is-mono", where, "value"),
		}
		if secret.commit then
			table.insert(cells, U.text("kit-ro", "The value is in commit " .. secret.commit
				.. ". Editing the file now does not remove it from the history.", "history"))
		end
		table.insert(cells, U.div("kit-acts kit-links", acts, "acts"))
		table.insert(rows, U.div("kit-field", cells, "secret-" .. i))
	end
	return rows
end

local CHANGE = { added = "Added", changed = "Changed", removed = "Removed" }

function G.sheet(st, button, overlay)
	local g = st.git
	local form = g.form
	if not form or not st.model then return nil end
	local s = g.status or {}
	local close = "kit-g-close"
	local busy = g.busy ~= nil
	local body, foot, title, icon = {}, {}, "Git", "branch"
	local folder = Model.short(st.model.kit_folder, st.model.home)
	if form.screen == "setup" then
		title = "Set up Git"
		table.insert(body, line("Kit starts a Git history in the Kit folder and writes .gitignore. Each Apply then becomes one commit.", "why"))
		table.insert(body, line("Kit commits only .gitignore now. Files already in the Kit folder show as outside changes, and you commit them after you read the list.", "outside"))
		table.insert(body, editor("Remote (optional)", form.remote, "remote", "Any Git URL; leave empty for no remote", form.problem))
		if form.suggested then table.insert(body, line("Suggested from your Git settings.", "hint", "kit-fl")) end
		foot = { button("init", "Set up Git", if busy or form.problem then nil else "kit-g-init", "is-primary") }
	elseif form.screen == "done" then
		title = "Set up Git"
		local init = form.init or {}
		table.insert(body, line(if init.committed then "Git is set up. Kit committed .gitignore · " .. G.short(init.commit)
			else "Git is set up. Kit could not make the first commit: " .. (init.reason or "Git refused"), "result"))
		for i, w in init.warnings or {} do table.insert(body, line(w, "warn-" .. i)) end
		if form.remote_set then table.insert(body, field("Remote", form.remote_set.url, "remote", true)) end
		if (s.outside or 0) > 0 then
			table.insert(body, line("Outside changes: " .. plural(s.outside, "file", "files") .. ". Commit them after you read the list.", "outside"))
		end
		foot = { if (s.outside or 0) > 0 then button("outside", "Review outside changes", "kit-g-outside", "is-primary") else nil }
	elseif form.screen == "repo" then
		table.insert(body, field("Branch", (s.branch or "Detached") .. " · " .. (if s.head then G.short(s.head) else "No commits"), "head", true))
		if s.remote and s.ahead then
			table.insert(body, field("Not pushed", if s.ahead == 0 then "Nothing to push" else plural(s.ahead, "commit", "commits"), "ahead"))
		end
		-- The field's own refusal shows under it, not at the foot of the sheet.
		table.insert(body, editor("Remote", form.remote, "remote", "Any Git remote URL", form.problem or form.error,
			if form.saved then form.saved_n else nil))
		-- The history link sits with its state, so the foot keeps one row.
		table.insert(body, U.div("kit-field", { U.text("kit-fl", "Spheres file", "label"), U.text("kit-ro", G.policy_text(s.policy), "value"),
			U.div("kit-acts kit-links", { button("history", "Spheres file history", "kit-g-history", "kit-link") }, "acts") }, "policy"))
		foot = { if s.remote then button("unremote", "Remove remote", if busy then nil else "kit-g-unremote") else nil,
			if s.remote then button("push", "Push", if busy then nil else "kit-g-push", "is-primary") else nil }
	elseif form.screen == "policy" then
		title = "Spheres file history"
		local policy = s.policy or {}
		table.insert(body, field("State", G.policy_text(policy), "state"))
		if OWNERS[policy.owner] then table.insert(body, field("Owner", OWNERS[policy.owner], "owner")) end
		if st.model.policy_path then table.insert(body, field("File", Model.short(st.model.policy_path, st.model.home), "file", true)) end
		-- State already says History on: the result names only the first commit.
		if type(form.started) == "string" then table.insert(body, line("First snapshot committed · " .. G.short(form.started), "result")) end
		if form.stopped then table.insert(body, line("History off. Past commits stay in Git.", "result")) end
		if form.swept then table.insert(body, line("Committed " .. plural(#form.swept, "change", "changes"), "result")) end
		if policy.enabled then
			table.insert(body, line("Kit commits a copy of the spheres file after each change. Git never writes the file itself.", "why"))
			if policy.gap then table.insert(body, line("The file changed outside Kit. Review the changes, then commit them.", "gap")) end
			foot = { button("stop", "Stop history", if busy then nil else "kit-g-stop"),
				if policy.gap or policy.secret then button("outside", "Review changes", "kit-g-outside") else nil,
				if (policy.pending or 0) > 0 and not policy.secret then button("sweep", "Commit", if busy then nil else "kit-g-sweep", "is-primary") else nil }
		elseif policy.owner ~= "none" then
			table.insert(body, line("Kit can commit a copy of the spheres file after each change. The file stays where it is.", "why"))
			foot = { button("keep", "Keep spheres file history", if busy then nil else "kit-g-keep", "is-primary") }
		end
		-- Past snapshots, newest first: a tap drafts a restore from that commit. Kept after Stop.
		if form.log and #form.log > 0 then
			table.insert(body, line("Restore from a past commit", "log-head", "kit-fl"))
			for i, entry in form.log do
				local when = if type(entry.when) == "string" then entry.when:sub(1, 16):gsub("T", " ") else ""
				local full = (entry.short or G.short(entry.commit)) .. " · " .. (entry.subject or "")
				local pill = button("restore", G.clip(full, LOG_WIDTH), if busy then nil else "kit-g-restore=" .. entry.commit, "kit-link")
				pill.p.title = full
				table.insert(body, U.div("kit-field", {
					U.text("kit-fl", when .. (if entry.outside then " · Outside" else ""), "label"), pill,
				}, "log-" .. i))
			end
			if form.log_next then
				table.insert(body, U.div("kit-acts kit-links", { button("older", "Show older", if busy then nil else "kit-g-older", "kit-link") }, "older"))
			end
		elseif form.log then table.insert(body, line("No spheres file commits yet.", "log-none")) end
	elseif form.screen == "retry" then
		title = "Applied, not committed"
		table.insert(body, line("Kit applied this change, but the commit failed. Retry commits it without applying it again.", "why"))
		if form.reason then table.insert(body, field("Reason", form.reason, "reason")) end
		foot = { button("retry", "Retry commit", if busy then nil else "kit-g-do-retry", "is-primary") }
	elseif form.screen == "outside" then
		title = "Commit outside changes"
		table.insert(body, line("These files in the Kit folder changed outside Kit. The commit holds them as they are now.", "why"))
		local blocked = false
		for i, file in form.files or {} do
			if file.policy then
				local cells = {
					U.text("kit-fl", "Spheres file: changed outside Kit" .. (if file.intent then " (includes " .. file.intent .. ")" else ""), "label"),
					button("path", if st.model.policy_path then Model.short(st.model.policy_path, st.model.home) else "Spheres file",
						if st.model.policy_path then "kit-g-live" else nil, "kit-link"),
				}
				if file.secret then
					blocked = true
					table.insert(cells, U.text("kit-ro", "It holds a plaintext secret. Remove the value from the file, then review again.", "secret"))
				elseif file.diffWithheld then
					table.insert(cells, U.text("kit-ro", "Kit does not show the changes: the committed version holds a plaintext secret. The commit holds the file as it is now; a push still refuses the older commit.", "withheld"))
				elseif file.diff then
					table.insert(cells, U.div("kit-field", G.diff_lines(file.diff), "diff"))
				end
				-- Commit discards the writes Kit could not finish: say so, and name each one.
				if type(file.discard) == "string" then
					local names = {}
					for _, write in file.interrupted or {} do table.insert(names, write.intent) end
					table.insert(cells, U.text("kit-ro", "Commit: " .. file.discard
						.. (if #names > 0 then " (" .. table.concat(names, "; ") .. ")" else ""), "discard"))
				end
				table.insert(body, U.div("kit-field", cells, "file-" .. i))
			else
				table.insert(body, U.div("kit-field", {
					U.text("kit-fl", (CHANGE[file.change] or file.change) .. (if file.kit then " · applied, not committed" else ""), "label"),
					button("path", file.path, if file.change ~= "removed" then "kit-g-file=" .. file.path else nil, "kit-link"),
				}, "file-" .. i))
			end
		end
		if form.files and #form.files == 0 then table.insert(body, line("Nothing changed outside Kit.", "none")) end
		foot = {
			if blocked or (form.error and not form.secrets) then button("review", "Review again", if busy then nil else "kit-g-review") else nil,
			-- An empty list has nothing to commit: no foot.
			if form.files and #form.files == 0 then nil
			else button("commit", "Commit", if busy or blocked or not form.token then nil else "kit-g-commit", "is-primary") }
	elseif form.screen == "push" then
		title = "Push"
		if busy then table.insert(body, line("Pushing to " .. (if s.remote then s.remote.url else "origin") .. "…", "busy"))
		elseif form.push then
			table.insert(body, line("Push rejected: " .. (form.push.reason or "Git refused"), "result", "kit-write-error"))
			if form.push.detail then table.insert(body, field("Git says", form.push.detail, "detail", true)) end
			table.insert(body, line("Nothing changed in the Kit folder.", "local"))
		end
		foot = { if not busy then button("push", "Push again", "kit-g-push", "is-primary") else nil }
	end
	if form.secrets and #form.secrets > 0 then
		table.insert(body, line("A plaintext secret blocks this. Move it to secrets, or remove it, then try again.", "secret-why"))
		for _, row in G.secret_rows(st, form.secrets, button) do table.insert(body, row) end
	end
	if form.error and not form.push and form.screen ~= "repo" then table.insert(body, U.text("kit-write-error", form.error, "error")) end
	if folder then table.insert(body, 1, U.text("kit-meta-p", folder, "folder")) end
	local clean = {}
	for i = 1, table.maxn(foot) do if foot[i] then table.insert(clean, foot[i]) end end
	-- The Git button shows only when nothing waits, so each sheet of a waiting step leads to the remote and the history.
	if not busy and #clean > 0 and (form.screen == "push" or form.screen == "outside" or form.screen == "retry" or form.screen == "policy") then
		table.insert(clean, 1, button("open", "Remote and history", "kit-g-open", "kit-link"))
	end
	if busy then table.insert(clean, U.wait_spinner(title)) end
	-- The outside list, the Git sheet (its remote URL) and the history sheet (its footer) need the wider sheet.
	local wide = form.screen == "outside" or form.screen == "repo" or form.screen == "policy"
	return overlay("kit-git", title, icon, close, { U.div("kit-ib", body, "ib") }, clean, not wide)
end

return G
