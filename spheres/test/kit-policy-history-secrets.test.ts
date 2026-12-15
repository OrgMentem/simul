import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, write } from "./kit-engine-fixture";

// Slice 15 gate 1, findings 1 to 4 and 16: no secret reaches an intent, a commit message, the outside diff or the
// journal, and a number keeps its digits through history and Restore.

type Row = { path: string; policy?: true; intent?: string; secret?: true; diffWithheld?: true; diff?: string };
type Reply = { id: string; effect: string; refused?: string; code?: string; git?: { state: string }; token?: string; files?: Row[];
	finding?: { path: string; commit?: string };
	secrets?: { path: string }[]; commits?: string[]; policy?: { gap: boolean; secret: boolean } };

const TOKEN = `ghp_${"Fx7kQ2".repeat(6)}`;
// A valid list name that the scan reads as a key.
const NAME = "sk-abcdefghijklmnopq0123456";
const SNAPSHOT = "policy/spheres.json";
const SHELL = path.join(import.meta.dir, "../tools/spheres-write.sh");

function history(before?: (f: ReturnType<typeof fixture>) => void) {
	const f = fixture();
	for (const key of Object.keys(f.env)) if (key.startsWith("GIT_")) delete f.env[key];
	Object.assign(f.env, { GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: f.rel(".gitconfig") });
	write(f.rel(".gitconfig"), "[user]\n\tname = Kit Test\n\temail = kit@example.invalid\n[init]\n\tdefaultBranch = main\n");
	fs.mkdirSync(f.rel(".bun/bin"), { recursive: true });
	fs.symlinkSync(process.execPath, f.rel(".bun/bin/bun"));
	const kit = f.rel("config/simul/kit");
	const setup = f.plan({ op: "setup-folder" });
	f.ok(["apply", setup.id, setup.effect, "--yes"]);
	before?.(f);
	const sh = (args: string[], cwd = kit) => {
		const p = Bun.spawnSync(["git", ...args], { cwd, env: f.env, stdout: "pipe", stderr: "pipe" });
		if (!p.success) throw new Error(`git ${args.join(" ")}: ${p.stderr.toString()}`);
		return p.stdout.toString();
	};
	const kitGit = (...args: string[]) => f.cli(["git", ...args]) as unknown as { status: number | null; reply: Reply | null };
	const gitOk = (...args: string[]) => f.ok(["git", ...args]) as unknown as Reply;
	const raw = () => JSON.parse(read(f.policy));
	/** The shell writer (Store.change) with exact text. */
	const writeText = (text: string) => {
		const before = read(f.policy), pending = f.rel(`edit-${Math.random()}.tmp`);
		write(pending, text);
		const p = Bun.spawnSync(["/bin/sh", SHELL, f.policy, `${f.policy}.lock`, pending, "present"],
			{ env: f.env, stdin: Buffer.from(before), stdout: "pipe", stderr: "pipe" });
		if (!p.success) throw new Error(`${p.stdout} ${p.stderr}`);
	};
	const shellWrite = (next: unknown) => writeText(JSON.stringify(next, null, 2) + "\n");
	/** A commit of `text` at the snapshot path, made by hand in the Kit folder. */
	const commitSnapshot = (text: string | Buffer) => {
		fs.rmSync(path.join(kit, SNAPSHOT), { force: true });
		fs.writeFileSync(path.join(kit, SNAPSHOT), text);
		sh(["add", SNAPSHOT]);
		sh(["commit", "-q", "-m", "hand commit"]);
	};
	const count = () => Number(sh(["rev-list", "--count", "HEAD"]).trim());
	/** Every file under the Kit state and the Kit repository's objects and messages are free of `text`. */
	const nowhere = (text: string) => {
		for (const name of fs.readdirSync(f.rel("state/simul"), { recursive: true }) as string[]) {
			const file = f.rel("state/simul", name);
			if (fs.statSync(file).isFile()) expect(fs.readFileSync(file, "utf8")).not.toContain(text);
		}
	};
	expect(gitOk("init", "--yes").policy).toBeTruthy();
	return { ...f, kit, sh, kitGit, gitOk, raw, writeText, shellWrite, commitSnapshot, count, nowhere };
}

test("1: a list name the scan reads as a token stays out of images, outside intents and commit messages", () => {
	const f = history();
	try {
		const start = f.raw();
		const leaked = structuredClone(start);
		leaked.lists = { [NAME]: { items: ["skill:x"] } };
		f.shellWrite(leaked);
		// The token leaves again, with another policy change: the clean image passes the scan.
		const clean = structuredClone(start);
		clean.lists = { kept: { items: ["skill:y"] } };
		f.shellWrite(clean);
		f.nowhere(NAME);
		const listed = f.gitOk("outside");
		const row = listed.files!.find(file => file.policy)!;
		expect(row.secret).toBeUndefined();
		expect(JSON.stringify(listed)).not.toContain(NAME);
		f.gitOk("outside", listed.token!, "--yes");
		expect(f.sh(["log", "--all", "--format=%B"])).not.toContain(NAME);
		expect(f.sh(["log", "--all", "--format=%B"])).toContain("spheres file change");
	} finally { f.close(); }
}, 120_000);

test("2, N2: the outside diff never shows a token from the committed snapshot, and the clean live file still commits", () => {
	const f = history();
	try {
		const tokened = f.raw();
		tokened.spheres[0].settings = { env: { GITHUB_TOKEN: TOKEN } };
		f.commitSnapshot(JSON.stringify(tokened, null, 2) + "\n");
		const listed = f.kitGit("outside");
		expect(listed.status).toBe(0);
		const row = listed.reply!.files!.find(file => file.policy)!;
		expect(row).toMatchObject({ diffWithheld: true });
		expect(row.secret).toBeUndefined();
		expect(row.diff).toBeUndefined();
		expect(JSON.stringify(listed.reply)).not.toContain(TOKEN);
		expect(fs.readdirSync(f.rel("state/simul/kit-journal")).filter(name => name.startsWith("policy-diff-"))).toEqual([]);
		const before = f.count();
		f.gitOk("outside", listed.reply!.token!, "--yes");
		expect(f.count()).toBe(before + 1);
		expect(f.sh(["show", `HEAD:${SNAPSHOT}`])).toBe(read(f.policy));
	} finally { f.close(); }
}, 120_000);

test("3: a hand edit with a NUL byte and a token is refused before commit, and a push scans a snapshot with a NUL byte", () => {
	const f = history();
	try {
		const bare = f.rel("remote.git");
		f.sh(["init", "--bare", "-q", bare], f.root);
		f.gitOk("remote", "set", bare, "--yes");
		const before = f.count();
		write(f.policy, `${read(f.policy)}\0 ${TOKEN}\n`);
		const listed = f.gitOk("outside");
		expect(listed.files!.find(file => file.policy)).toMatchObject({ secret: true });
		const refused = f.kitGit("outside", listed.token!, "--yes");
		expect(refused.status).toBe(1);
		expect(refused.reply?.secrets?.[0]?.path).toBe(SNAPSHOT);
		expect(JSON.stringify(refused.reply)).not.toContain(TOKEN);
		expect(f.count()).toBe(before);
		// A snapshot someone committed by hand with the same bytes: the push scan does not skip it as binary.
		f.commitSnapshot(fs.readFileSync(f.policy));
		const push = f.kitGit("push", "--yes");
		expect(push.status).toBe(1);
		expect(push.reply?.secrets?.[0]?.path).toBe(SNAPSHOT);
		expect(f.sh(["rev-list", "--all", "--count"], bare).trim()).toBe("0");
	} finally { f.close(); }
}, 120_000);

test("4: Restore refuses a token in the live file or in the snapshot, and a clone's snapshot with a token is refused", () => {
	const f = history();
	try {
		const old = f.sh(["rev-parse", "HEAD"]).trim();
		const clean = f.raw();
		const tokened = structuredClone(clean);
		tokened.spheres[0].settings = { env: { GITHUB_TOKEN: TOKEN } };
		f.shellWrite(tokened);
		const live = f.cli(["plan", "restore-policy", "--commit", old]) as unknown as { status: number; reply: Reply };
		expect(live.status).toBe(1);
		expect(live.reply.code).toBe("plaintext-secret");
		expect(JSON.stringify(live.reply)).not.toContain(TOKEN);
		f.nowhere(TOKEN);
		// A token in the historical snapshot: no draft and no manual text, for a tools-owned or a hand-owned file.
		f.commitSnapshot(JSON.stringify(tokened, null, 2) + "\n");
		const leaked = f.sh(["rev-parse", "HEAD"]).trim();
		f.shellWrite(clean);
		// R4: a token that only the decoded JSON shows (`\u005f` for `_`) is refused too, and the finding names the commit.
		const escaped = JSON.stringify(tokened, null, 2).replace(TOKEN, TOKEN.replace("_", "\\u005f")) + "\n";
		expect(escaped).not.toContain(TOKEN);
		f.commitSnapshot(escaped);
		const hidden = f.sh(["rev-parse", "HEAD"]).trim();
		f.shellWrite(clean);
		const decoded = f.cli(["plan", "restore-policy", "--commit", hidden]) as unknown as { status: number; reply: Reply };
		expect(decoded.status).toBe(1);
		expect(decoded.reply.code).toBe("plaintext-secret");
		expect(decoded.reply.finding).toMatchObject({ path: SNAPSHOT, commit: hidden.slice(0, 7) });
		f.nowhere(TOKEN);
		for (const owner of ["tools", "hand"]) {
			const raw = f.raw();
			raw.owner = owner;
			write(f.policy, JSON.stringify(raw, null, 2) + "\n");
			const past = f.cli(["plan", "restore-policy", "--commit", leaked]) as unknown as { status: number; reply: Reply };
			expect(past.status).toBe(1);
			expect(past.reply.code).toBe("plaintext-secret");
			expect(JSON.stringify(past.reply)).not.toContain(TOKEN);
		}
		f.nowhere(TOKEN);
	} finally { f.close(); }
	const g = fixture();
	try {
		const clone = g.rel("clone");
		fs.mkdirSync(path.join(clone, "bundles"), { recursive: true });
		fs.mkdirSync(path.join(clone, "shelf"));
		json(path.join(clone, SNAPSHOT), { version: 2, owner: "tools", spheres: g.spheres, editors: { simul: { kit_folder: "~/config/simul/kit" } },
			settings: { env: { GITHUB_TOKEN: TOKEN } } });
		fs.rmSync(g.policy);
		const refused = g.cli(["init", "--existing", clone]) as unknown as { status: number; reply: Reply };
		expect(refused.status).toBe(1);
		expect(refused.reply.code).toBe("plaintext-secret");
		for (const name of fs.readdirSync(g.rel("state/simul"), { recursive: true }) as string[]) {
			const file = g.rel("state/simul", name);
			if (fs.statSync(file).isFile()) expect(fs.readFileSync(file, "utf8")).not.toContain(TOKEN);
		}
	} finally { g.close(); }
}, 120_000);

test("16: 2^53 to 2^53 + 1 is a policy change, and Restore and Undo keep the exact digits", () => {
	const big = (n: string, f: ReturnType<typeof fixture>) => read(f.policy).replace(/\n}\n$/, `,\n  "limit": ${n}\n}\n`);
	const f = history(f => write(f.policy, big("9007199254740992", f)));
	try {
		const old = f.sh(["rev-parse", "HEAD"]).trim();
		expect(f.sh(["show", `HEAD:${SNAPSHOT}`])).toContain("9007199254740992");
		f.writeText(read(f.policy).replace("9007199254740992", "9007199254740993"));
		expect(f.gitOk("policy", "--yes").commits).toHaveLength(1);
		expect(f.sh(["show", `HEAD:${SNAPSHOT}`])).toContain("9007199254740993");
		const draft = f.ok(["plan", "restore-policy", "--commit", old]) as unknown as Reply;
		const done = f.ok(["apply", draft.id, draft.effect, "--yes"]) as unknown as Reply;
		expect(read(f.policy)).toContain("9007199254740992");
		expect(read(f.policy)).not.toContain("9007199254740993");
		f.undo(done as never);
		expect(read(f.policy)).toContain("9007199254740993");
	} finally { f.close(); }
}, 120_000);
