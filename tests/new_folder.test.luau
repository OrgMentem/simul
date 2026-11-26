--!nonstrict
-- Run with: luau tests/new_folder.test.luau
-- Where a new project or a temp agent starts, and the folder the window makes for it.
local NewFolder = require("../lib/new_folder")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

-- The folder name of a typed name.
for _, case in {
	{ "Demo App", "demo-app" },
	{ "  Demo   App  ", "demo-app" },
	{ "my_project.v2", "my_project.v2" },
	{ "Client: Site / Redesign!", "client-site-redesign" },
	{ "--Edge--", "edge" },
	{ ".hidden", "hidden" },
	{ "..", "" },
	{ ".", "" },
	{ "a/../b", "a-..-b" },
	{ "***", "" },
	{ "", "" },
} do
	check("slug of '" .. case[1] .. "' is '" .. case[2] .. "'", NewFolder.slug(case[1]) == case[2], NewFolder.slug(case[1]))
end

-- The root: the setting, else the first of SIMUL_ROOTS, else the home folder; a sandbox's own folder wins.
check("no roots: the home folder", NewFolder.root(nil, nil, nil) == "~" and NewFolder.root(nil, "", nil) == "~")
check("the first root of a colon list", NewFolder.root(nil, "/Users/e/code:/Users/e/work", nil) == "/Users/e/code")
check("a trailing slash goes", NewFolder.root(nil, "/Users/e/code/", nil) == "/Users/e/code" and NewFolder.root(nil, "~/@dev/", nil) == "~/@dev" and NewFolder.root(nil, "~/", nil) == "~")
check("a root of only slashes is the default", NewFolder.root(nil, "/", nil) == "~")
check("a plain name under the default root is under the home folder", NewFolder.resolve("Demo App", NewFolder.root(nil, nil, nil)) == "~/demo-app")
check("the forced root (the fixture's) replaces the roots", NewFolder.root(nil, "/Users/e/code", "/tmp/simul-fixture-projects") == "/tmp/simul-fixture-projects")
check("the forced root replaces the setting too", NewFolder.root("~/@dev", "/Users/e/code", "/tmp/simul-fixture-projects") == "/tmp/simul-fixture-projects")
check("an empty first entry is skipped", NewFolder.root(nil, ":/Users/e/code", nil) == "/Users/e/code")
check("the setting comes before SIMUL_ROOTS", NewFolder.root("~/@dev", "/Users/e/code", nil) == "~/@dev")
check("an invalid stored setting is ignored", NewFolder.root("projects", "/Users/e/code", nil) == "/Users/e/code" and NewFolder.root("", nil, nil) == "~")

-- Where the root comes from (the settings row's hint).
local function eff(setting, roots): string
	local root, source = NewFolder.effective(setting, roots)
	return root .. "|" .. source
end
check("effective: setting", eff("/srv/p/", "/x") == "/srv/p|setting")
check("effective: SIMUL_ROOTS", eff(nil, "~/@dev:~/@pim") == "~/@dev|SIMUL_ROOTS")
check("effective: default", eff(nil, nil) == "~|default" and eff("", ":") == "~|default")

-- The setting's values.
local function parsed(text: string): string
	local value, why = NewFolder.parse_root(text)
	return tostring(value) .. "|" .. tostring(why)
end
check("parse: ~", parsed("~") == "~|nil" and parsed("~/") == "~|nil")
check("parse: ~/path, slashes trimmed", parsed(" ~/@dev// ") == "~/@dev|nil")
check("parse: a full path", parsed("/Users/e/code/") == "/Users/e/code|nil")
check("parse: empty resets", parsed("   ") == "|nil")
check("parse: a relative path is refused", parsed("code") == "nil|a folder starts with / or ~/" and parsed("./x") == "nil|a folder starts with / or ~/")
check("parse: ~user is refused", parsed("~user/x") == "nil|a folder starts with / or ~/")
check("parse: / alone is refused", parsed("/") == "nil|not the top folder /" and parsed("//") == "nil|not the top folder /")
check("parse: two lines are refused", parsed("/a\n/b") == "nil|one line, no control characters")
check("parse: too long is refused", parsed("/" .. string.rep("a", 600)) == "nil|at most 512 characters")
check("read_setting: only valid strings", NewFolder.read_setting("~/@dev/") == "~/@dev" and NewFolder.read_setting("x") == nil and NewFolder.read_setting(true) == nil and NewFolder.read_setting("") == nil)

-- The repos layer's folders.
check("layers: the setting alone, ~ expanded", NewFolder.layer_roots("~/@dev", "/a:/b", "/Users/e") == "/Users/e/@dev" and NewFolder.layer_roots("~", nil, "/Users/e") == "/Users/e")
check("layers: a full path setting", NewFolder.layer_roots("/srv/p", nil, "/Users/e") == "/srv/p")
check("layers: SIMUL_ROOTS as it is", NewFolder.layer_roots(nil, "/a:/b", "/Users/e") == "/a:/b")
check("layers: else the home folder", NewFolder.layer_roots(nil, nil, "/Users/e") == "/Users/e" and NewFolder.layer_roots("bad", nil, "/Users/e") == "/Users/e")

-- What the name field makes of its text.
local function resolved(text: string, root: string?): string
	local cwd, name = NewFolder.resolve(text, root or "~/@dev")
	return tostring(cwd) .. "|" .. tostring(name)
end
check("a plain name goes under the root as its slug", resolved("Demo App") == "~/@dev/demo-app|demo-app")
check("the root is the caller's", resolved("Demo App", "/tmp/x") == "/tmp/x/demo-app|demo-app")
check("a name with nothing to keep makes no folder", resolved("***") == "nil|nil" and resolved("   ") == "nil|nil" and resolved("") == "nil|nil")
check("a full path is that folder", resolved("/Users/e/work/Client Site") == "/Users/e/work/Client Site|Client Site")
check("a ~/ path is that folder", resolved("~/work/Client Site/") == "~/work/Client Site|Client Site")
check("a path keeps its case and spaces", resolved("  ~/Work/My App ") == "~/Work/My App|My App")
check("the home folder and the root folder are no new project", resolved("~") == "nil|nil" and resolved("/") == "nil|nil" and resolved("~/") == "nil|nil")
check("~user is not a path the window can expand", resolved("~user/x") == "nil|nil")
check("a path's last part must name a folder", resolved("/tmp/..") == "nil|nil" and resolved("/tmp/.") == "nil|nil")
check("is_path knows / and ~ only", NewFolder.is_path("/a") and NewFolder.is_path("~/a") and not NewFolder.is_path("a/b") and not NewFolder.is_path(""))

check("a temp agent's folder as the form shows it", NewFolder.temp("1109-142507-p7-1") == "$TMPDIR/omp-scratch/1109-142507-p7-1")
check("the stamp of the form's folder; none for another name", NewFolder.temp_stamp_of(NewFolder.temp("1109-142507-p7-1")) == "1109-142507-p7-1" and NewFolder.temp_stamp_of("/x/a.b") == nil and NewFolder.temp_stamp_of("/x/" .. string.rep("a", 65)) == nil)
-- The temp folder's process: what it printed is the folder only when it is one
-- full path whose name is the stamp and the random part.
do
	local S = "1109-142507-p7-1"
	local made = NewFolder.temp_result(0, false, "/var/folders/xy/T/omp-scratch/" .. S .. ".Ab12Cd\n", "", S)
	check("temp_result: the folder the process made", made == "/var/folders/xy/T/omp-scratch/" .. S .. ".Ab12Cd")
	local none, why = NewFolder.temp_result(1, false, "", "/tmp/omp-scratch-501 is not this user's own folder (a folder of uid 501, mode 700)\n", S)
	check("temp_result: a refused folder, with the script's reason", none == nil and why ~= nil and string.find(why, "not this user's own folder", 1, true) ~= nil, why)
	check("temp_result: another stamp's folder, two lines, a dotted path or a timeout is no folder",
		NewFolder.temp_result(0, false, "/t/omp-scratch/other.Ab12Cd\n", "", S) == nil
			and NewFolder.temp_result(0, false, "/t/" .. S .. ".a\n/t/x\n", "", S) == nil
			and NewFolder.temp_result(0, false, "/t/../" .. S .. ".a\n", "", S) == nil
			and NewFolder.temp_result(-1, true, "", "", S) == nil)
	local dots = NewFolder.temp_result(0, false, "/var/T/a..b/omp-scratch/" .. S .. ".Ab12Cd\n", "", S)
	check("temp_result: two dots inside a folder's name are a plain name", dots == "/var/T/a..b/omp-scratch/" .. S .. ".Ab12Cd")
	check("temp_result: a name that ends in dots is a plain name too", NewFolder.temp_result(0, false, "/var/T/x../omp-scratch/" .. S .. ".Ab12Cd\n", "", S) ~= nil)
	local up, up_why = NewFolder.temp_result(0, false, "/var/T/../" .. S .. ".Ab12Cd\n", "", S)
	check("temp_result: a .. part is refused, the made folder named", up == nil and up_why ~= nil and string.find(up_why, "/var/T/../" .. S .. ".Ab12Cd", 1, true) ~= nil and string.find(up_why, "exited", 1, true) == nil, up_why)
	local odd, odd_why = NewFolder.temp_result(0, false, "/var/T/omp-scratch/other.Ab12Cd\n", "", S)
	check("temp_result: a folder of another name is refused, the made folder named", odd == nil and odd_why ~= nil and string.find(odd_why, "/var/T/omp-scratch/other.Ab12Cd", 1, true) ~= nil and string.find(odd_why, "exited", 1, true) == nil, odd_why)
	local argv = NewFolder.temp_argv("/p/tools/private-dir.sh", S)
	check("temp_argv: sh -c, the script, then private-dir.sh and the stamp", argv[1] == "/bin/sh" and argv[2] == "-c" and argv[5] == "/p/tools/private-dir.sh" and argv[6] == S)
end
-- Two temp starts in the same second never share a folder: the whole pane id and the roster's tap count.
do
	local a = NewFolder.temp_stamp("1109-142507", 7, 1)
	local same_low_bits = NewFolder.temp_stamp("1109-142507", 7 + 256, 1)
	local big_a = NewFolder.temp_stamp("1109-142507", 17592186044417, 1)
	local big_b = NewFolder.temp_stamp("1109-142507", 17592186044417 + 65536, 1)
	check("a temp stamp is the time, the pane and the count", a == "1109-142507-p7-1", a)
	check("two panes that share their low bits differ", a ~= same_low_bits and big_a ~= big_b, big_a .. " " .. big_b)
	check("a big pane id (the user's daemon) is whole, not rounded to an exponent", big_a == "1109-142507-p17592186044417-1", big_a)
	check("two taps of one roster in the same second differ", a ~= NewFolder.temp_stamp("1109-142507", 7, 2))
	check("the same pane and count give the same name", a == NewFolder.temp_stamp("1109-142507", 7, 1))
end

-- A sandbox's guard: the real path of the folder must lie under a real root, and a real root
-- under the real /tmp. The shell prints: the folder, /tmp, then the roots.
do
	local roots = { "/private/tmp/simul-fixture-projects", "/private/tmp/omp-scratch" }
	local function out(real: string, tmp: string?, list: { string }?): string
		return real .. "\n" .. (tmp or "/private/tmp") .. "\n" .. table.concat(list or roots, "\n") .. "\n"
	end
	local function ok(real: string, tmp: string?, list: { string }?): boolean
		return (NewFolder.guard_result(0, out(real, tmp, list), "/tmp/x"))
	end
	check("the guard passes a folder under the project root", ok("/private/tmp/simul-fixture-projects/demo-app"))
	check("the guard passes a temp folder", ok("/private/tmp/omp-scratch/1109-142507-p7-1"))
	check("the guard refuses what a /tmp link leads to (the home folder)", not ok("/Users/e/new-project"))
	check("the guard refuses a real path that only starts like a root", not ok("/private/tmp/simul-fixture-projects-evil/x") and not ok("/private/tmp/omp-scratch2/x"))
	check("the guard refuses the root itself and a dotted path", not ok("/private/tmp/omp-scratch") and not ok("/private/tmp/omp-scratch/a/../../b"))
	check("the guard refuses a path the shell could not resolve (a dangling link, a file)", not NewFolder.guard_result(0, "\n/private/tmp\n" .. table.concat(roots, "\n") .. "\n", "/tmp/x") and not NewFolder.guard_result(1, out("/private/tmp/omp-scratch/x"), "/tmp/x"))
	check("no root, no pass", not NewFolder.guard_result(0, "/private/tmp/x\n/private/tmp\n\n", "/tmp/x"))
	-- A root that is itself a link out of /tmp is not trusted, whatever lies under it.
	local linked = { "/Users/e/real-home-root", "/private/tmp/omp-scratch" }
	check("a root whose real path leaves /tmp is not trusted", not ok("/Users/e/real-home-root/demo", nil, linked))
	check("the other root still is", ok("/private/tmp/omp-scratch/1109-142507-p7-1", nil, linked))
	check("a root that only starts like /tmp is not under it", not ok("/private/tmpx/root/a", nil, { "/private/tmpx/root" }))
	check("a root equal to /tmp is not under it", not ok("/private/tmp/a", nil, { "/private/tmp" }))
	check("no real /tmp, no pass", not NewFolder.guard_result(0, "/private/tmp/omp-scratch/x\n\n" .. roots[2] .. "\n", "/tmp/x") and not NewFolder.guard_result(0, "/private/tmp/omp-scratch/x\n/\n" .. roots[2] .. "\n", "/tmp/x"))
	local argv = NewFolder.canon_argv("/tmp/a b", roots)
	check("the shell gets the folder, /tmp and the roots as arguments", argv[1] == "/bin/sh" and argv[2] == "-c" and argv[5] == "/tmp/a b" and argv[6] == "/tmp" and argv[7] == roots[1] and argv[8] == roots[2] and string.find(argv[3], "pwd -P", 1, true) ~= nil and string.find(argv[3], "a b", 1, true) == nil)
	local slashed = NewFolder.canon_argv("/tmp/root/demo/", { "/tmp/root/", "/" })
	check("trailing slashes go before the shell, / stays", slashed[5] == "/tmp/root/demo" and slashed[7] == "/tmp/root" and slashed[8] == "/")
end

-- Making the folder: a fake file system.
local function fs_of(entries: { [string]: { string } | boolean })
	local made = {}
	return {
		made = made,
		exists = function(path: string): boolean
			return entries[path] ~= nil or made[path] == true
		end,
		list = function(path: string): { string }
			local value = entries[path]
			if type(value) ~= "table" then
				error("not a folder")
			end
			return value
		end,
		mkdir = function(path: string)
			if entries["!mkdir"] ~= nil then
				error("permission denied", 0)
			end
			made[path] = true
		end,
	}
end
do
	local fs = fs_of({})
	local ok, why = NewFolder.prepare(fs, "/Users/e/@dev/demo-app")
	check("a missing folder is made", ok and why == nil and fs.made["/Users/e/@dev/demo-app"] == true)
	ok, why = NewFolder.prepare(fs_of({ ["/a/b"] = {} }), "/a/b")
	check("an empty folder is used as it is", ok and why == nil)
	local lone = fs_of({ ["/a/b"] = { ".git" } })
	ok, why = NewFolder.prepare(lone, "/a/b")
	check("a folder holding only .git (an earlier try's) is used as it is", ok and next(lone.made) == nil)
	local full = fs_of({ ["/a/b"] = { ".git", "README.md" } })
	ok, why = NewFolder.prepare(full, "/a/b")
	check("a folder that holds something is refused, and nothing is made", not ok and why == "/a/b already exists and is not empty" and next(full.made) == nil, tostring(why))
	ok, why = NewFolder.prepare(fs_of({ ["/a/file"] = true }), "/a/file")
	check("a file is refused", not ok and why == "/a/file exists and is not a folder", tostring(why))
	ok, why = NewFolder.prepare(fs_of({}), "relative/dir")
	check("a path that is not full is refused", not ok and why == "not a full path: relative/dir", tostring(why))
	ok, why = NewFolder.prepare(fs_of({ ["!mkdir"] = true }), "/locked/dir")
	check("a folder that cannot be made says why", not ok and why == "cannot make /locked/dir: permission denied", tostring(why))
end

-- git init.
do
	local argv = NewFolder.init_argv("/Users/e/@dev/demo app")
	check("git init runs in a shell with the folder as an argument, never inside the command", argv[1] == "/bin/sh" and argv[2] == "-c" and string.find(argv[3], "git -C \"$1\" init -q", 1, true) ~= nil and argv[5] == "/Users/e/@dev/demo app" and string.find(argv[3], "demo", 1, true) == nil)
	check("a failed git init gives its words", NewFolder.init_failure(128, false, "  fatal: cannot mkdir\n") == "git init: fatal: cannot mkdir")
	check("a silent failure gives the exit code", NewFolder.init_failure(1, false, "") == "git init exited 1")
	check("a timeout says so", NewFolder.init_failure(-1, true, "") == "git init took longer than 15 s")
	check("a long message is cut", #NewFolder.init_failure(1, false, string.rep("x", 500)) == #"git init: " + 160)
end

if failures > 0 then
	error(tostring(failures) .. " new-folder checks failed")
end
