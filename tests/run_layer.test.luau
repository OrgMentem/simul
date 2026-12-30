--!strict
-- Run with: luau tests/run_layer.test.luau
-- The Run layer (lib/run_layer.luau) and the runs' pure parts (lib/runs.luau):
-- what a folder's files offer, one command per name, the row's three
-- buttons, a folder's facts, a run's state from its pane, and the URL in its
-- output.
require("../lib/layer_act").sha256 = require("./helpers/fake_sha256")
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)
local RunLayer = require("../lib/run_layer")
local Runs = require("../lib/runs")
local Kv = require("../lib/kv")

local T = require("./helpers/check")
local check = T.check

local function labels(cmds: { any }): string
	local out = {}
	for _, c in cmds do table.insert(out, c.label) end
	return table.concat(out, ",")
end

-- A folder of files in memory.
local function io(files: { [string]: string }): RunLayer.Io
	return {
		read = function(path: string): string? return files[path] end,
		exists = function(path: string): boolean return files[path] ~= nil end,
		decode = function(text: string): any
			-- The tests' package.json files: `{"scripts":{"a":"…","b":"…"}}`.
			local scripts = {}
			for k, v in string.gmatch(text, '"([^"]+)":"([^"]*)"') do
				if k ~= "scripts" then scripts[k] = v end
			end
			return { scripts = scripts }
		end,
	}
end

-- Detection -------------------------------------------------------------------

do
	local z = RunLayer.detect("/p", io({ ["/p/mkdocs.yml"] = "", ["/p/docs/requirements.txt"] = "zensical==0.0.74\n" }))
	check("mkdocs.yml with zensical in the requirements: zensical serve", #z == 1 and z[1].cmd == "zensical serve", labels(z))
	local m = RunLayer.detect("/p", io({ ["/p/mkdocs.yml"] = "" }))
	check("mkdocs.yml alone: mkdocs serve", #m == 1 and m[1].cmd == "mkdocs serve")
	local p = RunLayer.detect("/p", io({
		["/p/package.json"] = '{"scripts":{"dev":"vite","predev":"x","postbuild":"y","build":"vite build","preview":"vite preview","install":"node setup.js","-x":"y"}}',
		["/p/pnpm-lock.yaml"] = "",
	}))
	check("package.json: scripts through `pnpm run`, no lifecycle hooks, `preview` kept, no option-like name",
		labels(p) == "build,dev,install,preview" and p[2].cmd == "pnpm run dev", labels(p))
	check("a script named install runs the script, not the package manager's install", p[3].cmd == "pnpm run install")
	local j = RunLayer.recipes("set shell := [\"bash\"]\nversion := \"1\"\n# a comment\ntest *args:\n\tcargo test\n@lint: fmt\n\tx\nimport 'other.just'\nfmt:\n")
	check("justfile: recipes, not settings, assignments or imports", table.concat(j, ",") == "test,lint,fmt", table.concat(j, ","))
end

-- One command per name ---------------------------------------------------------

do
	local merged = RunLayer.merge({ { label = "dev", cmd = "make dev" } }, {
		{ key = "npm:dev", label = "dev", cmd = "npm run dev", yours = false },
		{ key = "npm:test", label = "test", cmd = "npm run test", yours = false },
		{ key = "just:test", label = "test", cmd = "just test", yours = false },
	})
	check("one command per name: yours first, then the first source", labels(merged) == "dev,test" and merged[1].yours and merged[2].cmd == "npm run test", labels(merged))
	check("the other sources are named", merged[1].also ~= nil and merged[1].also[1] == "npm run dev" and merged[2].also ~= nil and merged[2].also[1] == "just test")
end

-- The row's buttons -----------------------------------------------------------------

do
	local cmds = {}
	for _, n in { "build", "clean", "dev", "lint", "preview", "test" } do
		table.insert(cmds, { key = "npm:" .. n, label = n, cmd = "npm run " .. n, yours = false })
	end
	check("no pin: servers, then test (three)", labels(RunLayer.shown(cmds, nil)) == "dev,preview,test", labels(RunLayer.shown(cmds, nil)))
	check("pins alone, in your order", labels(RunLayer.shown(cmds, { "npm:lint", "npm:build" })) == "lint,build")
	local mine = table.clone(cmds)
	table.insert(mine, 1, { key = "yours:docs", label = "docs", cmd = "zensical serve", yours = true })
	check("your own command first, then Simul's pick", labels(RunLayer.shown(mine, nil)) == "docs,dev,preview")
	check("a forgotten command's pin cannot leave a folder without command buttons",
		labels(RunLayer.shown(cmds, { "yours:docs" })) == "dev,preview,test")
end

-- A folder's facts ------------------------------------------------------------------

do
	local cwd = "/w/app"
	RunLayer.fixture = function(at: string): { any }?
		if at ~= cwd then return {} end
		local out = {}
		for _, n in { "build", "dev", "e2e", "lint", "test" } do
			table.insert(out, { key = "npm:" .. n, label = n, cmd = "npm run " .. n, yours = false })
		end
		return out
	end
	local now = 10000
	RunLayer.set({
		{ id = "7-npm:dev", cwd = cwd, key = "npm:dev", label = "dev", cmd = "npm run dev", pane = 7, started = now - 600,
			status = "running", url = "http://localhost:5173/", parked = true, window = "main" } :: any,
		{ id = "8-npm:test", cwd = cwd, key = "npm:test", label = "test", cmd = "npm run test", pane = 8, started = now - 300,
			status = "failed", code = 1, ended = now - 120, parked = true, window = "main" } :: any,
	}, {}, {})
	check("another window's runs are not this roster's", #(RunLayer.fact(cwd, now, false, "2") :: any).bits == 0)
	local f = RunLayer.fact(cwd, now, false, "main")
	check("a folder with runs has a fact", f ~= nil)
	if f ~= nil then
		check("its facts are the runs, the failed one bad", #f.bits == 2 and f.bits[1].tone == "bad" and f.bits[1].text == "test ✗1"
			and f.bits[2].text == "● dev:5173", f.bits[1].text .. " / " .. f.bits[2].text)
		check("a failed run weighs 3 and is not quiet", f.weight == 3 and f.quiet == false)
		local buttons = {}
		for _, a in f.actions do table.insert(buttons, a.label) end
		-- The row's pick is dev, test, build; dev runs (its line has Stop),
		-- and test failed, so its button stays.
		check("the row: the picked commands not running, ⋯ the rest, +", table.concat(buttons, ",") == "test,build,⋯ 2 more,", table.concat(buttons, ","))
		check("the live and failed chips each resolve to their run's line", (function()
			local LayerAct = require("../lib/layer_act")
			local columns = { { id = "run", cells = { [cwd] = f } } }
			local open = LayerAct.find(columns, string.sub(f.bits[2].act, #"layer-act=" + 1))
			local log = LayerAct.find(columns, string.sub(f.bits[1].act, #"layer-act=" + 1))
			return open == f.lines.running[1].actions[1] and log == f.lines.failed[1].actions[2]
		end)())
		check("each run's chip is its fact's", #f.many.running == 1 and f.many.running[1].text == "● dev:5173" and #f.many.failed == 1 and f.many.failed[1].text == "test ✗1")
		local acts = {}
		for _, a in f.lines.running[1].actions do table.insert(acts, a.kind) end
		check("a running server: Open, Log, Stop", table.concat(acts, ",") == "open,log,stop", table.concat(acts, ","))
		check("without Commands in the row, no command buttons", (RunLayer.fact(cwd, now, false, "main", false) :: any).actions == nil)
	end
	local open = RunLayer.fact(cwd, now, true, "main")
	check("⋯ opens a line of Commands for every command not running", open ~= nil and #open.lines.commands == 4)
	-- The Run submenu of the project card's menu (0.332.0).
	do
		local LayerAct = require("../lib/layer_act")
		local function said(m: { any }?): string
			local out = {}
			for _, e in m or {} do table.insert(out, if e == "-" then "-" else e.label) end
			return table.concat(out, ",")
		end
		local menu = RunLayer.menu(cwd, now, "main", false, "app")
		check("Run menu: the commands not running, the row's first, then the run that goes, then Add",
			said(menu) == "test,build,e2e,lint,-,Open dev,Stop dev,-,Add command…", said(menu))
		check("Run menu: a small pane keeps the row's commands and the runs, without Add (Tern's prompt opens on the Mac)",
			said(RunLayer.menu(cwd, now, "main", true, "app")) == "test,build,-,Open dev,Stop dev", said(RunLayer.menu(cwd, now, "main", true, "app")))
		check("Run menu: another window's run is not this roster's", said(RunLayer.menu(cwd, now, "2", false, "app")) == "dev,test,build,e2e,lint,-,Add command…", said(RunLayer.menu(cwd, now, "2", false, "app")))
		check("Run menu: none for a folder with no command and no run", RunLayer.menu("/w/none", now, "main", false, "app") == nil)
		-- An agent's menu: its project's folder (the main checkout for a
		-- worktree), this roster's runs, the phone's entries in a small pane.
		local function view(cols: number?): any
			return { now = now, list = { window = "main" }, ui = { settings_cols = cols, settings_rows = if cols ~= nil then 48 else nil } }
		end
		local in_worktree: any = { pane = 9, project = "app", cwd = "/wt/app-fix", home = cwd }
		check("Run menu: an agent in a worktree gets its project's commands", said(RunLayer.agent_menu(view(nil), in_worktree)) == said(menu))
		check("Run menu: an agent in a phone-sized pane gets the phone's entries", said(RunLayer.agent_menu(view(45), in_worktree)) == "test,build,-,Open dev,Stop dev")
		check("Run menu: none for an agent with no project or no full path",
			RunLayer.agent_menu(view(nil), { pane = 9, project = "", cwd = cwd } :: any) == nil and RunLayer.agent_menu(view(nil), { pane = 9, project = "app", cwd = "" } :: any) == nil)
		-- A choice: the roster's layer act, then the Run layer's record for the window.
		local sent: { any } = {}
		local hooks = {
			columns = function() return {} end, open_new = function() end, open_file = function() end, open_url = function() end,
			run = function(a: any, at: string?, item: string?)
				RunLayer.act(a, at, item, { send = function(p: any) table.insert(sent, p) end, open = function(url: string) table.insert(sent, { url = url }) end, ui = {}, window = "main" })
			end,
		}
		local function choose(label: string)
			for _, e in menu or {} do
				if e ~= "-" and e.label == label then
					local act, value = string.match(e.id, "^([^=]+)=(.*)$")
					LayerAct.run(act :: string, value, hooks :: any)
				end
			end
		end
		choose("e2e")
		choose("Open dev")
		choose("Stop dev")
		choose("Add command…")
		check("Run menu: run the command, stop the run and add send a record; open opens the address where the tap was",
			#sent == 4 and sent[1].op == "run" and sent[1].key == "npm:e2e" and sent[1].cmd == "npm run e2e" and sent[1].cwd == cwd
				and sent[2].url ~= nil and string.find(sent[2].url, "^http") ~= nil and sent[3].op == "stop" and sent[3].run == "7-npm:dev"
				and sent[4].op == "add" and sent[4].cwd == cwd, tostring(#sent))
		RunLayer.set({ { id = "9-npm:dev", cwd = cwd, key = "npm:dev", label = "dev", cmd = "npm run dev", pane = 9,
			started = now, status = "running", url = "http://localhost:5174/", window = "main" } :: any }, {}, {})
		choose("Open dev")
		choose("Stop dev")
		check("Run menu: a stale menu cannot open or stop a second run with the same command", #sent == 4)
	end
	RunLayer.set({}, {}, {})
	local quiet = RunLayer.fact(cwd, now, false, "main")
	check("no run: quiet, weight 0, no facts", quiet ~= nil and quiet.quiet and quiet.weight == 0 and #quiet.bits == 0)
	check("a folder with no command and no run has none", RunLayer.fact("/w/none", now, false) == nil)

	-- A small pane's submenu past its rows, and the page it then opens.
	do
		-- Ten runs that go, r1 the newest; r2 has no address.
		local runs: { any } = {}
		for i = 1, 10 do
			table.insert(runs, { id = "r" .. i, cwd = cwd, key = "x:r" .. i, label = "r" .. i, cmd = "serve " .. i, pane = 20 + i,
				started = now - i, status = "running", url = if i ~= 2 then "http://localhost:" .. tostring(5000 + i) else nil, window = "main" })
		end
		local function said(m: { any }?): string
			local out = {}
			for _, e in m or {} do table.insert(out, if e == "-" then "-" else e.label) end
			return table.concat(out, ",")
		end
		RunLayer.set(runs, {}, {})
		local small = RunLayer.menu(cwd, now, "main", true, "app") or {}
		check("Run menu: a small pane holds 8 rows: the commands, the newest runs whole (no Open without its Stop), then the page",
			said(small) == "dev,test,build,-,Open r1,Stop r1,Stop r2,All runs…", said(small))
		check("Run menu: All runs… opens the project's page at its runs", small[#small].id == "page-runs=app")
		local wide = RunLayer.menu(cwd, now, "main", false, "app") or {}
		check("Run menu: the wide menu lists every command and every run",
			#wide == 5 + 1 + 19 + 2 and string.find(said(wide), "Open r10,Stop r10", 1, true) ~= nil and string.find(said(wide), "All runs", 1, true) == nil, said(wide))
		RunLayer.set({ runs[1], runs[3] }, {}, {})
		check("Run menu: 8 rows that fit are all there, with no page row",
			said(RunLayer.menu(cwd, now, "main", true, "app")) == "dev,test,build,-,Open r1,Stop r1,Open r3,Stop r3", said(RunLayer.menu(cwd, now, "main", true, "app")))

		-- The page's Commands card: what All runs… promises.
		local LayerAct = require("../lib/layer_act")
		local function card(): ({ any }, string)
			local lines: { any } = {}
			local labels_in: { string } = {}
			local h = {
				folders = { cwd, "/w/other" }, window = "main", now = now,
				block = function(_: string, _: string, rows: { any }, _: { any }?): any return rows end,
				setting = function(key: string, label: string, hint: string?, right: { any }): any
					local line = { key = key, label = label, hint = hint, right = right }
					if string.sub(key, 1, 1) == "r" then
						table.insert(lines, line)
						table.insert(labels_in, label)
					end
					return line
				end,
				button = function(key: string, _: string, act: string?): any return { key = key, act = act } end,
			}
			RunLayer.page_card(cwd, h)
			return lines, table.concat(labels_in, ",")
		end
		local function live_run(id: string, at: string, age: number, url: string?, window: string, status: string?): any
			return { id = id, cwd = at, key = "x:" .. id, label = id, cmd = "serve", pane = 30, started = now - age,
				status = status or "running", url = url, window = window, ended = if status == "failed" then now else nil }
		end
		RunLayer.set({
			live_run("old", cwd, 90, "http://localhost:5001/", "main"),
			live_run("sub", "/w/other", 30, nil, "main"),
			live_run("broke", cwd, 20, nil, "main", "failed"),
			live_run("there", cwd, 10, nil, "2"),
			live_run("elsewhere", "/w/third", 5, nil, "main"),
		}, {}, {})
		local lines, listed = card()
		check("page card: each run that goes in the project's folders, newest first; this window's alone", listed == "sub,old", listed)
		check("page card: Open only with an address, Stop always", #lines == 2 and #lines[1].right == 1 and #lines[2].right == 2)
		local sent: { any } = {}
		for _, b in if #lines == 2 then { lines[1].right[1], lines[2].right[1] } else {} do
			local act, value = string.match(b.act, "^([^=]+)=(.*)$")
			LayerAct.run(act :: string, value, { columns = function() return {} end,
				run = function(a: any, at: string?, item: string?)
					RunLayer.act(a, at, item, { send = function(p: any) table.insert(sent, p) end, open = function(url: string) table.insert(sent, { url = url }) end, ui = {}, window = "main" })
				end } :: any)
		end
		check("page card: Stop and Open act on that run",
			#sent == 2 and sent[1].op == "stop" and sent[1].run == "sub" and sent[2].url == "http://localhost:5001/", tostring(#sent))
		RunLayer.set({}, {}, {})
		check("page card: no run line with no run that goes", #(card()) == 0)
	end
	RunLayer.fixture = nil
end

-- A replacement keeps the name and key, not the command that failed.
do
	local cwd, key = "/w/app", "yours:test"
	local old = { id = "8-" .. key, cwd = cwd, key = key, label = "test", cmd = "make test", pane = 8, started = 100,
		status = "failed", code = 1, ended = 120, parked = true, window = "main" }
	local own = { [cwd] = { { label = "test", cmd = "npm test" } } }
	RunLayer.set({ old :: any }, own, {})
	local f = RunLayer.fact(cwd, 150, true, "main") :: any
	local sent: { any } = {}
	local hooks = { window = "main", ui = {}, send = function(p: any) table.insert(sent, p) end, open = function() end }
	local failed, more = f.lines.failed[1], f.lines.commands[1]
	RunLayer.act(failed.actions[1], cwd, failed.key, hooks)
	check("retry runs the command on the failed line", #sent == 1 and sent[1].op == "run" and sent[1].key == key and sent[1].cmd == "make test")
	RunLayer.act(f.actions[1], cwd, nil, hooks)
	RunLayer.act(more.actions[1], cwd, more.key, hooks)
	check("both Run buttons use the replacement", #sent == 3 and sent[2].cmd == "npm test" and sent[3].cmd == "npm test")
	RunLayer.set({ old :: any }, {}, {})
	RunLayer.act(failed.actions[1], cwd, failed.key, hooks)
	check("retry still works after Forget", #sent == 4 and sent[4].cmd == "make test")
	local next_run = table.clone(old)
	next_run.id, next_run.pane, next_run.cmd = "9-" .. key, 9, "npm test"
	RunLayer.set({ next_run :: any }, own, {})
	RunLayer.act(failed.actions[1], cwd, failed.key, hooks)
	check("a stale retry cannot start a different run with the same name", #sent == 4)
	RunLayer.act(failed.actions[3], cwd, failed.key, hooks)
	check("a stale Close cannot close the replacement terminal", #sent == 4)
	RunLayer.set({}, {}, {})
end

-- A run's address: it shows once its page loads on this Mac, where the
-- redirects lead (zensical prints it while its site is still a 404 and
-- answers `/` with `302 → /simul/`; the iPhone keeps a 404 or a redirect as
-- a blank page). A site server whose address already answers is not started
-- again: a second `zensical serve` empties the first one's site.

do
	local function res(status: number, stdout: string): any return { status = status, stdout = stdout, stderr = "", timed_out = false } end
	local function said(found: string, r: any?): string
		local kind, url = Runs.answer(found, r)
		return kind .. " " .. tostring(url)
	end
	local found = "http://localhost:8000"
	check("answer: a page after a local redirect is ready there", said(found, res(0, "200 http://localhost:8000/simul/")) == "ready http://localhost:8000/simul/")
	check("answer: a 404 (a site still building) is an error", said(found, res(0, "404 http://localhost:8000/simul/")) == "error nil")
	check("answer: no answer (curl exit 7) or no curl is none", said(found, res(7, "000 http://localhost:8000/")) == "none nil" and said(found, nil) == "none nil")
	check("answer: a redirect off this machine keeps the run's own address", said(found, res(0, "200 https://example.com/login")) == "ready http://localhost:8000")

	check("serve_addr: zensical serve takes localhost:8000", Runs.serve_addr("zensical serve", nil) == "http://localhost:8000/")
	check("serve_addr: -a and --dev-addr name the address", Runs.serve_addr("mkdocs serve -a 127.0.0.1:9000", nil) == "http://127.0.0.1:9000/"
		and Runs.serve_addr("uvx zensical serve --dev-addr=localhost:8001", nil) == "http://localhost:8001/"
		and Runs.serve_addr("zensical serve --dev-addr 'localhost:8100'", nil) == "http://localhost:8100/")
	check("taken: a refused connection or no curl leaves the port free; a slow redirect does not",
		not Runs.taken(res(7, "000 x")) and not Runs.taken(nil) and Runs.taken(res(28, "302 x")) and Runs.taken(res(0, "200 x")))
	check("serve_addr: dev_addr in mkdocs.yml or zensical.toml", Runs.serve_addr("mkdocs serve", "site_name: x\ndev_addr: '127.0.0.1:8100'\n") == "http://127.0.0.1:8100/"
		and Runs.serve_addr("zensical serve", "[project]\ndev_addr = \"localhost:8200\"\n") == "http://localhost:8200/")
	check("serve_addr: other commands have none", Runs.serve_addr("npm run dev", nil) == nil and Runs.serve_addr("zensical build", nil) == nil)

	local C = require("../lib/contracts")
	local store: { [string]: any } = {}
	store[C.runs_key("main")] = { rev = 1, runs = {
		{ id = "7-docs", cwd = "/p", key = "docs", label = "docs", cmd = "zensical serve", pane = 7, started = 1, status = "running" },
		{ id = "9-api", cwd = "/p", key = "api", label = "api", cmd = "bun dev", pane = 9, started = 1, status = "done" },
	} }
	-- Tern polls a window before it has joined its daemon: pane 9 is not there yet.
	local attached, closed = false, false
	local answers: { any } = {}
	local calls: { { string } } = {}
	local clock = 0
	local api = {
		kv = { get = function(k: string): any return store[k] end, set = function(k: string, v: any) store[k] = v end },
		log = { warn = function(...) end },
		now = function(): number return clock end,
		chrome = { refresh = function() end },
		fs = { exists = function(_p: string): boolean return true end, read = function(_p: string, _n: number): string? return nil end },
		process = { run = function(a: { string }, _opts: any, cb: (any, any) -> ())
			table.insert(calls, a)
			local answer = table.remove(answers, 1)
			if answer == "raise" then error("no curl") end
			cb(answer, nil)
		end },
	}
	local opened, toasts, tabs, typed = {} :: { string }, {} :: { string }, 0, {} :: { string }
	local docs_line = "builtin cd -q -- '/p' && {\nzensical serve\n}"
	local cx: any = {
		window_key = function() return "main" end,
		open = function(_self: any, url: string) table.insert(opened, url) end,
		toast = function(_self: any, level: string, text: string) table.insert(toasts, level .. ": " .. text) end,
		run = function(_self: any, _pane: number, text: string) table.insert(typed, text) end,
		layout = {
			new_tab = function(_self: any) tabs += 1; return 20 + tabs end,
			park = function() end,
		},
		session = {
			panes = function(): { any } return {} end,
			focused = function(): number return 1 end,
			pane = function(_self: any, pane: number): any
				if pane == 9 and (not attached or closed) then return nil end
				return { program = "zsh", parked = true, running = if pane == 7 then { line = docs_line } else nil }
			end,
			read = function(_self: any, _pane: number): any
				return { lines = { "Serving /p/site on http://localhost:8000", "Build started" } }
			end,
		},
	}
	getfenv(Runs.act).tern = api
	local function run_url(): string?
		for _, r in store[C.runs_key("main")].runs do if r.id == "7-docs" then return r.url end end
		return nil
	end
	local function tick(answer: any)
		table.insert(answers, answer)
		clock += 2000
		Runs.tick(cx)
	end
	local function kept(id: string): boolean
		for _, r in store[C.runs_key("main")].runs do if r.id == id then return true end end
		return false
	end
	Runs.tick(cx)
	check("relaunch: a kept run stays while its pane is not there yet", kept("9-api"))
	attached = true
	Runs.tick(cx)
	closed = true
	Runs.tick(cx)
	check("relaunch: once its pane was listed, a closed pane takes the run with it", not kept("9-api"))
	table.clear(calls)
	table.clear(answers)
	tick(res(0, "404 http://localhost:8000/simul/"))
	check("address: a 404 while the site builds shows no address and no Open", run_url() == nil and #calls == 1
		and calls[1][#calls[1]] == "http://localhost:8000", tostring(run_url()))
	tick(res(0, "200 http://localhost:8000/simul/"))
	check("address: once the page loads, the address is where the redirects lead", run_url() == "http://localhost:8000/simul/", tostring(run_url()))
	Runs.act(cx, { op = "open", run = "7-docs" })
	check("open: opens that address in a new tab", opened[1] == "http://localhost:8000/simul/" and #calls == 2, tostring(opened[1]))

	-- Run docs while the address answers: open it, start nothing.
	table.clear(opened)
	local p = { op = "run", cwd = "/q", key = "docs", label = "docs", cmd = "zensical serve" }
	answers = { res(0, "200 http://localhost:8000/simul/") }
	check("start: a site server whose address answers is not started again; Simul opens it",
		Runs.act(cx, p) == true and tabs == 0 and opened[1] == "http://localhost:8000/simul/" and #toasts == 1, tostring(opened[1]) .. " tabs " .. tabs)
	answers = { res(0, "404 http://localhost:8000/simul/") }
	check("start: an address that answers with a 404 is a server too", Runs.act(cx, p) == true and tabs == 0, "tabs " .. tabs)
	answers = { res(28, "302 http://localhost:8000/simul") }
	check("start: a server whose redirect times out is a server too", Runs.act(cx, p) == true and tabs == 0, "tabs " .. tabs)
	answers = { res(7, "000 http://localhost:8000/") }
	check("start: with no answer the run starts", Runs.act(cx, p) == true and tabs == 1 and string.find(typed[#typed], "zensical serve", 1, true) ~= nil, "tabs " .. tabs)
	answers = { "raise" }
	check("start: with no curl the run starts", Runs.act(cx, { op = "run", cwd = "/r", key = "docs", label = "docs", cmd = "zensical serve" }) == true and tabs == 2, "tabs " .. tabs)
	local before = #calls
	check("start: other commands start without a check", Runs.act(cx, { op = "run", cwd = "/r", key = "npm:dev", label = "dev", cmd = "npm run dev" }) == true
		and tabs == 3 and #calls == before, "tabs " .. tabs)

	-- `dev_addr` in a site's configuration: Simul checks and opens an address
	-- on this machine or a private network only; for another host it starts
	-- the command. An address you type yourself is checked as you wrote it.
	local folders = 0
	local function run_site(dev_addr: string?, cmd: string): string
		folders += 1
		api.fs.read = function(path: string, _n: number): string?
			return if dev_addr ~= nil and string.find(path, "mkdocs.yml", 1, true) then "site_name: x\ndev_addr: '" .. dev_addr .. "'\n" else nil
		end
		answers = { res(0, "200 http://localhost:9/") }
		table.clear(opened)
		table.clear(toasts)
		local had_tabs, had_calls = tabs, #calls
		Runs.act(cx, { op = "run", cwd = "/site" .. folders, key = "docs", label = "docs", cmd = cmd })
		return "checks " .. (#calls - had_calls) .. " opened " .. #opened .. " toasts " .. #toasts .. " started " .. (tabs - had_tabs)
	end
	local started, checked = "checks 0 opened 0 toasts 0 started 1", "checks 1 opened 1 toasts 1 started 0"
	for _, dev_addr in {
		"site.example:80", "203.0.113.7:8000", "127.0.0.1@site.example", "10.site.example:80", "127.0.0.1.site.example",
		"site.local.example", "0177.0.0.1:8000", "0x7f.0.0.1:8000", "2130706433:8000", "0x7f000001:8000", "[0:0:0:0:0:ffff:0:1]:80", "172.32.0.1:80", "100.128.0.1:80",
		"[2001:db8::1]:80", "[::ffff:203.0.113.7]:80", "site.example\\@127.0.0.1", "{site.example,127.0.0.1}:80",
	} do
		local got = run_site(dev_addr, "mkdocs serve")
		check("start: a configured address off this network is not requested: " .. dev_addr, got == started, got)
	end
	for _, dev_addr in {
		"localhost:8000", "127.0.0.1:8100", "0.0.0.0:8000", "10.1.2.3:8000", "172.16.0.9:8000", "172.31.255.1:80",
		"100.64.0.1:8000", "169.254.3.4:8000", "[::1]:8000", "[::]:8000", "[fd12:3456::1]:8000", "[fe80::1]:8000", "Studio.local:8000",
		"docs.localhost:8000", "studio:8000", "[0:0:0:0:0:0:0:1]:8000",
	} do
		local got = run_site(dev_addr, "mkdocs serve")
		check("start: a configured address on this machine or network is checked: " .. dev_addr, got == checked and calls[#calls][#calls[#calls]] == "http://" .. dev_addr .. "/", got)
	end
	local typed_addr = run_site("127.0.0.1:8100", "mkdocs serve -a site.example:80")
	check("start: an address you typed is checked as before", typed_addr == checked and calls[#calls][#calls[#calls]] == "http://site.example:80/", typed_addr)
	getfenv(Runs.act).tern = nil
end

-- A relaunch: how long a kept run waits for a pane that is not there.
do
	local C = require("../lib/contracts")
	local store: { [string]: any } = {}
	local clock, tabs, listed = 1000, 0, false
	local api = {
		kv = { get = function(k: string): any return store[k] end, set = function(k: string, v: any) store[k] = v end },
		log = { warn = function(...) end },
		now = function(): number return 0 end,
		chrome = { refresh = function() end },
		fs = { exists = function(_p: string): boolean return true end, read = function(_p: string, _n: number): string? return nil end },
	}
	local cx: any = {
		window_key = function() return "main" end,
		run = function() end,
		layout = { new_tab = function(_self: any) tabs += 1; return 30 + tabs end, park = function() end, close = function() end },
		session = {
			-- Before the attach, only the launch's temporary tab.
			panes = function(): { any } return if listed then { { pane = 1 }, { pane = 2 } } else { { pane = 99 } } end,
			pane = function(_self: any, pane: number): any
				return if listed and pane > 30 then { program = "zsh", parked = true } else nil
			end,
		},
	}
	local env = getfenv(Runs.act)
	env.tern, env.os = api, { time = function(): number return clock end }
	local function relaunch(keys: { string })
		local runs = {}
		for i, key in keys do
			table.insert(runs, { id = key, cwd = "/p", key = key, label = key, cmd = "bun " .. key, pane = 6 + i, started = 1, status = "running", seen = true })
		end
		store[C.runs_key("main")] = { rev = 1, runs = runs }
		Runs.forget()
		listed = false
		Runs.tick(cx)
	end
	local function left(): string
		local out = {}
		for _, r in Runs.move_snapshot(cx, "/p") do table.insert(out, r.key) end
		table.sort(out)
		return table.concat(out, ",")
	end
	local function at(t: number)
		clock = t
		Runs.tick(cx)
	end

	relaunch({ "a" })
	at(1000 + Runs.ATTACH_S - 1)
	check("relaunch: a window that has not joined its daemon waits for the run's pane", left() == "a", left())
	at(1000 + Runs.ATTACH_S)
	check("relaunch: but not for ever", left() == "", left())

	clock = 2000
	relaunch({ "a", "b", "c" })
	listed = true
	at(2100)
	at(2100 + Runs.GRACE_S - 1)
	check("relaunch: once the window lists panes, the others have a short grace", left() == "a,b,c", left())
	Runs.act(cx, { op = "stop", run = "c" })
	check("relaunch: Stop drops a run whose pane is not there", left() == "a,b", left())
	Runs.act(cx, { op = "run", cwd = "/p", key = "a", label = "a", cmd = "bun a" })
	check("relaunch: Run starts that command again", tabs == 1 and left() == "a,b", left() .. " tabs " .. tabs)
	at(2100 + Runs.GRACE_S)
	check("relaunch: after the grace a missing pane takes its run, and no folder move waits on it", left() == "a", left())

	-- A slow daemon: the window joins it well past the grace.
	clock = 2500
	relaunch({ "a" })
	at(2509)
	at(2512)
	Runs.act(cx, { op = "stop", run = "a" })
	check("relaunch: before a slow attach, neither a poll nor Stop drops the run", left() == "a", left())
	listed = true
	at(2513)
	check("relaunch: and it stays through the attach", left() == "a", left())

	clock = 3000
	relaunch({ "a" })
	listed = true
	at(3001)
	check("relaunch: the first poll that lists a pane drops nothing", left() == "a", left())
	at(3001 + Runs.GRACE_S)
	check("relaunch: a second one past the grace does", left() == "", left())

	-- A silent daemon: the window lists its own two panes, but no run's. What
	-- the daemon's host half last stored says which panes live on.
	local KEY = require("../lib/daemon_panes").KEY
	local toasts = {}
	cx.toast = function(_self: any, _kind: string, title: string) table.insert(toasts, title) end
	store[KEY] = { panes = { 7, 8 } }
	clock = 4000
	relaunch({ "a", "b", "c" }) -- c's pane 9 is closed
	listed = true
	at(4001)
	at(4001 + Runs.ATTACH_S)
	check("silent daemon: its runs stay past every wait, a closed one goes", left() == "a,b", left())
	local before = tabs
	local run_a = { op = "run", cwd = "/p", key = "a", label = "a", cmd = "bun a" }
	local stopped, why = Runs.act(cx, { op = "stop", run = "a" })
	check("silent daemon: Stop keeps the run and says why", stopped == false and why ~= nil and left() == "a,b", left())
	check("silent daemon: so does Close", Runs.act(cx, { op = "close", run = "a" }) == false and left() == "a,b", left())
	check("silent daemon: Run does not start it again", Runs.act(cx, run_a) == false and tabs == before, "tabs " .. tabs)
	check("silent daemon: Stop all says that some go on", Runs.act(cx, { op = "stop-all" }) == false)
	Runs.widget_action({ widget = Runs.WIDGET, row = "a", act = "stop" }, cx)
	check("silent daemon: a widget button says so too", #toasts == 1 and left() == "a,b", table.concat(toasts, ","))

	-- Tern stays open: the pane was listed until the daemon went silent, and an
	-- act can come before any poll sees that.
	local pane_of, panes_of = cx.session.pane, cx.session.panes
	-- The window shows pane `shown` of the daemon's, or only its own two.
	local function shows(shown: number?)
		cx.session.panes = function(): { any } return { { pane = 1 }, { pane = shown or 2 } } end
		cx.session.pane = function(_self: any, pane: number): any return if pane == shown then { program = "zsh", parked = true } else nil end
	end
	clock = 5000
	relaunch({ "a" })
	listed = true
	shows(7)
	at(5001)
	shows(nil)
	check("silent daemon: Stop just after it, before a poll", Runs.act(cx, { op = "stop", run = "a" }) == false and left() == "a", left())
	at(5004)
	at(5300)
	check("silent daemon: a run listed before stays", left() == "a", left())
	shows(7)
	at(5303)
	check("silent daemon: back again, it is still there", left() == "a", left())
	shows(8)
	at(5306)
	check("silent daemon: back again, a pane listed late keeps its run", left() == "a", left())
	check("silent daemon: and Stop leaves it", Runs.act(cx, { op = "stop", run = "a" }) == false and left() == "a", left())
	shows(7)
	at(5309)
	-- The window shows the daemon's pane 8; 7 moved to another window.
	shows(8)
	at(5320)
	check("a pane that moved to another window takes its run at once", left() == "", left())

	clock = 5400
	relaunch({ "a" })
	listed = true
	shows(nil)
	at(5401)
	store[KEY] = { panes = { 8 } }
	at(5404)
	at(5404 + Runs.GRACE_S)
	check("a pane that closed while the daemon was silent takes its run", left() == "", left())
	store[KEY] = { panes = { 7 } }
	clock = 5500
	relaunch({ "a" })
	listed = true
	local get = api.kv.get
	api.kv.get = function(k: string): any return if k == KEY then error("busy") else get(k) end
	at(5501)
	at(5900)
	check("a daemon list that cannot be read drops no run", left() == "a", left())
	api.kv.get = get

	-- The daemon goes silent while curl looks at a site server's address.
	clock = 6000
	store[KEY] = { panes = { 7 } }
	relaunch({})
	listed = true
	shows(nil)
	local answer: any = nil
	api.process = { run = function(_argv: any, _opts: any, done: any) answer = done end }
	before = tabs
	local site = { op = "run", cwd = "/p", key = "docs", label = "docs", cmd = "mkdocs serve" }
	Runs.act(cx, site)
	store[C.runs_key("main")] = { rev = 9, runs = { { id = "d", cwd = "/p", key = "docs", label = "docs", cmd = "mkdocs serve", pane = 7, started = 1, status = "running", seen = true } } }
	Runs.forget()
	Runs.load(cx)
	answer({ status = 7, stdout = "" }, cx)
	check("silent daemon: a check on its way starts no second run", tabs == before, "tabs " .. tabs)
	cx.session.pane, cx.session.panes = pane_of, panes_of
	Runs.forget()
	env.tern, env.os = nil, nil
end

-- Your pins: a folder move rekeys kv `run_pins_v1` in a window
-- (lib/move_keys.luau). The roster's copy follows it, and a pin, unpin or
-- move up goes to the window, which writes it after `Kv.check` puts back a
-- rekey that another process's write lost (simul-b72ea9ea6b58c4ed,
-- simul-88aa16a7f484bad9).

do
	local function encode(v: any): string
		if type(v) ~= "table" then return string.format("%q", tostring(v)) end
		local keys, out = {}, {}
		for k in v do table.insert(keys, k) end
		table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
		for _, k in keys do table.insert(out, tostring(k) .. ":" .. encode(v[k])) end
		return "{" .. table.concat(out, ",") .. "}"
	end
	local store: { [string]: any } = { run_pins_v1 = { ["/w/old"] = { "npm:dev" } } }
	local api = {
		kv = { get = function(k: string): any return store[k] end, set = function(k: string, v: any) store[k] = v end },
		json = { encode = encode },
		fs = { exists = function(path: string): boolean return path ~= "/w/old" end },
	}

	-- The roster: it reads the pins by value and sends every change.
	getfenv(RunLayer.look).tern = api
	RunLayer.set({}, {}, nil)
	RunLayer.look()
	store.run_pins_v1 = { ["/w/new"] = { "npm:dev", "npm:test" } }
	check("pins: the tick sees a folder move's rewrite", RunLayer.look() == true)
	check("pins: a tick with nothing new reports no change", RunLayer.look() == false)
	local sent: { any } = {}
	local hooks = { send = function(p: any) table.insert(sent, p) end, ui = nil }
	local before = store.run_pins_v1
	RunLayer.page_act("pin|npm:lint|/w/new", hooks)
	RunLayer.page_act("unpin|npm:dev|/w/new", hooks)
	RunLayer.page_act("up|npm:test|/w/new", hooks)
	RunLayer.page_act("up|npm:dev|/w/new", hooks)
	check("pins: the roster sends pin, unpin and up (with the pin above) to its window and writes nothing",
		#sent == 3 and sent[1].op == "pin" and sent[1].on == true and sent[1].key == "npm:lint" and sent[1].cwd == "/w/new"
			and sent[2].op == "pin" and sent[2].on == false and sent[3].op == "up" and sent[3].before == "npm:dev" and store.run_pins_v1 == before)
	getfenv(RunLayer.look).tern = nil
	RunLayer.set({}, {}, {})

	-- The window: it writes them.
	local cx = { window_key = function() return "main" end }
	getfenv(Runs.act).tern = api
	local function pins(): string return encode(store.run_pins_v1) end
	check("pins: a pin adds the command last", Runs.act(cx, { op = "pin", cwd = "/w/new", key = "npm:test", on = true }) == true
		and table.concat(store.run_pins_v1["/w/new"], ",") == "npm:dev,npm:test", pins())
	-- Tern can protect a kv table's metatable.
	local locked = { __metatable = "locked" }
	store.run_pins_v1 = setmetatable({ ["/w/new"] = setmetatable({ "npm:dev", "npm:test" }, locked) }, locked)
	Runs.act(cx, { op = "up", cwd = "/w/new", key = "npm:test", before = "npm:dev" })
	check("pins: up moves a pin above the one named, protected tables too", table.concat(store.run_pins_v1["/w/new"], ",") == "npm:test,npm:dev", pins())
	Runs.act(cx, { op = "up", cwd = "/w/new", key = "npm:test", before = "npm:dev" })
	check("pins: the same up delivered twice moves it once", table.concat(store.run_pins_v1["/w/new"], ",") == "npm:test,npm:dev", pins())
	local ok_gone = Runs.act(cx, { op = "pin", cwd = "/w/old", key = "npm:dev", on = true })
	check("pins: a pin for a folder a move retired writes nothing", ok_gone == false and store.run_pins_v1["/w/old"] == nil, pins())
	Runs.act(cx, { op = "pin", cwd = "/w/new", key = "npm:test", on = true })
	check("pins: a pin delivered again keeps its place", table.concat(store.run_pins_v1["/w/new"], ",") == "npm:test,npm:dev", pins())
	local ok_bad = Runs.act(cx, { op = "pin", cwd = "/w/new", key = "npm:test", on = "yes" })
	check("pins: a pin with no clear on or off changes nothing", ok_bad == false and table.concat(store.run_pins_v1["/w/new"], ",") == "npm:test,npm:dev", pins())
	Runs.act(cx, { op = "pin", cwd = "/w/new", key = "npm:test", on = false })
	check("pins: unpin takes it out", table.concat(store.run_pins_v1["/w/new"], ",") == "npm:dev", pins())
	-- A folder move's rekey in this window, then another process's write
	-- that loses it: the old map and the old stamp come back.
	local old_map, old_stamp = store.run_pins_v1, store["run_pins_v1~w"]
	Kv.shared(api, "run_pins_v1", { ["/w/moved"] = { "npm:dev" } })
	store.run_pins_v1, store["run_pins_v1~w"] = old_map, old_stamp
	Runs.act(cx, { op = "pin", cwd = "/w/x", key = "npm:a", on = true })
	check("pins: a pin after a lost rekey keeps the rekey",
		store.run_pins_v1["/w/new"] == nil and store.run_pins_v1["/w/moved"] ~= nil and store.run_pins_v1["/w/x"] ~= nil, pins())
	-- A move that another window runs keeps its repair guard there: no pin
	-- writes, in any folder, until the move ends, unless its folder did not
	-- move (simul-b84740ea38f74372).
	local Move = require("../lib/folder_move")
	getfenv(Move.active_fence).tern = api
	local function moving(fields: any)
		local r: any = { id = "m", phase = "resuming", from = "/w/a", to = "/w/b", agents = {} }
		for k, v in fields do r[k] = v end
		store.folder_moves_v1 = { active = r }
	end
	moving({ disk = { outcome = "success" } })
	local held = store.run_pins_v1
	local ok_moving = Runs.act(cx, { op = "pin", cwd = "/w/x", key = "npm:b", on = true })
	check("pins: no pin writes while a folder move may still rekey them", ok_moving == false and store.run_pins_v1 == held, pins())
	moving({ phase = "stopping" })
	check("pins: nor before the folder moved", Runs.act(cx, { op = "pin", cwd = "/w/x", key = "npm:b", on = true }) == false and store.run_pins_v1 == held, pins())
	-- `keys` says the rekey ran, not that its write survived.
	moving({ disk = { outcome = "success" }, keys = true })
	check("pins: nor after the move's record notes the rekey", Runs.act(cx, { op = "pin", cwd = "/w/x", key = "npm:b", on = true }) == false
		and store.run_pins_v1 == held, pins())
	moving({ phase = "rollback-blocked", disk = { outcome = "refused", rollback = {} } })
	check("pins: a move whose folder did not move holds no pin back", Runs.act(cx, { op = "pin", cwd = "/w/x", key = "npm:b", on = true }) == true
		and table.concat(store.run_pins_v1["/w/x"], ",") == "npm:a,npm:b", pins())
	store.folder_moves_v1 = {}
	check("pins: a pin writes once the move ended", Runs.act(cx, { op = "pin", cwd = "/w/x", key = "npm:c", on = true }) == true
		and table.concat(store.run_pins_v1["/w/x"], ",") == "npm:a,npm:b,npm:c", pins())

	-- Your own commands: a failed read is not an empty map, a lost rekey is
	-- put back first, and none are written while a move rekeys them.
	local toasts: { string } = {}
	local typed = "lint: make lint"
	local pcx: any = { window_key = function() return "main" end,
		prompt = function() return { next = function(_self: any, done: (string?, string?, any) -> ())
			done(typed, nil, { toast = function(_t: any, _level: string, title: string) table.insert(toasts, title) end })
		end } end }
	local function cmds(): string return encode(store.run_cmds_v1) end
	store.run_cmds_v1 = { ["/w/a"] = { { label = "docs", cmd = "zensical serve" } }, ["/w/x"] = { { label = "test", cmd = "make test" } } }
	local held_cmds = store.run_cmds_v1
	local get = api.kv.get
	api.kv.get = function(k: string): any
		if k == "run_cmds_v1" then error("Too many open files") end
		return get(k)
	end
	Runs.act(pcx, { op = "add", cwd = "/w/x" })
	check("commands: a failed read adds nothing, keeps every folder's commands and says so",
		store.run_cmds_v1 == held_cmds and #toasts == 1, cmds())
	local ok_forget = Runs.act(pcx, { op = "forget", cwd = "/w/x", label = "test" })
	check("commands: nor does it forget one", ok_forget == false and store.run_cmds_v1 == held_cmds, cmds())
	api.kv.get = get
	moving({ disk = { outcome = "success" } })
	Runs.act(pcx, { op = "add", cwd = "/w/x" })
	ok_forget = Runs.act(pcx, { op = "forget", cwd = "/w/x", label = "test" })
	check("commands: nothing is written while a folder move may still rekey them",
		ok_forget == false and store.run_cmds_v1 == held_cmds and #toasts == 2, cmds())
	store.folder_moves_v1 = {}
	Kv.shared(api, "run_cmds_v1", held_cmds)
	local old_cmds, old_cmd_stamp = store.run_cmds_v1, store["run_cmds_v1~w"]
	Kv.shared(api, "run_cmds_v1", { ["/w/moved"] = { { label = "docs", cmd = "zensical serve" } } })
	store.run_cmds_v1, store["run_cmds_v1~w"] = old_cmds, old_cmd_stamp
	Runs.act(pcx, { op = "add", cwd = "/w/x" })
	check("commands: a command added after a lost rekey keeps the rekey",
		store.run_cmds_v1["/w/a"] == nil and store.run_cmds_v1["/w/moved"] ~= nil and store.run_cmds_v1["/w/x"][1].label == "lint", cmds())
	getfenv(Move.active_fence).tern = nil
	getfenv(Runs.act).tern = nil
end

-- Runs: the pane's state, the URL, a typed command ----------------------------------

do
	local r: any = { id = "1-dev", cwd = "/p", key = "dev", label = "dev", cmd = "npm run dev", pane = 1, started = 100, status = "starting", prev = "" }
	check("a run that is gone", Runs.step(r, nil, 101) == false)
	Runs.step(r, { running = { line = "npm run dev:docs", ms = 10 } }, 101)
	check("a command you typed is not the run's", r.status == "starting")
	Runs.step(r, { running = { line = "builtin cd -q -- '/p' && {$\nnpm run dev:docs$\n}", ms = 10 } }, 101)
	check("another command in Simul's group is not the run's either", r.status == "starting")
	Runs.step(r, { running = { line = "builtin cd -q -- '/p' && {$\nnpm run dev$\n}", ms = 10 } }, 101)
	check("starting, then running on Simul's own line", r.status == "running" and r.seen == true)
	Runs.step(r, { at_prompt = true, last = { line = "x", status = 1, took_ms = 900 } }, 105)
	check("ended with a status other than 0: failed", r.status == "failed" and r.code == 1 and r.ended == 105)
	local s: any = { id = "2-dev", cwd = "/p", key = "dev", label = "dev", cmd = "x", pane = 2, started = 100, status = "running", seen = true, stopping = true, prev = "" }
	Runs.step(s, { last = { line = "x", status = 0, took_ms = 9 } }, 110)
	check("ended after Stop: stopped", s.status == "stopped")
	local old: any = { id = "3", cwd = "/p", key = "k", label = "k", cmd = "x", pane = 3, started = 100, status = "starting", prev = "x\0" .. "0\0" .. "5" }
	Runs.step(old, { last = { line = "x", status = 0, took_ms = 5 } }, 110)
	check("the pane's earlier command does not end a new run", old.status == "starting")
	local done: any = { id = "4", cwd = "/p", key = "k", label = "k", cmd = "x", pane = 4, started = 100, status = "done", ended = 120, seen = true, prev = "" }
	Runs.step(done, { running = { line = "vim", ms = 5 } }, 130)
	check("a program started later in an ended run's shell does not revive the run", done.status == "done")
	local boot: any = { id = "6", cwd = "/p", key = "boot", label = "boot", status = "starting" }
	local boot_text, _, boot_mark = RunLayer.state_line(boot, 180)
	local done_text, _, done_mark = RunLayer.state_line(done, 180)
	local stop_text, _, stop_mark = RunLayer.state_line(s, 180)
	check("run rows use a mark for starting and keep the age of finished runs",
		boot_text == nil and boot_mark == "play" and done_text == "1m ago" and done_mark == "check" and stop_text == "1m ago" and stop_mark == "stop")
	local fresh: any = { id = "7", cwd = "/p", key = "k", label = "k", status = "done", started = 100, ended = 150 }
	local long: any = { id = "8", cwd = "/p", key = "k", label = "k", status = "running", started = 180 - 9 * 86400 }
	check("run ages write as the roster's: now, not just now, and weeks past a week",
		RunLayer.state_line(fresh, 180) == "now" and RunLayer.state_line(long, 180) == "running 1w")
	local card = Runs.widget_view({ done, boot, r, s, long }).card
	check("the widget groups runs by status and counts each group",
		card[1].heading and card[1].text == "Running" and card[1].label == "2"
		and card[4].heading and card[4].text == "Failed" and card[4].label == "1"
		and card[6].heading and card[6].text == "Ended" and card[6].label == "2")
	check("only run rows have ids and buttons", card[1].id == nil and card[1].actions == nil
		and card[2].id == boot.id and card[3].id == long.id and card[3].actions[2].id == "stop"
		and card[5].id == r.id and card[5].actions[2].id == "close")
	check("the widget omits state words but keeps the finished runs' ages", card[2].text == "" and card[2].tone == "accent"
		and card[7].text:match("^%d+%a+ ago$") ~= nil and card[7].tone == "muted" and card[8].tone == "warn")
	local only_failed = Runs.widget_view({ r }).card
	check("the widget skips empty sections", #only_failed == 2 and only_failed[1].text == "Failed" and only_failed[2].id == r.id)
	check("ended runs alone do not show the widget", Runs.widget_view({ done, s }) == nil)
	local many = table.create(30, long)
	table.insert(many, r)
	local full = Runs.widget_view(many).card
	check("30 running plus one failed keep all actions without headings",
		#full == 31 and full[1].id == long.id and full[30].id == long.id and full[31].id == r.id
		and full[31].actions[1].id == "log" and full[31].actions[2].id == "close")
	local tight = table.create(29, r)
	table.insert(tight, long)
	table.insert(tight, boot)
	local limited = Runs.widget_view(tight).card
	check("29 failed plus two running keep both Log and Stop buttons in the original order",
		#limited == 31 and limited[1].id == r.id and limited[29].id == r.id
		and limited[30].id == long.id and limited[31].id == boot.id
		and limited[30].actions[1].id == "log" and limited[30].actions[2].id == "stop"
		and limited[31].actions[1].id == "log" and limited[31].actions[2].id == "stop")
	table.remove(tight, 1)
	local exact = Runs.widget_view(tight).card
	check("headings stay when every row fits exactly", #exact == 32 and exact[1].text == "Running"
		and exact[2].id == long.id and exact[3].id == boot.id and exact[4].text == "Failed" and exact[32].id == r.id)
	local history = table.create(30, done)
	table.insert(history, r)
	table.insert(history, long)
	table.insert(history, boot)
	local past = Runs.widget_view(history).card
	check("overflow keeps the first 32 runs, including ended runs", #past == 32 and past[1].id == done.id
		and past[30].id == done.id and past[31].id == r.id and past[32].id == long.id)
	local mine: any = { id = "5", cwd = "/p", key = "k", label = "k", cmd = "zensical serve", pane = 5, started = 100, status = "running", seen = true, prev = "" }
	Runs.step(mine, { running = { line = "vim notes.md", ms = 5 }, last = { line = "zensical serve", status = 0, took_ms = 9 } }, 130)
	check("another program in the run's shell: the run ended", mine.status == "done")

	check("zensical's address", Runs.url_in({ "Serving /p/site on http://localhost:8000", "Build started" }) == "http://localhost:8000")
	check("vite's address, colours and 0.0.0.0", Runs.url_in({ "  ➜  Local:   \27[36mhttp://0.0.0.0:5173/\27[39m" }) == "http://localhost:5173/")
	check("no address off this machine", Runs.url_in({ "see https://example.com/docs" }) == nil)
	check("no host that only starts with localhost", Runs.url_in({ "http://localhost.evil.example:8000/" }) == nil)
	check("no user part before a local host", Runs.url_in({ "http://localhost@evil.example/" }) == nil and Runs.url_in({ "http://me@localhost:8000/" }) == nil)
	check("127.0.0.1 with its port", Runs.url_in({ "Listening on http://127.0.0.1:4000" }) == "http://127.0.0.1:4000")
	check("a sentence's period is no part of the address", Runs.url_in({ "Open http://localhost:3000." }) == "http://localhost:3000")
	check("digits after a bracketed host need a colon", Runs.url_in({ "http://[::1]99.evil/" }) == nil and Runs.url_in({ "http://[::1]:8080/" }) == "http://localhost:8080/")

	local l, c = Runs.parse("docs: zensical serve --dev-addr 127.0.0.1:8001")
	check("`name: command`", l == "docs" and c == "zensical serve --dev-addr 127.0.0.1:8001")
	local l2, c2 = Runs.parse("  npm run dev  ")
	check("a bare command is named by its first words", l2 == "npm run" and c2 == "npm run dev")
	check("a command with a tab is refused", Runs.parse("make\tx") == nil)
end

do
	local cwd = "/w/live"
	local run = { id = "1-docs", cwd = cwd, key = "docs", label = "docs", cmd = "mkdocs serve", pane = 1,
		started = 10, status = "running", parked = false }
	local store: { [string]: any } = {
		["runs_v1:main"] = { rev = 1, at = 10, runs = { run } },
		run_cmds_v1 = { [cwd] = "broken" }, run_pins_v1 = { [cwd] = 1 },
	}
	local unreadable = false
	getfenv(RunLayer.look).tern = {
		kv = { get = function(key: string): any
			if key == "runs_v1:main" and unreadable then error("read failed") end
			return store[key]
		end },
		json = { encode = function(): string return "stored" end },
	}
	RunLayer.fixture = function() return {} end
	RunLayer.set({}, {}, {})
	RunLayer.look()
	unreadable = true
	store["runs_v1:2"] = { rev = 1, at = 20, runs = {
		{ cwd = cwd, key = "docs" },
		{ id = "2-test", cwd = cwd, key = "test", label = "test", cmd = "make test", pane = 2,
			started = 12, status = "failed", ended = 20, code = 0 },
	} }
	RunLayer.look()
	local main = RunLayer.fact(cwd, 30, false, "main")
	local other = RunLayer.fact(cwd, 30, false, "2")
	check("runs: a failed window read retains its visible terminal while another window reports a failure",
		main ~= nil and main.lines.running[1].actions[1].kind == "hide"
		and other ~= nil and other.bits[1].text == "test ✗0" and #other.lines.failed == 1)
	unreadable = false
	store["runs_v1:main"] = { rev = 2, at = 30, runs = {} }
	RunLayer.look()
	check("runs: a confirmed empty window removes only its own runs",
		RunLayer.fact(cwd, 30, false, "main") == nil and RunLayer.fact(cwd, 30, false, "2") ~= nil)
	RunLayer.fixture = nil
	getfenv(RunLayer.look).tern = nil
	RunLayer.set({}, {}, {})
end

-- The folders' files, read outside the render -------------------------------------

-- A render that makes a file call waits with the whole window when the mount
-- hangs: this api has no `fs` at all, and its process answers when the test says so.
do
	local runs: { any } = {}
	local api = {
		runtime = { os = "macos" },
		kv = { get = function(): any return nil end },
		json = { encode = function(): string return "" end, decode = io({}).decode },
		process = { run = function(argv: { string }, opts: any, done: any)
			local folders, from = {}, table.find(argv, "sh") :: number
			for i = from + 1, #argv do table.insert(folders, argv[i]) end
			table.insert(runs, { folders = folders, opts = opts, done = done })
		end },
	}
	local clock = 5000
	getfenv(RunLayer.look).tern = api
	getfenv(RunLayer.look).os = { time = function() return clock end }
	RunLayer.set({}, {}, {})
	local function pkg(name: string): string
		local text = '{"scripts":{"' .. name .. '":"x"}}'
		return "f " .. #text .. " package.json\n" .. text .. "e\n"
	end
	local function buttons(cwd: string): string return labels((RunLayer.commands(cwd))) end

	check("files: a folder not read yet shows no commands", RunLayer.fact("/w/a", clock, false, "main") == nil and buttons("/w/b") == "")
	check("files: the page says so", select(2, RunLayer.commands("/w/a")) == false)
	local page = RunLayer.page_card("/w/a", { folders = { "/w/a" }, window = "main", now = clock,
		block = function(_: string, _: string, rows: { any }): any return rows end,
		setting = function(): any return {} end, button = function(): any return {} end } :: any)
	check("files: the page card says that it has not read them", (function()
		for _, row in page do
			if row.p ~= nil and row.p.text == "Simul has not read this folder's files yet." then return true end
		end
		return false
	end)())
	RunLayer.look()
	check("files: one process reads every folder, with a limit and off the mount",
		#runs == 1 and table.concat(runs[1].folders, " ") == "/w/a /w/b" and runs[1].opts.timeout_ms == RunLayer.READ_MS and runs[1].opts.cwd == "/")
	RunLayer.commands("/w/c")
	clock += 50
	RunLayer.look()
	check("files: no second process while one hangs", #runs == 1)
	runs[1].done({ status = 0, stdout = pkg("dev") .. "e\n" })
	local told = RunLayer.look()
	check("files: a folder asked for meanwhile is read next", #runs == 2 and table.concat(runs[2].folders, " ") == "/w/c")
	runs[2].done({ status = 0, stdout = "e\n" })
	check("files: the answer shows at the next tick", told and buttons("/w/a") == "dev"
		and select(2, RunLayer.commands("/w/b")) == true)
	RunLayer.look()
	check("files: then nothing new", RunLayer.look() == false)

	local function round(out: string, status: number?): string
		clock += 61
		for _, cwd in { "/w/a", "/w/b", "/w/c" } do RunLayer.commands(cwd) end
		RunLayer.look()
		local run = runs[#runs]
		run.done({ status = status or 0, stdout = out })
		return table.concat(run.folders, " ")
	end
	local before = #runs
	clock += 5
	RunLayer.commands("/w/a")
	RunLayer.look()
	check("files: not again within a minute", #runs == before)
	check("files: a folder that hangs keeps its commands", round('f 99 package.json\n{"scr', -1) == "/w/a /w/b /w/c" and buttons("/w/a") == "dev")
	check("files: it goes last, and the others are read at once", (function()
		clock += 1
		for _, cwd in { "/w/a", "/w/b", "/w/c" } do RunLayer.commands(cwd) end
		RunLayer.look()
		runs[#runs].done({ status = 0, stdout = pkg("b") .. pkg("c") })
		return table.concat(runs[#runs].folders, " ") == "/w/b /w/c" and buttons("/w/b") == "b" and buttons("/w/c") == "c"
	end)())
	round(pkg("b") .. pkg("c"), -1)
	clock += 61
	RunLayer.commands("/w/a")
	RunLayer.look()
	runs[#runs].done({ status = 0, stdout = "e\n" })
	RunLayer.look()
	check("files: a folder that is gone has no commands", runs[#runs].folders[1] == "/w/a" and buttons("/w/a") == "")
	local run = api.process.run
	api.process.run = function() error("no process") end
	clock += 61
	RunLayer.commands("/w/b")
	RunLayer.commands("/w/first")
	RunLayer.look()
	check("files: a process that does not start keeps the commands", buttons("/w/b") == "b")
	api.process.run = run
	clock += 61
	RunLayer.look()
	local retry = runs[#runs]
	local reply = {}
	for _, folder in retry.folders do table.insert(reply, if folder == "/w/first" then pkg("new") else "e\n") end
	retry.done({ status = 0, stdout = table.concat(reply) })
	check("files: the first read survives a failed launch even without a second render", buttons("/w/first") == "new")
	-- A folder that stopped a read waits twice as long and goes last, until a
	-- read of it is whole again.
	RunLayer.set({}, {}, {})
	local function read(out: string, status: number, after: number): string
		clock += after
		RunLayer.commands("/w/h")
		RunLayer.commands("/w/o")
		local n = #runs
		RunLayer.look()
		if #runs == n then return "" end
		runs[#runs].done({ status = status, stdout = out })
		return table.concat(runs[#runs].folders, " ")
	end
	read(pkg("dev") .. pkg("old"), 0, 0)
	read("f 0 mkdocs.yml\nx\n" .. pkg("new"), 0, 61)
	check("files: a read error discards partial facts but keeps the last commands", buttons("/w/h") == "dev")
	check("files: the next folder still gets its own commands", buttons("/w/o") == "new")
	read(pkg("new") .. pkg("fixed"), 0, 121)
	check("files: the next successful read replaces the retained commands", buttons("/w/h") == "fixed")
	RunLayer.set({}, {}, {})
	read("", -1, 0)
	read("e\n", 0, 1)
	check("files: a folder that stopped a read is not due after a minute", read("e\n", 0, 61) == "/w/o")
	check("files: then it is read last", read("e\ne\n", 0, 61) == "/w/o /w/h")
	check("files: after a whole read it is due in a minute again", read("e\ne\n", 0, 61) == "/w/h /w/o")
	getfenv(RunLayer.look).tern, getfenv(RunLayer.look).os = nil, os
	RunLayer.set({}, {}, {})
end

T.done()
