import * as fs from "node:fs";
import * as path from "node:path";
import { createHash } from "node:crypto";
import { afterEach, expect, test } from "bun:test";
import { cli, fixture, git, put, repo, type Fixture } from "./move-fixture.ts";
import { digest, type Manual } from "../src/move/common.ts";
import type { Journal } from "../src/move/apply.ts";
import { HANG_MS } from "./scratch.ts";
import { startOnce } from "./start-once.ts";

let f: Fixture | undefined;
afterEach(() => { f?.cleanup(); f = undefined; });

interface Event {
	request: { simul_layer: number; move?: { phase: string; id?: string; changes?: object[]; outcome?: string } };
	path: string; executable: string; from: boolean; to: boolean;
}
interface FakeProvider { exe: string; events: () => Event[] }

function provider(f: Fixture, name: string, settings: { changes?: object[]; manual?: object[]; holds?: boolean; refuse?: string | null } = {}, code = "", executable = true): FakeProvider {
	const label = name.split(".")[0].toUpperCase(), exe = path.join(f.config, "simul/layers", name);
	const events = path.join(f.root, `${name}.events`);
	put(exe, `#!${process.execPath}
import * as fs from "node:fs";
if (process.argv[2] === "--version") process.exit(0);
const request = JSON.parse(await Bun.stdin.text());
const { move } = request;
const exists = fs.existsSync;
const record = ${JSON.stringify(events)};
fs.appendFileSync(record, JSON.stringify({ request, path: process.env.PATH, executable: process.argv[1], from: exists(move?.from ?? ""), to: exists(move?.to ?? "") }) + "\\n");
const answer = value => console.log(JSON.stringify({ simul_layer: 4, move: value }));
${code}
if (!move) console.log(JSON.stringify({ simul_layer: 3, label: ${JSON.stringify(label)}, moves: true }));
else if (move.phase === "plan") answer(${JSON.stringify({ changes: [], manual: [], holds: false, refuse: null, ...settings })});
else if (move.phase === "prepare") answer({ held: true });
else if (move.phase === "apply") answer({ done: move.changes.map(({file}) => ({file})), failed: [] });
else if (move.phase === "release") answer({ released: true });
`, executable ? 0o755 : 0o644);
	// Some tests give a phase less than a second.
	if (executable) startOnce(exe);
	return { exe, events: () => fs.existsSync(events) ? fs.readFileSync(events, "utf8").trim().split("\n").map(line => JSON.parse(line)) : [] };
}

function change(f: Fixture, file: string, what = "1 path") {
	return { file, what, edits: [{ key: "projects.example.path", from: f.from, to: f.to }] };
}

function moves(p: FakeProvider, phase?: string) {
	return p.events().flatMap(event => event.request.move && (phase === undefined || event.request.move.phase === phase)
		? [{ ...event, request: { ...event.request, move: event.request.move } }] : []);
}

function status(f: Fixture, id: string) {
	return f.json<{ journal: Journal; live: boolean }>(["status", "--exec-id", id]);
}

test("provider plan discovers an executable link, pins its bytes, and binds its advice", () => {
	f = fixture();
	const file = path.join(f.search, "config"), manual = path.join(f.search, "not writable"), claim = change(f, file);
	for (const p of [file, manual]) put(p, f.from);
	const a = provider(f, "alpha.b", { changes: [claim], manual: [{ file: manual, todo: "Edit the source", why: "It uses the old path" }], holds: true });
	const target = path.join(f.home, "alpha-program");
	fs.renameSync(a.exe, target);
	fs.symlinkSync(target, a.exe);
	const shadow = provider(f, "alpha.z"), reserved = provider(f, "git"), health = provider(f, "health"), context = provider(f, "context"), plain = provider(f, "inert", undefined, "", false);
	const blocker = provider(f, "blocked.a", undefined, "", false), blocked = provider(f, "blocked.z");
	const p = f.plan();
	expect(p.providers).toEqual([{ id: "alpha", label: "ALPHA", path: target, sha256: createHash("sha256").update(fs.readFileSync(target)).digest("hex"), holds: true, refuse: null }]);
	expect(p.changes).toContainEqual({ ...claim, id: `provider:alpha:${file}`, label: "ALPHA", provider: "alpha", kind: "provider" });
	expect(p.manual).toContainEqual(expect.objectContaining({ file: manual, provider: "alpha", label: "ALPHA", kind: "provider" }));
	expect(p.found).toEqual([]);
	expect(a.events()[0]).toMatchObject({ request: { simul_layer: 1, dirs: [], forge: [] }, path: `/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:${f.home}/.local/bin` });
	for (const program of [shadow, reserved, health, context, plain, blocker, blocked]) expect(program.events()).toEqual([]);
	expect(digest({ ...p, found: [{ file, lines: 99 }] })).toBe(p.id);
	expect(digest({ ...p, providers: [{ ...p.providers![0], holds: false }] })).not.toBe(p.id);
	expect(digest({ ...p, manual: p.manual.filter(row => row.kind !== "provider") })).not.toBe(p.id);
});

// These fakes block a real child process so the tests exercise the subprocess deadline.

test("provider plan refusal blocks omp; a slow or invalid provider gives manual advice", () => {
	f = fixture();
	const refusal = provider(f, "hold", { holds: true, refuse: "A run uses this folder" });
	const slow = provider(f, "slow", {}, `if (move?.phase === "plan") await Bun.sleep(3000);`);
	const invalid = provider(f, "invalid", { changes: [{ file: "/tmp/bad", edits: [{ key: "x", from: 1, to: "yes" }] }] });
	const p = f.plan([], { SIMUL_MOVE_TEST_PROVIDER_PLAN_MS: "900" });
	expect(p).toMatchObject({ refuse: "provider", changes_complete: true });
	expect(p.providers).toContainEqual(expect.objectContaining({ id: "hold", refuse: "A run uses this folder" }));
	expect(p.manual.map(row => row.todo)).toEqual(["INVALID did not answer", "SLOW did not answer"]);
	expect(f.apply(p)).toMatchObject({ outcome: "refused", moved: false });
	expect(f.callsCount()).toBe(0);
	for (const program of [refusal, slow, invalid]) expect(moves(program).map(e => e.request.move.phase)).toEqual(["plan"]);
});

test("canonical duplicate claims, duplicate manual rows, and excess rows reject their provider answers", () => {
	f = fixture();
	const file = path.join(f.home, "file"), manual = { file, todo: "Edit it", why: "A stale reference" };
	provider(f, "alias", { changes: [change(f, file), change(f, "~/file")] });
	provider(f, "dupe", { manual: [manual, { ...manual, file: "~/file" }] });
	provider(f, "excess", { changes: Array.from({ length: 65 }, (_, i) => change(f!, `${file}${i}`)) });
	const p = f.plan();
	expect(p.changes.map(row => row.kind)).toEqual(["omp_mv"]);
	expect(p.manual.map(row => row.todo)).toEqual(["ALIAS did not answer", "DUPE did not answer", "EXCESS did not answer"]);
});

test("provider and builtin collisions leave all claimants out of the approved writes", () => {
	f = fixture();
	const file = path.join(f.search, "config"), alias = path.join(f.root, "alias");
	put(file, f.from);
	fs.symlinkSync(file, alias);
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "base", projects_folder: f.from }] });
	const a = provider(f, "a", { changes: [change(f, file), change(f, f.spheres)] });
	const b = provider(f, "b", { changes: [change(f, alias)] });
	const p = f.plan();
	expect(p.changes.map(row => row.kind)).toEqual(["omp_mv"]);
	expect(p.manual.map(row => [row.kind, row.file])).toEqual([["provider_collision", f.spheres], ["provider_collision", file]]);
	expect(p.found).toEqual([]);
	expect(f.apply(p).moved).toBe(true);
	expect(moves(a, "apply")).toEqual([]);
	expect(moves(b, "apply")).toEqual([]);
});

test("a provider cannot replace a mandatory Kit receipt repair", () => {
	f = fixture();
	const kit = path.join(f.home, "stationary-kit");
	for (const dir of ["bundles", "shelf"]) fs.mkdirSync(path.join(kit, dir), { recursive: true });
	put(f.spheres, { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: kit } } });
	const grant = Bun.spawnSync([process.execPath, cli, "kit", "consent", "grant", "-", "--yes", "--json"], {
		env: f.env, stdin: Buffer.from(JSON.stringify({ target: f.from })),
	});
	expect(grant.exitCode, grant.stderr.toString()).toBe(0);
	const receipt = path.join(f.env.XDG_STATE_HOME, "simul", "kit-consent.json");
	const layer = provider(f, "claims-kit", { changes: [change(f, receipt)], holds: true });
	const p = f.plan();
	expect(p.refuse).toBe("provider");
	expect(p.refuse_at).toBe(receipt);
	const repair = p.changes.find(row => row.kind === "spheres_file");
	expect(repair?.kind === "spheres_file" && repair.kit?.files.includes(receipt)).toBe(true);
	expect(p.manual.some(row => row.kind === "provider_collision" && row.file === receipt)).toBe(true);
	expect(f.apply(p)).toMatchObject({ outcome: "refused", refused: "provider" });
	expect(f.callsCount()).toBe(0);
	expect(moves(layer, "prepare")).toEqual([]);
});

test("prepare refusal aborts before omp and releases an earlier hold", () => {
	f = fixture();
	const a = provider(f, "a", { holds: true });
	const b = provider(f, "b", { holds: true }, `if (move?.phase === "prepare") { answer({ refuse: "Now busy" }); process.exit(); }`);
	const p = f.plan();
	const result = f.apply(p, "refused");
	expect(result).toMatchObject({ moved: false, outcome: "refused", prepare_refusal: { provider: "b", label: "B", why: "Now busy" }, done: ["release:a"] });
	expect(a.events().filter(x => x.request.move).map(e => e.request.move.phase)).toEqual(["plan", "prepare", "release"]);
	expect(moves(a, "release")[0].request.move).toMatchObject({ id: "refused", outcome: "aborted" });
	expect(moves(b, "release")).toEqual([]);
	expect(f.callsCount()).toBe(0);
});

test("resume requires a release receipt from every provider", () => {
	f = fixture();
	const id = "two-holds", hold = `if (move?.phase === "release" && !process.env.RELEASE_OK) process.exit(7);`;
	const a = provider(f, "a", { holds: true }, hold), b = provider(f, "b", { holds: true }, hold);
	const why = "The provider exited with status 7";
	expect(f.apply(f.plan(), id)).toMatchObject({ resume: { state: "blocked", reasons: [{ id: "release:a", why }, { id: "release:b", why }] } });
	for (const name of ["b", "a"]) {
		const expected = name === "b" ? { state: "blocked", reasons: [{ id: "release:a", why }] } : { state: "allowed" };
		expect(f.json(["apply", "--exec-id", id, "--only", `release:${name}`], undefined, { RELEASE_OK: "yes" })).toMatchObject({ resume: expected });
		expect(status(f, id)).toMatchObject({ resume: expected });
	}
	expect(moves(a, "release").length).toBe(2);
	expect(moves(b, "release").length).toBe(2);
});

test.each(["fail", "timeout"])("prepare %s keeps the move going and sends a cleanup release", mode => {
	f = fixture();
	const a = provider(f, "a", { holds: true, changes: [change(f, path.join(f.home, "settings"))] }, `if (move?.phase === "prepare") { ${mode === "fail" ? "process.exit(9);" : "await Bun.sleep(3000);"} }`);
	const p = f.plan();
	const result = f.apply(p, "continue", { SIMUL_MOVE_TEST_PROVIDER_PREPARE_MS: "400" });
	expect(result).toMatchObject({ outcome: "success", failed: [], done: ["omp", p.changes[1].id, "release:a"] });
	expect(status(f, "continue").journal.provider_calls?.map(call => [call.phase, call.result?.status])).toEqual([["prepare", "failed"], ["apply", "applied"], ["release", "released"]]);
	expect(moves(a, "prepare")[0]).toMatchObject({ from: true, to: false });
	expect(moves(a, "apply")[0]).toMatchObject({ from: false, to: true });
	expect(moves(a, "release")[0].request.move).toMatchObject({ id: "continue", outcome: "moved" });
});

test("apply handles file-level outcomes, reuses the approved edits, and retries only the chosen file", () => {
	f = fixture();
	const files = ["a", "b", "c"].map(name => path.join(f!.home, name)), changes = files.map(file => change(f!, file));
	for (const file of files) put(file, f.from);
	const a = provider(f, "a", { changes }, `if (move?.phase === "apply") {
 const done = [], failed = [];
 for (const item of move.changes) {
  if (item.file.endsWith("/b") && !process.env.REPORT_B) continue;
  const actual = fs.readFileSync(item.file, "utf8"), edit = item.edits[0];
  if (actual !== edit.from && actual !== edit.to) { failed.push({file:item.file, why:"Guard drift"}); continue; }
  fs.writeFileSync(item.file, edit.to);
  done.push({file:item.file});
 }
 answer({ done, failed }); process.exit();
}`);
	const p = f.plan(), [one, two, three] = p.changes.filter(c => c.kind === "provider");
	put(files[2], "third value");
	const result = f.apply(p, "partial");
	expect(result).toMatchObject({ moved: true, done: ["omp", one.id], failed: [{ id: three.id, why: "Guard drift" }, { id: two.id, why: "The provider did not report this file" }] });
	expect(moves(a, "apply")[0].request.move.changes).toEqual(changes);
	expect(fs.readFileSync(files[2], "utf8")).toBe("third value");
	expect(f.json<Journal>(["apply", "--exec-id", "partial", "--only", two.id], undefined, { REPORT_B: "yes" })).toMatchObject({ done: ["omp", one.id, two.id], failed: [{ id: three.id, why: "Guard drift" }] });
	expect(moves(a, "apply")[1].request.move.changes).toEqual([changes[1]]);
	expect(f.callsCount()).toBe(1);
});

test.each(["unsolicited", "duplicate"])("an apply answer with a %s file fails the whole provider batch", mode => {
	f = fixture();
	const file = path.join(f.home, "file");
	provider(f, "a", { changes: [change(f, file)] }, `if (move?.phase === "apply") {
 const file = move.changes[0].file;
 answer({ done: [{file}, {file: ${mode === "duplicate" ? "file" : "file + '.unsolicited'"}}], failed: [] }); process.exit();
}`);
	const p = f.plan();
	expect(f.apply(p)).toMatchObject({ moved: true, done: ["omp"], failed: [{ id: p.changes[1].id, why: "The provider gave an invalid move answer" }] });
});

test("identity drift makes the provider unavailable for prepare and apply", () => {
	f = fixture();
	const a = provider(f, "a", { holds: true, changes: [change(f, path.join(f.home, "file"))] });
	const p = f.plan(), original = fs.readFileSync(a.exe);
	fs.appendFileSync(a.exe, "\n// updated\n");
	expect(f.apply(p, "drift")).toMatchObject({ moved: true, done: ["omp"], failed: [{ id: p.changes[1].id, why: "A changed since the preview" }] });
	expect(moves(a).map(e => e.request.move.phase)).toEqual(["plan"]);
	fs.writeFileSync(a.exe, original);
	expect(f.json<Journal>(["apply", "--exec-id", "drift", "--only", p.changes[1].id])).toMatchObject({ done: ["omp", p.changes[1].id], failed: [] });
});

test("recovery replays the exact unanswered apply batch before releasing", () => {
	f = fixture();
	const claims = ["first", "second"].map(name => change(f!, path.join(f!.home, name)));
	for (const claim of claims) put(claim.file, f.from);
	const a = provider(f, "a", { holds: true, changes: claims }, `if (move?.phase === "apply") {
 for (const { file, edits: [edit] } of move.changes) {
  const actual = fs.readFileSync(file, "utf8");
  if (actual === edit.from) fs.writeFileSync(file, edit.to);
  else if (actual !== edit.to) process.exit(9);
 }
}`);
	const p = f.plan(), id = "crashed";
	expect(f.cmd(["apply", "--exec-id", id, "--plan", "-"], p, { SIMUL_MOVE_TEST_CRASH: "after:provider:a" }).signal).toBe("SIGKILL");
	for (const claim of claims) expect(fs.readFileSync(claim.file, "utf8")).toBe(f.to);
	const before = status(f, id).journal;
	expect(before.provider_calls?.at(-1)).toMatchObject({ phase: "apply", provider: "a", files: claims.map(row => row.file) });
	expect(before.provider_calls?.at(-1)?.result).toBeUndefined();
	for (const step of [p.changes[1].id, "release:a"]) {
		const refused = f.cmd(["apply", "--exec-id", id, "--only", step]);
		expect(refused.stderr).toContain("Recover the unanswered apply batch");
	}
	expect(moves(a, "apply").length).toBe(1);
	expect(moves(a, "release")).toEqual([]);
	expect(f.json<Journal>(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", done: [...p.changes.map(row => row.id), "release:a"], failed: [] });
	expect(moves(a, "apply").map(e => e.request.move.changes)).toEqual([claims, claims]);
	expect(moves(a, "release").map(e => e.request.move.outcome)).toEqual(["moved"]);
	expect(f.callsCount()).toBe(1);
});

test("recovery releases a hold after a crash before omp, then Retry releases a failure", () => {
	f = fixture();
	const a = provider(f, "a", { holds: true }, `if (move?.phase === "release" && !process.env.RELEASE_OK) process.exit(7);`);
	const p = f.plan(), id = "aborted";
	expect(f.cmd(["apply", "--exec-id", id, "--plan", "-"], p, { SIMUL_MOVE_TEST_CRASH: "after:prepare:a" }).signal).toBe("SIGKILL");
	expect(f.json<Journal>(["recover", "--exec-id", id])).toMatchObject({ outcome: "refused", moved: false, failed: [{ id: "release:a", why: "The provider exited with status 7" }],
		resume: { state: "blocked", reasons: [{ id: "release:a", why: "The provider exited with status 7" }] } });
	expect(f.json<Journal>(["apply", "--exec-id", id, "--only", "release:a"], undefined, { RELEASE_OK: "yes" })).toMatchObject({ outcome: "refused", moved: false, done: ["release:a"], failed: [], resume: { state: "allowed" } });
	expect(moves(a, "release").map(e => e.request.move.outcome)).toEqual(["aborted", "aborted"]);
	expect(f.callsCount()).toBe(0);
});

test("a provider release can preserve restore failures and accept a retry", () => {
	f = fixture();
	const file = path.join(f.config, "tool.yaml"), why = "The config changed after prepare";
	const reported = [{ file, why }];
	const a = provider(f, "a", { holds: true }, `if (move?.phase === "release" && !process.env.RELEASE_OK) {
 answer({ failed: ${JSON.stringify(reported)} }); process.exit(0);
}`);
	const p = f.plan(), id = "restore-failed";
	expect(f.apply(p, id)).toMatchObject({ moved: true, failed: [{ id: "release:a", why }], resume: { state: "blocked", reasons: [{ id: "release:a", why }] } });
	expect(status(f, id).journal.provider_calls?.at(-1)).toMatchObject({
		phase: "release", provider: "a", outcome: "moved", result: { status: "failed", why, release_failed: reported },
	});
	expect(f.cmd(["apply", "--exec-id", id, "--only", "release:a"], undefined, {
		RELEASE_OK: "yes", SIMUL_MOVE_TEST_CRASH: "after:release:a",
	}).signal).toBe("SIGKILL");
	const retried = f.json<Journal>(["recover", "--exec-id", id], undefined, { RELEASE_OK: "yes" });
	expect(retried).toMatchObject({ outcome: "success", done: ["omp", "release:a"], failed: [] });
	expect(retried.provider_calls?.at(-2)?.result?.release_failed).toEqual(reported);
	expect(moves(a, "release").map(e => e.request.move.outcome)).toEqual(["moved", "moved", "moved"]);
	expect(f.callsCount()).toBe(1);
});

test("recovery replays an unanswered release without reapplying a completed batch", () => {
	f = fixture();
	const a = provider(f, "a", { holds: true, changes: [change(f, path.join(f.home, "file"))] });
	const p = f.plan(), id = "release-crash";
	expect(f.cmd(["apply", "--exec-id", id, "--plan", "-"], p, { SIMUL_MOVE_TEST_CRASH: "after:release:a" }).signal).toBe("SIGKILL");
	expect(f.json<Journal>(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", done: ["omp", p.changes[1].id, "release:a"], failed: [] });
	expect(moves(a, "apply").length).toBe(1);
	expect(moves(a, "release").map(e => e.request.move.outcome)).toEqual(["moved", "moved"]);
});

test("a provider moved with the source runs at its rebased real path", () => {
	f = fixture();
	const original = path.join(f.from, "program"), moved = path.join(f.to, "program");
	const a = provider(f, "a", { holds: true, changes: [change(f, path.join(f.home, "file"))] });
	fs.renameSync(a.exe, original);
	fs.symlinkSync(original, a.exe);
	const p = f.plan();
	expect(f.apply(p)).toMatchObject({ moved: true, done: ["omp", p.changes[1].id, "release:a"], failed: [] });
	expect(moves(a).map(e => [e.request.move.phase, e.executable])).toEqual([
		["plan", original], ["prepare", original], ["apply", moved], ["release", moved],
	]);
});

test("release never runs changed bytes; it keeps undo guidance until the pinned file returns", () => {
	f = fixture();
	const prefix = "rumen config relocate --release held ";
	const undo = prefix + "x".repeat(1024 - Buffer.byteLength(prefix));
	const a = provider(f, "a", { holds: true, changes: [change(f, path.join(f.home, "file"))] }, `if (move?.phase === "prepare") {
 answer({held:true, undo: ${JSON.stringify(undo)}}); process.exit(0);
}
if (move?.phase === "apply") fs.appendFileSync(process.argv[1], "\\n// replaced while running\\n");`);
	const original = fs.readFileSync(a.exe), p = f.plan(), why = `A changed since the preview\n${undo}`;
	const id = "changed", failed = [{ id: p.changes[1].id, why: "A changed while Simul ran it" }, { id: "release:a", why }];
	expect(f.apply(p, id)).toMatchObject({ moved: true, done: ["omp"], failed });
	expect(status(f, id).journal.provider_calls?.find(call => call.phase === "prepare")?.result).toEqual({ status: "held", undo });
	const retry = () => f!.json<Journal>(["apply", "--exec-id", id, "--only", "release:a"]);
	expect(retry().failed).toEqual(failed);
	expect(moves(a, "release")).toEqual([]);
	fs.writeFileSync(a.exe, original);
	expect(retry()).toMatchObject({ done: ["omp", "release:a"], failed: [failed[0]] });
	expect(moves(a, "release")).toHaveLength(1);
});

test("release still uses the pinned version after the layer link points to a new one", () => {
	f = fixture();
	const old = provider(f, "a", { holds: true }), replacement = provider(f, "next");
	const pinned = path.join(f.home, "v1"), updated = path.join(f.home, "v2");
	fs.renameSync(old.exe, pinned);
	fs.renameSync(replacement.exe, updated);
	fs.symlinkSync(pinned, old.exe);
	const p = f.plan(), id = "versioned";
	expect(f.cmd(["apply", "--exec-id", id, "--plan", "-"], p, { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	fs.unlinkSync(old.exe);
	fs.symlinkSync(updated, old.exe);
	expect(f.json<Journal>(["recover", "--exec-id", id])).toMatchObject({ moved: true, done: ["omp", "release:a"], failed: [] });
	expect(moves(old, "release").map(e => e.executable)).toEqual([pinned]);
	expect(replacement.events()).toEqual([]);
});

test("release cannot prove cleanup when the pinned file changes while Simul runs it", () => {
	f = fixture();
	const a = provider(f, "a", { holds: true }, `if (move?.phase === "release") fs.appendFileSync(process.argv[1], "\\n// changed\\n");`);
	const p = f.plan(), why = "A changed while Simul ran it";
	expect(f.apply(p)).toMatchObject({ moved: true, done: ["omp"], failed: [{ id: "release:a", why }] });
	expect(status(f, "test-exec").journal.provider_calls?.at(-1)?.result).toMatchObject({ status: "failed", unconfirmed: true, why });
	expect(moves(a, "release")).toHaveLength(1);
});

test("an untrusted prepare reply still gives manual undo instructions after release fails", () => {
	f = fixture();
	const undo = "rumen config relocate --release held";
	const a = provider(f, "a", { holds: true }, `if (move?.phase === "prepare") {
 fs.appendFileSync(process.argv[1], "\\n// changed during prepare\\n");
 answer({held:true, undo: ${JSON.stringify(undo)}}); process.exit(0);
}`);
	const p = f.plan(), why = `A changed since the preview\n${undo}`;
	expect(f.apply(p)).toMatchObject({ moved: true, done: ["omp"], failed: [{ id: "release:a", why }] });
	expect(status(f, "test-exec").journal.provider_calls?.find(call => call.phase === "prepare")?.result)
		.toEqual({ status: "failed", unconfirmed: true, why: "A changed while Simul ran it", undo });
	expect(moves(a, "release")).toEqual([]);
});

test("prepare rejects undo guidance over 1024 bytes", () => {
	f = fixture();
	provider(f, "a", { holds: true }, `if (move?.phase === "prepare") {
 answer({held:true, undo: "é".repeat(513)}); process.exit(0);
}`);
	const p = f.plan();
	expect(f.apply(p)).toMatchObject({ moved: true, done: ["omp", "release:a"], failed: [] });
	expect(status(f, "test-exec").journal.provider_calls?.find(call => call.phase === "prepare")?.result)
		.toEqual({ status: "failed", why: "The provider gave an invalid move answer" });
});

test("collisions cover destination write paths without conflating a link and its target", () => {
	f = fixture();
	repo(f.from);
	const checkout = path.join(f.from, "wt");
	git(f.from, "worktree", "add", "-qb", "linked", checkout);
	const target = path.join(f.from, "config"), ordinary = path.join(f.from, "keep"), collided = path.join(f.from, "collision");
	put(target);
	for (const link of [ordinary, collided]) fs.symlinkSync(target, link);
	const destinationLink = path.join(f.to, "collision"), destinationGitfile = path.join(f.to, "wt", ".git");
	provider(f, "a", { changes: [change(f, target), change(f, destinationLink), change(f, destinationGitfile)] });
	const p = f.plan();
	expect(p.changes.map(row => row.id)).toEqual(["omp", `link:${ordinary}`, `provider:a:${target}`]);
	expect(p.manual.filter(row => row.kind === "provider_collision").map(row => row.file)).toEqual([destinationLink, destinationGitfile]);
});

test("providers collide when one claims the old path and one claims the new path", () => {
	f = fixture();
	const first = path.join(f.from, "config"), next = path.join(f.to, "config");
	put(first, f.from);
	provider(f, "old", { changes: [change(f, first)] });
	provider(f, "new", { changes: [change(f, next)] });
	const p = f.plan();
	expect(p.changes.map(row => row.id)).toEqual(["omp"]);
	expect(p.manual.filter(row => row.kind === "provider_collision").map(row => row.file)).toEqual([next]);
	expect(p.found).toEqual([]);
});

test("a drifted file blocks the whole first apply batch", () => {
	f = fixture();
	const claims = ["allowed", "blocked"].map(name => change(f!, path.join(f!.home, name)));
	const a = provider(f, "a", { changes: claims });
	const p = f.plan(), blocked = claims[1].file;
	const target = path.join(f.root, "redirected");
	put(target);
	fs.symlinkSync(target, blocked);
	const why = `${blocked} is not the file you approved; Simul did not run the batch`;
	expect(f.apply(p)).toMatchObject({ moved: true, done: ["omp"],
		failed: p.changes.slice(1).map(row => ({ id: row.id, why })) });
	expect(status(f, "test-exec").journal.provider_calls?.find(call => call.phase === "apply")?.files).toEqual(claims.map(row => row.file));
	expect(moves(a, "apply")).toEqual([]);
});

test("recovery checks the moved files before dispatch and keeps the planned names on Retry", () => {
	f = fixture();
	const { from, to, root } = f, id = "moved-drift";
	const claims = ["allowed", "blocked"].map(name => change(f!, path.join(from, name)));
	for (const { file } of claims) put(file, from);
	const a = provider(f, "a", { changes: claims }, `if (move?.phase === "apply") {
 for (const {file} of move.changes) fs.writeFileSync(move.to + file.slice(move.from.length), move.to);
}`);
	const p = f.plan(), blocked = path.join(to, "blocked"), outside = path.join(root, "outside");
	expect(f.cmd(["apply", "--exec-id", id, "--plan", "-"], p, { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	fs.renameSync(blocked, outside);
	fs.symlinkSync(outside, blocked);
	const why = `${blocked} is not the file you approved; Simul did not run the batch`;
	expect(f.json<Journal>(["recover", "--exec-id", id])).toMatchObject({ done: ["omp"],
		failed: p.changes.slice(1).map(row => ({ id: row.id, why })) });
	expect(moves(a, "apply")).toEqual([]);
	expect(fs.readFileSync(outside, "utf8")).toBe(from);
	expect(fs.readFileSync(path.join(to, "allowed"), "utf8")).toBe(from);
	fs.renameSync(outside, blocked);
	const retry = `provider:a:${claims[1].file}`;
	expect(f.json<Journal>(["apply", "--exec-id", id, "--only", retry]).done).toContain(retry);
	expect(moves(a, "apply").map(e => e.request.move.changes)).toEqual([[claims[1]]]);
	expect(fs.readFileSync(blocked, "utf8")).toBe(to);
});

test("recovery never replays part of an unanswered batch after a file drifts", () => {
	f = fixture();
	const claims = ["allowed", "blocked"].map(name => change(f!, path.join(f!.home, name)));
	const a = provider(f, "a", { holds: true, changes: claims });
	const p = f.plan(), id = "replay-drift", blocked = claims[1].file;
	expect(f.cmd(["apply", "--exec-id", id, "--plan", "-"], p, { SIMUL_MOVE_TEST_CRASH: "after:provider:a" }).signal).toBe("SIGKILL");
	const target = path.join(f.root, "redirected");
	put(target);
	fs.symlinkSync(target, blocked);
	const result = f.json<Journal>(["recover", "--exec-id", id]);
	expect(result.done).toEqual(["omp", "release:a"]);
	expect(result.failed.map(row => row.id).sort()).toEqual(p.changes.slice(1).map(row => row.id));
	expect(result.failed.every(row => row.why.includes(`${blocked} is not the file you approved`))).toBe(true);
	expect(moves(a, "apply").map(e => e.request.move.changes)).toEqual([claims]);
});

test("unknown omp outcomes keep providers paused until explicit release Retry", () => {
	f = fixture();
	const a = provider(f, "a", { holds: true });
	const p = f.plan(), id = "unknown";
	expect(f.apply(p, id, { MOVE_OUTCOME: "unknown" })).toMatchObject({ outcome: "unknown", done: [] });
	expect(f.json<Journal>(["recover", "--exec-id", id])).toMatchObject({ outcome: "unknown", done: [] });
	expect(moves(a, "release")).toEqual([]);
	expect(f.json<Journal>(["apply", "--exec-id", id, "--only", "release:a"])).toMatchObject({ outcome: "unknown", done: ["release:a"], failed: [] });
	expect(moves(a, "release").map(e => e.request.move.outcome)).toEqual(["aborted"]);
});

test.each(["gate", "timeout"])("a provider watchdog survives its executor until %s", async completion => {
	const d = f = fixture(), ready = path.join(d.root, "provider-ready"), release = path.join(d.root, "provider-release");
	const a = provider(d, "a", { changes: [change(d, path.join(d.home, "file"))] }, `if (move?.phase === "apply" && process.env.GATE) {
 const ready = ${JSON.stringify(ready)}, release = ${JSON.stringify(release)};
 fs.writeFileSync(ready, "");
 while (!fs.existsSync(release)) await Bun.sleep(10);
}`);
	const p = d.plan(), id = "provider-lease";
	const executor = Bun.spawn([process.execPath, cli, "move", "apply", "--exec-id", id, "--plan", "-", "--json"], {
		env: { ...d.env, GATE: "yes", SIMUL_MOVE_TEST_PROVIDER_APPLY_MS: completion === "timeout" ? "5000" : undefined },
		stdin: new Blob([JSON.stringify(p)]), stdout: "pipe", stderr: "pipe",
	});
	try {
		// Wait for the actual child handoff, not a fixed startup delay.
		const deadline = performance.now() + HANG_MS;
		while (!fs.existsSync(ready) && executor.exitCode === null && performance.now() < deadline) await Bun.sleep(10);
		expect(fs.existsSync(ready)).toBe(true);
		executor.kill("SIGKILL");
		await executor.exited;
		expect(status(d, id).live).toBe(true);
		expect(d.json(["recover", "--exec-id", id])).toMatchObject({ version: 1, exec_id: id, busy: true, resume: { state: "blocked" } });
		if (completion === "gate") put(release);
		while (status(d, id).live && performance.now() < deadline) await Bun.sleep(10);
		const recovered = d.json<Journal>(["recover", "--exec-id", id]);
		if (completion === "timeout") {
			expect(recovered).toMatchObject({ outcome: "success", done: ["omp"], failed: [{ id: p.changes[1].id, why: "The provider timed out" }] });
			expect(recovered.provider_calls?.at(-1)?.result).toMatchObject({ status: "failed", why: "The provider timed out" });
			expect(moves(a, "apply").length).toBe(1);
		} else expect(recovered).toMatchObject({ outcome: "success", done: ["omp", p.changes[1].id] });
		expect(d.callsCount()).toBe(1);
	} finally {
		put(release);
		if (executor.exitCode === null && executor.signalCode === null) executor.kill("SIGKILL");
		await executor.exited;
	}
}, 120_000);

test.each(["exit", "timeout"])("provider descendants do not inherit the move lease and die on %s", async mode => {
	const d = f = fixture(), pidFile = path.join(d.root, "descendant");
	provider(d, "a", { changes: [change(d, path.join(d.home, "file"))] }, `if (move?.phase === "apply") {
 const stat = fs.statSync(${JSON.stringify(path.join(d.moves, ".lock"))});
 let inherited = false;
 try { const fd = fs.fstatSync(3); inherited = fd.dev === stat.dev && fd.ino === stat.ino; } catch {}
 if (inherited) process.exit(11);
 const descendant = Bun.spawn(["/bin/sh", "-c", "echo $$ > \\"$1\\"; while :; do sleep 1; done", "descendant", ${JSON.stringify(pidFile)}],
   {stdin:"ignore", stdout:"inherit", stderr:"ignore"});
 descendant.unref();
 while (!exists(${JSON.stringify(pidFile)})) await Bun.sleep(5);
 if (${JSON.stringify(mode)} === "timeout") await Bun.sleep(4000);
}`);
	const p = d.plan(), r = d.apply(p, "descendant", { SIMUL_MOVE_TEST_PROVIDER_APPLY_MS: "1200" });
	expect(r.failed).toEqual(mode === "exit" ? [] : [{ id: p.changes[1].id, why: "The provider timed out" }]);
	expect(fs.existsSync(pidFile)).toBe(true);
	const pid = fs.readFileSync(pidFile, "utf8").trim(), deadline = performance.now() + HANG_MS;
	// Wait for the kernel to deliver SIGKILL if the descendant has not exited yet.
	for (;;) {
		const state = Bun.spawnSync(["/bin/ps", "-p", pid, "-o", "state="]).stdout.toString().trim();
		if (!state || state.startsWith("Z")) break;
		if (performance.now() >= deadline) {
			process.kill(Number(pid), "SIGKILL");
			throw new Error("The provider's background child survived the call");
		}
		await Bun.sleep(5);
	}
	expect(status(d, "descendant").live).toBe(false);
});

const chezmoi = Bun.which("chezmoi");
test.skipIf(!chezmoi)("chezmoi lists private sources as manual and never writes them", () => {
	f = fixture();
	const file = path.join(f.home, "settings"), sourceDir = path.join(f.root, "chezmoi-source"), source = path.join(sourceDir, "settings.tmpl");
	put(file, f.from);
	put(source, `{{ .path }} # ${f.from}`);
	const policy = { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] };
	const policySource = path.join(sourceDir, path.relative(f.home, f.spheres));
	put(f.spheres, policy);
	put(policySource, policy);
	provider(f, "a", { changes: [change(f, file)] });
	const config = path.join(f.root, "chezmoi.toml"), exe = path.join(f.bin, "chezmoi"), log = path.join(f.root, "chezmoi.calls");
	put(config, `sourceDir = ${JSON.stringify(sourceDir)}\ndestDir = ${JSON.stringify(f.home)}\n`);
	put(exe, `#!/bin/sh\nprintf '%s\\n' "$*" >> '${log}'\nexec '${chezmoi}' --source '${sourceDir}' --config '${config}' "$@"\n`, 0o755);
	const p = f.plan([], { SIMUL_MOVE_TEST_CHEZMOI_BIN: exe });
	expect(p.searched.chezmoi_incomplete).toBeUndefined();
	expect(p.manual).toContainEqual(expect.objectContaining({ id: `chezmoi:${source}`, kind: "chezmoi", label: "chezmoi", file: source }));
	expect(p.manual).toContainEqual(expect.objectContaining({ kind: "chezmoi", file: policySource }));
	expect(p.changes.map(row => row.kind)).toEqual(["omp_mv", "spheres_file", "provider"]);
	expect(f.apply(p).outcome).toBe("success");
	expect(f.json<{ manual: Manual[] }>(["check", "--exec-id", "test-exec"]).manual).toContainEqual(expect.objectContaining({ kind: "chezmoi", file: source }));
	expect(fs.readFileSync(log, "utf8")).toBe(`source-path ${f.spheres}\nsource-path ${file}\n`);
	expect(fs.readFileSync(source, "utf8")).toBe(`{{ .path }} # ${f.from}`);
	expect(JSON.parse(fs.readFileSync(policySource, "utf8"))).toEqual(policy);
});

test("chezmoi probe errors do not mean a file is unmanaged", () => {
	f = fixture();
	const file = path.join(f.home, "settings"), exe = path.join(f.bin, "chezmoi");
	provider(f, "a", { changes: [change(f, file)] });
	put(exe, "#!/bin/sh\nprintf 'error: broken config\\n' >&2\nexit 1\n", 0o755);
	const p = f.plan([], { SIMUL_MOVE_TEST_CHEZMOI_BIN: exe });
	expect(p.searched).toMatchObject({ complete: false, incomplete: [file], chezmoi_incomplete: [file] });
	expect(p.refuse).toBe(null);
});
