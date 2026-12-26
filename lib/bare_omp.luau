--!strict
-- An omp that runs without Simul's extension (omp/simul-feed.ts): it writes no
-- feed, so its card has no live to-dos, cache facts or guesses. The window
-- half judges it (`look`); the row in Settings › Alerts › Updates, its review,
-- the card's menu and the context line's tip say so. Never Claude Code or
-- Codex: only a local omp has a launch.
local C = require("./contracts")
local U = require("./view_ui")

local Bare = {}

Bare.WORDS = "Runs without Simul's extension"
Bare.GUIDE = "https://github.com/OrgMentem/simul/blob/main/docs/install.md#add-the-omp-feed"
-- A new omp writes its first feed some seconds after its start, and the host
-- reads it after that. A busy Mac takes longer.
Bare.AFTER_S = 60

-- The process each pane was first seen to run without a feed, and when.
local since: { [number]: { pid: number, at: number } } = {}

-- `last`: this session had a feed that ended, so its omp has the extension.
-- An omp started with `--no-extensions` is the user's choice, and a restart
-- with the same arguments changes nothing.
function Bare.look(agent: any, facts: C.TurnFacts?, now: number): boolean
	local launch = agent.launch
	if launch == nil or launch.file == nil or agent.sleep == "asleep" or agent.remote ~= nil
		or facts == nil or facts.feed ~= nil or facts.last ~= nil or table.find(launch.argv, "--no-extensions") ~= nil then
		since[agent.pane] = nil
		return false
	end
	local seen = since[agent.pane]
	if seen == nil or seen.pid ~= launch.pid or now < seen.at then
		seen = { pid = launch.pid, at = now }
		since[agent.pane] = seen
	end
	return now - seen.at >= Bare.AFTER_S
end

function Bare.count(agents: { C.Agent }): number
	local n = 0
	for _, agent in agents do
		if agent.omp ~= nil and agent.omp.bare == true and agent.state ~= "exited" then n += 1 end
	end
	return n
end

-- The row under the update row; nil when every omp has the extension.
function Bare.settings_row(list: C.List?): any?
	local n = if list ~= nil then Bare.count(list.agents) else 0
	if list == nil or n == 0 then return nil end
	local none = list.facts.no_extension == true
	return U.div("ar-set ar-choice-setting", {
		U.div("ar-set-b", {
			U.text("ar-set-l", if none then "No omp has Simul's extension"
				else U.plural(n, "omp agent runs", "omp agents run") .. " without Simul's extension", "l"),
			U.text("ar-set-h", if none then "Without it, cards show no live to-dos, cache or suggested replies"
				elseif n == 1 then "Its card shows no live to-dos, cache or suggested replies until it restarts"
				else "Their cards show no live to-dos, cache or suggested replies until they restart", "h"),
		}, "b"),
		U.div("ar-set-r", {
			if none then U.button("guide", "Install guide", "bare-guide") else U.button("review", "Review", "bare-review"),
		}, "r"),
	}, "bare")
end

return Bare
