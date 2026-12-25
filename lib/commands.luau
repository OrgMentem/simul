--!strict
-- omp slash commands sent from a card (user, 2026-11-11: "if i use /handoff
-- the card shows a message about something in the agents pane"). Pure: the
-- roster asks `check` before a send; lib/actions.luau sends the text and
-- reads what omp did from Simul's omp extension (omp/FEED.md §4.11-4.13:
-- the text's receipt, a compaction's run, a side question's run, the
-- feed's model after /switch), never from omp's words.
--
-- omp's surface, which Tern gives a plugin as TSP nodes
-- (`cx.session:surface`), gives only words for the card to show: omp's
-- notice after a command, or what the command opened. Probed in a Tern
-- 0.9.14 sandbox with a real omp 18.18.8 (haiku), 2026-11-11:
--   main   the transcript, one top-level node per entry, ids growing.
--          A refusal or a failure is a new `row` with role
--          `omp.notice.warning` or `omp.notice.error` (an icon, then a `text`
--          with omp's words: "Wait for the current response to finish or
--          abort it before handing off.", "Handoff failed: Nothing to hand
--          off (already compacted)", "Compaction failed: Nothing to compact
--          (session too small)"). A status is a `toast` with role
--          `omp.toast.status` ("Session-only model: openai-codex/gpt-6.1-terra.
--          Use ⌥M or /model for roles." after /switch). A compaction is a
--          `section` with role `omp.compaction`, its `head` spans "Handed-off ·
--          66K → 10K tokens", then a toast "Session compacted 1 time" and a
--          plain `text` "Context handed off and compacted in place". After a
--          compaction omp draws the transcript again with new ids and the
--          older notices are gone. A text omp does not run as a command
--          (`/model haiku`: its /model takes no name) is a new `omp.user` card.
--   layer  what a command opens: bare /model opens a `picker` titled "Models"
--          (omp's role assignment), drawn in the agent's pane.
-- omp's icons are private-use characters (Nerd Font glyphs), which a card
-- cannot draw: they are left out.

local C = require("./contracts")

local Commands = {}

-- What Simul knows of a command.
--   side     answers beside the turn; lib/btw.luau shows its answer
--   context  rewrites the context; only handoff can run beside a turn
--   other    anything else
export type Kind = "side" | "context" | "other"

local KINDS: { [string]: Kind } = {
	btw = "side",
	handoff = "context",
	compact = "context",
	shake = "context",
	["simul-uncompact"] = "context",
}

-- What the card says while a context command waits for its outcome.
local RUNNING: { [string]: string } = {
	handoff = "omp is handing off the context",
	compact = "omp is compacting the context",
	shake = "omp is shaking the context",
	["simul-uncompact"] = "omp is restoring the context",
}

-- How long a command's outcome is looked for, from its send (seconds): a
-- handoff or a compaction asks the model for a summary first.
local WAIT_S: { [Kind]: number } = { side = 30, context = 300, other = 30 }
-- Rows read for omp's words: the newest rows after the send, at most this many.
Commands.ROWS = 8
-- A text from omp shown on a card is cut at this many bytes.
Commands.TEXT = 240

-- The builtins Simul treats on their own. omp splits a command at its first
-- space or `:` (omp's `parseSlashCommand`), so `/compact:soft` is /compact
-- with `soft`; an extension's name keeps its colon (`/skill:writing`).
-- /model is not split: omp's /model takes a selector, so `/model:haiku` goes
-- to omp unchanged.
local SPLIT: { [string]: boolean } = { switch = true, compact = true, handoff = true, btw = true, shake = true }

-- The command's name (lower case) and the rest of the text: "/handoff focus"
-- gives "handoff", "focus", and "/compact:soft keep" gives "compact", "soft
-- keep". Nil for a text that is not a command.
function Commands.parse(text: string): (string?, string)
	local first, last = C.slash_bounds(text)
	if first == nil or last == nil then return nil, "" end
	local name = string.lower(string.sub(text, first + 1, last))
	-- A name the colon ends (`/switch:x/y`: the rest runs on past a name).
	if string.byte(text, last + 1) == 58 then
		return name, C.composer_body(text, last + 2)
	end
	local colon = string.find(name, ":", 1, true)
	if colon ~= nil and SPLIT[string.sub(name, 1, colon - 1)] then
		return string.sub(name, 1, colon - 1), C.composer_body(text, first + colon + 1)
	end
	return name, C.composer_body(text, last + 1)
end

-- Whether omp goes to another session for this command (19.8.14).
local LEAVES: { [string]: boolean } = { new = true, delete = true, resume = true, branch = true, rewind = true, fork = true }
function Commands.leaves_session(text: string): boolean
	local name, args = Commands.parse(text)
	return name ~= nil and (LEAVES[name] == true or (name == "session" and string.match(args, "^delete") ~= nil))
end

-- omp's /compact parser matches a mode only as the first whole token.
local function handoff_focus(args: string): number?
	if string.lower(string.sub(args, 1, 7)) ~= "handoff" then return nil end
	local focus = C.skip_composer_space(args, 8)
	return if #args == 7 or focus > 8 then focus else nil
end

-- Whether a compaction text Simul sends (`compaction_wire`) is omp's
-- `/handoff --local`: omp saves a brief and compacts nothing (omp 19.5.1
-- builtin-lifecycle.ts: name "handoff" and args trimmed equal "--local").
function Commands.is_local_handoff(wire: string?): boolean
	if wire == nil then return false end
	local name, args = Commands.parse(wire)
	return name == "handoff" and args == "--local"
end

-- Whether /switch arguments `args` name model `current` (the feed's `model`,
-- `provider/id`): the selector is the first word without a `:effort`
-- suffix, and it names the model when it equals the whole id or the part
-- after `provider/`, in any case (omp's selector match). A role name Simul
-- cannot resolve names no model here.
function Commands.switch_names(args: string, current: string?): boolean
	if current == nil then return false end
	local selector = string.match(args, "^%S+")
	if selector == nil then return false end
	selector = string.lower(string.gsub(selector, ":[^:/]*$", "") :: string)
	if selector == "" then return false end
	local model = string.lower(current)
	return selector == model or selector == string.match(model, "^[^/]+/(.+)$")
end

function Commands.is_handoff(name: string?, args: string): boolean
	return name == "handoff" or (name == "compact" and handoff_focus(args) ~= nil)
end

-- The text Simul sends to omp for a compaction (`name` and `args` from
-- Commands.parse, `args` trimmed as omp's composer trims), or nil for
-- another command: `/handoff [focus]` for a handoff, else `/compact` and its
-- arguments. Only omp's /handoff alias detaches the submitted draft before
-- input hooks run: /compact handoff could clear the pane draft that Simul
-- restored. The text has no space at either end, so omp gets it as Simul
-- sent it (FEED.md §4.12).
function Commands.compaction_wire(name: string?, args: string): string?
	if name == "handoff" then
		return if args == "" then "/handoff" else "/handoff " .. args
	elseif name ~= "compact" then
		return nil
	end
	local focus = handoff_focus(args)
	if focus ~= nil then
		return if focus > #args then "/handoff" else "/handoff " .. string.sub(args, focus)
	end
	return if args == "" then "/compact" else "/compact " .. args
end

-- The text Simul sends to omp for slash command `text`, or nil for a text
-- that is not one: a compaction as `compaction_wire` gives it, else the text
-- itself trimmed at both ends as omp's composer trims it (`C.composer_body`),
-- with its newlines and indentation kept. So the text goes with no space at
-- either end, and its receipt's fingerprint is that of exactly this text
-- (FEED.md §4.11).
function Commands.wire(text: string): string?
	local name, args = Commands.parse(text)
	if name == nil then return nil end
	return Commands.compaction_wire(name, args) or C.composer_body(text, 1)
end

-- omp's compaction methods, as `/compact <mode>` takes them (omp 19.5.1), in
-- the order of omp's default `compaction.methodOrder` and with omp's own
-- names. A handoff goes as omp's /handoff alias (Commands.compaction_wire).
export type Method = { cmd: string, label: string }
Commands.COMPACT_METHODS = table.freeze({
	{ cmd = "compact remote", label = "Server compaction" },
	{ cmd = "compact snapcompact", label = "Snapcompact" },
	{ cmd = "handoff", label = "Handoff" },
	{ cmd = "compact spotlight", label = "Spotlight" },
	{ cmd = "compact shake", label = "Shake" },
	{ cmd = "compact smolscan", label = "Smolscan" },
	{ cmd = "compact soft", label = "Soft compaction" },
} :: { Method })

-- The method a compaction text that Simul sends (`compaction_wire`) asks for,
-- by the feed writer's rule (omp/simul-feed.ts `compactionAsked`, FEED.md
-- §4.12 `asked`): "handoff" for /handoff, the first word after /compact when
-- it names one of COMPACT_METHODS (in any case), else nil. A run's `asked`
-- must equal it for the send to claim the run. One exception: omp's
-- `/handoff --local` compacts nothing, so it claims no run and this returns
-- nil, while the feed writer still records `asked` "handoff" for it.
function Commands.asked(wire: string): string?
	local name, args = Commands.parse(wire)
	if Commands.is_local_handoff(wire) then return nil end
	if name == "handoff" then return "handoff" end
	if name ~= "compact" then return nil end
	local lower = string.lower(args)
	for _, method in Commands.COMPACT_METHODS do
		local word = string.match(method.cmd, "(%S+)$") :: string
		if string.sub(lower, 1, #word) == word and (#args == #word or C.skip_composer_space(args, #word + 1) > #word + 1) then
			return word
		end
	end
	return nil
end

-- The method that command `cmd` (without its slash) runs; nil for any other.
function Commands.compact_method(cmd: string): Method?
	for _, method in Commands.COMPACT_METHODS do
		if method.cmd == cmd then
			return method
		end
	end
	return nil
end

-- omp's name for compaction method `id` as omp's settings and feed give it
-- ("remote" -> "Server compaction"); `id` itself for a method Simul does not know.
function Commands.method_label(id: string): string
	for _, method in Commands.COMPACT_METHODS do
		if string.match(method.cmd, "(%S+)$") == id then
			return method.label
		end
	end
	return id
end

function Commands.kind(name: string): Kind
	return KINDS[name] or "other"
end

-- What the card says while command `name` waits for its outcome.
function Commands.running(name: string): string?
	return RUNNING[name]
end

-- How long the outcome of command `name` is looked for (seconds).
function Commands.wait_s(name: string): number
	return WAIT_S[Commands.kind(name)]
end

-- Slash commands omp knows from extensions, skills and prompt templates: the
-- feed's `commands` (omp/FEED.md §4.8), which a settings warning needs beside
-- this file's builtins. They differ per Mac and per project.

-- At most this many commands a list carries (FEED.md, the window's union).
Commands.LIMIT = 200
-- The longest command name a feed carries and a list keeps (bytes).
local NAME_MAX = 64

-- `value` as the name of a slash command, or nil: one to 64 bytes, starting
-- with a letter or digit, then letters, digits, `-`, `_`, `:` or `.`.
function Commands.name(value: any): string?
	if type(value) ~= "string" or #value < 1 or #value > NAME_MAX then
		return nil
	end
	return if string.match(value, "^[%w][%w%-_:%.]*$") then value else nil
end

-- The sorted, de-duplicated union of command-name arrays, at most LIMIT; nil
-- when every one is nil (no feed carried the field).
function Commands.join(groups: { { string }? }): { string }?
	local names: { [string]: boolean } = {}
	local present = false
	for _, group in groups do
		if group ~= nil then
			present = true
			for _, value in group do
				local name = Commands.name(value)
				if name ~= nil then
					names[name] = true
				end
			end
		end
	end
	if not present then
		return nil
	end
	local out: { string } = {}
	for name in names do
		table.insert(out, name)
	end
	table.sort(out)
	while #out > Commands.LIMIT do
		table.remove(out)
	end
	return out
end

-- The union over the listed live agents: each one's feed, as the window holds
-- it (`turns.panes[pane].feed`). A parked or exited agent is not live.
function Commands.union(agents: { any }, turns: any): { string }?
	local groups: { { string }? } = {}
	local panes = if type(turns) == "table" then turns.panes else nil
	for _, agent in agents do
		if agent.state ~= "exited" and agent.state ~= "parked" then
			local facts = if type(panes) == "table" then panes[tostring(agent.pane)] else nil
			local feed = if type(facts) == "table" then facts.feed else nil
			local rows = if type(feed) == "table" then feed.commands else nil
			if type(rows) == "table" then
				local names: { string } = {}
				for _, row in rows do
					if type(row) == "table" and type(row.name) == "string" then
						table.insert(names, row.name)
					end
				end
				table.insert(groups, names)
			end
		end
	end
	return Commands.join(groups)
end

-- What the roster does with `text` for an agent that is `working` or not:
-- "send" now, "hold" until its turn ends, or "refuse" with the reason.
function Commands.check(text: string, working: boolean): (string, string?)
	local name, args = Commands.parse(text)
	if name == nil then
		return "send", nil
	end
	if (name == "model" or name == "models") and args ~= "" then
		-- omp's /model takes no name: omp sent "/model haiku" to the model as a
		-- message (probe, 2026-11-11). /switch takes one.
		return "refuse", "omp's /model takes no name: use /switch " .. args
	end
	if working and Commands.kind(name) == "context" and not Commands.is_handoff(name, args) then
		return "hold", nil
	end
	return "send", nil
end

-- A text without omp's private-use icons and runs of space.
local function plain(text: string): string
	local out: { string } = {}
	local ok = pcall(function()
		for _, code in utf8.codes(text) do
			local private = (code >= 0xE000 and code <= 0xF8FF) or code >= 0xF0000
			if not private then
				table.insert(out, utf8.char(code))
			end
		end
	end)
	local kept = if ok then table.concat(out) else text
	kept = string.gsub(kept, "%s+", " ")
	return string.match(kept, "^%s*(.-)%s*$") or ""
end

-- `text` cut at `budget` bytes, never inside a character, with "…" when cut.
local function cut(text: string, budget: number): string
	if #text <= budget then
		return text
	end
	local kept = string.sub(text, 1, budget)
	while #kept > 0 and utf8.len(kept) == nil do
		kept = string.sub(kept, 1, #kept - 1)
	end
	return kept .. "…"
end

-- The text of a TSP node and its children, as drawn: `text`, `spans` and a
-- section's `head` spans (icons left out).
function Commands.text_of(node: any, budget: number): string
	local parts: { string } = {}
	local size = 0
	local function add(value: any)
		if type(value) == "string" and value ~= "" and size <= budget then
			table.insert(parts, value)
			size += #value
		end
	end
	local function spans(list: any)
		if type(list) == "table" then
			for _, span in list do
				if type(span) == "table" and not (type(span.s) == "string" and string.find(span.s, "icon", 1, true)) then
					add(span.t)
				end
			end
		end
	end
	local function walk(n: any, depth: number)
		if type(n) ~= "table" or depth > 8 or size > budget then
			return
		end
		local p = n.p
		if type(p) == "table" then
			add(p.text)
			spans(p.spans)
			spans(p.head)
		end
		if type(n.c) == "table" then
			for _, child in n.c do
				walk(child, depth + 1)
			end
		end
	end
	walk(node, 0)
	return cut(plain(table.concat(parts, " ")), budget)
end

-- The transcript region of a read: a read with `root = "main"` answers the
-- node itself, a read of every region has it under `main`.
local function main_of(tree: any): any?
	if type(tree) ~= "table" then
		return nil
	end
	if type(tree.k) == "string" then
		return tree
	end
	return tree.main
end

-- The id of the transcript's newest top-level node, which omp's words for a
-- command come after. Nil when the read has no transcript.
function Commands.baseline(tree: any): string?
	local main = main_of(tree)
	if main == nil or type(main.c) ~= "table" or #main.c == 0 then
		return nil
	end
	local last = main.c[#main.c]
	return if type(last) == "table" and type(last.id) == "string" then last.id else nil
end

-- The top-level transcript nodes a command added: those after `after`, at
-- most ROWS, oldest first. When `after` is gone omp drew the transcript
-- again (it does after a compaction): then the newest ROWS, and `rebuilt`
-- is true, as they may be older than the send. With no `after` (its read
-- failed) nothing can be told new: no rows. Each is the node as read: a
-- read of depth 1 gives ids and roles, so `rows` names the ones to read
-- whole.
function Commands.new_rows(tree: any, after: string?): ({ any }, boolean)
	local main = main_of(tree)
	local out: { any } = {}
	if after == nil or main == nil or type(main.c) ~= "table" then
		return out, false
	end
	local kids = main.c
	local from = #kids - Commands.ROWS + 1
	local rebuilt = true
	for i = #kids, 1, -1 do
		if type(kids[i]) == "table" and kids[i].id == after then
			from = math.max(from, i + 1)
			rebuilt = false
			break
		end
	end
	for i = math.max(1, from), #kids do
		if type(kids[i]) == "table" and type(kids[i].id) == "string" then
			table.insert(out, kids[i])
		end
	end
	return out, rebuilt
end

-- What the card says while omp writes a handoff it started (FEED.md §4.12;
-- lib/handoffs.luau moves the card to the working lane on it).
Commands.HANDOFF_PROGRESS = "Handing off in the background…"

-- What a command opened over omp's composer (the `layer` region): its title,
-- or nil when nothing is open.
function Commands.opened(layer: any): string?
	if type(layer) ~= "table" or type(layer.c) ~= "table" then
		return nil
	end
	for _, node in layer.c do
		if type(node) == "table" then
			local p = node.p
			local title = if type(p) == "table" and type(p.title) == "string" then plain(p.title) else ""
			if title == "" and type(p) == "table" and type(p.label) == "string" then
				title = plain(p.label)
			end
			return if title ~= "" then title elseif type(node.k) == "string" then node.k else "a screen"
		end
	end
	return nil
end

return Commands
