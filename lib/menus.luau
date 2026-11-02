--!strict
-- The right-click menus (Tern 0.9.9 `actions.menu`): a pointer route to the
-- verbs the keys and the card buttons already have. A choice arrives as the
-- same action event a click of that verb sends (`<act>=<value>`), so every
-- entry runs an act `perform` in roster.luau already handles; the value names
-- the card, the project or the session, never the selection. The caps shown
-- are the KEYS table's own, for display only.
--
-- Agent and project text is untrusted: every label here is this file's own
-- string. A name appears only in a `header`, which Tern draws as dim text,
-- clipped here. A destructive entry (close the agent) is `danger` and still
-- opens its Cancel-first sheet.

local C = require("./contracts")
local Keys = require("./keys")

local Menus = {}

export type Entry = any

-- Tern draws a right-click menu outside the plugin's stylesheet and writes a
-- letter in capitals (`x` shows X, `X` shows ⇧X), which breaks the no-caps rule
-- (C9) and reads as shift+letter. So a row shows caps only when none of its
-- keys is a letter: ⏎ and ⇥ here; the letter verbs show none.
local caps_of: { [string]: { string } } = {}
for _, row in Keys do
	if row.act ~= nil and caps_of[row.act] == nil and row.scope ~= "global" then
		local letter = false
		for _, key in row.keys do
			if string.match(key, "^%a$") ~= nil then
				letter = true
			end
		end
		if not letter then
			caps_of[row.act] = row.keys
		end
	end
end

-- The caps of a KEYS act, as Tern's menu shows them (display only); nil when
-- the table has no row for it or its keys are letters.
function Menus.caps(act: string): { string }?
	return caps_of[act]
end

-- A header's name, one line at most 40 characters.
local HEADER_MAX = 40

function Menus.clip(text: string, fallback: string): string
	local line = string.match(text, "[^\r\n]+") or ""
	line = string.match(line, "^%s*(.-)%s*$") or ""
	if line == "" then
		return fallback
	end
	if (utf8.len(line) or #line) <= HEADER_MAX then
		return line
	end
	local at = utf8.offset(line, HEADER_MAX) or HEADER_MAX
	return string.sub(line, 1, at - 1) .. "…"
end

-- One entry: `id` is the act (with `=value`), `act` names the KEYS row whose
-- caps it shows.
local function item(id: string, label: string, caps_act: string?, extra: { [string]: any }?): Entry
	local entry: { [string]: any } = { id = id, label = label }
	if caps_act ~= nil then
		entry.keys = caps_of[caps_act]
	end
	for k, v in extra or {} do
		entry[k] = v
	end
	return entry
end

-- Separators only between entries: none first, last or doubled.
local function tidy(entries: { Entry }): { Entry }
	local out: { Entry } = {}
	for _, entry in entries do
		if entry == "-" and (#out == 0 or out[#out] == "-") then
			continue
		end
		table.insert(out, entry)
	end
	if out[#out] == "-" then
		table.remove(out)
	end
	return out
end

-- An agent's card or line. `view` decides where "new agent here" goes: the
-- projects view's plus line, or the new-agent sheet in the agents view. Each
-- entry shows only where its key would act on that agent: dismiss on a
-- needs-you card, bring back on a parked agent, stop on a working one, reply
-- on one that takes a reply (Model.can_send's rule, passed as `can_send`).
function Menus.agent(agent: C.Agent, view: string, can_send: boolean): { Entry }
	local pane = tostring(agent.pane)
	local out: { Entry } = { { header = Menus.clip(agent.title, "agent") } }
	table.insert(out, item("jump=" .. pane, "jump to the agent", "jump"))
	if can_send then
		table.insert(out, item("reply=" .. pane, "reply", "reply"))
	end
	if agent.lane == "needs" then
		table.insert(out, item("dismiss=" .. pane, "dismiss", "dismiss"))
	end
	if agent.state == "parked" then
		table.insert(out, item("unpark=" .. pane, "bring back", "unpark"))
	end
	if agent.state == "working" then
		table.insert(out, item("sheet-interrupt=" .. pane, "interrupt", "sheet-interrupt"))
	end
	table.insert(out, "-")
	if agent.cwd ~= "" then
		if view == "projects" then
			table.insert(out, item("new-here=" .. agent.cwd, "new agent in this project", "new-here"))
		else
			table.insert(out, item("sheet-new=" .. agent.cwd, "new agent in this project", "sheet-new"))
		end
	end
	-- The restart review lists idle agents on an older omp (Route.restartable).
	local omp = agent.omp
	if omp ~= nil and omp.outdated and agent.state == "idle" then
		table.insert(out, item("sheet-restart=" .. pane, "review the restart"))
	end
	if agent.cwd ~= "" then
		table.insert(out, item("copy-path=" .. agent.cwd, "copy the path"))
	end
	table.insert(out, "-")
	table.insert(out, item("sheet-close=" .. pane, "close the agent", "sheet-close", { danger = true }))
	return tidy(out)
end

export type ProjectFacts = {
	name: string,
	cwd: string?,
	-- The newest past session's file, if the project has any.
	last_file: string?,
	-- Whether it has older sessions than the last one, and whether they show.
	older: boolean,
	older_open: boolean,
	-- How many agents with a cold cache run an older omp.
	outdated: number,
	-- Whether the card is folded to its header (a tap on the header).
	folded: boolean?,
}

local function project_entries(facts: ProjectFacts, with_last: boolean): { Entry }
	local out: { Entry } = {}
	local cwd = facts.cwd
	if cwd ~= nil then
		table.insert(out, item("new-here=" .. cwd, "new agent in this project", "new-here"))
	end
	if with_last and facts.last_file ~= nil then
		table.insert(out, item("resume=" .. facts.last_file, "resume the last session"))
	end
	if cwd ~= nil and facts.older then
		table.insert(out, item("older=" .. cwd, if facts.older_open then "hide the older sessions" else "show the older sessions", "older"))
	end
	if facts.outdated > 0 then
		table.insert(out, item("sheet-restart=p:" .. facts.name, "review the restart"))
	end
	if cwd ~= nil then
		table.insert(out, "-")
		table.insert(out, item("copy-path=" .. cwd, "copy the path"))
	end
	return out
end

-- A project card, on its header and its free space; last, the header's own
-- tap: fold the card or unfold it.
function Menus.project(facts: ProjectFacts): { Entry }
	local out: { Entry } = { { header = Menus.clip(facts.name, "unknown project") } }
	local entries = project_entries(facts, true)
	for _, entry in entries do
		table.insert(out, entry)
	end
	if #entries > 0 then
		table.insert(out, "-")
	end
	table.insert(out, item("fold=p:" .. facts.name, if facts.folded then "expand the card" else "collapse the card"))
	return tidy(out)
end

-- A past session's line: resume it, copy its file's path, then the card's.
function Menus.past(session: C.PastSession, facts: ProjectFacts): { Entry }
	local out: { Entry } = { { header = Menus.clip(session.title, "past session") } }
	table.insert(out, item("resume=" .. session.file, "resume the session", "resume"))
	table.insert(out, item("copy-path=" .. session.file, "copy the session file's path"))
	table.insert(out, "-")
	for _, entry in project_entries(facts, false) do
		table.insert(out, entry)
	end
	return tidy(out)
end

return Menus
