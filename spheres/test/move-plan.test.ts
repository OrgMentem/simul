import * as fs from "node:fs";
import * as path from "node:path";
import { afterEach, expect, test } from "bun:test";
import { digest, type Plan } from "../src/move/common.ts";
import { changesFixture, fixture, manualFixture, put, type Fixture } from "./move-fixture.ts";

let f: Fixture | undefined;
afterEach(() => { f?.cleanup(); f = undefined; });

test("plan refuses unsafe endpoints without writing state", () => {
	f = fixture();
	const { from, to, root, moves, json } = f;
	const get = (from: string, to: string) => json<Plan>(["plan", "--from", from, "--to", to]);
	const taken = path.join(root, "taken"), link = path.join(root, "link"), file = path.join(root, "file");
	fs.mkdirSync(taken); fs.symlinkSync(from, link); put(file);
	expect(get(from, taken).refuse).toBe("exists");
	expect(get(file, to).refuse).toBe("not_dir");
	expect(get(link, to).refuse).toBe("symlink");
	expect(get(from, link).refuse).toBe("symlink");
	expect(get(from, path.join(from, "child")).refuse).toBe("inside");
	expect(get(from, from).refuse).toBe("same");
	expect(get(from, path.join(root, "missing", "app")).refuse).toBe("no_parent");
	const remoteFs = ["/dev/shm", "/dev"].find(p => fs.existsSync(p) && fs.statSync(p).dev !== fs.statSync(from).dev);
	if (remoteFs) expect(get(from, path.join(remoteFs, path.basename(root))).refuse).toBe("cross_fs");
	expect(fs.existsSync(moves)).toBe(false);
	expect(f.callsCount()).toBe(0);
});

test("plan finds edits, F's file search, and manual rows without duplicate references", () => {
	f = fixture();
	const { other, wt, link, abs } = changesFixture(f);
	manualFixture(f);
	const { from, to, root, search } = f;
	const config = path.join(search, "has:colon.json"), make = path.join(other, "sub", "Makefile");
	put(config, `${from} ${from}\n${from}\n`);
	put(make, from);
	put(path.join(other, "sub", "notes.txt"), from);
	for (const p of ["backups/settings", "logs/settings", "sessions/settings", "blobs/settings", "store.db-shm", "x.jsonl", "x.log", "node_modules/cache"])
		put(path.join(search, p), from);
	put(path.join(from, "build", "ignored.txt"), from);
	put(path.join(search, "huge.txt"), from + "x".repeat(1024 * 1024));
	const p = f.plan([other]);
	expect(p.refuse).toBeNull();
	expect(p.searched.complete).toBe(true);
	expect(p.changes.map(c => c.id)).toEqual(["omp", `wt:${wt}`, `link:${abs}`, `link:${path.join(from, "self")}`, `link:${link}`,
		`remote:${other}:origin:fetch`, `remote:${other}:origin:push`, "spheres"].sort((a, b) => {
		const kinds = ["omp", "wt:", "link:", "remote:", "spheres"];
		return kinds.findIndex(k => a.startsWith(k)) - kinds.findIndex(k => b.startsWith(k)) || (a < b ? -1 : 1);
	}));
	expect(p.manual.map(row => row.kind)).toEqual(["cmake", "direnv", "docker", "mise", "mise", "pipenv", "pipx", "poetry", "uv_tool", "venv"]);
	expect(p.manual.find(m => m.kind === "docker")?.compose).toEqual([{ project: "real-name", files: [`${to}/compose.yaml`, `${root}/extra.yaml`], cwd: to }]);
	expect(p.found).toEqual([{ file: make, lines: 1 }, { file: config, lines: 3 }]);
	expect(fs.existsSync(f.moves)).toBe(false);
	expect(fs.readlinkSync(abs)).toBe(`${from}/child`);
});

test("digest ignores timing and incidental order but binds writes, findings and coverage", () => {
	f = fixture();
	const { other } = changesFixture(f);
	put(path.join(f.search, "one"), f.from);
	put(path.join(f.search, "two"), f.from);
	const p = f.plan([other, f.from]);
	expect(f.plan([f.from, other, other]).id).toBe(p.id);
	const shuffled = { ...p, changes: [...p.changes].reverse(), found: [...p.found].reverse(),
		searched: { ...p.searched, roots: [...p.searched.roots].reverse(), ms: p.searched.ms + 123 } };
	expect(digest(shuffled)).toBe(p.id);
	expect(digest({ ...p, searched: { ...p.searched, complete: false } })).not.toBe(p.id);
	put(path.join(f.search, "one"), `${f.from}\n${f.from}`);
	expect(f.plan([other, f.from]).id).not.toBe(p.id);
	const altered = { ...p, changes: p.changes.map(c => c.kind === "link" ? { ...c, desired: "/wrong" } : c) };
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "tamper"], altered).stderr).toContain("different consent digest");
	expect(f.callsCount()).toBe(0);
});

test("sync distinguishes roots, excludes ignored content, and honors the Mac switch", () => {
	f = fixture();
	const { home, from, to, root, json } = f;
	const config = path.join(root, "syncthing.xml"), out = path.dirname(from), into = path.dirname(to);
	put(config, `<?xml version="1.0"?><configuration><!-- <folder path="/wrong"/> -->
	<folder id="out" path="${out}"><device id="self"/><device id="tablet"/></folder>
	<folder id="in" path="${into}"><device id="self"/><device id="tablet"/><device id="laptop"/></folder>
	<device id="unrelated"/></configuration>`);
	put(path.join(into, ".stignore"), "// user file\n#include extras.ignore\n");
	put(path.join(into, "extras.ignore"), "node_modules\n");
	put(path.join(from, "node_modules", "payload"), "y".repeat(20_000));
	put(path.join(from, ".venv", "payload"), "x".repeat(20_000));
	put(path.join(from, "archive.nosync", "payload"), "z".repeat(20_000));
	const env = { SIMUL_MOVE_SYNCTHING_CONFIG: config, SIMUL_MOVE_ICLOUD_DESKTOP_DOCUMENTS: "1" };
	const p = f.plan([], env);
	expect(p.sync).toEqual([
		{ service: "Syncthing", identity: `Syncthing:${config}:out`, root: out, devices: 1, end: "out" },
		{ service: "Syncthing", identity: `Syncthing:${config}:in`, root: into, devices: 2, end: "into", size: expect.any(Number), generated: expect.any(Number), generated_names: [".venv"] },
	]);
	expect(json<Plan>(["plan", "--from", from, "--to", path.join(out, "next")], undefined, env).sync).toEqual([]);
	const drive = path.join(home, "Library/Mobile Documents/com~apple~CloudDocs");
	const desktop = path.join(home, "Desktop"), docs = path.join(home, "Documents");
	for (const dir of [drive, desktop, docs]) fs.mkdirSync(dir, { recursive: true });
	const planTo = (p: string, e = env) => json<Plan>(["plan", "--from", from, "--to", p], undefined, e);
	const iCloud = planTo(path.join(desktop, "app")).sync.find(r => r.service === "iCloud Drive")!;
	expect(iCloud).toMatchObject({ end: "into", root: drive, generated_names: [".venv", "node_modules"] });
	expect(iCloud.size!).toBeLessThan(60_000);
	expect(planTo(path.join(desktop, "app"), { ...env, SIMUL_MOVE_ICLOUD_DESKTOP_DOCUMENTS: "0" }).sync.some(r => r.service === "iCloud Drive")).toBe(false);
	const cloud = path.join(home, "Library/CloudStorage/GoogleDrive-fixture");
	fs.mkdirSync(cloud, { recursive: true });
	expect(planTo(path.join(cloud, "app")).sync).toContainEqual(expect.objectContaining({ service: "Google Drive", end: "into", root: cloud }));
	expect(json<Plan>(["plan", "--from", desktop, "--to", path.join(docs, "next")], undefined, env).sync).toEqual([]);
});

test("bounded search reports unreadable coverage and a subprocess timeout", () => {
	f = fixture();
	const missing = path.join(f.root, "not-there");
	const incomplete = f.plan([], { SIMUL_MOVE_SEARCH_ROOTS: JSON.stringify([missing]) });
	expect(incomplete.searched).toMatchObject({ complete: false, incomplete: [missing] });
	put(path.join(f.bin, "rg"), "#!/bin/sh\nexec sleep 5\n", 0o755);
	const start = performance.now(), p = f.plan();
	expect(performance.now() - start).toBeLessThan(3400);
	expect(p.searched.complete).toBe(false);
	expect(p.searched.incomplete).toContain(f.from);
}, 5000);
