import { afterAll, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import {
	canonicalSpheresFile, classify, NO_MODEL, Overrides, planPolicy, policyOverrides, POLICY_IDS, spheresFileFrom, ReplaceError, modelAllowed,
	startState, toolPaths, transition, type ClassContext, type PathClass, type SettingHandle, type ToolPath,
} from "../src/index.ts";
import { fakeRoles, name } from "./roles.ts";

// Each guard of the touch engine is pinned by one test here: scripts/mutate.ts changes the guard and
// requires that exactly its test fails. Keep a guard's cases inside its own test.

const HOME = "/h";
const CWD = "/w/dev/pub/r";

/** toolPaths with a fake disk: `have` lists the absolute paths that exist. */
function paths(tool: string, input: unknown, have: string[] = [], cwd = CWD): string[] {
	const exists = new Set(have);
	return toolPaths(tool, input, cwd, { home: HOME, exists: p => exists.has(p) }).map(p => `${p.tree ? "tree " : ""}${p.path}`);
}

describe("paths of a tool call", () => {
	test("read selectors and a read query are peeled", () => {
		expect(paths("read", { path: "/a/b.ts:50-80" })).toEqual(["/a/b.ts"]);
		expect(paths("read", { path: "src/a.ts:raw:1-5" })).toEqual([`${CWD}/src/a.ts`]);
		expect(paths("read", { path: "src/a.ts:1-30,:-30" })).toEqual([`${CWD}/src/a.ts`]);
		expect(paths("read", { path: "/a/b.ts:-20" })).toEqual(["/a/b.ts"]);
		expect(paths("read", { path: "/a/b.ts:12:5" })).toEqual(["/a/b.ts"]);
		expect(paths("read", { path: "data.json?q=.items" })).toEqual([`${CWD}/data.json`]);
		expect(paths("grep", { pattern: "x", paths: ["/b:10"] })).toEqual(["tree /b"]);
	});

	test("an existing literal path wins over a selector or a glob reading", () => {
		expect(paths("read", { path: "/a/b:50" }, ["/a/b:50"])).toEqual(["/a/b:50"]);
		expect(paths("grep", { pattern: "x", path: "apps/[id]/page.tsx" }, [`${CWD}/apps/[id]/page.tsx`])).toEqual([`tree ${CWD}/apps/[id]/page.tsx`]);
	});

	test("an archive member or a database row is its file", () => {
		expect(paths("read", { path: "/public/data.db:users" }, ["/public/data.db"])).toEqual(["/public/data.db"]);
		expect(paths("read", { path: "/x/a.zip:dir/f.txt:1-5" }, ["/x/a.zip"])).toEqual(["/x/a.zip"]);
		expect(paths("write", { path: "/public/data.db:users:3", content: "{}" }, ["/public/data.db"])).toEqual(["/public/data.db"]);
		expect(paths("edit", { path: "/x/a.zip:dir/f", input: "" }, ["/x/a.zip"])).toEqual(["/x/a.zip"]);
	});

	test("~, a relative path and a bare / resolve against the session", () => {
		expect(paths("read", { path: "~/notes/x.md" })).toEqual(["/h/notes/x.md"]);
		expect(paths("read", { path: "../other/./x.ts" })).toEqual(["/w/dev/pub/other/x.ts"]);
		expect(paths("read", { path: "/" })).toEqual([CWD]);
		expect(paths("bash", { command: "ls", cwd: "/" })).toEqual([CWD]); // omp resolveCommandCwd
		expect(paths("read", { path: ' "/a b/c.ts" ' })).toEqual(["/a b/c.ts"]);
		expect(paths("read", { path: "@/abs/x" })).toEqual(["/abs/x"]);
		expect(paths("read", { path: ":/abs/x" })).toEqual(["/abs/x"]);
		expect(paths("read", { path: "file:///a/b%20c.txt" })).toEqual(["/a/b c.txt"]);
		expect(paths("read", { path: "x.ts" }, [], "relative/cwd")).toEqual([]);
	});

	test("the file fields of lsp, debug and generate_image resolve against the session", () => {
		const near = "/w/dev/pub/b";
		expect(paths("lsp", { action: "symbols", file: "../b/x.ts" })).toEqual([`${near}/x.ts`]);
		expect(paths("lsp", { action: "diagnostics", file: "../b/**/*.ts" })).toEqual([`tree ${near}`]);
		expect(paths("lsp", { action: "diagnostics", file: "a.ts;../b/x.ts" })).toEqual([`tree ${CWD}/a.ts`, `tree ${near}/x.ts`]);
		expect(paths("lsp", { action: "diagnostics", file: "a.ts;../b/**/*.ts" })).toEqual([`tree ${CWD}/a.ts`, `tree ${near}`]);
		expect(paths("tts", { text: "hi", output_path: "../b/say.wav" })).toEqual([`${near}/say.wav`]);
		expect(paths("lsp", { action: "rename_file", file: "x.ts", new_name: "../b/y.ts" })).toEqual([`${CWD}/x.ts`, `${near}/y.ts`]);
		expect(paths("lsp", { action: "rename", file: "x.ts", new_name: "other" })).toEqual([`${CWD}/x.ts`]);
		expect(paths("lsp", { action: "symbols", file: "*", query: "name" })).toEqual([]);
		expect(paths("debug", { action: "launch", cwd: "../b", program: "app" })).toEqual([near, `${near}/app`]);
		expect(paths("debug", { action: "set_breakpoint", file: "../b/main.c", line: 3 })).toEqual([`${near}/main.c`]);
		expect(paths("generate_image", { subject: "a cat", input: [{ path: "../b/cat.png" }, { data: "AAAA" }] })).toEqual([`${near}/cat.png`]);
	});

	test("internal URLs and web URLs are not paths", () => {
		for (const p of ["local://notes.md", "skill://x", "artifact://7", "xd://ast_edit", "https://example.com/a", "www.example.com/a", "@local://x"])
			expect(paths("read", { path: p })).toEqual([]);
		expect(paths("write", { path: "xd://ast_edit", content: "{}" })).toEqual([]);
		expect(paths("grep", { pattern: "x", path: "artifact://1;artifact://2" })).toEqual([]);
		// a `;` list of a URL and an existing path keeps the path
		expect(paths("read", { path: "https://x.org/a;/a/x" }, ["/a/x"])).toEqual(["/a/x"]);
	});

	test("lists split as omp splits them", () => {
		expect(paths("read", { path: "/a/x;/b/y" })).toEqual(["/a/x", "/b/y"]);
		// a comma list splits when some part exists; white space only when every part does
		expect(paths("read", { path: "/a/x,/b/y" }, ["/a/x"])).toEqual(["/a/x", "/b/y"]);
		expect(paths("read", { path: "/a/x,/b/y" })).toEqual(["/a/x,/b/y"]);
		expect(paths("read", { path: "/a/x /b/y" }, ["/a/x", "/b/y"])).toEqual(["/a/x", "/b/y"]);
		expect(paths("read", { path: "/a/x /b/y" }, ["/a/x"])).toEqual(["/a/x /b/y"]);
		// a real path with a space or a semicolon stays whole
		expect(paths("read", { path: "/h/Library/Application Support/x" }, ["/h/Library/Application Support/x"])).toEqual(["/h/Library/Application Support/x"]);
		expect(paths("read", { path: "/a/odd;name.md" }, ["/a/odd;name.md"])).toEqual(["/a/odd;name.md"]);
		expect(paths("ast_grep", { pat: "x", path: "src; tests" })).toEqual([`tree ${CWD}/src`, `tree ${CWD}/tests`]);
		// a list of globs splits even when the first glob's folder exists
		expect(paths("grep", { pattern: "x", path: "src/**/*.ts;/private/**/*.ts" }, [`${CWD}/src`]).some(p => p.startsWith("tree /private"))).toBe(true);
		// a brace group is one part
		expect(paths("read", { path: "/a/{b,c};/d" })).toEqual(["/a/{b,c}", "/d"]);
	});

	test("an edit that sends its input alone names the files of its headers", () => {
		const edit = (input: string) => paths("edit", { input });
		expect(edit('@@:open /a/x.ts\r\n@@:find\r\n\\@@:open /quoted\r\n@@:rep\r\ny\r\n@@:open "/b/y z.ts"\r\n@@:find\r\n')).toEqual(["/a/x.ts", "/b/y z.ts"]);
		expect(edit("@@:open /a/x\n@@:find\n*** Update File: /quoted\n")).toEqual(["/a/x"]);
		expect(edit("*** Begin Patch\n*** Update File: /a/x\r\n*** Move to: /a/y\r\n@@\n *** Update File: /context\n-@@:open /quoted\n*** Delete File: rel/z\n*** Add File: /a/new\n*** End Patch\n"))
			.toEqual(["/a/x", "/a/y", `${CWD}/rel/z`, "/a/new"]);
		expect(edit("  *** Begin Patch\n  *** Update File: /a/x\n@@\n-a\n+b\n")).toEqual(["/a/x"]);
		expect(edit("# /a/x.ts\n- Rename it.\n```\n# /in/code\n```\n# b.ts\n- Drop it.")).toEqual(["/a/x.ts", `${CWD}/b.ts`]);
		expect(paths("edit", { _input: "@@:open /a/x\n" })).toEqual(["/a/x"]);
		// omp takes a hashline header as the file name in every mode.
		expect(edit("@@:open [/a/x#1A2B]\n")).toEqual(["/a/x"]);
		expect(edit("*** Begin Patch\n*** Update File: [/a/x#1A2B]\n*** Move to: [/a/y#1A2B]\n")).toEqual(["/a/x", "/a/y"]);
		expect(paths("edit", { path: "[/a/x#1A2B]", edits: [{ rename: "[/b/y#1A2B]" }] })).toEqual(["/a/x", "/b/y"]);
		// A hashline payload: omp gives `path`, and a body row names nothing.
		expect(paths("edit", { path: "/a/x", paths: ["/a/x"], input: "\n[/a/x#1A2B]\nPUT 1.=1:\n*** Update File: /c/x.ts\n" })).toEqual(["/a/x"]);
		expect(paths("edit", { path: "/a/x", edits: [{ op: "update", rename: "/b/y", diff: "" }] })).toEqual(["/a/x", "/b/y"]);
	});

	test("a long row of spaces in a header does not stall the parse", () => {
		const start = performance.now();
		expect(paths("edit", { input: `# a${" ".repeat(1_000_000)}b` })).toHaveLength(1);
		expect(performance.now() - start).toBeLessThan(20_000);
	}, 120_000);

	test("write and edit: hashline headers and derived paths", () => {
		expect(paths("write", { path: "[/a/b.ts#ABCD]", content: "x" })).toEqual(["/a/b.ts"]);
		expect(paths("write", { path: "notes/x.md", content: "x" })).toEqual([`${CWD}/notes/x.md`]);
		expect(paths("write", { path: "[/public/config##host#ABCD]", content: "x" })).toEqual(["/public/config##host"]);
		expect(paths("write", { path: "/public/report:50", content: "x" })).toEqual(["/public/report:50"]); // a write takes the name as written
		expect(paths("edit", { path: "src/a.ts", paths: ["src/a.ts"], input: "[src/a.ts#1A2B]\nPUT 1:\n+x" })).toEqual([`${CWD}/src/a.ts`]);
		expect(paths("edit", { paths: ["src/a.ts", "/b/c.ts"], input: "..." })).toEqual([`${CWD}/src/a.ts`, "/b/c.ts"]);
	});

	test("search roots: a glob reduces to its folder; a one-level glob reads no tree; no path searches the cwd", () => {
		expect(paths("grep", { pattern: "x", path: "src/**/*.ts" })).toEqual([`tree ${CWD}/src`]);
		expect(paths("grep", { pattern: "x" })).toEqual([`tree ${CWD}`]);
		expect(paths("grep", { pattern: "x", path: "" })).toEqual([`tree ${CWD}`]);
		expect(paths("glob", { path: "*.ts" })).toEqual([`tree ${CWD}`]);
		expect(paths("glob", { path: "src/**" })).toEqual([`tree ${CWD}/src`]);
		expect(paths("glob", { path: "/a/b" })).toEqual(["tree /a/b"]);
		expect(paths("glob", { path: "/a/b/*.md" })).toEqual(["/a/b"]);
		expect(paths("glob", { path: "src/*/*.ts" })).toEqual([`tree ${CWD}/src`]);
		expect(paths("glob", {})).toEqual([`tree ${CWD}`]);
		expect(paths("find", { query: "q", grep_keywords: [], path: "~/@dev/x" })).toEqual(["tree /h/@dev/x"]);
		expect(paths("find", { query: "q", grep_keywords: [] })).toEqual([`tree ${CWD}`]);
		expect(paths("ast_edit", { ops: [], paths: ["/a/*.ts", "b"] })).toEqual(["tree /a", `tree ${CWD}/b`]);
	});

	test("grep exclusions go with each root; exclusions alone search the cwd", () => {
		const out = (have: string[], ...p: string[]) => toolPaths("grep", { pattern: "x", paths: p }, CWD, { home: HOME, exists: x => have.includes(x) });
		expect(out([], "/a", "!*.test.ts", "!gen/x")).toEqual([{ path: "/a", tree: true, field: "grep.path", exclude: ["*.test.ts", `${CWD}/gen/x`] }]);
		expect(out([], "!node_modules")).toEqual([{ path: CWD, tree: true, field: "grep.path", exclude: ["node_modules"] }]);
		// a `!name` that exists is a path, not an exclusion
		expect(out([`${CWD}/!real`], "!real")).toEqual([{ path: `${CWD}/!real`, tree: true, field: "grep.path" }]);
	});

	test("bash: its cwd, and absolute and ~ words that exist or whose folder exists", () => {
		const have = ["/a/b.txt", "/h/c", "/dev/null", "/dev", "/tmp", "/a"];
		expect(paths("bash", { command: "cat /a/b.txt ~/c 2>/dev/null", cwd: "sub" }, have)).toEqual([`${CWD}/sub`, "/a/b.txt", "/h/c", "/dev/null"]);
		expect(paths("bash", { command: "rg --out=/a/b.txt x && ls $HOME/c ${HOME}/c $FOO/x" }, have)).toEqual(["/a/b.txt", "/h/c"]);
		expect(paths("bash", { command: "echo x > /tmp/new.txt" }, have)).toEqual(["/tmp/new.txt"]);
		expect(paths("bash", { command: "grep '/api/v1' src; awk '/pattern/ {print}' f; ls /a/*.log" }, have)).toEqual(["/a"]);
		expect(paths("bash", { command: 'cat "/a/b.txt" \'~/c\'' }, have)).toEqual(["/a/b.txt", "/h/c"]);
		// a bare `/` word names no path
		expect(paths("bash", { command: "cd / && ls" }, have)).toEqual([]);
	});

	test("a nested xd:// device event is read by the inner tool's name", () => {
		expect(paths("ast_edit", { ops: [{ pat: "a", out: "b" }], paths: ["/a/x.ts"] })).toEqual(["tree /a/x.ts"]);
		expect(paths("security_scan", { action: "scan", path: "/a/repo" })).toEqual(["/a/repo"]);
	});

	test("custom and MCP tools: string fields that are paths by shape, at any depth; text tools give none", () => {
		const input = { query: "/api/v1", note: "/* comment */", text: "two\n/lines", args: { target: { file: "/a/b/c.txt" }, list: ["~/c", "plain", "/new/dir/file"] } };
		expect(toolPaths("mcp__fs_read", input, CWD, { home: HOME, exists: () => false })).toEqual([
			{ path: "/api/v1", tree: false, field: "mcp__fs_read.query" },
			{ path: "/a/b/c.txt", tree: false, field: "mcp__fs_read.args.target.file" },
			{ path: "/h/c", tree: false, field: "mcp__fs_read.args.list[0]" },
			{ path: "/new/dir/file", tree: false, field: "mcp__fs_read.args.list[2]" },
		]);
		for (const tool of ["eval", "todo", "web_search", "task", "ask"]) expect(paths(tool, { code: "/a/b.txt", query: "/r/x" })).toEqual([]);
	});

	test("fuzz: malformed input never throws and gives only absolute normal paths", () => {
		const tools = ["read", "write", "edit", "grep", "glob", "find", "ast_grep", "ast_edit", "bash", "eval", "mcp__x", "todo"];
		const fields = ["path", "paths", "cwd", "command", "input", "args", "x"];
		const atoms = ["", "/", "//", "~", "~/", "~x", ":", "@", "[", "]", "{", "}", ";", ",", " ", "\n", "\0", "..", "../..", "a:1-2:raw", "file://", "file://%zz", "xd://", "?q=", "!", "\\", '"', "'", "$", "${", "/a/b", "C:\\x", "\u{1F600}", "a".repeat(5000)];
		let seed = 7;
		const rand = (n: number) => {
			seed = (seed * 1103515245 + 12345) & 0x7fffffff;
			return seed % n;
		};
		const str = () => Array.from({ length: rand(6) }, () => atoms[rand(atoms.length)]).join("");
		const value = (level: number): unknown => {
			switch (rand(level > 3 ? 5 : 8)) {
				case 0: return null;
				case 1: return rand(100);
				case 2: return undefined;
				case 3: return true;
				case 4: return str();
				case 5: return Array.from({ length: rand(4) }, () => value(level + 1));
				case 6: return Object.fromEntries(Array.from({ length: rand(4) }, () => [fields[rand(fields.length)], value(level + 1)]));
				default: return [str(), str()];
			}
		};
		const cyclic: Record<string, unknown> = { path: "/a" };
		cyclic.self = cyclic;
		const hostile = [
			cyclic,
			Object.defineProperty({}, "path", { enumerable: true, get() { throw new Error("getter"); } }),
			new Proxy({}, { ownKeys() { throw new Error("proxy"); }, get() { throw new Error("proxy"); } }),
			{ paths: Array.from({ length: 50_000 }, (_, i) => `/a/${i}`) },
		];
		const exists = (p: string) => rand(3) === 0 && p.length > 0;
		for (let i = 0; i < 5000; i++) {
			const tool = tools[rand(tools.length)];
			const input = i < hostile.length * tools.length ? hostile[i % hostile.length] : value(0);
			const cwd = rand(10) === 0 ? str() : CWD;
			let out: ToolPath[] = [];
			expect(() => (out = toolPaths(tool, input, cwd, { home: HOME, exists }))).not.toThrow();
			for (const p of out) {
				expect(p.path.startsWith("/")).toBe(true);
				expect(p.path === "/" || !/\/\.{0,2}(\/|$)|\/\//.test(p.path)).toBe(true);
			}
		}
	});
});

describe("class of a path", () => {
	// A real folder tree, so realpath, /var against /private/var and git worktrees are the disk's own.
	// A touch changes a session only for a path that exists and is in an sphere (dev/spheres/design-history.md "The touch rule, amended").
	const tmp = fs.mkdtempSync("/tmp/ad-touch-"); // /tmp is a link to /private/tmp on macOS
	afterAll(() => fs.rmSync(tmp, { recursive: true, force: true }));
	const real = fs.realpathSync(tmp);
	const W = `${real}/w`; // canonical: every test but the /var one gives canonical paths
	for (const d of ["dev/pub/r/src", "dev/pub/r/deep/x", "dev/pub/r/gen/y", "dev/.agents/skills/x", "clients/m", "private/p", "solo/q/src", "wt/t1a2b/m/deep/x", "wt/other/m", "repo/src"])
		fs.mkdirSync(`${W}/${d}`, { recursive: true });
	for (const f of ["dev/pub/r/a.ts", "dev/pub/r/deep/x/f.ts", "dev/.agents/skills/x/SKILL.md", "clients/m/grades.csv", "clients/m/x", "private/p/secret.txt", "wt/t1a2b/m/deep/x/f.ts", "wt/other/m/f.ts"])
		fs.writeFileSync(`${W}/${f}`, "");
	fs.symlinkSync(`${W}/dev/gone`, `${W}/dev/dangling`);
	const reg = canonicalSpheresFile(spheresFileFrom({
		version: 2,
		spheres: [
			{ name: "dev", projects_folder: `${tmp}/w/dev` },
			{ name: "oss", projects_folder: `${tmp}/w/dev/pub`, allow: ["training", "extra"] },
			{ name: "deep", projects_folder: `${tmp}/w/dev/pub/r/deep`, allow: ["extra"] },
			{ name: "gen", projects_folder: `${tmp}/w/dev/pub/r/gen/y`, deny: ["generated"] },
			{ name: "clients", projects_folder: `${tmp}/w/clients`, deny: ["student"] },
			{ name: "repo", projects_folder: `${tmp}/w/repo`, allow: ["training"] },
			// An sphere folder that does not exist on this disk.
			{ name: "ghost", projects_folder: `${tmp}/w/ghost` },
		],
		lists: { training: { restricted: true, items: [] }, extra: { restricted: true, items: [] }, generated: { items: [] }, student: { items: [] } },
	}, HOME));
	const ctx: ClassContext = { spheresFile: reg, home: HOME, bundles: [`${W}/dev/.agents`], taskCopies: { worktrees: `${W}/wt`, source: `${W}/dev/pub/r` } };
	const one = (p: string, tree = false, exclude?: string[]) => classify([{ path: p, tree, field: "t", ...(exclude ? { exclude } : {}) }], ctx);
	const sh = (cwd: string, ...a: string[]) => {
		const r = Bun.spawnSync(a, { cwd, env: { ...process.env, GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" } });
		if (r.exitCode) throw new Error(r.stderr.toString());
	};
	const allowed = () => startState(["training", "extra"], []);

	test("a path in the start sphere: in an sphere, with its allows", () => {
		const [c] = one(`${W}/dev/pub/r/a.ts`);
		expect([c.kind, c.spheres, c.allow, c.deny]).toEqual(["inSphere", ["oss", "dev"], ["training", "extra"], []]);
	});

	test("a deeper sphere below the start folder holds fewer allows", () => {
		const [c] = one(`${W}/dev/pub/r/deep/x/f.ts`);
		expect([c.kind, c.spheres[0], c.allow]).toEqual(["inSphere", "deep", ["extra"]]);
	});

	// The layout of omp 19.8 with ovnfs: the record is in the worktrees dir, the checkout is outside it.
	test("an ovnfs checkout that a task record names maps to the source; any other checkout does not", () => {
		const record = `${W}/wt/t00c4f3a1b2d9e8f7`;
		fs.mkdirSync(record, { recursive: true });
		fs.writeFileSync(`${record}/.omp-ovnfs-checkout.json`, JSON.stringify({ command: "ovnfs", checkout: "omp-s-ae5e40" }));
		for (const name of ["omp-s-ae5e40", "omp-mine-123abc"]) {
			fs.mkdirSync(`${W}/checkouts/${name}/deep/x`, { recursive: true });
			fs.writeFileSync(`${W}/checkouts/${name}/deep/x/f.ts`, "");
		}
		const [task] = one(`${W}/checkouts/omp-s-ae5e40/deep/x/f.ts`);
		expect([task.anchors[0], task.spheres[0]]).toEqual([`${W}/dev/pub/r/deep/x/f.ts`, "deep"]);
		// The record names no repository: a copy of another one, here inside a sphere, keeps its own rules.
		fs.mkdirSync(`${W}/clients/omp-s-ae5e40`, { recursive: true });
		fs.writeFileSync(`${W}/clients/omp-s-ae5e40/f.ts`, "");
		expect(one(`${W}/clients/omp-s-ae5e40/f.ts`).map(c => [c.spheres[0], c.deny])).toContainEqual(["clients", ["student"]]);
		const [own] = one(`${W}/checkouts/omp-mine-123abc/deep/x/f.ts`);
		expect([own.anchors[0], own.unchanged]).toEqual([`${W}/checkouts/omp-mine-123abc/deep/x/f.ts`, "no sphere"]);
		// ovnfs's state names the source of a checkout: a read in it is a touch of the source's spheres.
		const keep = Object.fromEntries(["OVNFS_MOUNT", "OVNFS_STATE"].map(k => [k, process.env[k]]));
		try {
			process.env.OVNFS_MOUNT = `${W}/checkouts`;
			process.env.OVNFS_STATE = `${W}/ovnfs`;
			fs.mkdirSync(`${W}/ovnfs`);
			fs.writeFileSync(`${W}/ovnfs/state.json`, JSON.stringify({ bases: [{ id: "a", dir: `${W}/dev/pub/r` }, { id: "b", dir: `${W}/clients` }],
				checkouts: [{ name: "omp-mine-123abc", base: "a" }, { name: "omp-s-ae5e40", base: "b" }] }));
			const [manual] = one(`${W}/checkouts/omp-mine-123abc/deep/x/f.ts`);
			expect([manual.kind, manual.spheres[0], manual.allow]).toEqual(["inSphere", "deep", ["extra"]]);
			// A search of the checkout finds a sphere folder below its source.
			expect(one(`${W}/checkouts/omp-mine-123abc`, true).map(c => c.spheres[0])).toEqual(["oss", "deep"]);
			// A task copy of another repository joins the denies of its true source.
			expect(one(`${W}/checkouts/omp-s-ae5e40/deep/x/f.ts`).map(c => [c.spheres[0], c.deny])).toEqual([["deep", []], ["clients", ["student"]]]);
		} finally {
			for (const [k, v] of Object.entries(keep)) if (v === undefined) delete process.env[k]; else process.env[k] = v;
		}
	});

	test("an sphere with a deny", () => {
		const [c] = one(`${W}/clients/m/grades.csv`);
		expect([c.kind, c.allow, c.deny]).toEqual(["inSphere", [], ["student"]]);
	});

	test("a project entry adds its deny below its folder; in no sphere it keeps every allow", () => {
		const projects = canonicalSpheresFile(spheresFileFrom({ ...reg.present && reg.raw,
			projects: { [`${tmp}/w/solo/q`]: { deny: ["generated"] }, [`${tmp}/w/dev/pub/r/src`]: { deny: ["student"] } } }, HOME));
		const one = (p: string) => classify([{ path: p, tree: false, field: "t" }], { ...ctx, spheresFile: projects });
		const [solo] = one(`${W}/solo/q/src`);
		expect([solo.kind, solo.deny, solo.denySpheres]).toEqual(["projectDeny", ["generated"], { generated: ["@project"] }]);
		const after = transition(allowed(), [solo], 0).state;
		expect([after.allow, after.deny]).toEqual([["training", "extra"], ["generated"]]);
		const [inside] = one(`${W}/dev/pub/r/src`);
		expect([inside.kind, inside.allow, inside.deny]).toEqual(["inSphere", ["training", "extra"], ["student"]]);
		expect(one(`${W}/dev/pub/r/a.ts`)[0].deny).toEqual([]);
	});

	test("a project deny holds inside an attached bundle, and in a worktree whose primary checkout moved", () => {
		const moved = `${W}/stale-wt`;
		fs.mkdirSync(`${moved}/src`, { recursive: true });
		// Git repair has not run: the worktree still names the old primary checkout's gitdir.
		fs.writeFileSync(`${moved}/.git`, `gitdir: ${W}/gone/app/.git/worktrees/stale-wt\n`);
		const projects = canonicalSpheresFile(spheresFileFrom({ ...reg.present && reg.raw,
			projects: { [`${tmp}/w/dev`]: { deny: ["generated"] }, [`${tmp}/w/gone/app`]: { deny: ["student"] } } }, HOME));
		const one = (p: string) => classify([{ path: p, tree: false, field: "t" }], { ...ctx, spheresFile: projects });
		const [bundle] = one(`${W}/dev/.agents/skills/x/SKILL.md`);
		expect([bundle.kind, bundle.deny]).toEqual(["projectDeny", ["generated"]]);
		expect(transition(allowed(), [bundle], 0).state.allow).toEqual(["training", "extra"]);
		const [worktree] = one(`${moved}/src`);
		expect([worktree.anchors, worktree.deny]).toEqual([[`${moved}/src`], ["student"]]);
		// The unverified anchor keeps a deny only: a sphere at the old path gives it no allow.
		const sphere = canonicalSpheresFile(spheresFileFrom({ ...reg.present && reg.raw,
			spheres: [{ name: "old", projects_folder: `${tmp}/w/gone`, allow: ["training"] }] }, HOME));
		expect(classify([{ path: `${moved}/src`, tree: false, field: "t" }], { ...ctx, spheresFile: sphere })[0].kind).toBe("unchanged");
	});

	test("an attached bundle is unchanged, also inside an sphere with no allow", () => {
		const out = one(`${W}/dev/.agents/skills/x/SKILL.md`);
		expect(out[0]).toMatchObject({ kind: "unchanged", unchanged: "bundle", unchangedBy: `${W}/dev/.agents` });
		expect(transition(allowed(), out, 0).state.allow).toEqual(["training", "extra"]);
	});

	test("a path in no sphere changes nothing", () => {
		for (const p of [`${W}/private/p/secret.txt`, `${W}/private`, "/dev/null", real]) {
			const out = one(p);
			expect([p, out[0].kind, out[0].unchanged, out[0].allow]).toEqual([p, "unchanged", "no sphere", []]);
			expect(transition(allowed(), out, 0).changes).toEqual([]);
		}
	});

	test("a path that does not exist changes nothing, in an sphere with no allow, in an sphere with a deny, and through a link whose target is gone", () => {
		for (const p of [`${W}/dev/new.txt`, `${W}/dev/pub/r/deep/new/f.ts`, `${W}/clients/m/new.csv`, `${W}/dev/dangling`, `${W}/ghost/x`, "/nowhere/at/all"]) {
			const out = one(p);
			expect([p, out[0].kind, out[0].unchanged, out[0].deny]).toEqual([p, "unchanged", "missing", []]);
			expect(transition(allowed(), out, 0).changes).toEqual([]);
		}
		// A task copy is judged by the copy, which the tool reads, not by its source.
		expect(one(`${W}/wt/t1a2b/m/a.ts`)[0].unchanged).toBe("missing");
	});

	test("a task copy maps to its source checkout", () => {
		const [c] = one(`${W}/wt/t1a2b/m/deep/x/f.ts`);
		expect(c.anchors[0]).toBe(`${W}/dev/pub/r/deep/x/f.ts`);
		expect([c.kind, c.spheres[0]]).toEqual(["inSphere", "deep"]);
		expect(one(`${W}/wt/other/m/f.ts`)[0].spheres).toEqual([]);
	});

	test("a search root in a task copy: an sphere folder below it is judged in the copy, where the tool reads", () => {
		// The copy holds deep/ but not gen/y; the source checkout holds both.
		const out = one(`${W}/wt/t1a2b/m`, true);
		expect(out.map(c => [c.path, c.kind, c.unchanged])).toEqual([
			[`${W}/wt/t1a2b/m`, "inSphere", null],
			[`${W}/dev/pub/r/deep`, "inSphere", null],
			[`${W}/dev/pub/r/gen/y`, "unchanged", "missing"],
		]);
	});

	test("/var and /private/var are one path", () => {
		if (real === tmp) return; // only where the temp folder is behind a link (macOS)
		expect(one(`${tmp}/w/clients/m/x`)[0].deny).toEqual(["student"]);
	});

	test("a linked git worktree counts as its primary checkout", () => {
		fs.writeFileSync(`${W}/repo/src/a.ts`, "");
		sh(`${W}/repo`, "git", "init", "-q");
		sh(`${W}/repo`, "git", "add", ".");
		sh(`${W}/repo`, "git", "commit", "-qm", "x");
		sh(`${W}/repo`, "git", "worktree", "add", "-q", `${W}/private/linked`);
		const [c] = one(`${W}/private/linked/src/a.ts`);
		expect([c.kind, c.spheres, c.allow]).toEqual(["inSphere", ["repo"], ["training"]]);
		// a bare repository inside the linked worktree ends git's search there: no primary-checkout anchor
		sh(`${W}/private/linked`, "git", "init", "-q", "--bare", "inner.git");
		expect(one(`${W}/private/linked/inner.git/refs`)[0].spheres).toEqual([]);
	});

	test("a new worktree beside a repo with an allow: nothing before it exists, its primary checkout after", () => {
		const repo = `${W}/dev/pub/r2`; // in oss (training, extra); its parent ~/dev is an sphere with no allow
		fs.mkdirSync(repo, { recursive: true });
		fs.writeFileSync(`${repo}/a.ts`, "");
		sh(repo, "git", "init", "-q");
		sh(repo, "git", "add", ".");
		sh(repo, "git", "commit", "-qm", "x");
		const wt = `${W}/dev/r2-wt`;
		const before = one(`${wt}/a.ts`);
		expect([before[0].kind, before[0].unchanged]).toEqual(["unchanged", "missing"]);
		expect(transition(allowed(), before, 0).changes).toEqual([]);
		sh(repo, "git", "worktree", "add", "-q", wt);
		const after = one(`${wt}/a.ts`);
		expect([after[0].kind, after[0].spheres, after[0].allow]).toEqual(["inSphere", ["oss", "dev"], ["training", "extra"]]);
		expect(transition(allowed(), after, 0).changes).toEqual([]);
	});

	test("a search root classes each sphere folder below it, except those its exclusions cover", () => {
		const below = (out: PathClass[]) => out.map(c => [c.via === null ? "root" : "below", c.kind, c.spheres[0] ?? "-"]);
		const r = `${W}/dev/pub/r`;
		expect(below(one(r, true))).toEqual([["root", "inSphere", "oss"], ["below", "inSphere", "deep"], ["below", "inSphere", "gen"]]);
		expect(below(one(r, true, ["deep"]))).toEqual([["root", "inSphere", "oss"], ["below", "inSphere", "gen"]]);
		expect(below(one(r, true, [`${r}/gen`]))).toEqual([["root", "inSphere", "oss"], ["below", "inSphere", "deep"]]);
		expect(below(one(r, true, ["**/y", `${r}/de*`]))).toEqual([["root", "inSphere", "oss"]]);
		expect(below(one(r, true, ["*.ts", `${r}/other`]))).toEqual([["root", "inSphere", "oss"], ["below", "inSphere", "deep"], ["below", "inSphere", "gen"]]);
		expect(one(`${r}/a`, true)).toHaveLength(1);
	});

	test("a search root in no sphere: an existing sphere folder below it with no allow narrows; one that does not exist does not", () => {
		const out = one(W, true);
		expect(out.slice(1).map(c => [c.path, c.kind, c.allow, c.deny])).toEqual([
			[`${W}/dev`, "inSphere", [], []],
			[`${W}/dev/pub`, "inSphere", ["training", "extra"], []],
			[`${W}/dev/pub/r/deep`, "inSphere", ["extra"], []],
			[`${W}/dev/pub/r/gen/y`, "inSphere", [], ["generated"]],
			[`${W}/clients`, "inSphere", [], ["student"]],
			[`${W}/repo`, "inSphere", ["training"], []],
			[`${W}/ghost`, "unchanged", [], []],
		]);
		expect(out.every(c => c.via === (c === out[0] ? null : W))).toBe(true);
	});

	test("no spheres file: unchanged (R8)", () => {
		const [c] = classify([{ path: `${W}/dev/pub/r/a.ts`, tree: false, field: "t" }], { ...ctx, spheresFile: { present: false, reason: "no file" } });
		expect([c.kind, c.unchanged]).toEqual(["unchanged", "no spheres file"]);
	});

	test("a path that cannot be classed is unknown; classify never throws", () => {
		const broken = { ...ctx, spheresFile: { ...reg, spheres: null } } as unknown as ClassContext;
		const out = classify([{ path: `${W}/dev/pub`, tree: true, field: "t" }], broken);
		expect(out.map(c => c.kind)).toEqual(["unknown"]);
		expect(out[0].error).toContain("TypeError");
		const odd = { ...ctx, bundles: null } as unknown as ClassContext;
		expect(classify([{ path: `${W}/dev/pub/r/a.ts`, tree: false, field: "t" }], odd)[0].kind).toBe("unknown");
	});

	// Bun up to 1.4 opened a path to resolve it, so these existed (stat) and did not resolve (realpath
	// failed); Bun 1.5 resolves a file with mode 0. Either way the class is the same. Each is in a sphere
	// with no allow (dev, or devs on /dev) and in no sphere (private, or /dev with no such sphere).
	const devs = (): ClassContext => ({ ...ctx, spheresFile: canonicalSpheresFile(spheresFileFrom({ version: 2, spheres: [{ name: "devs", projects_folder: "/dev" }] }, HOME)) });
	const kinds = (out: PathClass[]) => out.map(c => [c.kind, c.unchanged, c.spheres]);

	test("a path that exists and cannot be opened is classed at its deepest folder that resolves, never unknown", async () => {
		const fd = fs.openSync(`${W}/private/p/secret.txt`, "r");
		const servers: { stop(close?: boolean): void }[] = [];
		try {
			for (const base of [`${W}/dev`, `${W}/private`]) {
				fs.writeFileSync(`${base}/shut.txt`, "");
				fs.chmodSync(`${base}/shut.txt`, 0);
				servers.push(Bun.listen({ unix: `${base}/s.sock`, socket: { data() {} } }));
			}
			for (const [base, want] of [[`${W}/dev`, ["inSphere", null, ["dev"]]], [`${W}/private`, ["unchanged", "no sphere", []]]] as const)
				for (const f of ["shut.txt", "s.sock"]) {
					expect([f, ...kinds(one(`${base}/${f}`))]).toEqual([f, want]);
				}
			expect(kinds(one("/dev/stderr"))).toEqual([["unchanged", "no sphere", []]]);
			expect(kinds(classify([{ path: "/dev/stderr", tree: false, field: "t" }], devs()))).toEqual([["inSphere", null, ["devs"]]]);
			// /dev/fd/N of a descriptor this process holds is the file it opened (here in no sphere), never unknown.
			for (const c of [ctx, devs()]) expect(kinds(classify([{ path: `/dev/fd/${fd}`, tree: false, field: "t" }], c))).toEqual([["unchanged", "no sphere", []]]);
		} finally {
			for (const s of servers) s.stop(true);
			for (const base of [`${W}/dev`, `${W}/private`]) fs.chmodSync(`${base}/shut.txt`, 0o644);
			fs.closeSync(fd);
		}
	});

	test("a path that stat cannot reach counts as existing and is classed at its deepest folder that resolves", () => {
		try {
			for (const base of [`${W}/dev`, `${W}/private`]) {
				fs.mkdirSync(`${base}/shut`);
				fs.writeFileSync(`${base}/shut/f`, "");
				fs.chmodSync(`${base}/shut`, 0);
			}
			expect(() => fs.statSync(`${W}/dev/shut/f`)).toThrow(); // the premise: EACCES
			expect(kinds(one(`${W}/dev/shut/f`))).toEqual([["inSphere", null, ["dev"]]]);
			expect(kinds(one(`${W}/private/shut/f`))).toEqual([["unchanged", "no sphere", []]]);
			// /dev/fd/N of a descriptor this process does not hold: stat gives EBADF.
			expect(kinds(one("/dev/fd/4000"))).toEqual([["unchanged", "no sphere", []]]);
			expect(kinds(classify([{ path: "/dev/fd/4000", tree: false, field: "t" }], devs()))).toEqual([["inSphere", null, ["devs"]]]);
		} finally {
			for (const base of [`${W}/dev`, `${W}/private`]) fs.chmodSync(`${base}/shut`, 0o755);
		}
	});
});

const cls = (kind: PathClass["kind"], allow: string[] = [], deny: string[] = []): PathClass => ({
	path: `/${kind}/${allow.join("+")}/${deny.join("+")}`, via: null, kind, anchors: [], spheres: kind === "inSphere" ? ["d"] : [], allow, deny,
	denySpheres: Object.fromEntries((kind === "inSphere" || kind === "projectDeny" ? deny : []).map(l => [l, ["d"]])), unchanged: kind === "unchanged" ? "no sphere" : null, unchangedBy: null,
});

describe("transition", () => {
	test("every pair of allows in force and path class", () => {
		const inForce = [[], ["a"], ["a", "b"]];
		const classes: [PathClass, (g: string[]) => string[], string[]][] = [
			[cls("unchanged"), g => g, []],
			[cls("unknown"), () => [], []],
			[cls("inSphere"), () => [], []],
			[cls("inSphere", ["a"]), g => g.filter(x => x === "a"), []],
			[cls("inSphere", ["b", "a", "c"]), g => g, []],
			[cls("inSphere", ["a", "b"], ["l1"]), g => g, ["l1"]],
			[cls("inSphere", [], ["l1", "l0"]), () => [], ["l0", "l1"]],
			[cls("projectDeny", [], ["l1"]), g => g, ["l1"]],
		];
		for (const g of inForce)
			for (const [c, allow, added] of classes) {
				const s = startState(g, ["s"]);
				const r = transition(s, [c], 0);
				expect(r.state.allow).toEqual(allow(g));
				expect(r.state.deny).toEqual(["s", ...added]);
				const dropped = g.filter(x => !allow(g).includes(x));
				expect(r.changes).toEqual(dropped.length || added.length ? [{ path: c.path, via: null, spheres: c.spheres, dropped, added, denySpheres: Object.fromEntries(added.map(l => [l, ["d"]])), at: 0 }] : []);
				expect(r.state.touches).toEqual(r.changes);
				if (!r.changes.length) expect(r.state).toBe(s);
			}
	});

	test("allows only shrink and denies only grow, in either order", () => {
		const pool = [cls("unchanged"), cls("inSphere"), cls("inSphere", ["a"]), cls("inSphere", ["b"], ["x"]), cls("inSphere", ["a", "b"], ["y"]), cls("inSphere", [], ["z", "x"]), cls("inSphere", ["a", "b", "c"])];
		for (const x of pool)
			for (const y of pool) {
				const s = startState(["a", "b", "c"], ["s"]);
				const xy = transition(transition(s, [x], 0).state, [y], 0).state;
				const yx = transition(transition(s, [y], 0).state, [x], 0).state;
				expect([xy.allow, xy.deny]).toEqual([yx.allow, yx.deny]);
				expect(transition(s, [x, y], 0).state.deny).toEqual(xy.deny);
			}
		// A path that lists a dropped allow, and adds a deny, does not bring the allow back.
		let s = startState(["a", "b"], ["s"]);
		s = transition(s, [cls("inSphere", ["b"], ["l"])], 0).state;
		expect([s.allow, s.deny]).toEqual([["b"], ["s", "l"]]);
		s = transition(s, [cls("inSphere", ["a", "b"], ["m"]), cls("unchanged")], 0).state;
		expect([s.allow, s.deny]).toEqual([["b"], ["s", "l", "m"]]);
		s = transition(s, [cls("inSphere", [], [])], 0).state;
		s = transition(s, [cls("inSphere", ["a", "b"], ["n"])], 0).state;
		expect([s.allow, s.deny]).toEqual([[], ["s", "l", "m", "n"]]);
		expect(s.start).toEqual({ allow: ["a", "b"], deny: ["s"] });
		expect(s.touches.map(t => [t.dropped, t.added])).toEqual([[["a"], ["l"]], [[], ["m"]], [["b"], []], [[], ["n"]]]);
	});
});

describe("policy replacement", () => {
	const REG = spheresFileFrom({
		version: 2,
		spheres: [],
		lists: { training: { restricted: true, items: ["model:commandcode/*"] }, mistral: { restricted: true, items: ["model:mistral/small*", "model:mistral/large"] }, "no-codex": { items: ["provider:openai-codex"] }, "no-mistral": { items: ["provider:mistral"] }, "no-cc": { items: ["provider:commandcode"] } },
		
	}, HOME);
	const CONFIG: Record<string, unknown> = {
		disabledProviders: ["xai"],
		// The config names restricted models in roles and chains, as a person may.
		modelRoles: { default: "anthropic/opus", advisor: "commandcode/muse", smol: "mistral/small:high" },
		"retry.fallbackChains": { task: ["openai-codex/astra", "commandcode/muse", "cursor/composer", "anthropic/opus"], plan: ["mistral/large"] },
		extensions: [],
	};
	const POOL = ["anthropic/opus", "openai-codex/astra", "commandcode/muse", "cursor/composer", "mistral/small", "mistral/large", "xai/grok"];
	const KIND: Record<string, "array" | "record"> = { disabledProviders: "array", modelRoles: "record", "retry.fallbackChains": "record", extensions: "array" };

	/**
	 * omp's Settings, reduced: a config layer and a runtime-override layer; `get` gives the runtime value
	 * when there is one. `fault(call)` may throw on any override, clear or pin call (1-based).
	 */
	function omp(runtime: Record<string, unknown> = {}, soft: string[] = [], fault: (call: number, op: string) => void = () => {}) {
		const layer: Record<string, unknown> = {};
		const set = (id: string, v: unknown) => {
			const [head, tail] = id.split(".");
			if (tail === undefined) {
				if (v === undefined) delete layer[head];
				else layer[head] = structuredClone(v);
				return;
			}
			const parent = { ...(layer[head] as Record<string, unknown> | undefined) };
			if (v === undefined) delete parent[tail];
			else parent[tail] = structuredClone(v);
			if (Object.keys(parent).length) layer[head] = parent;
			else delete layer[head];
		};
		const getRuntime = (id: string) => id.split(".").reduce<unknown>((c, s) => (c && typeof c === "object" ? (c as Record<string, unknown>)[s] : undefined), layer);
		for (const [id, v] of Object.entries(runtime)) set(id, v);
		for (const id of soft) set(id, CONFIG[id]); // a soft-pinned protocol default holds the default
		const pinned = new Set(soft);
		let calls = 0;
		const op = (name: string) => fault(++calls, name);
		const lookup = (id: string): SettingHandle | undefined =>
			id in KIND
				? {
						id, segments: id.split("."),
						override: (_s, v) => { op(`override ${id}`); pinned.delete(id); set(id, v); },
						clearOverride: () => { op(`clear ${id}`); pinned.delete(id); set(id, undefined); },
						pinDefault: () => { op(`pin ${id}`); pinned.add(id); set(id, CONFIG[id]); },
					}
				: undefined;
		const settings = { overlayLayers: () => ({ overrides: structuredClone(layer) }), hasRuntimeOverride: (h: { id: string }) => !pinned.has(h.id) };
		const get = (id: string) => structuredClone(getRuntime(id) ?? CONFIG[id]);
		const read = (id: string) => (id in KIND ? { kind: KIND[id], value: get(id) } : undefined);
		// omp's role resolution reads the settings live, as the extension's RoleResolver does.
		const policyOf = (allow: string[], deny: string[]) => () => planPolicy({ spheresFile: REG, allow, deny, read, roles: fakeRoles(read, POOL) });
		return { settings, lookup, get, read, policyOf, runtime: () => structuredClone(layer), pinned, calls: () => calls };
	}
	const values = (o: ReturnType<typeof omp>) => Object.fromEntries(POLICY_IDS.map(id => [id, o.get(id)]));

	test("after any sequence of replacements the policy equals a fresh startup with the same allows and denies", () => {
		const fresh = (allow: string[], deny: string[]) => {
			const o = omp();
			policyOverrides(o.settings, o.lookup).replace(o.policyOf(allow, deny));
			return values(o);
		};
		let seed = 3;
		const rand = (n: number) => {
			seed = (seed * 1103515245 + 12345) & 0x7fffffff;
			return seed % n;
		};
		const touches = [cls("unchanged"), cls("inSphere"), cls("inSphere", ["training"]), cls("inSphere", ["mistral", "training"], ["no-mistral"]), cls("inSphere", ["mistral", "training"], ["no-codex"]), cls("inSphere", ["training"], ["no-cc"])];
		for (let run = 0; run < 200; run++) {
			const o = omp();
			// A start with no denies writes no disabledProviders; a later deny must still be written.
			let s = startState(run % 2 ? ["training", "mistral"] : ["training"], []);
			const policy = policyOverrides(o.settings, o.lookup);
			policy.replace(o.policyOf(s.allow, s.deny));
			for (let step = 0; step < 4; step++) {
				s = transition(s, [touches[rand(touches.length)]], 0).state;
				policy.replace(o.policyOf(s.allow, s.deny));
				expect(values(o)).toEqual(fresh(s.allow, s.deny));
			}
		}
		// A narrow policy's writes leave nothing behind when the start policy comes back (/new).
		const o = omp();
		const policy = policyOverrides(o.settings, o.lookup);
		policy.replace(o.policyOf([], ["no-mistral"]));
		expect(o.runtime().disabledProviders).toEqual(["xai", "mistral"]);
		policy.replace(o.policyOf(["training", "mistral"], []));
		expect(o.runtime()).toEqual({});
	});

	test("undo after replacements leaves every setting as before the extension loaded; the attach set is its own", () => {
		const before = { modelRoles: { default: "cli/model" }, extensions: ["/x"] };
		const o = omp(before, ["disabledProviders"]);
		const attach = new Overrides(o.settings, o.lookup, ["extensions"]);
		const policy = new Overrides(o.settings, o.lookup, ["disabledProviders", "modelRoles", "retry.fallbackChains"]);
		attach.write({ id: "extensions", value: ["/x", "/bundle"], before: ["/x"] });
		policy.replace(o.policyOf(["training", "mistral"], []));
		policy.replace(o.policyOf(["training"], ["no-codex"]));
		policy.replace(o.policyOf([], ["no-codex", "no-cc"]));
		expect(o.get("extensions")).toEqual(["/x", "/bundle"]);
		policy.undo();
		attach.undo();
		expect(o.runtime()).toEqual({ ...before, disabledProviders: ["xai"] });
		expect([...o.pinned]).toEqual(["disabledProviders"]);
	});

	test("a restore that fails once stays recorded, and a later undo restores only that setting", () => {
		// No earlier value, an earlier value and a soft-pinned default: each restore fails at its last call.
		for (const refused of ["clear extensions", "override modelRoles", "pin disabledProviders"]) {
			let fail = false;
			const ops: string[] = [];
			const o = omp({ modelRoles: { default: "cli/model" } }, ["disabledProviders"], (_call, op) => {
				ops.push(op);
				if (!fail || op !== refused) return;
				fail = false;
				throw new Error("refused once");
			});
			const was = o.runtime();
			const set = new Overrides(o.settings, o.lookup, ["disabledProviders", "modelRoles", "extensions"]);
			set.write({ id: "disabledProviders", value: ["mistral"], before: ["xai"] });
			set.write({ id: "modelRoles", value: { default: "a/b" }, before: { default: "cli/model" } });
			set.write({ id: "extensions", value: ["/bundle"], before: [] });
			fail = true;
			expect(() => set.undo()).toThrow("refused once");
			const id = refused.split(" ")[1];
			expect(set.written).toEqual([id]);
			ops.length = 0;
			set.undo();
			expect(ops.every(op => op.endsWith(` ${id}`))).toBe(true);
			expect(o.runtime()).toEqual(was);
			expect([...o.pinned]).toEqual(["disabledProviders"]);
			expect(set.written).toEqual([]);
		}
	});

	test("a refused write whose restore is refused too leaves no record of a value that was never in force", () => {
		const o = omp({ modelRoles: { default: "cli/model" } }, [], (_call, op) => {
			if (op === "override modelRoles") throw new Error("refused");
		});
		const was = o.runtime();
		const policy = new Overrides(o.settings, o.lookup, ["modelRoles"]);
		let err: unknown;
		try {
			policy.replace(() => ({ writes: [{ id: "modelRoles", value: { default: "a/b" }, before: { default: "cli/model" } }] }));
		} catch (e) {
			err = e;
		}
		expect((err as ReplaceError).restored).toBe(true);
		expect(o.runtime()).toEqual(was);
		expect(policy.current).toEqual([]);
	});

	test("a throw at any point of a replacement puts back the policy before it, or says that it could not", () => {
		const ids = ["disabledProviders", "modelRoles", "retry.fallbackChains"];
		// Count the settings calls of one clean replacement, then fail each one in turn.
		const clean = omp({ modelRoles: { default: "cli/model" } });
		const p0 = new Overrides(clean.settings, clean.lookup, ids);
		p0.replace(clean.policyOf(["training", "mistral"], ["no-cc"]));
		const start = clean.calls();
		p0.replace(clean.policyOf(["mistral"], ["no-cc", "no-codex"]));
		const steps = clean.calls() - start;
		expect(steps).toBeGreaterThan(0);
		for (let k = 1; k <= steps; k++) {
			let base = Number.POSITIVE_INFINITY;
			const o = omp({ modelRoles: { default: "cli/model" } }, [], (call, name) => {
				if (call - base === k) throw new Error(`fault ${name}`);
			});
			const policy = new Overrides(o.settings, o.lookup, ids);
			policy.replace(o.policyOf(["training", "mistral"], ["no-cc"]));
			const was = o.runtime();
			base = o.calls();
			let err: unknown;
			try {
				policy.replace(o.policyOf(["mistral"], ["no-cc", "no-codex"]));
			} catch (e) {
				err = e;
			}
			expect(err).toBeInstanceOf(ReplaceError);
			expect((err as ReplaceError).restored).toBe(true);
			expect(o.runtime()).toEqual(was);
		}
		// The plan itself throws: the same.
		const o = omp();
		const policy = new Overrides(o.settings, o.lookup, ids);
		policy.replace(o.policyOf(["training"], ["no-mistral"]));
		const was = o.runtime();
		expect(() => policy.replace(() => { throw new Error("plan"); })).toThrow(ReplaceError);
		expect(o.runtime()).toEqual(was);
		// A setting that refuses every write from now on: the earlier policy cannot come back, and the error says so.
		let broken = false;
		const b = omp({}, [], (_call, name) => {
			if (broken && name === "override disabledProviders") throw new Error("refused");
		});
		const bp = new Overrides(b.settings, b.lookup, ids);
		bp.replace(b.policyOf(["training"], ["no-mistral"]));
		broken = true;
		let err: unknown;
		try {
			bp.replace(b.policyOf([], ["no-mistral", "no-codex"]));
		} catch (e) {
			err = e;
		}
		expect((err as ReplaceError).restored).toBe(false);
	});

	test("a replacement whose plan writes nothing plans once", () => {
		const o = omp();
		const policy = policyOverrides(o.settings, o.lookup);
		let plans = 0;
		policy.replace(() => (plans++, planPolicy({ spheresFile: REG, allow: ["training", "mistral"], deny: [], read: o.read, roles: fakeRoles(o.read, POOL) })));
		expect(plans).toBe(1);
		plans = 0;
		policy.replace(() => (plans++, planPolicy({ spheresFile: REG, allow: [], deny: [], read: o.read, roles: fakeRoles(o.read, POOL) })));
		expect(plans).toBe(2);
	});

	test("a role that names a rewritten role is planned again over the written values", () => {
		// tiny reaches a blocked model by its chain and is rewritten to local/tiny-m, which the chat pool lacks;
		// then plan's "@tiny" falls to its blocked second entry in the chat pool.
		const o = omp({ modelRoles: { default: "anthropic/opus", tiny: "local/tiny-m, anthropic/opus", plan: "@tiny, mistral/small" }, "retry.fallbackChains": { tiny: ["mistral/large"], plan: [] } });
		const policy = policyOverrides(o.settings, o.lookup);
		const roles = () => fakeRoles(o.read, [...POOL, "local/tiny-m"], {}, ["default"], ["local/tiny-m"]);
		policy.replace(() => planPolicy({ spheresFile: REG, allow: [], deny: [], read: o.read, roles: roles() }));
		expect(o.get("modelRoles")).toMatchObject({ tiny: "local/tiny-m", plan: "local/tiny-m" });
		expect(roles().reach("plan", () => true).map(m => m.plain)).toEqual(["local/tiny-m"]);
	});

	test("a dropped allow's models are blocked at once, in the rule and in every role and chain", () => {
		const o = omp();
		const policy = policyOverrides(o.settings, o.lookup);
		const wide = policy.replace(o.policyOf(["training", "mistral"], []));
		expect(modelAllowed(name("commandcode/muse"), wide)).toBe(true);
		expect(o.runtime()).toEqual({});
		const narrow = policy.replace(o.policyOf([], ["no-codex"]));
		expect(modelAllowed(name("commandcode/muse"), narrow)).toBe(false); // the current model was an allowed one
		expect(modelAllowed(name("mistral/small"), narrow)).toBe(false);
		expect(modelAllowed(name("openai-codex/astra"), narrow)).toBe(false); // a deny denies its provider
		expect(modelAllowed(name("cursor/composer"), narrow)).toBe(true);
		// task: its chain's first allowed model (astra's provider is denied); plan: its chain held only a blocked model.
		expect(o.get("modelRoles")).toEqual({ default: "anthropic/opus", advisor: NO_MODEL, smol: NO_MODEL, task: "cursor/composer", plan: NO_MODEL });
		expect(o.get("retry.fallbackChains")).toEqual({ task: ["anthropic/opus"], plan: [], advisor: [], smol: [] });
		const kept = policy.replace(o.policyOf(["training"], []));
		expect(modelAllowed(name("commandcode/muse"), kept)).toBe(true);
		expect(modelAllowed(name("mistral/large"), kept)).toBe(false);
		expect(o.get("modelRoles")).toEqual({ ...(CONFIG.modelRoles as object), smol: NO_MODEL, plan: NO_MODEL });
	});
});
