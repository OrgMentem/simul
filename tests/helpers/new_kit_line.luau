--!nonstrict
-- The Kit line of the New agent form (lib/new_kit.luau) for one made-up home of spheres/test/new-kit-home.ts.
-- Prints a JSON list: what the line says for each kind of inventory with each choice of bundles, then what the
-- start tells Kit after some taps.
local Fake = require("./fake_ui")
require("../../lib/ui").use(Fake.ui)
local Json = require("./json")
local J = require("../../lib/ojson")
local NewKit = require("../../lib/new_kit")
local View = require("../../lib/v_new_kit")
local Editor = require("../../lib/spheres_editor")
local Store = require("../../lib/spheres_file")
local Kit = require("../../lib/kit_state")
-- The line then has the whole number.
require("../../lib/kit_model").tokens = tostring

local case = Json.decode((...))
local function plain(path) return (string.gsub(path, "^/private/", "/")) end
local there = {}
for _, path in case.there do there[plain(path)] = true end
Editor.use({
	getenv = function(name) return ({ HOME = case.home, XDG_CONFIG_HOME = case.home .. "/.config" })[name] end,
	fs = {
		exists = function(path) return there[plain(path)] == true end,
		read = function(path) return if string.sub(path, -13) == "/spheres.json" then case.policy else case.texts[path] end,
		list = function() return {} end, write = function() end, mkdir = function() end, remove = function() end,
	},
	run = function(argv, _opts, done) if argv[3] == "--resolve" then done({ status = 0, stdout = argv[4] .. "\nfile\n" }) end end,
	now = function() return 1 end, plugin_dir = "/plugin",
})

-- A fresh form on the project's message, with an inventory of its own.
local function form(kind)
	Store.reset()
	local reply = Json.decode(case.reply)
	for _, col in reply.columns do
		if kind == "checked" and col.estimated then
			col.checked, col.estimated = true, false
			-- Kit's estimate does not know the user's lists of servers, and omp does.
			for at, cell in col.cells do
				if reply.items[tonumber(at)].switchedOff then cell.state = "closed" end
			end
		end
		if kind == "stale" then col.stale = true end
		if kind == "none" then col.checked, col.estimated, col.cells = false, false, {} end
	end
	Kit.snapshot = function() return reply end
	local sheet = { kind = "new", step = 2, options = {}, form = { cwd = case.project, prompt = { text = "", cursor = 0 },
		fresh = { kind = "project", name = "fresh", cwd = case.project, git = case.git } } }
	local ui = { view = "agents", drafts = {}, sheet = sheet }
	return { ui = ui, settings = {}, list = { agents = {}, places = {}, facts = { outdated = 0 } }, now = 1 }, sheet, { ui = ui }
end

local function strings(list)
	local out = {}
	for _, text in list or {} do table.insert(out, plain(text)) end
	return J.arr(out)
end

local said = {}
local function say(kind, facts, change)
	local count, detail, offers, names = { skills = 0, servers = 0, tokens = 0 }, facts.detail or "", {}, {}
	for part in string.gmatch(detail .. " · ", "(.-) · ") do
		local skills, tokens, more = string.match(part, "(%d+) skills?$"), string.match(part, "^(%d+)%+?$"), string.match(part, "^%+(%d+)$")
		if skills then count.skills = tonumber(skills)
		elseif tokens then count.tokens = tonumber(tokens)
		elseif more then count.servers += tonumber(more)
		elseif part ~= "" then
			count.servers += 1
			table.insert(names, part)
		end
	end
	for _, offer in facts.offers do table.insert(offers, offer.path) end
	local line = J.obj()
	J.set(line, "kind", kind)
	for key, n in count do J.set(line, key, J.num(n)) end
	J.set(line, "names", strings(names))
	J.set(line, "unsure", string.find(detail, "up to", 1, true) ~= nil)
	J.set(line, "offers", strings(offers))
	J.set(line, "use", strings(change and change.use))
	J.set(line, "stop", strings(change and change.stop))
	table.insert(said, line)
end

local function tap(ctx, sheet, roster, path)
	NewKit.act(roster, "new-bundle", path, nil, function() end)
	return NewKit.facts(ctx, sheet)
end

for _, kind in { "estimate", "checked", "stale", "none" } do
	for _, choice in case.choices do
		local ctx, sheet, roster = form(kind)
		local facts = NewKit.facts(ctx, sheet)
		if not facts then continue end
		local on = {}
		for _, path in choice do on[plain(path)] = true end
		for _, offer in facts.offers do
			if facts.on[offer.path] ~= (on[plain(offer.path)] == true) then facts = tap(ctx, sheet, roster, offer.path) end
		end
		say(kind, facts)
	end
end

local ctx, sheet, roster = form("estimate")
local facts = NewKit.facts(ctx, sheet)
if facts then
	for _, offer in facts.offers do
		if table.find(case.taps, plain(offer.path)) then facts = tap(ctx, sheet, roster, offer.path) end
	end
	View.line(ctx, sheet, false, function() return "" end)
	local change, why = NewKit.chosen(ctx, sheet)
	assert(not why, why)
	say("start", facts, change)
end
print(J.encode(J.arr(said)))
