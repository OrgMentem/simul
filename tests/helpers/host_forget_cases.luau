--!nonstrict
-- What the host half keeps of a pane's transcript (lib/transcript.luau's
-- memos) once the pane's link goes (host.luau): an omp that quit after an
-- aborted turn leaves no reason behind to drop the pane for.
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok host forget: " .. name)
end

function Cases.run()
	H.tern.on = function() end
	H.tern.pane = { list = function() return { { pane = 5, title = "omp" } } end }
	H.tern.json.decode = json.decode
	H.values.tern = "/opt/tern"
	local row, fails = "", false
	H.tern.process.run = function(argv, _opts, callback)
		local inspect = argv[2] == "inspect"
		local out = if inspect then '{"panes":[{"pane":5' .. row .. "}]}" else ""
		if callback then callback({ status = if inspect and not fails then 0 else 1, stdout = out, stderr = "" }, H.cx) end
	end
	local host = require("../../host")
	local Transcript = require("../../lib/transcript")
	-- One inspect, and the tick after it.
	local function look(with: string)
		row = with
		H.clock += 11000
		host.tick()
		H.clock += 2000
		host.tick()
	end
	local omp = ',"program":"zsh","omp_session_file":"/s/a.jsonl"'
	local function said()
		local function message(id, value)
			return { type = "message", id = id, timestamp = "2026-12-25T10:00:00.000Z", message = value }
		end
		Transcript.parse(5, {
			message("a", { role = "user", content = "migrate" }),
			message("b", { role = "assistant", stopReason = "aborted", content = { { type = "text", text = "I will drop the old table now." } } }),
		}, nil, 0)
	end
	local function kept(): boolean
		return Transcript.full_final_text(5) ~= nil
	end

	look(omp)
	said()
	check("the omp pane links and has its reply", host.links()[5] ~= nil and kept())

	fails = true
	look("")
	look("")
	check("failed looks keep it", kept())
	fails = false

	look(',"program":"zsh"')
	check("a link missing for one look keeps it", host.links()[5] == nil and kept())
	look(omp)
	look(omp)
	check("and the link that returns keeps it", host.links()[5] ~= nil and kept())

	for _, state in { ',"program":"omp","exited":0', ',"program":"omp","hibernated":true' } do
		look(state)
		look(state)
		look(state)
		check("a pane listed as " .. state .. " keeps it", kept())
		look(omp)
	end

	look(',"program":"claude"')
	look(',"program":"claude"')
	check("another program in the pane forgets the omp's reply", not kept(), Transcript.full_final_text(5))
end

return Cases
