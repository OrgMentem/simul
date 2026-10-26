--!strict
-- Synthetic agents only. No process, transcript, provider or user data is read.
local config = tern.getenv("TERN_CONFIG_DIR") or ""
local enabled = tern.getenv("AGENT_RADAR_FIXTURE") == "1"
	and string.sub(config, 1, #"/tmp/tern-sandbox/agent-radar/") == "/tmp/tern-sandbox/agent-radar/"
local fixture = { enabled = enabled }

function fixture.agents(): { any }
	local list = {}
	local states = { "waiting_input", "working", "idle", "idle", "working" }
	local names = { "Review agent", "Build agent", "Docs agent", "Test agent", "Search agent" }
	for i, state in states do
		local cwd = "/tmp/agent-radar-fixture/project-" .. tostring(i)
		table.insert(list, {
			pane = 9000 + i, state = state, name = names[i], project = "fixture-" .. tostring(i), cwd = cwd,
			model = "stub · no model", since = os.time() - 90 * i, focused = false, alert = false,
			from = if state == "idle" then "working" else nil,
			last_message = if state == "waiting_input" then "Choose the next fixture task." else "Synthetic agent state; no real omp runs.",
			context = { value = i * 0.18 }, program = "omp", latest = "0.70.0",
			launch = { pid = 9000 + i, version = "0.69.0", argv = { "stub-agent" }, cwd = cwd, file = cwd .. "/session.jsonl" },
		})
	end
	return list
end

return fixture
