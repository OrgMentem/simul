--!strict
-- omp slash commands sent from a card, and what they did (user, 2026-11-11:
-- "if i use /handoff the card shows a message about something in the agents
-- pane"). Pure: lib/actions.luau reads the pane's surface through its verbs and
-- passes the trees in; the roster asks `check` before a send.
--
-- What a command did is in omp's own surface, which Tern gives a plugin as
-- TSP nodes (`cx.session:surface`). Probed in a Tern 0.9.14 sandbox with a
-- real omp 18.18.8 (haiku), 2026-11-11:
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
--   dock   while omp works, `omp.working.label` says what it does
--          ("Working…", "Context overflow detected, Auto server compaction…");
--          while a handoff is written, `omp.loader` ("Generating handoff…
--          (esc to cancel)") instead.
--   layer  what a command opens: bare /model opens a `picker` titled "Models"
--          (omp's role assignment), drawn in the agent's pane.
-- omp's icons are private-use characters (Nerd Font glyphs), which a card
-- cannot draw: they are left out.

local C = require("./contracts")

local Commands = {}

-- What Simul knows of a command.
--   side     answers beside the turn; lib/btw.luau shows its answer
--   context  rewrites the context; only handoff can run beside a turn
--   other    anything else; its outcome is read like the others
export type Kind = "side" | "context" | "other"

local KINDS: { [string]: Kind } = {
	btw = "side",
	handoff = "context",
	compact = "context",
	shake = "context",
	["simul-uncompact"] = "context",
}

-- What the card says while a context command runs and omp shows nothing.
local RUNNING: { [string]: string } = {
	handoff = "omp is handing off the context",
	compact = "omp is compacting the context",
	shake = "omp is shaking the context",
	["simul-uncompact"] = "omp is restoring the context",
}

-- How long a command's outcome is looked for, from its send (seconds): a
-- handoff or a compaction asks the model for a summary first.
local WAIT_S: { [Kind]: number } = { side = 30, context = 300, other = 30 }
-- With nothing to show and the agent not working, a command counts as run
-- this long after its send (seconds).
Commands.SETTLE_S = 3
-- Rows read for an outcome: the newest rows after the send, at most this many.
Commands.ROWS = 8
-- A text from omp shown on a card is cut at this many bytes.
Commands.TEXT = 240

-- The command's name (lower case) and the rest of the text: "/handoff focus"
-- gives "handoff", "focus". Nil for a text that is not a command.
function Commands.parse(text: string): (string?, string)
	local first, last = C.slash_bounds(text)
	if first == nil or last == nil then return nil, "" end
	return string.lower(string.sub(text, first + 1, last)), C.composer_body(text, last + 1)
end

-- omp's /compact parser matches a mode only as the first whole token.
local function handoff_focus(args: string): number?
	if string.lower(string.sub(args, 1, 7)) ~= "handoff" then return nil end
	local focus = C.skip_composer_space(args, 8)
	return if #args == 7 or focus > 8 then focus else nil
end

function Commands.is_handoff(name: string?, args: string): boolean
	return name == "handoff" or (name == "compact" and handoff_focus(args) ~= nil)
end

-- Only omp's /handoff alias detaches the submitted draft before input hooks
-- run. /compact handoff could clear the pane draft that Simul restored.
function Commands.handoff_alias(args: string): string?
	local focus = handoff_focus(args)
	if focus == nil then return nil end
	return if focus > #args then "/handoff" else "/handoff " .. string.sub(args, focus)
end

-- omp's compaction methods, as `/compact <mode>` takes them (omp 19.5.1), in
-- the order of omp's default `compaction.methodOrder` and with omp's own
-- names. Not omp's handoff method: the menu's own Hand off context sends it
-- (as omp's /handoff alias, Commands.handoff_alias), and a second row for it
-- asked "why are there two handoffs?" (user, 2026-12-12).
export type Method = { cmd: string, label: string }
Commands.COMPACT_METHODS = table.freeze({
	{ cmd = "compact remote", label = "Server compaction" },
	{ cmd = "compact snapcompact", label = "Snapcompact" },
	{ cmd = "compact spotlight", label = "Spotlight" },
	{ cmd = "compact shake", label = "Shake" },
	{ cmd = "compact smolscan", label = "Smolscan" },
	{ cmd = "compact soft", label = "Soft compaction" },
} :: { Method })

-- The method that command `cmd` (without its slash) runs; nil for any other.
function Commands.compact_method(cmd: string): Method?
	for _, method in Commands.COMPACT_METHODS do
		if method.cmd == cmd then
			return method
		end
	end
	return nil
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

-- `words` without the icon omp puts before a compaction method's name: from
-- omp 19.5 a Nerd Font glyph (`plain` drops it), an emoji or nothing, after
-- omp's symbol preset. Leading spaces and non-ASCII characters go.
local function bare(words: string): string
	return string.match(words, "^[%s\128-\255]*(.-)$") or words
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
local function text_of(node: any, budget: number): string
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
Commands.text_of = text_of

local function role_of(node: any): string?
	local p = if type(node) == "table" then node.p else nil
	return if type(p) == "table" and type(p.role) == "string" then p.role else nil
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

-- The id of the transcript's newest top-level node, which a command's
-- outcome comes after. Nil when the read has no transcript.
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

-- What omp shows while it works, from its dock: each loader ("Generating
-- handoff…", its key hint left out) and working label ("Working…"), in the
-- dock's order, then the background compaction that omp 19.5 shows in its
-- hud beside a running turn (`omp.hud.compaction`, "Handing off in the
-- background (esc to cancel)"), so the first is still the turn's label.
local function labels(dock: any): { string }
	local found: { string } = {}
	local background: { string } = {}
	local function walk(n: any, depth: number)
		if type(n) ~= "table" or depth > 16 or #found + #background >= 4 then
			return
		end
		local role = role_of(n)
		if role == "omp.loader" or role == "omp.working.label" or role == "omp.hud.compaction" then
			local said = text_of(n, Commands.TEXT)
			-- "Generating handoff… (esc to cancel)" without its key hint.
			said = string.match(said, "^(.-)%s*%(.*%)$") or said
			if said ~= "" then
				table.insert(if role == "omp.hud.compaction" then background else found, said)
			end
			return
		end
		if type(n.c) == "table" then
			for _, child in n.c do
				walk(child, depth + 1)
			end
		end
	end
	walk(dock, 0)
	for _, said in background do
		table.insert(found, said)
	end
	return found
end

-- The dock's first label (`labels`), or nil when it shows none.
function Commands.working(dock: any): string?
	return labels(dock)[1]
end

-- omp 19 shows a handoff it runs only in its dock while it writes the
-- summary (`handleCompactCommand` and its `backgroundCompaction`): an
-- `omp.working` row whose `omp.working.label` says "Compacting context in
-- the background…" (sandbox omp 19.2.0, 2026-11-26; Tern lists the agent
-- idle meanwhile). It shows no toast at the start; at the end it draws the
-- transcript again, with the `omp.compaction` divider, and toasts
-- "Compaction complete". A foreground /compact's label is "Compacting
-- context…".
-- omp 19.5 names each compaction method (`session/compaction/labels.ts`),
-- after the method's icon. Sandbox omp 19.5.1, Tern 0.9.53, 2026-12-12: an
-- idle agent's `omp.working.label` says "Handing off in the background…";
-- beside a running turn the label stays "Working…" and the hud's
-- `omp.hud.compaction` row says "Handing off in the background (esc to
-- cancel)". At the end the transcript is drawn again, with the divider headed
-- "Handed off · 6.7K → 7K tokens", and the toast says "Handed off". An
-- automatic handoff says "Handing off automatically in the background".
local HANDOFF_PROGRESS = "Handing off in the background…"
-- What a handoff's confirming ack says once omp shows that it started
-- (lib/handoffs.luau).
Commands.HANDOFF_PROGRESS = HANDOFF_PROGRESS
-- How omp's dock names a handoff it writes, up to omp 19.4 and from 19.5.
local HANDOFF_WORDS = { "Compacting context in the background", "Handing off in the background" }

-- Whether omp's words `said` name a handoff it writes in the background.
local function names_handoff(said: string): boolean
	local words = bare(said)
	for _, start in HANDOFF_WORDS do
		if string.sub(words, 1, #start) == start then
			return true
		end
	end
	return false
end

-- Whether the dock shows a handoff omp is writing.
function Commands.handing_off(dock: any): boolean
	for _, said in labels(dock) do
		if names_handoff(said) then
			return true
		end
	end
	return false
end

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

export type Outcome = {
	-- "pending": nothing yet (`detail`: omp's progress, for the breathing
	-- glyph's title); "sent": it ran; "failed": omp refused it or it failed,
	-- `detail` in omp's words.
	state: "pending" | "sent" | "failed",
	-- On "sent", words only for what the card shows nowhere else: a
	-- consequence or a next step (C11). A success shows as the change it made
	-- (the context line after a compaction, the model after /switch), and its
	-- send glyph's flight; nil then.
	detail: string?,
}

-- omp draws a command's success line in its accent colour after a check icon
-- ("New session started", "Context handed off and compacted in place").
local function accented(row: any): boolean
	local p = row.p
	for _, span in (if type(p) == "table" and type(p.spans) == "table" then p.spans else {}) do
		if type(span) == "table" and type(span.s) == "string" and string.find(span.s, "accent", 1, true) ~= nil
			and string.find(span.s, "icon", 1, true) == nil then
			return true
		end
	end
	return false
end

-- One read of a pane for a command's outcome.
export type Look = {
	rows: { any }, -- the transcript nodes it added (Commands.new_rows), each read whole
	-- omp drew the transcript again (Commands.new_rows): the rows may be older
	-- than the send, so only a compaction among them counts.
	rebuilt: boolean,
	previous: string?, -- previous poll's progress, even if omp has since redrawn the transcript
	-- Sent beside a running turn: that turn's notices (a model fallback, a
	-- tool's warning) are not the command's, so a notice counts only when it
	-- names the command ("handing off", "Compaction failed").
	beside: boolean,
	working: string?, -- the dock's label (Commands.working)
	handing_off: boolean?, -- the dock shows a handoff omp writes (Commands.handing_off)
	opened: string?, -- what is open over the composer (Commands.opened)
	-- The agent is not working and the send is SETTLE_S old: a command that
	-- shows nothing has run.
	settled: boolean,
}

-- The words by which omp's notices name other commands sent beside a turn.
local NAMED: { [string]: string } = { compact = "compact", shell = "bash", python = "python" }

-- Code (Contracts.runs_code) goes by these names: omp shows its run as a row
-- with role `omp.bash` (shell) or `omp.eval` (Python; omp 18.20.3
-- `bash-execution.ts`, `eval-execution.ts`), and refuses it while another
-- runs with a warning ("A bash command is already running. …").
local CODE: { [string]: boolean } = { shell = true, python = true }

-- omp's continue shortcut (Contracts.continues) goes by the name "continue":
-- it runs once omp works on the turn again (its working label, or a new
-- assistant or hidden-directive row), and shows no message of yours.
local CONTINUE = "continue"

local function names(words: string, name: string): boolean
	local word = NAMED[name]
	return word ~= nil and string.find(string.lower(words), word, 1, true) ~= nil
end

-- omp's refusal or failure of a handoff, in its words without the method's
-- icon: omp 19.1 to 19.4, then omp 19.5, which names the method ("Handoff
-- failed: …", "Handoff cancelled") and refuses a session with nothing new to
-- compact ("Already compacted", "Nothing to compact (session too small)").
local function handoff_refused(words: string): boolean
	return words == "Context compaction is already in progress" or words == "Compaction already in progress"
		or string.match(words, "^Nothing to compact") ~= nil or words == "Already compacted"
		or words == "Compaction cancelled" or string.match(words, "^Compaction failed:") ~= nil
		or words == "Handoff cancelled" or string.match(words, "^Handoff cancelled:") ~= nil
		or string.match(words, "^Handoff failed:") ~= nil
		or words == "Conversation is changing; cannot compact"
		or words == "Conversation changed before /handoff ran; returned it to the editor"
		or words == "/handoff takes text only; remove the images to run it"
end

-- Whether a compaction divider's head names a handoff: "Handed-off · …" up
-- to omp 19.4, "Handed off · …" after the method's icon from 19.5.
local function handoff_divider(row: any): boolean
	local parts: { string } = {}
	local head = if type(row.p) == "table" then row.p.head else nil
	for _, span in (if type(head) == "table" then head else {}) do
		if type(span) == "table" and type(span.t) == "string" and not (type(span.s) == "string" and string.find(span.s, "icon", 1, true)) then
			table.insert(parts, span.t)
		end
	end
	local words = bare(plain(table.concat(parts)))
	return string.sub(words, 1, 10) == "Handed-off" or string.sub(words, 1, 10) == "Handed off"
end

-- A handoff starts with its dock loader (Commands.handing_off) or a status
-- toast. The turn keeps drawing its own rows and can even finish before the
-- handoff does.
local function handoff_outcome(look: Look): Outcome
	local divider = false
	local complete = false
	local started = look.previous == HANDOFF_PROGRESS or look.handing_off == true
	for _, row in look.rows do
		local role = role_of(row)
		if role == "omp.notice.error" or role == "omp.notice.warning" then
			if look.rebuilt then
				continue
			end
			local words = text_of(row, Commands.TEXT)
			if handoff_refused(bare(words)) then
				return { state = "failed", detail = words }
			end
		elseif role == "omp.toast.status" then
			local words = text_of(row, Commands.TEXT)
			-- omp 19.4 toasts "Compaction complete", 19.5 the method's "Handed off".
			if bare(words) == "Compaction complete" or bare(words) == "Handed off" then
				complete = true
			elseif not look.rebuilt and names_handoff(words) then
				started = true
				complete, divider = false, false
			end
		elseif role == "omp.compaction" then
			divider = handoff_divider(row)
		end
	end
	-- A second handoff may be refused just before the first one finishes.
	-- Its redraw erases that refusal. Require this send's start, not just
	-- the first handoff's completion toast or divider in the replay. The
	-- context line shows the result (lib/v_cold.luau `V.line`).
	if started and (complete or (divider and not look.rebuilt)) then
		return { state = "sent" }
	end
	return { state = "pending", detail = if started then HANDOFF_PROGRESS else RUNNING.handoff }
end

-- What command `name` (sent as `text`) did, from one look at its pane.
function Commands.outcome(name: string, text: string, look: Look): Outcome
	if name == "handoff" or (name == "compact" and Commands.is_handoff(Commands.parse(text))) then
		return handoff_outcome(look)
	end
	local context = Commands.kind(name) == "context"
	local compacted = false
	local notice: string? = nil
	local done = false
	local said: string? = nil
	local typed, ran, turned = false, false, false
	local command = plain(text)
	for _, row in look.rows do
		local role = role_of(row)
		if role == "omp.compaction" then
			compacted = true
		elseif look.rebuilt then
			continue
		elseif role == "omp.notice.error" or role == "omp.notice.warning" then
			local words = text_of(row, Commands.TEXT)
			-- An automatic compaction's own warnings start "compaction:".
			if notice == nil and words ~= "" and string.sub(words, 1, 11) ~= "compaction:" and (not look.beside or names(words, name)) then
				notice = words
			end
		elseif role == "omp.toast.status" or row.k == "toast" then
			-- omp's status toasts confirm what changed ("Session-only model:
			-- …" after /switch), which the card shows itself.
			done = done or text_of(row, Commands.TEXT) ~= ""
		elseif role == "omp.bash" or role == "omp.eval" then
			ran = true
		elseif role == "omp.assistant" or role == "omp.user.synthetic" then
			turned = true
		elseif role == "omp.user" then
			-- A lone `c` is in many messages: only that message itself counts
			-- (its `md`; the card also holds omp's time and tools).
			local own = false
			if name == CONTINUE then
				for _, child in (if type(row.c) == "table" then row.c else {}) do
					if type(child) == "table" and child.k == "md" and type(child.p) == "table" and type(child.p.text) == "string" then
						own = plain(child.p.text) == command
					end
				end
			else
				own = command ~= "" and string.find(text_of(row, 4096), command, 1, true) ~= nil
			end
			if own then
				typed = true
			end
		elseif role == nil and row.k == "text" then
			if accented(row) then
				done = true
			else
				local words = text_of(row, Commands.TEXT)
				if words ~= "" then
					said = said or words
				end
			end
		end
	end
	-- A compaction that a context command asked for wins over the warnings an
	-- automatic one may write beside it. Another command's look at a drawn
	-- again transcript cannot tell its own rows.
	if compacted and context then
		return { state = "sent" }
	end
	if notice ~= nil then
		return { state = "failed", detail = notice }
	end
	if typed then
		return { state = "sent", detail = if CODE[name] or name == CONTINUE then "omp sent it to the model as a message" else "omp has no /" .. name .. " command: it sent the text to the model" }
	end
	if (name == CONTINUE and (turned or look.working ~= nil)) or (ran and CODE[name]) or (compacted and not look.rebuilt) then
		return { state = "sent" }
	end
	if look.opened ~= nil then
		return { state = "sent", detail = "omp opened " .. look.opened .. " in its pane" }
	end
	if done then
		return { state = "sent" }
	end
	if said ~= nil then
		return { state = "sent", detail = said }
	end
	if look.working ~= nil and look.working ~= "Working…" then
		return { state = "pending", detail = look.working }
	end
	if look.settled then
		return { state = "sent" }
	end
	return { state = "pending", detail = if context then RUNNING[name] else nil }
end

return Commands
