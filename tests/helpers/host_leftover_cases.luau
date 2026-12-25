--!nonstrict
-- The primary host half's removal of a leftover worktree (host.luau
-- Probing.remove): it reads the files that Git ignores first, and removes
-- nothing when the page did not show the list that it finds.
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}

local CWD, TREE = "/w/app", "/w/app-wt"

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. tostring(detail) else ""))
	print("ok host leftover: " .. name)
end

function Cases.run()
	H.time = function() return 1000000 + H.clock // 1000 end
	H.tern.on = function() end
	H.tern.pane = { list = function() return {} end }
	H.tern.json.decode, H.tern.json.encode = json.decode, json.encode
	H.values.tern = "/opt/tern"
	H.values.omp_bin = "/opt/omp"
	H.files[CWD] = ""
	local ignored = "@@ ignored " .. TREE .. "\t1\taa11\t.env\n"
	local status = 0
	local modes, removed = {}, nil
	H.tern.process.run = function(argv, _opts, callback)
		local out, code = "", 0
		local at = nil
		for i, arg in argv do
			if type(arg) == "string" and string.find(arg, "/tools/probe.sh", 1, true) then at = i end
		end
		if table.find(argv, "discover") then
			out = "{}"
		elseif argv[2] == "inspect" then
			out = '{"clients":[],"panes":[]}'
		elseif at ~= nil then
			local mode = argv[at + 1]
			table.insert(modes, mode)
			if mode == "worktrees" then
				out = "@@ repo /w/app/.git\t\n@@ porcelain\nworktree /w/app\nworktree " .. TREE .. "\n@@ omp\n"
					.. (if removed then "[]" else '[{"path":"' .. TREE .. '","kind":"pr-checkout","orphanReason":"leftover"}]') .. "\n@@ ovnfs-missing\n"
			elseif mode == "owners" then
				out = "@@ " .. TREE .. "\t\t/w/app/.git\t\n"
			elseif mode == "ignored" then
				check("the look names the way and the path", argv[at + 2] == "worktree" and argv[at + 3] == TREE)
				out, code = ignored, status
			elseif mode == "remove" then
				removed = { argv[at + 2], argv[at + 5] }
				out = "@@ ok\n"
			end
		end
		if callback then callback({ status = code, stdout = out, stderr = "" }, H.cx) end
	end
	local host = require("../../host")
	local Packed = require("../../lib/packed")
	local function ask(stamp)
		modes = {}
		H.values.probe_actions = { { cwd = CWD, op = "remove-worktree", path = TREE, stamp = stamp, at = H.time() } }
		for _ = 1, 6 do
			host.tick()
			H.clock += 11000
		end
		return (Packed.read(H.tern, "probes_v1") or { projects = {} }).projects[CWD] or {}
	end

	local value = ask(nil)
	check("a removal whose page showed no list is refused", removed == nil and string.find(value.note or "", "look at it again", 1, true) ~= nil, table.concat(modes, " ") .. " " .. tostring(value.note))
	check("and the page gets the list", value.orphans[1].ignored.files[1] == ".env" and value.orphans[1].ignored.digest == "aa11")
	value = ask("ignored:bb22")
	check("another list is refused too", removed == nil)
	status, ignored = 1, ""
	value = ask("ignored:aa11")
	check("a look that fails now is refused, and the page says why", removed == nil and string.find(value.orphans[1].ignored.why or "", "Git failed", 1, true) ~= nil, value.orphans[1].ignored.why)
	status, ignored = 0, "@@ ignored " .. TREE .. "\t1\taa11\t.env\n"
	value = ask("ignored:aa11")
	check("the shown list removes the leftover", removed ~= nil and removed[1] == "worktree" and removed[2] == TREE and #value.orphans == 0, table.concat(modes, " ") .. " " .. tostring(value.note))
end

return Cases
