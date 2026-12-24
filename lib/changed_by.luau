--!strict
-- Names, on each changed file in Tern's review and git views, the open omp
-- agent whose newest change of it is not committed yet (tools/changed-by.sh
-- reads omp's change logs), takes you to that agent, and quotes picked lines
-- into its reply. Badges and quoting need Tern 1.0.3; an older Tern has the
-- file menu only.
local Model = require("./model")
local simul = require("./simul")

local ChangedBy = {}

local FRESH_MS = 5000
local GAP_MS = 3000 -- at most one start of a root's run in this time
local SETTLE_MS = 250 -- a new git block learns its root a moment later
local AGENTS_MS = 2000 -- the first poll of the agents has run by then
local RETRY_MS = 1000 -- for a git block that refused its badges
local RUN_MS = 10000
local LOST_MS = 15000 -- a run that has not answered by then never will
local DROP_MS = 10000 -- a menu that waited longer does nothing any more
local MAX_FILES = 2000
local MAX_BADGES = 512
local BADGE_CHARS = 8
local EXCERPT_CHARS = 4000
local FILE_BYTES = 2097152

export type Hooks = {
	agents: () -> { any },
	jump: (cx: any, pane: number, session: number?) -> (),
	quote: (cx: any, pane: number, text: string) -> (),
}

export type Lines = { side: "old" | "new", from: number, to: number, quote: string? }

type Change = { file: string, at: number }
type Repo = {
	changes: { [string]: { Change } }, -- by path, newest first
	files: { string }, -- the paths of `changes`, in Tern's order
	at: number?, -- when the data was read
	started: number?,
	running: boolean,
	runs: number, -- the number of the newest run: an older one's answer is ignored
	due: boolean, -- a run waits out GAP_MS
	again: boolean,
	missed: boolean, -- an agent finished while its git view was in a hidden tab
	waiting: { (cx: any, answered: boolean) -> () }, -- menus
	badged: { [number]: boolean }, -- panes that hold this plugin's badges
	retrying: { [number]: boolean }, -- panes with a timer to try them again
}

-- The badge of a file: the newest agent's short name, and how many more
-- changed it. Tern takes 1 to 8 characters and no control character.
function ChangedBy.badge(title: string, agents: number): string
	local more = if agents > 1 then " +" .. (agents - 1) else ""
	local name = string.gsub(simul.short_title(title), "%s+", " ")
	name = string.gsub(name, "%c", "")
	name = string.gsub(name, "\xC2[\x80-\x9F]", "")
	name = simul.clip(name, BADGE_CHARS - #more)
	return (if name == "" then "omp" else name) .. more
end

local function chars(text: string): number
	return utf8.len(text) or #text
end

local function plain(line: string): string
	return (string.gsub(line, "\r$", ""))
end

-- What a reply gets for picked lines: where they are, then the lines in a code
-- fence. `quote` is the text of line `to` only, so the other lines come from
-- `disk`, the file as it is now, and only while its line `to` still says so.
function ChangedBy.excerpt(path: string, lines: Lines, disk: string?): string
	local from, to = lines.from, lines.to
	local span = if from == to then tostring(from) else `{from}-{to}`
	local head = if lines.side == "old"
		then `{path} (removed line{if from == to then "" else "s"} {span})`
		else `{path}:{span}`
	local quote = lines.quote
	if quote == nil then
		return head
	end
	quote = plain(quote)
	local picked = { quote }
	if lines.side == "new" and disk ~= nil then
		local all = string.split(disk, "\n")
		local last = all[to]
		if last ~= nil and string.sub(last, 1, #quote) == quote then
			picked = {}
			for i = from, to do
				table.insert(picked, plain(all[i]))
			end
		end
	end
	local longest, size = 0, 0
	for _, line in picked do
		size += chars(line) + 1
		for ticks in string.gmatch(line, "`+") do
			longest = math.max(longest, #ticks)
		end
	end
	local fence = string.rep("`", math.max(3, longest + 1))
	local language = string.match(path, "[^/]%.([%a%d]+)$") or ""
	local room = EXCERPT_CHARS - chars(head) - 2 * #fence - #language - 2
	local out = { head, fence .. language }
	if size <= room then
		table.move(picked, 1, #picked, 3, out)
	else
		local used = 2 -- the "…" line
		for _, line in picked do
			used += chars(line) + 1
			if used > room then
				break
			end
			table.insert(out, line)
		end
		table.insert(out, "…")
	end
	table.insert(out, fence)
	return table.concat(out, "\n")
end

local picking: ((cx: any) -> boolean)? = nil

-- For the quote command: when the focused pane is a review with picked lines
-- (without a pick, Tern's review gives the cursor's line), quotes them as the
-- line menu does and returns true.
function ChangedBy.picked(cx: any): boolean
	return if picking then picking(cx) else false
end

local function hosts(cx: any): { any }
	local ok, list = pcall(function()
		return cx.hosts:list()
	end)
	return if ok then list else {}
end

local function local_panes(cx: any): { [number]: boolean }
	local out: { [number]: boolean } = {}
	for _, host in hosts(cx) do
		if host.kind == "local" then
			for _, pane in host.panes do
				out[pane] = true
			end
		end
	end
	return out
end

-- Whether a menu's repository is on this machine. Without a pane only the
-- host's name says so, and a remote host can share it.
local function here(cx: any, info: any): boolean
	if info.pane ~= nil then
		return local_panes(cx)[info.pane] == true
	end
	local named, is_local = 0, false
	for _, host in hosts(cx) do
		if host.name == info.host then
			named += 1
			is_local = host.kind == "local"
		end
	end
	return named == 1 and is_local
end

local function is_git(info: any, panes: { [number]: boolean }): boolean
	return info.kind == "git" and panes[info.pane] == true and type(info.path) == "string" and info.path ~= ""
end

local function git_views(cx: any): { any }
	local panes = local_panes(cx)
	local out = {}
	for _, info in cx.session:panes() do
		if is_git(info, panes) then
			table.insert(out, info)
		end
	end
	return out
end

-- Asked at every focus change: the hosts are listed only for a git block.
local function git_view(cx: any, pane: number): any
	local info = cx.session:pane(pane)
	return if info and info.kind == "git" and is_git(info, local_panes(cx)) then info else nil
end

local function review_of(cx: any, pane: number): any
	local ok, review = pcall(function()
		return cx.git:review(pane)
	end)
	return if ok then review else nil
end

local function has_leaf(node: any, pane: number): boolean
	return node.pane == pane
		or (node[1] ~= nil and has_leaf(node[1], pane))
		or (node[2] ~= nil and has_leaf(node[2], pane))
end

-- A review that covers its tab closes once another tab shows, and a block
-- opened beside it lands under it: it gets a tab of its own first. A
-- Workplane's tiles are in no split either, but cover nothing.
local function keep_open(cx: any, pane: number?)
	if pane == nil then
		return
	end
	pcall(function()
		local tab = cx.session:tab_of(pane)
		local layout = if tab then cx.session:layout(tab) else nil
		if not layout or layout.root.kind == "workplane" or has_leaf(layout.root, pane) then
			return
		end
		for _, float in layout.floats do
			if float.pane == pane then
				return
			end
		end
		cx.layout:move_to_new_tab(pane)
	end)
end

local function newer(a: Change, b: Change): boolean
	return a.at > b.at
end

function ChangedBy.register(api: any, hooks: Hooks)
	picking = nil
	-- No `/bin/sh` on Windows, and no processes on iOS.
	if api.runtime.os == "windows" or api.runtime.os == "ios" then
		return
	end

	local repos: { [string]: Repo } = {}

	local function state(root: string): Repo
		local repo = repos[root]
		if repo == nil then
			repo = { changes = {}, files = {}, running = false, runs = 0, due = false, again = false, missed = false, waiting = {}, badged = {}, retrying = {} }
			repos[root] = repo
		end
		return repo :: Repo
	end

	local function stale(repo: Repo): boolean
		return repo.at == nil or api.now() - (repo.at :: number) >= FRESH_MS
	end

	-- A lost answer (Tern before 1.0.3 can lose git's under a timer) must not
	-- hold its root for ever.
	local function busy(repo: Repo): boolean
		return repo.running and api.now() - (repo.started :: number) < LOST_MS
	end

	-- The open omp agents of this machine, by session file and in list order.
	local function sessions(cx: any): ({ [string]: any }, { any })
		local panes = local_panes(cx)
		local by_file: { [string]: any }, list = {}, {}
		for _, agent in hooks.agents() do
			local file = agent.omp_session_file
			if agent.program == "omp" and type(file) == "string" and string.match(file, "^/[^\t\n]*%.jsonl$") and panes[agent.pane] and not by_file[file] then
				by_file[file] = agent
				table.insert(list, agent)
			end
		end
		return by_file, list
	end

	-- The agents still open among those that changed a file, newest first.
	local function changed_by(changes: { Change }?, by_file: { [string]: any }): { { agent: any, at: number } }
		local out = {}
		for _, change in changes or {} do
			local agent = by_file[change.file]
			if agent then
				table.insert(out, { agent = agent, at = change.at })
			end
		end
		return out
	end

	local badge: (cx: any, root: string, repo: Repo, pane: number) -> ()

	-- A git block that shows its history or a commit refuses the badges, and no
	-- event tells when it shows its changes again: while you can see it, try
	-- again. A focus on it starts this anew.
	local function retry(root: string, repo: Repo, pane: number)
		if repo.retrying[pane] then
			return
		end
		repo.retrying[pane] = true
		api.timer(RETRY_MS, function(cx: any)
			repo.retrying[pane] = nil
			if repos[root] ~= repo then
				return
			end
			local info = git_view(cx, pane)
			local focused = cx.session:focused()
			if info and info.path == root and focused and info.tab == cx.session:tab_of(focused) then
				badge(cx, root, repo, pane)
			end
		end)
	end

	function badge(cx: any, root: string, repo: Repo, pane: number)
		local by_file = sessions(cx)
		local files: { [string]: { badge: string } }, count = {}, 0
		for _, path in repo.files do
			local found = changed_by(repo.changes[path], by_file)
			if #found > 0 then
				files[path] = { badge = ChangedBy.badge(found[1].agent.name, #found) }
				count += 1
				if count == MAX_BADGES then
					break
				end
			end
		end
		if count == 0 and not repo.badged[pane] then
			return
		end
		local ok, taken = pcall(function()
			return cx.git:annotate(pane, { repo = root, source = { kind = "worktree" }, files = if count > 0 then files else nil })
		end)
		if ok and taken then
			repo.badged[pane] = if count > 0 then true else nil
		elseif ok and not review_of(cx, pane) then
			-- A review is not tried again: `review_changed` tells of each switch.
			retry(root, repo, pane)
		end
	end

	local request: (cx: any, root: string, repo: Repo) -> ()

	local function run(cx: any, root: string, repo: Repo)
		repo.running, repo.again, repo.missed = true, false, false
		repo.started = api.now()
		repo.runs += 1
		local number = repo.runs

		-- `changes` is nil when the run failed: what was known stays.
		local function finish(now_cx: any, changes: { [string]: { Change } }?, files: { string }?)
			repo.running = false
			if changes then
				repo.changes, repo.files, repo.at = changes, files :: { string }, api.now()
				if repos[root] == repo then
					for _, info in git_views(now_cx) do
						if info.path == root then
							badge(now_cx, root, repo, info.pane)
						end
					end
				end
			end
			local waiting = repo.waiting
			repo.waiting = {}
			for _, act in waiting do
				act(now_cx, changes ~= nil)
			end
			if repo.again and repos[root] == repo then
				request(now_cx, root, repo)
			end
		end

		local function failed(now_cx: any, why: any)
			api.log.warn("simul: cannot see who changed the files", root, tostring(why))
			finish(now_cx, nil, nil)
		end

		local function read(now_cx: any, status: any)
			local paths: { string }, seen: { [string]: boolean } = {}, {}
			for _, list in { status.staged, status.unstaged, status.conflicts } do
				for _, file in list do
					local path = file.path
					if #paths < MAX_FILES and not seen[path] and not string.find(path, '[\t\n"\\]') then
						seen[path] = true
						table.insert(paths, path)
					end
				end
			end
			local _, agents = sessions(now_cx)
			if #paths == 0 or #agents == 0 then
				finish(now_cx, {}, {})
				return
			end
			local input = {}
			for i, agent in agents do
				table.insert(input, `S\t{i}\t{agent.omp_session_file}\n`)
			end
			for _, path in paths do
				table.insert(input, `P\t{path}\n`)
			end
			local ok, err = pcall(api.process.run, { "/bin/sh", api.plugin.dir .. "/tools/changed-by.sh", root }, { stdin = table.concat(input), timeout_ms = RUN_MS }, function(result: any, done_cx: any)
				if number ~= repo.runs then
					return
				end
				if result.status ~= 0 or result.timed_out then
					failed(done_cx, result.stderr)
					return
				end
				local changes: { [string]: { Change } } = {}
				for line in string.gmatch(result.stdout, "[^\n]+") do
					local n, at, path = string.match(line, "^(%d+)\t(%d+)\t(.+)$")
					local agent = if n then agents[tonumber(n) :: number] else nil
					if agent then
						local list = changes[path :: string] or {}
						changes[path :: string] = list
						table.insert(list, { file = agent.omp_session_file, at = tonumber(at) :: number })
					end
				end
				local files = {}
				for _, path in paths do
					if changes[path] then
						table.sort(changes[path], newer)
						table.insert(files, path)
					end
				end
				finish(done_cx, changes, files)
			end)
			if not ok then
				failed(now_cx, err)
			end
		end

		local ok, pending = pcall(function()
			return cx.git:status(root)
		end)
		if not ok then
			failed(cx, pending)
			return
		end
		require("./step").next(pending, function(status: any, err: any, now_cx: any)
			if number ~= repo.runs then
				return
			end
			if status then
				read(now_cx, status)
			else
				failed(now_cx, err)
			end
		end)
	end

	function request(cx: any, root: string, repo: Repo)
		if busy(repo) then
			repo.again = true
			return
		end
		if repo.due then
			return
		end
		local wait = if repo.started then repo.started + GAP_MS - api.now() else 0
		if wait <= 0 then
			run(cx, root, repo)
			return
		end
		repo.due = true
		api.timer(wait, function(now_cx: any)
			repo.due = false
			-- Its git views may have closed meanwhile: then only a menu can
			-- still want the run.
			if repos[root] == repo or #repo.waiting > 0 then
				run(now_cx, root, repo)
			end
		end)
	end

	-- A git view that opened or shows something else: old data is read again,
	-- which badges every view of the root; fresh data only badges this one.
	local function look(cx: any, pane: number)
		local info = git_view(cx, pane)
		if info == nil then
			return
		end
		local repo = state(info.path)
		if repo.missed or stale(repo) then
			request(cx, info.path, repo)
		else
			badge(cx, info.path, repo, pane)
		end
	end

	-- Runs `act` with the agent that changed the file of a menu: the only one,
	-- or the one you pick.
	local function choose(cx: any, info: any, act: (cx: any, agent: any) -> ())
		if not here(cx, info) then
			cx:toast("info", "Simul can only do this for a repository on this machine")
			return
		end
		local repo = state(info.root)
		local function offer(now_cx: any)
			local found = changed_by(repo.changes[info.path], (sessions(now_cx)))
			if #found == 0 then
				now_cx:toast("info", "No open agent changed this file", "Simul names an agent until its change is committed.")
			elseif #found == 1 then
				act(now_cx, found[1].agent)
			else
				local items = {}
				for _, one in found do
					table.insert(items, { label = one.agent.name, detail = Model.age(os.time() - one.at // 1000, true), agent = one.agent })
				end
				require("./step").next(now_cx:pick({ items = items, placeholder = "Choose an agent", icon = "sparkle" }), function(item: any, _err: any, picked_cx: any)
					if item then
						act(picked_cx, item.agent)
					end
				end)
			end
		end
		if not stale(repo) then
			offer(cx)
			return
		end
		local asked = api.now()
		table.insert(repo.waiting, function(now_cx: any, answered: boolean)
			if api.now() - asked > DROP_MS then
				return
			end
			if answered then
				offer(now_cx)
			else
				now_cx:toast("info", "Simul could not read who changed this file")
			end
		end)
		if not busy(repo) then
			request(cx, info.root, repo)
		end
	end

	-- A menu's lines carry no text: it comes from the review that shows them.
	local function quote_lines(cx: any, lines: any)
		local quote: string? = nil
		-- The file holds what a diff shows only for unstaged changes: elsewhere
		-- its line `to` can match by chance and the lines before it differ.
		local on_disk = false
		if lines.pane ~= nil then
			local review = review_of(cx, lines.pane)
			local picked = if review and review.path == lines.path then review.lines else nil
			if picked and picked.side == lines.side and picked.from == lines.from and picked.to == lines.to then
				quote = picked.quote
				on_disk = review.source.kind == "worktree" and review.source.side ~= "staged"
			end
		end
		local disk: string? = nil
		if on_disk and lines.side == "new" then
			local ok, text = pcall(api.fs.read, lines.root .. "/" .. lines.path, FILE_BYTES)
			disk = if ok then text else nil
		end
		local text = ChangedBy.excerpt(lines.path, { side = lines.side, from = lines.from, to = lines.to, quote = quote }, disk)
		choose(cx, lines, function(now_cx: any, agent: any)
			keep_open(now_cx, lines.pane)
			hooks.quote(now_cx, agent.pane, text)
		end)
	end

	-- A Tern before 1.0.3 raises for this event: it has no review to read and
	-- no badges.
	local modern = pcall(function()
		api.on("review_changed", function(ev: any, cx: any)
			look(cx, ev.pane)
		end)
	end)

	-- A git view takes the focus back after its menu's `run` returns, so the
	-- work waits for a timer.
	pcall(function()
		api.git.file_item({
			id = "changed-by",
			title = "Show the agent that changed this",
			icon = "sparkle",
			run = function(file: any)
				api.timer(0, function(cx: any)
					choose(cx, file, function(now_cx: any, agent: any)
						-- The Files pane names no block, but a review can
						-- cover the tab that the jump leaves.
						keep_open(now_cx, file.pane or now_cx.session:focused())
						hooks.jump(now_cx, agent.pane, agent.session)
					end)
				end)
			end,
		})
	end)
	if not modern then
		return
	end
	pcall(function()
		api.git.line_item({
			id = "quote-lines",
			title = "Quote into the agent’s reply",
			icon = "text-quote",
			run = function(lines: any)
				api.timer(0, function(cx: any)
					quote_lines(cx, lines)
				end)
			end,
		})
	end)

	picking = function(cx: any): boolean
		local ok, pane = pcall(function()
			return cx.session:focused()
		end)
		local review = if ok and pane then review_of(cx, pane) else nil
		if not review or not review.lines or not review.path then
			return false
		end
		local lines = review.lines
		local info = { pane = pane, root = review.repo, path = review.path, side = lines.side, from = lines.from, to = lines.to }
		api.timer(0, function(now_cx: any)
			quote_lines(now_cx, info)
		end)
		return true
	end

	pcall(function()
		api.on("git_changed", function(ev: any, cx: any)
			for _, info in git_views(cx) do
				if info.path == ev.repo then
					request(cx, ev.repo, state(ev.repo))
					return
				end
			end
		end)
	end)
	api.on("pane_created", function(ev: any)
		api.timer(SETTLE_MS, function(cx: any)
			look(cx, ev.pane)
		end)
	end)
	api.on("focus", function(ev: any, cx: any)
		if next(repos) ~= nil then
			for _, info in git_views(cx) do
				local repo = repos[info.path]
				if repo and repo.missed and info.tab == ev.tab and info.pane ~= ev.pane then
					look(cx, info.pane)
				end
			end
		end
		look(cx, ev.pane)
	end)
	-- omp logs what a shell command changed only when the command ends.
	api.on("agent_finished", function(_ev: any, cx: any)
		local focused = cx.session:focused()
		local tab = if focused then cx.session:tab_of(focused) else nil
		if tab == nil then
			return
		end
		local asked: { [string]: boolean } = {}
		for _, info in git_views(cx) do
			if info.tab ~= tab then
				state(info.path).missed = true
			elseif not asked[info.path] then
				asked[info.path] = true
				request(cx, info.path, state(info.path))
			end
		end
	end)
	api.on("pane_closed", function(ev: any, cx: any)
		if next(repos) == nil then
			return
		end
		local views, open = git_views(cx), {} :: { [string]: boolean }
		for _, info in views do
			open[info.path] = true
		end
		for root, repo in repos do
			repo.badged[ev.pane] = nil
			if not open[root] then
				repos[root] = nil
			end
		end
		-- The closed pane may be an agent's: its name comes off the files.
		for _, info in views do
			local repo = repos[info.path]
			if repo then
				badge(cx, info.path, repo, info.pane)
			end
		end
	end)

	-- The git views a reload finds open: a reload drops their badges. The agents
	-- may not be read yet, so then the look waits once.
	local function load_views(cx: any)
		local asked: { [string]: boolean } = {}
		for _, info in git_views(cx) do
			if not asked[info.path] then
				asked[info.path] = true
				request(cx, info.path, state(info.path))
			end
		end
	end
	api.timer(0, function(cx: any)
		if #hooks.agents() > 0 then
			load_views(cx)
		else
			api.timer(AGENTS_MS, load_views)
		end
	end)
end

return ChangedBy
