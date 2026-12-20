--!strict
-- Quick actions (0.91.0; user, 2026-11-11, after the quick prototype: "card
-- a, settings p", and "add your recommendations"): one list of actions in the
-- settings (Contracts.read_actions), each shown on a card while any of its
-- states holds. Pure: the card's row and the settings page draw from here
-- (lib/v_quick.luau); the roster sends (roster.luau do_quick).
--
-- A chip flags what is special about a send: a slash command's name (`btw`,
-- unless the label names the command already), `steer` for text to a
-- working agent, a clock for a send that waits for the turn's end (a held
-- context command, lib/commands.luau `check`, or an action set to go after
-- the turn). An action sends its text as written (0.91.1; user,
-- 2026-11-12: "have yes quick reply always just be \"yes\"").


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
Quick.RULED = { asks = true, offers = true, done = true } :: { [string]: boolean }

-- The requests of a classified turn that ask (decide, tell, sign in;
-- lib/asks.luau), required or not (0.186.0: no part of the card reads
-- `required`); nil for a reason with no requests (the phrase rules, a
-- signal).
local function asks_of(agent: C.Agent): { C.Request }?
	local r = agent.reason
	if r == nil or r.source ~= "classifier" or r.requests == nil then
		return nil
	end
	local out: { C.Request } = {}
	for _, q in r.requests do
		local g = C.request_group(q.kind)
		if (g == "decide" or g == "tell" or g == "sign_in") and (q.quote ~= "" or (q.need or "") ~= "") then
			table.insert(out, q)
		end
	end
	return out
end

-- The one ask of a classified turn, whatever steps and waits stand beside
-- it, or nil.
local function single(agent: C.Agent): C.Request?
	local r = agent.reason
	if r == nil or r.kind ~= "asks" then
		return nil
	end
	local asks = asks_of(agent)
	return if asks ~= nil and #asks == 1 then asks[1] else nil
end

-- Whether a plain "yes" or "no" would not answer a classified turn: it asks
-- nothing or two or more things, or its one ask is a pick between options,
-- an open question or a sign-in (which gets "done", lib/v_quick.luau). A
-- request with no `answer` (a turn classified before 0.96.0, a model that
-- left it out) counts as yes or no, and so does a reason with no requests
-- (the phrase rules).
function Quick.no_plain(agent: C.Agent): boolean
	local asks = asks_of(agent)
	if asks == nil then
		return false
	end
	local q = if #asks == 1 then asks[1] else nil
	return q == nil or q.answer == "choice" or q.answer == "open" or q.answer == "several" or C.request_group(q.kind) == "sign_in"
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
		-- The classifier says asks for every request, offers included: on a
		-- classified turn asks holds while it asks anything (decide, tell,
		-- sign in) and offers while it asks nothing (only steps and waits:
		-- "go"). The phrase rules say asks or offers themselves.
		local asks = if k == "asks" then asks_of(agent) else nil
		if asks ~= nil then
			return #asks > 0
		end
		return k == "unsure" or k == "asks"
	elseif when == "choice" then
		local q = single(agent)
		return q ~= nil and q.answer == "choice"
	elseif when == "open" then
		-- An ask that yes, no or a pick does not answer: two or more asks, or
		-- one open or pick-several ask. Not beside a sign-in: that gets
		-- "done", and "decide" would hand the sign-in to the agent.
		local asks = if k == "asks" then asks_of(agent) else nil
		if asks == nil or #asks == 0 then
			return false
		end
		for _, q in asks do
			if C.request_group(q.kind) == "sign_in" then
				return false
			end
		end
		local q = asks[1]
		return #asks > 1 or q.answer == "open" or q.answer == "several"
	elseif when == "done" then
		return k == "done"
	elseif when == "undone" then
		return k ~= "done"
	elseif when == "offers" then
		local asks = if k == "asks" then asks_of(agent) else nil
		if asks ~= nil then
			return #asks == 0
		end
		return k == "offers"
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
	-- A sleeping pane takes only a plain prompt (lib/actions.luau `fresh_ok`,
	-- `omp_runs`): another agent takes omp's code and continue texts as one.
	if agent.sleep == "asleep" then
		local text = C.reply_text(agent.program, a.prompt)
		local other = agent.omp_session == nil and type(agent.program) == "string" and agent.program ~= "omp"
		if C.is_command(text) and not ((C.runs_code(text) ~= nil or C.continues(text)) and other) then
			return false
		end
	end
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

-- The actions this card shows, in list order. `no_plain` (Quick.no_plain): a
-- plain "yes" or "no" would not answer the turn, so an action that shows only
-- when it asks is left out (user, 2026-11-11: yes and no only when the
-- classifier is off or the turn asks one thing; 2026-11-12: not for a pick
-- between options, which gets "decide" and "advise"; the marks,
-- lib/v_asks.luau, answer each request by name).
function Quick.items(actions: { C.QuickAction }, agent: C.Agent, no_plain: boolean?): { Item }
	-- An option the agent recommends stands for "decide", and the
	-- recommendation answers "advise" (0.128.0): actions that show only
	-- for a pick leave the row (lib/v_quick.luau draws the options).
	local q = single(agent)
	local starred = q ~= nil and q.answer == "choice" and q.options ~= nil and q.recommended ~= nil
	local out: { Item } = {}
	for n, a in actions do
		local pick_only = #a.when > 0
		for _, w in a.when do
			if w ~= "choice" and w ~= "open" then
				pick_only = false
			end
		end
		if Quick.fits(a, agent) and not (no_plain and asks_only(a)) and not (starred and pick_only) then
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
function Quick.at_key(actions: { C.QuickAction }, agent: C.Agent, no_plain: boolean?, k: number): number?
	for n, key in Quick.keys(agent, Quick.items(actions, agent, no_plain)) do
		if key == k then
			return n
		end
	end
	return nil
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
	local text = C.reply_text(agent.program, a.prompt)
	local name = Commands.parse(text)
	if working and (if name ~= nil then Commands.check(text, true) == "hold" else a.mode == "after") then
		return {
			text = "", tone = "held", held = true,
			title = if name ~= nil then "Simul sends the command after the turn" else "omp queues the message until the turn ends",
		}
	end
	local cmd = command_chip(name, a.label)
	if cmd ~= nil then
		return { text = cmd, tone = if cmd == "btw" then "btw" else "cmd", held = false }
	end
	if name == nil and working then
		return { text = "steer", tone = "steer", held = false }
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
	local name, args = Commands.parse(prompt)
	if name == nil then
		return out
	end
	local listed = OMP_COMMANDS[name] == true or string.sub(name, 1, 6) == "skill:"
	if not listed and known ~= nil then
		listed = table.find(known, name) ~= nil
	end
	if not listed then
		if known ~= nil then
			table.insert(out, { tone = "warn", text = "No agent lists /" .. name .. "; an agent without the command reads it as text" })
		else
			table.insert(out, { tone = "info", text = "omp does not list /" .. name .. " as built in; an agent without the command reads it as text" })
		end
		return out
	end
	local verdict, why = Commands.check(prompt, false)
	if verdict == "refuse" then
		table.insert(out, { tone = "warn", text = why or "omp cannot run this command" })
	elseif Commands.check(prompt, true) == "hold" then
		table.insert(out, { tone = "info", text = "For a working agent, Simul sends the command after the turn" })
	elseif Commands.is_handoff(name, args) then
		table.insert(out, { tone = "info", text = "omp prepares the handoff without stopping the turn" })
	elseif name == "btw" then
		table.insert(out, { tone = "info", text = "omp answers /btw without stopping the turn" })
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
	elseif when == "choice" then
		a.reason = {
			kind = "asks",
			source = "classifier",
			need = "The agent's question",
			requests = { { quote = "The agent's question", kind = "decide", need = "Pick one of its options", required = true, only_user = true, answer = "choice" } },
		}
	elseif when == "open" then
		a.reason = {
			kind = "asks",
			source = "classifier",
			need = "The agent's question",
			requests = { { quote = "The agent's question", kind = "decide", need = "Answer in words", required = true, only_user = true, answer = "open" } },
		}
	elseif when ~= "turn" and when ~= "undone" then
		a.reason = {
			kind = when,
			source = if when == "blocked" then "signal" elseif ruled and Quick.RULED[when] then "rules" else "classifier",
			need = "The agent's question",
		}
	end
	return a :: C.Agent
end

-- Whether any action shows on any finished turn (else a card whose reason is
-- missed or late shows no button).
function Quick.any_turn(actions: { C.QuickAction }): boolean
	for _, a in actions do
		if table.find(a.when, "turn" :: C.When) ~= nil or table.find(a.when, "undone" :: C.When) ~= nil then
			return true
		end
	end
	return false
end

return Quick
