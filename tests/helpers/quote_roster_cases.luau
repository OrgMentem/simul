--!nonstrict
-- The text of "Interrupt and send" and a command held for the turn's end go by
-- themselves (roster.luau `send_stopped`), so a quote stays out of them.
local H = require("./focus_runtime")
local Model = require("../../lib/model")
local Quote = require("../../lib/quote")
local Reply = require("../../lib/reply")
local TextEdit = require("../../lib/textedit")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. tostring(detail) else ""))
	print("ok quote: " .. name)
end

function Cases.run(R)
	local function held(text, mode)
		local roster = R.init(H.cx, nil)
		roster.ui.view, roster.ui.lane = "agents", "needs"
		local list = table.clone(sample.list)
		list.at = os.time()
		R.adopt(roster, list, os.time())
		R.perform(roster, "head", "105", nil, nil)
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 105), os.time())
		TextEdit.set(draft.buf, text)
		if text ~= "" then R.send(roster, 105, nil, mode, nil, nil, nil, "field") end
		return roster, draft
	end

	local roster, draft = held("", nil)
	Quote.take(roster, 105, "> picked\n\n")
	check("a free field takes it", draft.buf.text == "> picked\n\n", draft.buf.text)

	roster, draft = held("", nil)
	TextEdit.set(draft.buf, "Why did it fail?")
	draft.predicted, draft.guesses = "Why did it fail?", { "Why did it fail?" }
	Quote.take(roster, 105, "> picked\n\n")
	check("omp's guess makes room for it", draft.buf.text == "> picked\n\n" and draft.predicted == nil, draft.buf.text)

	roster, draft = held("Stop and check the logs", "interrupt")
	check("the text waits for the stop", draft.stopping == true)
	Quote.take(roster, 105, "> picked\n\n")
	check("a text that waits for the stop stays as it is", draft.buf.text == "Stop and check the logs", draft.buf.text)

	roster, draft = held("/compact", nil)
	check("the command waits for the turn's end", draft.after_turn == true)
	Quote.take(roster, 105, "> picked\n\n")
	check("a command that waits for the turn's end stays as it is", draft.buf.text == "/compact", draft.buf.text)

	-- What covers the cards goes for a quote, as for Hyper+A; what you have
	-- open stays, and the quote says where it went. Never a field out of sight.
	local C = require("../../lib/contracts")
	local LANES = require("../../lib/layer_views").LANES
	local function from(set)
		local r = R.init(H.cx, nil)
		local list = table.clone(sample.list)
		list.at = os.time()
		R.adopt(r, list, os.time())
		r.ui.view = "agents"
		set(r)
		H.block.view(r, H.cx)
		r.ui.notice = nil
		return r
	end
	local function shows(r, words)
		local found, seen = false, {}
		local function walk(x)
			if type(x) ~= "table" or seen[x] then return end
			seen[x] = true
			for _, v in x do
				if type(v) == "string" and string.find(v, words, 1, true) then found = true end
				walk(v)
			end
		end
		walk(H.block.view(r, H.cx))
		return found
	end
	for name, set in {
		agents = function() end,
		projects = function(r) R.perform(r, "view-projects") end,
		["projects with agent lines"] = function(r)
			r.ui.layer_views = { agents = { row = table.clone(LANES) } }
			R.perform(r, "view-projects")
		end,
		["a project page"] = function(r) R.perform(r, "view-projects"); R.perform(r, "page-open", "ledger-app") end,
		Kit = function(r) R.perform(r, "view-kit") end,
	} do
		local r = from(set)
		Quote.take(r, 103, "> quoted words\n\n")
		check("a quote shows in its field from " .. name, shows(r, "quoted words") and r.ui.editing == 103 and r.ui.notice == nil, r.ui.view)
		r = from(set)
		Quote.take(r, 103, nil)
		check("a click on the badge opens the field from " .. name, r.ui.view == "agents" and C.card_on_screen(r.ui, 103) and r.ui.editing == 103, r.ui.view)
	end
	local covered = from(function(r) R.perform(r, "sheet-new") end)
	assert(covered.ui.sheet ~= nil, "no form is open")
	Quote.take(covered, 103, "> quoted words\n\n")
	check("the new-agent form stays, and the quote says where it went", covered.ui.sheet ~= nil and covered.ui.editing == nil and covered.ui.notice ~= nil
		and string.find(covered.ui.notice.text, "^Quoted into ") ~= nil and covered.ui.drafts["103"].buf.text == "> quoted words\n\n",
		covered.ui.notice and covered.ui.notice.text)

	local finding = from(function(r) R.perform(r, "head", "103"); R.perform(r, "search") end)
	assert(finding.ui.search_open == true, "find is not open")
	Quote.take(finding, 103, "> quoted words\n\n")
	H.block.key(finding, { name = "a", text = "a" }, H.cx)
	check("with find open, your next keys go behind the quote", finding.ui.drafts["103"].buf.text == "> quoted words\n\na", finding.ui.drafts["103"].buf.text)
	local Kit, Arena = require("../../lib/kit_state"), require("../../lib/kit_arena")
	local kit = from(function(r) R.perform(r, "view-kit") end)
	local st, layer = Kit.get(kit.ui), Arena.layer
	st.tour, st.form = nil, { screen = "attach", id = "x" }
	local form = st.form
	Arena.layer = function() return { k = "div", p = {}, c = {} } end
	Quote.take(kit, 103, "> quoted words\n\n")
	Arena.layer = layer
	check("Kit's own sheet stays, and the quote says where it went", (kit.ui :: any).arena_kit == true and Kit.get(kit.ui).form == form and kit.ui.editing == nil
		and kit.ui.notice ~= nil and string.find(kit.ui.notice.text, "^Quoted into ") ~= nil, kit.ui.notice and kit.ui.notice.text)

	-- Each member of a crew card, also one that its card does not show.
	for _, pick in { 101, 103 } do
		for _, pane in { 101, 103 } do
			local r = from(function(r)
				for _, a in r.list.agents do
					if a.pane == 101 or a.pane == 103 then a.state, a.dialog, a.reason, a.crew, a.program = "idle", nil, nil, 101, "omp" end
				end
				r.list.crews = { { root = 101, members = { 101, 103 }, edges = {}, lane = "idle", needs = {} } }
				R.perform(r, "crew-pick", "101:" .. pick)
				R.perform(r, "view-projects")
			end)
			Quote.take(r, pane, "> quoted words\n\n")
			check("a quote for " .. pane .. " of a crew that shows " .. pick, C.card_on_screen(r.ui, pane) and r.ui.editing == pane
				and r.ui.drafts[tostring(pane)].buf.text == "> quoted words\n\n" and r.ui.notice == nil, C.open_pane(r.ui))
		end
	end

	-- Kit covers a card that stays open in Projects.
	for _, kit in { false, true } do
		local r = from(function(r)
			r.ui.layer_views = { agents = { row = table.clone(LANES) } }
			R.perform(r, "view-projects")
			R.perform(r, "card", "101")
			assert(C.open_pane(r.ui) == 101, "the card does not open in Projects")
			H.clock += 2000
			if kit then R.perform(r, "view-kit") end
		end)
		check("a card is on screen " .. (if kit then "not behind Kit" else "in Projects"), C.card_on_screen(r.ui, 101) == not kit)
		H.block.event(r, { ev = "action", id = "main.app", act = require("../../lib/queue_open").DISMISS_ACT }, H.cx)
		local said = if r.ui.notice ~= nil then r.ui.notice.text else nil
		check("⌃⌥⌘n " .. (if kit then "leaves a card behind Kit" else "takes the card in Projects"), (said == "No card that needs you is open") == kit, said)
	end
end

return Cases
