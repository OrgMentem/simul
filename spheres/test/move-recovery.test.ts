import * as fs from "node:fs";
import * as path from "node:path";
import { afterEach, expect, test } from "bun:test";
import type { Journal, Result } from "../src/move/apply.ts";
import { fixture, put, type Fixture } from "./move-fixture.ts";
import { kitCommand } from "./move-apply-fixture.ts";
import type { Plan } from "../src/move/common.ts";

let f: Fixture | undefined;
afterEach(() => { f?.cleanup(); f = undefined; });
const timestamp = "2026-01-01T00:00:00.000Z";
const session = (dir: string, cwd: string, n: number) => {
	const id = `a123d2d1-baae-44a7-8621-2e250721958${n}`;
	return { file: path.join(dir, `2026-01-01T00-00-00.000Z_${id}.jsonl`),
		text: JSON.stringify({ type: "session", id, version: 3, cwd, timestamp }) + "\n" +
			JSON.stringify({ type: "message", fixture: n }) + "\n" };
};
const legacyDir = (sessions: string, cwd: string) => path.join(sessions, `--${cwd.slice(1).replaceAll("/", "-")}--`);
const command = ["recover", "--exec-id", "recovery"];

function start(d: Fixture, point: string, env?: NodeJS.ProcessEnv) {
	const link = path.join(d.search, "link");
	fs.symlinkSync(d.from, link);
	const plan = d.json<Plan>(["plan", "--from", d.from, "--to", d.to], undefined, env);
	const r = d.cmd(["apply", "--plan", "-", "--exec-id", "recovery"], plan, { ...env, SIMUL_MOVE_TEST_CRASH: point });
	expect(r.signal, r.stderr).toBe("SIGKILL");
	expect(fs.readlinkSync(link)).toBe(d.from);
	return link;
}

const omp = Bun.which("omp");
test.skipIf(!omp).each(["outside HOME", "under HOME", "long under TMPDIR", "edited transcript", "edited destination header", "edited destination body"])(
	"Recover a native omp move before its receipt (%s)", scenario => {
		const d = f = fixture();
		const env = { SIMUL_OMP_BIN: omp!, OMP_PROFILE: "recovery-fixture",
			HOME: scenario === "outside HOME" ? d.home : d.root, TMPDIR: path.join(d.root, "temp") };
		fs.mkdirSync(env.TMPDIR);
		const store = path.join(d.env.XDG_DATA_HOME, "omp/profiles/recovery-fixture/sessions");
		let compact: string | undefined;
		if (scenario === "long under TMPDIR") {
			const long = "a".repeat(145), nested = "b".repeat(60);
			d.to = path.join(env.TMPDIR, long, nested, "app");
			fs.mkdirSync(path.dirname(d.to), { recursive: true });
			compact = `-tmp-${long}-${nested}-app`;
		} else if (scenario !== "outside HOME") compact = "-new-app";
		for (const [i, sub] of ["", "nested"].entries()) {
			const cwd = path.join(d.from, sub);
			fs.mkdirSync(cwd, { recursive: true });
			const s = session(legacyDir(store, cwd), cwd, i + 1);
			put(s.file, s.text + (scenario === "edited transcript" && i === 0
				? JSON.stringify({ type: "message", text: "x".repeat(175_000) + "tail-a" }) + "\n" : ""));
		}
		// A child with existing destination history does not collide with either moving bucket.
		const retainedCwd = path.join(d.to, "existing");
		const retained = scenario === "long under TMPDIR" ? undefined : session(legacyDir(store, retainedCwd), retainedCwd, 3);
		const originalTime = new Date("2026-01-02T12:00:00.000Z");
		if (retained) { put(retained.file, retained.text); fs.utimesSync(retained.file, originalTime, originalTime); }

		const link = start(d, "after-side-effect:omp", env);
		const journal: Journal = JSON.parse(fs.readFileSync(path.join(d.moves, "recovery.json"), "utf8"));
		expect(journal.outcome).toBe("pending");
		expect(journal.session_snapshot?.folders.filter(row => row.old.length).map(row => [row.path, row.old.length])).toEqual([
			[legacyDir(store, d.from), 1], [legacyDir(store, path.join(d.from, "nested")), 1],
		]);
		if (compact) expect(fs.readdirSync(store)).toContain(compact);
		if (scenario === "edited transcript") {
			const moved = session(path.join(store, compact!), d.to, 1);
			const bytes = fs.readFileSync(moved.file, "utf8"), modified = bytes.replace("tail-a", "tail-b");
			expect(modified).not.toBe(bytes);
			fs.writeFileSync(moved.file, modified);
		}
		if (scenario.startsWith("edited destination")) {
			const file = retained!.file;
			const original = fs.statSync(file, { bigint: true });
			const edited = scenario.endsWith("header") ? retained!.text.replace('"version":3', '"version":4')
				: retained!.text.replace('"fixture":3', '"fixture":4');
			fs.writeFileSync(file, edited);
			fs.utimesSync(file, originalTime, originalTime);
			const current = fs.statSync(file, { bigint: true });
			expect([current.size, current.mtimeNs]).toEqual([original.size, original.mtimeNs]);
		} else if (retained) {
			// The proof depends on contents, not the timestamp of a harmless touch.
			fs.utimesSync(retained.file, new Date(), new Date());
		}
		const result = d.json<Result>(command); // Do not inherit the native move's HOME, TMPDIR or profile.
		if (scenario.startsWith("edited")) {
			expect(result).toMatchObject({ outcome: "unknown", moved: false, recovery: {
				state: "mixed", expected: 2, matched: scenario === "edited transcript" ? 1 : 2,
			} });
			expect(result.recovery!.confirmation).toBeDefined();
			expect(fs.readlinkSync(link)).toBe(d.from);
		} else {
			expect(result).toMatchObject({ outcome: "success", moved: true, failed: [], done: ["omp", `link:${link}`] });
			expect(fs.readlinkSync(link)).toBe(d.to);
			expect(d.json(command)).toMatchObject({ outcome: "success", done: ["omp", `link:${link}`] });
		}
	}, 8000,
);

test("A session folder written during the move prevents automatic recovery and stale confirmation", () => {
	const d = f = fixture(), store = path.join(d.env.PI_CODING_AGENT_DIR, "sessions");
	const oldDir = legacyDir(store, d.from), newDir = legacyDir(store, d.to);
	const old = session(oldDir, d.from, 1), moved = session(newDir, d.to, 1);
	const lateCwd = path.join(d.from, "late"), lateDir = legacyDir(store, lateCwd), late = session(lateDir, lateCwd, 2);
	put(old.file, old.text);
	put(d.omp, `#!${process.execPath}\nimport * as fs from 'node:fs';
const [, , op, from, to] = process.argv;
if (op !== 'mv') process.exit(2);
fs.appendFileSync(${JSON.stringify(d.calls)}, op + '\\n');
fs.renameSync(from, to);
fs.mkdirSync(${JSON.stringify(newDir)});
fs.writeFileSync(${JSON.stringify(moved.file)}, ${JSON.stringify(moved.text)});
fs.unlinkSync(${JSON.stringify(old.file)});
fs.rmdirSync(${JSON.stringify(oldDir)});
fs.mkdirSync(${JSON.stringify(lateDir)});
fs.writeFileSync(${JSON.stringify(late.file)}, ${JSON.stringify(late.text)});
console.log(to);
`, 0o755);
	const link = start(d, "after-side-effect:omp");
	const review = d.json<Result>(command);
	expect(review).toMatchObject({ outcome: "unknown", moved: false, recovery: { state: "mixed", matched: 1, expected: 1,
		old: { folders: [{ path: lateDir, old: 1, before: 0 }, { path: oldDir, old: 0, before: 1 }] },
		new: { folders: [{ path: newDir, new: 1, before: 0 }] } } });
	expect(fs.readlinkSync(link)).toBe(d.from);
	fs.appendFileSync(late.file, '{"type":"message"}\n');
	const updated = d.json<Result>([...command, "--confirm", review.recovery!.confirmation!, "--request", "stale-confirmation"]);
	expect(updated.outcome).toBe("unknown");
	expect(updated.recovery!.confirmation).not.toBe(review.recovery!.confirmation);
	expect(d.json(["status", "--exec-id", "recovery"])).toMatchObject({ journal: { repairs: { "stale-confirmation": {
		op: "recover-confirm", confirmation: review.recovery!.confirmation, recovery: updated.recovery, why: updated.recovery!.reason,
	} } } });
	expect(fs.readlinkSync(link)).toBe(d.from);
	expect(d.json([...command, "--confirm", updated.recovery!.confirmation!])).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readlinkSync(link)).toBe(d.to);
	expect(d.callsCount()).toBe(1);
	expect(fs.existsSync(late.file)).toBe(true);
});

test.each(["ready", "started", "legacy"])("A session appends after dispatch stops (%s)", dispatch => {
	const d = f = fixture(), store = path.join(d.env.PI_CODING_AGENT_DIR, "sessions");
	const original = session(legacyDir(store, d.from), d.from, 1);
	put(original.file, original.text);
	const started = dispatch === "started";
	const link = start(d, started ? "after-side-effect:omp" : "before-launch:omp", { MOVE_OUTCOME: "gone" });
	const file = path.join(d.moves, "recovery.json"), journal: Journal = JSON.parse(fs.readFileSync(file, "utf8"));
	expect(journal.native_dispatch).toBe(started ? "started" : "ready");
	if (dispatch === "legacy") { delete journal.native_dispatch; put(file, journal); }
	let appended = '{"type":"message","fixture":2}\n';
	fs.appendFileSync(original.file, appended);
	const result = d.json<Result>(command);
	if (dispatch === "ready") {
		expect(result).toMatchObject({ outcome: "refused", moved: false, done: [], refused: "The move stopped before the folder moved" });
		expect(result.recovery).toBeUndefined();
	} else {
		expect(result).toMatchObject({ outcome: "unknown", moved: false,
			recovery: { choice: "keep-old", reason: "The original folder is still at the old path" } });
		const extra = '{"type":"message","fixture":3}\n';
		fs.appendFileSync(original.file, extra);
		appended += extra;
		const fresh = d.json<Result>([...command, "--confirm", result.recovery!.confirmation!]);
		expect(fresh).toMatchObject({ outcome: "unknown", moved: false, recovery: { choice: "keep-old" } });
		expect(fresh.recovery!.confirmation).not.toBe(result.recovery!.confirmation);
		expect(d.json([...command, "--confirm", fresh.recovery!.confirmation!])).toMatchObject({
			outcome: "refused", moved: false, done: [],
		});
	}
	expect(fs.readFileSync(original.file, "utf8")).toBe(original.text + appended);
	expect(fs.readlinkSync(link)).toBe(d.from);
	expect(d.callsCount()).toBe(started ? 1 : 0);
});

test.each(["moved", "moved with sessions", "replaced", "incomplete"])("Keep old folder consent cannot settle a %s folder", change => {
	const d = f = fixture(), store = path.join(d.env.PI_CODING_AGENT_DIR, "sessions");
	const original = session(legacyDir(store, d.from), d.from, 1);
	put(original.file, original.text);
	const link = start(d, "after-side-effect:omp", { MOVE_OUTCOME: "gone" });
	fs.appendFileSync(original.file, '{"type":"message","fixture":2}\n');
	const review = d.json<Result>(command);
	expect(review.recovery?.choice).toBe("keep-old");
	if (change.startsWith("moved")) {
		fs.renameSync(d.from, d.to);
		if (change === "moved with sessions") {
			const moved = session(legacyDir(store, d.to), d.to, 1);
			put(moved.file, moved.text);
			fs.unlinkSync(original.file);
		}
	} else if (change === "replaced") {
		fs.renameSync(d.from, `${d.from}-original`);
		fs.mkdirSync(d.from);
	} else put(path.join(store, ".project-move-incomplete.json"), {});
	const result = d.json<Result>([...command, "--confirm", review.recovery!.confirmation!]);
	expect(result).toMatchObject({ outcome: "unknown", moved: false, done: [] });
	if (change === "moved") {
		expect(result.recovery?.choice).toBe("finish-move");
		expect(result.recovery?.confirmation).not.toBe(review.recovery!.confirmation);
	} else {
		expect(result.recovery?.choice).toBeUndefined();
		expect(result.recovery?.confirmation).toBeUndefined();
		if (change === "moved with sessions") expect(result.recovery?.state).toBe("complete");
	}
	expect(fs.readlinkSync(link)).toBe(d.from);
	if (change === "moved with sessions") {
		expect(d.json(command)).toMatchObject({ outcome: "success", moved: true, failed: [] });
		expect(fs.readlinkSync(link)).toBe(d.to);
	}
	expect(d.callsCount()).toBe(1);
});

test.each([true, false])("Missing session evidence needs confirmation (older journal: %s)", legacy => {
	const d = f = fixture();
	const link = start(d, "after-side-effect:omp");
	if (legacy) {
		const file = path.join(d.moves, "recovery.json"), journal: Journal = JSON.parse(fs.readFileSync(file, "utf8"));
		delete journal.session_snapshot;
		put(file, journal);
	}
	const review = d.json<Result>(command);
	expect(review).toMatchObject({ outcome: "unknown", moved: false,
		recovery: { state: "missing", snapshot: !legacy, old: { folders: [] }, new: { folders: [] } } });
	expect(fs.readlinkSync(link)).toBe(d.from);
	expect(d.json([...command, "--confirm", review.recovery!.confirmation!])).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readlinkSync(link)).toBe(d.to);
	expect(d.callsCount()).toBe(1);
});

test("The ordinary receipt still permits recovery without any session evidence", () => {
	const d = f = fixture(), link = start(d, "after:omp");
	const result = d.json<Result>(command);
	expect(result).toMatchObject({ outcome: "success", moved: true, failed: [], done: ["omp", `link:${link}`] });
	expect(result.recovery).toBeUndefined();
	expect(fs.readlinkSync(link)).toBe(d.to);
	expect(d.callsCount()).toBe(1);
});

test.each(["missing folder", "replacement parent"])("An earlier move receipt does not permit repairs or resume with a %s", change => {
	const d = f = fixture(), link = start(d, "after:omp");
	const parent = path.dirname(d.to), saved = path.join(d.root, "saved");
	if (change === "missing folder") fs.renameSync(d.to, saved);
	else {
		fs.renameSync(parent, saved);
		fs.mkdirSync(parent);
		fs.renameSync(path.join(saved, path.basename(d.to)), d.to);
	}
	expect(d.json(command)).toMatchObject({ outcome: "success", failed: [{ id: `link:${link}` }], resume: { state: "blocked" } });
	expect(fs.readlinkSync(link)).toBe(d.from);
	if (change === "missing folder") fs.renameSync(saved, d.to);
	else {
		fs.renameSync(d.to, path.join(saved, path.basename(d.to)));
		fs.rmdirSync(parent);
		fs.renameSync(saved, parent);
	}
	expect(d.json(["apply", "--exec-id", "recovery", "--only", `link:${link}`])).toMatchObject({ failed: [], resume: { state: "allowed" } });
	expect(fs.readlinkSync(link)).toBe(d.to);
	expect(d.callsCount()).toBe(1);
});

test("Confirmation cannot substitute for the original folder", () => {
	const d = f = fixture(), link = start(d, "after-side-effect:omp");
	const review = d.json<Result>(command);
	fs.renameSync(d.to, `${d.to}-original`);
	fs.mkdirSync(d.to);
	const refused = d.json<Result>([...command, "--confirm", review.recovery!.confirmation!]);
	expect(refused).toMatchObject({ outcome: "unknown", moved: false,
		recovery: { reason: "Could not verify the original folder at the new path" } });
	expect(refused.recovery?.confirmation).toBeUndefined();
	expect(fs.readlinkSync(link)).toBe(d.from);
});

// A save of the spheres file between a stopped run and its recovery changes which policy a new receipt records.
// A receipt that the stopped run prepared must still be written.
test.each(["prepared", "written", "written then prepared"].flatMap(kills => [false, true].map(edit => ({ kills, edit }))))(
	"Recovery finishes each Kit receipt after it stopped at %o", ({ kills, edit }) => {
		const d = f = fixture(), kit = kitCommand(d), id = "recovery";
		put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: d.from }] });
		const setup = kit(["plan", "-"], { op: "setup-folder" });
		kit(["apply", setup.id, setup.effect, "--yes"]);
		// Two receipts: only the policy change's records the policy's own evidence.
		fs.mkdirSync(path.join(d.from, "external"));
		const { receipt } = kit(["consent", "grant", "-", "--yes"], { target: path.join(d.from, "external") });
		const move = d.plan();
		let args = ["apply", "--plan", "-", "--exec-id", id];
		for (const cut of kills.split(" then ")) {
			const stopped = d.cmd(args, args[0] === "apply" ? move : undefined, { SIMUL_MOVE_TEST_CRASH: `${cut}:kit-receipt` });
			expect(stopped.signal, stopped.stdout || stopped.stderr).toBe("SIGKILL");
			args = command;
		}
		const saved = () => JSON.parse(fs.readFileSync(d.spheres, "utf8"));
		if (edit) put(d.spheres, { ...saved(), lists: { Saved: { items: ["tool:edit"] } } });
		expect(d.json(command)).toMatchObject({ outcome: "success", failed: [], resume: { state: "allowed" } });
		expect(fs.existsSync(path.join(d.home, "state/simul/kit-journal/.folder-move"))).toBe(false);
		expect(Object.keys(saved().lists ?? {})).toEqual(edit ? ["Saved"] : []);
		expect(kit(["consent", "undo", receipt, "--yes"])).toMatchObject({ undone: true });
		// The setup's Undo refuses an edited spheres file, after any move.
		if (!edit) expect(kit(["undo", setup.id, "--yes"])).toMatchObject({ phase: "done" });
	});

test("A closed Kit setup keeps both old placements without blocking a move or another Undo", () => {
	const d = f = fixture(), kit = kitCommand(d);
	const placements = { [d.from]: "work", [d.to]: "other" };
	put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work" }, { name: "other" }], placements });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	kit(["done", setup.id, "--yes"]);
	expect(d.plan().refuse).toBe(`A placement already names ${d.to}`);
	const live = JSON.parse(fs.readFileSync(d.spheres, "utf8"));
	delete live.placements[d.to];
	put(d.spheres, live);
	const bundle = kit(["plan", "-"], { op: "new-bundle", name: "library", spheres: ["work"] });
	kit(["apply", bundle.id, bundle.effect, "--yes"]);
	expect(d.apply(d.plan())).toMatchObject({ outcome: "success", failed: [] });
	const saved = JSON.parse(fs.readFileSync(path.join(d.home, "state/simul/kit-journal", `${setup.id}.json`), "utf8"));
	const patch = saved.inverse.find((step: { type: string } | null) => step?.type === "patch");
	expect(JSON.parse(patch.exact.text).placements).toEqual(placements);
	expect(kit(["undo", bundle.id, "--yes"])).toMatchObject({ phase: "done" });
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8")).placements).toEqual({ [d.to]: "work" });
});

test("Retry finishes a move that an edit after a prepared Kit receipt left failed", () => {
	const d = f = fixture(), kit = kitCommand(d), id = "recovery";
	put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: d.from }] });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const stopped = d.cmd(["apply", "--plan", "-", "--exec-id", id], d.plan(), { SIMUL_MOVE_TEST_CRASH: "prepared:kit-receipt" });
	expect(stopped.signal, stopped.stderr).toBe("SIGKILL");
	put(d.spheres, { ...JSON.parse(fs.readFileSync(d.spheres, "utf8")), lists: { Saved: { items: ["tool:edit"] } } });
	// An earlier release recorded the failure and kept the fence; Recover skips a recorded failure.
	const file = path.join(d.moves, `${id}.json`);
	put(file, { ...JSON.parse(fs.readFileSync(file, "utf8")), failed: [{ id: "spheres", why: "The move no longer proves the Kit receipt" }] });
	expect(d.json(["apply", "--exec-id", id, "--only", "spheres"])).toMatchObject({ outcome: "success", failed: [], resume: { state: "allowed" } });
});

// A recovery publishes the policy again when it finds the text from before the move, and the receipt that the
// stopped run prepared still names the first one.
test.each(["edited", "restored"])("Recover finishes a move after a prepared Kit receipt and an %s spheres file", change => {
	const d = f = fixture(), kit = kitCommand(d);
	put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: d.from }] });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const before = fs.readFileSync(d.spheres, "utf8");
	const stopped = d.cmd(["apply", "--plan", "-", "--exec-id", "recovery"], d.plan(), { SIMUL_MOVE_TEST_CRASH: "prepared:kit-receipt" });
	expect(stopped.signal, stopped.stderr).toBe("SIGKILL");
	if (change === "restored") fs.writeFileSync(d.spheres, before);
	else put(d.spheres, { ...JSON.parse(fs.readFileSync(d.spheres, "utf8")), lists: { Saved: { items: ["tool:edit"] } } });
	expect(d.json(command)).toMatchObject({ outcome: "success", failed: [], resume: { state: "allowed" } });
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8")).spheres[0].projects_folder).toBe(d.to);
});
