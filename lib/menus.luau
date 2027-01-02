--!strict
-- The right-click menus (Tern 0.9.9 `actions.menu`). The user (2026-11-02): no
-- entry for what one click or tap already does, so a menu holds only what the
-- cards and lines do not reach. A choice arrives as the same action event a
-- click sends (`<act>=<value>`); the value names the card, the project or the
-- session, never the selection. The caps shown are the KEYS table's own, for
-- display only.
--
-- Agent and project text is untrusted: every label here is this file's own
-- string. A name appears only in a `header`, which Tern draws as dim text,
-- clipped here. A destructive entry (close the agent) is `danger` and still
-- opens its confirmation sheet.

local C = require("./contracts")
local Keys = require("./keys")
local ModelRole = require("./model_role")
local OmpKeys = require("./omp_keys")
local RoleSwitch = require("./role_switch")
local trim = require("./trim")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Menus = {}

export type Entry = any

-- Where a menu opens. `narrow`: a narrow or short pane (`C.narrow`, the
-- phone's layouts). `short`: a short one by the same rule's rows (a phone on
-- its side), whose menus must fit its height (`fit`). `noun`: what the held
-- node is, which the copy row names ("card", "header", "line", "row").
export type Place = { narrow: boolean?, short: boolean?, noun: string? }

-- The place of a menu in a pane of `ui`'s size. The block cannot tell the
-- phone from the Mac (one view serves both), so the pane's size stands for it.
function Menus.place(ui: C.Ui, noun: string): Place
	local cols, rows = ui.settings_cols, ui.settings_rows
	return { narrow = C.narrow(cols, rows), short = (rows or 999) <= 26, noun = noun }
end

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
	line = trim(line)
	if line == "" then
		return fallback
	end
	return U.clip(line, HEADER_MAX)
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

-- The entries that act in the Mac window (its window half): a shell tab, the
-- git block and the Files pane. The phone runs no window half, so a choice
-- there opened them on the Mac, out of sight (user, 2026-11-18: hide them on
-- small screens). A narrow Mac pane leaves them out too.
local function mac_window(place: Place?): boolean
	return place == nil or place.narrow ~= true
end

-- Tern adds its own Copy (the held node's text: omp's title glyph, the title,
-- the kind pill, counts) to a menu that names no `copy`. Naming it puts that
-- same copy under this label, where the menu puts it; a plugin cannot drop it
-- (Tern 0.9.26 sandbox, 2026-11-18). The user (2026-11-18): "Copy on that menu
-- is ambiguous", then "can all the copy options be grouped?": each menu
-- marks the end of its copy group with COPY, which `finish` fills.
local COPY = table.freeze({})

-- A submenu's own row: Tern sends its id if it is picked, and a layer act
-- with no value does nothing (Run's row, add_run).
local GROUP = "layer-act"

-- A copy entry: Tern's own copy row or one of the plugin's `copy-` acts.
local function is_copy(entry: Entry): boolean
	return type(entry) == "table" and type(entry.id) == "string"
		and (entry.id == "copy" or string.sub(entry.id, 1, 5) == "copy-")
end

-- A phone on its side shows 370 px of a menu, and Tern never scrolls one that
-- holds a submenu (sandbox, 844 × 390). A row is 44 px, a dim line 28 and a
-- separator 11: eight rows and the menu's padding fill the screen.
local FIT_ROWS = 8
local ROW_PX, LINE_PX, SEP_PX = 44, 28, 11

local function fits(menu: { Entry }): boolean
	local px = 0
	for _, entry in menu do
		px += if entry == "-" then SEP_PX elseif entry.header ~= nil then LINE_PX else ROW_PX
	end
	return px <= FIT_ROWS * ROW_PX
end

local function is_switch(entry: Entry): boolean
	return type(entry.id) == "string"
		and (string.sub(entry.id, 1, 12) == "role-switch=" or string.sub(entry.id, 1, 11) == "role-level=")
end

-- A short pane's menu, as a new table. One without a submenu stays whole,
-- since Tern scrolls it. One that does not fit loses its dim lines and
-- separators; then its role switches go under Switch model, led by the line
-- that names the role now; then the rows past the seventh go under More. A
-- submenu's own row stays out of More: no submenu sits inside another.
local function fit(menu: { Entry }): { Entry }
	local nested = false
	for _, entry in menu do
		if type(entry) == "table" and entry.items ~= nil then
			nested = true
		end
	end
	if not nested or fits(menu) then
		return table.clone(menu)
	end
	local rows: { Entry } = {}
	local now_on: Entry? = nil
	local switches = 0
	for _, entry in menu do
		if entry == "-" then
			continue
		end
		if entry.header == nil then
			table.insert(rows, entry)
			if is_switch(entry) then
				switches += 1
			end
		elseif string.sub(entry.header, 1, 7) == "Now on " then
			now_on = entry
		end
	end
	if #rows > FIT_ROWS and switches >= 2 then
		local items: { Entry } = {}
		local rest: { Entry } = {}
		local at = 0
		for _, entry in rows do
			if is_switch(entry) and #items < FIT_ROWS then
				if at == 0 then
					at = #rest + 1
				end
				table.insert(items, entry)
			else
				table.insert(rest, entry)
			end
		end
		-- The line takes room too: only where the switches leave it.
		if now_on ~= nil and #items < FIT_ROWS then
			table.insert(items, 1, now_on)
		end
		table.insert(rest, at, item(GROUP, "Switch model", nil, { items = items }))
		rows = rest
	end
	if #rows > FIT_ROWS then
		-- More takes one row; the submenus' rows take theirs first.
		local plain = FIT_ROWS - 1
		for _, entry in rows do
			if entry.items ~= nil then
				plain -= 1
			end
		end
		local top: { Entry } = {}
		local more: { Entry } = {}
		for _, entry in rows do
			if entry.items ~= nil then
				table.insert(top, entry)
			elseif plain > 0 then
				plain -= 1
				table.insert(top, entry)
			else
				table.insert(more, entry)
			end
		end
		table.insert(top, item(GROUP, "More", nil, { items = more }))
		rows = top
	end
	return rows
end

-- A short pane's menus before their fit, by the fitted one: label_parts adds
-- to a part's copy of a menu, and fits that again.
local unfitted: { [any]: { Entry } } = setmetatable({}, { __mode = "k" }) :: any

local function sized(menu: { Entry }, place: Place?): { Entry }
	if place == nil or place.short ~= true then
		return menu
	end
	local fitted = fit(menu)
	unfitted[fitted] = menu
	return fitted
end

-- The menu with its copy row in COPY's place, cut to a short pane's height.
-- Nil when only the header would be left: the copy row alone makes no menu.
local function finish(out: { Entry }, place: Place?): { Entry }?
	out = tidy(out)
	local real = 0
	for i, entry in out do
		if i > 1 and entry ~= "-" and entry ~= COPY then
			real += 1
		end
	end
	if real == 0 then
		return nil
	end
	local noun = if place ~= nil and place.noun ~= nil then place.noun else "card"
	local copies: { Entry } = {}
	local first: number? = nil
	for i, entry in out do
		if entry == COPY then
			entry = { id = "copy", label = "Copy " .. noun .. " text" }
			out[i] = entry
		end
		if is_copy(entry) then
			first = first or i
			table.insert(copies, entry)
		end
	end
	-- Two or more copy entries go under one Copy submenu, as Run's do (user,
	-- 2026-12-16). A small pane keeps two in the menu, where one tap reaches
	-- them.
	if first == nil or #copies < (if mac_window(place) then 2 else 3) then
		return sized(out, place)
	end
	local grouped: { Entry } = {}
	for i, entry in out do
		if i == first then
			table.insert(grouped, item(GROUP, "Copy", nil, { items = copies }))
		elseif not is_copy(entry) then
			table.insert(grouped, entry)
		end
	end
	return sized(tidy(grouped), place)
end

-- Renames the copy row in a menu, its submenus included, in a copy of it.
local function relabel(menu: { Entry }, label: string): { Entry }
	local own = table.clone(menu)
	for i, entry in own do
		if type(entry) == "table" and entry.id == "copy" then
			own[i] = { id = "copy", label = label }
		elseif type(entry) == "table" and entry.items ~= nil then
			local sub = table.clone(entry)
			sub.items = relabel(entry.items, label)
			own[i] = sub
		end
	end
	return own
end

-- The parts of an open card that hold no field, so carry its menu
-- (U.menu_around_fields), by key: Tern's copy takes only the held part (Tern
-- 0.9.26 sandbox, 2026-11-18). A closed card's menu sits on all of it.
local PART: { [string]: string } = {
	main = "header",
	["member-info"] = "update",
	cache = "cache line",
	ctx = "context line",
	quick = "quick replies",
	parked = "body",
}

-- Names each part's copy row after that part: the parts share `menu`, so each
-- named part gets a copy of it with its own label. `parts` maps a part's key
-- to its noun (an open card's by default); `other` names every other part
-- that carries `menu` (a project card's lines). An open card's quick replies
-- lead with the way to their settings (0.244.0, the settings refactor: a
-- setting that acts in one place gets a way to it from there).
function Menus.label_parts(children: { any }, menu: { Entry }?, parts: { [string]: string }?, other: string?)
	if menu == nil then
		return
	end
	local map = parts or PART
	for _, child in children do
		local p = if type(child) == "table" then child.p else nil
		local noun = if p ~= nil then (map[p.key] or other) else nil
		if noun ~= nil and p.actions ~= nil and p.actions.menu == menu then
			local raw = unfitted[menu]
			local own = relabel(raw or menu, "Copy " .. noun .. " text")
			if map == PART and p.key == "quick" then
				table.insert(own, 2, item("sheet-settings=replies.quick-actions", "Edit quick actions"))
				if own[3] ~= nil and own[3] ~= "-" then table.insert(own, 3, "-") end
			end
			p.actions.menu = if raw ~= nil then fit(own) else own
		end
	end
end

-- A project's Run entries (RunLayer.menu) under one Run submenu, whose
-- parent row's id does nothing if Tern sends it (an empty layer act). A
-- small pane's single entry, which names its verb, stays in the menu.
local function add_run(out: { Entry }, run: { Entry }?, place: Place?)
	if run == nil or #run == 0 then
		return
	end
	if #run == 1 and not mac_window(place) then
		table.insert(out, run[1])
	else
		table.insert(out, item(GROUP, "Run", nil, { items = run }))
	end
end

-- Whether the pane's agent is omp. A pane Tern hibernated runs none, so the
-- list has no `omp` for it; the session it resumes names it. Nor has it one
-- in the seconds after the wake, until the host looks at the new process:
-- then the live feed says so, which alone gives an awake agent its model
-- (lib/wmodel.luau). An agent on another host never has one.
function Menus.runs_omp(agent: C.Agent): boolean
	if agent.omp ~= nil then
		return true
	elseif agent.sleep == "asleep" then
		return agent.omp_session ~= nil or agent.program == "omp"
	end
	return agent.current_model ~= nil and agent.remote == nil and (agent.program == nil or agent.program == "omp")
end

-- Whether the agent's menu offers omp's commands: an omp at its prompt,
-- working, or on a dialog that a pick can wait for (lib/after_dialog.luau).
-- One Tern hibernated wakes for the command (lib/actions.luau `needs_wake`).
function Menus.takes_compact(agent: C.Agent): boolean
	local after = require("./after_dialog").waits(agent, "cmd")
	return Menus.runs_omp(agent) and (agent.state == "idle" or agent.state == "working" or after) and agent.undrawn ~= true
end

-- One row opens Simul's compaction sheet (lib/compact_sheet.luau) on every
-- size (user, 2026-12-13, design A of the compaction prototype): each method
-- needs its explanation, size and cost, which a menu's row cannot hold, and
-- the methods as rows filled the menu's height (user, 2026-12-12).
local function add_compact(out: { Entry }, pane: string)
	table.insert(out, item("compact-open=" .. pane .. ":now", "Compact context…"))
end

-- The thinking levels the Effort entries offer, in omp's words (the new
-- agent sheet's list, lib/new_agent.luau). A model without one of them
-- ends the presses with a reason (RoleSwitch.start).
Menus.EFFORTS = table.freeze({ "auto", "off", "low", "medium", "high", "xhigh", "max" })

-- Whether the agent's menu offers Effort: omp's commands (takes_compact), a
-- feed that says what the session is set to (`effort_configured`), and an omp
-- that takes picks (lib/picks.luau) or a thinking chord a terminal can type
-- (`bindings`: the agent's own chords or omp's, OmpKeys.read). A pane Tern hibernated wakes first and then presses
-- from what its feed says (lib/role_switch.luau), so it needs no set level.
function Menus.takes_effort(agent: C.Agent, bindings: OmpKeys.Bindings): boolean
	return (agent.effort_configured ~= nil or agent.sleep == "asleep") and (agent.picks == true or OmpKeys.typeable(bindings.thinking) ~= nil) and Menus.takes_compact(agent)
end

-- The act of an Effort entry. It names the model it was drawn for, as a menu
-- stays open and a pick waits for a dialog while the agent's model can change.
-- None while a picked role with a fallback (`a/b,c/d`) is not on a model yet.
function Menus.effort_act(agent: C.Agent, level: string): string
	local model = agent.current_model
	return "effort-set=" .. agent.pane .. ":" .. level .. (if model ~= nil and string.find(model, ",", 1, true) == nil then ":" .. model else "")
end

-- The session's thinking level (user, 2026-12-16): an Effort submenu at
-- every pane size, as Run and Copy are, its level now a dim line on top. Each
-- entry types omp's thinking chord until the feed shows the level
-- (`effort-set`, lib/role_switch.luau).
local function add_effort(out: { Entry }, agent: C.Agent, bindings: OmpKeys.Bindings)
	if not Menus.takes_effort(agent, bindings) then
		return
	end
	-- Unknown for an agent hibernated before Simul kept it (C.LastRun).
	local configured = agent.effort_configured
	local levels: { Entry } = if configured ~= nil then { { header = "Now " .. configured } } else {}
	for _, level in Menus.EFFORTS do
		if level ~= configured then
			table.insert(levels, { id = Menus.effort_act(agent, level), label = level })
		end
	end
	table.insert(out, item(GROUP, "Effort", nil, { items = levels }))
end

-- Snooze (0.79.0): on a phone the header has no room for its icon; not for a
-- cold card (0.83.0). A crew's takes all its members that need you
-- (lib/snooze.luau), so it needs the `list`.
local function add_snooze(out: { Entry }, agent: C.Agent, now: number, list: C.List?)
	local targets = require("./snooze").targets(list, agent, now)
	if #targets > 0 then
		table.insert(out, item("snooze=" .. require("./shown").snooze(agent, targets), "Snooze", "snooze"))
	end
end

-- Wake: a snoozed card back to the queue; a crew's with all its snoozed
-- members, so a crew back in Needs you can still offer it.
local function add_wake(out: { Entry }, agent: C.Agent, list: C.List?)
	local targets = require("./snooze").snoozed_in(list, agent)
	if #targets > 0 then
		table.insert(out, item("wake=" .. require("./shown").wake(agent, targets), "Wake: back to needs you", "wake"))
	end
end

-- The copies of the agent's current turn (lib/turn_copy.luau) and of its
-- session: the prompt, your answers to its newest ask, the response, the
-- whole turn, the session file's path and the command that resumes it.
local function add_turn(out: { Entry }, agent: C.Agent, session: boolean?)
	local pane = tostring(agent.pane)
	local prompt, answers = require("./turn_copy").has(agent.pane)
	local response = agent.text ~= nil and agent.text ~= ""
	if prompt then
		table.insert(out, item("copy-prompt=" .. pane, "Copy prompt"))
	end
	if answers then
		table.insert(out, item("copy-answers=" .. pane, "Copy answers"))
	end
	if response then
		table.insert(out, item("copy-text=" .. pane, "Copy response"))
	end
	if prompt and response then
		table.insert(out, item("copy-turn=" .. pane, "Copy turn"))
	end
	local file = agent.session_file or agent.tern_file
	if session ~= false and file ~= nil and file ~= "" then
		table.insert(out, item("copy-path=a" .. pane .. "|" .. file, "Copy session file path"))
		if agent.cwd ~= "" then
			table.insert(out, item("copy-resume=a" .. pane .. "|" .. file, "Copy resume command"))
		end
	end
end

-- The menu of a message on the open card, as Tern's chat menu is: the
-- held part's own copy (`part`: "prompt", "answers" or "response"), then
-- `extra` (the prompt's Edit & resend and Rewind), then the turn's other
-- copies. Only the message's entries: the agent's live on its header. Tern's
-- copy row is hidden, since its copy of the held node (a cut bubble's three
-- lines) would only repeat the part's own. Nil when the part has no copy.
local PART_COPY: { [string]: string } = { prompt = "copy-prompt", answers = "copy-answers", response = "copy-text" }

function Menus.message(agent: C.Agent, part: string, extra: { Entry }?): { Entry }?
	local copies: { Entry } = {}
	add_turn(copies, agent, false)
	local act = PART_COPY[part]
	local lead: Entry? = nil
	for i, entry in copies do
		if string.match((entry :: any).id, "^[^=]*") == act then
			lead = table.remove(copies, i)
			break
		end
	end
	if lead == nil then
		return nil
	end
	local out: { Entry } = { { header = Menus.clip(agent.title, "Agent") }, lead }
	for _, entry in extra or {} do
		table.insert(out, entry)
	end
	if #copies > 0 then
		table.insert(out, "-")
		table.move(copies, 1, #copies, #out + 1, out)
	end
	table.insert(out, { id = "copy", hidden = true })
	return out
end

-- What opens somewhere else for the agent's folder (new agent, Run,
-- terminal, git block, Files pane), then its path, first in the copy group.
-- `move`: the row that moves the agent itself to another project, after them
-- (lib/session_move.luau); a crew's header has none.
local function add_folder(out: { Entry }, agent: C.Agent, view: string, run: { Entry }?, place: Place?, move: boolean?)
	local pane = tostring(agent.pane)
	table.insert(out, "-")
	if agent.cwd ~= "" and view ~= "projects" then
		table.insert(out, item("sheet-new=" .. agent.cwd, "New agent here", "sheet-new"))
	end
	add_run(out, run, place)
	if agent.cwd ~= "" and mac_window(place) then
		table.insert(out, item("terminal=" .. agent.cwd, "Open terminal here"))
		-- Its folder in Tern's git block (0.79.0: from the header's branch icon,
		-- to lighten the header; `g` stays). Outside a repository the window
		-- refuses before the view moves and the roster says so.
		if string.sub(agent.cwd, 1, 1) == "/" then
			table.insert(out, item("git-agent=" .. pane, "Open in git block", "git-agent"))
			-- Tern's Files pane (the file tree), which also works outside a
			-- repository: it follows the focused block, so the agent's pane
			-- comes forward first. Another window's agent has no pane here,
			-- and Tern's focus would unpark a parked one into the shown tab.
			if agent.window == nil and agent.parked ~= true and agent.state ~= "parked" then
				table.insert(out, item("files-agent=" .. pane, "Show in Files pane", "files-agent"))
			end
		end
	end
	if move == true and require("./session_move").offers(agent) then
		table.insert(out, item("move-open=" .. pane, "Move to project…"))
	end
	table.insert(out, "-")
	if agent.cwd ~= "" then
		table.insert(out, item("copy-path=a" .. pane .. "|" .. agent.cwd, "Copy path"))
	end
end

-- An agent's card or line. Only what no click or tap on the card reaches:
-- the new-agent form for this project (agents view; the projects view's plus
-- is on the project header), its project's commands (`run`, RunLayer.menu;
-- user, 2026-12-04: Run on agent card menus too, as on the project card's),
-- the restart review of an idle agent on an
-- older omp (no card shows a pill for it), the restart of an
-- agent Tern no longer draws once its card has left the queue (a dismissed
-- one: the queue's card has the button), copy the path, a shell tab in its
-- folder, copy its last message, omp's context and model commands (an omp
-- at its prompt or working; `roles` are omp's model roles, role -> model),
-- and close the agent where the card has no x (a needs-you card, a parked
-- agent's row). Nil when only the header would be left. `place`: a small
-- pane leaves out the entries that act in the Mac window; the copy row names
-- its `noun`.
--
-- Groups (user, 2026-11-17: "increase concision and understanding of the
-- menu"): what moves the card (snooze, done, wake, restart, crew) first, as
-- a needs-you card's menu is mostly opened for those; then what opens or
-- starts somewhere else (new agent, Run, terminal, git block, Files pane);
-- then what copies (path, last message, the held node's text; 2026-11-18:
-- "can all the copy options be grouped?"); then omp's context commands;
-- then its models; close last. Labels are a verb and its object, without
-- articles.
--
-- `member`: a crew member's tab and the parts of the open tab (Crew.card).
-- Its menu leaves Snooze and Wake to the crew's header (Menus.crew): on a
-- crew they take every member, not the one on the tab.
function Menus.agent(agent: C.Agent, view: string, now: number, roles: { [string]: string }?, order: { string }?, place: Place?, keys: any?, run: { Entry }?, list: C.List?, member: boolean?): { Entry }?
	local pane = tostring(agent.pane)
	local out: { Entry } = { { header = Menus.clip(agent.title, "Agent") } }
	-- Why its card shows less (lib/bare_omp.luau). Its restart is here only
	-- while it is idle, and only when a restart can load the extension.
	local omp = agent.omp
	local bare = omp ~= nil and omp.bare == true
	if bare and omp ~= nil then
		table.insert(out, { header = require("./bare_omp").WORDS })
		if omp.no_extension ~= false then table.insert(out, item("bare-guide", "Install guide")) end
		if agent.state == "idle" and agent.undrawn ~= true and omp.no_extension ~= true then
			table.insert(out, if omp.no_extension == false then item("restart=" .. pane, "Restart for live details")
				else item("restart=" .. pane, "Review restart"))
		end
		table.insert(out, "-")
	end
	-- A small pane may be the phone, which has no ⏎ to jump with. The phone
	-- shows the sessions of every window. Not for a pane in no tab.
	if not mac_window(place) and agent.parked ~= true and agent.state ~= "parked" and agent.state ~= "exited" then
		table.insert(out, item("jump=" .. pane, "Open pane"))
		table.insert(out, "-")
	end
	-- A needs-you card's x closes it, so marking it done (it moves to idle)
	-- is here (user, 2026-11-06: "change the tick to a cancel x in the
	-- header - it will kill the session. if the user wants to mark as done
	-- (move to idle) they could long press and select from menu").
	if member ~= true then
		add_snooze(out, agent, now, list)
	end
	if agent.lane == "needs" then
		table.insert(out, item("dismiss=" .. require("./shown").dismiss(agent), "Dismiss", "dismiss"))
	end
	if member ~= true then
		add_wake(out, agent, list)
	end
	-- An idle agent on an older omp restarts at once; one Tern no longer
	-- draws restarts at once while idle, and reviews first while it works
	-- or waits (Route.restart_at_once).
	if agent.undrawn == true and agent.lane ~= "needs" and omp ~= nil then
		table.insert(out, item("restart=" .. pane, "Restart it (Tern stopped drawing it)"))
	elseif omp ~= nil and omp.outdated and agent.state == "idle" and (not bare or omp.no_extension == true) then
		-- Names the action and its target (user, 2026-11-20: "Review the
		-- restart" meant nothing to most users).
		if omp.latest ~= nil then
			table.insert(out, item("restart=" .. pane, "Restart on omp " .. omp.latest))
		else
			table.insert(out, item("restart=" .. pane, "Restart on newer omp"))
		end
	end
	-- Leave crew and join crew (CONTEXT.md): only for an agent that something
	-- spawned. One that reports to you joins its parent's crew; one that
	-- reports to its parent leaves it.
	if agent.lineage ~= nil and agent.omp_session ~= nil then
		if agent.reports_to == "user" then
			table.insert(out, item("crew-join=" .. pane, "Join parent's crew"))
		else
			table.insert(out, item("crew-leave=" .. pane, "Leave crew (reports to you)"))
		end
	end
	-- What opens somewhere else, then what copies (user, 2026-11-18: group
	-- the copy entries).
	add_folder(out, agent, view, run, place, true)
	add_turn(out, agent)
	table.insert(out, COPY)
	-- omp's own commands, sent as typed in the card's field: what they did
	-- shows under it (lib/commands.luau). While a dialog waits for you, the
	-- keys would go to the dialog, so a pick waits for your answer
	-- (lib/after_dialog.luau; user, 2026-12-10), under a dim line that says so;
	-- only where the list names the session, which the pick must keep to.
	local after = require("./after_dialog").waits(agent, "cmd")
	if Menus.takes_compact(agent) then
		table.insert(out, "-")
		if after then
			table.insert(out, { header = "After you answer" })
		end
		add_compact(out, pane)
		-- A role switch types omp's own model-cycle chord (Ctrl+P) until the
		-- session is on the role, so omp records it (lib/role_switch.luau);
		-- /switch would record "temporary". One line for each role in omp's
		-- Ctrl+P cycle, the roles you set to cycle (the user's own roles and
		-- order, with this agent's own selectors: ModelRole.session_roles), in
		-- that order (user, 2026-11-28: "there should be a switch line for
		-- each role the user has set toggleable"): role first, then what the
		-- session runs as after it (ModelRole.target). The role the session
		-- runs on now (lib/model_role.luau, omp's own rule) is a dim line in
		-- its place with its model and level (ModelRole.whole). When the
		-- session left that role's own level (Shift+Tab), its line switches
		-- back to the level with omp's thinking chord, and the dim line goes
		-- above the entries, where it also stands for a pick with no role.
		-- The agent's own chords when its feed names them (C.Agent.omp_keys).
		local bindings = OmpKeys.read(agent.omp_keys or keys)
		agent = RoleSwitch.shown(agent, agent.pane)
		-- These wait for no answer when omp takes them without keys.
		if after and agent.picks then table.insert(out, "-") end
		add_effort(out, agent, bindings)
		local own = ModelRole.session_roles(roles, agent.role_overrides)
		local cycle = if own ~= nil then ModelRole.cycle(own, nil, nil, order) else nil
		local now_on = if own ~= nil then ModelRole.current(own, agent.current_model, agent.model_role, order) else nil
		local gap = if now_on ~= nil and cycle ~= nil and table.find(cycle, now_on) ~= nil and (agent.picks == true or OmpKeys.typeable(bindings.thinking) ~= nil)
			then RoleSwitch.level_gap(own, now_on, agent.effort_configured) else nil
		-- One role is enough to put its level back or to show the role the
		-- session is on; switching needs two.
		local on_cycle = now_on ~= nil and cycle ~= nil and table.find(cycle, now_on) ~= nil
		if own ~= nil and cycle ~= nil and (#cycle > 1 or on_cycle) then
			if not after or agent.picks then
				table.insert(out, "-")
			end
			local whole = ModelRole.whole(own, agent.current_model, agent.model_role, agent.effort, agent.effort_configured, order)
			local in_place = whole ~= nil and now_on ~= nil and gap == nil and table.find(cycle, now_on) ~= nil
			if whole ~= nil and not in_place then
				table.insert(out, { header = "Now on " .. Menus.clip(whole, "") })
			end
			for _, role in cycle do
				local model = own[role]
				if role == now_on and gap == nil then
					if in_place then
						table.insert(out, { header = "Now on " .. Menus.clip(whole :: string, "") })
					end
				elseif role == now_on then
					-- Its own level back (`role-level`, omp's thinking chord).
					table.insert(out, item("role-level=" .. pane .. ":" .. role, "Switch to " .. Menus.clip(ModelRole.target(own, role, agent.effort, agent.effort_configured, nil), "Role")))
				elseif type(model) == "string" and string.match(model, "^[%w%._:/%-]+$") ~= nil then
					local passed = if agent.picks then nil else RoleSwitch.passed(own, bindings, agent.current_model, agent.model_role, role, order, agent.cycle_role)
					table.insert(out, item("role-switch=" .. pane .. ":" .. role, "Switch to " .. Menus.clip(ModelRole.target(own, role, agent.effort, agent.effort_configured, passed), "Role")))
				end
			end
		end
	end
	-- The x is on a working card, an open idle card, a needs-you card and an
	-- exited row.
	if agent.state == "parked" then
		table.insert(out, "-")
		table.insert(out, item("sheet-close=" .. pane, "Close the agent", "sheet-close", { danger = true }))
	end
	return finish(out, place)
end

-- A crew card's header, and all of a closed crew card: what acts on the
-- crew, not on one member (user, 2026-12-21: the lead's own Join parent's
-- crew there was wrong for a crew card). Snooze and Wake take every member
-- that needs you or is snoozed (lib/snooze.luau); the lead's folder stands
-- for the crew's (the header shows the lead's mark and title). What acts on
-- one member (Dismiss, Leave or Join crew, restart, the last message, omp's
-- commands) is on its tab (Menus.agent `member`); the header's x closes the
-- crew. `lead`: the crew's root; nil when only the header would be left.
function Menus.crew(lead: C.Agent, view: string, now: number, place: Place?, run: { Entry }?, list: C.List?): { Entry }?
	local out: { Entry } = { { header = Menus.clip(lead.title, "Crew") } }
	add_snooze(out, lead, now, list)
	add_wake(out, lead, list)
	add_folder(out, lead, view, run, place)
	table.insert(out, COPY)
	return finish(out, place)
end

-- A background agent's row (an agent in a session of a closed window): only
-- what its icons do not reach, the path and a shell tab in its folder. Nil
-- when only the header would be left.
function Menus.background(row: C.Background, place: Place?): { Entry }?
	local out: { Entry } = { { header = Menus.clip(row.title, "Agent") } }
	if row.cwd ~= "" then
		if mac_window(place) then
			table.insert(out, item("terminal=" .. row.cwd, "Open terminal here"))
			table.insert(out, "-")
		end
		table.insert(out, item("copy-path=g" .. row.pane .. "|" .. row.cwd, "Copy path"))
	end
	table.insert(out, COPY)
	return finish(out, place)
end

export type ProjectFacts = {
	name: string,
	label: string?,
	cwd: string?,
	-- The project card's number in the view: the copy entries name the row
	-- they came from, so a check pops on that one row (lib/fx.luau).
	key: string?,
	-- Its agents in the needs lane, each with what it asks (Shown.need).
	needs: { string },
	-- The Run submenu's entries (RunLayer.menu); nil: no submenu.
	run: { Entry }?,
}

-- The row a copy entry came from, `<kind><key>|`: `p` the project card, `s`
-- its past session line. No key (a plain value) names no row.
local function origin(kind: string, facts: ProjectFacts): string
	return if facts.key ~= nil then kind .. facts.key .. "|" else ""
end

-- A project card, on its header and its free space: its Run submenu (the
-- folder's commands and runs), a shell tab and Tern's git block for its
-- folder (the git facts open it too, but only while the git chip is on and
-- the repo is not clean), copy the path and, with two or more agents that
-- need you, dismiss them all (the check of each card, one by one). Nil
-- when only the header would be left.
function Menus.project(facts: ProjectFacts, place: Place?): { Entry }?
	local out: { Entry } = { { header = Menus.clip(facts.label or facts.name, "Unknown project") } }
	local cwd = facts.cwd
	if cwd ~= nil and facts.name ~= "" then
		table.insert(out, item("sph:pick-open=" .. #cwd .. ":" .. cwd .. facts.name, "Move to a sphere"))
		table.insert(out, "-")
	end
	add_run(out, facts.run, place)
	if cwd ~= nil and mac_window(place) then
		table.insert(out, item("terminal=" .. cwd, "Open terminal here"))
		table.insert(out, item("git=" .. cwd, "Open in git block"))
	end
	table.insert(out, "-")
	if cwd ~= nil then
		table.insert(out, item("copy-path=" .. origin("p", facts) .. cwd, "Copy path"))
	end
	table.insert(out, COPY)
	if #facts.needs >= 2 then
		table.insert(out, "-")
		table.insert(out, item("dismiss-all=p:" .. table.concat(facts.needs, ",") .. ":" .. facts.name, "Dismiss all that need you"))
	end
	return finish(out, place)
end

-- A past session's line: a shell tab in the project's folder, then the copy
-- entries: its file's path, the project's, the command that resumes it.
function Menus.past(session: C.PastSession, facts: ProjectFacts, place: Place?): { Entry }
	local out: { Entry } = { { header = Menus.clip(session.title, "Past session") } }
	local cwd = facts.cwd
	if cwd ~= nil and mac_window(place) then
		table.insert(out, item("terminal=" .. cwd, "Open terminal here"))
		table.insert(out, "-")
	end
	table.insert(out, item("copy-path=" .. origin("s", facts) .. session.file, "Copy session file path"))
	if cwd ~= nil then
		table.insert(out, item("copy-path=" .. origin("s", facts) .. cwd, "Copy path"))
	end
	table.insert(out, item("copy-resume=" .. origin("s", facts) .. session.file, "Copy resume command"))
	table.insert(out, COPY)
	-- The header and the session file's entry: never nil.
	return finish(out, place) :: { Entry }
end

return Menus
