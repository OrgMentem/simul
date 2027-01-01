--!strict
-- An omp that runs without Simul's extension (omp/simul-feed.ts): it writes no
-- feed, so its card has no live to-dos, cache facts or guesses. The window
-- half judges it (`look`); the row in Settings › Alerts › Updates, its review,
-- the card's menu and the context line's tip say so. Never Claude Code or
-- Codex: only a local omp has a launch.
local C = require("./contracts")
local OmpAgent = require("./omp_agent")
local U = require("./view_ui")

local Bare = {}

Bare.WORDS = "Runs without Simul's extension"
Bare.GUIDE = "https://github.com/OrgMentem/simul/blob/main/docs/install.md#add-the-omp-feed"
-- A new omp writes its first feed some seconds after its start, and the host
-- reads it after that. A busy Mac takes longer.
Bare.AFTER_S = 60

-- A pane can change sessions without changing its process.
local since: { [number]: { pid: number, file: string, at: number } } = {}

function Bare.keep(live: { [number]: boolean })
	for pane in since do
		if not live[pane] then since[pane] = nil end
	end
end

-- `last`: this session had a feed that ended, so the omp that wrote it has the
-- extension. One that resumed the session since can run without.
-- An omp started with `--no-extensions` is the user's choice, and a restart
-- with the same arguments changes nothing.
function Bare.look(agent: any, facts: C.TurnFacts?, now: number): boolean
	local launch = agent.launch
	if launch == nil or launch.file == nil or agent.sleep == "asleep" or agent.remote ~= nil
		or facts == nil or facts.feed ~= nil or (facts.last ~= nil and (facts.last.pid == nil or facts.last.pid == launch.pid))
		or table.find(launch.argv, "--no-extensions") ~= nil then
		since[agent.pane] = nil
		return false
	end
	local file = agent.omp_session_file or launch.file
	local seen = since[agent.pane]
	if seen == nil or seen.pid ~= launch.pid or seen.file ~= file or now < seen.at then
		seen = { pid = launch.pid, file = file, at = now }
		since[agent.pane] = seen
	end
	return now - seen.at >= Bare.AFTER_S
end

-- The pane's session file is a profile hint, not a reason to assume it
-- inherited Tern's environment. A custom session store says nothing about
-- the extension directory. XDG stores have the profile name but not its config.
function Bare.profile(agent: any, getenv: (string) -> string?): string?
	local launch = agent.launch
	for _, arg in launch.argv do
		if arg == "--session-dir" or string.sub(arg, 1, 14) == "--session-dir=" then return nil end
	end
	local file = agent.omp_session_file or launch.file
	local root = string.match(file, "^(/.+)/sessions/[^/]+/[^/]+%.jsonl$")
		or string.match(file, "^(/.+)/sessions/[^/]+%.jsonl$")
	if root == nil then return nil end
	if string.sub(root, -6) == "/agent" or root == OmpAgent.dir(getenv) then return root end
	if getenv("XDG_DATA_HOME") == nil then return nil end
	local name = string.match(root, "/omp/profiles/([^/]+)$") or "default"
	local function env(key: string): string?
		if key == "OMP_PROFILE" then return name end
		if key == "PI_CODING_AGENT_DIR" or key == "PI_PROFILE" then return nil end
		return getenv(key)
	end
	if OmpAgent.sessions(env, function(path) return path == root end) == root .. "/sessions" then
		return (OmpAgent.dir(env))
	end
	return nil
end

-- The row under the update row; nil when every omp has the extension.
function Bare.settings_row(list: C.List?): any?
	if list == nil then return nil end
	local n, guide, review = 0, false, false
	local none = not list.facts.has_extension
	for _, agent in list.agents do
		local omp = agent.omp
		if omp ~= nil and agent.state ~= "exited" then
			if not omp.bare then none = false; continue end
			n += 1
			-- Unknown profiles (including older lists) need both choices.
			guide = guide or omp.no_extension ~= false
			review = review or omp.no_extension ~= true
		end
	end
	if n == 0 then return nil end
	local actions = {}
	if guide then table.insert(actions, U.button("guide", "Install guide", "bare-guide")) end
	if review then table.insert(actions, U.button("review", "Review", "bare-review")) end
	return U.div("ar-set ar-choice-setting", {
		U.div("ar-set-b", {
			U.text("ar-set-l", if none and not review then "No omp has Simul's extension"
				else U.plural(n, "omp agent runs", "omp agents run") .. " without Simul's extension", "l"),
			U.text("ar-set-h", if guide then "Without it, cards show no live to-dos, cache or suggested replies"
				elseif n == 1 then "Its card shows no live to-dos, cache or suggested replies until it restarts"
				else "Their cards show no live to-dos, cache or suggested replies until they restart", "h"),
		}, "b"),
		U.div("ar-set-r", actions, "r"),
	}, "bare")
end

return Bare
