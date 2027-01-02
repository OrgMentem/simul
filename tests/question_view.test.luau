--!nonstrict
-- Run with: luau tests/question_view.test.luau
-- omp's recorded questions (lib/question_view.luau): the record's checks, and
-- each dialog through the roster's list reader (lib/model.luau) and the open
-- card's drawer (lib/v_drawer.luau).
local globals = getfenv(0) :: any
globals.tern = {
	getenv = function(): string? return nil end,
	kv = { get = function(): any return nil end, set = function() end },
	plugin = { dir = "/tmp/ar-question-view-test" },
	now = function(): number return 0 end,
}

local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local FormAnswers = require("../lib/form_answers")
local Images = require("../lib/images")
local LogoImage = require("../lib/logo_image")
local Model = require("../lib/model")
local QuestionView = require("../lib/question_view")
local U = require("../lib/ui")
local VDrawer = require("../lib/v_drawer")
local sample = require("./samples/model")
local samples = require("./samples/questions")
getfenv(Images.load).tern = globals.tern
getfenv(LogoImage.ready).tern = globals.tern
U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local PANE = 101

local function read(question: string): any
	local record = QuestionView.read(samples.record(question))
	assert(record ~= nil, "the record does not read")
	return record.questions[1]
end

-- The question's dialog as the roster has it: in a list that Model.read took.
local function listed(q: any, deck: any?): (C.Dialog, C.Agent, C.List)
	local raw = table.clone(sample.list) :: any
	raw.agents = table.clone(raw.agents)
	local first = table.clone(raw.agents[1])
	first.pane, first.state, first.lane = PANE, "waiting_input", "needs"
	first.dialog = QuestionView.dialog(q, deck)
	assert(first.dialog ~= nil, "no dialog")
	raw.agents = { first }
	local list = Model.read(raw)
	assert(list ~= nil, "the list does not read")
	local agent = Model.by_pane(list.agents, PANE) :: C.Agent
	assert(agent ~= nil and Model.live(agent) ~= nil, "the dialog does not read back")
	return agent.dialog :: C.Dialog, agent, list
end

local function drawn(agent: C.Agent, list: C.List, picture: any?): any
	local ui = { view = "agents", lane = "needs", open = PANE, cursor = { needs = PANE }, drafts = {}, gen = "g1", counter = 1 }
	local ctx = { list = list, raw_list = list, ui = ui, settings = { actions = C.default_actions() }, now = sample.now, picture = picture }
	return VDrawer.card(ctx :: any, agent, function(_ctx: any, _agent: any, key: string, placeholder: string): any
		return U.div("stub-field", { U.text("stub-ph", placeholder, "ph") }, key)
	end)
end

local function role(name: string): (any) -> boolean
	return function(node: any): boolean
		return node.p.role == name
	end
end

-- The texts of all nodes, spans included (Fake.text reads `text` alone).
local function words(root: any): string
	local out = {}
	Fake.walk(root, function(node: any)
		if type(node.p.text) == "string" then table.insert(out, node.p.text) end
		for _, spans in { node.p.spans or {}, node.p.label or {} } do
			if type(spans) == "table" then
				for _, span in spans do table.insert(out, span.t) end
			end
		end
	end)
	return table.concat(out, "\n")
end

local function has(text: string, part: string): boolean
	return string.find(text, part, 1, true) ~= nil
end

-- The record.
do
	local json = samples.record(samples.form .. "," .. samples.unknown, samples.ended, samples.refused)
	local record = QuestionView.read(json)
	assert(record ~= nil)
	check("a record reads whole", record.pid == 4711 and record.pane == 101 and record.listening and record.seam.showFormDialog and #record.questions == 2)
	check("an ended question keeps its answer's id and what it replaced", record.ended[1].msg == "r1.a-1" and record.ended[1].replaced[1] == "Cache" and #record.ended[1].pane == 0)
	check("a refused check counts its fields from 1; an entry with no id is no card's",
		#record.refused == 1 and record.refused[1].fields[1] == "Required" and record.refused[1].fields[3] == "Enter a number")
	local unknown = record.questions[2]
	check("an unknown kind stays, and the card does not show it",
		unknown.kind == "slider" and unknown.steps == nil and not QuestionView.supported(unknown) and QuestionView.dialog(unknown) == nil and QuestionView.spec(unknown) == nil)
	local secret = read(samples.password)
	check("a question for the pane alone has no dialog", secret.pane_only == "password" and not QuestionView.supported(secret) and QuestionView.dialog(secret) == nil)
	local homeless = QuestionView.read((string.gsub(json, '"pane":101,"session":"[^"]*"', '"pane":null,"session":null')))
	check("a record with no pane and no session reads", homeless ~= nil and homeless.pane == nil and homeless.session == nil)
end

for name, json in {
	["empty text"] = "",
	["broken JSON"] = string.sub(samples.record(samples.form), 1, -40),
	["a list"] = "[]",
	["deep nesting"] = string.rep("[", 100000),
	["another version"] = (string.gsub(samples.record(""), '"v":1', '"v":2')),
	["a pid as text"] = (string.gsub(samples.record(""), "4711", '"4711"')),
	["an endless number"] = (string.gsub(samples.record(samples.deck), "1793260001", "1e999")),
	["bytes that are no text"] = (string.gsub(samples.record(samples.form), "Release", "\255\254")),
	["questions as an object"] = (string.gsub(samples.record(""), '"questions":%[%]', '"questions":{}')),
	["a question that is a number"] = samples.record("5"),
	["an id that is not 16 hex characters"] = samples.record((string.gsub(samples.form, "00000000000000a1", "00000000000000a1:2"))),
	["options that are text"] = samples.record((string.gsub(samples.form, '"options":%b[]', '"options":"all"'))),
	["a field's place past the fields"] = samples.record((string.gsub(samples.form, '"field":3', '"field":9'))),
	["a field in two places"] = samples.record((string.gsub(samples.form, '"field":3', '"field":2'))),
	["a card with no sides"] = samples.record((string.gsub(samples.deck, '"yes":"Clear",', ""))),
	["an unknown grant"] = samples.record((string.gsub(samples.approval, '"folder"', '"disk"'))),
	["a text over the limit of bytes"] = samples.record((string.gsub(samples.approval, "%$ ls", string.rep("x", QuestionView.MAX_BYTES)))),
} do
	local ok, record = pcall(QuestionView.read, json)
	check("no record: " .. name, ok and record == nil)
end

-- A mixed form.
do
	local q = read(samples.form)
	local spec = QuestionView.spec(q)
	assert(spec ~= nil and QuestionView.supported(q))
	check("the same question gives the same form at each read", QuestionView.spec(read(samples.form)) == spec)
	local cache, regions, retries, notes = spec.fields[1], spec.fields[2], spec.fields[3], spec.fields[4]
	check("radios keep their default, legend and Other", cache.kind == "one" and cache.options[2].picked and not cache.options[1].picked and cache.section == "Storage" and cache.other)
	check("a checkbox group keeps its picks and its disabled option", regions.kind == "many" and regions.options[1].picked and regions.options[2].disabled and regions.options[3].picked)
	check("text fields keep their value and checks", retries.type == "number" and retries.min == 0 and retries.max == 9 and retries.value == "3" and notes.multiline and notes.maxlength == 500 and notes.value == "one\ntwo")
	check("the context stands above its field", cache.lead[1].kind == "list" and regions.lead[1].rows[2][2] == "20 ms" and regions.lead[1].head == 1
		and retries.lead[1].text == "retries = 3" and notes.lead[1].text == "Load by hour" and notes.after[1].text == "Thank you.")

	local dialog, agent, list = listed(q)
	local live = dialog.live :: C.Live
	check("the dialog goes by the question's id", C.ask_id(dialog) == q.id and dialog.tree.id == q.id)
	check("the list keeps every field and pick", live.form and live.all and #live.fields == 4 and live.fields[1].picked[2] and live.fields[2].disabled[2] and live.fields[4].value == "one\ntwo")
	check("the question has the intro and the first question", dialog.question == "Release plan Pick what goes out today. Memory is lost on restart Disk stays Cache", dialog.question)
	local groups = Fake.all(dialog.tree, role("omp.ask.open"))
	check("a fieldset is one group, a loose field its own", #groups == 3 and #groups[1].c == 2 and #groups[2].c == 1 and #groups[3].c == 1)

	local was = FormAnswers.source
	FormAnswers.source = function(_pane: number, ask: string?): any
		return if ask == q.id then spec else nil
	end
	local card = drawn(agent, list)
	assert(card ~= nil, "the drawer draws no card")
	local said = words(card)
	check("the card draws every field", #Fake.all(card, role("omp.ask.field")) == 4 and #Fake.all(card, role("omp.ask.options")) == 2 and #Fake.by_class(card, "stub-field") == 2)
	for _, part in { "Release plan", "Storage", "Memory is lost on restart", "20 ms", "retries = 3", "▣ Load by hour", "Thank you.", "Other region", "Submit", "Cancel" } do
		check("the card shows " .. part, has(said, part))
	end
	-- The first change must not move the rows: their keys hash labels and options.
	local store = FormAnswers.start(spec, dialog, live)
	assert(store ~= nil, "the card's answers do not start")
	local own = FormAnswers.dialog(store)
	local same = own.question == dialog.question
	for i, field in own.live.fields do
		same = same and field.label == live.fields[i].label and table.concat(field.options, "\0") == table.concat(live.fields[i].options, "\0")
	end
	check("the card's own answers show the same question and labels", same, own.question)
	FormAnswers.source = was
end

for what, change in {
	["two checkboxes with the same value"] = { '"value":"o"', '"value":"n"' },
	["two radio notes with the same label"] = { '"text":"Disk"', '"text":"Memory"' },
	["two fields with the same name"] = { '"name":"notes"', '"name":"retries"' },
} do
	local q = read((string.gsub(samples.form, change[1], change[2])))
	check(what .. " use the pane's controls", not QuestionView.supported(q) and QuestionView.dialog(q) == nil)
end

-- A form past what the card draws keeps today's path.
do
	local function option(i: number): string
		return string.format('{"value":"%d","label":[{"text":"Choice %d"}],"checked":false,"disabled":false}', i, i)
	end
	local function form(count: number, options: number): any
		local fields, blocks, items = {}, {}, {}
		for i = 1, options do
			items[i] = option(i)
		end
		for i = 1, count do
			fields[i] = string.format('{"kind":"choice","name":"f%d","multi":false,"select":true,"other":false,"required":false,"label":[{"text":"Field %d"}],"question":"Field %d","options":[%s]}', i, i, i, table.concat(items, ","))
			blocks[i] = string.format('{"kind":"field","field":%d}', i - 1)
		end
		return read(string.format('{"id":"%016x","at":1,"kind":"form","title":"Field 1","declinable":false,"sections":[{"title":[],"blocks":[%s]}],"fields":[%s],"cards":[]}',
			count * 100 + options, table.concat(blocks, ","), table.concat(fields, ",")))
	end
	local full = form(40, 20)
	local _, agent = listed(full)
	check("40 fields of 20 options show", QuestionView.supported(full) and #((agent.dialog :: any).live.fields) == 40 and (agent.dialog :: any).live.more == nil)
	check("41 fields do not", not QuestionView.supported(form(41, 2)) and QuestionView.dialog(form(41, 2)) == nil)
	check("21 options do not", not QuestionView.supported(form(1, 21)) and QuestionView.spec(form(1, 21)) == nil)
	check("nor does a block that Simul does not know", not QuestionView.supported(read((string.gsub(samples.form, '"kind":"pre"', '"kind":"video"')))))
end

-- A deck.
do
	local q = read(samples.deck)
	check("a deck is no form for the card's answers", QuestionView.supported(q) and QuestionView.spec(q) == nil)
	local function clicks(card: any): { [string]: string }
		local out = {}
		for _, node in Fake.all(card, role("omp.btn")) do
			out[node.p.text] = if node.p.actions ~= nil then node.p.actions.click else ""
		end
		return out
	end
	local function show(to: { boolean | "skip" }): (C.Dialog, any)
		local dialog, agent, list = listed(q, { id = q.id, names = { "slow", "badge", "login" }, to = to })
		local card = drawn(agent, list)
		assert(card ~= nil, "the drawer draws no deck")
		local seen = clicks(card)
		local all = true
		for _, text in { "↺", "✕", "↑", "♥", "Cancel", "Submit" } do
			all = all and seen[text] ~= nil and has(seen[text], q.id)
		end
		check(#to .. " decided: the card draws every button, each for this deck", all)
		return dialog, card
	end
	local first, card = show({})
	check("no verdict: card 1 on top with its words", first.live.deck.at == 1 and first.live.deck.of == 3 and not first.live.deck.done
		and table.concat(first.options, "|") == "Fix|Ignore|Skip" and has(first.question, "1 of 3 · Slow list") and has(first.question, "Which should I fix?"))
	check("card 1 shows its list, over the next card", has(words(card), "200 queries") and has(words(card), "Findings")
		and #Fake.all(card, role("omp.swipe.card")) == 1 and #Fake.all(card, role("omp.swipe.next")) == 1)
	local second = show({ true })
	check("one verdict: card 2 on top with its own words", second.live.deck.at == 2 and table.concat(second.options, "|") == "Clear|Keep|Skip" and has(second.question, "2 of 3 · Old badge"))
	local last = show({ true, false })
	check("the last card, with no text, goes by its name", last.live.deck.at == 3 and has(last.question, "3 of 3 · login"))
	local done, tally = show({ true, false, "skip" })
	local rows = {}
	for _, row in done.live.answers do
		table.insert(rows, row.v .. " " .. row.k)
	end
	check("all decided: the tally by each card's own words", done.live.step == "review" and done.live.deck.done and done.live.deck.at == 4
		and table.concat(rows, "|") == "1 Fix|1 Keep|1 skipped" and has(words(tally), "That's every card"), table.concat(rows, "|"))
	check("another deck's verdicts do not count", (QuestionView.dialog(q, { id = "00000000000000b9", names = {}, to = { true } }) :: any).live.deck.at == 1)
	local long = {}
	for i = 1, 500 do
		long[i] = '[{"text":"row"}]'
	end
	check("a deck over the drawer's nodes keeps today's path", not QuestionView.supported(read((string.gsub(samples.deck, '%[%[{"text":"200 queries"}%]%]', "[" .. table.concat(long, ",") .. "]")))))
	check("so does one with an <svg>, which the record does not hold",
		not QuestionView.supported(read((string.gsub(samples.deck, '{"kind":"pre","text":"badge.reset%(%)"}', '{"kind":"svg","alt":"A badge"}')))))
end

-- Pictures: the record names each file, and the card draws it from there.
do
	local INTRO, FIRST, SECOND = '{"kind":"text","heading":false,"spans":[{"text":"Which should I fix?"}]}', '{"kind":"list","ordered":true,"items":[[{"text":"200 queries"}]]}', '{"kind":"pre","text":"badge.reset()"}'
	local function swap(json: string, old: string, new: string): string
		local first, last = string.find(json, old, 1, true)
		assert(first ~= nil and last ~= nil, "the sample has no " .. old)
		return string.sub(json, 1, first - 1) .. new .. string.sub(json, last + 1)
	end
	local function image(src: string, path: string?, alt: string): string
		return string.format('{"kind":"image","src":"%s","alt":"%s"%s}', src, alt, if path ~= nil then ',"path":"' .. path .. '"' else "")
	end
	local reads: { string } = {}
	local files: { [string]: string } = { ["/work/shots/list.png"] = "one", ["/tmp/badge.webp"] = "two", ["/work/plan.jpg"] = "three" }
	files["/work/huge.png"] = string.rep("x", Images.MAX_BYTES + 1)
	globals.tern.fs = {
		read = function(path: string, limit: number): string
			table.insert(reads, path)
			local bytes = files[path]
			if bytes == nil or #bytes > limit then error("cannot read " .. path, 0) end
			return bytes
		end,
	}
	local cx = { blob = function(_self: any, bytes: string, mime: string): string return mime .. ":" .. bytes end }
	local blobs = {}
	local function picture(path: string, ask: string): any
		return Images.load(blobs, cx, path, ask)
	end
	local function card_of(q: any, load: any?): any
		local _, agent, list = listed(q)
		return drawn(agent, list, load)
	end
	local function shown(card: any): string
		local out = {}
		for _, node in Fake.all(card, function(node: any): boolean return node.k == "image" end) do
			table.insert(out, node.p.alt .. "=" .. node.p.blob)
			assert(node.p.path == nil, "a drawn picture names its file")
		end
		table.sort(out)
		return table.concat(out, "|")
	end

	local json = swap(samples.deck, FIRST, image("shots/list.png", "/work/shots/list.png", "The list"))
	json = swap(json, SECOND, image("/tmp/badge.webp", "/tmp/badge.webp", "The badge"))
	json = swap(json, INTRO, INTRO .. "," .. image("plan.jpg", "/work/plan.jpg", "The plan"))
	local q = read(json)
	check("a deck with pictures shows on the card", QuestionView.supported(q))
	local card = card_of(q, picture)
	check("the card draws a relative, an absolute and an intro's picture",
		shown(card) == "The badge=image/webp:two|The list=image/png:one|The plan=image/jpeg:three", shown(card))
	check("a card's picture stands in its media, above its words", #Fake.all(card, role("omp.swipe.media")) == 2
		and Fake.all(card, role("omp.swipe.card"))[1].c[1].p.role == "omp.swipe.media")
	check("each file is read once", #reads == 3)
	card_of(q, picture)
	check("a second draw reads no file", #reads == 3)
	files["/work/shots/list.png"] = "new"
	check("the next question reads a changed file again", has(shown(card_of(read(swap(json, "00000000000000b2", "00000000000000b3")), picture)), "The list=image/png:new"))
	check("without the roster's reader the alt text shows", has(words(card_of(q)), "▣ The list"))

	local before = #reads
	local gone = read(swap(swap(swap(json, "/work/shots/list.png", "/work/gone.png"), "/tmp/badge.webp\"}", "/work/huge.png\"}"), "/work/plan.jpg\"}", "/work/plan.svg\"}"))
	card = card_of(gone, picture)
	card_of(gone, picture)
	check("a file that is gone, too large or no picture shows its alt text",
		shown(card) == "" and has(words(card), "▣ The list") and has(words(card), "▣ The badge") and has(words(card), "▣ The plan"), words(card))
	check("and is not tried again on each draw", #reads == before + 2, tostring(#reads - before))
	local web = read(swap(samples.deck, FIRST, image("https://example.com/a.png", nil, "From the web")))
	check("a picture with no path shows its alt text", QuestionView.supported(web) and has(words(card_of(web, picture)), "▣ From the web"))
	for what, path in { ["relative"] = '"a.png"', ["empty"] = '""', ["number"] = "5", ["null"] = "null" } do
		local odd = read(swap(samples.deck, FIRST, '{"kind":"image","src":"a.png","alt":"Odd","path":' .. path .. "}"))
		local tried = #reads
		check("a picture with a " .. what .. " path shows its alt text and reads no file",
			QuestionView.supported(odd) and has(words(card_of(odd, picture)), "▣ Odd") and #reads == tried)
	end

	local HEAD = '{"kind":"text","heading":true,"spans":[{"text":"Release plan"}]}'
	local form = read(swap(samples.form, HEAD, HEAD .. "," .. image("plan.jpg", "/work/plan.jpg", "The plan")))
	check("a form's intro draws its picture", QuestionView.supported(form) and shown(card_of(form, picture)) == "The plan=image/jpeg:three")
	check("an intro with an <svg> keeps today's path", not QuestionView.supported(read(swap(samples.form, HEAD, HEAD .. ',{"kind":"svg","alt":"A plan"}')))
		and not QuestionView.supported(read(swap(samples.deck, INTRO, '{"kind":"svg","alt":"A plan"}'))))
end

-- Approvals.
do
	-- `printf … | shasum -a 256` of the two texts, as omp's extension makes them.
	local SUMS = {
		["Allow tool: bash\n$ ls\0\0Approve"] = "877139692b2d379a50291541fd40069ee1127a3cdcbbaa282537ec39a97491d0",
	}
	local summed = ""
	local function sha256(text: string): string
		summed = text
		return string.upper(SUMS[text] or "0A")
	end
	local q = read(samples.approval)
	local dialog = listed(q)
	local live = dialog.live :: C.Live
	check("an approval offers what omp offers, in order",
		table.concat(dialog.options, "|") == "Approve|Deny|Allow bash for this session|Allow in this folder|Always allow in this folder", table.concat(dialog.options, "|"))
	check("its question names the tool, and the text does not repeat it", dialog.question == "Allow bash?" and live.screen == "$ ls" and live.key == q.id and live.notice == nil and live.bare == true and dialog.tree == nil)
	check("an approval goes by the question's id", C.ask_id(dialog) == q.id)
	local once = QuestionView.approval(q, 1, sha256)
	check("Approve carries the sum of what the card showed", once.approve == "once" and once.seen == SUMS["Allow tool: bash\n$ ls\0\0Approve"], tostring(once.seen))
	local deny = QuestionView.approval(q, 2, sha256)
	check("Deny carries none", deny.deny == true and deny.seen == nil and deny.approve == nil)
	check("the session's sum names its label", QuestionView.approval(q, 3, sha256).approve == "session" and summed == "Allow tool: bash\n$ ls\0\0Allow bash for this session")
	local folder, always = QuestionView.approval(q, 4, sha256), QuestionView.approval(q, 5, sha256)
	check("a grant is for now or for always", folder.approve == "folder" and folder.always == false and always.approve == "folder" and always.always == true
		and summed == "Allow tool: bash\n$ ls\0\0Always allow in this folder")
	check("no option, no answer", QuestionView.approval(q, 6, sha256) == nil and QuestionView.approval(read(samples.form), 1, sha256) == nil)

	local cut = read(samples.approval_rest)
	local shown = listed(cut)
	check("a call that omp cut shows what is missing, and says that secrets are hidden",
		shown.live.screen == "Path: a.txt\nNot in omp's prompt:\nedits[0].new:\nb\n  c\nforce: true" and shown.live.notice == "Named secrets show as placeholders", shown.live.screen)
	QuestionView.approval(cut, 1, sha256)
	check("its sum holds the rest too", summed == "Allow tool: edit\nPath: a.txt\0edits[0].new:\nb\n  c\nforce: true\0Approve")
	local PART = "omp shows only a part of this call here and in its pane"
	for name, json in {
		["with a rest too long for the card"] = (string.gsub(samples.approval_rest, "force: true", "%0" .. string.rep("b", 6000))),
		["with a rest too long for the record"] = (string.gsub(samples.approval, '"session"', '"rest_chars":90000,"session"')),
	} do
		local part = listed(read(json))
		check("a call " .. name .. " says so and still takes Approve", part.options[1] == "Approve" and has(part.live.notice, PART) and not has(part.live.screen, "Not in omp's prompt:"), part.live.notice)
	end

	local long = read((string.gsub(samples.approval, "%$ ls", string.rep("x", 6001))))
	local over = listed(long)
	check("over 6000 characters: Deny alone", table.concat(over.options, "|") == "Deny" and over.live.notice == "Too long for the card to show it all" and utf8.len(over.live.screen) == 6000)
	check("and the first pick is that Deny", QuestionView.approval(long, 1, sha256).deny == true and QuestionView.approval(long, 2, sha256) == nil)
	check("6000 characters still take Approve", listed(read((string.gsub(samples.approval, "%$ ls", string.rep("x", 6000))))).options[1] == "Approve")

	local hidden = read((string.gsub(string.gsub(samples.approval, "%$ ls", "$ rm \\u202Etxt.a"), "Allow in this folder", "Allow in \\u200Bhere")))
	local open = listed(hidden)
	check("characters that hide or turn text show as their codes", open.live.screen == "$ rm ‹U+202E›txt.a" and open.options[4] == "Allow in ‹U+200B›here", open.live.screen)
	QuestionView.approval(hidden, 4, sha256)
	check("the sum is of omp's own text and label", summed == "Allow tool: bash\n$ rm \226\128\174txt.a\0\0Allow in \226\128\139here")
	local wide = read((string.gsub(samples.approval, "Allow in this folder", "Allow in " .. string.rep("d", 80))))
	check("a grant whose words the card would cut is not offered", table.concat(listed(wide).options, "|") == "Approve|Deny|Allow bash for this session|Always allow in this folder")
	check("and the pick after it still gives the right answer", QuestionView.approval(wide, 4, sha256).always == true)
end

T.done()
