import * as fs from "node:fs";
import * as path from "node:path";
import { afterEach, expect, test } from "bun:test";
import type { Journal, Result } from "../src/move/apply.ts";
import { fixture, put, type Fixture } from "./move-fixture.ts";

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
	const plan = d.plan([], env);
	const r = d.cmd(["apply", "--plan", "-", "--exec-id", "recovery"], plan, { ...env, SIMUL_MOVE_TEST_CRASH: point });
	expect(r.signal, r.stderr).toBe("SIGKILL");
	expect(fs.readlinkSync(link)).toBe(d.from);
	return link;
}

const omp = Bun.which("omp");
test.skipIf(!omp)("Recover proves native omp moved the root and nested sessions before the receipt", () => {
	const d = f = fixture();
	const store = path.join(d.env.XDG_DATA_HOME, "omp/profiles/recovery-fixture/sessions");
	for (const [i, sub] of ["", "nested"].entries()) {
		const cwd = path.join(d.from, sub);
		fs.mkdirSync(cwd, { recursive: true });
		const s = session(legacyDir(store, cwd), cwd, i + 1);
		put(s.file, s.text);
	}
	const link = start(d, "after-side-effect:omp", { SIMUL_OMP_BIN: omp!, OMP_PROFILE: "recovery-fixture" });
	const journal: Journal = JSON.parse(fs.readFileSync(path.join(d.moves, "recovery.json"), "utf8"));
	expect(journal.outcome).toBe("pending");
	expect(journal.session_snapshot?.folders.map(row => [row.path, row.old.length])).toEqual([
		[legacyDir(store, d.from), 1], [legacyDir(store, path.join(d.from, "nested")), 1],
	]);
	// Recovery uses the journal's profile even though this CLI call uses the default profile.
	expect(d.json(command)).toMatchObject({ outcome: "success", moved: true, failed: [], done: ["omp", `link:${link}`] });
	expect(fs.readlinkSync(link)).toBe(d.to);
	expect(d.json(command)).toMatchObject({ outcome: "success", done: ["omp", `link:${link}`] });
});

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
	const updated = d.json<Result>([...command, "--confirm", review.recovery!.confirmation!]);
	expect(updated.outcome).toBe("unknown");
	expect(updated.recovery!.confirmation).not.toBe(review.recovery!.confirmation);
	expect(fs.readlinkSync(link)).toBe(d.from);
	expect(d.json([...command, "--confirm", updated.recovery!.confirmation!])).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readlinkSync(link)).toBe(d.to);
	expect(d.callsCount()).toBe(1);
	expect(fs.existsSync(late.file)).toBe(true);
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
