--!strict
-- Read the selection before Show Simul changes panes. Only the roster's
-- host needs the selected text; never put it in a URL or a shared kv key.
local Model = require("./model")
local Notes = require("./notes")
local Quote = {}

Quote.CHORD, Quote.ACT = "ctrl+cmd+alt+q", "quote-selection"

function Quote.markdown(text: string?): string?
	if type(text) ~= "string" or string.find(text, "%S") == nil then return nil end
	local lines: { string } = {}
	for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
		if string.sub(line, -1) == "\r" then line = string.sub(line, 1, -2) end
		table.insert(lines, line)
	end
	if string.sub(text, -1) == "\n" and lines[#lines] == "" then table.remove(lines) end
	local out: { string } = {}
	for _, line in lines do table.insert(out, "> " .. line) end
	return table.concat(out, "\n") .. "\n\n"
end

local function status(cx: any, roster: number?, text: string)
	if roster then
		pcall(function()
			cx.session:event(roster, { ev = "action", id = "main.app", act = "quote-status", value = text })
		end)
	end
end

-- A direct action event to the block carries the text only while the call
-- runs (nothing is stored). The roster is on the host that holds the agent.
local function send(cx: any, roster: number, agent: any, text: string?)
	local quoted = Quote.markdown(text)
	if quoted == nil then
		status(cx, roster, "Select text in an omp chat first")
		return
	end
	pcall(function()
		cx.session:event(roster, {
			ev = "action", id = "main.app", act = "quote-insert",
			value = tern.json.encode({ pane = agent.pane, text = quoted }),
		})
	end)
end

function Quote.register(api: any, list: (any) -> { any }, show: (any) -> number?)
	local function open(cx: any, pane: number?, text: string?)
		local agent = if pane then Model.by_pane(list(cx), pane) else nil
		local roster = show(cx)
		if not roster then return end
		if not agent or agent.program ~= "omp" then
			status(cx, roster, "Select text in an omp chat first")
		elseif text ~= nil then
			send(cx, roster, agent, text)
		else
			-- A click on the waiting badge: no selection is to quote,
			-- the roster just opens that card's reply field.
			pcall(function()
				cx.session:event(roster, { ev = "action", id = "main.app", act = "quote-open", value = tostring(agent.pane) })
			end)
		end
	end
	local function run(cx: any)
		local ok, s = pcall(function() return cx.session:selection(nil, { max_chars = 4000 }) end)
		if ok and s and s.source and s.source.chat and string.find(s.text, "%S") then
			open(cx, s.pane, s.text)
		else
			open(cx, nil, nil)
		end
	end
	api.command({
		id = Quote.ACT,
		title = "Quote selection into reply",
		description = "Insert text selected in an omp chat into that agent’s reply field in Simul.",
		icon = "selection",
		keys = if api.runtime.os == "macos" then { Quote.CHORD } else {},
		run = run,
	})
	api.route.link(function(link: any, cx: any)
		if link.url ~= "tern-simul://quote-selection" then return nil end
		if type(cx.session) ~= "table" then return nil end
		run(cx)
		return { handled = true }
	end)
	pcall(function()
		api.on("annotation", function(ev: any, cx: any)
			if not Notes.clicked(ev) then return nil end
			open(cx, ev.pane, nil)
			return true
		end)
	end)
end


return Quote
