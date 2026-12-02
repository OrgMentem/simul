import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import {
	anchorsFor, canonicalAreasFile, readForWrite, readAreasFile, Refused, areasFileFrom, seedMerge, updateAreasFile,
	which, withLock, writeFocus, writeMode, type Raw,
} from "../src/index.ts";
import seedF from "../../tests/fixtures/agent-areas/seed.json";

const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "agent-areas-test-")));
afterAll(() => fs.rmSync(ROOT, { recursive: true, force: true }));
let dir = "";
let n = 0;
beforeEach(() => {
	dir = path.join(ROOT, `t${n++}`);
	fs.mkdirSync(dir, { recursive: true });
});
const BIN = path.join(import.meta.dir, "..", "bin", "agent-areas");

/** A process id that is not alive: a child that has exited. */
function deadPid(): number {
	const p = Bun.spawnSync(["true"]);
	return p.pid;
}

describe("lock", () => {
	test("a lock held by a live pid is refused after 2 s and left in place", () => {
		const lock = path.join(dir, "areas.json.lock");
		fs.mkdirSync(lock);
		fs.writeFileSync(path.join(lock, "pid"), `${process.ppid}\n`);
		const t0 = Date.now();
		let err: unknown;
		try { withLock(lock, () => 1); } catch (e) { err = e; }
		const took = Date.now() - t0;
		expect(err).toBeInstanceOf(Refused);
		expect((err as Refused).code).toBe("lock-busy");
		expect(took).toBeGreaterThanOrEqual(1950);
		expect(took).toBeLessThan(3000);
		expect(fs.readFileSync(path.join(lock, "pid"), "utf8").trim()).toBe(String(process.ppid));
	});
	test("a lock whose pid is dead is taken, and removed afterwards", () => {
		const lock = path.join(dir, "areas.json.lock");
		fs.mkdirSync(lock);
		fs.writeFileSync(path.join(lock, "pid"), `${deadPid()}\n`);
		let seen = "";
		expect(withLock(lock, () => { seen = fs.readFileSync(path.join(lock, "pid"), "utf8").trim(); return 7; })).toBe(7);
		expect(seen).toBe(String(process.pid));
		expect(fs.existsSync(lock)).toBe(false);
	});
	test("an old lock with a live pid is not taken", () => {
		const lock = path.join(dir, "areas.json.lock");
		fs.mkdirSync(lock);
		fs.writeFileSync(path.join(lock, "pid"), `${process.ppid}\n`);
		const old = new Date(Date.now() - 365 * 86400_000);
		fs.utimesSync(lock, old, old);
		fs.utimesSync(path.join(lock, "pid"), old, old);
		expect(() => withLock(lock, () => 1, { timeoutMs: 200 })).toThrow(Refused);
		expect(fs.existsSync(path.join(lock, "pid"))).toBe(true);
	});
	test("a stale reading does not remove a lock that another writer took", () => {
		const lock = path.join(dir, "areas.json.lock");
		fs.mkdirSync(lock);
		fs.writeFileSync(path.join(lock, "pid"), `${process.ppid}\n`); // live owner, as if it replaced a dead one
		const dead = deadPid();
		// Simulate a writer that read `dead` earlier: it must re-check under the break lock and not remove.
		const { breakStaleForTest } = require("../src/write.ts");
		expect(breakStaleForTest(lock, dead)).toBe(false);
		expect(fs.readFileSync(path.join(lock, "pid"), "utf8").trim()).toBe(String(process.ppid));
		expect(fs.existsSync(`${lock}.break`)).toBe(false);
	});
	test("a worktree folder named ..x keeps its second anchor", () => {
		const repo = path.join(dir, "repo");
		fs.mkdirSync(path.join(repo, "..notes"), { recursive: true });
		fs.writeFileSync(path.join(repo, "..notes/a"), "");
		const sh = (...a: string[]) => { const r = Bun.spawnSync(a, { cwd: repo }); if (r.exitCode) throw new Error(r.stderr.toString()); };
		sh("git", "init", "-q"); sh("git", "add", "."); sh("git", "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "x");
		sh("git", "worktree", "add", "-q", path.join(dir, "wt"));
		expect(anchorsFor(path.join(dir, "wt/..notes/a")).anchors[1]).toBe(path.join(repo, "..notes/a"));
	});
	test("the lock is removed after an error in the change", () => {
		const file = path.join(dir, "areas.json");
		expect(() => updateAreasFile(file, () => { throw new Error("boom"); })).toThrow("boom");
		expect(fs.existsSync(`${file}.lock`)).toBe(false);
		expect(fs.existsSync(file)).toBe(false);
	});
});

describe("areas file writer", () => {
	test("format: two-space indents, final newline, unknown keys and order kept, no temp file left", () => {
		const file = path.join(dir, "areas.json");
		const start = { version: 1, "x-top": { a: 1 }, owner: "tools", areas: [{ name: "z", paths: ["~/z"], "x-note": "k" }, { name: "a", paths: ["~/a"] }], editors: { t: { k: true } } };
		fs.writeFileSync(file, JSON.stringify(start));
		updateAreasFile(file, raw => seedMerge(raw, "seed", [{ name: "m", paths: ["~/m"] }], "/Users/u").raw);
		const text = fs.readFileSync(file, "utf8");
		const expected = { ...start, areas: [...start.areas, { name: "m", paths: ["~/m"], from: "seed" }] };
		expect(text).toBe(JSON.stringify(expected, null, 2) + "\n");
		expect(fs.readdirSync(dir)).toEqual(["areas.json"]);
	});
	test("a symbolic link stays: the lock and the write are at the file that it names", () => {
		const real = path.join(dir, "simul", "areas.json");
		fs.mkdirSync(path.dirname(real));
		fs.writeFileSync(real, JSON.stringify({ version: 1, owner: "tools", areas: [] }));
		const link = path.join(dir, "areas.json");
		fs.symlinkSync(real, link);
		// A live program holds the lock beside the file that the link names: the writer waits for it.
		fs.mkdirSync(`${real}.lock`);
		fs.writeFileSync(`${real}.lock/pid`, `${process.pid}\n`);
		expect(() => updateAreasFile(link, r => r!, { timeoutMs: 100 })).toThrow(Refused);
		fs.rmSync(`${real}.lock`, { recursive: true });
		updateAreasFile(link, raw => seedMerge(raw, "seed", [{ name: "m", paths: ["~/m"] }], "/Users/u").raw);
		expect(fs.lstatSync(link).isSymbolicLink()).toBe(true);
		expect(JSON.parse(fs.readFileSync(real, "utf8")).areas).toEqual([{ name: "m", paths: ["~/m"], from: "seed" }]);
		expect(fs.readdirSync(dir).sort()).toEqual(["areas.json", "simul"]);
		expect(fs.readdirSync(path.dirname(real))).toEqual(["areas.json"]);
	});
	test("a link to a missing file: the write creates that file, and the link stays", () => {
		const real = path.join(dir, "simul", "areas.json");
		const link = path.join(dir, "areas.json");
		fs.symlinkSync(real, link);
		updateAreasFile(link, raw => seedMerge(raw, "seed", [{ name: "m", paths: ["~/m"] }], "/Users/u").raw);
		expect(fs.lstatSync(link).isSymbolicLink()).toBe(true);
		expect(JSON.parse(fs.readFileSync(real, "utf8")).owner).toBe("tools");
	});
	test("owner hand: refused, file unchanged", () => {
		const file = path.join(dir, "areas.json");
		const text = '{"version":1,"owner":"hand","areas":[]}';
		fs.writeFileSync(file, text);
		let err: unknown;
		try { updateAreasFile(file, r => r!); } catch (e) { err = e; }
		expect((err as Refused).code).toBe("owner-hand");
		expect(fs.readFileSync(file, "utf8")).toBe(text);
		expect(fs.existsSync(`${file}.lock`)).toBe(false);
	});
	test("no owner key is hand: refused", () => {
		const file = path.join(dir, "areas.json");
		fs.writeFileSync(file, '{"version":1,"areas":[]}');
		expect(() => updateAreasFile(file, r => r!)).toThrow(Refused);
	});
	test("a file that is not JSON is not overwritten", () => {
		const file = path.join(dir, "areas.json");
		fs.writeFileSync(file, "{ nope");
		expect(() => readForWrite(file)).toThrow(Refused);
		expect(fs.readFileSync(file, "utf8")).toBe("{ nope");
	});
	for (const c of seedF.cases)
		test(`seed.json on disk: ${c.name}`, () => {
			const file = path.join(dir, "areas.json");
			if (c.start) fs.writeFileSync(file, JSON.stringify(c.start, null, 2) + "\n");
			let refused = false;
			for (const s of c.steps) {
				try {
					updateAreasFile(file, raw => seedMerge(raw, s.source as "seed" | "import", s.entries, seedF.home).raw);
				} catch (e) {
					if (!(e instanceof Refused)) throw e;
					refused = true;
				}
			}
			expect(refused).toBe(Boolean((c as { refused?: boolean }).refused));
			const sort = (r: Raw) => ({ ...r, areas: [...(r.areas as Raw[])].sort((a, b) => String(a.name).localeCompare(String(b.name))) });
			expect(sort(JSON.parse(fs.readFileSync(file, "utf8")))).toEqual(sort(c.expect));
		});
});

describe("focus writers", () => {
	const file = () => path.join(dir, "focus.json");
	const read = () => JSON.parse(fs.readFileSync(file(), "utf8"));
	test("the areas writer keeps the mode", () => {
		writeMode(file(), "Work", "hs");
		writeFocus(file(), ["a"], "radar");
		expect(read()).toMatchObject({ version: 1, areas: ["a"], mode: "Work", by: "radar" });
		writeFocus(file(), null, "radar");
		expect(read().mode).toBe("Work");
	});
	test("the areas writer keeps the known modes", () => {
		writeMode(file(), "Work", "hs", ["Work", "Sleep"]);
		writeFocus(file(), ["a"], "radar");
		expect(read().modes).toEqual(["Work", "Sleep"]);
	});
	test("the mode writer writes no areas", () => {
		writeFocus(file(), ["a"], "radar");
		writeMode(file(), "Work", "hs");
		expect(read()).toEqual({ version: 1, mode: "Work", at: read().at, by: "hs" });
	});
	test("the mode writer writes a list it is given, and keeps one it is not given", () => {
		writeMode(file(), "Work", "hs", ["Work", "", "Work", "Sleep"]);
		expect(read().modes).toEqual(["Work", "Sleep"]);
		writeMode(file(), null, "hs");
		expect(read()).toMatchObject({ mode: null, modes: ["Work", "Sleep"] });
	});
	test("the areas writer keeps the looks", () => {
		writeMode(file(), "Work", "hs", undefined, { Work: { symbol: "briefcase.fill" } });
		writeFocus(file(), ["a"], "radar");
		expect(read().looks).toEqual({ Work: { symbol: "briefcase.fill" } });
		// a hook's raw entry goes through the reader's rules
		fs.writeFileSync(file(), JSON.stringify({ version: 1, mode: "Work", looks: { Work: { symbol: "b", style: "x" }, Bad: 7 }, at: 1, by: "hook" }));
		writeFocus(file(), null, "radar");
		expect(read().looks).toEqual({ Work: { symbol: "b" } });
	});
	test("the mode writer writes the looks it is given, and keeps the file's when it is not given", () => {
		writeMode(file(), "Work", "hs", undefined, { Work: { symbol: "briefcase.fill", tint: "" }, "": { symbol: "x" } });
		expect(read().looks).toEqual({ Work: { symbol: "briefcase.fill" } });
		writeMode(file(), "Sleep", "hs");
		expect(read().looks).toEqual({ Work: { symbol: "briefcase.fill" } });
		writeMode(file(), "Sleep", "hs", undefined, {});
		expect(read().looks).toEqual({});
	});
});

describe("anchors", () => {
	test("/var and /private/var compare equal", () => {
		if (fs.realpathSync("/var") !== "/private/var") return; // macOS only
		const reg = canonicalAreasFile(areasFileFrom({ version: 1, areas: [{ name: "v", paths: ["/var/folders"] }] }, "/h"));
		expect(which(anchorsFor("/private/var/folders/x").anchors, reg, "/h").areas).toEqual(["v"]);
		const reg2 = canonicalAreasFile(areasFileFrom({ version: 1, areas: [{ name: "v", paths: ["/private/var/folders"] }] }, "/h"));
		expect(which(anchorsFor("/var/folders/x/not-there").anchors, reg2, "/h").areas).toEqual(["v"]);
	});
	test("a symlinked folder matches its target, both ways", () => {
		fs.mkdirSync(path.join(dir, "real/sub"), { recursive: true });
		fs.symlinkSync(path.join(dir, "real"), path.join(dir, "link"));
		const viaLink = canonicalAreasFile(areasFileFrom({ version: 1, areas: [{ name: "d", paths: [path.join(dir, "link")] }] }, "/h"));
		expect(which(anchorsFor(path.join(dir, "real/sub")).anchors, viaLink, "/h").areas).toEqual(["d"]);
		const viaReal = canonicalAreasFile(areasFileFrom({ version: 1, areas: [{ name: "d", paths: [path.join(dir, "real")] }] }, "/h"));
		expect(which(anchorsFor(path.join(dir, "link/sub/new.ts")).anchors, viaReal, "/h").areas).toEqual(["d"]);
	});
	test("a linked worktree gets the primary checkout as second anchor; the primary itself does not", () => {
		const repo = path.join(dir, "repo");
		const sh = (...a: string[]) => { const r = Bun.spawnSync(a, { cwd: repo }); if (r.exitCode) throw new Error(r.stderr.toString()); };
		fs.mkdirSync(path.join(repo, "src"), { recursive: true });
		fs.writeFileSync(path.join(repo, "src/a.ts"), "");
		sh("git", "init", "-q");
		sh("git", "add", ".");
		sh("git", "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "x");
		const wt = path.join(dir, "wt");
		sh("git", "worktree", "add", "-q", wt);
		const a = anchorsFor(path.join(wt, "src/a.ts"));
		expect(a.anchors).toEqual([path.join(wt, "src/a.ts"), path.join(repo, "src/a.ts")]);
		expect(anchorsFor(path.join(repo, "src")).anchors).toEqual([path.join(repo, "src")]);
		const reg = canonicalAreasFile(areasFileFrom({ version: 1, areas: [{ name: "r", paths: [repo] }] }, "/h"));
		expect(which(a.anchors, reg, "/h").areas).toEqual(["r"]);
		// A plain copy (like an omp task copy) is not a linked worktree.
		fs.cpSync(repo, path.join(dir, "copy"), { recursive: true });
		expect(anchorsFor(path.join(dir, "copy/src")).anchors).toEqual([path.join(dir, "copy/src")]);
	});
});

function cli(args: string[], extra: Record<string, string> = {}) {
	const env = { ...process.env, XDG_CONFIG_HOME: path.join(dir, "config"), XDG_STATE_HOME: path.join(dir, "state"), ...extra };
	const r = Bun.spawnSync([BIN, ...args], { env, stdout: "pipe", stderr: "pipe" });
	return { code: r.exitCode, out: r.stdout.toString(), err: r.stderr.toString() };
}
const regFile = () => path.join(dir, "config/agent-areas/areas.json");
const focusFile = () => path.join(dir, "state/agent-areas/focus.json");
function writeReg(raw: unknown) {
	fs.mkdirSync(path.dirname(regFile()), { recursive: true });
	fs.writeFileSync(regFile(), JSON.stringify(raw));
}

describe("cli", () => {
	test("no command and unknown command exit 2", () => {
		expect(cli([]).code).toBe(2);
		expect(cli(["nope"]).code).toBe(2);
		expect(cli(["which"]).code).toBe(2);
	});
	test("which: json schema and text; no areas file", () => {
		const r = cli(["which", dir, "--json"]);
		expect(r.code).toBe(0);
		expect(JSON.parse(r.out)).toEqual({ path: dir, anchors: [dir], areas_file: { file: regFile(), present: false, reason: "no file" }, areas: [], allow: [], deny: [], in_area: false });
		writeReg({ version: 1, owner: "tools", areas: [{ name: "a", paths: [dir], allow: ["g"], deny: ["l"] }] });
		const j = JSON.parse(cli(["which", path.join(dir, "x"), "--json"]).out);
		expect(j).toMatchObject({ areas: ["a"], allow: ["g"], deny: ["l"], in_area: true, areas_file: { present: true, owner: "tools" } });
		expect(cli(["which", path.join(dir, "x")]).out).toBe("areas    a\nallow    g\ndeny     l\nin_area  true\n");
	});
	test("an unreadable areas file is read as none and said on stderr; exit 0", () => {
		writeReg({ version: 2, areas: [] });
		const r = cli(["which", dir]);
		expect(r.code).toBe(0);
		expect(r.err).toContain("areas file: version 2 is not 1");
	});
	test("explain gives the reason for each line", () => {
		writeReg({ version: 1, owner: "tools", areas: [{ name: "a", paths: [dir] }, { name: "b", paths: [path.join(dir, "deep")], allow: ["g"] }] });
		const r = cli(["explain", path.join(dir, "deep/x")]);
		expect(r.code).toBe(0);
		expect(r.out).toContain(`area      b: ${path.join(dir, "deep/x")} is under ${path.join(dir, "deep")}`);
		expect(r.out).toContain("allow     g  (from the deepest area, b)");
		expect(r.out).toContain("deny      -  (every deny of every matching area)");
	});
	test("list: json and text", () => {
		writeReg({ version: 1, owner: "tools", areas: [{ name: "a", paths: ["rel", "~/x"], deny: ["l"], modes: ["Do Not Disturb", "", 7], from: "seed" }] });
		const j = JSON.parse(cli(["list", "--json"]).out);
		expect(j).toEqual({ areas_file: { file: regFile(), present: true, owner: "tools" }, areas: [{ name: "a", projects_folder: "~/x", paths: ["rel", "~/x"], allow: [], deny: ["l"], modes: ["Do Not Disturb"], from: "seed" }] });
		expect(cli(["list"]).out).toBe('a  rel ~/x  deny: l  modes: "Do Not Disturb"  from: seed\n');
	});
	test("list: an area with projects_folder false reports projects_folder null", () => {
		writeReg({ version: 1, owner: "tools", areas: [{ name: "oss", paths: ["~/x", "~/y"], projects_folder: false }] });
		expect(JSON.parse(cli(["list", "--json"]).out).areas[0].projects_folder).toBe(null);
	});
	test("focus set / get / clear", () => {
		writeReg({ version: 1, owner: "tools", areas: [{ name: "a", paths: ["~/a"] }, { name: "b", paths: ["~/b"] }] });
		expect(cli(["focus", "get"]).out).toBe("everything\nmode   -\nknown  -\n");
		const s = cli(["focus", "set", "b", "a", "--by", "hammerspoon"]);
		expect(s).toMatchObject({ code: 0, out: "a b\n" });
		const f = JSON.parse(fs.readFileSync(focusFile(), "utf8"));
		expect(f).toMatchObject({ version: 1, areas: ["b", "a"], by: "hammerspoon" });
		expect(typeof f.at).toBe("number");
		expect(JSON.parse(cli(["focus", "get", "--json"]).out)).toEqual({ file: focusFile(), view: ["a", "b"], direct: true, mode: null, modes: [], looks: {}, at: f.at, by: "hammerspoon" });
		expect(cli(["focus", "clear"]).out).toBe("everything\n");
		expect(JSON.parse(fs.readFileSync(focusFile(), "utf8")).areas).toBe(null);
		expect(fs.readdirSync(path.dirname(focusFile()))).toEqual(["focus.json"]);
	});
	test("focus mode: a mode writes no areas; set and clear keep the mode and the known list", () => {
		writeReg({ version: 1, owner: "tools", areas: [{ name: "a", paths: ["~/a"], modes: ["Work"] }, { name: "b", paths: ["~/b"], modes: ["Work", "Do Not Disturb"] }] });
		const read = () => JSON.parse(fs.readFileSync(focusFile(), "utf8"));
		expect(cli(["focus", "set", "a"]).out).toBe("a\n");
		// a new mode ends the direct focus
		expect(cli(["focus", "mode", "Do Not Disturb", "--known", "Work", "--known", "Do Not Disturb", "--by", "hs"])).toMatchObject({ code: 0, out: "b\n" });
		expect(read()).toMatchObject({ version: 1, mode: "Do Not Disturb", modes: ["Work", "Do Not Disturb"], by: "hs" });
		expect("areas" in read()).toBe(false);
		// a mode with no list keeps the file's list
		expect(cli(["focus", "mode", "Work"]).out).toBe("a b\n");
		expect(read().modes).toEqual(["Work", "Do Not Disturb"]);
		// the areas writer keeps the mode and the list
		expect(cli(["focus", "set", "b"]).out).toBe("b\n");
		expect(read()).toMatchObject({ areas: ["b"], mode: "Work", modes: ["Work", "Do Not Disturb"] });
		expect(cli(["focus", "get"]).out).toBe('b\nmode   "Work"  (an areas list decides the view)\nknown  "Work" "Do Not Disturb"\n');
		expect(cli(["focus", "clear"]).out).toBe("a b\n");
		expect(read()).toMatchObject({ areas: null, mode: "Work", modes: ["Work", "Do Not Disturb"] });
		const g = JSON.parse(cli(["focus", "get", "--json"]).out);
		expect(g).toMatchObject({ view: ["a", "b"], direct: false, mode: "Work", modes: ["Work", "Do Not Disturb"] });
		// clear the mode
		expect(cli(["focus", "mode", "--clear"]).out).toBe("everything\n");
		expect(read()).toMatchObject({ mode: null, modes: ["Work", "Do Not Disturb"] });
		expect(cli(["focus", "mode"]).code).toBe(2);
		expect(cli(["focus", "mode", ""]).code).toBe(2);
		expect(fs.readdirSync(path.dirname(focusFile()))).toEqual(["focus.json"]);
	});

	test("focus mode --look writes the looks; set, clear and a mode with no --look keep them; get --json reports them", () => {
		writeReg({ version: 1, owner: "tools", areas: [{ name: "a", paths: ["~/a"], modes: ["Work"] }] });
		const read = () => JSON.parse(fs.readFileSync(focusFile(), "utf8"));
		const looks = { Work: { symbol: "briefcase.fill", tint: "systemTealColor" }, Sleep: { tint: "systemIndigoColor" }, "a=b": { symbol: "x" } };
		expect(cli(["focus", "mode", "Work", "--look", "Work=briefcase.fill,systemTealColor", "--look", "Sleep=,systemIndigoColor", "--look", "a=b=x"]).code).toBe(0);
		expect(read().looks).toEqual(looks);
		cli(["focus", "set", "a"]);
		cli(["focus", "clear"]);
		cli(["focus", "mode", "Sleep"]);
		expect(read()).toMatchObject({ mode: "Sleep", looks });
		expect(JSON.parse(cli(["focus", "get", "--json"]).out).looks).toEqual(looks);
		// given looks replace the file's
		cli(["focus", "mode", "Work", "--look", "Work=moon.fill"]);
		expect(read().looks).toEqual({ Work: { symbol: "moon.fill" } });
		for (const bad of ["Work", "=x,y", "Work=", "Work=,"]) expect(cli(["focus", "mode", "Work", "--look", bad]).code).toBe(2);
		expect(read().looks).toEqual({ Work: { symbol: "moon.fill" } });
	});
	test("focus set refuses an unknown name, says which, and writes nothing", () => {
		writeReg({ version: 1, owner: "tools", areas: [{ name: "a", paths: ["~/a"] }] });
		const r = cli(["focus", "set", "a", "zz", "yy"]);
		expect(r.code).toBe(1);
		expect(r.err).toContain("not in the areas file: zz yy");
		expect(fs.existsSync(focusFile())).toBe(false);
		expect(cli(["focus", "set"]).code).toBe(2);
	});
	test("import: dry run, then write; owner hand refuses with 1", () => {
		const yml = path.join(dir, "domains.yml");
		fs.writeFileSync(yml, "domains:\n  dev: { root: ~/source }\n  research: { root: ~/papers, also: [~/source/citer] }\n  clients: { root: ~/clients }\n");
		const dry = cli(["import", "--from", yml, "--dry-run"]);
		expect(dry.code).toBe(0);
		expect(fs.existsSync(regFile())).toBe(false);
		const r = cli(["import", "--from", yml]);
		expect(r.code).toBe(0);
		const written = JSON.parse(fs.readFileSync(regFile(), "utf8"));
		expect(written).toEqual(JSON.parse(dry.out));
		expect(written).toEqual({
			version: 1,
			owner: "tools",
			areas: [
				{ name: "dev", paths: ["~/source"] },
				{ name: "research", paths: ["~/papers", "~/source/citer"] },
				{ name: "clients", paths: ["~/clients"] },
			],
		});
		expect(fs.readFileSync(regFile(), "utf8").endsWith("}\n")).toBe(true);
		// Run again: nothing changes.
		const before = fs.readFileSync(regFile(), "utf8");
		expect(cli(["import", "--from", yml]).code).toBe(0);
		expect(fs.readFileSync(regFile(), "utf8")).toBe(before);
		writeReg({ ...written, owner: "hand" });
		const h = cli(["import", "--from", yml]);
		expect(h.code).toBe(1);
		expect(h.err).toContain("refused");
	});
	test("import with a busy lock exits 1", () => {
		writeReg({ version: 1, owner: "tools", areas: [] });
		fs.mkdirSync(`${regFile()}.lock`);
		fs.writeFileSync(`${regFile()}.lock/pid`, `${process.pid}\n`);
		const yml = path.join(dir, "d.yml");
		fs.writeFileSync(yml, "domains:\n  a: { root: ~/a }\n");
		const r = cli(["import", "--from", yml]);
		expect(r.code).toBe(3);
		expect(r.err).toContain("locked by process");
	});
});
