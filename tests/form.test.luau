--!strict
-- Run with: luau tests/form.test.luau
-- lib/form.luau on the HTML forms omp 18.18's ask tool draws. Each expectation
-- follows omp's own parser (`html-form/parse.ts`) and page builder (`at`, `Ou`
-- in omp 18.18.8): the first `<form>` is the scope, a top-level fieldset is a
-- tab, a field's question name falls back label -> text before it -> section
-- title -> lone option -> name, and sections without fields join a tab.
local Form = require("../lib/form")

local T = require("./helpers/check")
local check = T.check

local function parse(html: string): Form.Spec
	local spec = Form.parse(html)
	assert(spec ~= nil, "no form parsed")
	return spec
end

local function option_list(items: { Form.Option }): string
	local out: { string } = {}
	for _, item in items do
		table.insert(out, item.label .. "=" .. item.value)
	end
	return table.concat(out, "|")
end

local function picked_list(items: { Form.Option }): string
	local out: { string } = {}
	for index, item in items do
		if item.picked then
			table.insert(out, tostring(index))
		end
	end
	return table.concat(out, ",")
end

local function disabled_list(items: { Form.Option }): string
	local out: { string } = {}
	for index, item in items do
		if item.disabled then
			table.insert(out, tostring(index))
		end
	end
	return table.concat(out, ",")
end

local function tab_labels(spec: Form.Spec): string
	local out: { string } = {}
	for _, tab in spec.tabs do
		table.insert(out, tab.label)
	end
	return table.concat(out, "|")
end

local function tab_fields(spec: Form.Spec): string
	local out: { string } = {}
	for _, tab in spec.tabs do
		local inside: { string } = {}
		for _, index in tab.fields do
			table.insert(inside, tostring(index))
		end
		table.insert(out, table.concat(inside, ","))
	end
	return table.concat(out, "|")
end

local function tab_texts(spec: Form.Spec): string
	local out: { string } = {}
	for _, tab in spec.tabs do
		table.insert(out, table.concat(tab.texts, " / "))
	end
	return table.concat(out, "|")
end

-- The form behind tests/samples/forms.luau: context text, fieldsets Store and
-- Targets, then Notes and Days outside them. omp 18.18.6 (the samples) drew
-- Notes and Days on one tab; from 18.18.9 each loose field has its own tab
-- (omp 18.22.2 in a sandbox, 2026-11-18).
do
	local spec = parse([[
<form>
	<p>Testing the Simul card.</p>
	<fieldset>
		<legend>Store</legend>
		<label><input type="radio" name="store" value="sqlite"> SQLite</label>
		<label><input type="radio" name="store" value="redis"> Redis</label>
	</fieldset>
	<fieldset>
		<legend>Targets</legend>
		<label><input type="checkbox" name="targets" value="npm"> npm</label>
		<label><input type="checkbox" name="targets" value="github"> GitHub</label>
	</fieldset>
	<label for="notes">Notes</label>
	<textarea id="notes" name="notes" rows="4"></textarea>
	<label for="days">Days</label>
	<input id="days" name="days" type="number" value="30" min="1" max="90">
</form>
]])
	check("the dock's form makes four tabs", #spec.tabs == 4 and tab_labels(spec) == "Store|Targets|Notes|Days", tab_labels(spec))
	check("the context text is the first tab's only line", tab_texts(spec) == "Testing the Simul card.|||", tab_texts(spec))
	check("each tab names its own fields", tab_fields(spec) == "1|2|3|4", tab_fields(spec))
	check("there are four fields", #spec.fields == 4, tostring(#spec.fields))

	local store = spec.fields[1]
	check(
		"Store is one answer of two, with Other",
		store.name == "store"
			and store.kind == "one"
			and not store.select
			and store.other
			and option_list(store.options) == "SQLite=sqlite|Redis=redis"
			and picked_list(store.options) == ""
			and disabled_list(store.options) == ""
	)
	check("a radio group's own label is empty and its question comes from the legend", store.label == "" and store.question == "Store", store.question)
	check("Store's section is its legend", store.section == "Store", store.section)

	local targets = spec.fields[2]
	check(
		"Targets is many answers of two with Other",
		targets.name == "targets"
			and targets.kind == "many"
			and targets.other
			and option_list(targets.options) == "npm=npm|GitHub=github"
			and picked_list(targets.options) == ""
	)
	check("Targets' question and section are its legend", targets.question == "Targets" and targets.section == "Targets", targets.question)

	local notes = spec.fields[3]
	check(
		"Notes is a textarea with its label",
		notes.name == "notes"
			and notes.kind == "text"
			and notes.multiline
			and not notes.select
			and not notes.password
			and notes.label == "Notes"
			and notes.value == ""
			and notes.section == ""
	)
	check("Notes is the third tab's name", notes.question == "Notes", notes.question)

	local days = spec.fields[4]
	check(
		"Days is a single-line number with 30",
		days.name == "days"
			and days.kind == "text"
			and not days.multiline
			and not days.password
			and days.value == "30"
			and days.label == "Days"
			and days.question == "Days"
	)
	check("Notes and Days each have their own tab", spec.tabs[3].fields[1] == 3 and #spec.tabs[3].fields == 1 and spec.tabs[4].fields[1] == 4)
	local questions: { string } = {}
	for _, field in spec.fields do
		table.insert(questions, field.question)
	end
	check("its questions are the Review tab's keys", table.concat(questions, ",") == "Store,Targets,Notes,Days", table.concat(questions, ","))
	check("no field is required", not store.required and not targets.required and not notes.required and not days.required)
end

-- Loose content after a fieldset: each loose field its own tab, with the
-- text before it; text between a loose group's options stays on the group's
-- tab, never past the next field (omp 18.18.9's buildTabs and optionsEnd).
do
	local spec = parse([[
<form>
	<fieldset><legend>Device</legend>
		<label><input type="radio" name="device" value="mac"> Mac</label>
		<label><input type="radio" name="device" value="phone"> iPhone</label>
	</fieldset>
	<p>About the card.</p>
	<label><input type="radio" name="card" value="open"> Open</label>
	<p>Or one of the others.</p>
	<label><input type="radio" name="card" value="closed"> Closed</label>
	<p>Anything to add?</p>
	<label>When <input type="text" name="when"></label>
</form>
]])
	check("a loose group and a loose field each get a tab", tab_fields(spec) == "1|2|3", tab_fields(spec))
	check("the text between the group's options stays on its tab, the next field's text on the next", tab_texts(spec) == "|About the card. / Or one of the others.|Anything to add?", tab_texts(spec))
end

-- Loose fields alone (no fieldset with a field): one page, as omp keeps it.
do
	local spec = parse([[<form><label>Name <input name="name"></label><label>Days <input name="days" type="number"></label></form>]])
	check("loose fields alone stay on one tab", tab_fields(spec) == "1,2", tab_fields(spec))
end

-- The ask tool's documented example: a fieldset of radios and a lone number
-- input with its own label.
do
	local spec = parse([[
<form>
	<fieldset>
		<legend>Session store</legend>
		<label><input type="radio" name="store" value="sqlite" checked> SQLite</label>
		<label><input type="radio" name="store" value="redis"> Redis</label>
	</fieldset>
	<label for="lifetime">Session lifetime (days)</label>
	<input id="lifetime" name="lifetime" type="number" value="30">
</form>
]])
	check("the example is two tabs", #spec.tabs == 2 and tab_labels(spec) == "Session store|Session lifetime (days)", tab_labels(spec))
	check("the radio group keeps the checked option", spec.fields[1].kind == "one" and picked_list(spec.fields[1].options) == "1")
	check("the lone input names the second tab", spec.tabs[2].fields[1] == 2, tab_fields(spec))
	local lifetime = spec.fields[2]
	check(
		"the number input is a text field labelled by its label, with 30",
		lifetime.kind == "text"
			and not lifetime.multiline
			and lifetime.value == "30"
			and lifetime.label == "Session lifetime (days)"
			and lifetime.question == "Session lifetime (days)"
	)
end

-- One fieldset is one tab, with no tab strip.
do
	local spec = parse([[
<form>
	<fieldset>
		<legend>Pick one</legend>
		<label><input type="radio" name="pick" value="one"> One</label>
		<label><input type="radio" name="pick" value="two"> Two</label>
	</fieldset>
</form>
]])
	check("a single fieldset makes a single tab", #spec.tabs == 1 and spec.tabs[1].label == "Pick one", tab_labels(spec))
	check("its group's question is the legend", spec.fields[1].question == "Pick one")
	check("its options keep their labels", option_list(spec.fields[1].options) == "One=one|Two=two")
end

-- A form without fieldsets is one tab named by its first question.
do
	local spec = parse([[
<form>
	<p>Deploy today or tomorrow?</p>
	<label><input type="radio" name="when" value="today"> Today</label>
	<label><input type="radio" name="when" value="tomorrow"> Tomorrow</label>
</form>
]])
	check("no fieldset makes one untitled tab", #spec.tabs == 1 and spec.tabs[1].label == "Deploy today or tomorrow?", tab_labels(spec))
	check("the text before the group is that tab's line", tab_texts(spec) == "Deploy today or tomorrow?", tab_texts(spec))
	check("the group's question is the text before it", spec.fields[1].question == "Deploy today or tomorrow?")
	check("the group has no section", spec.fields[1].section == "")
end

-- Selects: a single select picks its first enabled option unless one is
-- marked, and a multiple select picks only what is marked.
do
	local spec = parse([[
<form>
	<label for="branch">Branch</label>
	<select id="branch" name="branch">
		<option disabled>Pick one</option>
		<option value="main">main</option>
		<option value="dev">dev</option>
	</select>
	<label for="env">Environment</label>
	<select id="env" name="env">
		<option value="staging">Staging</option>
		<option value="prod" selected>Production</option>
	</select>
	<label for="labels">Labels</label>
	<select id="labels" name="labels" multiple>
		<option value="bug" selected>Bug</option>
		<option value="docs">Docs</option>
	</select>
</form>
]])
	local branch = spec.fields[1]
	check(
		"a single select is one answer that skips a disabled first option",
		branch.select and branch.kind == "one" and not branch.other
			and option_list(branch.options) == "Pick one=Pick one|main=main|dev=dev"
			and picked_list(branch.options) == "2"
			and disabled_list(branch.options) == "1"
	)
	check("a single select's label is the label for it", branch.label == "Branch" and branch.question == "Branch")
	check("a marked option is the pick", picked_list(spec.fields[2].options) == "2" and spec.fields[2].label == "Environment")
	local labels = spec.fields[3]
	check("a multiple select is many answers with only the marked pick", labels.select and labels.kind == "many" and picked_list(labels.options) == "1")
	check("a select never gets Other", not branch.other and not labels.other)
	check("the first field names the tab", spec.tabs[1].label == "Branch", spec.tabs[1].label)
end

-- A checkbox group with a checked option.
do
	local spec = parse([[
<form>
	<p>Include</p>
	<label><input type="checkbox" name="inc" value="tests" checked> Tests</label>
	<label><input type="checkbox" name="inc" value="docs"> Docs</label>
</form>
]])
	local inc = spec.fields[1]
	check(
		"a check group is many answers, with the checked one picked",
		inc.kind == "many" and picked_list(inc.options) == "1" and option_list(inc.options) == "Tests=tests|Docs=docs" and inc.other
	)
	check("the group's question is the text before it", inc.question == "Include")
end

-- An option that says "Other" itself leaves no room for Other.
do
	local spec = parse([[
<form>
	<fieldset>
		<legend>Reason</legend>
		<label><input type="radio" name="reason" value="bug"> Bug</label>
		<label><input type="radio" name="reason" value="other"> Other: write it</label>
	</fieldset>
	<fieldset>
		<legend>Shape</legend>
		<label><input type="radio" name="shape" value="round"> Round</label>
		<label><input type="radio" name="shape" value="otherwise"> Otherwise</label>
	</fieldset>
</form>
]])
	check("an option labelled Other takes Other's place", not spec.fields[1].other)
	check("a word that only starts with other leaves Other", spec.fields[2].other)
	check("the two fieldsets are two tabs", tab_labels(spec) == "Reason|Shape", tab_labels(spec))
	check("Other is case-insensitive and may be padded", not parse([[
<form>
	<label><input type="radio" name="r" value="1"> One</label>
	<label><input type="radio" name="r" value="2">   oThEr  please</label>
</form>
]]).fields[1].other)
end

-- Entities and `<label for>`: text is decoded once, a label may follow its
-- control, and a wrapping label's text excludes the control.
do
	local spec = parse([[
<form>
	<fieldset>
		<legend>Details</legend>
		<label for="q1">Tom &amp; Jerry&#39;s &quot;pick&quot; &lt;3 &#x263A;&nbsp;yes</label>
		<input id="q1" name="q1" value="A &amp; B &amp;#38;">
		<label><input type="radio" name="r" value="1"> A &amp; B</label>
		<label><input type="radio" name="r" value="2"> C &#x26; D</label>
		<label><input type="radio" name="r" value="3"> &gt; &apos;s</label>
		<input id="q2" name="q2">
		<label for="q2">Second</label>
	</fieldset>
</form>
]])
	local first = spec.fields[1]
	check(
		"entities decode in a label and an attribute value, once",
		first.label == "Tom & Jerry's \"pick\" <3 ☺ yes" and first.value == "A & B &#38;",
		first.label .. " / " .. first.value
	)
	check("entities decode in option labels", option_list(spec.fields[2].options) == "A & B=1|C & D=2|> 's=3", option_list(spec.fields[2].options))
	check("a label for an id after it still names the field", spec.fields[3].label == "Second" and spec.fields[3].name == "q2")
	check("the label's own text is not a tab line", tab_texts(spec) == "", tab_texts(spec))
	check("the fieldset's legend is the only tab", tab_labels(spec) == "Details", tab_labels(spec))
end

-- Labels from aria-label, title, and the name as a last resort.
do
	local spec = parse([[
<form>
	<input name="sentry_dsn" aria-label="  DSN  ">
	<input name="api-key" title="API key">
	<input name="max_retries">
	<input type="password" name="token" required>
</form>
]])
	check("aria-label is a label, trimmed", spec.fields[1].label == "DSN" and spec.fields[1].question == "DSN")
	check("title labels a control", spec.fields[2].label == "API key")
	check("a name with underscores becomes the label", spec.fields[3].label == "max retries")
	check("a password field is marked, and required is kept", spec.fields[4].password and spec.fields[4].required and spec.fields[4].label == "token")
	check("the name fallback is on its tab by question", spec.tabs[1].label == "DSN")
end

-- Textareas: the content is the value, less one leading newline.
do
	local spec = parse([[
<form>
	<label>Notes
		<textarea name="notes">
first line
second</textarea>
	</label>
	<label for="extra">Extra</label>
	<textarea id="extra" name="extra">

kept</textarea>
	<textarea name="free_form"></textarea>
</form>
]])
	check("a textarea's content is its value", spec.fields[1].value == "first line\nsecond", spec.fields[1].value)
	check("one leading newline goes, the rest stays", spec.fields[2].value == "\nkept")
	check("a wrapping label names its textarea", spec.fields[1].label == "Notes" and spec.fields[1].multiline)
	check("an unlabeled textarea falls back to its name", spec.fields[3].label == "free form" and spec.fields[3].question == "free form")
	check("the first field names the tab", spec.tabs[1].label == "Notes", spec.tabs[1].label)
end

-- A nested fieldset stays in the outer section; its legend reads as a heading
-- line, which is also the question name that follows it.
do
	local spec = parse([[
<form>
	<fieldset>
		<legend>Outer</legend>
		<fieldset>
			<legend>Inner</legend>
			<label><input type="radio" name="x" value="1"> One</label>
			<label><input type="radio" name="x" value="2"> Two</label>
		</fieldset>
	</fieldset>
</form>
]])
	check("a nested fieldset makes no tab of its own", #spec.tabs == 1 and spec.tabs[1].label == "Outer", tab_labels(spec))
	check("its legend is a line on the outer tab", tab_texts(spec) == "Inner", tab_texts(spec))
	check("its field stays in the outer section", spec.fields[1].section == "Outer")
	check("the legend line names the question after it", spec.fields[1].question == "Inner", spec.fields[1].question)
end

-- No field, no form.
do
	check("empty HTML is no form", Form.parse("") == nil)
	check("text alone is no form", Form.parse("<p>Hello</p>") == nil)
	check(
		"only hidden inputs and buttons is no form",
		Form.parse('<form><input type="hidden" name="token" value="1"><button>Send</button></form>') == nil
	)
end

-- Only the first form is read, else the whole document.
do
	local two = parse('<form><input name="one"></form><form><input name="two"></form>')
	check("the first form is the scope", #two.fields == 1 and two.fields[1].name == "one")
	local outside = parse('<p>Outside</p><form><p>Inside</p><input name="a"></form>')
	check("text outside the form is ignored", tab_texts(outside) == "Inside", tab_texts(outside))
	local loose = parse('<p>Loose text</p><input name="b">')
	check("with no form, the whole document is the scope", #loose.fields == 1 and tab_texts(loose) == "Loose text")
end

-- Sections without fields fold into a tab, trailing ones into the last.
do
	local spec = parse([[
<form>
	<fieldset>
		<legend>Store</legend>
		<label><input type="radio" name="s" value="a"> A</label>
		<label><input type="radio" name="s" value="b"> B</label>
	</fieldset>
	<p>After the fields.</p>
</form>
]])
	check("a trailing untitled section joins the last tab", #spec.tabs == 1 and tab_texts(spec) == "After the fields.", tab_texts(spec))
	check("and adds no field", #spec.fields == 1)
end

-- Tab labels cut to 28 display columns with an ellipsis.
do
	local narrow = parse("<form><fieldset><legend>" .. string.rep("a", 40) .. "</legend><input name=x></fieldset></form>")
	local expected = string.rep("a", 27) .. "…"
	check("a long tab label is cut to 28 columns", narrow.tabs[1].label == expected, narrow.tabs[1].label)
	local wide = parse("<form><fieldset><legend>" .. string.rep("日", 20) .. "</legend><input name=x></fieldset></form>")
	local wide_expected = string.rep("日", 13) .. "…"
	check("a wide character counts as two columns", wide.tabs[1].label == wide_expected, wide.tabs[1].label)
	local exact = parse("<form><fieldset><legend>" .. string.rep("b", 28) .. "</legend><input name=x></fieldset></form>")
	check("a label of exactly 28 columns is not cut", exact.tabs[1].label == string.rep("b", 28))
end

-- A question with no label, text, section or lone option is "Question N".
do
	local spec = parse('<form><input type="radio" value="a"><input type="radio" value="b"></form>')
	check("an unnamed group's question is empty", spec.fields[1].question == "")
	check("its tab is Question 1", spec.tabs[1].label == "Question 1", spec.tabs[1].label)
	local lone = parse('<form><input type="radio" value="solo"></form>')
	check("a lone option's label is the question", lone.fields[1].question == "solo" and lone.tabs[1].label == "solo")
end

-- The tokenizer: comments, doctype, mixed case, implicit closes, raw text.
do
	local spec = parse([[
<!doctype html>
<form>
	<!-- a comment -->
	<P CLASS=x>Upper &amp; mixed <BR> tags</P>
	<label><INPUT TYPE='radio' NAME='cap' VALUE='one'> One</label>
	<label><input type=radio name=cap value=two checked>Two</label>
	<script>var x = "<input name=script>"</script>
	<style>p { color: red }</style>
	<select name=sel><option>A<option>B</select>
	<ul><li>one<li>two</ul>
</form>
]])
	check("tags and attribute names are case-insensitive", spec.fields[1].name == "cap" and #spec.fields[1].options == 2)
	check(
		"single-quoted and unquoted attribute values work",
		option_list(spec.fields[1].options) == "One=one|Two=two",
		option_list(spec.fields[1].options)
	)
	check("a checked attribute with no value picks the option", picked_list(spec.fields[1].options) == "2")
	check("script and style contribute no field", #spec.fields == 2, tostring(#spec.fields))
	check("the select's options close implicitly", #spec.fields[2].options == 2 and picked_list(spec.fields[2].options) == "1")
	check("a comment and doctype add no text", tab_texts(spec) == "Upper & mixed tags / one / two", tab_texts(spec))
	check("a br separates lines in one block", spec.tabs[1].texts[1] == "Upper & mixed tags")
	check("a list of plain items is a line each", #spec.tabs[1].texts == 3)
	check("the text before a group names its question", spec.fields[1].question == "Upper & mixed tags", spec.fields[1].question)
end

-- A textarea and a script keep their raw text.
do
	local spec = parse("<form><textarea name=t><b>hi</b> &amp; bye</textarea><script>if (a < b) x()</script><input name=after></form>")
	check("a textarea's markup is its value", spec.fields[1].value == "<b>hi</b> & bye", spec.fields[1].value)
	check("a script's text is no field and no line", #spec.fields == 2 and tab_texts(spec) == "", tab_texts(spec))
end

-- A table of controls: each row's text is a line and an unlabeled control
-- borrows its column header as its label.
do
	local spec = parse([[
<form>
	<fieldset>
		<legend>Matrix</legend>
		<table>
			<tr><th>Storage</th><th>Region</th></tr>
			<tr><td>SQLite</td><td><input type="radio" name="store" value="sqlite"></td></tr>
			<tr><td>Redis<td><input type="radio" name="store" value="redis"></tr>
		</table>
	</fieldset>
</form>
]])
	check("a table row's text is a line on its tab", tab_texts(spec) == "SQLite / Redis", tab_texts(spec))
	check("a column header labels the control below it", option_list(spec.fields[1].options) == "Region=sqlite|Region=redis", option_list(spec.fields[1].options))
	check("the row text names the group's question", spec.fields[1].question == "SQLite", spec.fields[1].question)
	check("the table stays in its fieldset", spec.tabs[1].label == "Matrix" and spec.fields[1].section == "Matrix")
end

-- A paragraph closes when another paragraph starts.
do
	local spec = parse("<form><p>one<p>two<input name=x></form>")
	check("two paragraphs are two lines", tab_texts(spec) == "one / two", tab_texts(spec))
	check("the input after them is a field", #spec.fields == 1 and spec.fields[1].name == "x")
end

-- A list of controls is layout: its labels name the controls.
do
	local spec = parse([[
<form>
	<fieldset>
		<legend>Pick</legend>
		<ul>
			<li><label><input type="radio" name="p" value="a"> A</label></li>
			<li><label><input type="radio" name="p" value="b"> B</label></li>
		</ul>
	</fieldset>
</form>
]])
	check("a list of controls makes one group", #spec.fields == 1 and option_list(spec.fields[1].options) == "A=a|B=b")
	check("its labels are not tab lines", tab_texts(spec) == "", tab_texts(spec))
end

-- omp 19.4 keeps a fieldset's code, diagrams, tables and pictures: each is
-- a block of the next field's lead, in order.
do
	local spec = parse([[
<form><fieldset><legend>Plan</legend>
<p>Read this first.</p>
<pre>
make  check
</pre>
<pre><code class="language-mermaid">graph LR; a-->b</code></pre>
<table><thead><tr><td>Step</td><td>Time</td></tr></thead><tr><td>Build</td><td>2 min</td></tr></table>
<ol><li>One</li><li>Two</li></ol>
<svg aria-label="Plot"><rect/></svg><svg><title>Chart  of runs</title></svg><img src="a.png">
<label><input type="radio" name="go" value="y"> Go</label>
</fieldset></form>
]])
	local lead = spec.fields[1].lead
	local kinds = {}
	for _, entry in lead do
		table.insert(kinds, entry.kind)
	end
	check("a fieldset's blocks lead its field, in order", table.concat(kinds, ",") == "text,pre,mermaid,table,list,picture,picture,picture", table.concat(kinds, ","))
	check("a pre keeps its text, its first newline and last spaces dropped", lead[2].text == "make  check", lead[2].text)
	check("a mermaid code block is its source", lead[3].text == "graph LR; a-->b", lead[3].text)
	local rows = lead[4].rows or {}
	check("a table keeps its cells and its thead row as a header", lead[4].head == 1 and #rows == 2 and rows[2][2] == "2 min")
	check("an ordered list keeps its items", lead[5].ordered == true and table.concat(lead[5].items or {}, "|") == "One|Two")
	check("a picture's alt: aria-label, an svg's title, else none", lead[6].text == "Plot" and lead[7].text == "Chart of runs" and lead[8].text == "")
	check("the field keeps its name", spec.fields[1].question == "Plan", spec.fields[1].question)
	-- An empty table draws nothing but still ends the text a field takes
	-- its name from (older omp's tab labels match it).
	local named = parse('<form><fieldset><legend>Review</legend><p>Read first</p><table></table><label><input type="radio" name="go" value="y"></label></fieldset></form>')
	check("an empty table still ends the naming text", named.fields[1] ~= nil and named.fields[1].question == "Review" and #named.fields[1].lead == 1,
		named.fields[1] and named.fields[1].question)
end

-- omp 19.4's card (html-form/layout.ts `formLayout`) shows loose content
-- in the group of the field after it, not in its intro (2026-12-04: a form
-- of a <p>, a <ul> and one textarea showed only the textarea's label).
do
	local spec = parse([[
<form><p>Read this first.</p><ul><li>Idea one</li><li>Idea two</li></ul>
<label>Your line <textarea name="own"></textarea></label>
<p>Between.</p>
<label>Second <input name="second"></label>
<p>Closing note.</p>
</form>
]])
	local first = spec.fields[1]
	check("loose content leads the field after it",
		#first.lead == 2 and first.lead[1].text == "Read this first." and first.lead[2].kind == "list"
			and table.concat(first.lead[2].items or {}, "|") == "Idea one|Idea two")
	check("loose content between fields leads the next one", #spec.fields[2].lead == 1 and spec.fields[2].lead[1].text == "Between.")
	check("loose content after the last field follows it",
		#first.after == 0 and #spec.fields[2].after == 1 and spec.fields[2].after[1].text == "Closing note.")
	local grouped = parse([[
<form><p>Intro.</p>
<fieldset><legend>One</legend><label>A <input name="a"></label><p>After A.</p></fieldset>
<fieldset><legend>Notes</legend><p>Just context.</p></fieldset>
<fieldset><legend>Two</legend><label>B <input name="b"></label></fieldset>
</form>
]])
	local a, b = grouped.fields[1], grouped.fields[2]
	check("context before the first field is omp's intro, no field's lead", #a.lead == 0)
	local after: { string } = {}
	for _, entry in a.after do
		table.insert(after, entry.text or "")
	end
	check("a fieldset's tail and a context section after it follow its last field, legend first",
		table.concat(after, "|") == "After A.|Notes|Just context.", table.concat(after, "|"))
	check("the next fieldset's field keeps no lead from them", #b.lead == 0 and #b.after == 0)
end

T.done()
