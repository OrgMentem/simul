import { afterAll, beforeEach, describe, expect, spyOn, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import {
	anchorsFor, canonicalSpheresFile, readForWrite, readSpheresFile, Refused, spheresFileFrom, seedMerge, updateSpheresFile,
	readFocus, which, withLock, writeFocus, writeMode, type Raw,
	projectFacts, whichExplain, parseSpheresFile,
} from "../src/index.ts";
import { canonicalPath } from "../src/anchors.ts";
import { writeTextAtomic } from "../src/write.ts";
import { replaceFile } from "../src/kit/engine/disk.ts";
import seedF from "../../tests/fixtures/spheres/seed.json";

const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "simul-spheres-test-")));
afterAll(() => fs.rmSync(ROOT, { recursive: true, force: true }));
let dir = "";
let n = 0;
beforeEach(() => {
	dir = path.join(ROOT, `t${n++}`);
	fs.mkdirSync(dir, { recursive: true });
});
const BIN = path.join(import.meta.dir, "..", "..", "bin", "simul");

/** A process id that is not alive: a child that has exited. */
function deadPid(): number {
	const p = Bun.spawnSync(["true"]);
	return p.pid;
}

describe("lock", () => {
	test("a lock held by a live pid is refused after 2 s and left in place", () => {
		const lock = path.join(dir, "spheres.json.lock");
		fs.mkdirSync(lock);
		fs.writeFileSync(path.join(lock, "pid"), `${process.ppid}\n`);
		const log = path.join(dir, "sleep-ms");
		const spawn = Bun.spawnSync;
		const hook = spyOn(Bun, "spawnSync").mockImplementation((argv: string[]) => spawn(argv, { env: {
			...process.env, PERL5OPT: "-MSimulTestLock", PERL5LIB: path.resolve(import.meta.dir, "../../tests/helpers"),
			SIMUL_TEST_SLEEP_LOG: log,
		} }));
		let err: unknown;
		try { withLock(lock, () => 1); }
		catch (e) { err = e; }
		finally { hook.mockRestore(); }
		expect(err).toBeInstanceOf(Refused);
		expect((err as Refused).code).toBe("lock-busy");
		expect(Number(fs.readFileSync(log, "utf8"))).toBe(2000);
		expect(fs.readFileSync(path.join(lock, "pid"), "utf8").trim()).toBe(String(process.ppid));
	});
	test("a default writer waits for live lock handoffs without extending an explicit wait", () => {
		const file = path.join(dir, "spheres.json"), lock = `${file}.lock`, log = path.join(dir, "sleep-ms");
		fs.writeFileSync(file, '{"version":2,"owner":"tools","spheres":[]}\n');
		fs.mkdirSync(lock);
		fs.writeFileSync(path.join(lock, "pid"), `${process.ppid}\n`);
		const spawn = Bun.spawnSync;
		const hook = spyOn(Bun, "spawnSync").mockImplementation((argv: string[]) => spawn(argv, { env: {
			...process.env, PERL5OPT: "-MSimulTestLock", PERL5LIB: path.resolve(import.meta.dir, "../../tests/helpers"),
			SIMUL_TEST_SLEEP_LOG: log, SIMUL_TEST_LOCK_PATH: lock,
			SIMUL_TEST_LOCK_HANDOFFS: `${process.pid},${process.ppid},${process.pid},0`,
		} }));
		const change = (raw: Raw | null) => ({ ...raw!, complete: true });
		try {
			expect(() => updateSpheresFile(file, change, { timeoutMs: 800 })).toThrow(Refused);
			expect(Number(fs.readFileSync(log, "utf8"))).toBe(800);
			expect(JSON.parse(fs.readFileSync(file, "utf8")).complete).toBeUndefined();
			fs.writeFileSync(path.join(lock, "pid"), `${process.ppid}\n`);
			updateSpheresFile(file, change);
		} finally {
			hook.mockRestore();
		}
		expect(Number(fs.readFileSync(log, "utf8"))).toBe(3000);
		expect(JSON.parse(fs.readFileSync(file, "utf8")).complete).toBe(true);
		expect(fs.existsSync(lock)).toBe(false);
	});
	test("a lock whose pid is dead is taken, and removed afterwards", () => {
		const lock = path.join(dir, "spheres.json.lock");
		fs.mkdirSync(lock);
		fs.writeFileSync(path.join(lock, "pid"), `${deadPid()}\n`);
		let seen = "";
		expect(withLock(lock, () => { seen = fs.readFileSync(path.join(lock, "pid"), "utf8").trim(); return 7; })).toBe(7);
		expect(seen).toBe(String(process.pid));
		expect(fs.existsSync(lock)).toBe(false);
	});
	test("an old lock with a live pid is not taken", () => {
		const lock = path.join(dir, "spheres.json.lock");
		fs.mkdirSync(lock);
		fs.writeFileSync(path.join(lock, "pid"), `${process.ppid}\n`);
		const old = new Date(Date.now() - 365 * 86400_000);
		fs.utimesSync(lock, old, old);
		fs.utimesSync(path.join(lock, "pid"), old, old);
		expect(() => withLock(lock, () => 1, { timeoutMs: 200 })).toThrow(Refused);
		expect(fs.existsSync(path.join(lock, "pid"))).toBe(true);
	});
	test("a stale reading does not remove a lock that another writer took", () => {
		const lock = path.join(dir, "spheres.json.lock");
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
		const file = path.join(dir, "spheres.json");
		expect(() => updateSpheresFile(file, () => { throw new Error("boom"); })).toThrow("boom");
		expect(fs.existsSync(`${file}.lock`)).toBe(false);
		expect(fs.existsSync(file)).toBe(false);
	});
});

describe("spheres file writer", () => {
	test("format: two-space indents, final newline, unknown keys and order kept, no temp file left", () => {
		const file = path.join(dir, "spheres.json");
		const start = { version: 2, "x-top": { a: 1 }, owner: "tools", spheres: [{ name: "z", projects_folder: "~/z", "x-note": "k" }, { name: "a", projects_folder: "~/a" }], editors: { t: { k: true } } };
		fs.writeFileSync(file, JSON.stringify(start));
		updateSpheresFile(file, raw => seedMerge(raw, "seed", [{ name: "m", projects_folder: "~/m" }], "/Users/u").raw);
		const text = fs.readFileSync(file, "utf8");
		const expected = { ...start, spheres: [...start.spheres, { name: "m", projects_folder: "~/m", from: "seed" }] };
		expect(text).toBe(JSON.stringify(expected, null, 2) + "\n");
		expect(fs.readdirSync(dir)).toEqual(["spheres.json"]);
	});
	test("a write keeps the policy's mode; a new file is 0600", () => {
		const file = path.join(dir, "spheres.json");
		fs.writeFileSync(file, '{"version":2,"owner":"tools","spheres":[]}');
		fs.chmodSync(file, 0o640);
		updateSpheresFile(file, raw => ({ ...raw!, flag: true }));
		expect(fs.statSync(file).mode & 0o7777).toBe(0o640);
		const fresh = path.join(dir, "fresh.json");
		updateSpheresFile(fresh, () => ({ version: 2, owner: "tools", spheres: [] }));
		expect(fs.statSync(fresh).mode & 0o7777).toBe(0o600);
	});
	test("overlapping writes in the same millisecond keep separate temporary files", () => {
		const file = path.join(dir, "focus.json");
		const clock = spyOn(Date, "now").mockReturnValue(123);
		try {
			writeTextAtomic(file, "last", () => {
				writeTextAtomic(file, "first");
				expect(fs.readFileSync(file, "utf8")).toBe("first");
			});
		} finally { clock.mockRestore(); }
		expect(fs.readFileSync(file, "utf8")).toBe("last");
		expect(fs.readdirSync(dir)).toEqual(["focus.json"]);
	});
	test("a write through a linked parent folder succeeds", () => {
		fs.mkdirSync(path.join(dir, "real"));
		fs.symlinkSync(path.join(dir, "real"), path.join(dir, "linked"));
		writeTextAtomic(path.join(dir, "linked", "focus.json"), "{}\n");
		expect(fs.readFileSync(path.join(dir, "real", "focus.json"), "utf8")).toBe("{}\n");
	});
	test("an explicit equal number replaces its old spelling without changing an untouched number", () => {
		const file = path.join(dir, "spheres.json");
		const original = '{"version":2,"owner":"tools","spheres":[],"count":9007199254740993,"extra":{"scale":1.0}}';
		for (const copy of [true, false]) {
			fs.writeFileSync(file, original);
			updateSpheresFile(file, raw => {
				if (copy) return { ...raw!, count: 9007199254740992 };
				raw!.count = 9007199254740992;
				return raw!;
			});
			const text = fs.readFileSync(file, "utf8");
			expect(text).toContain('"count": 9007199254740992');
			expect(text).toContain('"scale": 1.0');
		}
	});
	test("a spread update retains raw number text and plain readers still return numbers", () => {
		const file = path.join(dir, "spheres.json");
		fs.writeFileSync(file, '{"version":2,"owner":"tools","spheres":[],"count":9007199254740993,"scale":1.0}');
		updateSpheresFile(file, raw => ({ ...raw!, flag: true }));
		const text = fs.readFileSync(file, "utf8");
		expect(text).toContain('"count": 9007199254740993');
		expect(text).toContain('"scale": 1.0');
		expect(readSpheresFile(file, "/Users/u")).toMatchObject({ present: true, raw: { count: 9007199254740992, scale: 1, flag: true } });
	});
	test("a symbolic link stays: the lock and the write are at the file that it names", () => {
		const real = path.join(dir, "simul", "spheres.json");
		fs.mkdirSync(path.dirname(real));
		fs.writeFileSync(real, JSON.stringify({ version: 2, owner: "tools", spheres: [] }));
		const link = path.join(dir, "spheres.json");
		fs.symlinkSync(real, link);
		// A live program holds the lock beside the file that the link names: the writer waits for it.
		fs.mkdirSync(`${real}.lock`);
		fs.writeFileSync(`${real}.lock/pid`, `${process.pid}\n`);
		expect(() => updateSpheresFile(link, r => r!, { timeoutMs: 100 })).toThrow(Refused);
		fs.rmSync(`${real}.lock`, { recursive: true });
		updateSpheresFile(link, raw => seedMerge(raw, "seed", [{ name: "m", projects_folder: "~/m" }], "/Users/u").raw);
		expect(fs.lstatSync(link).isSymbolicLink()).toBe(true);
		expect(JSON.parse(fs.readFileSync(real, "utf8")).spheres).toEqual([{ name: "m", projects_folder: "~/m", from: "seed" }]);
		expect(fs.readdirSync(dir).sort()).toEqual(["simul", "spheres.json"]);
		expect(fs.readdirSync(path.dirname(real))).toEqual(["spheres.json"]);
	});
	test("a missing target beyond a symlinked parent waits for the physical lock", () => {
		const parent = path.join(dir, "dotfiles/config");
		const alias = path.join(dir, "config");
		const real = path.join(dir, "dotfiles/spheres.json");
		const file = path.join(alias, "spheres.json");
		fs.mkdirSync(parent, { recursive: true });
		fs.symlinkSync(parent, alias);
		fs.symlinkSync("../spheres.json", file);
		const fresh = { version: 2, owner: "tools", spheres: [] };
		withLock(`${real}.lock`, () => {
			expect(() => updateSpheresFile(file, () => fresh, { timeoutMs: 100 })).toThrow(`${real}.lock`);
			expect(fs.existsSync(real)).toBe(false);
		});
		updateSpheresFile(file, () => fresh);
		expect(fs.lstatSync(file).isSymbolicLink()).toBe(true);
		expect(JSON.parse(fs.readFileSync(real, "utf8"))).toEqual(fresh);
	});
	for (const absolute of [false, true]) {
		test(`physical path: a ${absolute ? "absolute" : "relative"} link target follows a directory link before applying ..`, () => {
			const config = path.join(dir, "config");
			const other = path.join(dir, "other");
			const file = path.join(config, "spheres.json");
			const real = path.join(other, "real.json");
			fs.mkdirSync(config);
			fs.mkdirSync(path.join(other, "nested"), { recursive: true });
			fs.symlinkSync(path.join(other, "nested"), path.join(config, "bridge"));
			fs.symlinkSync(`${absolute ? `${config}/` : ""}bridge/../real.json`, file);
			const fresh = { version: 2, owner: "tools", spheres: [] };
			withLock(`${real}.lock`, () => {
				expect(() => updateSpheresFile(file, () => fresh, { timeoutMs: 100 })).toThrow(`${real}.lock`);
			});
			updateSpheresFile(file, () => fresh);
			expect(JSON.parse(fs.readFileSync(real, "utf8"))).toEqual(fresh);
			expect(fs.existsSync(path.join(config, "real.json"))).toBe(false);
		});
	}
	test("physical path: a dangling directory link leads to a new target folder", () => {
		const file = path.join(dir, "spheres.json");
		const bridge = path.join(dir, "bridge");
		fs.symlinkSync("new/config", bridge);
		fs.symlinkSync("bridge/real.json", file);
		const fresh = { version: 2, owner: "tools", spheres: [] };
		updateSpheresFile(file, () => fresh);
		expect(JSON.parse(fs.readFileSync(path.join(dir, "new/config/real.json"), "utf8"))).toEqual(fresh);
		expect(fs.readlinkSync(bridge)).toBe("new/config");
	});
	test("physical path: 39 links succeed and 40 fail, as in the shell writer", () => {
		const real = path.join(dir, "real.json");
		let file = real;
		for (let i = 1; i <= 39; i++) {
			const link = path.join(dir, `link-${i}`);
			fs.symlinkSync(file, link);
			file = link;
		}
		const fresh = { version: 2, owner: "tools", spheres: [] };
		updateSpheresFile(file, () => fresh);
		const tooLong = path.join(dir, "link-40");
		fs.symlinkSync(file, tooLong);
		expect(() => updateSpheresFile(tooLong, () => ({ ...fresh, flag: true }))).toThrow("too many symbolic links");
		expect(JSON.parse(fs.readFileSync(real, "utf8"))).toEqual(fresh);
	});
	test("an update refuses a destination that changes while taking the lock", () => {
		const first = path.join(dir, "first");
		const second = path.join(dir, "second");
		const config = path.join(dir, "config");
		const start = '{"version":2,"owner":"tools","spheres":[]}\n';
		for (const parent of [first, second]) {
			fs.mkdirSync(parent);
			fs.writeFileSync(path.join(parent, "spheres.json"), start);
		}
		fs.symlinkSync(first, config);
		const app = path.join(dir, "update.ts");
		fs.writeFileSync(app, `
			import * as fs from "node:fs";
			import { Refused, updateSpheresFile } from ${JSON.stringify(path.resolve(import.meta.dir, "../src/write.ts"))};
			const [config, second] = ${JSON.stringify([config, second])};
			const spawnSync = Bun.spawnSync;
			// Retarget at the process boundary without replacing the real lock acquisition.
			Bun.spawnSync = (cmd, opts) => {
				if (cmd[2] === "--lock") {
					fs.symlinkSync(second, config + ".new");
					fs.renameSync(config + ".new", config);
				}
				return spawnSync(cmd, opts);
			};
			try {
				updateSpheresFile(config + "/spheres.json", raw => ({ ...raw, flag: true }));
				console.log("updated");
			} catch (e) {
				if (!(e instanceof Refused)) throw e;
				console.log(e.code);
			}
		`);
		const r = Bun.spawnSync([process.execPath, app]);
		expect(r.exitCode).toBe(0);
		expect(r.stdout.toString().trim()).toBe("target-changed");
		for (const parent of [first, second]) {
			expect(fs.readFileSync(path.join(parent, "spheres.json"), "utf8")).toBe(start);
		}
	});
	test("a link to a missing file: the write creates that file, and the link stays", () => {
		const real = path.join(dir, "simul", "spheres.json");
		const link = path.join(dir, "spheres.json");
		fs.symlinkSync(real, link);
		updateSpheresFile(link, raw => seedMerge(raw, "seed", [{ name: "m", projects_folder: "~/m" }], "/Users/u").raw);
		expect(fs.lstatSync(link).isSymbolicLink()).toBe(true);
		expect(JSON.parse(fs.readFileSync(real, "utf8")).owner).toBe("tools");
	});
	test("owner hand: refused, file unchanged", () => {
		const file = path.join(dir, "spheres.json");
		const text = '{"version":2,"owner":"hand","spheres":[]}';
		fs.writeFileSync(file, text);
		let err: unknown;
		try { updateSpheresFile(file, r => r!); } catch (e) { err = e; }
		expect((err as Refused).code).toBe("owner-hand");
		expect(fs.readFileSync(file, "utf8")).toBe(text);
		expect(fs.existsSync(`${file}.lock`)).toBe(false);
	});
	test("an unrecognised owner object counts as hand, even without a string representation", () => {
		const file = path.join(dir, "spheres.json");
		const text = '{"version":2,"owner":{"toString":false},"spheres":[]}';
		fs.writeFileSync(file, text);
		expect(() => updateSpheresFile(file, r => r!)).toThrow(Refused);
		expect(fs.readFileSync(file, "utf8")).toBe(text);
	});
	test("no owner key is hand: refused", () => {
		const file = path.join(dir, "spheres.json");
		fs.writeFileSync(file, '{"version":2,"spheres":[]}');
		expect(() => updateSpheresFile(file, r => r!)).toThrow(Refused);
	});
	test("a file that is not JSON is not overwritten", () => {
		const file = path.join(dir, "spheres.json");
		fs.writeFileSync(file, "{ nope");
		expect(() => readForWrite(file)).toThrow(Refused);
		expect(fs.readFileSync(file, "utf8")).toBe("{ nope");
	});
	for (const c of seedF.cases)
		test(`seed.json on disk: ${c.name}`, () => {
			const file = path.join(dir, "spheres.json");
			if (c.start) fs.writeFileSync(file, JSON.stringify(c.start, null, 2) + "\n");
			let refused = false;
			for (const s of c.steps) {
				try {
					updateSpheresFile(file, raw => seedMerge(raw, s.source as "seed" | "import", s.entries, c.home).raw);
				} catch (e) {
					if (!(e instanceof Refused)) throw e;
					refused = true;
				}
			}
			expect(refused).toBe(c.expect.result === "owner_hand");
			const sort = (r: Raw) => ({ ...r, spheres: [...(r.spheres as Raw[])].sort((a, b) => String(a.name).localeCompare(String(b.name))) });
			expect(sort(JSON.parse(fs.readFileSync(file, "utf8")))).toEqual(sort(c.expect.file));
		});
});

describe("focus writers", () => {
	const file = () => path.join(dir, "focus.json");
	const read = () => JSON.parse(fs.readFileSync(file(), "utf8"));
	test("the spheres writer keeps the mode", () => {
		writeMode(file(), "Work", "hs");
		writeFocus(file(), ["a"], "radar");
		expect(read()).toMatchObject({ version: 2, spheres: ["a"], mode: "Work", by: "radar" });
		writeFocus(file(), null, "radar");
		expect(read().mode).toBe("Work");
	});
	test("the spheres writer keeps the known modes", () => {
		writeMode(file(), "Work", "hs", ["Work", "Sleep"]);
		writeFocus(file(), ["a"], "radar");
		expect(read().modes).toEqual(["Work", "Sleep"]);
	});
	test("a writer stops when it cannot read the existing file, and keeps its bytes; a reader falls back", () => {
		const bytes = '{"version":2,"mode":"Work","modes":["Work"],"looks":{"Work":{"symbol":"b"}},"at":1,"by":"hook"}';
		fs.writeFileSync(file(), bytes);
		const real = fs.readFileSync;
		for (const code of ["EACCES", "EIO"]) {
			const failing = spyOn(fs, "readFileSync").mockImplementation(((p: fs.PathOrFileDescriptor, ...rest: []) => {
				if (p === file()) throw Object.assign(new Error(`${code}: read refused`), { code });
				return real(p, ...rest);
			}) as typeof fs.readFileSync);
			try {
				expect(readFocus(file())).toBeNull();
				expect(() => writeFocus(file(), ["a"], "radar")).toThrow(code);
				expect(() => writeMode(file(), "Sleep", "hs")).toThrow(code);
				expect(() => writeMode(file(), "Sleep", "hs", ["Sleep"], {})).toThrow(code);
			} finally { failing.mockRestore(); }
			expect(fs.readFileSync(file(), "utf8")).toBe(bytes);
			expect(fs.readdirSync(dir)).toEqual(["focus.json"]);
		}
	});
	test("the mode writer writes no spheres", () => {
		writeFocus(file(), ["a"], "radar");
		writeMode(file(), "Work", "hs");
		expect(read()).toEqual({ version: 2, mode: "Work", at: read().at, by: "hs" });
	});
	test("the mode writer writes a list it is given, and keeps one it is not given", () => {
		writeMode(file(), "Work", "hs", ["Work", "", "Work", "Sleep"]);
		expect(read().modes).toEqual(["Work", "Sleep"]);
		writeMode(file(), null, "hs");
		expect(read()).toMatchObject({ mode: null, modes: ["Work", "Sleep"] });
	});
	test("the spheres writer keeps the looks", () => {
		writeMode(file(), "Work", "hs", undefined, { Work: { symbol: "briefcase.fill" } });
		writeFocus(file(), ["a"], "radar");
		expect(read().looks).toEqual({ Work: { symbol: "briefcase.fill" } });
		// a hook's raw entry goes through the reader's rules
		fs.writeFileSync(file(), JSON.stringify({ version: 2, mode: "Work", looks: { Work: { symbol: "b", style: "x" }, Bad: 7 }, at: 1, by: "hook" }));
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
		const reg = canonicalSpheresFile(spheresFileFrom({ version: 2, spheres: [{ name: "v", projects_folder: "/var/folders" }] }, "/h"));
		expect(which(anchorsFor("/private/var/folders/x").anchors, reg, "/h").spheres).toEqual(["v"]);
		const reg2 = canonicalSpheresFile(spheresFileFrom({ version: 2, spheres: [{ name: "v", projects_folder: "/private/var/folders" }] }, "/h"));
		expect(which(anchorsFor("/var/folders/x/not-there").anchors, reg2, "/h").spheres).toEqual(["v"]);
	});
	test("a symlinked folder matches its target, both ways", () => {
		fs.mkdirSync(path.join(dir, "real/sub"), { recursive: true });
		fs.symlinkSync(path.join(dir, "real"), path.join(dir, "link"));
		const viaLink = canonicalSpheresFile(spheresFileFrom({ version: 2, spheres: [{ name: "d", projects_folder: path.join(dir, "link") }] }, "/h"));
		expect(which(anchorsFor(path.join(dir, "real/sub")).anchors, viaLink, "/h").spheres).toEqual(["d"]);
		const viaReal = canonicalSpheresFile(spheresFileFrom({ version: 2, spheres: [{ name: "d", projects_folder: path.join(dir, "real") }] }, "/h"));
		expect(which(anchorsFor(path.join(dir, "link/sub/new.ts")).anchors, viaReal, "/h").spheres).toEqual(["d"]);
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
		const reg = canonicalSpheresFile(spheresFileFrom({ version: 2, spheres: [{ name: "r", projects_folder: repo }] }, "/h"));
		expect(which(a.anchors, reg, "/h").spheres).toEqual(["r"]);
		// A plain copy (like an omp task copy) is not a linked worktree.
		fs.cpSync(repo, path.join(dir, "copy"), { recursive: true });
		expect(anchorsFor(path.join(dir, "copy/src")).anchors).toEqual([path.join(dir, "copy/src")]);
	});
	test("an ovnfs checkout is in the spheres of its source folder, by ovnfs's state only", () => {
		const keep = Object.fromEntries(["OVNFS_MOUNT", "OVNFS_STATE"].map(k => [k, process.env[k]]));
		const mount = path.join(dir, "mount"), state = path.join(dir, "state");
		const repo = path.join(dir, "work/app"), linked = path.join(dir, "linked"), plain = path.join(dir, "work/notes");
		const git = (cwd: string, ...args: string[]) => {
			const r = Bun.spawnSync(["git", "-c", "user.name=t", "-c", "user.email=t@example.test", ...args], { cwd });
			if (r.exitCode) throw new Error(r.stderr.toString());
		};
		const save = (sources: Record<string, string>) => {
			fs.writeFileSync(path.join(state, "next"), JSON.stringify({
				bases: Object.entries(sources).map(([name, dir]) => ({ id: `b_${name}`, dir })),
				checkouts: Object.keys(sources).map(name => ({ name, base: `b_${name}` })),
			}));
			fs.renameSync(path.join(state, "next"), path.join(state, "state.json"));
		};
		for (const d of [repo, plain, state, ...["fix", "side", "notes", "other"].map(n => path.join(mount, n, "src"))]) fs.mkdirSync(d, { recursive: true });
		git(repo, "init", "-q");
		git(repo, "commit", "--allow-empty", "-qm", "x");
		git(repo, "worktree", "add", "-q", linked);
		// ovnfs gives a Git checkout its own git folder outside it.
		for (const n of ["fix", "side", "other"]) git(mount, "init", "-q", "--separate-git-dir", path.join(state, n), path.join(mount, n));
		const reg = canonicalSpheresFile(spheresFileFrom({ version: 2,
			spheres: [{ name: "work", projects_folder: path.join(dir, "work"), allow: ["A"], deny: ["D"] }],
			projects: { [repo]: { deny: ["P"] } }, lists: { A: { restricted: true, items: [] }, D: { items: [] }, P: { items: [] } } }, dir));
		const at = (p: string) => { const { spheres, allow, deny } = which(projectFacts(p), reg, dir); return { spheres, allow, deny }; };
		const none = { spheres: [], allow: [], deny: [] };
		try {
			process.env.OVNFS_MOUNT = mount;
			process.env.OVNFS_STATE = state;
			expect(at(path.join(mount, "fix/src"))).toEqual(none);
			save({ fix: repo, side: linked, notes: plain });
			const fix = projectFacts(path.join(mount, "fix/src"));
			expect([fix.anchors, fix.project_keys]).toEqual([[path.join(mount, "fix/src"), path.join(repo, "src")], [path.join(mount, "fix"), repo]]);
			expect(at(path.join(mount, "fix/src"))).toEqual({ spheres: ["work"], allow: ["A"], deny: ["D", "P"] });
			// The source is a linked worktree: its primary checkout counts too.
			expect(projectFacts(path.join(mount, "side")).project_keys).toEqual([path.join(mount, "side"), linked, repo]);
			expect(at(path.join(mount, "side/src")).deny).toEqual(["D", "P"]);
			expect(at(path.join(mount, "notes/src"))).toEqual({ spheres: ["work"], allow: ["A"], deny: ["D"] });
			expect(at(path.join(mount, "other/src"))).toEqual(none);
			// A repository around the mount is the project root of a checkout without Git.
			git(dir, "init", "-q");
			const above = projectFacts(path.join(mount, "notes"));
			expect([above.anchors, above.project_keys]).toEqual([[path.join(mount, "notes"), plain], [dir]]);
			fs.rmSync(path.join(dir, ".git"), { recursive: true });
			git(mount, "init", "-q");
			fs.writeFileSync(path.join(mount, "notes/a.md"), "");
			fs.writeFileSync(path.join(plain, "a.md"), "");
			// A placement of the source still applies, also to a file in it.
			fs.writeFileSync(path.join(mount, "notes/new.md"), "");
			for (const p of ["notes", "notes/a.md", "notes/new.md"]) expect(projectFacts(path.join(mount, p)).project_keys).toEqual([mount, plain]);
			fs.rmSync(path.join(mount, ".git"), { recursive: true });
			// The name comes back with another source; then the source folder goes away.
			save({ fix: linked });
			expect(projectFacts(path.join(mount, "fix")).anchors).toEqual([path.join(mount, "fix"), linked, repo]);
			// Also with the facts that a session keeps.
			const cache = new Map();
			save({ fix: repo });
			expect(projectFacts(path.join(mount, "fix"), cache).project_keys).toEqual([path.join(mount, "fix"), repo]);
			save({ fix: plain });
			expect(projectFacts(path.join(mount, "fix"), cache).project_keys).toEqual([path.join(mount, "fix"), plain]);
			// A worktree below the source: the copy's .git file names the primary checkout, and the worktree itself comes first.
			const inner = path.join(repo, "wt");
			git(repo, "worktree", "add", "-q", inner);
			fs.cpSync(inner, path.join(mount, "fix/wt"), { recursive: true });
			save({ fix: repo });
			expect(projectFacts(path.join(mount, "fix/wt")).project_keys).toEqual([path.join(mount, "fix/wt"), inner, repo]);
			save({ fix: path.join(dir, "gone") });
			expect(at(path.join(mount, "fix/src"))).toEqual(none);
			// A regular file at the former source path is not a source folder.
			save({ fix: path.join(plain, "a.md") });
			expect(at(path.join(mount, "fix/src"))).toEqual(none);
			// A state that cannot be read leaves the checkout its own spheres; it never throws.
			save({ fix: repo });
			process.env.OVNFS_STATE = path.join(state, "state.json");
			expect(at(path.join(mount, "fix/src"))).toEqual(none);
			process.env.OVNFS_STATE = state;
			fs.chmodSync(state, 0);
			try { expect(at(path.join(mount, "fix/src"))).toEqual(none); } finally { fs.chmodSync(state, 0o700); }
		} finally {
			for (const [k, v] of Object.entries(keep)) if (v === undefined) delete process.env[k]; else process.env[k] = v;
		}
	});
	test("a linked checkout reads common remotes and active checkout markers", () => {
		const repo = path.join(dir, "repo"), worktree = path.join(dir, "linked");
		fs.mkdirSync(repo);
		const git = (...args: string[]) => {
			const r = Bun.spawnSync(["git", ...args], { cwd: repo });
			if (r.exitCode !== 0) throw new Error(r.stderr.toString());
		};
		git("init", "-q");
		git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.test", "commit", "--allow-empty", "-qm", "Start");
		git("config", "--add", "remote.origin.url", "ssh://git@GITHUB.com:2222/Acme/Tide.git");
		git("config", "--add", "remote.origin.url", "https://example.test/Team/Tide.git");
		git("worktree", "add", "-q", worktree);
		const gitConfig = path.join(repo, ".git", "config");
		fs.renameSync(gitConfig, path.join(repo, ".git", "common-config"));
		fs.symlinkSync("common-config", gitConfig);
		fs.mkdirSync(path.join(worktree, "sub"));
		fs.writeFileSync(path.join(worktree, ".kata.toml"), '[project]\nname = "tide"\n');
		fs.writeFileSync(path.join(worktree, "sub", "marker"), "");
		const facts = projectFacts(path.join(worktree, "sub"));
		expect(facts.project_keys).toEqual([worktree, repo]);
		const reg = canonicalSpheresFile(spheresFileFrom({
			version: 2, placements: { [repo]: "placed" }, spheres: [
				{ name: "placed" },
				{ name: "remote1", auto_adds: [{ kind: "remote", value: "github.com/Acme/*" }] },
				{ name: "remote2", auto_adds: [{ kind: "remote", value: "example.test/Team/Tide" }] },
				{ name: "marker", auto_adds: [{ kind: "marker", value: "sub/marker" }] },
				{ name: "kata", auto_adds: [{ kind: "marker", value: "kata:tide" }] },
			],
		}, dir));
		expect(whichExplain(facts, reg, dir).hits.map(h => [h.name, h.rank])).toEqual([["placed", 4], ["remote1", 2], ["remote2", 2], ["marker", 1], ["kata", 1]]);
		expect(whichExplain(projectFacts(repo), reg, dir).spheres).toEqual(["placed", "remote1", "remote2"]);
	});
});

function cli(args: string[], extra: Record<string, string> = {}) {
	const env = { ...process.env, XDG_CONFIG_HOME: path.join(dir, "config"), XDG_STATE_HOME: path.join(dir, "state"), ...extra };
	const r = Bun.spawnSync([BIN, ...args], { env, stdout: "pipe", stderr: "pipe" });
	return { code: r.exitCode, out: r.stdout.toString(), err: r.stderr.toString() };
}
const regFile = () => path.join(dir, "config/simul/spheres.json");
const focusFile = () => path.join(dir, "state/simul/focus.json");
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
	test("which: json schema and text; no spheres file", () => {
		const r = cli(["which", dir, "--json"]);
		expect(r.code).toBe(0);
		expect(JSON.parse(r.out)).toEqual({ path: dir, anchors: [dir], spheres_file: { file: regFile(), present: false, reason: "no file" }, spheres: [], allow: [], deny: [], project_deny: [], in_sphere: null });
		writeReg({ version: 2, owner: "tools", spheres: [{ name: "a", projects_folder: dir, allow: ["g"], deny: ["l"] }], lists: { g: { restricted: true, items: ["model:x/y"] }, l: { items: ["tool:grep"] } } });
		const j = JSON.parse(cli(["which", path.join(dir, "x"), "--json"]).out);
		expect(j).toMatchObject({ spheres: ["a"], allow: ["g"], deny: ["l"], in_sphere: "a", spheres_file: { present: true, owner: "tools" } });
		expect(cli(["which", path.join(dir, "x")]).out).toBe("spheres    a\nallow    g\ndeny     l\nin_sphere  a\n");
	});
	test("an unreadable spheres file is read as none and said on stderr; exit 0", () => {
		writeReg({ version: 42, spheres: [] });
		const r = cli(["which", dir]);
		expect(r.code).toBe(0);
		expect(r.err).toContain("spheres file: wrong_version");
	});
	test("explain gives the reason for each line", () => {
		writeReg({ version: 2, owner: "tools", spheres: [{ name: "a", projects_folder: dir }, { name: "b", projects_folder: path.join(dir, "deep"), allow: ["g"] }], lists: { g: { restricted: true, items: ["model:x/y"] } } });
		const r = cli(["explain", path.join(dir, "deep/x")]);
		expect(r.code).toBe(0);
		expect(r.out).toContain(`sphere    b: ${path.join(dir, "deep/x")} is under ${path.join(dir, "deep")}`);
		expect(r.out).toContain("allow     g  (from b)");
		expect(r.out).toContain("deny      -  (every deny of every matching sphere)");
	});
	test("list: json and text", () => {
		writeReg({ version: 2, owner: "tools", spheres: [{ name: "a", projects_folder: "rel", auto_adds: [{ kind: "folder", value: "/x" }], deny: ["l"], modes: ["Do Not Disturb", "", 7], from: "seed" }], lists: { l: { items: ["tool:grep"] } } });
		const j = JSON.parse(cli(["list", "--json"]).out);
		expect(j).toEqual({ spheres_file: { file: regFile(), present: true, owner: "tools" }, spheres: [{ name: "a", projects_folder: null, auto_adds: [{ kind: "folder", value: "/x" }], also_use: [], bundles: [], settings: {}, allow: [], deny: ["l"], modes: ["Do Not Disturb"], from: "seed" }] });
		expect(cli(["list"]).out).toBe('a  folder:/x  deny: l  modes: "Do Not Disturb"  from: seed\n');
	});
	test("list: a sphere with folder auto-adds can have no projects folder", () => {
		writeReg({ version: 2, owner: "tools", spheres: [{ name: "oss", projects_folder: null, auto_adds: [{ kind: "folder", value: "~/x" }, { kind: "folder", value: "~/y" }]}] });
		expect(JSON.parse(cli(["list", "--json"]).out).spheres[0].projects_folder).toBe(null);
	});
	test("focus set reports each spheres file problem once", () => {
		writeReg({ version: 2, owner: "tools", spheres: [{ name: "a" }, { name: "b", projects_folder: "relative" }] });
		const r = cli(["focus", "set", "a"]);
		expect(r.code).toBe(0);
		expect(r.out).toBe("a\n");
		expect(r.err.match(/invalid_projects_folder/g)).toEqual(["invalid_projects_folder"]);
	});
	test("focus set / get / clear", () => {
		writeReg({ version: 2, owner: "tools", spheres: [{ name: "a", projects_folder: "~/a" }, { name: "b", projects_folder: "~/b" }] });
		expect(cli(["focus", "get"]).out).toBe("everything\nmode   -\nknown  -\n");
		const s = cli(["focus", "set", "b", "a", "--by", "hammerspoon"]);
		expect(s).toMatchObject({ code: 0, out: "a b\n" });
		const f = JSON.parse(fs.readFileSync(focusFile(), "utf8"));
		expect(f).toMatchObject({ version: 2, spheres: ["b", "a"], by: "hammerspoon" });
		expect(typeof f.at).toBe("number");
		expect(JSON.parse(cli(["focus", "get", "--json"]).out)).toEqual({ file: focusFile(), view: ["a", "b"], direct: true, mode: null, modes: [], looks: {}, at: f.at, by: "hammerspoon" });
		expect(cli(["focus", "clear"]).out).toBe("everything\n");
		expect(JSON.parse(fs.readFileSync(focusFile(), "utf8")).spheres).toBe(null);
		expect(fs.readdirSync(path.dirname(focusFile()))).toEqual(["focus.json"]);
	});
	test("focus mode: a mode writes no spheres; set and clear keep the mode and the known list", () => {
		writeReg({ version: 2, owner: "tools", spheres: [{ name: "a", projects_folder: "~/a", modes: ["Work"] }, { name: "b", projects_folder: "~/b", modes: ["Work", "Do Not Disturb"] }] });
		const read = () => JSON.parse(fs.readFileSync(focusFile(), "utf8"));
		expect(cli(["focus", "set", "a"]).out).toBe("a\n");
		// a new mode ends the direct focus
		expect(cli(["focus", "mode", "Do Not Disturb", "--known", "Work", "--known", "Do Not Disturb", "--by", "hs"])).toMatchObject({ code: 0, out: "b\n" });
		expect(read()).toMatchObject({ version: 2, mode: "Do Not Disturb", modes: ["Work", "Do Not Disturb"], by: "hs" });
		expect("spheres" in read()).toBe(false);
		// a mode with no list keeps the file's list
		expect(cli(["focus", "mode", "Work"]).out).toBe("a b\n");
		expect(read().modes).toEqual(["Work", "Do Not Disturb"]);
		// the spheres writer keeps the mode and the list
		expect(cli(["focus", "set", "b"]).out).toBe("b\n");
		expect(read()).toMatchObject({ spheres: ["b"], mode: "Work", modes: ["Work", "Do Not Disturb"] });
		expect(cli(["focus", "get"]).out).toBe('b\nmode   "Work"  (a spheres list decides the view)\nknown  "Work" "Do Not Disturb"\n');
		expect(cli(["focus", "clear"]).out).toBe("a b\n");
		expect(read()).toMatchObject({ spheres: null, mode: "Work", modes: ["Work", "Do Not Disturb"] });
		const g = JSON.parse(cli(["focus", "get", "--json"]).out);
		expect(g).toMatchObject({ view: ["a", "b"], direct: false, mode: "Work", modes: ["Work", "Do Not Disturb"] });
		// clear the mode
		expect(cli(["focus", "mode", "--clear"]).out).toBe("everything\n");
		expect(read()).toMatchObject({ mode: null, modes: ["Work", "Do Not Disturb"] });
		expect(cli(["focus", "mode"]).code).toBe(2);
		expect(cli(["focus", "mode", ""]).code).toBe(2);
		for (const option of ["--help", "-h", "--claer"]) expect(cli(["focus", "mode", option]).code).toBe(2);
		expect(cli(["focus", "get"]).out).not.toContain('"--');
		expect(fs.readdirSync(path.dirname(focusFile()))).toEqual(["focus.json"]);
	});

	test("focus mode --look writes the looks; set, clear and a mode with no --look keep them; get --json reports them", () => {
		writeReg({ version: 2, owner: "tools", spheres: [{ name: "a", projects_folder: "~/a", modes: ["Work"] }] });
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
		writeReg({ version: 2, owner: "tools", spheres: [{ name: "a", projects_folder: "~/a" }] });
		const r = cli(["focus", "set", "a", "zz", "yy"]);
		expect(r.code).toBe(1);
		expect(r.err).toContain("not in the spheres file: zz yy");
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
			version: 2,
			owner: "tools",
			spheres: [
				{ name: "dev", projects_folder: "~/source" },
				{ name: "research", projects_folder: "~/papers", auto_adds: [{ kind: "folder", value: "~/source/citer" }] },
				{ name: "clients", projects_folder: "~/clients" },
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
		writeReg({ version: 2, owner: "tools", spheres: [] });
		fs.mkdirSync(`${regFile()}.lock`);
		fs.writeFileSync(`${regFile()}.lock/pid`, `${process.pid}\n`);
		const yml = path.join(dir, "d.yml");
		fs.writeFileSync(yml, "domains:\n  a: { root: ~/a }\n");
		const r = cli(["import", "--from", yml]);
		expect(r.code).toBe(3);
		expect(r.err).toContain("locked by process");
	});
});

test("a new file takes its place with one name, so a death during the write leaves no second one", () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "simul-replace-"));
	const temp = path.join(dir, "temp"), file = path.join(dir, "file");
	fs.writeFileSync(temp, "new");
	// A writer that dies right after a link: the unlink never runs.
	const link = fs.linkSync;
	const spy = spyOn(fs, "linkSync").mockImplementation((from, to) => { link(from, to); throw new Error("died"); });
	try {
		expect(replaceFile(temp, file, null)).toBe(true);
		expect(fs.statSync(file).nlink).toBe(1);
	} finally {
		spy.mockRestore();
		fs.rmSync(dir, { recursive: true, force: true });
	}
});

test("import keeps auto_adds that are not a list", () => {
	const raw = { version: 2, owner: "tools", spheres: [{ name: "m", projects_folder: "~/m", auto_adds: "~/kept" }] };
	const added = [{ kind: "folder", value: "~/x" }];
	expect((seedMerge(raw, "import", [{ name: "m", projects_folder: "~/m", auto_adds: added }], "/Users/u").raw.spheres as { auto_adds: unknown }[])[0].auto_adds).toBe("~/kept");
});

test("explain names the placement entry that matched, not the folder asked about", () => {
	const file = parseSpheresFile(JSON.stringify({ version: 2, spheres: [{ name: "work" }], placements: { "/r": "work" } }), "/Users/u");
	const hit = whichExplain({ anchors: ["/w"], project_keys: ["/w", "/r"], remotes: [] }, file, "/Users/u").hits[0];
	expect(hit.anchor).toBe("/r");
});

test.each([false, true])("a session outside every checkout asks the ovnfs mount nothing (linked: %s)", linked => {
	const root = canonicalPath(fs.mkdtempSync(path.join(os.tmpdir(), "spheres-mount-")));
	const state = path.join(root, "state"), mount = path.join(root, "mount"), target = path.join(root, "target");
	const env = { OVNFS_MOUNT: process.env.OVNFS_MOUNT, OVNFS_STATE: process.env.OVNFS_STATE };
	try {
		fs.mkdirSync(state);
		fs.mkdirSync(path.join(root, "work"));
		fs.mkdirSync(target);
		if (linked) fs.symlinkSync(target, mount); else fs.mkdirSync(mount);
		fs.writeFileSync(path.join(state, "state.json"), JSON.stringify({ bases: [{ id: "b", dir: path.join(root, "work") }], checkouts: [{ name: "fix", base: "b" }] }));
		Object.assign(process.env, { OVNFS_MOUNT: mount, OVNFS_STATE: state });
		const calls = [spyOn(fs, "statSync"), spyOn(fs, "lstatSync"), spyOn(fs, "realpathSync")];
		try {
			anchorsFor(path.join(root, "work"));
			// A folder of the source named as the checkout is no sign of a linked mount.
			anchorsFor(path.join(root, "work", "fix"));
			const inMount = calls.flatMap(spy => spy.mock.calls).map(args => String(args[0])).filter(p => p === mount || p.startsWith(`${mount}/`));
			expect(inMount).toEqual([]);
		} finally { for (const spy of calls) spy.mockRestore(); }
		// A path in a checkout still finds its source.
		fs.mkdirSync(path.join(linked ? target : mount, "fix"));
		expect(anchorsFor(path.join(mount, "fix")).source).toBe(path.join(root, "work"));
	} finally {
		for (const [key, value] of Object.entries(env)) if (value === undefined) delete process.env[key]; else process.env[key] = value;
		fs.rmSync(root, { recursive: true, force: true });
	}
});

test("a linked ovnfs mount is resolved again after a failed call and after its link moves", () => {
	const root = canonicalPath(fs.mkdtempSync(path.join(os.tmpdir(), "spheres-mount-")));
	const state = path.join(root, "state"), mount = path.join(root, "mount"), first = path.join(root, "first"), second = path.join(root, "second");
	const env = { OVNFS_MOUNT: process.env.OVNFS_MOUNT, OVNFS_STATE: process.env.OVNFS_STATE };
	try {
		fs.mkdirSync(state);
		fs.mkdirSync(path.join(root, "work"));
		fs.mkdirSync(path.join(first, "fix"), { recursive: true });
		fs.mkdirSync(path.join(second, "fix"), { recursive: true });
		fs.symlinkSync(first, mount);
		fs.writeFileSync(path.join(state, "state.json"), JSON.stringify({ bases: [{ id: "b", dir: path.join(root, "work") }], checkouts: [{ name: "fix", base: "b" }] }));
		Object.assign(process.env, { OVNFS_MOUNT: mount, OVNFS_STATE: state });
		const source = (dir: string) => anchorsFor(path.join(dir, "fix")).source;
		const realpath = fs.realpathSync;
		const failing = spyOn(fs, "realpathSync").mockImplementation(((p: string, ...rest: []) => {
			if (p === mount) throw Object.assign(new Error("stale handle"), { code: "ESTALE" });
			return realpath(p, ...rest);
		}) as typeof fs.realpathSync);
		try { expect(source(first)).toBeUndefined(); }
		finally { failing.mockRestore(); }
		expect(source(first)).toBe(path.join(root, "work"));
		fs.unlinkSync(mount);
		fs.symlinkSync(second, mount);
		expect(source(second)).toBe(path.join(root, "work"));
	} finally {
		for (const [key, value] of Object.entries(env)) if (value === undefined) delete process.env[key]; else process.env[key] = value;
		fs.rmSync(root, { recursive: true, force: true });
	}
});
