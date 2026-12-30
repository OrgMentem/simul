--!strict
-- Quick actions on a card and in the settings (0.91.0; user, 2026-11-11,
-- after the quick prototype: "card a, settings p"; lib/quick.luau holds the
-- rules).
--
-- The card's row: the actions whose states hold now, in list order, in one
-- row that scrolls sideways (the user: "make it a horizontally scrollable row,
-- unconstrained number"); a chip on each button's corner; ⌃1..⌃4 on the
-- first four of a card that is not working.
--
-- The Replies page (settings P): first what a card shows in each state, then
-- one line per action (the button as it looks, what it sends, its states as
-- pills, ↑ ↓ to move it, a trash), then "＋ add an action". The edited line
-- holds the button as it will look, its text field and an ⓘ on one row
-- (the user: "the badge preview and name field should share a row"), the
-- states as chips that toggle, what it sends with omp's notes on it, and how
-- it goes to a working agent. Lines are keyed as the sheet's rows
-- (`row-<i>` > `r` > `label` | `prompt`), so the sheet's own editing
-- (roster.luau begin_quick, commit_quick; lib/native.luau) runs them.

local C = require("./contracts")
local Commands = require("./commands")
local Palette = require("./palette")
local Quick = require("./quick")
local SendCounts = require("./send_counts")
local TextEdit = require("./textedit")
local U = require("./ui")
local Asks = require("./asks")
local require = require("./once")(function(path: string): any return (require(path)) end)

local VQuick = {}

local function chip_node(chip: Quick.Chip, mini: boolean?): any
	local kids: { any } = {}
	if chip.held then
		table.insert(kids, U.icon("clock"))
	end
	if chip.text ~= "" then
		table.insert(kids, U.text("ar-qa-chip-t", chip.text, "t"))
	end
	return U.el("span", { key = "chip", class = "ar-qa-chip is-" .. chip.tone .. (if mini then " is-mini" else ""), title = chip.title }, kids)
end

-- The index alone can name a different button by the time a tap arrives.
-- SendCounts.id covers the label and prompt; the same words can also change
-- from an ordinary reply to a steer or a follow-up.
function VQuick.tap(agent: C.Agent, n: number, a: C.QuickAction): string
	return string.format("%d:%d:%s:%s:%s:%s", agent.pane, n, agent.state, a.mode or "", table.concat(a.when, "."), SendCounts.id(a))
end

-- The row of a card that takes a quick action. `sending`: the action whose
-- send is on its way or just went, `state` its draft's state
-- (lib/composer_mark.luau `quiet`): its button pulses on the way, holds a clock while omp queues
-- it, and flashes once when the agent has it, as the field's arrow does.
-- `ask`: the ask button (lib/v_asks.luau ask_button), the row's one control
-- that opens a picker: a round button with the open asks' count as its face
-- (a check once all are answered) sits over the row's right end, and the
-- replies scroll under it. Every button left of it sends (quick.css; user,
-- 2026-11-14, prototype askpin A/5, and 2026-11-26).
function VQuick.row(ctx: C.ViewCtx, agent: C.Agent, sending: number?, state: string?, ask: { open: number, act: string, label: string }?): any?
	local actions = ctx.settings.actions or {}
	local working = agent.state == "working"
	-- Each button names the warning on screen: a tap from before it does not
	-- confirm it (lib/shown.luau).
	local draft = ctx.ui.drafts[tostring(agent.pane)]
	local function act(name: string, value: string): string
		return name .. "=" .. require("./shown").send(value, draft)
	end
	local items = Quick.items(actions, agent, Quick.no_plain(agent))
	local keys = Quick.keys(agent, items)
	local buttons: { any } = {}
	-- A turn that asks one pick between options the agent names (0.128.0;
	-- user, 2026-11-15, design A): its options lead the row, each sends its
	-- own words; a phone shows only the agent's label of each ("★ 1", "2")
	-- when every option has one (cards.css), since the reply's list says what
	-- each is. "which of these" takes more than one tap, so the ask button
	-- answers it (lib/v_asks.luau ask_button), not the bar.
	-- Quick.items leaves "advise" out when the agent recommends an
	-- option: the starred option says the same, by name. The
	-- bar answers the turn's one ask, whatever steps stand beside it
	-- (0.186.0, lib/asks.luau Asks.asks).
	local asked = Asks.asks(Asks.items(agent))
	local one = if #asked == 1 and not working and asked[1].options ~= nil and asked[1].answer == "choice" then asked[1] else nil
	if one ~= nil then
		local it = one :: Asks.Item
		-- The star and its edge take the request's palette tone (quick.css,
		-- cards.css), as its mark does.
		local tone = " is-t-" .. Palette.tone(ctx.settings.palette, "asks", it.group)
		local tagged = true
		for _, o in it.options :: { string } do
			if Asks.tag(o) == nil then
				tagged = false
			end
		end
		for k, o in it.options :: { string } do
			local kids: { any } = {}
			if it.rec == k then
				table.insert(kids, U.rec_star())
			end
			if tagged then
				local rest = string.match(o, "^%(?%w[%.%)]?%s+(.*)$") or ""
				table.insert(kids, U.text("ar-quick-l ar-ao-tag", Asks.tag(o) :: string, "tag"))
				if rest ~= "" then
					table.insert(kids, U.text("ar-quick-l ar-ao-l ar-ao-rest", rest, "l"))
				end
			else
				table.insert(kids, U.text("ar-quick-l ar-ao-l", o, "l"))
			end
			table.insert(buttons, U.el("button", {
				key = "o" .. k,
				class = "ar-quick ar-ao-q" .. (if it.rec == k then " is-rec" .. tone else "") .. (if tagged then " is-tagged" else ""),
				title = "Sends: " .. o .. (if it.rec == k then " · the agent recommends it" else ""),
				-- The pick it was drawn for: a tap that comes after the card
				-- asks another sends nothing (roster.luau `quick-opt`).
				actions = { click = act("quick-opt", string.format("%d:%d:%s", agent.pane, k, Asks.pick_key(it, k) or "")) },
			}, kids))
		end
	end
	-- One sign-in: "done" says you signed in, sent at once, only while the
	-- card asks the sign-in it was drawn for (Asks.signin_key).
	if #asked == 1 and asked[1].group == "sign_in" and not working then
		table.insert(buttons, U.el("button", {
			key = "signed",
			class = "ar-quick ar-ao-q",
			title = "Sends: " .. Asks.SIGNED_IN,
			actions = { click = act("quick-done", string.format("%d:%s", agent.pane, Asks.signin_key(agent, asked[1]))) },
		}, { U.text("ar-quick-l", "done", "l") })) -- c11-ok: sends a sign-in reply; this is the action label.
	end
	for _, it in items do
		local a = it.a
		local chip = Quick.chip(a, agent)
		local kids: { any } = {}
		local k = keys[it.n]
		if sending == it.n and state == "queued" then
			table.insert(kids, U.el("span", { key = "clock", class = "ar-quick-clock" }, { U.icon("clock") }))
		end
		if k ~= nil then
			table.insert(kids, U.keycap({ scope = "agents", keys = { "⌃", tostring(k) }, label = "Quick action " .. k } :: any))
		end
		table.insert(kids, U.text("ar-quick-l", a.label, "l"))
		if chip ~= nil then
			table.insert(kids, chip_node(chip))
		end
		local class = "ar-quick" .. (if chip ~= nil then " has-corner" else "")
		if sending == it.n then
			class ..= if state == "sent" then " is-sent" elseif state == "queued" then " is-flying is-held" else " is-flying"
		end
		local sends = a.prompt
		local how = if chip ~= nil and chip.tone == "steer" then "Steers: " else "Sends: "
		table.insert(buttons, U.el("button", {
			key = "q" .. it.n,
			class = class,
			title = (if chip ~= nil and chip.title ~= nil then chip.title .. " · " else "") .. how .. sends,
			actions = { click = act("quick", VQuick.tap(agent, it.n, a)) },
		}, kids))
	end
	if #buttons == 0 and ask == nil then
		return nil
	end
	local kids: { any } = { U.div("ar-qa-scroll", buttons, "s") }
	if ask ~= nil then
		table.insert(kids, U.el("button", {
			key = "asks",
			-- The asks' palette tone, as their marks (lib/v_asks.luau).
			class = "ar-quick ar-qa-asks is-t-" .. Palette.tone(ctx.settings.palette, "asks", "decide"),
			title = ask.label,
			attrs = { ["aria-label"] = ask.label },
			actions = { click = ask.act },
		}, {
			if ask.open > 0 then U.text("ar-qa-asks-c", tostring(ask.open), "c") else U.icon("check"),
		}))
	end
	local class = "ar-quicks ar-qa-row" .. (if working then " is-steers" else "") .. (if ask ~= nil then " has-asks" else "") .. (if #buttons == 0 then " is-asks-only" else "")
	return U.div(class, kids, "quick")
end

-- Settings ----------------------------------------------------------------------------

-- The extension, skill and prompt commands of the listed omps (their feeds),
-- or nil when no feed lists them.
local function known(ctx: C.ViewCtx): { string }?
	return if ctx.list ~= nil then ctx.list.facts.commands else nil
end

local function short(when: string): string
	for _, w in C.WHEN do
		if w.key == when then
			return w.short
		end
	end
	return when
end

-- A field of a line: the editor is always in the tree (a tap lands on it),
-- the preview covers it while closed; a closed line's label shows the button
-- itself (`preview`). `sub`: a quiet line under the preview, which the
-- closed editor covers too, so a tap on it edits as one on the button.
local function field(ctx: C.ViewCtx, part: string, buf: any, active: boolean, placeholder: string, label: string?, preview: any?, sub: string?): any
	local kids: { any } = {}
	if label ~= nil then
		table.insert(kids, U.text("ar-field-l", label))
	end
	table.insert(kids, preview or U.text("ar-set-preview ar-qa-p-" .. part .. (if buf.text == "" then " is-empty" else ""), if buf.text == "" then placeholder else buf.text, "preview"))
	if sub ~= nil then
		table.insert(kids, U.text("ar-qa-sends ar-lquiet", sub, "sends"))
	end
	table.insert(kids, U.node("editor", {
		key = "editor", class = "ar-set-input is-" .. part, text = buf.text, cursor = TextEdit.cursor16(buf),
		placeholder = placeholder, maxLines = if part == "prompt" then 4 else 1,
		followCursor = if part == "prompt" then active and require("./composer_scroll").follow(ctx, buf) else nil,
	}))
	return U.div("ar-field ar-pref-field ar-qa-f is-" .. part .. (if active then " is-active" else ""), kids, part)
end

-- The button as a card shows it to an idle agent (or to a working one, when
-- it shows only while the agent works).
local function preview(a: C.QuickAction): any
	local only_working = #a.when == 1 and a.when[1] == "working"
	local chip = Quick.chip(a, ({ state = if only_working then "working" else "idle" } :: any) :: C.Agent)
	local kids: { any } = { U.text("ar-quick-l", if a.label ~= "" then a.label else "new action", "l") }
	if chip ~= nil then
		table.insert(kids, chip_node(chip))
	end
	return U.el("span", { key = "preview", class = "ar-quick ar-qa-preview" .. (if chip ~= nil then " has-corner" else "") }, kids)
end

local function notes_node(key: string, notes: { Quick.Note }): any?
	if #notes == 0 then
		return nil
	end
	local kids: { any } = {}
	for i, note in notes do
		table.insert(kids, U.el("div", { key = "n" .. i, class = "ar-qa-note is-" .. note.tone }, {
			U.icon(if note.tone == "warn" then "warn" else "info"),
			U.text("ar-qa-note-t", note.text, "t"),
		}))
	end
	return U.div("ar-qa-notes", kids, key)
end

-- What the edited line's ⓘ opens (lib/info.luau).
local INFO = {
	"A badge shows how the action sends. btw asks beside the turn. A command badge names the command. steer reaches a working agent at its next step. A clock means after the turn.",
	"Use the trash button or clear both fields to remove an action.",
}

-- The overlay restores focus. Only a click can change a chip.
local function choice_button(props: any, kids: { any }, act: string, keep: boolean): any
	local button = U.el("button", props, kids)
	if keep then U.keep_tap(button, "stay") end
	button.p.actions = { click = act }
	return button
end

-- The states of the line being edited, as chips that toggle.
local function state_choices(n: number, set: { [string]: boolean }, ruled: boolean, keep: boolean): any
	local opts: { any } = {}
	for _, w in C.WHEN do
		local by_rules = ruled and Quick.RULED[w.key] == true
		table.insert(opts, choice_button({
			key = w.key,
			class = "ar-btn ar-choice ar-qa-when" .. (if set[w.key] then " is-on" else ""),
			title = (if set[w.key] then "Remove condition: " else "Add condition: ") .. w.long .. (if by_rules then " (local phrase rules can miss this state)" else ""),
		}, {
			if set[w.key] then U.icon("check") else U.icon("plus"),
			U.text("ar-btn-l", w.short, "l"),
			if by_rules then U.text("ar-qa-ruled", "Rules", "r") else nil,
		}, string.format("qa-when=%d:%s", n, w.key), keep))
	end
	return U.div("ar-qa-pick", {
		U.text("ar-field-l", if next(set) == nil then "Never shows" else "Shows for any selected state", "l"),
		U.div("ar-qa-opts", opts, "opts"),
	}, "when")
end

-- How the line being edited goes to a working agent.
local function mode_choices(n: number, mode: string, keep: boolean): any
	local opts: { any } = {}
	for _, o in {
		{ key = "now", label = "steer", title = "omp reads it at the next step" },
		{ key = "after", label = "after the turn", title = "omp queues it until the turn ends" },
	} do
		table.insert(opts, choice_button({
			key = o.key,
			class = "ar-btn ar-choice ar-qa-when" .. (if o.key == mode then " is-on" else ""),
			title = o.title,
		}, { U.text("ar-btn-l", o.label, "l") }, string.format("qa-mode=%d:%s", n, o.key), keep))
	end
	return U.div("ar-qa-pick", { U.text("ar-field-l", "To a working agent", "l"), U.div("ar-qa-opts", opts, "opts") }, "mode")
end

-- The states of a closed line, as quiet pills (a tap edits the line); the
-- title names them all.
local function state_pills(a: C.QuickAction, n: number): any
	local kids: { any } = {}
	local names: { string } = {}
	if #a.when == 0 then
		table.insert(kids, U.text("ar-qa-pill-t is-none", "Never", "none"))
	end
	for i, w in a.when do
		table.insert(names, short(w))
		if i == 3 then
			table.insert(kids, U.text("ar-qa-pill-t is-more", "+" .. (#a.when - 2), "more"))
		elseif i < 3 then
			table.insert(kids, U.text("ar-qa-pill-t", short(w), "w" .. i))
		end
	end
	local title = if #names == 0 then nil else "Shows for: " .. table.concat(names, ", ")
	return U.el("button", { key = "w", class = "ar-qa-pill", title = title, actions = { click = "qa-edit=" .. n } }, kids)
end

-- The buttons a card in state `when` shows, small, in card order, with their
-- keys and chips; a tap on one edits its line.
local function mini_row(actions: { C.QuickAction }, when: C.When, ruled: boolean): any
	local agent = Quick.sample(when, ruled)
	local items = Quick.items(actions, agent, Quick.no_plain(agent))
	local keys = Quick.keys(agent, items)
	local kids: { any } = {}
	for _, it in items do
		local chip = Quick.chip(it.a, agent)
		local parts: { any } = {}
		if keys[it.n] ~= nil then
			table.insert(parts, U.text("ar-qa-mini-k", "⌃" .. keys[it.n], "k"))
		end
		table.insert(parts, U.text("ar-qa-mini-l", it.a.label, "l"))
		if chip ~= nil then
			table.insert(parts, chip_node(chip, true))
		end
		table.insert(kids, U.el("button", { key = "m" .. it.n, class = "ar-qa-mini", title = "Edit “" .. it.a.label .. "”", actions = { click = "qa-edit=" .. it.n } }, parts))
	end
	if #kids == 0 then
		table.insert(kids, U.text("ar-qa-mini-none", "No buttons", "none"))
	end
	return U.div("ar-qa-minis", kids, "m")
end

-- What a card shows in each state, above the list. With the classifier off,
-- the states the phrase rules decide say so; with no action on any turn, a
-- warning: a finished turn whose reason is missed or late shows no button.
-- Its heading folds the states away (`qa-prev`); the notes stay, as they
-- warn about the list itself. `counts` (lib/send_counts.luau): under each
-- state, a line of how your sends went while it held.
local function preview_block(actions: { C.QuickAction }, ruled: boolean, open: boolean, counts: SendCounts.Counts?): any
	local rows: { any } = {}
	for _, w in (if open then C.WHEN else {}) do
		local by_rules = ruled and Quick.RULED[w.key] == true
		local sent = if counts ~= nil then SendCounts.summary(counts.states[w.key]) else nil
		table.insert(rows, U.el("div", { key = w.key, class = "ar-qa-prev-row" .. (if by_rules then " is-ruled" else "") }, {
			U.el("span", { key = "s", class = "ar-qa-prev-s", title = if by_rules then "Local phrase rules decide this state" else nil }, {
				U.text("ar-qa-prev-n", w.short, "n"),
				if by_rules then U.text("ar-qa-ruled", "Rules", "r") else nil,
			}),
			U.div("ar-qa-prev-b", {
				mini_row(actions, w.key, ruled),
				if sent ~= nil then U.text("ar-qa-prev-c ar-lquiet", sent, "c") else nil,
			}, "b"),
		}))
	end
	local kids: { any } = { U.el("button", {
		key = "h", class = "ar-qa-prev-h",
		attrs = { ["aria-expanded"] = tostring(open) },
		actions = { click = "qa-prev=" .. (if open then "0" else "1") },
	}, { U.icon(if open then "chev" else "chev-r"), U.text("ar-qa-prev-t", "Preview by state", "t") }) }
	local notes: { Quick.Note } = {}
	if ruled then
		table.insert(notes, { tone = "info", text = "With the classifier off, phrase rules can miss asks and offers or count rhetorical questions as asks." })
	end
	if not Quick.any_turn(actions) then
		table.insert(notes, { tone = "warn", text = "No action uses “any turn”. A missing or late reason can leave a card without buttons." })
	end
	if open and counts ~= nil then
		table.insert(notes, { tone = "info", text = "Sends from Simul since " .. SendCounts.day(counts.since) .. ", under each state that held. One send can count in several states." })
	end
	local node = notes_node("notes", notes)
	if node ~= nil then
		table.insert(kids, node)
	end
	if open then table.insert(kids, U.div("ar-qa-prev-rows", rows, "rows")) end
	return U.el("div", { key = "prev", class = "ar-qa-prev" }, kids)
end

-- The line being edited.
local function edit_row(ctx: C.ViewCtx, extra: any, n: number, i: number, cur: string): any
	local actions = ctx.settings.actions or {}
	local edit = extra.edit
	local part = extra.part
	local keep = extra.field == "quick" and (part == "label" or part == "prompt")
	local set: { [string]: boolean } = edit.when or {}
	local when: { C.When } = {}
	for _, w in C.WHEN do
		if set[w.key] then table.insert(when, w.key) end
	end
	local shown: C.QuickAction = { label = edit.label.text, prompt = edit.prompt.text, when = when, mode = if edit.mode == "after" then "after" else nil }
	local ruled = ctx.settings.classify_model == "off"
	-- The button as it will look, its text field and the ⓘ share the first
	-- row (quick.css); the label stays at `r.label`, the path the sheet's
	-- focus and native edits use (lib/v_sheets.luau field_path, parse_focus).
	local fields: { any } = {
		U.div("ar-qa-edit-pv", { preview(shown) }, "pv"),
		field(ctx, "label", edit.label, part == "label", "Button text"),
		require("./info").mark(ctx.ui, "quick-edit", "About action badges", INFO),
	}
	local twin = Quick.same_label(actions, n, edit.label.text)
	if twin ~= nil then
		table.insert(fields, notes_node("twin", { { tone = "warn", text = "Same button text as line " .. twin .. "; both can show" } }))
	end
	table.insert(fields, state_choices(n, set, ruled, keep))
	table.insert(fields, field(ctx, "prompt", edit.prompt, part == "prompt", "Message or /command", "Sends"))
	local notes = notes_node("notes", Quick.notes(edit.prompt.text, known(ctx)))
	if notes ~= nil then
		table.insert(fields, notes)
	end
	if Commands.parse(edit.prompt.text) == nil then
		table.insert(fields, mode_choices(n, edit.mode or "now", keep))
	end
	-- A save that failed (roster.luau `commit_quick`): why, at the line, with
	-- the text kept (C17).
	if extra.qa_error ~= nil then
		table.insert(fields, U.el("div", { class = "ar-set-h", key = "err" }, { U.text("ar-fail", extra.qa_error, "t") }))
	end
	-- Other versions that were not saved (lib/form_drafts.luau).
	if require("./form_drafts").other_quick(ctx.ui, edit) then
		table.insert(fields, choice_button({
			key = "draft", class = "ar-qa-link", title = "Keep this draft and show another unsaved draft",
		}, { U.text("ar-qa-link-t", "Next draft", "t") }, "qa-draft=" .. n, keep))
	end
	return U.el("div", { key = "row-" .. i, class = "ar-set ar-qa-set is-editing" .. cur }, {
		U.div("ar-set-r is-wide is-fields ar-qa-fields ar-qa-edit", fields, "r"),
	})
end

-- One action's line, closed: drag it by its grip (or any part that is not a
-- field or a button) to a new place; ⌥↑ and ⌥↓ move the line at the cursor.
local function closed_row(ctx: C.ViewCtx, a: C.QuickAction, n: number, i: number, cur: string, counts: SendCounts.Counts?): any
	local side: { any } = {}
	local notes = Quick.notes(a.prompt, known(ctx))
	if #notes > 0 and notes[1].tone == "warn" then
		table.insert(side, U.el("span", { key = "warn", class = "ar-qa-line-warn", title = notes[1].text }, { U.icon("warn") }))
	end
	table.insert(side, state_pills(a, n))
	table.insert(side, U.ibutton("del", "trash", "Remove quick action", "qa-del=" .. n, "ar-qa-del"))
	table.insert(side, U.grip())
	local sent = if counts ~= nil then counts.actions[SendCounts.id(a)] else nil
	return U.el("div", { key = "row-" .. i, class = "ar-set ar-qa-set" .. cur }, {
		U.div("ar-set-r ar-qa-fields is-closed", {
			field(ctx, "label", { text = a.label, cursor = 0 }, false, "Button text", nil, preview(a), if sent ~= nil then string.format("%d %s", sent, if sent == 1 then "send" else "sends") else nil),
			field(ctx, "prompt", { text = a.prompt, cursor = 0 }, false, "Message or /command", nil),
		}, "r"),
		U.div("ar-qa-side", side, "b"),
	})
end

-- The page's first line: what the order means and "defaults" (off while the
-- list is the defaults), or after a removal the action removed and "undo",
-- or after "defaults" a note and "undo" while the list is still the defaults.
local function head_row(extra: any, actions: { C.QuickAction }): any
	local removed = extra.removed
	local defaults = C.is_default_actions(actions)
	local note = if removed ~= nil then "“" .. removed.a.label .. "”"
		elseif extra.reset ~= nil and defaults then "Built-in actions restored"
		else nil
	if note ~= nil then
		return U.el("div", { key = "note", class = "ar-qa-head is-undo" }, {
			U.text("ar-qa-head-t", note, "t"),
			U.el("button", { key = "undo", class = "ar-qa-link", title = if removed ~= nil then "Restore the removed action" else "Restore the list you had", actions = { click = "qa-undo" } }, { U.text("ar-qa-link-t", "Undo", "t") }),
		})
	end
	return U.el("div", { key = "note", class = "ar-qa-head" }, {
		U.text("ar-qa-head-t", "Cards show matching actions in list order", "t"),
		U.el("button", {
			key = "defaults",
			class = "ar-qa-link" .. (if defaults then " is-off" else ""),
			title = if defaults then "This list is the built-in actions" else "Replace this list with the built-in actions",
			actions = if defaults then nil else { click = "qa-defaults" },
		}, { U.text("ar-qa-link-t", "Restore defaults", "t") }),
	})
end

-- The Replies page; `first` is #Sheets.SETTINGS, so action n is row first + n
-- and the add line the row after the last action. The first `extra.qa_count`
-- lines sit in one list that Tern's `drag` reorders (`qa-drag`;
-- Sheets.dragged turns a drop into `qa-place`), the rest after it: the add
-- line, so nothing drags it. No drag while a field has the typing, and the
-- count holds still then, so the line being edited keeps its path
-- (Sheets.row_path) when another window adds or removes an action.
-- The preview starts folded where `fold` says (a touch layout: the sheet's
-- drawer), open elsewhere, until its heading is tapped (`extra.qa_prev`).
function VQuick.settings_page(ctx: C.ViewCtx, sheet: C.Sheet, extra: any, first: number, fold: boolean): { any }
	local actions = ctx.settings.actions or {}
	if extra.field ~= "quick" or extra.qa_count == nil then extra.qa_count = #actions end
	local count = extra.qa_count
	local open = if extra.qa_prev ~= nil then extra.qa_prev == true else not fold
	-- The send counts, read once for the page (lib/send_counts.luau).
	local counts = SendCounts.read(tern)
	local body: { any } = { head_row(extra, actions), preview_block(actions, ctx.settings.classify_model == "off", open, counts) }
	local rows: { any }, after: { any } = {}, {}
	for n = 1, #actions + 1 do
		local i = first + n
		local cur = if sheet.sel == i then " is-cur" else ""
		local line: any = nil
		if extra.field == "quick" and sheet.sel == i and extra.edit ~= nil then
			line = edit_row(ctx, extra, n, i, cur)
		elseif actions[n] ~= nil then
			line = closed_row(ctx, actions[n], n, i, cur, counts)
		elseif #actions < C.LIMIT.actions then
			-- The line after the last: a tap on it edits a new action.
			line = U.el("div", { key = "row-" .. i, class = "ar-set ar-qa-set is-add" .. cur }, {
				U.div("ar-set-r ar-qa-fields is-closed is-add", {
					field(ctx, "label", { text = "", cursor = 0 }, false, "Add action"),
					field(ctx, "prompt", { text = "", cursor = 0 }, false, ""),
				}, "r"),
			})
		end
		if line ~= nil then table.insert(if n <= count then rows else after, line) end
	end
	if #rows > 0 then
		table.insert(body, U.el("div", { key = "qa", class = "ar-set-drag", drag = if extra.field ~= nil then nil else "qa-drag" }, rows))
	end
	for _, line in after do table.insert(body, line) end
	return body
end

return VQuick
