--!strict
-- The classifier model row of Settings › Replies (0.126.0): one field that
-- shows the choice (`@smol` and the model omp's smol role names) beside
-- `off`. A tap or ⏎ makes it a filter over every omp role (`ctx.model_roles`,
-- which the window reads from `omp config get modelRoles`) and omp's model
-- catalogue; ↑ ↓ choose, ⏎ or a tap picks. What was typed is a row of its
-- own, for a model the catalogue does not list. The user chose this design
-- (B) of the classifier-model prototype on 2026-11-15. The typing also ends
-- with esc, which closes the whole sheet (lib/route.luau), a tap elsewhere
-- or another tab (`Pick.leave`): what ⏎ would pick applies then too. Text
-- that names no role or model stays as the row's draft and comes back, red,
-- with the next tap or ⏎ on it (lib/form_drafts.luau).
--
-- The catalogue is what `omp models --json` lists: the chat models omp can
-- reach with the credentials it holds (2315 on the user's Mac, 2026-11-15).
-- omp builds it from its own cache, `~/.omp/agent/models.db`, which is not
-- read here: that file keys each provider's list by omp version and policy
-- (149 rows, 16457 models, most of them stale versions or providers without
-- credentials) and only omp knows which rows are current. The command takes
-- about 1.2 s and prints about 800 KB. So the roster runs it in the
-- background when the settings sheet opens (the list is there before the
-- field is tapped), keeps only selector, name and a lowercase search text in
-- memory (about 2300 rows), and runs it again only after CATALOGUE_S. A
-- filter is one pass over those rows per key, keeping the first 8 matches in
-- three ranks; nothing is sorted.
--
-- Callers: roster.luau (the api in `init`, perform `mp-` acts, key, focus,
-- edit, open_sheet, sheet_change, reset_setting, setting-step),
-- lib/v_sheets.luau (row, field_path, the footer, park), window.luau
-- (Contracts.read_model on save).

local C = require("./contracts")
local FormDrafts = require("./form_drafts")
local TextEdit = require("./textedit")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Pick = {}

-- How long a catalogue stays fresh, how long after a failed read the next
-- one may start, and how long `omp models` may run.
Pick.CATALOGUE_S = 600
Pick.RETRY_S = 30
Pick.TIMEOUT_MS = 15000
-- Models shown for a filter (roles are few and all shown).
Pick.MODELS = 8
-- The sheet's `field` while the row has the typing.
Pick.FIELD = "model"
-- The typed filter's key while the sheet is closed (lib/form_drafts.luau).
Pick.DRAFT = "settings:model"
local DEFAULT = C.CLASSIFY.model

export type Model = { selector: string, name: string, hay: string }
export type Row = { value: string, label: string, sub: string, section: "roles" | "models" | "typed" }
-- `chose`: the arrows moved the cursor since the filter last changed, so the
-- row at it is a choice.
export type Edit = { buf: any, bad: boolean?, cur: number, rows: { Row }, more: number, chose: boolean? }
export type Api = {
	-- Queues the setting; false when nothing was queued (a full outbox).
	set: (value: string) -> boolean?,
	-- Says why a value the row lost its typing with was not saved.
	notice: ((text: string) -> ())?,
	focus: (path: string?) -> (),
	reveal: (paths: { string }) -> (),
	rerender: (interest: any) -> (),
	-- The fixture's catalogue in a sandbox (prototype/fixture.luau), else nil.
	fixture: () -> { Model }?,
}

-- The catalogue as this VM last read it.
local cat = {
	list = nil :: { Model }?,
	at = nil :: number?, -- when the last read that gave a list ended
	retry_at = nil :: number?, -- after a failed read: when the next may start
	loading = false,
	failed = nil :: string?,
}
-- Keep open pickers interested across failures and later reads, without
-- keeping a closed sheet or roster alive.
local subscribers: { [Api]: any } = setmetatable({}, { __mode = "kv" })
-- The model the row had before ← → turned it off (this VM only).
local last_on: string? = nil

-- Reading the catalogue ---------------------------------------------------------------------

-- The rows of `omp models --json` (`{ models: [{ selector, name, kind }] }`)
-- that are chat models, as Model rows; nil for output that is not that.
function Pick.parse(stdout: string, decode: (string) -> any): { Model }?
	local ok, raw = pcall(decode, stdout)
	if not ok or type(raw) ~= "table" or type(raw.models) ~= "table" then
		return nil
	end
	local out: { Model } = {}
	for _, m in raw.models do
		if type(m) == "table" and (m.kind == nil or m.kind == "chat") and C.model_selector(m.selector) then
			local name = if type(m.name) == "string" then m.name else ""
			table.insert(out, { selector = m.selector, name = name, hay = string.lower(m.selector .. " " .. name) })
		end
	end
	return out
end

-- omp's path as the host found it (kv `versions`; host.luau `omp_binary`).
local function omp_bin(): string?
	local ok, raw = pcall(require("./store").get, tern, C.VERSIONS_KEY)
	local bin = if ok and type(raw) == "table" then raw.bin else nil
	return if type(bin) == "string" and string.match(bin, "^/[^%c]+$") ~= nil then bin else nil
end
Pick.omp_bin = omp_bin

local function cooling(now: number): boolean
	local retry_at = cat.retry_at
	return retry_at ~= nil and retry_at > now and retry_at - now <= Pick.RETRY_S
end

function Pick.unwatch(api: Api)
	subscribers[api] = nil
end

-- One read at a time. A failure uses RETRY_S instead of CATALOGUE_S, even
-- when the cache still holds an older list.
function Pick.prefetch(api: Api, now: number, interest: any?)
	subscribers[api] = interest or true
	local fixture = api.fixture()
	if fixture ~= nil then
		cat.list, cat.at, cat.retry_at, cat.failed = fixture, now, nil, nil
		return
	end
	if cat.loading then return end
	if cat.retry_at ~= nil then
		if cooling(now) then return end
	elseif cat.at ~= nil and now - cat.at >= 0 and now - cat.at < Pick.CATALOGUE_S then
		return
	end
	local bin = omp_bin()
	if bin == nil then
		cat.retry_at = now + Pick.RETRY_S
		cat.failed = "Cannot find omp"
		return
	end
	cat.loading = true
	local started, err = pcall(tern.process.run, { bin, "models", "--json" }, { timeout_ms = Pick.TIMEOUT_MS }, function(result: ProcessResult)
		cat.loading = false
		local list = if result.status == 0 then Pick.parse(result.stdout, tern.json.decode) else nil
		if list == nil then
			cat.retry_at = os.time() + Pick.RETRY_S
			cat.failed = if result.timed_out then "Model list timed out" elseif result.status ~= 0 then "Cannot read model list" else "omp gave no model list"
			tern.log.warn("simul: cannot read omp's model catalogue", cat.failed, string.sub(result.stderr or "", 1, 160))
		else
			cat.list, cat.at, cat.retry_at, cat.failed = list, os.time(), nil, nil
		end
		for picker, target in subscribers do picker.rerender(target) end
	end)
	if not started then
		cat.loading = false
		cat.retry_at = now + Pick.RETRY_S
		cat.failed = "Cannot start omp models"
		tern.log.warn("simul: cannot read omp's model catalogue", tostring(err))
	end
end

-- For tests: put a catalogue in place.
function Pick.use(list: { Model }?, at: number?)
	cat.list, cat.at, cat.retry_at, cat.loading, cat.failed = list, at, nil, false, nil
	table.clear(subscribers)
end

-- The catalogue as read so far: the list (nil until read), whether a read
-- runs, and why the last one failed.
function Pick.catalogue(): ({ Model }?, boolean, string?)
	return cat.list, cat.loading, cat.failed
end

-- Roles and matches -------------------------------------------------------------------------

local FIRST = { "smol", "default", "slow", "plan" }

-- omp's roles (role -> model), smol first, then default, slow and plan, then
-- the rest by name; smol is listed even when omp sets none.
function Pick.roles(record: { [string]: string }?): { { string } }
	local roles = record or {}
	local out: { { string } } = {}
	local seen: { [string]: boolean } = {}
	for _, role in FIRST do
		if type(roles[role]) == "string" or role == "smol" then
			table.insert(out, { role, if type(roles[role]) == "string" then roles[role] else "Not set in omp" })
			seen[role] = true
		end
	end
	local rest: { string } = {}
	for role, model in roles do
		if type(role) == "string" and type(model) == "string" and not seen[role] and string.match(role, "^[%w_%-]+$") ~= nil then
			table.insert(rest, role)
		end
	end
	table.sort(rest)
	for _, role in rest do
		table.insert(out, { role, roles[role] })
	end
	return out
end

-- The rows for the filter `text`: matching roles, then up to Pick.MODELS
-- models (a part of the id, split at - _ . /, starting with the first word
-- first, then the name starting with it, then anywhere), then what was typed
-- when it is a selector no row holds. `more`: how many matching models are
-- not shown.
function Pick.matches(roles: { { string } }, list: { Model }?, text: string): ({ Row }, number)
	local words: { string } = {}
	for word in string.gmatch(string.lower(text), "%S+") do
		table.insert(words, word)
	end
	local trimmed = string.match(text, "^%s*(.-)%s*$") or ""
	local function hit(hay: string): boolean
		for _, word in words do
			if string.find(hay, word, 1, true) == nil then
				return false
			end
		end
		return true
	end
	local out: { Row } = {}
	local exact = false
	for _, r in roles do
		local value = "@" .. r[1]
		if hit(string.lower(value .. " " .. r[2])) then
			table.insert(out, { value = value, label = value, sub = r[2], section = "roles" })
			if value == trimmed then exact = true end
		end
	end
	local more = 0
	if #words > 0 and list ~= nil then
		local first = words[1]
		-- Rank 1 holds the model whose selector is exactly what was typed, so
		-- the limit never hides it (and no typed row repeats it).
		local ranks: { { Model } } = { {}, {}, {}, {} }
		local found = 0
		for _, m in list do
			if hit(m.hay) then
				found += 1
				local id = string.lower(m.selector)
				local rank = if m.selector == trimmed then 1
					elseif string.sub(id, 1, #first) == first or string.find(id, "/" .. first, 1, true) ~= nil
						or string.find(id, "-" .. first, 1, true) ~= nil or string.find(id, "_" .. first, 1, true) ~= nil
						or string.find(id, "." .. first, 1, true) ~= nil then 2
					elseif string.sub(string.lower(m.name), 1, #first) == first then 3
					else 4
				if rank == 1 then exact = true end
				if #ranks[rank] < Pick.MODELS then
					table.insert(ranks[rank], m)
				end
			end
		end
		local shown = 0
		for _, rank in ranks do
			for _, m in rank do
				if shown < Pick.MODELS then
					shown += 1
					table.insert(out, { value = m.selector, label = m.selector, sub = m.name, section = "models" })
				end
			end
		end
		more = found - shown
	end
	if trimmed ~= "" and not exact and C.model_selector(trimmed) then
		table.insert(out, { value = trimmed, label = trimmed, sub = "omp resolves it", section = "typed" })
	end
	return out, more
end

-- The edit ----------------------------------------------------------------------------------

-- The row's path in the sheet and its editor's.
function Pick.row_path(row: number): string
	return C.path_sheet_row(row, "settings")
end

function Pick.editor_path(row: number): string
	return Pick.row_path(row) .. ".r.combo.mpf.editor"
end

local function edit_of(sheet: any): Edit?
	return if sheet ~= nil and sheet.kind == "settings" and sheet.field == Pick.FIELD then sheet.pick else nil
end

function Pick.editing(sheet: any): boolean
	return edit_of(sheet) ~= nil
end

-- The editor to focus while the row has the typing, or nil.
function Pick.field_path(sheet: any): string?
	return if edit_of(sheet) ~= nil then Pick.editor_path(sheet.sel) else nil
end

-- Starts the typing on row `row` with the text a `leave` could not save
-- (red, as ⏎ left it), else an empty filter (the field shows the choice
-- until then).
function Pick.begin(sheet: any, row: number, api: Api)
	sheet.sel = row
	sheet.field = Pick.FIELD
	local kept = FormDrafts.take(api, Pick.DRAFT)
	local text = kept or ""
	local trimmed = string.match(text, "^%s*(.-)%s*$") or ""
	sheet.pick = { buf = { text = text, cursor = utf8.len(text) or #text }, bad = if kept ~= nil and C.read_model(trimmed) ~= trimmed then true else nil,
		cur = 1, rows = {}, more = 0 }
	Pick.prefetch(api, os.time(), sheet)
	api.focus(Pick.editor_path(row))
	api.reveal({ Pick.row_path(row) .. ".list" })
end

function Pick.stop(sheet: any, api: Api)
	sheet.field, sheet.pick = nil, nil
	api.focus(nil)
end

-- Why typed text is not saved: it names no role or model.
Pick.BAD = "Use @name or a model name or ID without spaces"

-- What ⏎ picks: the row at the cursor, else what was typed when it is a
-- selector ("" for nothing typed); nil for text that is neither.
local function picked(e: Edit): string?
	local row = e.rows[e.cur]
	local value = if row ~= nil then row.value else (string.match(e.buf.text, "^%s*(.-)%s*$") or "")
	if value ~= "" and C.read_model(value) ~= value then
		return nil
	end
	return value
end

-- Why a filter that names no row exactly is not saved when the typing ends.
Pick.UNCHOSEN = "choose a row"
-- Why a value is not saved when the outbox takes nothing.
Pick.BUSY = "busy, try again"

-- The typing ends without ⏎ (the sheet closes or changes tab, a tap lands
-- elsewhere): a row the arrows chose for this filter, or text that is exactly
-- a listed role or model, applies as ⏎ would; an untouched empty filter
-- changes nothing. Any other text (a part of a name, one that names nothing)
-- stays as the row's draft, as does a value the outbox did not take.
-- Returns why nothing was saved, else nil. It moves no focus: a tap
-- elsewhere keeps the field it landed on.
function Pick.leave(sheet: any, api: Api): string?
	local e = edit_of(sheet)
	if e == nil then return nil end
	sheet.field, sheet.pick = nil, nil
	local text = string.match(e.buf.text, "^%s*(.-)%s*$") or ""
	if text == "" and not e.chose then
		return nil
	end
	local value: string? = nil
	if e.chose and e.rows[e.cur] ~= nil then
		value = e.rows[e.cur].value
	else
		for _, row in e.rows do
			if row.section ~= "typed" and row.value == text then value = text end
		end
	end
	if value == nil then
		FormDrafts.put(api, Pick.DRAFT, e.buf.text)
		return if C.read_model(text) ~= text then Pick.BAD else Pick.UNCHOSEN
	end
	if api.set(value) == false then
		FormDrafts.put(api, Pick.DRAFT, if text ~= "" then e.buf.text else value)
		return Pick.BUSY
	end
	return nil
end

-- ⏎ or a tap on a row: what `picked` names; a value that is neither a row
-- nor a selector turns the field red. True when the typing ended.
function Pick.commit(sheet: any, api: Api): boolean
	local e = edit_of(sheet)
	if e == nil then
		return true
	end
	local value = picked(e)
	if value == nil then
		e.bad = true
		return false
	end
	-- A value the outbox did not take keeps the typing (its notice says why).
	if value ~= "" and api.set(value) == false then return false end
	Pick.stop(sheet, api)
	return true
end

-- A key while the row has the typing (the roster asks first). True when used.
function Pick.key(sheet: any, key: any, api: Api, copy: (text: string) -> ()): boolean
	local e = edit_of(sheet)
	-- Esc is the sheet's: it closes it, and the row's value applies (Pick.leave).
	if e == nil or type(key) ~= "table" or key.name == "escape" or key.name == "esc" then
		return false
	end
	-- A sheet restored after a reload keeps its typing but not this VM's
	-- catalogue: the first key reads it again.
	Pick.prefetch(api, os.time(), sheet)
	local plain = not key.alt and not key.ctrl and not key.meta
	if plain and (key.name == "up" or key.name == "down") then
		e.cur = math.clamp(e.cur + (if key.name == "up" then -1 else 1), 1, math.max(1, #e.rows))
		e.chose = e.rows[e.cur] ~= nil
		api.reveal({ Pick.row_path(sheet.sel) .. ".list.o" .. e.cur })
		return true
	elseif plain and key.name == "tab" then
		return true
	end
	local result, payload = (TextEdit.key :: any)(e.buf, key, false)
	if result == "submit" then
		Pick.commit(sheet, api)
	elseif result == "changed" or result == "cut" then
		e.bad, e.cur, e.chose = nil, 1, nil
		api.reveal({ Pick.row_path(sheet.sel) .. ".list" })
		if result == "cut" then copy(payload) end
	end
	-- A chord the field does not use goes back to Tern.
	return result ~= nil
end

-- A phone keyboard's edit in the field. True when used.
function Pick.edit(sheet: any, ev: any): boolean
	local e = edit_of(sheet)
	if e == nil or ev.id ~= Pick.editor_path(sheet.sel) then
		return false
	end
	if (TextEdit.native :: any)(e.buf, ev, true) == nil then
		return false
	end
	e.bad, e.cur, e.chose = nil, 1, nil
	return true
end

-- A focus event: a tap on the field starts the typing (the path to focus);
-- a focus anywhere else in the sheet ends it. Nil when not the field.
function Pick.focus(sheet: any, id: string, api: Api): string?
	if sheet == nil or sheet.kind ~= "settings" then
		return nil
	end
	local row = tonumber(string.match(id, "%.row%-(%d+)%.r%.combo%.mpf%.editor$"))
	if row == nil then
		if string.match(id, "%.keep%-") == nil then
			local why = Pick.leave(sheet, api)
			if why ~= nil and api.notice ~= nil then api.notice("Classifier model not saved: " .. why) end
		end
		return nil
	end
	if edit_of(sheet) == nil or sheet.sel ~= row then
		Pick.leave(sheet, api)
		Pick.begin(sheet, row, api)
	end
	return id
end

-- `mp-pick=<value>` (a tap on a row) and `mp-off` (the off button: off, or
-- back to the model it had). True when it was the row's.
function Pick.act(sheet: any, act: string, value: string?, current: string, api: Api): boolean
	if act == "mp-pick" and value ~= nil and C.read_model(value) == value then
		if api.set(value) ~= false and sheet ~= nil then Pick.stop(sheet, api) end
	elseif act == "mp-off" then
		Pick.toggle_off(current, api)
		if sheet ~= nil and edit_of(sheet) ~= nil then Pick.stop(sheet, api) end
		FormDrafts.put(api, Pick.DRAFT, nil)
	else
		return false
	end
	return true
end

-- ← → on the row and its off button: off, or back to the model before.
function Pick.toggle_off(current: string, api: Api)
	if current == "off" then
		api.set(last_on or DEFAULT)
	else
		last_on = current
		api.set("off")
	end
end

-- The row -----------------------------------------------------------------------------------

-- The model omp's role `value` names (`ctx.model_roles`, from the window's
-- `omp config get modelRoles`), or nil when `value` is no role.
local function resolves(roles: { [string]: string }?, value: string): string?
	local role = string.match(value, "^@([%w_%-]+)$")
	if role == nil then
		return nil
	end
	local model = (roles or {})[role]
	return if type(model) == "string" then model elseif role == "smol" then "Not set in omp" else nil
end

-- The line under the classifier model while its last call failed with the
-- model the setting names now (ctx.classifier, kv `classifier_v1`: why and
-- since when), or nil. A model omp cannot use stays wrong until the setting
-- changes. Any other failure puts the phrase rules in charge of that turn;
-- omp is not asked until `pause_until` only while the classifier's rest runs
-- (lib/gateway.luau): a failure that started no rest (a timeout before the
-- third in a row), or whose rest ended, claims none. A failure of the second
-- request a merged pick asks for says the first answer stands: no turn was
-- left to the phrase rules by it.
local function failure_note(ctx: any, current: string): any?
	local failure: C.ClassifierFailure? = ctx.classifier
	if failure == nil or failure.model ~= current then
		return nil
	end
	local U = require("./ui")
	local since = os.date("%H:%M", failure.at)
	local text: string
	local paused = failure.pause_until ~= nil and failure.pause_until > ctx.now
	if failure.kind == "model" then
		text = string.format("omp cannot use this model (since %s): %s. Pick another model or choose Off.", since, failure.why)
	elseif failure.recheck then
		text = string.format("The request to split a choice failed (since %s): %s. Simul keeps the first answer.", since, failure.why)
		if paused then
			text ..= string.format(" Simul uses phrase rules for other turns until %s.", os.date("%H:%M", failure.pause_until :: number))
		end
	elseif paused then
		text = string.format("Classification failed (since %s): %s. Simul uses phrase rules until %s.", since, failure.why, os.date("%H:%M", failure.pause_until :: number))
	else
		text = string.format("Classification failed (since %s): %s. Simul used phrase rules for that turn.", since, failure.why)
	end
	-- The failure text takes the shared red (.ar-fail) on a child: a rule of its
	-- own would cost style bytes Tern's 256 KiB limit no longer has.
	return U.el("div", { class = "ar-set-h", key = "note" }, { U.text("ar-fail", text, "t") })
end

-- What makes a good classifier model and effort, behind the row's ⓘ:
-- the limits and how efforts behave, with no model names or prices that go
-- stale.
local INFO = {
	"A good classifier answers in a few seconds: until it does, a finished turn shows no reason. An answer that takes too long, or runs past 4,000 tokens, is dropped, and phrase rules read that turn.",
	"End a model with an effort, such as :low or :high. With no effort, a model and every role run at low. Low suits most models: in tests, more effort seldom read turns better and often ran past the time limit.",
	"The same effort can mean different things on different providers. A model that cannot turn its thinking off is slow at every effort.",
}

-- The line under the classifier model with its last calls (ctx.classify_stats,
-- kv `classifier_stats_v1`), while they are of the model the setting names
-- now, or nil: their median and slowest time, the most output tokens of the
-- production limit, and how many answers Simul dropped.
local function stats_note(ctx: any, current: string): any?
	local stats: C.ClassifyStats? = ctx.classify_stats
	if stats == nil or stats.model ~= current or #stats.calls == 0 then
		return nil
	end
	local times: { number } = {}
	local most: number? = nil
	local dropped = 0
	for _, call in stats.calls do
		table.insert(times, call.ms)
		if call.out ~= nil then
			most = math.max(most or 0, call.out)
		end
		if not call.ok then
			dropped += 1
		end
	end
	table.sort(times)
	local n = #times
	local median = if n % 2 == 1 then times[(n + 1) // 2] else (times[n // 2] + times[n // 2 + 1]) / 2
	local function secs(ms: number): string
		return string.format("%.1f s", ms / 1000)
	end
	local parts = { string.format("Last %d call%s: median %s, slowest %s", n, if n == 1 then "" else "s", secs(median), secs(times[n])) }
	if most ~= nil then
		table.insert(parts, string.format("up to %d of %d tokens", most, C.CLASSIFY.max_tokens))
	end
	table.insert(parts, string.format("%d dropped", dropped))
	local U = require("./ui")
	return U.text("ar-set-h", table.concat(parts, ", "), "stats")
end

-- The settings row `i` (Sheets.SETTINGS) for the classifier's model.
function Pick.row(ctx: any, sheet: any, i: number, label: string, hint: string): any
	local U = require("./ui")
	local current = ctx.settings.classify_model or DEFAULT
	local e = if edit_of(sheet) ~= nil and sheet.sel == i then edit_of(sheet) else nil
	local field_kids: { any } = {}
	if e == nil then
		local to = resolves(ctx.model_roles, current)
		table.insert(field_kids, U.el("span", { key = "preview", class = "ar-set-preview ar-mp-chip" }, {
			U.text("ar-mp-v", if current == "off" then "Local phrase rules" else current, "v"),
			if to ~= nil then U.text("ar-mp-to", to, "to") else nil,
			U.icon("chev"),
		}))
	end
	local buf = if e ~= nil then e.buf else { text = "", cursor = 0 }
	table.insert(field_kids, U.node("editor", {
		key = "editor", class = "ar-set-input", text = buf.text, cursor = TextEdit.cursor16(buf),
		placeholder = "Find role or model", maxLines = 1,
	}))
	local right: { any } = {
		U.div("ar-mp-combo", {
			U.div("ar-field ar-pref-field ar-mp-f" .. (if e ~= nil then " is-active" else "") .. (if e ~= nil and e.bad then " is-bad" else ""), field_kids, "mpf"),
			U.button("off", "Off", "mp-off", { class = "ar-choice" .. (if current == "off" then " is-on" else ""), title = if current == "off" then "Restore the classifier model" else "Use local rules without sending turn text" }),
		}, "combo"),
	}
	table.insert(right, stats_note(ctx, current))
	if e ~= nil and e.bad then
		table.insert(right, U.text("ar-mp-bad", Pick.BAD, "bad"))
	end
	if current == DEFAULT then
		table.insert(right, U.text("ar-set-d", "(default)", "d"))
	end
	local list: any = nil
	if e ~= nil then
		local rows, more = Pick.matches(Pick.roles(ctx.model_roles), cat.list, e.buf.text)
		-- A catalogue or role refresh can move the row the arrows chose.
		-- Leaving the field must never save its replacement.
		if e.chose then
			local chosen = e.rows[e.cur]
			e.chose = nil
			for n, row in rows do
				if chosen ~= nil and row.value == chosen.value then
					e.cur, e.chose = n, true
					break
				end
			end
		end
		e.rows, e.more = rows, more
		e.cur = math.clamp(e.cur, 1, math.max(1, #rows))
		local kids: { any } = {}
		local section = ""
		local function after_models()
			if section == "models" and more > 0 then
				table.insert(kids, U.text("ar-mp-more", string.format("%d more matches", more), "more"))
			end
		end
		for n, row in rows do
			if row.section ~= section then
				after_models()
				section = row.section
				table.insert(kids, U.text("ar-mp-sec", if section == "roles" then "Roles" elseif section == "models" then "Models" else "Your entry", "s-" .. section))
			end
			table.insert(kids, U.el("button", {
				key = "o" .. n,
				class = "ar-mp-opt" .. (if n == e.cur then " is-cur" else "") .. (if row.value == current then " is-on" else ""),
				actions = { click = "mp-pick=" .. row.value },
			}, {
				U.text("ar-mp-opt-v", row.label, "v"),
				U.text("ar-mp-opt-s", row.sub, "s"),
				if row.value == current then U.icon("check") else nil,
			}))
		end
		after_models()
		local status = if cat.list == nil and cat.loading then "Loading models…"
			elseif cat.list == nil and cat.failed ~= nil then cat.failed .. " · Enter a model name or ID"
			elseif cat.list ~= nil and string.find(e.buf.text, "%S") == nil then string.format("Type to find a model (%d available)", #cat.list)
			else nil
		if status ~= nil then
			table.insert(kids, U.text("ar-mp-more", status, "status"))
		end
		list = U.div("ar-mp-list", kids, "list")
	end
	return U.el("div", {
		key = "row-" .. i,
		class = "ar-set ar-choice-setting ar-mp-row" .. (if sheet.sel == i then " is-cur" else ""),
	}, {
		U.div("ar-set-b", (function(): { any }
			local kids: { any } = {
				U.div("ar-set-top", { U.text("ar-set-l", label), require("./info").mark(ctx.ui, "classify-model", "About the classifier model", INFO, { align = "start", below = true }) }, "top"),
				U.text("ar-set-h", hint),
			}
			table.insert(kids, failure_note(ctx, current))
			return kids
		end)(), "b"),
		U.div("ar-set-r is-wide ar-mp-r", right, "r"),
		list,
	})
end

return Pick
