--!nonstrict
-- Run with: luau tests/domains.test.luau
-- The agent-domains contract (lib/domains.luau, lib/ojson.luau): every case
-- of the vendored fixtures which.json, registry.json and seed.json
-- (tests/fixtures/agent-domains, commit in CONTRACT_COMMIT), then the
-- editor's own changes: unknown keys kept, the rename mark, the pattern sync.
local J = require("../lib/ojson")
local D = require("../lib/domains")
local F = require("./fixtures/agent-domains/fixtures")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function plain(v: any): any
	if type(v) ~= "table" or v == J.null then
		return if v == J.null then "null" else v
	elseif v.t == "n" then
		return tonumber(v.raw)
	elseif v.t == "a" then
		local out = {}
		for _, item in v.items do
			table.insert(out, plain(item))
		end
		return out
	end
	local out = {}
	for _, k in v.keys do
		out[k] = plain(v.map[k])
	end
	return out
end

local function list_text(list: { string }): string
	return "[" .. table.concat(list, ",") .. "]"
end

local function same_list(a: { string }, b: any): boolean
	return list_text(a) == list_text(plain(b))
end

-- ojson: order, null, empty containers and number text round-trip.
do
	local text = '{\n  "b": 1.50,\n  "a": null,\n  "o": {},\n  "l": [],\n  "s": "x\\"y\\u00e9\\n",\n  "n": [true, false, -0.5e3]\n}\n'
	local v = J.decode(text)
	check("ojson keeps the key order", v ~= nil and table.concat(v.keys, ",") == "b,a,o,l,s,n")
	local out = J.encode(v)
	local again = J.decode(out)
	check("ojson round-trips the value", again ~= nil and J.equal(v, again))
	check("ojson keeps null members, empty {} and [] and the number's text", string.find(out, '"a": null', 1, true) ~= nil and string.find(out, '"o": {}', 1, true) ~= nil and string.find(out, '"l": []', 1, true) ~= nil and string.find(out, '"b": 1.50', 1, true) ~= nil, out)
	check("ojson writes two-space indents and a final newline", string.sub(out, 1, 6) == '{\n  "b' and string.sub(out, -2) == "}\n")
	check("ojson refuses trailing text", J.decode('{"a":1} x') == nil)
	check("ojson refuses a trailing comma", J.decode('[1,]') == nil)
	check("ojson refuses a leading zero", J.decode('[01]') == nil)
end

-- which.json: every case.
do
	local fx = J.decode(F.which)
	local home = J.get(fx, "home")
	local reg = D.read(J.encode(J.get(fx, "areas_file")))
	check("which.json: the registry reads", reg.present)
	local n = 0
	for _, case in J.get(fx, "cases").items do
		n += 1
		local anchors = plain(J.get(case, "anchors"))
		local want = J.get(case, "expect")
		local got = D.which(anchors, reg, home)
		local ok = same_list(got.areas, J.get(want, "areas")) and same_list(got.allow, J.get(want, "allow"))
			and same_list(got.deny, J.get(want, "deny")) and got.in_area == J.get(want, "in_area")
		check("which: " .. J.get(case, "name"), ok, string.format("areas %s allow %s deny %s in_area %s", list_text(got.areas), list_text(got.allow), list_text(got.deny), tostring(got.in_area)))
	end
	check("which.json has 19 cases", n == 19, tostring(n))
end

-- Amendment 7 has no aliases for the old public keys.
do
	local old = D.read('{"version":1,"domains":[{"name":"old","paths":["/work"],"grants":["g"],"limits":["l"],"base":false}],"grants":{"g":[]},"limits":{"l":[]},"neutral":["/work"]}')
	check("old-only file has no areas", not old.present and #old.domains == 0)
	local got = D.which({"/work"}, old, "/u")
	check("old-only file yields none of the old keys", #got.areas == 0 and #got.allow == 0 and #got.deny == 0 and not got.in_area
		and got.domains == nil and got.grants == nil and got.limits == nil and got.listed == nil and got.neutral == nil and old.neutral == nil)
	local mixed = D.read('{"version":1,"areas":[{"name":"new","paths":["/work"],"grants":["g"],"limits":["l"],"base":false}],"neutral":["/work"]}')
	local match = D.which({"/work"}, mixed, "/u")
	check("old area keys have no aliases", #match.allow == 0 and #match.deny == 0 and D.base(mixed.domains[1], "/u") == "/work")
	check("old focus domains key has no alias", D.focus('{"version":1,"domains":["new"]}', mixed).view == nil)
end

do
	check("empty slug uses area", D.name_for("/---", "/u") == "area")
	local tree = D.fresh()
	check("fallback area name starts unsuffixed", D.add(tree, "/---", "/u") == "area")
	check("fallback area name keeps free_name suffix", D.add(tree, "/___", "/u") == "area-2")
end

-- registry.json: every case.
do
	local fx = J.decode(F["areas-file"])
	local n = 0
	for _, case in J.get(fx, "cases").items do
		n += 1
		local file = J.get(case, "file")
		local text = if file == J.null then nil elseif type(file) == "string" then file else J.encode(file)
		local reg = D.read(text)
		local want = J.get(case, "expect")
		local ok = reg.present == J.get(want, "present")
		if ok and reg.present then
			local names = {}
			for _, d in reg.domains do
				table.insert(names, d.name)
			end
			ok = reg.owner == J.get(want, "owner") and same_list(names, J.get(want, "names"))
		end
		check("registry: " .. J.get(case, "name"), ok, tostring(reg.why))
	end
	check("registry.json has 11 cases", n == 11, tostring(n))
end

-- seed.json: every case (Radar seeds; the import is the CLI's rule, run here
-- so both orders are proved on the same merge).
local function same_registry(a: any, b: any): boolean
	-- names, paths and keys; the order of the `domains` array is not compared
	local function by_name(tree: any): { [string]: any }
		local out = {}
		for _, node in J.get(tree, "areas").items do
			out[J.get(node, "name")] = node
		end
		return out
	end
	local ka, kb = J.copy(a), J.copy(b)
	J.del(ka, "areas")
	J.del(kb, "areas")
	if not J.equal(ka, kb) then
		return false
	end
	local na, nb = by_name(a), by_name(b)
	local count = 0
	for name, node in na do
		count += 1
		if nb[name] == nil or not J.equal(node, nb[name]) then
			return false
		end
	end
	for _ in nb do
		count -= 1
	end
	return count == 0
end

do
	local fx = J.decode(F.seed)
	local home = J.get(fx, "home")
	local n = 0
	for _, case in J.get(fx, "cases").items do
		n += 1
		local start = J.get(case, "start")
		local tree = if start == J.null then nil else start
		local refused = false
		for _, step in J.get(case, "steps").items do
			local out, why = D.merge(tree, J.get(step, "entries").items, J.get(step, "source"), home)
			if out == nil then
				refused = why ~= nil
			else
				tree = out
			end
		end
		local ok = same_registry(tree, J.get(case, "expect")) and refused == (J.get(case, "refused") == true)
		check("seed: " .. J.get(case, "name"), ok, J.encode(tree))
	end
	check("seed.json has 11 cases", n == 11, tostring(n))
end

-- The editor's changes keep what it does not own.
do
	local home = "/Users/u"
	local text = '{\n  "version": 1,\n  "owner": "tools",\n  "x-top": { "keep": [1, null] },\n  "areas": [\n    { "name": "dev", "paths": ["~/@dev", "~/code"], "allow": ["g"], "x-note": null },\n    { "name": "pim", "paths": ["~/@pim"], "from": "seed" }\n  ],\n  "editors": { "other": { "k": 1 } }\n}\n'
	local tree = J.decode(text)
	check("rename removes the from mark", D.rename(tree, "pim", "notes") == nil and J.get(D.find(tree, "notes"), "from") == nil)
	check("rename refuses a taken name", D.rename(tree, "notes", "dev") ~= nil)
	check("rename refuses a name that is not valid", D.rename(tree, "notes", "Not Valid") ~= nil)
	check("set_base changes only the first path", D.set_base(tree, "dev", "~/@devel", home) == nil and same_list({ "~/@devel", "~/code" }, J.get(D.find(tree, "dev"), "paths")))
	local added = D.add(tree, "~/@research", home)
	check("add names a domain after its folder", added == "research")
	check("add refuses a second domain with the same base", (D.add(tree, "/Users/u/@research/", home)) == nil)
	check("move reorders", D.move(tree, "research", -1) and J.get(J.get(tree, "areas").items[2], "name") == "research")
	local node, at = D.remove(tree, "research")
	check("remove gives the node back for an undo", node ~= nil and at == 2 and D.find(tree, "research") == nil)
	check("insert puts it back", D.insert(tree, node, at) == nil and J.get(J.get(tree, "areas").items[2], "name") == "research")
	D.set_editor(tree, "mode", "pattern")
	D.set_editor(tree, "seeded", 1)
	local out = J.encode(tree)
	local back = J.decode(out)
	check("other tools' keys survive: top level, domain and editors", J.equal(J.get(back, "x-top"), J.get(J.decode(text), "x-top"))
		and J.get(D.find(back, "dev"), "x-note") == J.null and J.get(J.get(J.get(back, "editors"), "other"), "k").raw == "1"
		and same_list({ "g" }, J.get(D.find(back, "dev"), "allow")), out)
	check("editors.agent-radar holds the editor's keys", D.editor_value(back, "mode") == "pattern" and D.editor_value(back, "seeded") == 1)
	check("the top-level key order is kept", table.concat(back.keys, ",") == "version,owner,x-top,areas,editors")
end

-- The pattern sync: adds the folders it matches, removes what it made and no
-- longer matches, keeps a pattern domain that another tool gave keys.
do
	local home = "/Users/u"
	local tree = D.fresh()
	D.add(tree, "~/@dev", home)
	local added = D.sync_pattern(tree, { "~/@dev", "~/@pim", "~/@clients" }, home)
	check("sync adds the folders no area has as its base", list_text(added) == "[pim,clients]" and J.get(D.find(tree, "pim"), "from") == "pattern" and J.get(D.find(tree, "dev"), "from") == nil)
	J.set(D.find(tree, "clients"), "deny", J.arr({ "client-data" }))
	local a2, removed, kept = D.sync_pattern(tree, { "~/@research" }, home)
	check("sync removes a pattern domain it no longer matches", list_text(removed) == "[pim]" and D.find(tree, "pim") == nil)
	check("sync keeps one another tool gave keys, without the mark", list_text(kept) == "[clients]" and J.get(D.find(tree, "clients"), "from") == nil and J.get(D.find(tree, "clients"), "deny") ~= nil)
	check("sync never touches a domain it did not make", D.find(tree, "dev") ~= nil and list_text(a2) == "[research]")
end

-- Names from folders.
for _, case in { { "~/@dev", "dev" }, { "~/@pim/Notes.vault", "notes-vault" }, { "~/@dev/+forks", "forks" }, { "/Users/u", "home" }, { "~/___", "domain" } } do
	check("name_for " .. case[1] .. " is " .. case[2], D.name_for(case[1], "/Users/u") == case[2], D.name_for(case[1], "/Users/u"))
end
check("free_name counts up", D.free_name("dev", { dev = true, ["dev-2"] = true }) == "dev-3")

-- Writable: no file yes; hand, another version, not JSON no.
check("no file may be created", (D.writable(nil)))
check("owner tools may be written", (D.writable('{"version":1,"owner":"tools","areas":[]}')))
check("owner hand is read only", not D.writable('{"version":1,"owner":"hand","areas":[]}'))
check("no owner is hand", not D.writable('{"version":1,"areas":[]}'))
check("another version is never written", not D.writable('{"version":2,"owner":"tools","areas":[]}'))
check("text that is not JSON is never written", not D.writable("{ nope"))

if failures > 0 then
	print(failures .. " failed")
end
