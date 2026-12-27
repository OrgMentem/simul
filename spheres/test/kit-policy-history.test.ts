import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { fixture as moveFixture } from "./move-fixture.ts";
import { kitCommand } from "./move-apply-fixture.ts";

// Slice 15, option D (dev/kit/spheres-file-in-kit.md section 7): the live spheres file stays put, each write records
// an ordered after-image, and Kit commits one snapshot per image to policy/spheres.json.

type Policy = { enabled: boolean; pending: number; gap: boolean; secret: boolean; owner: string };
type Row = { path: string; change: string; policy?: true; intent?: string; secret?: true; diff?: string; kit?: string; discard?: string };
type Reply = { id: string; effect: string; refused?: string; code?: string; actions?: string[]; git?: { state: string; commit?: string };
	policy?: Policy & { policy?: Policy; reason?: string; commit?: string }; commits?: string[] | { commit: string; subject: string; outside: boolean }[];
	more?: boolean; next?: string; token?: string; files?: Row[]; outside?: number; secrets?: { path: string }[]; manualEdit?: { target: string; text: string };
	restore?: { commit: string; spheres: { name: string; before?: { deny: string[] }; after?: { deny: string[] } }[] }; commit?: string; repo?: boolean };

const TOKEN = `ghp_${"Fx7kQ2".repeat(6)}`;
const WRITE = path.join(import.meta.dir, "../src/write.ts");
const EDIT = path.join(import.meta.dir, "../src/edit.ts");
const SHELL = path.join(import.meta.dir, "../tools/spheres-write.sh");
const SNAPSHOT = "policy/spheres.json";
// The old-writer cases read Kit 0.382.0 from git; a release folder has no .git.
const OLD_KIT = Bun.spawnSync(["git", "-C", import.meta.dir, "cat-file", "-e", "2067d443^{commit}"], { stderr: "ignore" }).exitCode === 0;

function history(start = true) {
	const f = fixture();
	for (const key of Object.keys(f.env)) if (key.startsWith("GIT_")) delete f.env[key];
	Object.assign(f.env, { GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: f.rel(".gitconfig") });
	write(f.rel(".gitconfig"), "[user]\n\tname = Kit Test\n\temail = kit@example.invalid\n[init]\n\tdefaultBranch = main\n");
	// The shell writer finds Bun in the home folder, as on a Mac.
	fs.mkdirSync(f.rel(".bun/bin"), { recursive: true });
	fs.symlinkSync(process.execPath, f.rel(".bun/bin/bun"));
	const kit = f.rel("config/simul/kit");
	const setup = f.plan({ op: "setup-folder" });
	f.ok(["apply", setup.id, setup.effect, "--yes"]);
	const sh = (args: string[], cwd = kit) => {
		const p = Bun.spawnSync(["git", ...args], { cwd, env: f.env, stdout: "pipe", stderr: "pipe" });
		if (!p.success) throw new Error(`git ${args.join(" ")}: ${p.stderr.toString()}`);
		return p.stdout.toString();
	};
	const kitGit = (...args: string[]) => f.cli(["git", ...args]) as unknown as { status: number | null; crash: string | null; reply: Reply | null };
	const gitOk = (...args: string[]) => f.ok(["git", ...args]) as unknown as Reply;
	const crashGit = (point: string, ...args: string[]) => f.cli(["git", ...args], undefined, point);
	const status = () => gitOk("status").policy!;
	const sweep = () => gitOk("policy", "--yes");
	const count = () => Number(sh(["rev-list", "--count", "HEAD"]).trim());
	const subject = (rev = "HEAD") => sh(["log", "-1", "--format=%s", rev]).trim();
	const committed = (rev = "HEAD") => sh(["show", `${rev}:${SNAPSHOT}`]);
	const raw = () => JSON.parse(read(f.policy));
	const images = () => fs.existsSync(f.rel("state/simul/kit-journal/policy-images"))
		? fs.readdirSync(f.rel("state/simul/kit-journal/policy-images")).filter(name => /^\d+\.json$/.test(name)) : [];
	/** `updateSpheresFile` in its own process (import, seed, based-on); `crash` stops it at a fault hook point. */
	const tsWrite = (next: unknown, crash?: string, writer = "simul import") => {
		const code = `import {updateSpheresFile} from ${JSON.stringify(WRITE)};
			updateSpheresFile(process.env.POLICY, () => JSON.parse(process.env.NEXT), { writer: ${JSON.stringify(writer)} });`;
		const p = Bun.spawnSync([process.execPath, "-e", code], { env: { ...f.env, POLICY: f.policy, NEXT: JSON.stringify(next), SIMUL_KIT_TEST_CRASH: crash }, stderr: "pipe" });
		if (!crash && !p.success) throw new Error(p.stderr.toString());
		return p;
	};
	/** The shell writer the Simul and Spheres views call (Store.change). */
	const shellWrite = (next: unknown, crash?: string, script = SHELL) => {
		const before = read(f.policy), pending = json(f.rel(`edit-${Math.random()}.tmp`), next);
		const p = Bun.spawnSync(["/bin/sh", script, f.policy, `${f.policy}.lock`, pending, "present"],
			{ env: { ...f.env, SIMUL_KIT_TEST_CRASH: crash }, stdin: Buffer.from(before), stdout: "pipe", stderr: "pipe" });
		if (!crash && !p.success) throw new Error(`${p.stdout} ${p.stderr}`);
		return p;
	};
	/** `simul edit` with an editor that writes `next`. */
	const editWrite = (next: unknown) => {
		const text = json(f.rel(`next-${Math.random()}.json`), next);
		const code = `import {editSpheresFile} from ${JSON.stringify(EDIT)};
			process.exit(editSpheresFile({ file: process.env.POLICY, editsDir: process.env.EDITS, home: process.env.HOME, env: { ...process.env, VISUAL: "cp " + process.env.NEXT },
				out: () => {}, err: line => console.error(line) }));`;
		const p = Bun.spawnSync([process.execPath, "-e", code], { env: { ...f.env, POLICY: f.policy, EDITS: f.rel("edits"), NEXT: text }, stderr: "pipe" });
		if (!p.success) throw new Error(p.stderr.toString());
	};
	if (start) {
		const init = gitOk("init", "--yes");
		expect(init.policy?.policy?.enabled).toBe(true);
		expect(init.policy?.commit).toBeTruthy();
	}
	return { ...f, kit, sh, kitGit, gitOk, crashGit, status, sweep, count, subject, committed, raw, images, tsWrite, shellWrite, editWrite };
}

/** The policy with a new list `name` (one skill) that the first sphere denies. */
function withDeny(raw: { spheres: { deny?: string[] }[]; lists?: Record<string, unknown> }, name: string) {
	raw.lists = { ...raw.lists, [name]: { items: [`skill:${name}`] } };
	raw.spheres[0].deny = [...raw.spheres[0].deny ?? [], name];
	return raw;
}

test("Start Git history keeps spheres file history for a tools-owned policy, and each writer gives one commit", () => {
	const f = history();
	try {
		expect(f.committed()).toBe(read(f.policy));
		expect(f.subject()).toBe("Kit: keep spheres file history");
		expect(fs.statSync(path.join(f.kit, SNAPSHOT)).mode & 0o777).toBe(0o444);
		expect(f.status()).toEqual({ enabled: true, pending: 0, gap: false, secret: false, owner: "tools" });
		const start = f.count();
		// updateSpheresFile (import, seed, based-on)
		f.tsWrite(withDeny(f.raw(), "one"));
		expect(f.status().pending).toBe(1);
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.subject()).toBe("Kit: spheres file: simul import: sphere a (deny); new list one");
		// The shell writer behind Edit spheres
		f.shellWrite({ ...f.raw(), lists: { ...f.raw().lists, work: { items: ["skill:two"] } } });
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.subject()).toBe("Kit: spheres file: Edit spheres: new list work");
		// simul edit
		f.editWrite({ ...f.raw(), spheres: [...f.raw().spheres, { name: "c", projects_folder: f.rel("cp") }] });
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.subject()).toBe("Kit: spheres file: simul edit: new sphere c");
		expect(f.count()).toBe(start + 3);
		expect(f.committed()).toBe(read(f.policy));
		expect(read(path.join(f.kit, SNAPSHOT))).toBe(read(f.policy));
		expect(f.sh(["status", "--porcelain"])).toBe("");
		expect(f.images()).toEqual([]);
	} finally { f.close(); }
}, 120_000);

test("two writes before one sweep make two commits in order; editor-only writes fold; a Kit Apply makes one commit with its items", () => {
	const f = history();
	try {
		const start = f.count();
		f.tsWrite(withDeny(f.raw(), "one"));
		f.shellWrite(withDeny(f.raw(), "two"));
		expect(f.status().pending).toBe(2);
		expect(f.sweep().commits).toHaveLength(2);
		expect(f.subject("HEAD~1")).toBe("Kit: spheres file: simul import: sphere a (deny); new list one");
		expect(f.subject()).toBe("Kit: spheres file: Edit spheres: sphere a (deny); new list two");
		expect(JSON.parse(f.committed("HEAD~1")).spheres[0].deny).toEqual(["one"]);
		expect(JSON.parse(f.committed()).spheres[0].deny).toEqual(["one", "two"]);
		expect(f.count()).toBe(start + 2);
		// Editor keys alone (last used sphere, Spheres mode) wait for the next policy change.
		const last = f.raw();
		last.editors.simul.last = "a";
		f.shellWrite(last);
		const mode = f.raw();
		mode.editors.simul.mode = "auto";
		f.tsWrite(mode);
		expect(f.status()).toMatchObject({ pending: 0, gap: false });
		expect(f.sweep().commits).toEqual([]);
		expect(f.images()).toHaveLength(2);
		// A repo-in: choice changes what a sphere matches, so it commits at once, with the folded keys.
		const choice = f.raw();
		choice.editors.simul[`repo-in:${f.rel("elsewhere")}`] = true;
		f.shellWrite(choice);
		expect(f.status().pending).toBe(1);
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.subject()).toBe("Kit: spheres file: Edit spheres: editor repo-in:");
		expect(JSON.parse(f.committed()).editors.simul).toMatchObject({ last: "a", mode: "auto" });
		expect(f.images()).toEqual([]);
		// A recorded write is published before a Kit Apply; the Apply's own policy change is part of its one commit.
		f.tsWrite(withDeny(f.raw(), "three"));
		const file = skill(f.a, "denied"), before = f.count();
		const draft = f.plan({ op: "deny", path: file, spheres: ["a"] });
		const done = f.ok(["apply", draft.id, draft.effect, "--yes"]) as unknown as Reply;
		expect(done.git?.state).toBe("committed");
		expect(f.count()).toBe(before + 2);
		expect(f.subject("HEAD~1")).toBe("Kit: spheres file: simul import: sphere a (deny); new list three");
		expect(f.subject()).toStartWith("Kit: deny denied");
		expect(f.sh(["show", "--name-only", "--format=", "HEAD"]).trim()).toBe(SNAPSHOT);
		expect(f.committed()).toBe(read(f.policy));
		expect(read(path.join(f.kit, SNAPSHOT))).toBe(read(f.policy));
		expect(f.status()).toMatchObject({ pending: 0, gap: false });
		// Undo after Done is one more commit, with the policy as it was.
		const undone = f.undo(done as never) as unknown as Reply;
		expect(undone.git?.state).toBe("committed");
		expect(f.subject()).toStartWith("Kit: undo deny");
		expect(f.committed()).toBe(read(f.policy));
		expect(f.count()).toBe(before + 3);
	} finally { f.close(); }
}, 120_000);

test("the folder move rewrite records an image and commits once", () => {
	const f = history();
	try {
		const moved = f.rel("ap-moved");
		const code = `import {localState} from ${JSON.stringify(path.join(import.meta.dir, "../src/kit/owners/index.ts"))};
			import {applySpheres, sphereChange} from ${JSON.stringify(path.join(import.meta.dir, "../src/move/spheres.ts"))};
			import {Budget, rebase} from ${JSON.stringify(path.join(import.meta.dir, "../src/move/common.ts"))};
			const [from, to] = process.argv.slice(1);
			const change = sphereChange(from, to, new Budget(), localState(""), new Map());
			if (!change) throw new Error("no spheres change");
			applySpheres(change, from, to, p => rebase(p, from, to));`;
		const p = Bun.spawnSync([process.execPath, "-e", code, "--", f.aProject, moved], { env: f.env, stderr: "pipe" });
		expect(p.stderr.toString()).toBe("");
		expect(f.raw().spheres[0].projects_folder).toBe(moved);
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.subject()).toBe("Kit: spheres file: folder move: sphere a (projects_folder)");
		expect(f.committed()).toBe(read(f.policy));
	} finally { f.close(); }
}, 120_000);

test("a crash at each row of the crash table loses no policy edit, and a lost commit shows as an outside row", () => {
	const f = history();
	try {
		const head = () => f.sh(["rev-parse", "HEAD"]).trim();
		// Writer step 1: the record exists, the live file is old. The next run drops the record.
		const old = read(f.policy);
		expect(f.tsWrite(withDeny(f.raw(), "lost"), "policy-image:intent").signalCode).toBe("SIGKILL");
		expect(read(f.policy)).toBe(old);
		expect(f.images()).toHaveLength(1);
		expect(f.status()).toMatchObject({ pending: 0, gap: false });
		const at = head();
		expect(f.sweep().commits).toEqual([]);
		expect(head()).toBe(at);
		expect(f.images()).toEqual([]);
		// The same stop in the shell writer.
		expect(f.shellWrite(withDeny(f.raw(), "lost"), "policy-image:intent").exitCode).toBe(1);
		expect(read(f.policy)).toBe(old);
		expect(f.sweep().commits).toEqual([]);
		// Writer step 2: the live file is new and the record is still `intent`. The next run marks it landed and publishes.
		expect(f.tsWrite(withDeny(f.raw(), "renamed"), "policy-image:renamed").signalCode).toBe("SIGKILL");
		expect(f.raw().spheres[0].deny).toEqual(["renamed"]);
		expect(f.status()).toMatchObject({ pending: 1, gap: false });
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.committed()).toBe(read(f.policy));
		// The sweep stops after it records the commit, before it moves the ref; someone commits meanwhile. It builds again on top.
		f.tsWrite(withDeny(f.raw(), "publishing"));
		expect(f.crashGit("policy-sweep:publishing", "policy", "--yes").crash).toBe("SIGKILL");
		expect(f.committed()).not.toBe(read(f.policy));
		write(path.join(f.kit, "notes.txt"), "user\n");
		f.sh(["add", "notes.txt"]);
		f.sh(["commit", "-qm", "user commit"]);
		const moved = head();
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.sh(["rev-parse", "HEAD^"]).trim()).toBe(moved);
		expect(f.committed()).toBe(read(f.policy));
		// The sweep stops after the ref moved, before the working-tree copy: the next run only writes the copy.
		f.tsWrite(withDeny(f.raw(), "ref"));
		expect(f.crashGit("policy-sweep:ref", "policy", "--yes").crash).toBe("SIGKILL");
		expect(f.committed()).toBe(read(f.policy));
		const published = head();
		expect(f.sweep().commits).toEqual([]);
		expect(head()).toBe(published);
		expect(read(path.join(f.kit, SNAPSHOT))).toBe(read(f.policy));
		expect(f.images()).toEqual([]);
		// A writer stopped at step 1 and a hand edit after it: the change is never lost, and shows as an outside row.
		expect(f.tsWrite(withDeny(f.raw(), "half"), "policy-image:intent").signalCode).toBe("SIGKILL");
		write(f.policy, JSON.stringify(withDeny(f.raw(), "hand"), null, 2) + "\n");
		expect(f.status()).toMatchObject({ pending: 0, gap: true, secret: false });
		const listed = f.gitOk("outside");
		expect(listed.files).toEqual([expect.objectContaining({ path: SNAPSHOT, change: "changed", policy: true })]);
		f.gitOk("outside", listed.token!, "--yes");
		expect(f.subject()).toStartWith("Kit: spheres file: outside edit");
		expect(f.committed()).toBe(read(f.policy));
		expect(f.status()).toMatchObject({ pending: 0, gap: false });
		expect(f.images()).toEqual([]);
	} finally { f.close(); }
}, 120_000);

test("a hand edit, chezmoi apply and an older writer between two images stop the sweep; Kit commits them as outside edits", () => {
	const f = history();
	try {
		const start = f.count();
		f.tsWrite(withDeny(f.raw(), "first"));
		write(f.policy, JSON.stringify(withDeny(f.raw(), "hand"), null, 2) + "\n");
		f.tsWrite(withDeny(f.raw(), "after"));
		expect(f.status()).toMatchObject({ pending: 1, gap: true });
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.subject()).toBe("Kit: spheres file: simul import: sphere a (deny); new list first");
		expect(JSON.parse(f.committed()).spheres[0].deny).toEqual(["first"]);
		const listed = f.gitOk("outside");
		const row = listed.files!.find(file => file.policy)!;
		expect(row).toMatchObject({ path: SNAPSHOT, change: "changed", intent: "simul import: sphere a (deny); new list after" });
		expect(row.diff).toStartWith("@@ ");
		expect(row.diff).toContain('+        "hand",');
		f.gitOk("outside", listed.token!, "--yes");
		expect(f.subject()).toBe("Kit: spheres file: outside edit and simul import: sphere a (deny); new list after");
		expect(f.subject()).not.toMatch(/^Kit: spheres file: simul import/);
		expect(f.committed()).toBe(read(f.policy));
		expect(f.count()).toBe(start + 2);
		// The pre-slice-15 shell writer (0.382.0) records nothing.
		// It checks Kit consent with the package's own owners module, so it sits in a package layout.
		if (OLD_KIT) {
			const older = write(f.rel("old/tools/spheres-write.sh"), f.sh(["-C", path.join(import.meta.dir, ".."), "show", "2067d443:tools/spheres-write.sh"]));
			fs.symlinkSync(path.join(import.meta.dir, "../src"), f.rel("old/src"));
			f.tsWrite(withDeny(f.raw(), "before-old"));
			f.shellWrite(withDeny(f.raw(), "old"), undefined, older);
			f.tsWrite(withDeny(f.raw(), "after-old"));
			expect(f.status()).toMatchObject({ pending: 1, gap: true });
			f.sweep();
			const again = f.gitOk("outside");
			f.gitOk("outside", again.token!, "--yes");
			expect(f.subject()).toBe("Kit: spheres file: outside edit and simul import: sphere a (deny); new list after-old");
			expect(JSON.parse(f.committed()).spheres[0].deny).toContain("old");
		}
		// chezmoi apply writes the file as any other tool does.
		const chez = Bun.which("chezmoi");
		if (chez) {
			f.tsWrite(withDeny(f.raw(), "before-chezmoi"));
			const source = f.rel("chez-source"), next = withDeny(f.raw(), "chezmoi");
			json(path.join(source, "simul/spheres.json"), next);
			const applied = Bun.spawnSync([chez, "-S", source, "-D", f.rel("config"), "-c", write(f.rel("chez-conf/config.toml"), ""),
				"--persistent-state", f.rel("chez-state.db"), "--cache", f.rel("chez-cache"), "--no-tty", "--force", "apply", f.policy],
				{ env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
			expect(applied.stderr.toString()).toBe("");
			f.tsWrite(withDeny(f.raw(), "after-chezmoi"));
			expect(f.status()).toMatchObject({ pending: 1, gap: true });
			f.sweep();
			const third = f.gitOk("outside");
			f.gitOk("outside", third.token!, "--yes");
			expect(f.subject()).toStartWith("Kit: spheres file: outside edit");
			expect(f.committed()).toBe(read(f.policy));
		}
		expect(f.gitOk("policy", "log").commits).toEqual(expect.arrayContaining([
			expect.objectContaining({ subject: "Kit: spheres file: outside edit and simul import: sphere a (deny); new list after", outside: true }),
			expect.objectContaining({ subject: "Kit: spheres file: simul import: sphere a (deny); new list first", outside: false })]));
	} finally { f.close(); }
}, 120_000);

test("a token in the policy leaves no plaintext under policy-images, makes no commit, and shows an outside row until it is gone", () => {
	const f = history();
	try {
		const before = f.count();
		const leaked = f.raw();
		leaked.spheres[0].settings = { env: { GITHUB_TOKEN: TOKEN } };
		f.shellWrite(leaked);
		for (const name of f.images()) expect(read(f.rel("state/simul/kit-journal/policy-images", name))).not.toContain(TOKEN);
		expect(f.images()).toHaveLength(1);
		expect(f.status()).toMatchObject({ pending: 0, gap: true, secret: true });
		expect(f.sweep().commits).toEqual([]);
		expect(f.count()).toBe(before);
		const listed = f.gitOk("outside");
		const row = listed.files!.find(file => file.policy)!;
		expect(row).toMatchObject({ secret: true });
		expect(row.diff).toBeUndefined();
		const refused = f.kitGit("outside", listed.token!, "--yes");
		expect(refused.status).toBe(1);
		expect(refused.reply?.secrets?.[0]?.path).toBe(SNAPSHOT);
		expect(JSON.stringify(refused.reply)).not.toContain(TOKEN);
		expect(f.count()).toBe(before);
		// The value leaves the spheres file (Move to secrets): the row stays, without a secret, and commits.
		const clean = f.raw();
		clean.spheres[0].settings = { env: { GITHUB_TOKEN: "!op read op://Private/github/token" } };
		f.shellWrite(clean);
		expect(f.status()).toMatchObject({ gap: true, secret: false });
		const again = f.gitOk("outside");
		f.gitOk("outside", again.token!, "--yes");
		expect(f.committed()).toBe(read(f.policy));
		expect(f.sh(["log", "-p", "--all"])).not.toContain(TOKEN);
		for (const name of fs.readdirSync(f.rel("state/simul"), { recursive: true }) as string[]) {
			const file = f.rel("state/simul", name);
			if (fs.statSync(file).isFile()) expect(fs.readFileSync(file, "utf8")).not.toContain(TOKEN);
		}
	} finally { f.close(); }
}, 120_000);

test("a checkout of an old commit, a conflict in the snapshot and a branch switch never change the live policy or a session's denies", () => {
	const f = history();
	try {
		const FILE = path.join(import.meta.dir, "../src/spheres-file.ts");
		// What a new session reads: the live file through the same reader as the omp extension.
		const denies = () => {
			const code = `import {readSpheresFile} from ${JSON.stringify(FILE)};
				const file = readSpheresFile(process.env.POLICY, process.env.HOME);
				console.log(JSON.stringify(file.present && file.spheres.find(sphere => sphere.name === "a").deny));`;
			const p = Bun.spawnSync([process.execPath, "-e", code], { env: { ...f.env, POLICY: f.policy }, stderr: "pipe" });
			if (!p.success) throw new Error(p.stderr.toString());
			return p.stdout.toString();
		};
		f.tsWrite(withDeny(f.raw(), "one"));
		f.sweep();
		const first = f.sh(["rev-parse", "HEAD"]).trim();
		f.tsWrite(withDeny(f.raw(), "two"));
		f.sweep();
		const live = read(f.policy), session = denies();
		expect(session).toContain("two");
		// A detached checkout of an older commit rewrites only the snapshot; the sweep refuses, then retries on the branch.
		f.sh(["checkout", "-q", "--detach", "HEAD~2"]);
		expect(read(path.join(f.kit, SNAPSHOT))).not.toBe(live);
		expect([read(f.policy), denies()]).toEqual([live, session]);
		expect(f.status().gap).toBe(false);
		f.tsWrite(withDeny(f.raw(), "three"));
		const refused = f.kitGit("policy", "--yes");
		expect(refused.reply?.refused).toMatch(/detached/);
		f.sh(["checkout", "-q", "main"]);
		expect(f.sweep().commits).toHaveLength(1);
		const changed = read(f.policy), changedSession = denies();
		// A merge conflict in the snapshot.
		f.sh(["checkout", "-q", "-b", "side", first]);
		f.sh(["checkout", "-q", "main"]);
		f.sh(["checkout", "-q", "side"]);
		fs.chmodSync(path.join(f.kit, SNAPSHOT), 0o644);
		write(path.join(f.kit, SNAPSHOT), JSON.stringify(withDeny(JSON.parse(read(path.join(f.kit, SNAPSHOT))), "side"), null, 2) + "\n");
		f.sh(["commit", "-qam", "side edit"]);
		f.sh(["checkout", "-q", "main"]);
		const merge = Bun.spawnSync(["git", "merge", "side"], { cwd: f.kit, env: f.env, stdout: "pipe", stderr: "pipe" });
		expect(merge.exitCode).not.toBe(0);
		expect(read(path.join(f.kit, SNAPSHOT))).toContain("<<<<<<<");
		expect([read(f.policy), denies()]).toEqual([changed, changedSession]);
		expect(f.status().gap).toBe(false);
		expect(f.gitOk("outside").files!.some(file => file.path === SNAPSHOT)).toBe(false);
		f.sh(["merge", "--abort"]);
		// A branch switch.
		f.sh(["checkout", "-q", "side"]);
		expect([read(f.policy), denies()]).toEqual([changed, changedSession]);
		f.sh(["checkout", "-q", "main"]);
		expect(f.status()).toMatchObject({ pending: 0, gap: false });
	} finally { f.close(); }
}, 120_000);

test.each([false, true])("Undo of Restore follows a folder move unless the old policy has both placements (collision: %s)", collision => {
	const d = moveFixture();
	try {
		const kit = kitCommand(d);
		d.env.GIT_CONFIG_GLOBAL = write(path.join(d.home, ".gitconfig"), "[user]\n\tname = Kit Test\n\temail = kit@example.invalid\n");
		json(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: d.from }, { name: "other" }],
			placements: { [d.from]: "work", [d.search]: "other" }, editors: { simul: { [`repo-in:${d.from}`]: true } } });
		const setup = kit(["plan", "-"], { op: "setup-folder" });
		kit(["apply", setup.id, setup.effect, "--yes"]);
		const old = kit(["git", "init", "--yes"]).policy.commit;
		const later = JSON.parse(read(d.spheres));
		withDeny(later, "later");
		later.placements[d.from] = "other";
		if (collision) later.placements[d.to] = "work";
		delete later.editors.simul[`repo-in:${d.from}`];
		later.editors.simul[`repo-out:${d.from}`] = true;
		json(d.spheres, later);
		const outside = kit(["git", "outside"]);
		kit(["git", "outside", outside.token, "--yes"]);
		const draft = kit(["plan", "restore-policy", "--commit", old]);
		kit(["apply", draft.id, draft.effect, "--yes"]);
		expect(d.apply(d.plan())).toMatchObject({ outcome: "success", failed: [] });
		const moved = read(d.spheres);
		expect(JSON.parse(moved).spheres[0].projects_folder).toBe(d.to);
		if (collision) {
			expect(() => kit(["undo", draft.id, "--yes"])).toThrow("A placement already names");
			expect(read(d.spheres)).toBe(moved);
		} else {
			expect(kit(["undo", draft.id, "--yes"])).toMatchObject({ phase: "done" });
			later.spheres[0].projects_folder = d.to;
			later.placements = { [d.to]: "other", [d.search]: "other" };
			delete later.editors.simul[`repo-out:${d.from}`];
			later.editors.simul[`repo-out:${d.to}`] = true;
			const restored = JSON.parse(read(d.spheres));
			expect(restored).toEqual(later);
			expect(Object.keys(restored.placements)).toEqual([d.to, d.search]);
		}
	} finally { d.cleanup(); }
}, 120_000);

test("Restore drafts an old snapshot through the owner path, with Undo, and a hand-owned policy gets only Copy edit", () => {
	const f = history();
	try {
		const old = f.sh(["rev-parse", "HEAD"]).trim(), oldText = f.committed();
		f.tsWrite(withDeny(f.raw(), "later"));
		f.sweep();
		const draft = f.ok(["plan", "restore-policy", "--commit", old.slice(0, 9)]) as unknown as Reply;
		expect(draft.restore).toEqual({ commit: old, spheres: [{ name: "a", before: expect.objectContaining({ deny: ["later"] }),
			after: expect.objectContaining({ deny: [] }) }] });
		const before = f.count();
		const done = f.ok(["apply", draft.id, draft.effect, "--yes"]) as unknown as Reply;
		expect(done.git?.state).toBe("committed");
		expect(f.raw()).toEqual(JSON.parse(oldText));
		expect(f.subject()).toBe(`Kit: restore spheres file from ${old.slice(0, 7)}`);
		expect(f.committed()).toBe(read(f.policy));
		expect(f.count()).toBe(before + 1);
		f.undo(done as never);
		expect(f.raw().spheres[0].deny).toEqual(["later"]);
		expect(f.subject()).toBe(`Kit: undo restore spheres file from ${old.slice(0, 7)}`);
		expect(f.committed()).toBe(read(f.policy));
		f.refuse(["plan", "restore-policy", "--commit", "HEAD~99"], /no commit/);
		// A hand-owned policy: Kit never writes it; the person copies the text.
		const hand = f.raw();
		hand.owner = "hand";
		write(f.policy, JSON.stringify(hand, null, 2) + "\n");
		const copy = f.cli(["plan", "restore-policy", "--commit", old]) as unknown as { status: number; reply: Reply };
		expect(copy.status).toBe(1);
		expect(copy.reply.actions).toEqual(["Copy edit", "Open in editor"]);
		expect(copy.reply.manualEdit).toEqual({ target: f.policy, text: oldText });
	} finally { f.close(); }
}, 120_000);

test.if(Boolean(Bun.which("chezmoi")))("Restore writes a chezmoi-owned policy through its source and a targeted apply", () => {
	const f = history(false);
	try {
		const chez = Bun.which("chezmoi")!, root = f.rel("chez-source"), destination = f.rel("config");
		const config = { binary: chez, source: root, destination, config: write(f.rel("chez-conf/config.toml"), ""),
			state: f.rel("chez-state.db"), cache: f.rel("chez-cache") };
		const source = json(path.join(root, "simul/spheres.json"), f.raw());
		const init = Bun.spawnSync([chez, "-S", root, "-D", destination, "-c", config.config, "--persistent-state", config.state, "--cache", config.cache,
			"--refresh-externals=never", "--no-tty", "--force", "apply"], { env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
		expect(init.stderr.toString()).toBe("");
		f.ok(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target: f.policy, source, exact: true, config });
		// History for an owner-managed policy is opt-in.
		const started = f.gitOk("init", "--yes");
		expect(started.policy).toBeUndefined();
		expect(f.status()).toMatchObject({ enabled: false, owner: "chezmoi" });
		expect(f.gitOk("policy", "start", "--yes").policy?.enabled).toBe(true);
		const old = f.sh(["rev-parse", "HEAD"]).trim(), oldText = f.committed();
		const deny = f.plan({ op: "deny", path: skill(f.a, "denied"), spheres: ["a"] });
		expect(deny.steps.map(step => step.type)).toContain("deploy");
		const denied = f.ok(["apply", deny.id, deny.effect, "--yes"]) as unknown as Reply;
		expect(denied.git?.state).toBe("committed");
		expect(f.committed()).toBe(read(f.policy));
		const draft = f.ok(["plan", "restore-policy", "--commit", old]) as unknown as Reply;
		expect(draft.steps.map(step => step.type)).toContain("deploy");
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(JSON.parse(read(source))).toEqual(JSON.parse(oldText));
		expect(f.raw()).toEqual(JSON.parse(oldText));
		expect(f.subject()).toBe(`Kit: restore spheres file from ${old.slice(0, 7)}`);
		expect(f.committed()).toBe(read(f.policy));
	} finally { f.close(); }
}, 120_000);

test("Start retries the index after publishing both history files without disturbing a later staged edit", () => {
	const f = history(false);
	try {
		f.sh(["init", "-q"]);
		const lock = path.join(f.kit, ".git/index.lock");
		write(lock, "another command");
		expect(f.kitGit("policy", "start", "--yes").reply?.refused).toContain("Another Git command");
		expect(f.status().enabled).toBe(false);
		const published = f.sh(["rev-parse", "HEAD"]);
		expect(read(lock)).toBe("another command");
		fs.rmSync(lock);
		write(path.join(f.kit, "notes"), "staged");
		f.sh(["add", "notes"]);
		expect(f.gitOk("policy", "start", "--yes").policy?.enabled).toBe(true);
		expect(f.sh(["rev-parse", "HEAD"])).toBe(published);
		expect(f.sh(["diff", "--cached", "--name-only"])).toBe("notes\n");
		expect(f.sh(["show", ":policy/README.md"])).toBe(read(path.join(f.kit, "policy/README.md")));
		expect(f.sh(["show", `:${SNAPSHOT}`])).toBe(read(f.policy));
	} finally { f.close(); }
});

test("Start commits the README that is there and leaves it unchanged", () => {
	const f = history();
	try {
		const readme = "policy/README.md", file = path.join(f.kit, readme);
		f.gitOk("policy", "stop", "--yes");
		// An older Kit's text, or the user's own.
		write(file, "Older text.\n");
		f.tsWrite(withDeny(f.raw(), "after-stop"));
		expect(f.gitOk("policy", "start", "--yes").commit).toBeTruthy();
		expect(read(file)).toBe("Older text.\n");
		expect(f.sh(["show", `HEAD:${readme}`])).toBe("Older text.\n");
		expect(f.sh(["status", "--porcelain", "--", readme])).toBe("");
	} finally { f.close(); }
});

test("Start and Stop: refusals, and a crash before the flag", () => {
	const f = history(false);
	try {
		f.refuse(["git", "policy", "start", "--yes"], /no Git history/);
		expect(f.status()).toMatchObject({ enabled: false, owner: "tools" });
		// A secret: no history, no copy of the file anywhere.
		const clean = read(f.policy), leaked = f.raw();
		leaked.spheres[0].settings = { env: { GITHUB_TOKEN: TOKEN } };
		write(f.policy, JSON.stringify(leaked, null, 2) + "\n");
		const init = f.gitOk("init", "--yes");
		expect(init.committed).toBe(true);
		expect(init.policy).toMatchObject({ policy: { enabled: false }, reason: expect.stringContaining("Plaintext secret") });
		const refused = f.kitGit("policy", "start", "--yes");
		expect(refused.reply?.secrets?.[0]?.path).toBe(SNAPSHOT);
		expect(f.sh(["log", "-p", "--all"])).not.toContain(TOKEN);
		write(f.policy, clean);
		// A crash before the commit leaves no flag and no commit; a crash after it leaves the commit, and Start only sets the flag.
		const before = f.count();
		expect(f.crashGit("policy-start:commit", "policy", "start", "--yes").crash).toBe("SIGKILL");
		expect([f.count(), f.status().enabled]).toEqual([before, false]);
		expect(f.crashGit("policy-start:flag", "policy", "start", "--yes").crash).toBe("SIGKILL");
		expect([f.count(), f.status().enabled]).toEqual([before + 1, false]);
		const started = f.gitOk("policy", "start", "--yes");
		expect(started.commit).toBeUndefined();
		expect(started.policy?.enabled).toBe(true);
		expect(f.count()).toBe(before + 1);
		// Stop removes the flag and open records; the snapshot stays in Git, and writers record nothing.
		f.tsWrite(withDeny(f.raw(), "open"));
		expect(f.gitOk("policy", "stop", "--yes").policy?.enabled).toBe(false);
		expect(f.images()).toEqual([]);
		f.tsWrite(withDeny(f.raw(), "after-stop"));
		expect(f.images()).toEqual([]);
		expect(f.sh(["ls-files", SNAPSHOT]).trim()).toBe(SNAPSHOT);
		f.refuse(["git", "policy", "--yes"], /history is off/);
		// Another host manages this Kit.
		const elsewhere = f.raw();
		elsewhere.editors.simul.kit_owner = { id: "another-host", name: "other" };
		write(f.policy, JSON.stringify(elsewhere, null, 2) + "\n");
		const managed = f.kitGit("policy", "start", "--yes");
		expect(managed.reply?.code).toBe("managed-elsewhere");
		expect(f.gitOk("policy", "log").commits!.length).toBeGreaterThan(0);
	} finally { f.close(); }
}, 120_000);

test("the history list pages with --before and --limit, newest first, with no commit twice or missed", () => {
	const f = history();
	try {
		// Snapshot commits made straight in Git, with a commit that does not touch the snapshot between them.
		const snapshot = path.join(f.kit, SNAPSHOT);
		for (let i = 1; i <= 7; i++) {
			fs.chmodSync(snapshot, 0o644);
			fs.writeFileSync(snapshot, `{"n": ${i}}\n`);
			f.sh(["commit", "-q", "-m", `Kit: spheres file: step ${i}`, "--", SNAPSHOT]);
			if (i === 4) {
				fs.writeFileSync(path.join(f.kit, "other.md"), "x\n");
				f.sh(["add", "other.md"]);
				f.sh(["commit", "-q", "-m", "Kit: other file"]);
			}
		}
		type Page = { commits: { commit: string; subject: string }[]; more: boolean; next?: string };
		const all = f.gitOk("policy", "log") as unknown as Page;
		expect(all.more).toBe(false);
		expect(all.next).toBeUndefined();
		const pages: Page[] = [f.gitOk("policy", "log", "--limit", "3") as unknown as Page];
		while (pages.at(-1)!.more) pages.push(f.gitOk("policy", "log", "--before", pages.at(-1)!.next!, "--limit", "3") as unknown as Page);
		expect(pages.map(page => page.commits.length)).toEqual([3, 3, all.commits.length - 6]);
		expect(pages.slice(0, 2).every(page => page.next === page.commits.at(-1)!.commit)).toBe(true);
		expect(pages.flatMap(page => page.commits.map(c => c.commit))).toEqual(all.commits.map(c => c.commit));
		expect(pages[0].commits.map(c => c.subject)).toEqual(["Kit: spheres file: step 7", "Kit: spheres file: step 6", "Kit: spheres file: step 5"]);
		expect(all.commits.some(c => c.subject === "Kit: other file")).toBe(false);
		// A commit the list does not show gives the page of its ancestors; the oldest row has no page after it.
		const other = f.sh(["log", "-1", "--format=%H", "--", "other.md"]).trim();
		const older = f.gitOk("policy", "log", "--before", other, "--limit", "2") as unknown as Page;
		expect(older.commits.map(c => c.subject)).toEqual(["Kit: spheres file: step 4", "Kit: spheres file: step 3"]);
		expect(f.gitOk("policy", "log", "--before", all.commits.at(-1)!.commit)).toMatchObject({ commits: [], more: false });
		f.refuse(["git", "policy", "log", "--before", "0123456789abcdef0123456789abcdef01234567"], /not in this branch/);
		f.refuse(["git", "policy", "log", "--limit", "0"], /policy log \[--before COMMIT\]/);
		f.refuse(["git", "policy", "log", "--limit", "201"], /policy log/);
	} finally { f.close(); }
}, 120_000);

test("a short history page does not read the older history after it", () => {
	const f = history();
	try {
		const snapshot = path.join(f.kit, SNAPSHOT), made: string[] = [];
		for (let i = 1; i <= 9; i++) {
			fs.chmodSync(snapshot, 0o644);
			fs.writeFileSync(snapshot, `{"n": ${i}}\n`);
			// Distinct dates keep the order of every walk the order of the commits.
			Object.assign(f.env, { GIT_COMMITTER_DATE: `@${4_000_000_000 + i} +0000` });
			f.sh(["commit", "-q", "-m", `Kit: spheres file: step ${i}`, "--", SNAPSHOT]);
			made.push(f.sh(["rev-parse", "HEAD"]).trim());
		}
		// Git cannot read step 2, so a walk that goes past the page fails.
		fs.rmSync(path.join(f.kit, ".git/objects", made[1].slice(0, 2), made[1].slice(2)));
		type Page = { commits: { commit: string }[]; more: boolean; next?: string };
		for (const [before, row] of [[made[8], made[7]], [made[7], made[6]]]) {
			const page = f.gitOk("policy", "log", "--before", before, "--limit", "1") as unknown as Page;
			expect(page.commits.map(c => c.commit)).toEqual([row]);
			expect(page).toMatchObject({ more: true, next: row });
		}
		// A page that needs the missing commit is an error, not the end of the list.
		expect(f.kitGit("policy", "log", "--before", made[7], "--limit", "50").status).not.toBe(0);
	} finally { f.close(); }
}, 120_000);

test("a full history page stops Git even when the rest of the walk writes no rows", () => {
	const f = history();
	try {
		const snapshot = path.join(f.kit, SNAPSHOT);
		fs.chmodSync(snapshot, 0o644);
		for (const n of [1, 2]) {
			fs.writeFileSync(snapshot, `{"n": ${n}}\n`);
			f.sh(["commit", "-q", "-m", `step ${n}`, "--", SNAPSHOT]);
		}
		const [cursor, row] = f.sh(["log", "--format=%H", "--", SNAPSHOT]).trim().split("\n");
		// Block after the real rows. Only the signal, not a pipe closure or
		// the safety deadline, can report that the page stopped the walk.
		const bin = f.rel("git-hook"), wrapper = path.join(bin, "git");
		write(wrapper, String.raw`#!/bin/bash
case " $* " in *" --format=%H "*) ;; *) exec "$REAL_GIT" "$@" ;; esac
mkfifo walk-gate || exit 1
exec 3<>walk-gate
trap 'printf stopped >walk-state; exit 0' TERM
"$REAL_GIT" "$@" || exit 1
read -r -t 10 line <&3
exit 1
`);
		fs.chmodSync(wrapper, 0o755);
		Object.assign(f.env, { REAL_GIT: Bun.which("git")!, PATH: `${bin}:${f.env.PATH}` });
		expect(f.gitOk("policy", "log", "--before", cursor, "--limit", "1")).toMatchObject({ more: true, next: row });
		expect(read(path.join(f.kit, "walk-state"))).toBe("stopped");
	} finally { f.close(); }
}, 120_000);

test("one-row history pages list both sides of a merge", () => {
	const f = history();
	try {
		const snapshot = path.join(f.kit, SNAPSHOT);
		const commit = (n: number) => {
			fs.chmodSync(snapshot, 0o644);
			fs.writeFileSync(snapshot, `{"n": ${n}}\n`);
			f.sh(["commit", "-q", "-a", "-m", `Kit: spheres file: step ${n}`]);
		};
		commit(1);
		f.sh(["switch", "-q", "-c", "side"]);
		commit(2);
		f.sh(["switch", "-q", "main"]);
		commit(3);
		// The merge result differs from both parents, so Git keeps both sides in the history of the file.
		f.sh(["merge", "-q", "-s", "ours", "--no-commit", "side"]);
		commit(4);
		type Page = { commits: { commit: string; subject: string }[]; more: boolean; next?: string };
		const all = f.gitOk("policy", "log") as unknown as Page;
		expect(all.commits.slice(0, 4).map(row => row.subject).sort()).toEqual([1, 2, 3, 4].map(n => `Kit: spheres file: step ${n}`));
		const rows: string[] = [];
		for (let next: string | undefined, more = true; more && rows.length <= all.commits.length;) {
			const page = f.gitOk("policy", "log", ...(next ? ["--before", next] : []), "--limit", "1") as unknown as Page;
			rows.push(...page.commits.map(row => row.commit));
			({ next, more } = page);
		}
		expect(rows).toEqual(all.commits.map(row => row.commit));
	} finally { f.close(); }
}, 120_000);

test("Start refuses on a Kit that omp-devbox-sync delivers", () => {
	const f = history(false);
	try {
		const delivered = f.rel(".local/state/omp-devbox-sync/kit");
		fs.mkdirSync(path.dirname(delivered), { recursive: true });
		fs.renameSync(f.kit, delivered);
		fs.symlinkSync(delivered, f.kit);
		Bun.spawnSync(["git", "init", "-q"], { cwd: delivered, env: f.env });
		f.refuse(["git", "policy", "start", "--yes"], /omp-devbox-sync delivers/);
	} finally { f.close(); }
}, 120_000);

test("a second host copies a clone's policy/spheres.json as a plain file", () => {
	const f = fixture();
	try {
		const clone = f.rel("clone");
		fs.mkdirSync(path.join(clone, "bundles"), { recursive: true });
		fs.mkdirSync(path.join(clone, "shelf"));
		const snapshot = json(path.join(clone, SNAPSHOT), { version: 2, owner: "tools", spheres: f.spheres, editors: { simul: { kit_folder: "~/config/simul/kit" } } });
		fs.rmSync(f.policy);
		const result = f.ok(["init", "--existing", clone]);
		expect(result.steps).toContainEqual(expect.objectContaining({ type: "file", paths: [f.policy] }));
		const info = fs.lstatSync(f.policy);
		expect(info.isFile() && !info.isSymbolicLink()).toBe(true);
		expect(read(f.policy)).toBe(read(snapshot));
	} finally { f.close(); }
}, 120_000);

test.skipIf(!OLD_KIT)("Kit 0.382.0 (2067d443) with policy-images present: recover and entries work, and its Apply still commits items", () => {
	const f = history();
	try {
		f.tsWrite(withDeny(f.raw(), "pending"));
		expect(f.images()).toHaveLength(1);
		const old = f.rel("old-simul");
		fs.mkdirSync(old);
		const archive = Bun.spawnSync(["sh", "-c", `git -C "$1" archive 2067d443 spheres | tar -x -C "$2"`, "sh", path.join(import.meta.dir, "../.."), old], { stderr: "pipe" });
		expect(archive.stderr.toString()).toBe("");
		const engine = path.join(old, "spheres/src/kit/engine/cli.ts"), scanner = path.join(old, "spheres/src/kit/scan.ts");
		const code = `import {kitWriteCli} from ${JSON.stringify(engine)}; import {scanKit,projectKit} from ${JSON.stringify(scanner)}; process.exit(kitWriteCli(process.argv.slice(1), scanKit, (scan,dir,planned,files,forecast)=>projectKit(scan,dir,planned,undefined,forecast==="init")));`;
		const oldCli = (args: string[], input?: unknown) => {
			const p = Bun.spawnSync([process.execPath, "-e", code, "--", ...args], { env: f.env, stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)), stdout: "pipe", stderr: "pipe" });
			const reply = JSON.parse(p.stdout.toString() || "null");
			if (p.exitCode !== 0) throw new Error(`${JSON.stringify(reply)} ${p.stderr}`);
			return reply;
		};
		const item = skill(path.join(f.kit, "bundles/new"), "item");
		f.gitOk("outside", f.gitOk("outside").token!, "--yes");
		const draft = oldCli(["plan", "-"], { op: "edit", path: item, fields: { description: "Old version" } });
		const done = oldCli(["apply", draft.id, draft.effect, "--yes"]);
		expect(done.git?.state).toBe("committed");
		expect(f.subject()).toStartWith("Kit: edit item");
		expect(oldCli(["recover", draft.id])).toMatchObject({ phase: "done" });
		expect(oldCli(["git", "status"]).pending).toEqual([]);
		expect(f.images()).toHaveLength(1);
	} finally { f.close(); }
}, 120_000);

const ENGINE = path.join(import.meta.dir, "../src/kit/engine/cli.ts"), SCANNER = path.join(import.meta.dir, "../src/kit/scan.ts");
/** Kit's CLI where the first stop at `point` runs `hook` (JavaScript) instead and goes on: another program acting
 * between two of Kit's steps. */
function hooked(f: ReturnType<typeof history>, args: string[], point: string, hook: string, extra: Record<string, string> = {}) {
	const code = `import * as fs from "node:fs"; const kill = process.kill.bind(process); let fired = false;
		process.kill = (pid, signal) => { if (pid === process.pid && signal === "SIGKILL") { if (!fired) { fired = true; eval(process.env.HOOK); } return true; } return kill(pid, signal); };
		const {kitWriteCli} = await import(${JSON.stringify(ENGINE)}); const {scanKit,projectKit} = await import(${JSON.stringify(SCANNER)});
		process.exit(kitWriteCli(process.argv.slice(1), scanKit, (scan,dir,planned,files,forecast)=>projectKit(scan,dir,planned,undefined,forecast==="init")));`;
	const p = Bun.spawnSync([process.execPath, "-e", code, "--", ...args], { env: { ...f.env, ...extra, SIMUL_KIT_TEST_CRASH: point, HOOK: hook, POLICY: f.policy, KIT: f.kit },
		stdout: "pipe", stderr: "pipe" });
	const out = p.stdout.toString();
	if (!out) throw new Error(`${p.exitCode} ${p.signalCode} ${p.stderr}`);
	return { status: p.exitCode, reply: JSON.parse(out) as Reply };
}

test("an edit after Kit's Apply wrote the spheres file stays out of the Apply commit and shows as an outside row", () => {
	const f = history();
	try {
		const draft = f.plan({ op: "deny", path: skill(f.a, "denied"), spheres: ["a"] });
		const index = draft.steps.findIndex(step => step.type === "patch" && step.paths.includes(f.policy));
		expect(index).toBeGreaterThanOrEqual(0);
		const done = hooked(f, ["apply", draft.id, draft.effect, "--yes"], `effect:${index}`, `
			const raw = JSON.parse(fs.readFileSync(process.env.POLICY, "utf8"));
			raw.lists.hand = { items: ["skill:hand"] };
			fs.writeFileSync(process.env.POLICY, JSON.stringify(raw, null, 2) + "\\n");`);
		if (!done.reply.git) throw new Error(JSON.stringify(done.reply));
		expect(done.reply.git?.state).toBe("committed");
		const snapshot = JSON.parse(f.committed());
		expect(snapshot.lists.hand).toBeUndefined();
		expect(snapshot.lists).toEqual(Object.fromEntries(Object.entries(f.raw().lists).filter(([name]) => name !== "hand")));
		expect(f.status()).toMatchObject({ gap: true, pending: 0 });
		const listed = f.gitOk("outside");
		expect(listed.files).toEqual([expect.objectContaining({ path: SNAPSHOT, policy: true })]);
		expect(listed.files![0].diff).toContain('"hand"');
	} finally { f.close(); }
}, 120_000);

test("editor-only writes before a Kit Apply go into the Apply commit and leave no gap", () => {
	const f = history();
	try {
		const last = f.raw();
		last.editors.simul.last = "a";
		f.shellWrite(last);
		expect(f.images()).toHaveLength(1);
		const before = f.count();
		const draft = f.plan({ op: "deny", path: skill(f.a, "denied"), spheres: ["a"] });
		const done = f.ok(["apply", draft.id, draft.effect, "--yes"]) as unknown as Reply;
		expect(done.git?.state).toBe("committed");
		expect(f.count()).toBe(before + 1);
		expect(f.subject()).toStartWith("Kit: deny denied");
		expect(f.committed()).toBe(read(f.policy));
		expect(JSON.parse(f.committed()).editors.simul.last).toBe("a");
		expect(f.images()).toEqual([]);
		expect(f.status()).toMatchObject({ pending: 0, gap: false });
		f.tsWrite(withDeny(f.raw(), "next"));
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.committed()).toBe(read(f.policy));
	} finally { f.close(); }
}, 120_000);

test("a published batch with folded records settles before the next write meets HEAD", () => {
	const f = history();
	try {
		const mode = f.raw();
		mode.editors.simul.mode = "auto";
		f.tsWrite(mode);
		f.tsWrite(withDeny(f.raw(), "one"));
		expect(f.crashGit("policy-sweep:ref", "policy", "--yes").crash).toBe("SIGKILL");
		expect(f.committed()).toBe(read(f.policy));
		f.tsWrite(withDeny(f.raw(), "two"));
		expect(f.status()).toMatchObject({ pending: 1, gap: false });
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.subject()).toBe("Kit: spheres file: simul import: sphere a (deny); new list two");
		expect(f.committed()).toBe(read(f.policy));
		expect(f.images()).toEqual([]);
	} finally { f.close(); }
}, 120_000);

test("Commit outside changes publishes the recorded writes before the outside edit, then asks for a new review", () => {
	const f = history();
	try {
		const start = f.count();
		f.tsWrite(withDeny(f.raw(), "one"));
		f.tsWrite(withDeny(f.raw(), "two"));
		write(f.policy, JSON.stringify(withDeny(f.raw(), "hand"), null, 2) + "\n");
		expect(f.status()).toMatchObject({ pending: 2, gap: true });
		const listed = f.gitOk("outside");
		const refused = f.kitGit("outside", listed.token!, "--yes");
		expect(refused.status).toBe(1);
		expect(refused.reply?.actions).toEqual(["Review again"]);
		expect(f.count()).toBe(start + 2);
		expect(f.subject("HEAD~1")).toBe("Kit: spheres file: simul import: sphere a (deny); new list one");
		expect(f.subject()).toBe("Kit: spheres file: simul import: sphere a (deny); new list two");
		const again = f.gitOk("outside");
		expect(again.token).not.toBe(listed.token);
		expect(again.files![0].intent).toBeUndefined();
		f.gitOk("outside", again.token!, "--yes");
		expect(f.subject()).toBe("Kit: spheres file: outside edit");
		expect(f.committed()).toBe(read(f.policy));
		expect(f.images()).toEqual([]);
	} finally { f.close(); }
}, 120_000);

test("Start again while history is on keeps the queue and makes no commit", () => {
	const f = history();
	try {
		f.tsWrite(withDeny(f.raw(), "one"));
		f.tsWrite(withDeny(f.raw(), "two"));
		const before = f.count();
		const again = f.gitOk("policy", "start", "--yes");
		expect(again.policy?.enabled).toBe(true);
		expect(again.commit).toBeUndefined();
		expect(f.count()).toBe(before);
		expect(f.images()).toHaveLength(2);
		expect(f.sweep().commits).toHaveLength(2);
	} finally { f.close(); }
}, 120_000);

for (const source of ["writer", "outside"])
test(`Commit stays available to finish a ${source} policy commit after an index lock`, () => {
	const f = history();
	try {
		const previous = f.committed(), next = withDeny(f.raw(), "one"), lock = path.join(f.kit, ".git/index.lock");
		if (source === "writer") f.tsWrite(next);
		else write(f.policy, JSON.stringify(next) + "\n");
		const args = source === "writer" ? ["policy"] : ["outside", f.gitOk("outside").token!];
		write(lock, "another command");
		expect(f.kitGit(...args, "--yes").reply?.refused).toContain("Another Git command");
		const published = f.sh(["rev-parse", "HEAD"]);
		expect(f.committed()).toBe(read(f.policy));
		expect(f.status().pending).toBe(1);
		expect(f.kitGit("policy", "--yes").status).toBe(1);
		expect(f.status().pending).toBe(1);
		expect(read(lock)).toBe("another command");
		fs.rmSync(lock);
		f.sh(["switch", "-q", "-c", "other"]);
		expect(f.status().pending).toBe(0);
		expect(f.kitGit("policy", "--yes").reply?.refused).toContain("no longer on main");
		expect(f.sh(["show", `:${SNAPSHOT}`])).toBe(previous);
		expect(read(path.join(f.kit, SNAPSHOT))).toBe(previous);
		f.sh(["switch", "-q", "main"]);
		expect(f.status().pending).toBe(1);
		expect(f.sweep().commits).toEqual([]);
		expect(f.status().pending).toBe(0);
		expect(f.sh(["rev-parse", "HEAD"])).toBe(published);
		expect(read(path.join(f.kit, SNAPSHOT))).toBe(read(f.policy));
		expect(f.sh(["diff", "--cached", "--name-only"])).toBe("");
	} finally { f.close(); }
}, 120_000);

test("an outside edit after a blocked sweep finishes both snapshot updates in order", () => {
	const f = history();
	try {
		const lock = path.join(f.kit, ".git/index.lock");
		f.tsWrite(withDeny(f.raw(), "one"));
		write(lock, "another command");
		expect(f.kitGit("policy", "--yes").status).toBe(1);
		fs.rmSync(lock);
		write(f.policy, JSON.stringify(withDeny(f.raw(), "two")) + "\n");
		f.gitOk("outside", f.gitOk("outside").token!, "--yes");
		expect(f.committed()).toBe(read(f.policy));
		expect(read(path.join(f.kit, SNAPSHOT))).toBe(read(f.policy));
		expect(f.sh(["diff", "--cached", "--name-only"])).toBe("");
		expect(f.status().pending).toBe(0);
	} finally { f.close(); }
}, 120_000);

test("the sweep preserves an edit to the snapshot and retries the published commit after the edit moves away", () => {
	const f = history();
	try {
		const previous = f.committed(), snapshot = path.join(f.kit, SNAPSHOT);
		f.tsWrite(withDeny(f.raw(), "one"));
		const done = hooked(f, ["git", "policy", "--yes"], "policy-sweep:ref",
			`fs.rmSync(process.env.SNAPSHOT); fs.writeFileSync(process.env.SNAPSHOT, "editor")`, { SNAPSHOT: snapshot });
		expect(done.status).toBe(1);
		expect(done.reply.refused).toContain(SNAPSHOT);
		expect(read(snapshot)).toBe("editor");
		expect(f.sh(["show", `:${SNAPSHOT}`])).toBe(previous);
		const published = f.sh(["rev-parse", "HEAD"]);
		expect(f.committed()).toBe(read(f.policy));
		fs.rmSync(snapshot);
		expect(f.sweep().commits).toEqual([]);
		expect(f.sh(["rev-parse", "HEAD"])).toBe(published);
		expect(read(snapshot)).toBe(read(f.policy));
		expect(f.sh(["diff", "--cached", "--name-only"])).toBe("");
		expect(f.images()).toEqual([]);
	} finally { f.close(); }
}, 120_000);

test("the sweep stops when HEAD moves to another branch between two commits", () => {
	const f = history();
	try {
		f.tsWrite(withDeny(f.raw(), "one"));
		f.tsWrite(withDeny(f.raw(), "two"));
		const start = f.sh(["rev-parse", "HEAD"]).trim(), previous = f.committed();
		const done = hooked(f, ["git", "policy", "--yes"], "policy-sweep:ref",
			`Bun.spawnSync(["git", "switch", "-q", "-c", "other"], { cwd: process.env.KIT, env: process.env });
			fs.rmSync(process.env.SNAPSHOT); fs.writeFileSync(process.env.SNAPSHOT, "editor")`, { SNAPSHOT: path.join(f.kit, SNAPSHOT) });
		expect(done.status).toBe(0);
		expect(f.sh(["rev-parse", "--abbrev-ref", "HEAD"]).trim()).toBe("other");
		expect(f.sh(["rev-list", "--count", `${start}..main`]).trim()).toBe("1");
		expect(f.sh(["rev-parse", "main"]).trim()).toBe(f.sh(["rev-parse", "other"]).trim());
		expect(f.sh(["show", `:${SNAPSHOT}`])).toBe(previous);
		expect(read(path.join(f.kit, SNAPSHOT))).toBe("editor");
		expect(f.status().pending).toBe(0);
		expect(f.kitGit("policy", "--yes").reply?.refused).toContain("no longer on main");
		expect(read(path.join(f.kit, SNAPSHOT))).toBe("editor");
		expect(f.sh(["show", `:${SNAPSHOT}`])).toBe(previous);
		write(path.join(f.kit, SNAPSHOT), previous);
		f.sh(["switch", "-q", "main"]);
		expect(f.status().pending).toBe(1);
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.sh(["rev-list", "--count", `${start}..main`]).trim()).toBe("2");
		expect(read(path.join(f.kit, SNAPSHOT))).toBe(read(f.policy));
		expect(f.sh(["diff", "--cached", "--name-only"])).toBe("");
		expect(f.images()).toEqual([]);
	} finally { f.close(); }
}, 120_000);

test.if(Boolean(Bun.which("chezmoi")))("an edit after a policy deploy stays out of the Apply commit (R5)", () => {
	const f = history(false);
	try {
		const chez = Bun.which("chezmoi")!, root = f.rel("chez-source"), destination = f.rel("config");
		const config = { binary: chez, source: root, destination, config: write(f.rel("chez-conf/config.toml"), ""),
			state: f.rel("chez-state.db"), cache: f.rel("chez-cache") };
		const source = json(path.join(root, "simul/spheres.json"), f.raw());
		Bun.spawnSync([chez, "-S", root, "-D", destination, "-c", config.config, "--persistent-state", config.state, "--cache", config.cache,
			"--refresh-externals=never", "--no-tty", "--force", "apply"], { env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
		f.ok(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target: f.policy, source, exact: true, config });
		f.gitOk("init", "--yes");
		expect(f.gitOk("policy", "start", "--yes").policy?.enabled).toBe(true);
		const at = f.committed();
		const deny = f.plan({ op: "deny", path: skill(f.a, "denied"), spheres: ["a"] });
		const index = deny.steps.findIndex(step => step.type === "deploy");
		const done = hooked(f, ["apply", deny.id, deny.effect, "--yes"], `effect:${index}`, `
			const raw = JSON.parse(fs.readFileSync(process.env.POLICY, "utf8"));
			raw.lists.hand = { items: ["skill:hand"] };
			fs.writeFileSync(process.env.POLICY, JSON.stringify(raw, null, 2) + "\\n");`);
		expect(done.reply.git?.state).toBe("committed");
		expect(f.committed()).not.toBe(at);
		expect(JSON.parse(f.committed()).lists.hand).toBeUndefined();
		expect(f.status()).toMatchObject({ gap: true });
	} finally { f.close(); }
}, 120_000);

test("a Restore that cancels a waiting editor-only write settles it (R6)", () => {
	const f = history();
	try {
		const head = f.sh(["rev-parse", "HEAD"]).trim(), at = f.committed();
		const last = f.raw();
		last.editors.simul.last = "a";
		f.shellWrite(last);
		expect(f.images()).toHaveLength(1);
		const draft = f.ok(["plan", "restore-policy", "--commit", head]) as unknown as Reply;
		expect((f.ok(["apply", draft.id, draft.effect, "--yes"]) as unknown as Reply).git?.state).toBe("unchanged");
		expect(read(f.policy)).toBe(at);
		expect(f.images()).toEqual([]);
		expect(f.status()).toMatchObject({ pending: 0, gap: false });
	} finally { f.close(); }
}, 120_000);

test("the sweep holds the writer lock while it lists and classifies records, so no writer records in between (N1)", () => {
	const f = history();
	try {
		const writer = `import {updateSpheresFile} from ${JSON.stringify(WRITE)};
			updateSpheresFile(process.env.POLICY, () => JSON.parse(process.env.NEXT), { writer: "simul import" });`;
		const done = hooked(f, ["git", "policy", "--yes"], "policy-chain:listed",
			`fs.writeFileSync(process.env.RESULT, String(Bun.spawnSync([process.execPath, "-e", process.env.WRITER], { env: process.env }).exitCode))`,
			{ WRITER: writer, NEXT: JSON.stringify(withDeny(f.raw(), "late")), RESULT: f.rel("writer-exit") });
		expect(done.status).toBe(0);
		// The writer met the sweep's lock and gave up: no record, no write.
		expect(read(f.rel("writer-exit"))).not.toBe("0");
		expect(f.images()).toEqual([]);
		expect(f.committed()).toBe(read(f.policy));
		f.tsWrite(withDeny(f.raw(), "late"));
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.committed()).toBe(read(f.policy));
	} finally { f.close(); }
}, 120_000);

test("an item Undo with no policy access works while the policy link is circular", () => {
	const f = history();
	try {
		const file = skill(f.a, "edited");
		f.grant(f.a);
		const done = f.apply(f.plan({ op: "edit", path: file, fields: { description: "Kit value" } }));
		const kept = read(f.policy);
		fs.rmSync(f.policy);
		fs.symlinkSync(f.policy, f.policy);
		f.undo(done);
		expect(read(file)).toContain("A short description");
		fs.rmSync(f.policy);
		write(f.policy, kept);
	} finally { f.close(); }
}, 120_000);

test("outside approval refuses its prefix sweep when HEAD moved to another branch after the review (N3)", () => {
	const f = history();
	try {
		f.tsWrite(withDeny(f.raw(), "one"));
		write(f.policy, JSON.stringify(withDeny(f.raw(), "hand"), null, 2) + "\n");
		const listed = f.gitOk("outside"), main = f.sh(["rev-parse", "main"]).trim();
		const done = hooked(f, ["git", "outside", listed.token!, "--yes"], "policy-chain:listed",
			`Bun.spawnSync(["git", "switch", "-q", "-c", "other"], { cwd: process.env.KIT, env: process.env })`);
		expect(done.status).toBe(1);
		expect(done.reply.actions).toEqual(["Review again"]);
		expect(f.sh(["rev-parse", "main"]).trim()).toBe(main);
		expect(f.sh(["rev-parse", "other"]).trim()).toBe(main);
		expect(f.images()).toHaveLength(1);
	} finally { f.close(); }
}, 120_000);

test("a retargeted policy link cannot split the sweep and an image writer across two locks (N1)", () => {
	const f = history();
	try {
		const first = f.rel("targets/one.json"), second = f.rel("targets/two.json");
		write(first, read(f.policy));
		write(second, read(f.policy));
		fs.rmSync(f.policy);
		fs.symlinkSync(first, f.policy);
		const writer = `import {updateSpheresFile} from ${JSON.stringify(WRITE)};
			updateSpheresFile(process.env.POLICY, () => JSON.parse(process.env.NEXT), { writer: "simul import" });`;
		const done = hooked(f, ["git", "policy", "--yes"], "policy-chain:listed", `
			fs.rmSync(process.env.POLICY); fs.symlinkSync(process.env.SECOND, process.env.POLICY);
			fs.writeFileSync(process.env.RESULT, String(Bun.spawnSync([process.execPath, "-e", process.env.WRITER], { env: process.env }).exitCode));`,
			{ WRITER: writer, NEXT: JSON.stringify(withDeny(f.raw(), "late")), RESULT: f.rel("writer-exit"), SECOND: second });
		expect(done.status).toBe(0);
		// The writer on the new target waits for the same queue lock and gives up: no record, no write.
		expect(read(f.rel("writer-exit"))).not.toBe("0");
		expect(f.images()).toEqual([]);
		expect(read(second)).toBe(read(first));
		f.tsWrite(withDeny(f.raw(), "late"));
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.committed()).toBe(read(second));
	} finally { f.close(); }
}, 120_000);

test("with history off, Commit outside changes never resolves the spheres file", () => {
	const f = history();
	try {
		f.gitOk("policy", "stop", "--yes");
		write(path.join(f.kit, "notes.txt"), "user\n");
		const listed = f.gitOk("outside");
		const kept = read(f.policy);
		fs.rmSync(f.policy);
		fs.symlinkSync(f.policy, f.policy);
		const done = f.gitOk("outside", listed.token!, "--yes");
		expect(done.commit).toBeTruthy();
		expect(f.subject()).toBe("Kit: commit outside changes");
		fs.rmSync(f.policy);
		write(f.policy, kept);
	} finally { f.close(); }
}, 120_000);

test("a writer stopped after its rename, then a retargeted link: the record stays for outside review (gate 5)", () => {
	const f = history();
	try {
		const first = f.rel("targets/one.json"), second = f.rel("targets/two.json");
		write(first, read(f.policy));
		write(second, read(f.policy));
		fs.rmSync(f.policy);
		fs.symlinkSync(first, f.policy);
		const start = f.count();
		expect(f.tsWrite(withDeny(f.raw(), "landed"), "policy-image:renamed").signalCode).toBe("SIGKILL");
		expect(read(first)).not.toBe(read(second));
		fs.rmSync(f.policy);
		fs.symlinkSync(second, f.policy);
		expect(f.sweep().commits).toEqual([]);
		expect(f.images()).toHaveLength(1);
		expect(f.status()).toMatchObject({ pending: 0, gap: true });
		const listed = f.gitOk("outside");
		expect(listed.files).toEqual([expect.objectContaining({ path: SNAPSHOT, policy: true })]);
		expect(f.images()).toHaveLength(1);
		// Approval accepts the live file as it is; the record goes and nothing is committed.
		f.gitOk("outside", listed.token!, "--yes");
		expect(f.count()).toBe(start);
		expect(f.images()).toEqual([]);
		expect(f.status()).toMatchObject({ pending: 0, gap: false });
	} finally { f.close(); }
}, 120_000);

test("an intent takes evidence only from records for its own file (gate 6)", () => {
	const f = history();
	try {
		const first = f.rel("targets/one.json"), second = f.rel("targets/two.json");
		write(first, read(f.policy));
		write(second, read(f.policy));
		fs.rmSync(f.policy);
		fs.symlinkSync(first, f.policy);
		expect(f.tsWrite(withDeny(f.raw(), "on-a"), "policy-image:renamed").signalCode).toBe("SIGKILL");
		fs.rmSync(f.policy);
		fs.symlinkSync(second, f.policy);
		f.tsWrite(withDeny(f.raw(), "on-b"));
		fs.rmSync(f.policy);
		fs.symlinkSync(first, f.policy);
		// B's record starts where A started, but it says nothing about A: A's landed edit publishes.
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.committed()).toBe(read(first));
		expect(f.images()).toHaveLength(1);
	} finally { f.close(); }
}, 120_000);

test("approving an ambiguous intent removes only it; landed writes on the current file publish (gate 6)", () => {
	const f = history();
	try {
		const first = f.rel("targets/one.json"), second = f.rel("targets/two.json"), original = read(f.policy);
		write(first, original);
		write(second, original);
		fs.rmSync(f.policy);
		fs.symlinkSync(first, f.policy);
		expect(f.tsWrite(withDeny(f.raw(), "on-a"), "policy-image:renamed").signalCode).toBe("SIGKILL");
		fs.rmSync(f.policy);
		fs.symlinkSync(second, f.policy);
		const start = f.count();
		f.tsWrite(withDeny(f.raw(), "on-b"));
		f.tsWrite(JSON.parse(original));
		expect(f.status()).toMatchObject({ pending: 2, gap: true });
		expect(f.sweep().commits).toHaveLength(2);
		expect(f.count()).toBe(start + 2);
		expect(f.images()).toHaveLength(1);
		const listed = f.gitOk("outside");
		f.gitOk("outside", listed.token!, "--yes");
		expect(f.count()).toBe(start + 2);
		expect(f.images()).toEqual([]);
		expect(f.status()).toMatchObject({ pending: 0, gap: false });
	} finally { f.close(); }
}, 120_000);

test("the live read goes through the resolved file, so a link moved away and back during it proves nothing (gate 7)", () => {
	const f = history();
	try {
		const first = f.rel("targets/one.json"), second = f.rel("targets/two.json");
		write(first, read(f.policy));
		write(second, read(f.policy));
		fs.rmSync(f.policy);
		fs.symlinkSync(first, f.policy);
		expect(f.tsWrite(withDeny(f.raw(), "on-a"), "policy-image:renamed").signalCode).toBe("SIGKILL");
		const retarget = (to: string) => `fs.rmSync(process.env.POLICY); fs.symlinkSync(${JSON.stringify(to)}, process.env.POLICY);`;
		// Away to B (A's old bytes) before the read, back to A after it.
		const done = hooked(f, ["git", "policy", "--yes"], "policy-chain:listed",
			`${retarget(second)} process.env.SIMUL_KIT_TEST_CRASH = "policy-chain:read"; process.env.HOOK = ${JSON.stringify(retarget(first))}; fired = false;`);
		expect(done.status).toBe(0);
		expect(f.images()).toHaveLength(0);
		expect(f.committed()).toBe(read(first));
	} finally { f.close(); }
}, 120_000);

test("outside approval names the interrupted writes it discards and refuses when that set changed (gate 7)", () => {
	const f = history();
	try {
		const original = read(f.policy);
		const interrupt = (name: string) => {
			write(f.policy, JSON.stringify(withDeny(JSON.parse(original), `hand-${name}`), null, 2) + "\n");
			expect(f.tsWrite(withDeny(f.raw(), name), "policy-image:renamed").signalCode).toBe("SIGKILL");
			// Another program replaces the file (a new inode): nothing proves whether the rename happened.
			fs.renameSync(write(f.rel("replace.tmp"), original), f.policy);
		};
		interrupt("one");
		const first = f.gitOk("outside");
		expect(first.files![0]).toMatchObject({ discard: "1 interrupted write will be discarded" });
		interrupt("two");
		const stale = f.kitGit("outside", first.token!, "--yes");
		expect(stale.status).toBe(1);
		expect(stale.reply?.actions).toEqual(["Review again"]);
		expect(f.images()).toHaveLength(2);
		const again = f.gitOk("outside");
		expect(again.files![0]).toMatchObject({ discard: "2 interrupted writes will be discarded" });
		f.gitOk("outside", again.token!, "--yes");
		expect(f.images()).toEqual([]);
	} finally { f.close(); }
}, 120_000);

test("a read through a folder swapped out and back proves nothing about the record (gate 8)", () => {
	const f = history();
	try {
		const dir = f.rel("targets"), first = path.join(dir, "one.json"), old = read(f.policy);
		write(first, old);
		fs.rmSync(f.policy);
		fs.symlinkSync(first, f.policy);
		expect(f.tsWrite(withDeny(f.raw(), "on-a"), "policy-image:renamed").signalCode).toBe("SIGKILL");
		const swap = `fs.renameSync(${JSON.stringify(dir)}, ${JSON.stringify(`${dir}-real`)}); fs.mkdirSync(${JSON.stringify(dir)});
			fs.writeFileSync(${JSON.stringify(first)}, ${JSON.stringify(old)});`;
		const back = `fs.rmSync(${JSON.stringify(dir)}, { recursive: true }); fs.renameSync(${JSON.stringify(`${dir}-real`)}, ${JSON.stringify(dir)});`;
		const done = hooked(f, ["git", "policy", "--yes"], "policy-chain:listed",
			`${swap} process.env.SIMUL_KIT_TEST_CRASH = "policy-chain:read"; process.env.HOOK = ${JSON.stringify(back)}; fired = false;`);
		expect(done.status).toBe(0);
		expect(f.images()).toHaveLength(1);
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.committed()).toBe(read(first));
		expect(f.images()).toEqual([]);
	} finally { f.close(); }
}, 120_000);

test("an outside review does not survive Stop and Start: records carry random IDs (gate 8)", () => {
	const f = history();
	try {
		const original = read(f.policy);
		const interrupt = () => {
			write(f.policy, JSON.stringify(withDeny(JSON.parse(original), "hand"), null, 2) + "\n");
			expect(f.tsWrite(withDeny(f.raw(), "one"), "policy-image:renamed").signalCode).toBe("SIGKILL");
			// Another program replaces the file (a new inode): nothing proves whether the rename happened.
			fs.renameSync(write(f.rel("replace.tmp"), original), f.policy);
		};
		interrupt();
		const reviewed = f.gitOk("outside");
		f.gitOk("policy", "stop", "--yes");
		f.gitOk("policy", "start", "--yes");
		interrupt();
		const stale = f.kitGit("outside", reviewed.token!, "--yes");
		expect(stale.status).toBe(1);
		expect(stale.reply?.actions).toEqual(["Review again"]);
		expect(f.images()).toHaveLength(1);
	} finally { f.close(); }
}, 120_000);

test("only inodes classify an interrupted write: a folder swapped in and restored after the checks keeps the record (gate 9)", () => {
	const f = history();
	try {
		const dir = f.rel("targets"), first = path.join(dir, "one.json"), old = read(f.policy);
		write(first, old);
		fs.rmSync(f.policy);
		fs.symlinkSync(first, f.policy);
		expect(f.tsWrite(withDeny(f.raw(), "on-a"), "policy-image:renamed").signalCode).toBe("SIGKILL");
		const swap = `fs.renameSync(${JSON.stringify(dir)}, ${JSON.stringify(`${dir}-real`)}); fs.mkdirSync(${JSON.stringify(dir)});
			fs.writeFileSync(${JSON.stringify(first)}, ${JSON.stringify(old)});`;
		const back = `fs.rmSync(${JSON.stringify(dir)}, { recursive: true }); fs.renameSync(${JSON.stringify(`${dir}-real`)}, ${JSON.stringify(dir)});`;
		// Swapped before the read, restored after the inode check and before the destination check.
		const done = hooked(f, ["git", "policy", "--yes"], "policy-chain:listed",
			`${swap} process.env.SIMUL_KIT_TEST_CRASH = "policy-chain:checked"; process.env.HOOK = ${JSON.stringify(back)}; fired = false;`);
		expect(done.status).toBe(0);
		expect(f.images()).toHaveLength(1);
		// The live file is the writer's temp file by inode: the next sweep publishes it.
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.committed()).toBe(read(first));
		expect(f.images()).toEqual([]);
	} finally { f.close(); }
}, 120_000);

test("a hard-link backup restored over a landed write keeps its record (gate 10)", () => {
	const f = history();
	try {
		const backup = f.rel("backup.json");
		fs.linkSync(f.policy, backup);
		expect(f.tsWrite(withDeny(f.raw(), "landed"), "policy-image:renamed").signalCode).toBe("SIGKILL");
		// The old file comes back by its inode: that proves nothing about the rename.
		fs.renameSync(backup, f.policy);
		expect(f.sweep().commits).toEqual([]);
		expect(f.images()).toHaveLength(1);
		expect(f.status()).toMatchObject({ gap: true });
		expect(f.gitOk("outside").files![0]).toMatchObject({ discard: "1 interrupted write will be discarded" });
	} finally { f.close(); }
}, 120_000);

test("a writer stopped before its rename: the sweep drops its record and its temp file (gate 10)", () => {
	const f = history();
	try {
		const old = read(f.policy), dir = path.dirname(f.policy);
		const temps = () => fs.readdirSync(dir).filter(name => name.endsWith(".tmp"));
		expect(f.tsWrite(withDeny(f.raw(), "lost"), "policy-image:intent").signalCode).toBe("SIGKILL");
		expect(read(f.policy)).toBe(old);
		expect(f.images()).toHaveLength(1);
		expect(temps()).toHaveLength(1);
		expect(f.sweep().commits).toEqual([]);
		expect(f.images()).toEqual([]);
		expect(temps()).toEqual([]);
		expect(f.status()).toMatchObject({ pending: 0, gap: false });
	} finally { f.close(); }
}, 120_000);

test("a write whose rename happened and whose sync then failed keeps its record (gate 11)", () => {
	const f = history();
	try {
		const image = path.join(import.meta.dir, "../src/kit/policy-image.ts");
		// The writer's own failure path: rename, then a failing sync, then the abort step that writeTextAtomic runs.
		const code = `import * as fs from "node:fs"; import {withImage} from ${JSON.stringify(image)};
			const file = process.env.POLICY, text = process.env.NEXT, tmp = file + ".gate11.tmp";
			try {
				withImage(file, text, "simul import", before => {
					fs.writeFileSync(tmp, text);
					const abort = before(tmp);
					fs.renameSync(tmp, file);
					try { throw new Error("sync failed"); } catch (error) { abort(); throw error; }
				});
			} catch (error) { if (error.message !== "sync failed") throw error; }`;
		const next = JSON.stringify(withDeny(f.raw(), "synced"), null, 2) + "\n";
		const p = Bun.spawnSync([process.execPath, "-e", code], { env: { ...f.env, POLICY: f.policy, NEXT: next }, stderr: "pipe" });
		expect(p.stderr.toString()).toBe("");
		expect(read(f.policy)).toBe(next);
		expect(f.images()).toHaveLength(1);
		expect(f.sweep().commits).toHaveLength(1);
		expect(f.committed()).toBe(next);
		expect(f.images()).toEqual([]);
	} finally { f.close(); }
}, 120_000);
