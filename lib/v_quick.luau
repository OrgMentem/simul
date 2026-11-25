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
local TextEdit = require("./textedit")
local U = require("./ui")
local Asks = require("./asks")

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

-- The row of a card that takes a quick action. `sending`: the action whose
-- send is on its way or just went, `state` its draft's state (lib/v_card.luau
-- quiet_send): its button pulses on the way, holds a clock while omp queues
-- it, and flashes once when the agent has it, as the field's arrow does.
-- `asks`: the open requests of a card with an ask tray; a round button with
-- that count as its face (a check once all are answered) sits over the
-- row's right end, and the replies scroll under it. A tap folds the tray
-- open or shut. Only a phone shows it, in place of the folded tray's row
-- (quick.css; user, 2026-11-14, prototype askpin A/5).
function VQuick.row(ctx: C.ViewCtx, agent: C.Agent, sending: number?, state: string?, asks: number?): any?
	local actions = ctx.settings.actions or {}
	local working = agent.state == "working"
	local items = Quick.items(actions, agent, Quick.no_plain(agent))
	local keys = Quick.keys(agent, items)
	local buttons: { any } = {}
	-- A turn that asks one pick between options the agent names (0.128.0;
	-- user, 2026-11-15, design A): its options lead the row, each sends its
	-- own words; a phone shows only the agent's label of each ("★ 1", "2")
	-- when every option has one (cards.css), since the reply's list says what
	-- each is. "which of these" gets "pick some…", which opens its toggles.
	-- Quick.items leaves "you decide" and "advise me" out when the agent
	-- recommends an option: the starred option says the same, by name. The
	-- bar answers the turn's one ask, whatever steps stand beside it
	-- (0.186.0, lib/asks.luau Asks.asks).
	local asked = Asks.asks(Asks.items(agent))
	local one = if #asked == 1 and not working and asked[1].options ~= nil and (asked[1].answer == "choice" or asked[1].answer == "several") then asked[1] else nil
	if one ~= nil then
		local it = one :: Asks.Item
		-- The star, its edge and "Pick some…" take the request's palette
		-- tone (quick.css, cards.css), as its mark does.
		local tone = " is-t-" .. Palette.tone(ctx.settings.palette, "asks", it.group)
		local tagged = true
		for _, o in it.options :: { string } do
			if Asks.tag(o) == nil then
				tagged = false
			end
		end
		local function opt_button(k: number, o: string): any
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
			return U.el("button", {
				key = "o" .. k,
				class = "ar-quick ar-ao-q" .. (if it.rec == k then " is-rec" .. tone else "") .. (if tagged then " is-tagged" else ""),
				title = "Sends: " .. o .. (if it.rec == k then " · the agent recommends it" else ""),
				-- The pick it was drawn for: a tap that comes after the card
				-- asks another sends nothing (roster.luau `quick-opt`).
				actions = { click = string.format("quick-opt=%d:%d:%s", agent.pane, k, Asks.pick_key(it, k) or "") },
			}, kids)
		end
		if it.answer == "choice" then
			for k, o in it.options :: { string } do
				table.insert(buttons, opt_button(k, o))
			end
		elseif Asks.on(ctx.settings) then
			-- Marked in the reply: its pop-out; else the tray, which lists it.
			local act = if require("./v_asks").has_mark(ctx, agent, it.n) then string.format("ask-open=%d:%d", agent.pane, it.n) else "ask-show=" .. agent.pane
			table.insert(buttons, U.el("button", {
				key = "choose",
				class = "ar-quick ar-ao-choose" .. tone,
				title = "Show the items to pick",
				actions = { click = act },
			}, { U.text("ar-quick-l", "Pick some…", "l") }))
		end
	end
	-- One sign-in: "done" says you signed in, sent at once, only while the
	-- card asks the sign-in it was drawn for (Asks.signin_key).
	if #asked == 1 and asked[1].group == "sign_in" and not working then
		table.insert(buttons, U.el("button", {
			key = "signed",
			class = "ar-quick ar-ao-q",
			title = "Sends: " .. Asks.SIGNED_IN,
			actions = { click = string.format("quick-done=%d:%s", agent.pane, Asks.signin_key(agent, asked[1])) },
		}, { U.text("ar-quick-l", "done", "l") }))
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
			actions = { click = string.format("quick=%d:%d", agent.pane, it.n) },
		}, kids))
	end
	if #buttons == 0 and asks == nil then
		return nil
	end
	local kids: { any } = { U.div("ar-qa-scroll", buttons, "s") }
	if asks ~= nil then
		local label = if asks == 1 then "1 question open" else asks .. " questions open"
		table.insert(kids, U.el("button", {
			key = "asks",
			-- The asks' palette tone, as their marks (lib/v_asks.luau).
			class = "ar-quick ar-qa-asks is-t-" .. Palette.tone(ctx.settings.palette, "asks", "decide"),
			title = label,
			attrs = { ["aria-label"] = label },
			actions = { click = "ask-tray=" .. agent.pane },
		}, {
			if asks > 0 then U.text("ar-qa-asks-c", tostring(asks), "c") else U.icon("check"),
		}))
	end
	local class = "ar-quicks ar-qa-row" .. (if working then " is-steers" else "") .. (if asks ~= nil then " has-asks" else "") .. (if #buttons == 0 then " is-asks-only" else "")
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
-- itself (`preview`).
local function field(part: string, buf: any, active: boolean, placeholder: string, label: string?, preview: any?): any
	local kids: { any } = {}
	if label ~= nil then
		table.insert(kids, U.text("ar-field-l", label))
	end
	table.insert(kids, preview or U.text("ar-set-preview ar-qa-p-" .. part .. (if buf.text == "" then " is-empty" else ""), if buf.text == "" then placeholder else buf.text, "preview"))
	table.insert(kids, U.node("editor", { key = "editor", class = "ar-set-input is-" .. part, text = buf.text, cursor = TextEdit.cursor16(buf), placeholder = placeholder, maxLines = if part == "prompt" then 4 else 1 }))
	return U.div("ar-field ar-pref-field ar-qa-f is-" .. part .. (if active then " is-active" else ""), kids, part)
end

-- The button as a card shows it to an idle agent (or to a working one, when
-- it shows only while the agent works).
local function preview(a: C.QuickAction): any
	local only_working = #a.when == 1 and a.when[1] == "working"
	local chip = Quick.chip(a, ({ state = if only_working then "working" else "idle" } :: any) :: C.Agent)
	local kids: { any } = { U.text("ar-quick-l", if a.label ~= "" then a.label else "New action", "l") }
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
	"The chip on a button comes from what it sends: btw for a side question, which omp answers beside the turn; the command's name for another slash command; steer for text to a working agent; a clock for a send that waits until the turn ends.",
	"To remove an action, use the trash on its line, or save it with both texts empty.",
}

-- The states of the line being edited, as chips that toggle.
local function state_choices(n: number, set: { [string]: boolean }, ruled: boolean): any
	local opts: { any } = {}
	for _, w in C.WHEN do
		local by_rules = ruled and Quick.RULED[w.key] == true
		table.insert(opts, U.el("button", {
			key = w.key,
			class = "ar-btn ar-choice ar-qa-when" .. (if set[w.key] then " is-primary" else ""),
			title = (if set[w.key] then "Shows " else "Does not show ") .. "when " .. w.long .. (if by_rules then " (the classifier is off: the phrase rules decide it, and miss some)" else ""),
			actions = { click = string.format("qa-when=%d:%s", n, w.key) },
		}, {
			if set[w.key] then U.icon("check") else U.icon("plus"),
			U.text("ar-btn-l", w.short, "l"),
			if by_rules then U.text("ar-qa-ruled", "Rules", "r") else nil,
		}))
	end
	return U.div("ar-qa-pick", {
		U.text("ar-field-l", if next(set) == nil then "Shows when: nothing ticked, so it never shows" else "Shows when (any of these)", "l"),
		U.div("ar-qa-opts", opts, "opts"),
	}, "when")
end

-- How the line being edited goes to a working agent.
local function mode_choices(n: number, mode: string): any
	local opts: { any } = {}
	for _, o in {
		{ key = "now", label = "Steer", title = "omp reads it at its next step" },
		{ key = "after", label = "After the turn", title = "omp queues it and takes it when the turn ends" },
	} do
		table.insert(opts, U.el("button", {
			key = o.key,
			class = "ar-btn ar-choice ar-qa-when" .. (if o.key == mode then " is-primary" else ""),
			title = o.title,
			actions = { click = string.format("qa-mode=%d:%s", n, o.key) },
		}, { U.text("ar-btn-l", o.label, "l") }))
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
	local title = if #names == 0 then nil else "Shows when " .. table.concat(names, ", ")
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
local function preview_block(actions: { C.QuickAction }, ruled: boolean): any
	local rows: { any } = {}
	for _, w in C.WHEN do
		local by_rules = ruled and Quick.RULED[w.key] == true
		table.insert(rows, U.el("div", { key = w.key, class = "ar-qa-prev-row" .. (if by_rules then " is-ruled" else "") }, {
			U.el("span", { key = "s", class = "ar-qa-prev-s", title = if by_rules then "The classifier is off: the phrase rules decide this state" else nil }, {
				U.text("ar-qa-prev-n", w.short, "n"),
				if by_rules then U.text("ar-qa-ruled", "Rules", "r") else nil,
			}),
			mini_row(actions, w.key, ruled),
		}))
	end
	local kids: { any } = { U.text("ar-qa-prev-h", "A card in each state shows", "h") }
	local notes: { Quick.Note } = {}
	if ruled then
		table.insert(notes, { tone = "info", text = "The classifier is off, so the phrase rules decide asks and offers. They miss some turns, and they take any question in the reply, even a rhetorical one, as what the agent asks." })
	end
	if not Quick.any_turn(actions) then
		table.insert(notes, { tone = "warn", text = "No action shows on any turn: a card whose reason is missed or late shows no buttons." })
	end
	local node = notes_node("notes", notes)
	if node ~= nil then
		table.insert(kids, node)
	end
	table.insert(kids, U.div("ar-qa-prev-rows", rows, "rows"))
	return U.el("div", { key = "prev", class = "ar-qa-prev" }, kids)
end

-- The line being edited.
local function edit_row(ctx: C.ViewCtx, extra: any, n: number, i: number, cur: string): any
	local actions = ctx.settings.actions or {}
	local edit = extra.edit
	local part = extra.part or "label"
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
		field("label", edit.label, part == "label", "Button text"),
		-- The label field keeps the keyboard while its ⓘ opens and closes.
		require("./info").mark(ctx.ui, "quick-edit", "What the chip means, and more", INFO, { keep = true }),
	}
	local twin = Quick.same_label(actions, n, edit.label.text)
	if twin ~= nil then
		table.insert(fields, notes_node("twin", { { tone = "warn", text = "Line " .. twin .. " has the same button text: a card can show both" } }))
	end
	table.insert(fields, state_choices(n, set, ruled))
	table.insert(fields, field("prompt", edit.prompt, part == "prompt", "What it sends: text, or /btw … /handoff …", "sends"))
	local notes = notes_node("notes", Quick.notes(edit.prompt.text, known(ctx)))
	if notes ~= nil then
		table.insert(fields, notes)
	end
	if Commands.parse(edit.prompt.text) == nil then
		table.insert(fields, mode_choices(n, edit.mode or "now"))
	end
	return U.el("div", { key = "row-" .. i, class = "ar-set ar-qa-set is-editing" .. cur }, {
		U.div("ar-set-r is-wide is-fields ar-qa-fields ar-qa-edit", fields, "r"),
	})
end

-- One action's line, closed: drag it by its grip (or any part that is not a
-- field or a button) to a new place; ↑ and ↓ move it one place on the phone,
-- whose Tern has no drag yet (quick.css); ⌥↑ and ⌥↓ move the line at the
-- cursor.
local function closed_row(ctx: C.ViewCtx, a: C.QuickAction, n: number, i: number, cur: string): any
	local count = #(ctx.settings.actions or {})
	local side: { any } = {}
	local notes = Quick.notes(a.prompt, known(ctx))
	if #notes > 0 and notes[1].tone == "warn" then
		table.insert(side, U.el("span", { key = "warn", class = "ar-qa-line-warn", title = notes[1].text }, { U.icon("warn") }))
	end
	table.insert(side, state_pills(a, n))
	table.insert(side, U.ibutton("up", "arrow-up", "Move it up (earlier on the card) · ⌥↑", if n > 1 then "qa-up=" .. n else nil, "ar-qa-move" .. (if n > 1 then "" else " is-off")))
	table.insert(side, U.ibutton("down", "arrow-down", "Move it down (later on the card) · ⌥↓", if n < count then "qa-down=" .. n else nil, "ar-qa-move" .. (if n < count then "" else " is-off")))
	table.insert(side, U.ibutton("del", "trash", "Remove the quick action", "qa-del=" .. n, "ar-qa-del"))
	table.insert(side, U.grip())
	return U.el("div", { key = "row-" .. i, class = "ar-set ar-qa-set" .. cur }, {
		U.div("ar-set-r ar-qa-fields is-closed", {
			field("label", { text = a.label, cursor = 0 }, false, "Button text", nil, preview(a)),
			field("prompt", { text = a.prompt, cursor = 0 }, false, "What it sends", nil),
		}, "r"),
		U.div("ar-qa-side", side, "b"),
	})
end

-- The page's first line: what the order means and "defaults", or after a
-- removal the action removed and "undo".
local function head_row(extra: any): any
	local removed = extra.removed
	if removed ~= nil then
		return U.el("div", { key = "note", class = "ar-qa-head is-undo" }, {
			U.text("ar-qa-head-t", "Removed “" .. removed.a.label .. "”", "t"),
			U.el("button", { key = "undo", class = "ar-qa-link", title = "Put it back where it was", actions = { click = "qa-undo" } }, { U.text("ar-qa-link-t", "Undo", "t") }),
		})
	end
	return U.el("div", { key = "note", class = "ar-qa-head" }, {
		U.text("ar-qa-head-t", "A card shows an action when any of its states holds, in this order", "t"),
		U.el("button", { key = "defaults", class = "ar-qa-link", title = "Put back the default actions", actions = { click = "qa-defaults" } }, { U.text("ar-qa-link-t", "Defaults", "t") }),
	})
end

-- The Replies page; `first` is #Sheets.SETTINGS, so action n is row first + n
-- and the add line the row after the last action. The first `extra.qa_count`
-- lines sit in one list that Tern's `drag` reorders (`qa-drag`;
-- Sheets.dragged turns a drop into `qa-place`), the rest after it: the add
-- line, so nothing drags it. No drag while a field has the typing, and the
-- count holds still then, so the line being edited keeps its path
-- (Sheets.row_path) when another window adds or removes an action.
function VQuick.settings_page(ctx: C.ViewCtx, sheet: C.Sheet, extra: any, first: number): { any }
	local actions = ctx.settings.actions or {}
	if extra.field ~= "quick" or extra.qa_count == nil then extra.qa_count = #actions end
	local count = extra.qa_count
	local body: { any } = { head_row(extra), preview_block(actions, ctx.settings.classify_model == "off") }
	local rows: { any }, after: { any } = {}, {}
	for n = 1, #actions + 1 do
		local i = first + n
		local cur = if sheet.sel == i then " is-cur" else ""
		local line: any = nil
		if extra.field == "quick" and sheet.sel == i and extra.edit ~= nil then
			line = edit_row(ctx, extra, n, i, cur)
		elseif actions[n] ~= nil then
			line = closed_row(ctx, actions[n], n, i, cur)
		elseif #actions < C.LIMIT.actions then
			-- The line after the last: a tap on it edits a new action.
			line = U.el("div", { key = "row-" .. i, class = "ar-set ar-qa-set is-add" .. cur }, {
				U.div("ar-set-r ar-qa-fields is-closed is-add", {
					field("label", { text = "", cursor = 0 }, false, "＋ Add an action"),
					field("prompt", { text = "", cursor = 0 }, false, ""),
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
