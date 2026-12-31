--!strict
-- Run with: luau tests/form_answers.test.luau
-- Local edits against the ask cards captured in tests/samples/cards.luau.
local Ask = require("../lib/ask")
local C = require("../lib/contracts")
local Form = require("../lib/form")
local FormAnswers = require("../lib/form_answers")
local json = require("./helpers/json")
local cards = require("./samples/cards")

local T = require("./helpers/check")
local check = T.check

local HTML = '<form><p>Context line before the questions.</p><fieldset><legend>Pick one channel</legend><label><input type="radio" name="channel" value="stable" checked> Stable</label><label><input type="radio" name="channel" value="beta"> Beta</label></fieldset><fieldset><legend>Checks to run</legend><label><input type="checkbox" name="checks" value="lint"> Lint</label><label><input type="checkbox" name="checks" value="tests"> Tests</label></fieldset><fieldset><legend>Text</legend><label>Comment <input type="text" name="comment"></label><label>Tier <select name="tier"><option value="free">Free</option><option value="pro">Pro</option></select></label></fieldset></form>'

local function truth(name: string): C.Dialog
	return Ask.dialog(assert(Ask.read(json.decode((cards :: any)[name]))))
end

local function live_of(dialog: C.Dialog): C.Live
	return dialog.live :: C.Live
end

local function field_at(dialog: C.Dialog, i: number): C.FormField
	return (live_of(dialog).fields :: { C.FormField })[i]
end

do
	local pane = truth("start")
	local spec = assert(Form.parse(HTML))
	local state = assert(FormAnswers.start(spec, pane, live_of(pane)))
	check("a store needs the whole form", FormAnswers.start(nil, pane, live_of(pane)) == nil)
	FormAnswers.apply(state, { field = 1, note = 1, text = "for now" })
	local changed = field_at(FormAnswers.dialog(state), 1)
	check("the edited option's note shows in the card", changed.notes ~= nil and changed.notes["1"] == "for now")
	FormAnswers.apply(state, { field = 1, note = 1, text = "  " })
	check("a blank note removes it", field_at(FormAnswers.dialog(state), 1).notes == nil)
	FormAnswers.apply(state, { field = 2, pick = 1 })
	FormAnswers.apply(state, { field = 2, pick = 2 })
	FormAnswers.apply(state, { field = 2, pick = 1 })
	local target = FormAnswers.target(state)
	check("a check toggles without changing another check", #target.changes == 1 and target.changes[1].picks[1] == 2 and #target.changes[1].picks == 1)

	local agent: any = { pane = 5, state = "waiting_input", dialog = pane }
	local list: any = { agents = { agent } }
	local states: { [number]: FormAnswers.State } = {}
	local function sync(dialog: C.Dialog?)
		agent.dialog = dialog
		FormAnswers.sync(states, list, function(_list, _pane) return agent end)
	end
	FormAnswers.source = function() return Form.parse(HTML) end

	local opened = truth("text")
	field_at(opened, 3).value = "pane text"
	local local_text = assert(FormAnswers.start(spec, opened, live_of(opened)))
	FormAnswers.apply(local_text, { field = 3, text = "from the card" })
	states[5] = local_text
	local next_read = truth("text")
	field_at(next_read, 3).error = "Pane error on Comment"
	field_at(next_read, 4).error = "Pane error on Tier"
	sync(next_read)
	check("the card keeps its own text while refreshing untouched field errors",
		states[5] == local_text and field_at(agent.dialog, 3).value == "from the card"
			and field_at(agent.dialog, 3).error == nil and field_at(agent.dialog, 4).error == "Pane error on Tier")
	sync(nil)
	check("a look that cannot read the question keeps the edits", states[5] == local_text)
	agent.state = "idle"
	sync(nil)
	check("a pane that asks no more drops them", states[5] == nil)
	agent.state = "waiting_input"
	states[5] = local_text
	local replacement = truth("more")
	FormAnswers.source = function()
		return Form.parse('<label>First <input name="first" required></label><label>Long <textarea name="long"></textarea></label><label>Many <input name="many"></label>')
	end
	sync(replacement)
	check("a different form does not inherit edits", states[5] == nil and agent.dialog == replacement)
	FormAnswers.source = function() return Form.parse(HTML) end

	local previous = assert(FormAnswers.start(spec, opened, live_of(opened)))
	previous.session = "first"
	FormAnswers.apply(previous, { field = 3, text = "only for the first session" })
	states[5] = previous
	sync(truth("text"))
	agent.omp_session = "second"
	local fresh = truth("text")
	sync(fresh)
	check("a reused drawer in another session gets no previous answer", states[5] == nil and agent.dialog == fresh)
	agent.omp_session = nil

	local beta = truth("start")
	field_at(beta, 1).picked = { false, true }
	local noop = assert(FormAnswers.start(spec, pane, live_of(pane)))
	states[5] = noop
	FormAnswers.apply(noop, { field = 1, pick = 1 })
	sync(beta)
	check("tapping the selected radio leaves the next pane change alone",
		field_at(agent.dialog, 1).picked[2] and #FormAnswers.target(noop).changes == 0)
	local reverted = assert(FormAnswers.start(spec, pane, live_of(pane)))
	states[5] = reverted
	FormAnswers.apply(reverted, { field = 1, pick = 2 })
	FormAnswers.apply(reverted, { field = 1, pick = 1 })
	sync(beta)
	check("a change taken back leaves the next pane change alone",
		field_at(agent.dialog, 1).picked[2] and #FormAnswers.target(reverted).changes == 0)

	local min_html = string.gsub(HTML, 'name="comment"', 'name="comment" minlength="6"')
	FormAnswers.source = function() return Form.parse(min_html) end
	local full = truth("text")
	field_at(full, 3).value = "hello\n\n"
	local validation = assert(FormAnswers.start(Form.parse(min_html), full, live_of(full)))
	states[5] = validation
	local summary = truth("pills")
	field_at(summary, 3).value = "hello"
	sync(summary)
	check("the same folded summary keeps the full value for validation",
		field_at(agent.dialog, 3).value == "hello\n\n" and FormAnswers.apply(validation, { submit = true }) == "ready")
	field_at(summary, 3).value = "world"
	sync(summary)
	check("a new folded summary leaves validation to omp without editing the value",
		field_at(agent.dialog, 3).value == "world" and field_at(agent.dialog, 3).folded == true
			and FormAnswers.apply(validation, { submit = true }) == "ready" and #FormAnswers.target(validation).changes == 0)
	field_at(full, 3).value = "world"
	sync(full)
	check("reopening the editor restores validation of the full value", FormAnswers.apply(validation, { submit = true }) == "errors")
	FormAnswers.apply(validation, { field = 3, text = "world\n\n" })
	check("an explicit text edit supplies the full replacement",
		FormAnswers.apply(validation, { submit = true }) == "ready" and FormAnswers.target(validation).changes[1].text == "world\n\n")
end

-- omp 19's card (tests/samples/cards.luau): no tabs, so the store holds every
-- field in one, seeded from the open field and the folded ones' pills, and
-- Submit sends each changed field by its place in the whole form.
do
	local html = HTML
	local read = Ask.read(json.decode(cards.pills))
	assert(read ~= nil, "no card")
	local dialog = Ask.dialog(read)
	local required_html = string.gsub(html, 'name="comment"', 'name="comment" required')
	local required_comment = FormAnswers.start(Form.parse(required_html), dialog, live_of(dialog)) :: FormAnswers.State
	FormAnswers.apply(required_comment, { field = 1, pick = 2 })
	local needs_comment = FormAnswers.apply(required_comment, { submit = true })
	local required_fields = live_of(FormAnswers.dialog(required_comment)).fields :: { C.FormField }
	check("Submit stops before sending the radio edit when the folded required Comment is empty",
		needs_comment == "errors" and required_fields[3].error == "Required",
		string.format("%s / %s", tostring(needs_comment), tostring(required_fields[3].error)))
	local state = FormAnswers.start(Form.parse(html), dialog, dialog.live :: C.Live)
	check("card: a store starts from a card whose folded checks look like radios", state ~= nil)
	if state ~= nil then
		local shown = FormAnswers.dialog(state)
		local fields = (shown.live :: C.Live).fields or {}
		check("card: one tab of every field, the pills' picks seeded", #fields == 4 and (shown.live :: C.Live).at == nil
			and fields[2].kind == "many" and fields[2].picked[2] and fields[4].picked[2], tostring(#fields))
		check("card: the store's question is the card's", shown.question == dialog.question, shown.question)
		FormAnswers.apply(state, { field = 3, text = "hi" })
		local target = FormAnswers.target(state)
		check("card: Submit sends a changed field by its place in the whole form",
			#target.changes == 1 and target.changes[1].t == 1 and target.changes[1].j == 3 and target.changes[1].f == 2)
	end
	-- omp clips a long pill itself, shorter than the card's clip: the store
	-- still starts (2026-11-19: it did not, and every pick reverted).
	local long_html = string.gsub(html, "> Tests</label>", "> Tests that run on every push to main</label>")
	local clipped = table.clone(dialog)
	local clipped_live = table.clone(dialog.live :: C.Live)
	clipped_live.fields = table.clone(clipped_live.fields or {})
	local pills = table.clone(clipped_live.fields[2])
	pills.options = table.clone(pills.options)
	pills.options[2] = "Tests that run on e…"
	clipped_live.fields[2] = pills
	clipped.live = clipped_live
	check("card: a store starts when omp clips a pill", pills.folded == true and FormAnswers.start(Form.parse(long_html), clipped, clipped_live) ~= nil)
	check("card: a clipped pill of another option is no match", FormAnswers.start(Form.parse(html), clipped, clipped_live) == nil)
	-- A tap on Other picks it at once (the radio leaves Stable); its field
	-- closing blank puts Stable back; typed text keeps Other.
	local other_state = FormAnswers.start(Form.parse(html), dialog, dialog.live :: C.Live)
	if other_state ~= nil then
		local function channel(): C.FormField
			return ((FormAnswers.dialog(other_state).live :: C.Live).fields or {})[1]
		end
		check("other: Stable is picked to start", channel().picked[1] == true and channel().other_on == nil)
		check("other: a tap picks it with no text yet, and Stable goes",
			FormAnswers.apply(other_state, { field = 1, other = true }) == "changed" and channel().other_on == true and channel().picked[1] ~= true and channel().own == nil)
		check("other: a second tap changes nothing", FormAnswers.apply(other_state, { field = 1, other = true }) == nil)
		FormAnswers.apply(other_state, { field = 1, other = false })
		check("other: its field closing blank puts Stable back", channel().picked[1] == true and channel().other_on == nil)
		check("other: previewing and closing Other stages no Submit edit", #FormAnswers.target(other_state).changes == 0)
		FormAnswers.apply(other_state, { field = 1, other = true })
		FormAnswers.apply(other_state, { field = 1, text = "  " })
		check("other: blank text sent puts Stable back too", channel().picked[1] == true and channel().other_on == nil)
		FormAnswers.apply(other_state, { field = 1, other = true })
		FormAnswers.apply(other_state, { field = 1, text = "canary" })
		check("other: typed text keeps Other and its text", channel().own == "canary" and channel().other_on == true and channel().picked[1] ~= true)
		check("other: closing a field with text keeps it", FormAnswers.apply(other_state, { field = 1, other = false }) == nil and channel().own == "canary")
		check("other: a check field's Other is checked beside its picks",
			FormAnswers.apply(other_state, { field = 2, other = true }) == "changed" and ((FormAnswers.dialog(other_state).live :: C.Live).fields or {})[2].picked[2] == true)
		FormAnswers.apply(other_state, { field = 1, pick = 1 })
		FormAnswers.apply(other_state, { field = 1, other = true })
		FormAnswers.apply(other_state, { submit = true })
		check("other: Submit with Other still blank puts Stable back", channel().picked[1] == true and channel().other_on == nil)
	else
		check("other: a store starts", false)
	end

	local blank = FormAnswers.start(Form.parse(html), dialog, dialog.live :: C.Live)
	if blank ~= nil then
		FormAnswers.apply(blank, { field = 1, text = "nightly" })
		FormAnswers.apply(blank, { field = 1, text = "" })
		local channel = ((FormAnswers.dialog(blank).live :: C.Live).fields or {})[1]
		check("other: a radio's Other erased shows the pick omp keeps",
			channel.picked[1] == true and channel.own == nil)
		FormAnswers.apply(blank, { field = 1, note = 1, text = "after the freeze" })
		FormAnswers.apply(blank, { field = 1, text = "nightly" })
		FormAnswers.apply(blank, { field = 1, text = "" })
		local sent = FormAnswers.target(blank).changes[1]
		check("other: erasing Other keeps the note on an option", sent ~= nil and sent.notes["1"] == "after the freeze")
	else
		check("other: a store starts", false)
	end
end

-- The previous release reads and writes the same changes. A trip through
-- both releases must keep false picks and text, but never a password.
do
	local html = string.gsub(HTML, "</fieldset></form>", '<label>Token <input name="token" type="password"></label></fieldset></form>')
	local spec = assert(Form.parse(html))
	local pane = truth("pills")
	local fields = assert(live_of(pane).fields)
	table.insert(fields, { label = "Token", kind = "text", options = {}, picked = {}, other = false, open = false })
	local state = assert(FormAnswers.start(spec, pane, live_of(pane)))
	local previous = FormAnswers.source
	FormAnswers.source = function() return spec end
	local agent: any = { pane = 5, state = "waiting_input", omp_session = "s", since = 1, dialog = pane }
	local list: any = { agents = { agent } }
	local function find() return agent end
	local function reload(current: FormAnswers.State): FormAnswers.State
		local saved = json.encode(FormAnswers.dump({ [5] = current }, {}, list, find))
		check("a saved form omits the password", string.find(saved, "secret-value", 1, true) == nil)
		local decoded = json.decode(saved)
		local edits = decoded[1].edits
		check("0.499.0 can read the saved untick and text",
			edits[1].changes.picks["2"] == false and edits[2].changes.text == "keep this")
		local restored: { [number]: FormAnswers.State } = {}
		FormAnswers.restore(restored, FormAnswers.saved(decoded), list, find, function() return false end)
		return assert(restored[5])
	end
	FormAnswers.apply(state, { field = 2, pick = 2 })
	FormAnswers.apply(state, { field = 3, text = "keep this" })
	FormAnswers.apply(state, { field = 5, text = "secret-value" })
	local older = reload(state)
	check("the previous reader sees the text and the unchecked option",
		field_at(FormAnswers.dialog(older), 3).value == "keep this" and not field_at(FormAnswers.dialog(older), 2).picked[2])
	FormAnswers.apply(older, { field = 2, pick = 1 })
	local changes = FormAnswers.target(reload(older)).changes
	check("a roll forward keeps the new tick, the earlier untick and the text without a password",
		#changes == 2 and changes[1].j == 2 and changes[1].off[1] == 2 and changes[1].picks[1] == 1
			and changes[2].j == 3 and changes[2].text == "keep this")
	-- An older card could save a pick before learning that it was disabled.
	C.disable_option(fields[2], 1)
	local kept = FormAnswers.target(reload(older)).changes
	check("a reload skips a disabled tick without dropping the untick or the text",
		#kept == 2 and #kept[1].picks == 0 and kept[1].off[1] == 2 and kept[2].text == "keep this")
	FormAnswers.source = previous
end

do
	local pane = truth("pills")
	local state = assert(FormAnswers.start(Form.parse(HTML), pane, live_of(pane)))
	FormAnswers.apply(state, { field = 2, pick = 1 })
	FormAnswers.apply(state, { field = 2, pick = 2 })
	local read = assert(Ask.read(json.decode(cards.pills)))
	local items = assert(read.fields)[2].items
	items[1].disabled = true
	local events, status = Ask.converge(read, FormAnswers.target(state), { submitted = false })
	check("a pick disabled after Submit refuses before sending any changes", status == "refused" and #events == 0)
	local agent: any = { pane = 5, state = "waiting_input", dialog = Ask.dialog(read) }
	local previous = FormAnswers.source
	FormAnswers.source = function() return Form.parse(HTML) end
	FormAnswers.sync({ [5] = state }, { agents = { agent } } :: any, function() return agent end)
	FormAnswers.source = previous
	local remaining = FormAnswers.target(state).changes
	check("the next read removes only the disabled edit", #remaining == 1 and #remaining[1].picks == 0 and remaining[1].off[1] == 2)
end

-- The agent's next ask with the same fields does not take the edits.
do
	local function form(intro: string, code: string?): any
		return (Form.parse('<form><p>' .. intro .. '</p><fieldset><legend>Pick one channel</legend>' .. (if code then "<pre>" .. code .. "</pre>" else "") .. '<label><input type="radio" name="channel" value="stable" checked> Stable</label><label><input type="radio" name="channel" value="beta"> Beta</label></fieldset><fieldset><legend>Checks to run</legend><label><input type="checkbox" name="checks" value="lint"> Lint</label><label><input type="checkbox" name="checks" value="tests"> Tests</label></fieldset><fieldset><legend>Text</legend><label>Comment <input type="text" name="comment"></label><label>Tier <select name="tier"><option value="free">Free</option><option value="pro">Pro</option></select></label></fieldset></form>'))
	end
	local function shown(suffix: string): C.Dialog
		local made = Ask.dialog(assert(Ask.read(json.decode(cards.start))))
		local tree = made.tree :: any
		tree.id ..= suffix
		return made
	end
	local function after(next_dialog: C.Dialog, next_intro: string): boolean
		local first = shown("")
		local source = form("Delete the staging database?")
		FormAnswers.source = function() return source end
		local state = assert(FormAnswers.start(source, first, first.live :: C.Live))
		FormAnswers.apply(state, { field = 2, pick = 1 })
		local agent = { pane = 5, state = "waiting_input", dialog = first } :: any
		local states = { [5] = state }
		source = form(next_intro)
		agent.dialog = next_dialog
		FormAnswers.sync(states, { agents = { agent } } :: any, function() return agent end)
		return states[5] == nil
	end
	check("sync: a new ask's card drops the edits", after(shown("-next"), "Delete the staging database?"))
	check("sync: another form drops the edits on an equal card", after(shown(""), "Delete the production database?"))
	-- omp names a folded field by the text before it, an open one by its
	-- legend: one ask's looks need not agree on a field's name.
	local named = shown("")
	local look = named.live :: C.Live
	local fields = look.fields or {}
	fields[1] = table.clone(fields[1])
	fields[1].label = "Which channel gets the build?"
	named.question = "Which channel gets the build?"
	check("sync: a field named another way keeps the edits", not after(named, "Delete the staging database?"))
	-- omp 19.9's own card of a cell's form: each question is the one omp asks,
	-- also the text above an open field.
	do
		local asks = require("./samples/asks_19_9")
		local read = assert(Ask.read_pane(function(opts): any
			return if opts.root == "dock/composer" then json.decode(asks.cell) elseif opts.root == "main" then json.decode(asks.cell_top) else nil
		end))
		local made = Ask.dialog(read)
		for what, source in { same = asks.cell_html, question = (string.gsub(asks.cell_html, "go%?", "run?")), folded = (string.gsub(asks.cell_html, "Ticket", "Issue")) } do
			FormAnswers.source = function() return Form.parse(source) end
			check("a cell's form is the one on the card: " .. what, (FormAnswers.source_of(5, made) ~= nil) == (what == "same"))
		end
		FormAnswers.source = function() return Form.parse(asks.cell_html) end
		local store = assert(FormAnswers.open(5, made, live_of(made)))
		check("and the card's own look of it keeps the form", FormAnswers.source_of(5, FormAnswers.dialog(store)) ~= nil)
		-- The names on the wire against forms that name the question elsewhere.
		local id = C.ask_id(made)
		local function fits(html: string, first: { [string]: any }): boolean
			local spec = assert(Form.parse('<form>' .. html .. '<label>Ticket <input name="t"></label></form>'))
			FormAnswers.source = function() return spec end
			local look = Ask.dialog(read)
			local radio = { label = "", kind = "one", options = { "Yes", "No" }, picked = { false, false }, other = true, open = false }
			for key, value in first do radio[key] = value end
			(look.live :: any).fields = { radio, { label = "Ticket", kind = "text", options = {}, picked = {}, other = false, open = false, folded = true, value = "" } }
			return C.ask_id(look) == id and FormAnswers.source_of(5, look) ~= nil
		end
		local radios = '<label><input type="radio" name="g" value="y"> Yes</label><label><input type="radio" name="g" value="n"> No</label>'
		local legend, text = "<fieldset><legend>Deploy&thinsp;now?</legend>" .. radios .. "</fieldset>", "<p>Deploy now?</p>" .. radios
		check("a legend with a thin space is the plain one omp draws", fits(legend, { label = "Deploy now?" }))
		check("a text above that replaces the legend is another form", not fits(legend, { asks = "Deploy where?" }))
		check("so is a legend that replaces the text", not fits(text, { label = "Deploy where?" }))
		check("a text above a field with no label is its question", fits(text, { asks = "Deploy now?" }) and not fits(text, {}))
		local lone = '<label><input type="radio" name="g" value="y"> Yes</label><label><input type="radio" name="g" value="n"> No</label>'
		check("a legend on a field that has none is another form", fits(lone, {}) and not fits(lone, { label = "Deploy where?" }))
	end
	local bare = shown("")
	bare.tree = nil
	check("sync: a card with no tree is told by its words", after(bare, "Delete the production database?"))
	local first = shown("")
	local state = assert(FormAnswers.start(form("Deploy?", "rm staging"), first, first.live :: C.Live))
	local agent = { pane = 5, state = "waiting_input", dialog = first } :: any
	local states = { [5] = state }
	for _, code in { "rm staging", "rm production" } do
		FormAnswers.source = function() return form("Deploy?", code) end
		FormAnswers.sync(states, { agents = { agent } } :: any, function() return agent end)
		check("sync: a field's code tells two forms apart: " .. code, (states[5] ~= nil) == (code == "rm staging"))
	end
end

-- A card shows the first 20 options of a field. What you set in the pane on
-- the others stays: the card holds those picks and toggles none of them.
do
	local function form(kind: string): Form.Spec
		local labels = ""
		for n = 1, 22 do
			labels ..= string.format('<label><input type="%s" name="f" value="%d" required> opt%d</label>', kind, n, n)
		end
		return assert(Form.parse("<form><fieldset><legend>Pick</legend>" .. labels .. "</fieldset></form>"))
	end
	local function pane(multi: boolean, ticked: number, note: string?): Ask.Read
		local items = {}
		for i = 1, 22 do
			items[i] = { id = "c/f0/o" .. (i - 1), kind = "option", n = i, label = "opt" .. i, picked = i == ticked, recommended = false, note = if i == ticked then note else nil }
		end
		items[23] = { id = "c/f0/other", kind = "other", label = "Other…", picked = false, recommended = false }
		return { step = "question", question = "Pick", items = {}, multi = false, tabs = {}, answers = {}, buttons = { submit = "c/submit" }, labels = { submit = "Submit" }, form = true, card = true,
			fields = { { label = "Pick", kind = "choice", list = "c/f0", items = items, multi = multi } } } :: any
	end
	local function sent(events: { any }): string
		local out = {}
		for _, event in events do
			table.insert(out, tostring(event.ev) .. " " .. tostring(event.item or event.act))
		end
		return table.concat(out, ", ")
	end
	local spec = form("checkbox")
	local read = pane(true, 21, "mine")
	local dialog = Ask.dialog(read)
	local state = assert(FormAnswers.start(spec, dialog, live_of(dialog)))
	local shown = field_at(FormAnswers.dialog(state), 1)
	check("past the card's options: the field counts the rest and what is ticked there",
		#shown.options == 20 and shown.more == 2 and shown.beyond ~= nil and table.concat(shown.beyond, ",") == "21",
		string.format("%d %s", #shown.options, tostring(shown.more)))
	FormAnswers.apply(state, { field = 1, pick = 1 })
	check("past the card's options: Submit goes", FormAnswers.apply(state, { go = true }) == "ready")
	local events = Ask.converge(read, FormAnswers.target(state), { submitted = false })
	check("past the card's options: a tick and its note set in the pane stay", sent(events) == "select c/f0/o0", sent(events))
	-- The pane's tick came after the card's own answer.
	local later = Ask.converge(pane(true, 22), FormAnswers.target(state), { submitted = false })
	check("past the card's options: a later tick in the pane stays", sent(later) == "select c/f0/o0", sent(later))

	local one = pane(false, 21)
	local radio = Ask.dialog(one)
	local held = assert(FormAnswers.start(form("radio"), radio, live_of(radio)))
	local said = FormAnswers.apply(held, { go = true })
	check("past the card's options: the pane's pick answers a required field", said == "ready", tostring(said))
	local kept = Ask.converge(one, FormAnswers.target(held), { submitted = false })
	check("past the card's options: Submit leaves that pick", sent(kept) == "action submit", sent(kept))
end

-- A folded field's pills are not its first options: omp keeps room for the
-- ticked ones, shows 4, and says "+N" for the rest.
do
	local function form(prefix: string): Form.Spec
		local labels = ""
		for n = 1, 10 do
			labels ..= string.format('<label><input type="checkbox" name="f" value="%d"> %s%d</label>', n, prefix, n)
		end
		return assert(Form.parse("<form><fieldset><legend>Pick</legend>" .. labels .. "</fieldset></form>"))
	end
	local function ticks(list: { number }): { [number]: boolean }
		local out = {}
		for _, n in list do out[n] = true end
		return out
	end
	local function read(field: any): Ask.Read
		return { step = "question", question = "Pick", items = {}, multi = false, tabs = {}, answers = {}, buttons = { submit = "c/submit" }, labels = { submit = "Submit" }, form = true, card = true, fields = { field } } :: any
	end
	local function folded(pills: { number }, ticked: { number }, label: string?): Ask.Read
		local on, items = ticks(ticked), {}
		for i, n in pills do
			items[i] = { id = "c/p" .. n, kind = "option", n = n, label = label or ("opt" .. n), picked = on[n] == true, recommended = false, act = "pick:0:" .. (n - 1) }
		end
		return read({ label = "Pick", kind = "choice", items = items, multi = false, fold = "c/g", open_act = "open:0", partial = true })
	end
	local function open(ticked: { number }): Ask.Read
		local on, items = ticks(ticked), {}
		for n = 1, 10 do
			items[n] = { id = "c/f0/o" .. (n - 1), kind = "option", n = n, label = "opt" .. n, picked = on[n] == true, recommended = false }
		end
		items[11] = { id = "c/f0/other", kind = "other", label = "Other…", picked = false, recommended = false }
		return read({ label = "Pick", kind = "choice", list = "c/f0", items = items, multi = true })
	end
	local function start(spec: Form.Spec, first: Ask.Read): FormAnswers.State?
		local dialog = Ask.dialog(first)
		return FormAnswers.start(spec, dialog, live_of(dialog))
	end
	local function sent(events: { any }): string
		local out = {}
		for _, event in events do table.insert(out, tostring(event.item or event.act)) end
		return table.concat(out, ",")
	end
	local function picks(state: FormAnswers.State): string
		return table.concat(FormAnswers.target(state).changes[1].picks, ",")
	end

	local late = folded({ 1, 2, 3, 7 }, { 7 })
	local state = start(form("opt"), late)
	check("pills: a tick after the fourth option starts the card's answers", state ~= nil)
	if state ~= nil then
		FormAnswers.apply(state, { field = 1, pick = 1 })
		check("pills: each pill is the option of its number", picks(state) == "1" and field_at(FormAnswers.dialog(state), 1).picked[7] == true, picks(state))
	end
	-- Labels that omp cuts to one text.
	local long = string.rep("x", 30)
	local same = start(form(long), folded({ 1, 2, 3, 7 }, { 7 }, string.rep("x", 19) .. "…"))
	if same ~= nil then FormAnswers.apply(same, { field = 1, pick = 1 }) end
	check("pills: equal cut labels send no wrong option", same ~= nil and picks(same) == "1" and field_at(FormAnswers.dialog(same), 1).picked[7] == true, same ~= nil and picks(same) or "no store")

	-- Fewer than 4 ticked pills: every tick shows, so the rest are unticked.
	local few = assert(start(form("opt"), folded({ 1, 2, 3, 4 }, {})))
	local seeded = Ask.dialog(open({ 7 }))
	assert(FormAnswers.start(form("opt"), seeded, live_of(seeded)))
	local gone = assert(start(form("opt"), open({ 7 })))
	local agent = { pane = 5, state = "waiting_input", dialog = Ask.dialog(folded({ 1, 2, 3, 4 }, {})) } :: any
	FormAnswers.source = function() return gone.spec end
	FormAnswers.sync({ [5] = gone }, { agents = { agent } } :: any, function() return agent end)
	FormAnswers.apply(gone, { field = 1, pick = 1 })
	check("pills: an untick that the pills show is kept", picks(gone) == "1", picks(gone))
	FormAnswers.apply(few, { field = 1, pick = 1 })

	-- 4 ticked pills and +N: options 5 and 6 are ticked and not shown.
	local six = folded({ 1, 2, 3, 4 }, { 1, 2, 3, 4 })
	local full = assert(start(form("opt"), six))
	check("pills: the card says that more can be ticked", field_at(FormAnswers.dialog(full), 1).unseen == true)
	FormAnswers.apply(full, { field = 1, pick = 8 })
	FormAnswers.apply(full, { field = 1, pick = 2 })
	local target = FormAnswers.target(full)
	local opening = Ask.converge(six, target, { submitted = false })
	local events = Ask.converge(open({ 1, 2, 3, 4, 5, 6 }), target, { submitted = false, settled = {} })
	check("pills: ticks that the card cannot see stay, its own changes go", sent(events) == "c/f0/o1,c/f0/o7", sent(opening) .. " / " .. sent(events))

	-- Submit applies what you changed on the card to the pane as it then is.
	local spec10 = form("opt")
	local function changed(first: Ask.Read, change: { [string]: any }): FormAnswers.State
		local state = assert(start(spec10, first))
		FormAnswers.apply(state, change)
		return state
	end
	local function after(state: FormAnswers.State, now: Ask.Read): string
		return sent((Ask.converge(now, FormAnswers.target(state), { submitted = false })))
	end
	local function follow(state: FormAnswers.State, now: Ask.Read): C.FormField
		FormAnswers.source = function() return state.spec end
		local seen = { pane = 5, state = "waiting_input", dialog = Ask.dialog(now) } :: any
		FormAnswers.sync({ [5] = state }, { agents = { seen } } :: any, function() return seen end)
		return field_at(seen.dialog, 1)
	end
	local all = { 1, 2, 3, 4, 5, 6 }
	-- R1: the field opens in the pane between the change and Submit.
	local r1 = changed(six, { field = 1, pick = 8 })
	local shown = follow(r1, open(all))
	check("changes: an unfolded field's ticks show, with yours on top", shown.picked[5] == true and shown.picked[8] == true and shown.unseen == nil)
	check("changes: they are not unticked", after(r1, open(all)) == "c/f0/o7", after(r1, open(all)))
	-- A reload in between.
	local reloaded = changed(six, { field = 1, pick = 8 })
	reloaded.session, reloaded.since = "s", 1
	local waiting = { pane = 5, state = "waiting_input", omp_session = "s", since = 1, dialog = Ask.dialog(open(all)) } :: any
	local saved = json.decode(json.encode(FormAnswers.dump({ [5] = reloaded }, {}, { agents = { waiting } } :: any, function() return waiting end)))
	local states: { [number]: FormAnswers.State } = {}
	FormAnswers.source = function() return spec10 end
	FormAnswers.restore(states, saved, { agents = { waiting } } :: any, function() return waiting end, function() return false end)
	check("changes: a reload keeps your change and unticks nothing", states[5] ~= nil and after(states[5], open(all)) == "c/f0/o7", states[5] ~= nil and after(states[5], open(all)) or "no store")
	-- R2: a pill you untick in the pane.
	local r2 = changed(six, { field = 1, pick = 8 })
	local without = { 2, 3, 4, 5, 6 }
	shown = follow(r2, folded({ 2, 3, 4, 5 }, without))
	check("changes: the card shows the pill you unticked", shown.picked[1] ~= true)
	check("changes: it is not ticked again", after(r2, open(without)) == "c/f0/o7", after(r2, open(without)))
	-- R3: a note you wrote in the pane on a folded field.
	local r3 = changed(folded({ 2, 1, 3, 4 }, { 2 }), { field = 1, pick = 1 })
	local noted = open({ 2 })
	;(noted.fields :: any)[1].items[2].note = "keep me"
	check("changes: a note set in the pane stays", after(r3, noted) == "c/f0/o0", after(r3, noted))
	-- R4: a long Other answer that omp's pill cuts.
	local cut = folded({ 1, 2, 3, 4 }, { 1 })
	table.insert((cut.fields :: any)[1].items, { id = "c/po", kind = "other", label = "Other: a long answ…", picked = true, recommended = false, detail = "a long answ…" })
	local r4 = changed(cut, { field = 1, pick = 2 })
	local long_other = open({ 1 })
	local row = (long_other.fields :: any)[1].items[11]
	row.picked, row.detail = true, "a long answer of my own that omp cuts"
	;(long_other.fields :: any)[1].editor = "ed"
	;(long_other.fields :: any)[1].text = row.detail
	check("changes: a long Other set in the pane stays", after(r4, long_other) == "c/f0/o1", after(r4, long_other))
	local literal = changed(cut, { field = 1, text = "a long answ…" })
	local replace = Ask.converge(long_other, FormAnswers.target(literal), { submitted = false })
	check("changes: explicitly saving the cut pill replaces the full Other", after(literal, cut) == "open:0"
		and replace[1].ev == "edit" and replace[1].text == "a long answ…")
	-- A change that the pane already has, and one you take back.
	local had = changed(open({}), { field = 1, pick = 3 })
	check("changes: a tick the pane already has is not toggled", after(had, open({ 3 })) == "submit", after(had, open({ 3 })))
	local back = changed(open({ 2 }), { field = 1, pick = 3 })
	FormAnswers.apply(back, { field = 1, pick = 3 })
	check("changes: a change you take back is gone", after(back, open({ 2, 3 })) == "submit", after(back, open({ 2, 3 })))
	-- A change taken back after a Submit that omp refused: omp may hold it.
	local refused = changed(open({}), { field = 1, pick = 8 })
	assert(FormAnswers.apply(refused, { go = true }) == "ready")
	FormAnswers.apply(refused, { field = 1, pick = 8 })
	check("changes: a take-back after a Submit is sent", after(refused, open({ 8 })) == "c/f0/o7", after(refused, open({ 8 })))
	-- After a Submit, a saved editor that holds the pane's own text is still no
	-- change; one that takes a change of yours back is.
	do
		local made = assert(Form.parse('<form><label>Comment <input type="text" name="c"></label><fieldset><legend>Pick</legend><label><input type="checkbox" name="f" value="1"> opt1</label><label><input type="checkbox" name="f" value="2"> opt2</label></fieldset></form>'))
		local function read(): Ask.Read
			return { step = "question", question = "Comment", items = {}, multi = false, tabs = {}, answers = {}, buttons = { submit = "c/submit" }, labels = { submit = "Submit" }, form = true, card = true, fields = {
				{ label = "Comment", kind = "text", items = {}, multi = false, value = "mine", editor = "w", text = "mine" },
				{ label = "Pick", kind = "choice", list = "c/f1", multi = true, items = {
					{ id = "c/f1/o0", kind = "option", n = 1, label = "opt1", picked = false, recommended = false },
					{ id = "c/f1/o1", kind = "option", n = 2, label = "opt2", picked = false, recommended = false },
					{ id = "c/f1/other", kind = "other", label = "Other: cats", picked = true, recommended = false, detail = "cats" },
				} },
			} } :: any
		end
		local dialog = Ask.dialog(read())
		local state = assert(FormAnswers.start(made, dialog, live_of(dialog)))
		assert(FormAnswers.apply(state, { go = true }) == "ready")
		FormAnswers.apply(state, { field = 1, text = "mine" })
		FormAnswers.apply(state, { field = 2, text = "cats" })
		check("changes: after a Submit the pane's own text and Other are no change", #FormAnswers.target(state).changes == 0, tostring(#FormAnswers.target(state).changes))
		FormAnswers.apply(state, { field = 1, text = "new" })
		FormAnswers.apply(state, { field = 2, text = "dogs" })
		assert(FormAnswers.apply(state, { go = true }) == "ready")
		FormAnswers.apply(state, { field = 1, text = "mine" })
		FormAnswers.apply(state, { field = 2, text = "cats" })
		local sent_back = FormAnswers.target(state).changes
		check("changes: after a Submit a change taken back is sent", #sent_back == 2 and sent_back[1].text == "mine" and sent_back[2].own == "cats")
	end
	-- A radio's pick and its Other take each other's place: typing the pane's
	-- Other again after a Submit takes the pick back.
	do
		local made = assert(Form.parse('<form><fieldset><legend>Pick</legend><label><input type="radio" name="f" value="1"> opt1</label><label><input type="radio" name="f" value="2"> opt2</label></fieldset></form>'))
		local dialog = Ask.dialog({ step = "question", question = "Pick", items = {}, multi = false, tabs = {}, answers = {}, buttons = { submit = "c/submit" }, labels = { submit = "Submit" }, form = true, card = true, fields = {
			{ label = "Pick", kind = "choice", list = "c/f0", multi = false, items = {
				{ id = "c/f0/o0", kind = "option", n = 1, label = "opt1", picked = false, recommended = false },
				{ id = "c/f0/o1", kind = "option", n = 2, label = "opt2", picked = false, recommended = false },
				{ id = "c/f0/other", kind = "other", label = "Other: cats", picked = true, recommended = false, detail = "cats" },
			} },
		} } :: any)
		local state = assert(FormAnswers.start(made, dialog, live_of(dialog)))
		FormAnswers.apply(state, { field = 1, pick = 1 })
		assert(FormAnswers.apply(state, { go = true }) == "ready")
		FormAnswers.apply(state, { field = 1, text = "cats" })
		local back = FormAnswers.target(state).changes
		check("changes: after a Submit a radio's Other taken back is sent", #back == 1 and back[1].own == "cats", tostring(#back))
	end
	-- A whole answer an earlier Simul saved, its Other cut by omp's pill.
	local old = { { pane = 5, key = changed(open({}), { field = 1, pick = 1 }).key, session = "s", since = 1, tab = 1,
		edits = { { f = 1, picks = { 2 }, other = true, own = "a long answ…", text = "", notes = {} } } } }
	local upgraded: { [number]: FormAnswers.State } = {}
	FormAnswers.source = function() return spec10 end
	local ago = { pane = 5, state = "waiting_input", omp_session = "s", since = 1, dialog = Ask.dialog(open({})) } :: any
	FormAnswers.restore(upgraded, old, { agents = { ago } } :: any, function() return ago end, function() return false end)
	check("changes: an old saved answer adds its ticks, not a cut Other", upgraded[5] ~= nil and after(upgraded[5], open({})) == "c/f0/o1", upgraded[5] ~= nil and after(upgraded[5], open({})) or "no store")
	local untick = { { pane = 5, key = old[1].key, session = "s", since = 1, tab = 1,
		edits = { { f = 1, picks = {}, other = false, own = "", text = "", notes = {}, touched = { ["1"] = true } } } } }
	local kept: { [number]: FormAnswers.State } = {}
	local two = { pane = 5, state = "waiting_input", omp_session = "s", since = 1, dialog = Ask.dialog(open({ 1, 3 })) } :: any
	FormAnswers.restore(kept, untick, { agents = { two } } :: any, function() return two end, function() return false end)
	check("changes: an old saved answer unticks only the option you changed", kept[5] ~= nil and after(kept[5], open({ 1, 3 })) == "c/f0/o0",
		if kept[5] ~= nil then after(kept[5], open({ 1, 3 })) else "no store")
	-- Mixed halves of a reload: an old roster's target, and an old window's read of this one.
	local _, status = Ask.converge(open({}), { tabs = { "" }, fields = { { t = 1, j = 1, f = 0, kind = "many", multi = true, picks = {}, own = "", text = "", notes = {}, labels = {} } } }, { submitted = false })
	check("changes: an old roster's whole fields are refused", status == "refused", status)
	local made = FormAnswers.target(had) :: any
	check("changes: an old window finds no list to apply", made.fields == nil)

	-- A window that publishes no option numbers: no store, so nothing is sent.
	local bare = Ask.dialog(late)
	local live = live_of(bare)
	local fields = table.clone(live.fields :: { C.FormField })
	fields[1] = table.clone(fields[1])
	fields[1].at = nil
	live.fields = fields
	check("pills: pills with no numbers are refused", FormAnswers.start(form("opt"), bare, live) == nil)
	-- A tick past the card's 20 options that comes after the card's edit.
	local many = ""
	for n = 1, 22 do many ..= string.format('<label><input type="checkbox" name="f" value="%d"> opt%d</label>', n, n) end
	local wide = assert(Form.parse("<form><fieldset><legend>Pick</legend>" .. many .. "</fieldset></form>"))
	local function wide_read(on: number?): Ask.Read
		local made = open({})
		local items = (made.fields :: any)[1].items
		for n = 1, 22 do
			items[n] = { id = "c/f0/o" .. (n - 1), kind = "option", n = n, label = "opt" .. n, picked = n == on, recommended = false }
		end
		items[23] = { id = "c/f0/other", kind = "other", label = "Other…", picked = false, recommended = false }
		return made
	end
	local edited = assert(start(wide, wide_read(nil)))
	FormAnswers.apply(edited, { field = 1, pick = 1 })
	agent = { pane = 5, state = "waiting_input", dialog = Ask.dialog(wide_read(22)) }
	FormAnswers.source = function() return wide end
	FormAnswers.sync({ [5] = edited }, { agents = { agent } } :: any, function() return agent end)
	local beyond = field_at(agent.dialog, 1).beyond
	check("past the card's options: a later tick is counted", beyond ~= nil and beyond[1] == 22)
end

-- omp 19.9 makes a form of a reply that ends with a question: no `ask` call holds
-- it, so the card answers the form the pane shows (tests/samples/asks_19_9.luau).
do
	local asks = require("./samples/asks_19_9") :: any
	local PANE = 5
	-- The pane's dialog: the sample's first question alone, asked by reply `by`.
	local function shown(name: string, by: string, whole: boolean?): C.Dialog
		local slot = json.decode(asks[name])
		if not whole then
			local body = slot.main.c[1].c[1].c[1]
			body.c = { body.c[1] }
		end
		local top = { main = { id = "main", k = "col", c = { { id = by, k = "col", p = { role = "omp.assistant" } } } } }
		return Ask.dialog(assert((Ask.read_pane(function(opts: { [string]: any }): any
			return if opts.root == "dock/composer" then slot elseif opts.root == "main" then top else nil
		end))))
	end
	FormAnswers.source = function() return nil end
	local pane = shown("form", "main/30")
	local state = assert(FormAnswers.open(PANE, pane, live_of(pane)))
	FormAnswers.apply(state, { field = 1, pick = 2 })
	local target = FormAnswers.target(state)
	check("a question with no `ask` call takes a pick", #target.changes == 1 and target.changes[1].picks[1] == 2 and target.ask == C.ask_id(pane))
	check("the card shows the pick over the pane's question", field_at(FormAnswers.dialog(state), 1).picked[2] == true
		and FormAnswers.dialog(state).question == pane.question)
	local agent: any = { pane = PANE, state = "waiting_input", omp_session = "s", since = 7, dialog = pane }
	local list: any = { agents = { agent } }
	local function find(_list: any, _pane: any): any return agent end
	local states: { [number]: FormAnswers.State } = { [PANE] = state }
	local function sync(dialog: C.Dialog)
		agent.dialog = dialog
		FormAnswers.sync(states, list, find)
	end
	sync(shown("form", "main/30"))
	check("the pick stays while the pane shows the same ask", states[PANE] == state)
	sync(shown("note", "main/30"))
	check("and while omp's note on it is open", states[PANE] == state)
	sync(shown("form", "main/30"))
	-- A reload: the pick is saved, and goes back on the pane's form.
	local saved = FormAnswers.saved(json.decode(json.encode(FormAnswers.dump(states, {}, list, find))))
	agent.dialog = shown("form", "main/30")
	local back: { [number]: FormAnswers.State } = {}
	local left = FormAnswers.restore(back, saved, list, find, function() return false end)
	check("a reload keeps the pick", #left == 0 and back[PANE] ~= nil and FormAnswers.target(back[PANE]).changes[1].picks[1] == 2)
	-- Simul 0.511.2 and before made these ids in another way.
	local older = table.clone(saved[1])
	older.ask, older.asks = string.gsub(older.ask, "#.*$", "#1-1-1"), nil
	back = {}
	left = FormAnswers.restore(back, { older }, list, find, function() return false end)
	check("an update keeps the pick", #left == 0 and back[PANE] ~= nil)
	older.ask, back = string.gsub(older.ask, "main/30", "main/29"), {}
	FormAnswers.restore(back, { older }, list, find, function() return false end)
	check("but not one of another reply", back[PANE] == nil)
	older.ask = string.gsub(older.ask, "main/29", "main/30")
	older.asks, back = 2, {}
	FormAnswers.restore(back, { older }, list, find, function() return false end)
	check("another ask's saved pick does not come back", back[PANE] == nil)
	-- An answer made on an `ask` call's form waits for that form.
	saved[1].of_pane = nil
	back = {}
	left = FormAnswers.restore(back, saved, list, find, function() return false end)
	check("an answer from a call's form waits for the call's form", #left == 1 and back[PANE] == nil)
	-- Until then a tap starts no store from the pane: it would take the place of
	-- the saved answers.
	check("a saved answer keeps the pane's form out", FormAnswers.open(PANE, agent.dialog, live_of(agent.dialog), saved) == nil
		and FormAnswers.open(PANE, agent.dialog, live_of(agent.dialog), {}) ~= nil)
	-- An older save of a card too large for its nodes names no ask.
	local bare = table.clone(agent.dialog)
	bare.tree, bare.ask = nil, "card"
	local nameless = table.clone(saved[1])
	nameless.ask = nil
	check("a saved answer that names no ask keeps it out too", FormAnswers.open(PANE, bare, live_of(bare), { nameless }) == nil
		and FormAnswers.open(PANE, agent.dialog, live_of(agent.dialog), { nameless }) ~= nil)
	-- The next ask can open before a list shows the gap between them.
	local next_ask = shown("form", "main/31")
	agent.dialog = next_ask
	check("but not the next ask's", FormAnswers.open(PANE, next_ask, live_of(next_ask), saved) ~= nil)
	back = {}
	left = FormAnswers.restore(back, saved, list, find, function() return false end)
	check("which ends the saved answer, its form read or not", #left == 0 and back[PANE] == nil)
	sync(shown("form", "main/33"))
	check("the same question of a later reply takes no edits", states[PANE] == nil)
	-- The context above the question stays on the card after an edit.
	local intro = json.decode(cards.start)
	local with_context = Ask.dialog(assert(Ask.read(intro)))
	local live = table.clone(live_of(with_context))
	live.fields = { (live.fields :: { C.FormField })[1] }
	with_context.live = live
	local kept = assert(FormAnswers.open(PANE, with_context, live))
	FormAnswers.apply(kept, { field = 1, pick = 2 })
	check("an edit keeps the question's context", FormAnswers.dialog(kept).question == with_context.question
		and string.find(with_context.question, "Context line", 1, true) ~= nil, FormAnswers.dialog(kept).question)
	-- The feed gives a closing question's form, and the host can lose the feed.
	local COLOUR = '<form><fieldset><legend>Pick a colour</legend><label><input type="radio" name="colour" value="red"> Red</label><label><input type="radio" name="colour" value="blue"> Blue</label></fieldset></form>'
	FormAnswers.source = function() return Form.parse(COLOUR) end
	pane = shown("form", "main/40")
	states[PANE] = assert(FormAnswers.open(PANE, pane, live_of(pane)))
	FormAnswers.apply(states[PANE], { field = 1, pick = 2 })
	sync(shown("form", "main/40"))
	FormAnswers.source = function() return nil end
	sync(shown("form", "main/40"))
	check("a lost feed keeps the edits while the ask is open", states[PANE] ~= nil and FormAnswers.target(states[PANE]).changes[1].picks[1] == 2)
	-- An omp that restarted numbers its asks again: another wait is another ask.
	agent.since = 8
	sync(shown("form", "main/40"))
	check("a lost source keeps nothing for another wait", states[PANE] == nil)
	agent.since = 7
	FormAnswers.source = function() return Form.parse(COLOUR) end
	states[PANE] = assert(FormAnswers.open(PANE, pane, live_of(pane)))
	agent.omp_session = nil
	FormAnswers.source = function() return nil end
	sync(shown("form", "main/40"))
	check("nor in a session it does not know", states[PANE] == nil)
	agent.omp_session = "s"
	FormAnswers.source = function() return Form.parse(COLOUR) end
	states[PANE] = assert(FormAnswers.open(PANE, pane, live_of(pane)))
	sync(shown("form", "main/40"))
	FormAnswers.source = function() return nil end
	sync(shown("form", "main/41"))
	check("and the next ask takes none of them", states[PANE] == nil)
	for _, lost in { false, true } do
		FormAnswers.source = function() return Form.parse(COLOUR) end
		states[PANE] = assert(FormAnswers.open(PANE, pane, live_of(pane)))
		FormAnswers.apply(states[PANE], { field = 1, pick = 2 })
		sync(shown("form", "main/40"))
		if lost then FormAnswers.source = function() return nil end end
		local changed = shown("form", "main/40")
		field_at(changed, 1).options[2] = "Green"
		sync(changed)
		check("another option on the same question takes no pick" .. (if lost then " without a feed" else ""),
			states[PANE] == nil and agent.dialog == changed and not field_at(changed, 1).picked[2])
	end
	-- The last closing question's form is not the next one's, also with equal
	-- options: its legend must be the question the pane shows.
	local function closing(html: string)
		FormAnswers.source = function()
			local spec = assert(Form.parse(html))
			spec.closing = true
			return spec
		end
	end
	closing(COLOUR)
	check("a closing question's form is the one the pane asks", FormAnswers.source_of(PANE, pane) ~= nil)
	closing((string.gsub(COLOUR, "Pick a colour", "<code>Pick</code> a colour")))
	check("marks in its text are no difference", FormAnswers.source_of(PANE, pane) ~= nil)
	for what, change in { ["another question"] = { "Pick a colour", "Drop a colour" }, ["other punctuation"] = { "Pick a colour", "Pick a-colour" }, ["another option"] = { "Red<", "Green<" } } do
		closing((string.gsub(COLOUR, change[1], (string.gsub(change[2], "%%", "%%%%")))))
		check("a form with " .. what .. " is not", FormAnswers.source_of(PANE, pane) == nil)
	end
	-- A store from the pane goes when the pane's form cannot be read whole: it
	-- can be another form under an equal id.
	FormAnswers.source = function() return nil end
	pane = shown("form", "main/42")
	states[PANE] = assert(FormAnswers.open(PANE, pane, live_of(pane)))
	FormAnswers.apply(states[PANE], { field = 1, pick = 2 })
	local wider = shown("form", "main/42", true)
	wider.tree.id = (pane.tree :: any).id
	sync(wider)
	check("a pick made on the pane's form goes with it", states[PANE] == nil)
	-- Another form's disabled options stay off a store of the pane's own form.
	states[PANE] = assert(FormAnswers.open(PANE, pane, live_of(pane)))
	FormAnswers.source = function() return Form.parse((string.gsub(COLOUR, 'value="red"', 'value="red" disabled'))) end
	agent.dialog = shown("form", "main/42")
	FormAnswers.kinds(list, states)
	check("a store of the pane's form takes no disabled option from another", field_at(agent.dialog, 1).disabled == nil)
	FormAnswers.kinds(list)
	check("the source's form still gives them otherwise", field_at(agent.dialog, 1).disabled ~= nil)
	-- A folded choice does not say whether it takes one answer or many.
	local several = shown("form", "main/30", true)
	check("a form the pane shows in part is not answered from the pane", FormAnswers.open(PANE, several, live_of(several)) == nil)
end

-- A question from omp's record: Submit sends the whole form by position.
do
	local previous = FormAnswers.source
	local ID, NEXT_ID = "0123456789abcdef", "fedcba9876543210"
	local RECORD = '<form><fieldset><legend>Channel</legend><label><input type="radio" name="channel" value="stable" checked> Stable</label><label><input type="radio" name="channel" value="beta"> Beta</label><label><input type="radio" name="channel" value="old" disabled> Old</label></fieldset><fieldset><legend>Checks</legend><label><input type="checkbox" name="checks" value="lint"> Lint</label><label><input type="checkbox" name="checks" value="tests" checked> Tests</label><label><input type="checkbox" name="checks" value="docs" checked disabled> Docs</label></fieldset><label>Comment <input name="comment" value="old"></label><label>Tier <select name="tier"><option value="free">Free</option><option value="pro">Pro</option></select></label></form>'
	-- As Tern's: only a list marked as one encodes empty as `[]`.
	local empty = newproxy(true)
	getmetatable(empty).__tostring = function() return "[]" end
	local tern_json = { null = json.null, array = function(list: { any }): any return if #list > 0 then list else empty end }

	local function recorded(id: string): C.Dialog
		return { question = "Channel", options = {}, tree = { id = id }, live = { step = "question", multi = false, picked = {}, other = false, form = true, all = true, fields = {} } } :: any
	end
	local function store(html: string): FormAnswers.State
		local dialog = recorded(ID)
		return assert(FormAnswers.start(assert(Form.parse(html)), dialog, live_of(dialog)))
	end
	local function sent(state: FormAnswers.State): string
		return json.encode(FormAnswers.answer(state, tern_json))
	end
	local function is(name: string, state: FormAnswers.State, want: string)
		local got = sent(state)
		check("record: " .. name, got == want, got)
	end
	local CHANNEL, CHECKS = '{"name":"channel","on":[0]}', '{"name":"checks","on":[1]}'
	local COMMENT, TIER = '{"name":"comment","text":"old"}', '{"name":"tier","on":[0]}'
	local function form(channel: string, checks: string, comment: string, tier: string, more: string?): string
		return '{"cards":[],"fields":[' .. table.concat({ channel, checks, comment, tier }, ",") .. "]" .. (more or "") .. "}"
	end

	local state = store(RECORD)
	check("record: its id tells the store", FormAnswers.recorded(state))
	local pane = truth("start")
	check("record: a drawn form's store is none", not FormAnswers.recorded(assert(FormAnswers.start(Form.parse(HTML), pane, live_of(pane)))))
	is("an untouched form names every field and sets none", state, form(CHANNEL, CHECKS, COMMENT, TIER))

	check("record: a disabled option takes no pick and no note", FormAnswers.apply(state, { field = 1, pick = 3 }) == nil
		and FormAnswers.apply(state, { field = 2, pick = 3 }) == nil and FormAnswers.apply(state, { field = 2, note = 3, text = "x" }) == nil)
	FormAnswers.apply(state, { field = 1, text = " canary " })
	FormAnswers.apply(state, { field = 2, pick = 1 })
	FormAnswers.apply(state, { field = 2, pick = 2 })
	FormAnswers.apply(state, { field = 2, text = "types" })
	FormAnswers.apply(state, { field = 3, text = "new" })
	FormAnswers.apply(state, { field = 4, pick = 2 })
	is("every changed field, with Other for one and many", state, form('{"name":"channel","on":[],"other":"canary","set":true}',
		'{"name":"checks","on":[0],"other":"types","set":[0,1,"other"]}', '{"name":"comment","set":true,"text":"new"}', '{"name":"tier","on":[1],"set":true}'))

	state = store(RECORD)
	check("record: a pick of the default is a change once", FormAnswers.apply(state, { field = 1, pick = 1 }) == "changed"
		and FormAnswers.apply(state, { field = 1, pick = 1 }) == "unchanged")
	FormAnswers.apply(state, { field = 3, text = "old" })
	is("an answer equal to the default is set", state, form('{"name":"channel","on":[0],"set":true}', CHECKS, '{"name":"comment","set":true,"text":"old"}', TIER))

	state = store(RECORD)
	FormAnswers.apply(state, { field = 1, pick = 2 })
	FormAnswers.apply(state, { field = 1, pick = 1 })
	FormAnswers.apply(state, { field = 2, pick = 1 })
	FormAnswers.apply(state, { field = 2, pick = 1 })
	is("a pick taken back stays set", state, form('{"name":"channel","on":[0],"set":true}', '{"name":"checks","on":[1],"set":[0]}', COMMENT, TIER))

	state = store(RECORD)
	for field = 1, 2 do
		FormAnswers.apply(state, { field = field, text = "typed" })
		FormAnswers.apply(state, { field = field, text = "" })
	end
	is("an erased Other stays set and sends no blank text", state, form('{"name":"channel","on":[0],"set":true}', '{"name":"checks","on":[1],"set":["other"]}', COMMENT, TIER))

	state = store(RECORD)
	FormAnswers.apply(state, { field = 1, note = 2, text = "too new" })
	FormAnswers.apply(state, { field = 2, note = 1, text = "slow" })
	is("notes name their field and option, and set neither", state, form(CHANNEL, CHECKS, COMMENT, TIER,
		',"notes":[{"field":0,"option":1,"text":"too new"},{"field":1,"option":0,"text":"slow"}]'))
	FormAnswers.apply(state, { submit = true })
	FormAnswers.apply(state, { field = 1, note = 2, text = "" })
	FormAnswers.apply(state, { field = 2, note = 1, text = " " })
	is("removed notes are left out, also after a Submit", state, form(CHANNEL, CHECKS, COMMENT, TIER))

	-- A broken rule stops the first Submit only.
	local RULES = '<label>Name <input name="name" required></label><label>Count <input type="number" name="count" min="3" value="1"></label>'
	local EMPTY = "Empty here. If the pane has an answer, Submit again sends it."
	local function said(current: FormAnswers.State, i: number): string?
		return field_at(FormAnswers.dialog(current), i).error
	end
	local function submit(current: FormAnswers.State): string?
		return FormAnswers.apply(current, { go = true })
	end
	state = store(RULES)
	check("record: the first Submit shows the errors", submit(state) == "errors" and said(state, 1) == EMPTY and said(state, 2) == "Must be at least 3",
		tostring(said(state, 1)) .. " / " .. tostring(said(state, 2)))
	check("record: the second one sends", submit(state) == "ready")
	is("the second Submit is flagged", state, '{"cards":[],"fields":[{"name":"name","text":""},{"name":"count","text":"1"}],"flagged":true}')
	FormAnswers.apply(state, { field = 2, text = "5" })
	check("record: a change takes the flag away", FormAnswers.answer(state, tern_json).flagged == nil and submit(state) == "errors" and said(state, 2) == nil)
	FormAnswers.apply(state, { field = 1, text = "Ada" })
	check("record: a mended form goes without a flag", submit(state) == "ready" and FormAnswers.answer(state, tern_json).flagged == nil)
	FormAnswers.apply(state, { field = 1, text = "" })
	check("record: a text you emptied promises no answer from the pane", submit(state) == "errors" and said(state, 1) == "Required", said(state, 1))

	-- omp's own check can refuse what the card cannot judge.
	state = store('<label>Tag <input name="tag" pattern="v[0-9]+" value="x"></label><label>Name <input name="name" required></label>')
	FormAnswers.apply(state, { field = 1, text = "y" })
	FormAnswers.flag(state, { [1] = "Must match v[0-9]+", [2] = "Required" })
	check("record: a refusal shows at its fields and keeps the draft", said(state, 1) == "Must match v[0-9]+" and said(state, 2) == EMPTY
		and field_at(FormAnswers.dialog(state), 1).value == "y")
	check("record: the next Submit sends it flagged", submit(state) == "ready" and FormAnswers.answer(state, tern_json).flagged == true)
	FormAnswers.apply(state, { field = 1, text = "z" })
	check("record: a change after a refusal is checked again", submit(state) == "errors")

	-- A reload keeps the draft and its flag for the same id only.
	local agent: any = { pane = 5, state = "waiting_input", since = 1, dialog = recorded(ID) }
	local list: any = { agents = { agent } }
	local function find() return agent end
	local SECRET = RULES .. '<label>Token <input name="token" type="password"></label>'
	FormAnswers.source = function() return Form.parse(SECRET) end
	local held = store(SECRET)
	FormAnswers.apply(held, { field = 2, text = "2" })
	FormAnswers.apply(held, { field = 3, text = "secret-value" })
	submit(held)
	local text = json.encode(FormAnswers.dump({ [5] = held }, {}, list, find))
	check("record: a password is never saved", string.find(text, "secret-value", 1, true) == nil)
	local ended = 0
	local function reload(id: string): FormAnswers.State?
		agent.dialog, agent.since = recorded(id), 2
		local states: { [number]: FormAnswers.State } = {}
		FormAnswers.restore(states, FormAnswers.saved(json.decode(text)), list, find, function() return false end, function() ended += 1 end)
		return states[5]
	end
	local back = assert(reload(ID))
	check("record: a reload keeps the draft and what it said", FormAnswers.recorded(back) and field_at(FormAnswers.dialog(back), 2).value == "2"
		and said(back, 1) == EMPTY and said(back, 2) == "Must be at least 3" and ended == 0)
	check("record: and its flag", submit(back) == "ready" and FormAnswers.answer(back, tern_json).flagged == true)
	check("record: another question takes no saved draft", reload(NEXT_ID) == nil and ended == 1)
	local flag_only = store(RULES)
	submit(flag_only)
	text = json.encode(FormAnswers.dump({ [5] = flag_only }, {}, list, find))
	FormAnswers.source = function() return Form.parse(RULES) end
	check("record: a flag with no edit survives too", submit(assert(reload(ID))) == "ready")

	-- After each list: the id alone tells the question.
	local states: { [number]: FormAnswers.State } = { [5] = back }
	agent.dialog, agent.since = recorded(ID), 3
	FormAnswers.source = function() return nil end
	FormAnswers.sync(states, list, find)
	check("record: the same id keeps the draft", states[5] == back and field_at(agent.dialog, 2).value == "2")
	agent.dialog = recorded(NEXT_ID)
	FormAnswers.sync(states, list, find)
	check("record: another id ends it", states[5] == nil and C.ask_id(agent.dialog) == NEXT_ID)
	check("record: no store starts without the record's form", FormAnswers.open(5, agent.dialog, live_of(agent.dialog)) == nil)
	FormAnswers.source = previous
end

T.done()
