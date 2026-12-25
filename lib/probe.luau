--!strict
-- What a new agent in a folder starts with (Simul 0.76.0, the project
-- page). The host asks omp for it with one RPC call, `get_state`, which loads
-- the folder's context files, skills and tools and answers with the system
-- prompt, the tool definitions and the token count, and runs no model turn:
--   printf '{"id":"1","type":"get_state"}\n' | omp --mode rpc --no-session
-- (0.5 to 0.8 s on the user's Mac, 2026-11-09, about 92 KB of JSON lines.) This
-- module is pure: it reads that output and the host's other facts and builds
-- the `Probe` of kv `probes_v1`; the host runs the processes.
--
-- omp gives ONE token count (`contextUsage.tokens`) for the whole start. The
-- parts, the largest items and the history are estimates: the count is split
-- over them by their share of the characters. They tell you where the start
-- is spent, not an exact count per item.
local Probe = {}

export type Part = { id: string, label: string, tokens: number }
export type Largest = { name: string, kind: string, tokens: number }
export type Shadowed = { path: string, by: string? }
export type Change = { at: number, text: string, tokens: number }
-- An ovnfs checkout the page can remove (kind "ovnfs-checkout"): its name, the
-- id and `touched` time of the look that found it (`ovnfs rm --if-id
-- --if-touched` removes exactly that one), the omp session that opened it,
-- and the first paths `ovnfs diff` lists (`more`: how many it left out;
-- `files_why`: why there is no list).
export type Checkout = { name: string, id: string, touched: string, session: string?, files: { string }, more: number, files_why: string? }
export type Orphan = { path: string, reason: string, kind: string?, parentRepo: string?, backend: string?, checkout: Checkout?, ignored: Ignored? }
-- The files Git ignores one by one in a Git leftover, which its removal deletes
-- too (tools/probe.sh ignored): the first names and how many more, with the
-- digest of the whole list; `why`: the list could not be read. Nil: none.
export type Ignored = { files: { string }, more: number, digest: string?, why: string? }
export type Files = { loaded: { string }, shadowed: { Shadowed }, tokens: { [string]: number } }
export type ProbeValue = {
	at: number,
	ok: boolean,
	error: string?,
	omp: string?,
	model: string?,
	window: number?,
	total: number?,
	-- The start in an empty folder (tools/probe.sh "@@ baseline"): what every
	-- project starts with. Nil in a probe from before 0.203.0 or when that
	-- call failed.
	baseline: number?,
	-- The folder has agent config of its own (Probe.CONFIG): what the start
	-- holds beyond the baseline and the context files is the project's.
	config_here: boolean?,
	parts: { Part }?,
	largest: { Largest }?,
	files: Files?,
	changes: { Change }?,
	orphans: { Orphan }?,
	-- Why the last worktree look could not read ovnfs's checkouts; nil when
	-- it could or when ovnfs is not installed.
	ovnfs_error: string?,
	busy: boolean?,
	note: string?,
}
-- One probe's facts for the history: the start's total and each item's tokens
-- under a short key: `t:<tool>`, `f:<file path>`, `skills`, `main`, `other`.
export type Snapshot = { at: number, omp: string?, model: string?, total: number, items: { [string]: number } }
export type Json = { decode: (string) -> any, encode: (any) -> string }
export type Parsed = {
	model: string?,
	window: number?,
	total: number,
	baseline: number?,
	parts: { Part },
	largest: { Largest },
	loaded: { string },
	tokens: { [string]: number },
	items: { [string]: number },
}

Probe.HISTORY = 12 -- snapshots kept per folder
Probe.CHANGES = 8 -- rows of "what changed"
Probe.CHANGE_MIN = 100 -- tokens an item must move to count as a change
Probe.LARGEST = 5
Probe.KEEP_S = 30 * 86400 -- a published probe older than this is dropped

-- The context file names omp looks for in a folder, and that can shadow each
-- other (omp loads the native `.omp/AGENTS.md` and drops the rest at the same
-- depth: observed 2026-11-09 with all four present, only `.omp/AGENTS.md` loaded).
Probe.NAMES = { "AGENTS.md", "CLAUDE.md", ".omp/AGENTS.md", ".claude/CLAUDE.md" }

local PART_LABELS: { [string]: string } = {
	main = "Main prompt",
	skills = "Skill list",
	tools = "Tool definitions",
	files = "Context files",
	other = "Other prompt blocks",
}
local PART_ORDER = { "main", "skills", "tools", "files", "other" }

-- Keep a snapshot independent of the input the caller still holds.
local function copy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in value do
		out[k] = copy(v)
	end
	return out
end

local function equal(a: any, b: any): boolean
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for k, v in a do
		if not equal(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- "640", "6.1k", "1k", "1.2M", "1M": one token count spelling for the checks
-- and a project's page (user, 2026-11-16: "1k / 1M"). A count that would
-- round to "1000k" reads in millions.
function Probe.k(tokens: number): string
	local n = math.abs(tokens)
	if n < 1000 then
		return tostring(math.floor(n + 0.5))
	end
	local unit, value = "k", n / 1000
	if value >= 999.95 then
		unit, value = "M", n / 1000000
	end
	return (string.gsub(string.format("%.1f", value), "%.0$", "")) .. unit
end

-- One spelling for a macOS path: `/tmp`, `/var` and `/etc` are links into
-- `/private`, and omp names a file by the short form while Tern gives a pane's
-- folder by the long one (seen 2026-11-09: cwd `/private/tmp/…`, loaded
-- `/tmp/…/.omp/AGENTS.md`).
function Probe.canon(path: string): string
	for _, top in { "/tmp", "/var", "/etc" } do
		local long = "/private" .. top
		if path == long or string.sub(path, 1, #long + 1) == long .. "/" then
			return string.sub(path, 9)
		end
	end
	return path
end

-- A path as the page shows it: relative to the folder, `~` for a home folder.
function Probe.short(full: string, folder: string): string
	local path, cwd = Probe.canon(full), Probe.canon(folder)
	if cwd ~= "" and string.sub(path, 1, #cwd + 1) == cwd .. "/" then
		return string.sub(path, #cwd + 2)
	end
	local home = string.match(path, "^/Users/[^/]+") or string.match(path, "^/home/[^/]+")
	if home ~= nil and (#path == #home or string.sub(path, #home + 1, #home + 1) == "/") then
		return "~" .. string.sub(path, #home + 1)
	end
	return path
end

-- Paths in a folder that bring a new agent skills, rules, MCP servers or
-- extensions through omp's project discovery or the bundle code in spheres/.
-- The bundle is the sphere folder's `.agents`. A bare `.agents/bin` or
-- `.omp/AGENTS.md` is not one.
Probe.CONFIG = {
	".agents/skills", ".agents/rules", ".agents/mcp.json", ".agents/extensions",
	".agent/skills", ".agent/rules",
	".omp/skills", ".omp/rules", ".omp/mcp.json", ".omp/.mcp.json", ".omp/extensions",
	".claude/skills", ".mcp.json",
}

function Probe.config_here(cwd: string, exists: (string) -> boolean): boolean
	for _, name in Probe.CONFIG do
		if exists(cwd .. "/" .. name) then
			return true
		end
	end
	return false
end

-- The start in three parts (0.198.0, the Context layer and the budget check):
-- `shared` what every project starts with, `above` what the folders above add,
-- `own` what the project adds. Context files go by where they live: inside
-- `cwd` is `own`, in a folder above it (a sphere's or a parent folder's
-- AGENTS.md, also in its `.omp` or `.claude`) is `above`. Since 0.203.0
-- `shared` is the baseline, the start of an empty folder; the rest (skills, MCP
-- servers and rules from the folder's own config or a sphere's bundle) is `own`
-- when the folder has config of its own, else `above`. A probe without a
-- baseline counts all of the rest as `shared`, as before. Nil without a
-- total. Estimates, as the parts are (above).
export type Split = { shared: number, above: number, own: number }
function Probe.split(probe: ProbeValue, cwd: string): Split?
	local total = probe.total
	if total == nil then
		return nil
	end
	local own, above = 0, 0
	local files = probe.files
	if files ~= nil then
		local root = Probe.canon(cwd) .. "/"
		for _, path in files.loaded do
			local tokens = files.tokens[path] or 0
			local full = Probe.canon(path)
			local dir = string.match(full, "^(.*)/[^/]*$") or ""
			dir = string.gsub(dir, "/%.omp$", "")
			dir = string.gsub(dir, "/%.claude$", "")
			if string.sub(full, 1, #root) == root then
				own += tokens
			elseif dir ~= "" and string.sub(root, 1, #dir + 1) == dir .. "/" then
				above += tokens
			end
		end
	end
	local rest = math.max(total - own - above, 0)
	local baseline = probe.baseline
	if baseline == nil then
		return { shared = rest, above = above, own = own }
	end
	local shared = math.min(math.max(baseline, 0), rest)
	if probe.config_here then
		own += rest - shared
	else
		above += rest - shared
	end
	return { shared = shared, above = above, own = own }
end

-- The text of `omp --version` ("omp/18.18.3") as a version, or nil.
function Probe.version(text: string): string?
	return string.match(text, "(%d+%.%d+%.%d+[%w%.%-]*)")
end

-- The empty folder's start (tools/probe.sh "@@ baseline") is what every
-- project starts with, the same for each folder at the same moment, so one
-- serves the probes of the next BASELINE_S with the same omp: a Health or
-- Context batch (up to 8 folders, one after another) runs omp once per
-- folder, not twice. Two minutes covers a batch and keeps a change to omp's
-- own config from waiting long. `at`: Tern's monotonic clock, in ms.
Probe.BASELINE_S = 120
export type Baseline = { tokens: number, bin: string, version: string, at: number }

-- The baseline a probe of omp `bin` at `now` takes instead of running its own
-- empty folder, or nil: then it runs one.
function Probe.shared_baseline(last: Baseline?, bin: string, now: number): Baseline?
	if last == nil or last.bin ~= bin or now < last.at or now - last.at >= Probe.BASELINE_S * 1000 then
		return nil
	end
	return last
end

-- After a probe's `state` run that printed `version`: the baseline to keep
-- for the next probes, and whether this folder must be probed again.
-- `shared`: the baseline the run took instead of its own empty folder; its
-- count goes into `parsed`, unless omp changed since it was taken: then none
-- is kept and the folder is probed again with an empty folder of its own; a
-- failed run keeps it. A run with its own empty folder keeps that count, with
-- a version only, so that a change of omp shows.
function Probe.settle_baseline(parsed: Parsed?, version: string?, shared: Baseline?, bin: string, now: number): (Baseline?, boolean)
	if shared ~= nil then
		if parsed == nil then
			return shared, false
		elseif version ~= shared.version then
			return nil, true
		end
		parsed.baseline = shared.tokens
		return shared, false
	end
	if parsed ~= nil and parsed.baseline ~= nil and version ~= nil then
		return { tokens = parsed.baseline :: number, bin = bin, version = version :: string, at = now }, false
	end
	return nil, false
end

-- parse -------------------------------------------------------------------------

-- The first `<tag>`…`</tag>` section of `text` that begins a line (the main
-- prompt mentions the tag in a sentence too): its first and last byte.
local function section(text: string, tag: string): (number?, number?)
	local open = "<" .. tag .. ">"
	local from: number? = nil
	if string.sub(text, 1, #open) == open then
		from = 1
	else
		local at = string.find(text, "\n" .. open, 1, true)
		if at ~= nil then
			from = at + 1
		end
	end
	if from == nil then
		return nil, nil
	end
	local close = string.find(text, "</" .. tag .. ">", from, true)
	if close == nil then
		return nil, nil
	end
	return from, close + #tag + 2
end

-- The `<file path="…">…</file>` entries inside a block's `<project-context>`:
-- `{ path, first, last }` byte spans.
local function file_spans(block: string): { { path: string, first: number, last: number } }
	local out = {}
	local from, to = section(block, "project-context")
	if from == nil or to == nil then
		return out
	end
	local at = from
	while true do
		local first = string.find(block, '<file path="', at, true)
		if first == nil or first > to then
			break
		end
		local path_end = string.find(block, '">', first + 12, true)
		if path_end == nil then
			break
		end
		local close = string.find(block, "</file>", path_end, true)
		if close == nil then
			break
		end
		table.insert(out, { path = string.sub(block, first + 12, path_end - 1), first = first, last = close + 6 })
		at = close + 7
	end
	return out
end

-- Splits `total` over `weights` in proportion (each weight is a character
-- count); the pieces are whole numbers that add up to `total` exactly.
local function split(total: number, weights: { number }): { number }
	local sum = 0
	for _, w in weights do
		sum += w
	end
	local out: { number } = {}
	if sum <= 0 then
		for i = 1, #weights do
			out[i] = 0
		end
		return out
	end
	local given = 0
	local largest, at = -1, 1
	for i, w in weights do
		local part = math.floor(total * w / sum)
		out[i] = part
		given += part
		if w > largest then
			largest, at = w, i
		end
	end
	-- The rounding left over goes to the biggest piece.
	out[at] += total - given
	return out
end

local function number_of(value: any): number?
	return if type(value) == "number" and value == value then value else nil
end

-- The first answer to a `get_state` call (id "1") in `text`, or nil.
local function answer(text: string, json: Json): any
	for line in string.gmatch(text, "[^\n]+") do
		if string.find(line, '"response"', 1, true) ~= nil and string.sub(line, 1, 1) == "{" then
			local ok, decoded = pcall(json.decode, line)
			if ok and type(decoded) == "table" and decoded.type == "response" and decoded.id == "1" then
				return decoded
			end
		end
	end
	return nil
end

-- The token count of the baseline answer (tools/probe.sh "@@ baseline"), or
-- nil when that call gave none.
local function baseline_of(text: string, json: Json): number?
	local response: any = answer(text, json)
	if type(response) ~= "table" or response.success == false or type(response.data) ~= "table" then
		return nil
	end
	local usage: any = response.data.contextUsage
	local tokens = if type(usage) == "table" then number_of(usage.tokens) else nil
	return if tokens ~= nil then math.floor(tokens + 0.5) else nil
end

-- Reads the output of `omp --mode rpc` for one `get_state` call (id "1"), and
-- the baseline call that tools/probe.sh prints after a "@@ baseline" line.
-- Returns the facts, or nil and why not. `cwd` names the files in the largest list.
function Probe.parse(stdout: string, json: Json, cwd: string): (Parsed?, string?)
	local baseline: number? = nil
	local mark = string.find(stdout, "\n@@ baseline\n", 1, true)
	if mark ~= nil then
		baseline = baseline_of(string.sub(stdout, mark + 13), json)
		stdout = string.sub(stdout, 1, mark)
	end
	local response: any = answer(stdout, json)
	if response == nil then
		return nil, "omp did not answer get_state"
	end
	if response.success == false then
		local why = response.error
		return nil, "omp refused get_state: " .. (if type(why) == "string" then why else "no reason given")
	end
	local data = response.data
	if type(data) ~= "table" then
		return nil, "omp's get_state answer has no data"
	end
	local blocks: { string } = {}
	if type(data.systemPrompt) == "string" then
		blocks = { data.systemPrompt }
	elseif type(data.systemPrompt) == "table" then
		for _, block in data.systemPrompt do
			if type(block) == "string" then
				table.insert(blocks, block)
			end
		end
	end
	if #blocks == 0 then
		return nil, "omp's get_state answer has no system prompt"
	end

	-- The characters of each part and of each single item.
	local chars = { main = 0, skills = 0, tools = 0, files = 0, other = 0 }
	local tool_chars: { { name: string, chars: number } } = {}
	local file_chars: { { path: string, chars: number } } = {}
	for i, block in blocks do
		local size = #block
		local files_here = file_spans(block)
		for _, span in files_here do
			local n = span.last - span.first + 1
			size -= n
			chars.files += n
			table.insert(file_chars, { path = span.path, chars = n })
		end
		if i == 1 then
			local first, last = section(block, "skills")
			if first ~= nil and last ~= nil then
				local n = last - first + 1
				chars.skills += n
				size -= n
			end
			chars.main += size
		else
			chars.other += size
		end
	end
	if type(data.dumpTools) == "table" then
		for _, tool in data.dumpTools do
			if type(tool) == "table" then
				local ok, text = pcall(json.encode, tool)
				local n = if ok then #text else 0
				chars.tools += n
				table.insert(tool_chars, { name = if type(tool.name) == "string" then tool.name else "?", chars = n })
			end
		end
	end

	local weights: { number } = {}
	local sum = 0
	for i, id in PART_ORDER do
		weights[i] = (chars :: any)[id]
		sum += weights[i]
	end
	local usage: any = data.contextUsage
	local total = if type(usage) == "table" then number_of(usage.tokens) else nil
	-- No count from omp: about four characters a token.
	local counted = if total ~= nil then math.floor(total + 0.5) else math.floor(sum / 4 + 0.5)
	local pieces = split(counted, weights)
	local parts: { Part } = {}
	for i, id in PART_ORDER do
		if weights[i] > 0 then
			table.insert(parts, { id = id, label = PART_LABELS[id], tokens = pieces[i] })
		end
	end

	-- One item's tokens: its share of the characters of the whole start.
	local function tokens_of(n: number): number
		return if sum > 0 then math.floor(counted * n / sum + 0.5) else 0
	end
	local items: { [string]: number } = {}
	local largest: { Largest } = {}
	local loaded: { string } = {}
	local tokens: { [string]: number } = {}
	for _, tool in tool_chars do
		local t = tokens_of(tool.chars)
		items["t:" .. tool.name] = t
		table.insert(largest, { name = tool.name, kind = "tool", tokens = t })
	end
	for _, file in file_chars do
		local t = tokens_of(file.chars)
		if tokens[file.path] == nil then
			table.insert(loaded, file.path)
		end
		tokens[file.path] = (tokens[file.path] or 0) + t
		items["f:" .. file.path] = tokens[file.path]
	end
	for _, file in loaded do
		table.insert(largest, { name = Probe.short(file, cwd), kind = "file", tokens = tokens[file] })
	end
	for _, id in { "main", "skills", "other" } do
		items[id] = tokens_of((chars :: any)[id])
	end
	if chars.skills > 0 then
		table.insert(largest, { name = "skill list", kind = "skills", tokens = items.skills })
	end
	table.sort(largest, function(a: Largest, b: Largest): boolean
		if a.tokens ~= b.tokens then
			return a.tokens > b.tokens
		end
		return a.name < b.name
	end)
	while #largest > Probe.LARGEST do
		table.remove(largest)
	end

	local model: string? = nil
	if type(data.model) == "table" and type(data.model.id) == "string" then
		model = data.model.id
	elseif type(data.model) == "string" then
		model = data.model
	end
	return {
		model = model,
		window = if type(usage) == "table" then number_of(usage.contextWindow) else nil,
		total = counted,
		baseline = baseline,
		parts = parts,
		largest = largest,
		loaded = loaded,
		tokens = tokens,
		items = items,
	}, nil
end

-- Which of the context file names exist in the folder and did not load.
-- `by` is the file of the same folder that did load, if any.
function Probe.shadowed(cwd: string, loaded: { string }, exists: (string) -> boolean): { Shadowed }
	local is_loaded: { [string]: boolean } = {}
	for _, path in loaded do
		is_loaded[Probe.canon(path)] = true
	end
	local winner: string? = nil
	for _, name in Probe.NAMES do
		if is_loaded[Probe.canon(cwd .. "/" .. name)] then
			winner = cwd .. "/" .. name
			break
		end
	end
	local out: { Shadowed } = {}
	for _, name in Probe.NAMES do
		local path = cwd .. "/" .. name
		if not is_loaded[Probe.canon(path)] and exists(path) then
			table.insert(out, { path = path, by = winner })
		end
	end
	return out
end

-- history ----------------------------------------------------------------------

function Probe.snapshot(parsed: Parsed, at: number, omp: string?): Snapshot
	return { at = at, omp = omp, model = parsed.model, total = parsed.total, items = copy(parsed.items) }
end

-- The history with `snap` added at the end, kept to the last HISTORY ones; the
-- same history, and false, when `snap` says what the newest one says.
function Probe.record(history: { Snapshot }, snap: Snapshot): ({ Snapshot }, boolean)
	local last = history[#history]
	if
		last ~= nil
		and last.omp == snap.omp
		and last.model == snap.model
		and last.total == snap.total
		and equal(last.items, snap.items)
	then
		return history, false
	end
	local out: { Snapshot } = {}
	for _, old in history do
		table.insert(out, old)
	end
	table.insert(out, snap)
	while #out > Probe.HISTORY do
		table.remove(out, 1)
	end
	return out, true
end

-- The words for one item that changed between two probes.
local function change_text(key: string, before: number?, after: number?, cwd: string): string
	local kind, name = string.match(key, "^(%a):(.*)$")
	if kind == "t" then
		return "tool " .. (name :: string) .. (if before == nil then " added" elseif after == nil then " removed" elseif after > before then " grew" else " shrank")
	elseif kind == "f" then
		local short = Probe.short(name :: string, cwd)
		return short .. (if before == nil then " now loads" elseif after == nil then " no longer loads" elseif after > before then " grew" else " shrank")
	end
	local label = if key == "skills" then "skill list" elseif key == "main" then "main prompt" else "other prompt blocks"
	return label .. (if (after or 0) > (before or 0) then " grew" else " shrank")
end

-- What changed between consecutive snapshots, newest first, at most CHANGES
-- rows: an omp version change, an item that came or went, an item that moved
-- by CHANGE_MIN tokens or more. Each row has the signed token change and the
-- `at` of the later snapshot. The omp row carries what the item rows do not
-- explain, so a snapshot's rows add up to its change in total.
function Probe.changes(history: { Snapshot }, cwd: string): { Change }
	local out: { Change } = {}
	for i = #history, 2, -1 do
		local before, after = history[i - 1], history[i]
		local rows: { Change } = {}
		local keys: { [string]: boolean } = {}
		for key in before.items do
			keys[key] = true
		end
		for key in after.items do
			keys[key] = true
		end
		local explained = 0
		for key in keys do
			local was, now = before.items[key], after.items[key]
			local delta = (now or 0) - (was or 0)
			local per_item = string.sub(key, 1, 2) == "t:" or string.sub(key, 1, 2) == "f:"
			-- A tool or file that came or went always counts; any item counts when it moved enough.
			local counts = (per_item and (was == nil or now == nil)) or math.abs(delta) >= Probe.CHANGE_MIN
			if counts then
				explained += delta
				table.insert(rows, { at = after.at, text = change_text(key, was, now, cwd), tokens = delta })
			end
		end
		table.sort(rows, function(a: Change, b: Change): boolean
			if math.abs(a.tokens) ~= math.abs(b.tokens) then
				return math.abs(a.tokens) > math.abs(b.tokens)
			end
			return a.text < b.text
		end)
		if before.omp ~= nil and after.omp ~= nil and before.omp ~= after.omp then
			table.insert(rows, 1, {
				at = after.at,
				text = "omp " .. before.omp .. " → " .. after.omp,
				tokens = (after.total - before.total) - explained,
			})
		end
		for _, row in rows do
			if #out >= Probe.CHANGES then
				return out
			end
			table.insert(out, row)
		end
	end
	return out
end

-- worktrees --------------------------------------------------------------------

export type Leftover = Orphan & { how: ("clone" | "worktree" | "prunable" | "ovnfs")? }
type OmpWorktree = { path: string, kind: string, parentRepo: string?, reason: string? }

-- Keep live mounts and task folders too: a stale Git record may name one.
function Probe.omp_worktrees(text: string, json: Json): { OmpWorktree }?
	if not string.match(text, "^%s*%[") then
		return nil
	end
	local out: { OmpWorktree } = {}
	local ok, decoded = pcall(json.decode, text)
	if not ok or type(decoded) ~= "table" then
		return nil
	end
	for _, entry in decoded do
		if type(entry) ~= "table" or type(entry.path) ~= "string" or type(entry.kind) ~= "string" then
			return nil
		end
		if entry.kind == "ovnfs" or entry.kind == "task-isolation" or type(entry.orphanReason) == "string" then
			table.insert(out, {
				path = entry.path,
				kind = entry.kind,
				parentRepo = if type(entry.parentRepo) == "string" then entry.parentRepo else nil,
				reason = if type(entry.orphanReason) == "string" then entry.orphanReason else nil,
			})
		end
	end
	return out
end

-- `git worktree list --porcelain`: blocks of `worktree <path>`, `HEAD …`,
-- `branch …`, and `prunable <why>` for an entry whose folder is gone.
function Probe.porcelain(text: string): { { path: string, prunable: string? } }
	local out: { { path: string, prunable: string? } } = {}
	local current: { path: string, prunable: string? }? = nil
	for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
		local path = string.match(line, "^worktree (.+)$")
		if path ~= nil then
			current = { path = path, prunable = nil }
			table.insert(out, current :: any)
		elseif current ~= nil then
			local why = string.match(line, "^prunable ?(.*)$")
			if why ~= nil then
				current.prunable = if why == "" then "its folder is gone" else why
			end
		end
	end
	return out
end

export type Identity = { common: string?, origin: string?, backend: string? }

-- One checkout of `ovnfs ls --json`. `stale`: ovnfs's mark that its folder
-- holds everything the checkout has; ovnfs removes it a day later itself.
-- (`dirty` does not say that: a checkout with a commit its folder lacks can
-- have `dirty` false, probed 2026-12-20 on ovnfs 0.13.2.)
export type OvnfsCheckout = { name: string, id: string, path: string, source: string, session: string?, touched: string, stale: boolean }
-- The ovnfs part of a worktree look: every checkout ovnfs listed (none may
-- become another kind of leftover) and the ones judged leftovers.
export type Ovnfs = { listed: { OvnfsCheckout }, rows: { Leftover } }

-- The paths of a checkout's changes that a leftover keeps for the page.
Probe.CHECKOUT_FILES = 8

-- The folders Git lists for the repo; `current`: without prunable records
-- (a folder whose worktree is gone, which another repo may use now).
local function linked_paths(porcelain: { { path: string, prunable: string? } }, current: boolean): { [string]: boolean }
	local linked: { [string]: boolean } = {}
	for _, entry in porcelain do
		if not current or entry.prunable == nil then
			linked[Probe.canon(entry.path)] = true
		end
	end
	return linked
end

-- Whether a mount opened on `source` belongs to the project `cwd`: the same
-- folder or a linked worktree of its repo; `above` also a folder above the
-- project when it has no Git metadata (omp's mounts whose source lost its .git).
local function of_project(cwd: string, repo: Identity, linked: { [string]: boolean }, source: string?, above: boolean): boolean
	if source == nil or source == "" then
		return false
	end
	local project = Probe.canon(cwd)
	local canon = Probe.canon(source)
	local no_git = repo.common == nil and repo.origin == nil
	local under_source = above and no_git and (canon == "/" or string.sub(project, 1, #canon + 1) == canon .. "/")
	return canon == project or linked[canon] == true or under_source
end

-- `ovnfs ls --json`: nil when it is not that list (the look then failed).
function Probe.ovnfs_checkouts(text: string, json: Json): { OvnfsCheckout }?
	local ok, decoded = pcall(json.decode, text)
	if not ok or type(decoded) ~= "table" or type(decoded.checkouts) ~= "table" then
		return nil
	end
	local out: { OvnfsCheckout } = {}
	for _, entry in decoded.checkouts do
		if type(entry) ~= "table" then
			return nil
		end
		for _, field in { "name", "id", "path", "source", "touched" } do
			if type(entry[field]) ~= "string" or entry[field] == "" then
				return nil
			end
		end
		table.insert(out, {
			name = entry.name,
			id = entry.id,
			path = entry.path,
			source = entry.source,
			session = if type(entry.session) == "string" and entry.session ~= "" then entry.session else nil,
			touched = entry.touched,
			stale = type(entry.stale) == "string" and entry.stale ~= "",
		})
	end
	return out
end

-- The project's checkouts that may be leftovers: ovnfs has not marked them
-- stale (their folder lacks some of their work), and no live pane runs the
-- session that opened them (or none is recorded). `live`: the pane sessions.
-- A subagent's session is ruled out later (Probe.ovnfs_leftovers).
function Probe.ovnfs_candidates(cwd: string, repo: Identity, porcelain: { { path: string, prunable: string? } }, listed: { OvnfsCheckout }, live: { [string]: boolean }): { OvnfsCheckout }
	local linked = linked_paths(porcelain, true)
	local out: { OvnfsCheckout } = {}
	for _, entry in listed do
		if not entry.stale and of_project(cwd, repo, linked, entry.source, false) and (entry.session == nil or not live[entry.session]) then
			table.insert(out, entry)
		end
	end
	return out
end

-- The output of tools/probe.sh checkouts: the subagent sessions found under
-- the live sessions' folders, and each checkout's changed paths. Its third
-- result: why the session folders could not all be read ("@@ agents-failed");
-- then no subagent is known not to run a checkout.
function Probe.read_checkouts(stdout: string): ({ [string]: boolean }, { [string]: { files: { string }, why: string? } }, string?)
	local agents: { [string]: boolean } = {}
	local files: { [string]: { files: { string }, why: string? } } = {}
	local unread: string? = nil
	local into: { string }? = nil
	for line in string.gmatch(stdout, "[^\n]+") do
		local agent = string.match(line, "^@@ agent (%S+)$")
		local name = string.match(line, "^@@ files (%S+)$")
		local failed, why = string.match(line, "^@@ files%-failed (%S+) ?(.*)$")
		local agents_failed = string.match(line, "^@@ agents%-failed ?(.*)$")
		if agents_failed ~= nil then
			unread = if agents_failed ~= "" then agents_failed else "a session folder could not be read"
			into = nil
		elseif agent ~= nil then
			agents[agent] = true
			into = nil
		elseif name ~= nil then
			local row = { files = {} }
			files[name] = row
			into = row.files
		elseif failed ~= nil then
			files[failed] = { files = {}, why = if why ~= nil and why ~= "" then why else "ovnfs diff failed" }
			into = nil
		elseif string.sub(line, 1, 3) == "@@ " then
			into = nil
		elseif into ~= nil then
			table.insert(into, line)
		end
	end
	return agents, files, unread
end

-- The leftovers among the candidates: those whose session no live subagent
-- runs either. Each keeps what its removal needs and what it loses.
function Probe.ovnfs_leftovers(candidates: { OvnfsCheckout }, agents: { [string]: boolean }, files: { [string]: { files: { string }, why: string? } }): { Leftover }
	local out: { Leftover } = {}
	for _, entry in candidates do
		if entry.session ~= nil and agents[entry.session] then
			continue
		end
		local listed = files[entry.name]
		local all = if listed ~= nil then listed.files else {}
		local kept = table.move(all, 1, math.min(#all, Probe.CHECKOUT_FILES), 1, {})
		table.insert(out, {
			path = entry.path,
			kind = "ovnfs-checkout",
			parentRepo = entry.source,
			how = "ovnfs",
			reason = (if entry.session ~= nil then "No pane runs the omp session that opened it" else "No omp session is recorded for it")
				.. ", and its folder lacks some of its work",
			checkout = {
				name = entry.name,
				id = entry.id,
				touched = entry.touched,
				session = entry.session,
				files = kept,
				more = #all - #kept,
				files_why = if listed == nil then "ovnfs diff did not run" else listed.why,
			},
		})
	end
	return out
end

-- What the page sends back with a removal: the checkout it showed.
function Probe.stamp(checkout: Checkout): string
	return checkout.id .. "@" .. checkout.touched
end

-- What a removal of this leftover must have shown: its ovnfs checkout, or its
-- ignored files. Nil: nothing to show.
local IGNORED = "ignored:"
function Probe.shown(entry: Orphan): string?
	if entry.checkout ~= nil then
		return Probe.stamp(entry.checkout)
	end
	local ignored = entry.ignored
	return if ignored ~= nil then IGNORED .. (if ignored.why == nil then ignored.digest or "" else "unread") else nil
end

-- The arguments of tools/probe.sh ignored: each Git leftover with a folder,
-- `first` (the one a removal is for) before the others.
function Probe.ignored_args(list: { Leftover }, first: string?): { string }
	local out: { string } = {}
	for _, entry in list do
		if entry.how == "worktree" or entry.how == "clone" then
			local at = if entry.path == first then 1 else #out + 1
			table.insert(out, at, entry.path)
			table.insert(out, at, entry.how :: string)
		end
	end
	return out
end

-- Puts the output of tools/probe.sh ignored on its leftovers. `why`: it did
-- not run. A leftover it does not answer for was not read either.
function Probe.read_ignored(list: { Leftover }, stdout: string, why: string?)
	local found: { [string]: Ignored | false } = {}
	for line in string.gmatch(stdout, "[^\n]+") do
		local path, count, digest, names = string.match(line, "^@@ ignored ([^\t]+)\t(%d+)\t(%x+)\t?(.*)$")
		local failed, cause = string.match(line, "^@@ ignored%-failed ([^\t]+)\t(.*)$")
		if path ~= nil then
			local files: { string } = {}
			for name in string.gmatch(names :: string, "[^\t]+") do
				table.insert(files, name)
			end
			local n = tonumber(count) or 0
			found[path] = if n > 0 then { files = files, more = math.max(0, n - #files), digest = digest } else false
		elseif failed ~= nil then
			found[failed] = { files = {}, more = 0, why = cause }
		end
	end
	for _, entry in list do
		if entry.how == "worktree" or entry.how == "clone" then
			local got = found[entry.path]
			entry.ignored = if got == nil then { files = {}, more = 0, why = why or "no answer" } elseif got == false then nil else got
		end
	end
end

-- Git-linked folders share the repo's common dir; full clones share its origin.
-- An ovnfs checkout belongs to its recorded source, not to the mount's Git origin.
-- `ovnfs`: what ovnfs listed. Its list wins over omp's for the same mount, and
-- no listed mount becomes a Git removal.
function Probe.orphans(cwd: string, repo: Identity, from_omp: { OmpWorktree }, porcelain: { { path: string, prunable: string? } }, found: { [string]: Identity }, ovnfs: Ovnfs?): { Leftover }
	local out: { Leftover } = {}
	local seen: { [string]: boolean } = {}
	local linked = linked_paths(porcelain, false)
	if ovnfs ~= nil then
		for _, entry in ovnfs.listed do
			seen[Probe.canon(entry.path)] = true
		end
		for _, row in ovnfs.rows do
			table.insert(out, row)
		end
	end
	for _, entry in from_omp do
		if entry.kind == "ovnfs" then
			local path = Probe.canon(entry.path)
			if not seen[path] and entry.reason ~= nil and of_project(cwd, repo, linked, entry.parentRepo, true) then
				table.insert(out, { path = entry.path, reason = entry.reason, kind = entry.kind, parentRepo = entry.parentRepo })
			end
			-- Even an unrelated or live mount must never become a Git removal.
			seen[path] = true
		elseif entry.reason == nil then
			seen[Probe.canon(entry.path)] = true
		end
	end
	for _, entry in from_omp do
		local who = found[entry.path]
		local path = Probe.canon(entry.path)
		if entry.reason ~= nil and who ~= nil and not seen[path] then
			local same_common = repo.common ~= nil and repo.common ~= "" and who.common == repo.common
			local same_origin = repo.origin ~= nil and repo.origin ~= "" and who.origin == repo.origin
			if same_common or same_origin or (who.backend ~= nil and linked[path]) then
				seen[path] = true
				local row: Leftover = { path = entry.path, reason = entry.reason, kind = entry.kind, parentRepo = entry.parentRepo, backend = who.backend }
				if who.backend == nil then
					row.how = if linked[path] then "worktree" else "clone"
				end
				table.insert(out, row)
			end
		end
	end
	for _, entry in porcelain do
		local path = Probe.canon(entry.path)
		if entry.prunable ~= nil and not seen[path] then
			seen[path] = true
			local who = found[entry.path]
			local row: Leftover = { path = entry.path, reason = "git can prune it: " .. entry.prunable, backend = if who ~= nil then who.backend else nil }
			if row.backend == nil then
				row.how = "prunable"
			end
			table.insert(out, row)
		end
	end
	table.sort(out, function(a: Leftover, b: Leftover): boolean
		return a.path < b.path
	end)
	return out
end

-- The page needs the backend, but never chooses the shell removal method.
function Probe.public_orphans(list: { Leftover }): { Orphan }
	local out: { Orphan } = {}
	for _, entry in list do
		table.insert(out, { path = entry.path, reason = entry.reason, kind = entry.kind, parentRepo = entry.parentRepo, backend = entry.backend, checkout = entry.checkout, ignored = entry.ignored })
	end
	return out
end

-- omp names ovnfs directly for a session checkout and in a sidecar for an isolated task.
function Probe.managed_by(entry: Orphan): string?
	return if entry.kind == "ovnfs" then "ovnfs" else entry.backend
end

-- Resolve the path against the host's fresh scan, not the page's older result.
-- An ovnfs checkout also needs the page's `stamp` (Probe.stamp) to match the
-- fresh look: a checkout that changed since the page showed it stays. So does
-- a Git leftover whose ignored files the page did not show (Probe.shown). Its
-- third result: the name, id and touched time for tools/probe.sh.
function Probe.removal(list: { Leftover }, path: string, stamp: string?): (string?, string?, { string }?)
	for _, entry in list do
		if entry.path == path then
			if entry.how == nil then
				return nil, (Probe.managed_by(entry) or "omp") .. " manages this worktree; Simul cannot remove it"
			end
			local checkout = entry.checkout
			-- A request the page made for an ovnfs checkout never removes
			-- anything else at that path (a Git record the fresh look found).
			if stamp ~= nil and entry.how ~= "ovnfs" and string.sub(stamp, 1, #IGNORED) ~= IGNORED then
				return nil, (string.match(path, "([^/]+)/*$") or path) .. " is not the ovnfs checkout the page showed; look at it again"
			end
			if entry.how == "ovnfs" then
				if checkout == nil or stamp ~= Probe.stamp(checkout) then
					local name = if checkout ~= nil then checkout.name else (string.match(path, "([^/]+)/*$") or path)
					return nil, name .. " changed since the page showed it; look at it again"
				end
				return "ovnfs", nil, { checkout.name, checkout.id, checkout.touched }
			end
			if stamp ~= Probe.shown(entry) then
				return nil, (string.match(path, "([^/]+)/*$") or path) .. " has other files that Git ignores than the page showed; look at it again"
			end
			return entry.how, nil
		end
	end
	local name = string.match(path, "([^/]+)/*$") or path
	return nil, name .. " is not a leftover of this repo any more"
end

local function identity(common: string, origin: string): Identity
	local who: Identity = {}
	if common ~= "" then
		who.common = common
	end
	if origin ~= "" then
		who.origin = origin
	end
	return who
end

-- What the worktree look says of ovnfs: its list's JSON, or why there is none
-- (`why` nil and `text` nil: ovnfs is not installed).
export type OvnfsAnswer = { text: string?, why: string? }

-- The output of tools/probe.sh worktrees: "@@ repo <common>\t<origin>",
-- "@@ porcelain" then git's lines, "@@ omp" then omp's JSON, then "@@ ovnfs"
-- and its JSON, "@@ ovnfs-missing" or "@@ ovnfs-failed <why>".
function Probe.read_worktrees(stdout: string): (Identity, string, string, OvnfsAnswer)
	local repo: Identity = { common = nil, origin = nil }
	local porcelain: { string } = {}
	local omp: { string } = {}
	local ovnfs: { string }? = nil
	local answer: OvnfsAnswer = {}
	local into: { string }? = nil
	for line in string.gmatch(stdout, "([^\n]*)\n?") do
		local common, origin = string.match(line, "^@@ repo ([^\t]*)\t?(.*)$")
		local failed = string.match(line, "^@@ ovnfs%-failed ?(.*)$")
		if common ~= nil then
			repo = identity(common, origin :: string)
			into = nil
		elseif line == "@@ porcelain" then
			into = porcelain
		elseif line == "@@ omp" then
			into = omp
		elseif line == "@@ ovnfs" then
			ovnfs = {}
			into = ovnfs
		elseif line == "@@ ovnfs-missing" then
			into = nil
		elseif failed ~= nil then
			answer.why = if failed ~= "" then failed else "ovnfs failed"
			into = nil
		elseif into ~= nil then
			table.insert(into, line)
		end
	end
	if ovnfs ~= nil then
		answer.text = table.concat(ovnfs, "\n")
	end
	return repo, table.concat(porcelain, "\n"), table.concat(omp, "\n"), answer
end

-- The output of tools/probe.sh owners: "@@ <path>\t<backend>\t<common>\t<origin>" each.
function Probe.read_owners(stdout: string): { [string]: Identity }
	local out: { [string]: Identity } = {}
	for line in string.gmatch(stdout, "[^\n]+") do
		local path, backend, common, origin = string.match(line, "^@@ ([^\t]+)\t([^\t]*)\t([^\t]*)\t(.*)$")
		if path ~= nil then
			local who = identity(common :: string, origin :: string)
			who.backend = if backend ~= "" then backend else nil
			out[path] = who
		end
	end
	return out
end

-- The output of tools/probe.sh remove: "@@ ok" with an optional consequence,
-- or "@@ refused <cause>". A plain success leaves no note.
function Probe.read_removal(stdout: string, stderr: string, name: string): string?
	local verdict, text = string.match(stdout, "@@ (%a+) ?([^\n]*)")
	if verdict == "ok" then
		return if text ~= nil and text ~= "" then text else nil
	elseif verdict == "refused" then
		return text :: string
	end
	local first = string.match(stderr, "[^\n]+")
	return "removing " .. name .. " failed" .. (if first ~= nil then ": " .. first else "")
end

-- publish ----------------------------------------------------------------------

-- The `Probe` for kv `probes_v1`. `fresh` holds what this attempt found; a
-- failed attempt keeps `before`'s numbers (and says it failed).
function Probe.make(at: number, omp: string?, fresh: { parsed: Parsed?, error: string?, shadowed: { Shadowed }?, changes: { Change }?, orphans: { Orphan }?, ovnfs_error: string?, config_here: boolean? }, before: ProbeValue?): ProbeValue
	local out: ProbeValue
	if fresh.parsed ~= nil then
		local parsed = fresh.parsed
		out = {
			at = at,
			ok = true,
			omp = omp,
			model = parsed.model,
			window = parsed.window,
			total = parsed.total,
			baseline = parsed.baseline,
			config_here = fresh.config_here,
			parts = parsed.parts,
			largest = parsed.largest,
			files = { loaded = parsed.loaded, shadowed = fresh.shadowed or {}, tokens = parsed.tokens },
			changes = fresh.changes or {},
		}
	else
		out = if before ~= nil then copy(before) else { at = at, ok = false }
		out.at, out.ok, out.error = at, false, fresh.error or "omp could not read this folder"
		out.busy, out.note = nil, nil
		if omp ~= nil then
			out.omp = omp
		end
	end
	if fresh.orphans ~= nil then
		out.orphans = fresh.orphans
		out.ovnfs_error = fresh.ovnfs_error
	elseif before ~= nil and out.orphans == nil then
		out.orphans = before.orphans
		out.ovnfs_error = before.ovnfs_error
	end
	return out
end

return Probe
