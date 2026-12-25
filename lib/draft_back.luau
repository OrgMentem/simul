--!strict
-- omp clears its field again as it runs a slash command, after window.luau
-- `through_composer` put your draft back (omp 19.8.14 `clearSubmittedText`;
-- `#clearDraft` for an extension command). This looks a few times and puts
-- the draft into a field that is empty. It stops at any other text, in
-- another omp session, and once a new receipt shows that you sent the draft
-- in the pane.

local Actions = require("./actions")
local Ask = require("./ask")
local Commands = require("./commands")
local Feed = require("./feed")

local DraftBack = {}

-- The commands omp takes out of its field before it runs them (omp 19.8.14
-- `DETACHED_DRAFT_COMMANDS`): no later clear.
local DETACHED = table.freeze({ plan = true, vibe = true, precise = true, goal = true, ["guided-goal"] = true,
	tan = true, btw = true, omfg = true, handoff = true, cleanse = true })

local WAITS_MS = table.freeze({ 150, 450, 900 })

-- Call before `text` goes: nil when no later clear can take the draft `back`,
-- else what starts the looks once it went. `listed` is the pane's agent at
-- the send; `read` reads omp's composer with a callback's `cx`.
function DraftBack.watch(api: any, pane: number, text: string, back: string, listed: any): (((read: (cx: any) -> any) -> ())?)
	local name = Commands.parse(text)
	if back == "" or name == nil or (DETACHED :: any)[name] then
		return nil
	end
	-- The receipts in the feed of the pane's omp session (FEED.md §4.11).
	local function receipts(): { Feed.Receipt }
		local session = if listed ~= nil then listed.omp_session else nil
		if type(session) ~= "string" then
			return {}
		end
		return Feed.receipts(require("./remote_window").file(api, session, pane), session, os.time(), pane) or {}
	end
	local floor = 0
	for _, receipt in receipts() do
		floor = math.max(floor, receipt.key or receipt.at)
	end
	local function moved(cx: any): boolean
		local file = if listed ~= nil then listed.omp_session_file else nil
		local ok, items = pcall(function()
			return cx.agents:list()
		end)
		if type(file) == "string" and ok and type(items) == "table" then
			for _, item in items do
				if item.pane == pane then
					return type(item.omp_session_file) == "string" and item.omp_session_file ~= file
				end
			end
		end
		return false
	end
	local function sent(): boolean
		local fp, loose = Actions.fingerprint(back), Actions.loose(back)
		for _, receipt in receipts() do
			if (receipt.key or receipt.at) > floor and (receipt.fp == fp or (loose ~= nil and receipt.loose == loose)) then
				return true
			end
		end
		return false
	end
	return function(read: (cx: any) -> any)
		local function look(i: number)
			api.timer(WAITS_MS[i], function(cx: any?)
				if cx == nil or moved(cx) then
					return
				end
				local field = read(cx)
				if field ~= nil and field.text == "" then
					if not sent() then
						pcall(function()
							cx.session:event(pane, { ev = "edit", id = field.id, from = 0, to = 0, text = back, cursor = Ask.utf16_len(back), len = 0, sf = field.sf })
						end)
					end
				elseif (field == nil or field.text == back) and i < #WAITS_MS then
					look(i + 1)
				end
			end)
		end
		look(1)
	end
end

return DraftBack
