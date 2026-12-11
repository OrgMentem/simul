import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, write } from "./kit-engine-fixture";

type Git = { state: string; commit?: string; reason?: string; secrets?: { path: string; line: number; category: string; commit?: string }[]; notices?: string[] };
type Reply = { id: string; effect: string; refused?: string; code?: string; git?: Git; secrets?: Git["secrets"]; push?: { reason: string; detail: string };
	token?: string; files?: { path: string; change: string; kit?: string }[]; pending?: { id: string }[]; settled?: string[]; ahead?: number; committed?: boolean };

// A recognisable fixture token; it must never appear in a reply.
const TOKEN = `ghp_${"Fx7kQ2".repeat(6)}`;
const ITEM = "bundles/new/skills/item/SKILL.md";
const body = Array.from({ length: 20 }, (_, i) => `Body line ${i + 1}`);
const text = (lines = body, description = "A short description") => `---\nname: item\ndescription: ${description}\n---\n${lines.join("\n")}\n`;

function repo() {
	const f = fixture();
	for (const key of Object.keys(f.env)) if (key.startsWith("GIT_")) delete f.env[key];
	Object.assign(f.env, { GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: f.rel(".gitconfig") });
	write(f.rel(".gitconfig"), "[user]\n\tname = Kit Test\n\temail = kit@example.invalid\n[init]\n\tdefaultBranch = main\n");
	const kit = f.rel("config/simul/kit"), file = path.join(kit, ITEM);
	const setup = f.plan({ op: "setup-folder" });
	f.ok(["apply", setup.id, setup.effect, "--yes"]);
	write(file, text());
	const sh = (args: string[], cwd = kit) => {
		const p = Bun.spawnSync(["git", ...args], { cwd, env: f.env, stdout: "pipe", stderr: "pipe" });
		if (!p.success) throw new Error(`git ${args.join(" ")}: ${p.stderr.toString()}`);
		return p.stdout.toString();
	};
	const kitGit = (...args: string[]) => f.cli(["git", ...args]);
	const ok = (...args: string[]) => f.ok(["git", ...args]) as unknown as Reply;
	expect(ok("init", "--yes").committed).toBe(true);
	const outside = ok("outside");
	expect(outside.files).toContainEqual({ path: ITEM, change: "added" });
	ok("outside", outside.token!, "--yes");
	const edit = (description: string) => {
		const draft = f.plan({ op: "edit", path: file, fields: { description } });
		return f.ok(["apply", draft.id, draft.effect, "--yes"]) as unknown as Reply;
	};
	const count = () => Number(sh(["rev-list", "--count", "HEAD"]).trim());
	const journalsWithoutToken = () => {
		const dir = f.rel("state/simul/kit-journal");
		for (const name of fs.readdirSync(dir)) if (name.endsWith(".json")) expect(fs.readFileSync(path.join(dir, name), "utf8")).not.toContain(TOKEN);
	};
	return { ...f, kit, file, sh, kitGit, gitOk: ok, edit, count, journalsWithoutToken };
}

test("an Apply commits only Kit's change and keeps staged and unstaged changes in the same file", () => {
	const f = repo();
	try {
		const staged = body.with(9, "Staged line"), both = staged.with(17, "Unstaged line");
		write(f.file, text(staged));
		f.sh(["add", ITEM]);
		write(f.file, text(both));
		const head = f.sh(["rev-parse", "HEAD"]).trim();
		const done = f.edit("Kit value");
		expect(done.git?.state).toBe("committed");
		expect(f.sh(["rev-parse", "HEAD^"]).trim()).toBe(head);
		const applied = fs.readFileSync(f.file, "utf8");
		expect(applied).toContain("Kit value");
		expect(applied).toContain("Staged line");
		expect(applied).toContain("Unstaged line");
		const withoutUnstaged = applied.replace("Unstaged line", "Body line 18");
		expect(f.sh(["show", `HEAD:${ITEM}`])).toBe(withoutUnstaged.replace("Staged line", "Body line 10"));
		expect(f.sh(["show", `:${ITEM}`])).toBe(withoutUnstaged);
		const cached = f.sh(["diff", "--cached", "--", ITEM]), unstaged = f.sh(["diff", "--", ITEM]);
		expect(cached).toContain("+Staged line");
		expect(cached).not.toContain("Kit value");
		expect(unstaged).toContain("+Unstaged line");
		expect(unstaged).not.toContain("Staged line");
		expect(f.sh(["log", "-1", "--format=%s"])).toStartWith("Kit: edit");
	} finally { f.close(); }
});

test("a failed commit leaves the Apply applied, not committed, and a retry commits without applying again", () => {
	const f = repo();
	try {
		f.sh(["config", "user.name", ""]);
		const before = f.count();
		const done = f.edit("Retried value");
		expect(done.git?.state).toBe("not-committed");
		expect(done.git?.reason).toBeTruthy();
		expect(f.count()).toBe(before);
		const applied = fs.readFileSync(f.file, "utf8");
		expect(applied).toContain("Retried value");
		expect(f.gitOk("status").pending?.map(row => row.id)).toEqual([done.id]);
		const again = f.kitGit("retry", done.id, "--yes");
		expect(again.status).toBe(1);
		// A later edit by the user does not reach the retried commit.
		write(f.file, applied.replace("Body line 5", "Later line"));
		f.sh(["config", "--unset", "user.name"]);
		const retried = f.gitOk("retry", done.id, "--yes");
		expect(retried.git?.state).toBe("committed");
		expect(f.count()).toBe(before + 1);
		expect(f.sh(["show", `HEAD:${ITEM}`])).toBe(applied);
		expect(f.gitOk("status").pending).toEqual([]);
		expect(f.kitGit("retry", done.id, "--yes").reply?.refused).toMatch(/no commit to retry/);
	} finally { f.close(); }
});

test("Undo after Done is a new commit", () => {
	const f = repo();
	try {
		const before = f.count(), original = f.sh(["show", `HEAD:${ITEM}`]);
		const done = f.edit("Undone value");
		expect(done.git?.state).toBe("committed");
		const undone = f.undo(done as never) as unknown as Reply;
		expect(undone.git?.state).toBe("committed");
		expect(f.count()).toBe(before + 2);
		expect(f.sh(["rev-parse", "HEAD^"]).trim()).toBe(done.git!.commit!);
		expect(f.sh(["show", `HEAD:${ITEM}`])).toBe(original);
		expect(f.sh(["log", "-1", "--format=%s"])).toStartWith("Kit: undo edit");
	} finally { f.close(); }
});

// Slice 8 refuses an item write that carries a plaintext value before anything is journaled.
test.skipIf(!fs.existsSync(path.join(import.meta.dir, "../src/kit/secrets.ts")))("an item edit with a plaintext token is refused before it reaches a journal", () => {
	const f = repo();
	try {
		const before = f.count();
		const refused = f.cli(["plan", "-"], { op: "edit", path: f.file, fields: { description: `token ${TOKEN}` } });
		expect(refused.status).toBe(1);
		expect((refused.reply as unknown as Reply).code).toBe("plaintext-secret");
		expect(JSON.stringify(refused.reply)).not.toContain(TOKEN);
		expect(f.count()).toBe(before);
		f.journalsWithoutToken();
	} finally { f.close(); }
});

test("a token written outside Kit blocks an Undo commit, an outside commit and a push, and never appears in a reply", () => {
	const f = repo();
	try {
		const bare = f.rel("remote.git"), notes = path.join(path.dirname(ITEM), "notes.md");
		f.sh(["init", "--bare", "-q", bare], f.root);
		f.gitOk("remote", "set", bare, "--yes");
		// The user saves a token in the item folder; Kit's own writes never carry it.
		write(path.join(f.kit, notes), `Fixture token ${TOKEN}\n`);
		const remove = f.plan({ op: "remove", path: f.file });
		const removed = f.ok(["apply", remove.id, remove.effect, "--yes"]) as unknown as Reply;
		expect(removed.git?.state).toBe("committed");
		const before = f.count();
		// Undo brings the folder back with the token file in it: that commit must not happen.
		const undone = f.undo(remove) as unknown as Reply;
		expect(JSON.stringify(undone)).not.toContain(TOKEN);
		expect(undone.git?.state).toBe("not-committed");
		expect(undone.git?.secrets).toEqual([{ path: notes, line: 1, category: "credential-token" }]);
		expect(fs.existsSync(f.file)).toBe(true);
		expect(f.count()).toBe(before);
		const retry = f.kitGit("retry", undone.id, "--yes");
		expect(retry.status).toBe(1);
		expect(JSON.stringify(retry.reply)).not.toContain(TOKEN);
		expect((retry.reply as unknown as Reply).secrets).toEqual([{ path: notes, line: 1, category: "credential-token" }]);

		const list = f.gitOk("outside");
		expect(list.files).toEqual([{ path: ITEM, change: "added", kit: undone.id }, { path: notes, change: "added", kit: undone.id }]);
		const outside = f.kitGit("outside", list.token!, "--yes");
		expect(outside.status).toBe(1);
		expect(JSON.stringify(outside.reply)).not.toContain(TOKEN);
		expect((outside.reply as unknown as Reply).secrets).toEqual([{ path: notes, line: 1, category: "credential-token" }]);
		expect(f.count()).toBe(before);

		// A commit made outside Kit still cannot leave through Kit's push.
		f.sh(["add", "-A"]);
		f.sh(["commit", "-q", "-m", "Hand commit"]);
		const push = f.kitGit("push", "--yes");
		expect(push.status).toBe(1);
		expect(JSON.stringify(push.reply)).not.toContain(TOKEN);
		expect((push.reply as unknown as Reply).secrets).toEqual([{ path: notes, line: 1, category: "credential-token", commit: f.sh(["rev-parse", "--short=7", "HEAD"]).trim() }]);
		expect(Bun.spawnSync(["git", "--git-dir", bare, "rev-parse", "--verify", "-q", "refs/heads/main"], { env: f.env }).exitCode).not.toBe(0);
		f.journalsWithoutToken();
	} finally { f.close(); }
});

test("push reaches a scratch bare remote, and a rejected push changes nothing local", () => {
	const f = repo();
	try {
		const bare = f.rel("remote.git"), other = f.rel("other");
		f.sh(["init", "--bare", "-q", bare], f.root);
		expect(f.kitGit("push", "--yes").reply?.refused).toMatch(/Set a remote/);
		expect(f.gitOk("remote", "set", bare, "--yes")).toMatchObject({ remote: { name: "origin", url: bare } });
		f.edit("Pushed value");
		const pushed = f.gitOk("push", "--yes") as Reply & { commit: string; branch: string };
		const head = f.sh(["rev-parse", "HEAD"]).trim();
		expect(pushed).toMatchObject({ pushed: true, branch: "main", commit: head });
		expect(f.sh(["--git-dir", bare, "rev-parse", "refs/heads/main"], f.root).trim()).toBe(head);
		expect(f.gitOk("status").ahead).toBe(0);

		f.sh(["clone", "-q", bare, other], f.root);
		write(path.join(other, "notes.md"), "From another host\n");
		f.sh(["add", "notes.md"], other);
		f.sh(["commit", "-q", "-m", "Other host"], other);
		f.sh(["push", "-q", "origin", "main"], other);
		const remote = f.sh(["--git-dir", bare, "rev-parse", "refs/heads/main"], f.root).trim();
		f.sh(["fetch", "-q", "origin"]);
		f.edit("Diverged value");
		const local = f.sh(["rev-parse", "HEAD"]).trim(), tracking = f.sh(["rev-parse", "refs/remotes/origin/main"]).trim();
		const config = fs.readFileSync(path.join(f.kit, ".git/config"), "utf8");
		const rejected = f.kitGit("push", "--yes");
		expect(rejected.status).toBe(1);
		expect((rejected.reply as unknown as Reply).push?.reason).toBe("non-fast-forward");
		expect(rejected.reply?.refused).toMatch(/non-fast-forward/);
		expect(f.sh(["rev-parse", "HEAD"]).trim()).toBe(local);
		expect(f.sh(["rev-parse", "refs/remotes/origin/main"]).trim()).toBe(tracking);
		expect(fs.readFileSync(path.join(f.kit, ".git/config"), "utf8")).toBe(config);
		expect(f.sh(["--git-dir", bare, "rev-parse", "refs/heads/main"], f.root).trim()).toBe(remote);
	} finally { f.close(); }
});

test("init ignores the Shelf and Kit's scratch files but keeps the SOPS file", () => {
	const f = repo();
	try {
		const ignore = fs.readFileSync(path.join(f.kit, ".gitignore"), "utf8");
		expect(ignore).toContain("/shelf/\n");
		expect(ignore).toContain(".kit-*\n");
		write(path.join(f.kit, "secrets.sops.yaml"), "token: ENC[AES256_GCM,data:abc,iv:def,tag:ghi,type:str]\n");
		write(path.join(f.kit, "shelf/skills/old/SKILL.md"), "---\nname: old\n---\n");
		write(path.join(f.kit, "bundles/new/.kit-write-scratch"), "scratch\n");
		expect(f.gitOk("outside").files).toEqual([{ path: "secrets.sops.yaml", change: "added" }]);
		expect(f.kitGit("init", "--yes").reply?.refused).toMatch(/already has Git/);
	} finally { f.close(); }
});
