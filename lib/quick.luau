--!strict
-- Quick actions (0.91.0; user, 2026-11-11, after the quick prototype: "card
-- a, settings p", and "add your recommendations"): one list of actions in the
-- settings (Contracts.read_actions), each shown on a card while any of its
-- states holds. Pure: the card's row and the settings page draw from here
-- (lib/v_quick.luau); the roster sends (roster.luau do_quick).
--
-- A chip flags what is special about a send: a slash command's name (`btw`,
-- unless the label names the command already), `steer` for text to a
-- working agent, a clock for a send that waits for the turn's end (a command
-- omp refuses while it works, lib/commands.luau `check`, or an action set to
-- go after the turn), `guess` for "yes" while the phrase rules, not the
-- classifier, found the question.

local C = require("./contracts")
local Commands = require("./commands")

local Quick = {}

-- A reply this long or longer (code points of its final message, about 100
-- words) counts as long. The feed gives the whole length; without one the
-- card's message, which the list cuts at C.LIMIT.text (600), is all there
-- is, so the bar stays under that cut.
Quick.LONG = 560
Quick.CONTEXT = 0.6

-- omp 18.18.8's own commands (2026-11-11): the built-ins its RPC lists
-- (`get_available_commands`, source "builtin") and the TUI-only ones its docs
-- name (omp://slash-command-internals.md, omp://session-operations-*).
-- Extension, skill and prompt commands come from the feed
-- (list.facts.commands).
local OMP_COMMANDS: { [string]: boolean } = {}
for name in string.gmatch(
	"add-dir advisor browser changelog compact computer context dirs dump effort export extended-context fast force "
		.. "forget-approvals fresh handoff jobs marketplace mcp memory model modelpreset move pin plugins prewalk ratchet "
		.. "reload-plugins remove-dir rename retry security session shake share skillful slow ssh stats switch todo tools "
		.. "trace unpin usage wt "
		.. "btw new clear delete fork resume branch tree seance pause plan goal loop vibe settings extensions hotkeys help "
		.. "theme copy open collab leave exit quit restart title",
	"%S+"
) do
	OMP_COMMANDS[name] = true
end

-- The states that the phrase rules decide while the classifier is off.
-- Stuck comes from a blocked to-do (a signal) either way: the classifier
-- answers asks, awaits or done, never blocked (Reasons.classify_reason).
Quick.RULED = { asks = true, offers = true } :: { [string]: boolean }

-- Whether the classifier's requests are all optional (`required` false): what
-- the agent offers, not what it needs.
function Quick.only_offers(agent: C.Agent): boolean
	local r = agent.reason
	if r == nil or r.source ~= "classifier" or r.requests == nil or #r.requests == 0 then
		return false
	end
	for _, q in r.requests do
		if q.required ~= false then
			return false
		end
	end
	return true
end

local function reply_chars(agent: C.Agent): number
	if agent.turn_chars ~= nil then
		return agent.turn_chars
	end
	local text = agent.text or ""
	return utf8.len(text) or #text
end

-- Whether state `when` holds for this agent now.
function Quick.holds(when: C.When, agent: C.Agent): boolean
	local k = if agent.reason ~= nil then agent.reason.kind else nil
	local idle = agent.state == "idle"
	if when == "working" then
		return agent.state == "working"
	elseif when == "context" then
		return (agent.context or 0) >= Quick.CONTEXT and (idle or agent.state == "working")
	elseif not idle then
		return false
	elseif when == "asks" then
		-- The classifier says asks for every request, offers included; an
		-- offer is a request with required false. So asks needs one that is
		-- required (or no word on it), and offers holds when every request
		-- is optional (the phrase rules still say offers).
		return k == "unsure" or (k == "asks" and not Quick.only_offers(agent))
	elseif when == "offers" then
		return k == "offers" or (k == "asks" and Quick.only_offers(agent))
	elseif when == "failed" then
		return k == "failed"
	elseif when == "blocked" then
		return k == "blocked"
	elseif when == "long" then
		return reply_chars(agent) >= Quick.LONG
	end
	return true
end

function Quick.fits(a: C.QuickAction, agent: C.Agent): boolean
	for _, w in a.when do
		if Quick.holds(w, agent) then
			return true
		end
	end
	return false
end

-- Whether an action shows only when the agent asks something.
local function asks_only(a: C.QuickAction): boolean
	if #a.when == 0 then
		return false
	end
	for _, w in a.when do
		if w ~= "asks" then
			return false
		end
	end
	return true
end

export type Item = { n: number, a: C.QuickAction }

-- The actions this card shows, in list order. `marked`: the card marks two or
-- more requests on its reply (lib/v_asks.luau), which answer each one by
-- name, so an action that shows only when it asks ("yes", "no") is left out
-- (user, 2026-11-11: yes and no only when the classifier is off or the turn
-- asks one thing).
function Quick.items(actions: { C.QuickAction }, agent: C.Agent, marked: boolean?): { Item }
	local out: { Item } = {}
	for n, a in actions do
		if Quick.fits(a, agent) and not (marked and asks_only(a)) then
			table.insert(out, { n = n, a = a })
		end
	end
	return out
end

-- The key of each button a card shows (action n -> k): the first
-- C.LIMIT.quick buttons. A working card has none (lib/route.luau: ⌃n sends a
-- quick action only to an agent that is not working).
function Quick.keys(agent: C.Agent, items: { Item }): { [number]: number }
	local out: { [number]: number } = {}
	if agent.state == "working" then
		return out
	end
	for i, it in items do
		if i > C.LIMIT.quick then
			break
		end
		out[it.n] = i
	end
	return out
end

-- The action that ⌃k sends on this card, or nil.
function Quick.at_key(actions: { C.QuickAction }, agent: C.Agent, marked: boolean?, k: number): number?
	for n, key in Quick.keys(agent, Quick.items(actions, agent, marked)) do
		if key == k then
			return n
		end
	end
	return nil
end

-- The agent's question for `{ask}`: the classifier's quote only (the phrase
-- rules take the last sentence with a "?" in the turn, which may be
-- rhetorical or answered already). The list cuts the quote at C.LIMIT.need;
-- a cut one ends at its last sentence end, else there is none, so "yes" never
-- agrees to half a sentence.
function Quick.question(agent: C.Agent?): string?
	local reason = if agent ~= nil then agent.reason else nil
	if reason == nil or reason.source ~= "classifier" or reason.need == nil then
		return nil
	end
	local need = string.match(reason.need, "^%s*(.-)%s*$") or ""
	if need == "" then
		return nil
	end
	if (utf8.len(need) or #need) < C.LIMIT.need then
		return need
	end
	local stop: number? = nil
	local from = 1
	while true do
		local at = string.find(need, "[%.%?!][\"”')%]]*%f[%s%z]", from)
		if at == nil then
			break
		end
		local tail = string.match(need, "^[%.%?!][\"”')%]]*", at) or ""
		stop = at + #tail - 1
		from = at + 1
	end
	return if stop ~= nil then string.sub(need, 1, stop) else nil
end

-- Whether `{ask}` in action `a` goes without the quote because the phrase
-- rules, not the classifier, found the question.
function Quick.guessed(a: C.QuickAction, agent: C.Agent): boolean
	local reason = agent.reason
	return string.find(a.prompt, "{ask}", 1, true) ~= nil and reason ~= nil and reason.source == "rules" and reason.kind == "asks"
end

-- What it sends to this agent: `{ask}` becomes its question in quotes, or
-- goes with the colon or dash before it when there is none.
function Quick.expand(prompt: string, agent: C.Agent?): string
	if string.find(prompt, "{ask}", 1, true) == nil then
		return prompt
	end
	local need = Quick.question(agent)
	if need ~= nil then
		return (string.gsub(prompt, "{ask}", function()
			return "“" .. need .. "”"
		end))
	end
	return (string.gsub(string.gsub(prompt, "%s*[:%-]?%s*{ask}", ""), "^%s*(.-)%s*$", "%1"))
end

-- Whether action `a` waits for the turn's end on a working agent: a command
-- omp refuses while it works, or text set to go after the turn.
function Quick.waits(a: C.QuickAction): boolean
	if Commands.parse(a.prompt) ~= nil then
		return Commands.check(a.prompt, true) == "hold"
	end
	return a.mode == "after"
end

-- A command's chip, unless the label already names it ("hand off" for
-- /handoff, "retry" for /retry).
local function command_chip(name: string?, label: string): string?
	if name == nil then
		return nil
	end
	local plain = string.gsub(string.lower(label), "[%s%-_]", "")
	return if plain == string.gsub(name, "[%-_]", "") then nil else name
end

export type Chip = { text: string, tone: string, held: boolean, title: string? }

-- The chip of action `a` on this card (nil: none).
function Quick.chip(a: C.QuickAction, agent: C.Agent): Chip?
	local working = agent.state == "working"
	local name = Commands.parse(a.prompt)
	if working and Quick.waits(a) then
		return {
			text = "", tone = "held", held = true,
			title = if name ~= nil then "omp refuses this while it works: it goes when the turn ends" else "goes when this turn ends (omp's queue)",
		}
	end
	local cmd = command_chip(name, a.label)
	if cmd ~= nil then
		return { text = cmd, tone = if cmd == "btw" then "btw" else "cmd", held = false }
	end
	if name == nil and working then
		return { text = "steer", tone = "steer", held = false }
	end
	if Quick.guessed(a, agent) then
		local need = if agent.reason ~= nil then agent.reason.need else nil
		return {
			text = "guess", tone = "guess", held = false,
			title = "the phrase rules guessed that it asks" .. (if need ~= nil and need ~= "" then ": “" .. need .. "”" else "") .. "; it goes without the quote",
		}
	end
	return nil
end

export type Note = { tone: string, text: string }

-- What omp does with what an action sends, as notes for its edit: tone
-- "warn" for a send that does not do what it seems to, "info" otherwise.
-- `known`: the extension, skill and prompt commands of the listed omps
-- (list.facts.commands; nil when no feed lists them).
function Quick.notes(prompt: string, known: { string }?): { Note }
	local out: { Note } = {}
	local name = Commands.parse(prompt)
	if name == nil then
		return out
	end
	local listed = OMP_COMMANDS[name] == true or string.sub(name, 1, 6) == "skill:"
	if not listed and known ~= nil then
		listed = table.find(known, name) ~= nil
	end
	if not listed then
		if known ~= nil then
			table.insert(out, { tone = "warn", text = "no omp here lists /" .. name .. ": unless a command file of yours adds it, the model gets it as text" })
		else
			table.insert(out, { tone = "info", text = "/" .. name .. " is not one of omp's own commands, and no omp here lists its extensions yet: unless one adds it, the model gets it as text" })
		end
		return out
	end
	local verdict, why = Commands.check(prompt, false)
	if verdict == "refuse" then
		table.insert(out, { tone = "warn", text = why or "omp would not run this" })
	elseif Commands.check(prompt, true) == "hold" then
		table.insert(out, { tone = "info", text = "omp refuses /" .. name .. " while it works: on a working card it waits for the turn's end" })
	elseif name == "btw" then
		table.insert(out, { tone = "info", text = "omp answers /btw beside the turn, also while it works" })
	end
	return out
end

-- The other action with the same label (case and spaces aside), or nil.
function Quick.same_label(actions: { C.QuickAction }, n: number, label: string): number?
	local want = string.lower(string.match(label, "^%s*(.-)%s*$") or "")
	if want == "" then
		return nil
	end
	for i, a in actions do
		if i ~= n and string.lower(a.label) == want then
			return i
		end
	end
	return nil
end

-- A card in one state, as the settings' preview draws it. `ruled`: the
-- classifier is off, so asks and offers come from the phrase rules.
function Quick.sample(when: C.When, ruled: boolean): C.Agent
	local a: any = { pane = 0, state = "idle", text = "", context = 0.3, lane = "idle", since = 0, title = "", project = "", cwd = "" }
	if when == "working" then
		a.state = "working"
	elseif when == "context" then
		a.context = 0.7
	elseif when == "long" then
		a.turn_chars = Quick.LONG
	elseif when ~= "turn" then
		a.reason = {
			kind = when,
			source = if when == "blocked" then "signal" elseif ruled and Quick.RULED[when] then "rules" else "classifier",
			need = "the agent's question",
		}
	end
	return a :: C.Agent
end

-- Whether any action shows on any finished turn (else a card whose reason is
-- missed or late shows no button).
function Quick.any_turn(actions: { C.QuickAction }): boolean
	for _, a in actions do
		if table.find(a.when, "turn" :: C.When) ~= nil then
			return true
		end
	end
	return false
end

return Quick
