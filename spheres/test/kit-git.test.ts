import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, write } from "./kit-engine-fixture";

type Git = { state: string; commit?: string; reason?: string; secrets?: { path: string; line: number; category: string; commit?: string }[]; notices?: string[] };
type Reply = { id: string; effect: string; refused?: string; code?: string; git?: Git; notices?: string[]; secrets?: Git["secrets"]; push?: { reason: string; detail: string };
	token?: string; files?: { path: string; change: string; kit?: string }[]; pending?: { id: string; review?: boolean }[]; settled?: string[]; ahead?: number; committed?: boolean };

// A recognisable fixture token; it must never appear in a reply.
const TOKEN = `ghp_${"Fx7kQ2".repeat(6)}`;
const ITEM = "bundles/new/skills/item/SKILL.md";
const body = Array.from({ length: 20 }, (_, i) => `Body line ${i + 1}`);
const text = (lines = body, description = "A short description") => `---\nname: item\ndescription: ${description}\n---\n${lines.join("\n")}\n`;

function repo(start = true) {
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
	if (start) {
		expect(ok("init", "--yes").committed).toBe(true);
		const outside = ok("outside");
		expect(outside.files).toContainEqual({ path: ITEM, change: "added" });
		ok("outside", outside.token!, "--yes");
	}
	const edit = (description: string) => {
		const draft = f.plan({ op: "edit", path: file, fields: { description } });
		return f.ok(["apply", draft.id, draft.effect, "--yes"]) as unknown as Reply;
	};
	const count = () => Number(sh(["rev-list", "--count", "HEAD"]).trim());
	// No journal, snapshot image or temporary object under Kit's state holds the token in plain text.
	const journalsWithoutToken = () => {
		const dir = f.rel("state/simul");
		for (const name of fs.readdirSync(dir, { recursive: true }) as string[]) {
			const file = path.join(dir, name);
			if (fs.statSync(file).isFile()) expect(fs.readFileSync(file, "utf8")).not.toContain(TOKEN);
		}
	};
	// Whether the Kit folder's own object store holds these bytes.
	const stored = (bytes: string) => {
		const oid = Bun.spawnSync(["git", "hash-object", "--stdin"], { cwd: kit, env: f.env, stdin: Buffer.from(bytes), stdout: "pipe" }).stdout.toString().trim();
		return Bun.spawnSync(["git", "cat-file", "-e", oid], { cwd: kit, env: f.env }).exitCode === 0;
	};
	const journal = (id: string) => f.rel(`state/simul/kit-journal/${id}.json`);
	const hostKey = () => {
		const made = Bun.spawnSync(["age-keygen", "-o", f.rel("state/simul/kit-age.txt")], { stderr: "pipe" });
		if (!made.success) throw new Error("age-keygen failed");
	};
	return { ...f, kit, file, sh, kitGit, gitOk: ok, edit, count, journalsWithoutToken, stored, journal, hostKey };
}

const ENGINE = path.join(import.meta.dir, "../src/kit/engine/cli.ts"), SCANNER = path.join(import.meta.dir, "../src/kit/scan.ts");
/** Apply `draft` where the checkpoint `point` runs `hook` (JavaScript) instead of a stop, and Kit goes on: an editor's
 * save at exactly that boundary. */
function applyWith(f: ReturnType<typeof repo>, draft: { id: string; effect: string }, point: string, hook: string) {
	const code = `import * as fs from "node:fs"; const kill = process.kill.bind(process); let fired = false;
		process.kill = (pid, signal) => { if (pid === process.pid && signal === "SIGKILL") { if (!fired) { fired = true; eval(process.env.HOOK); } return true; } return kill(pid, signal); };
		const {kitWriteCli} = await import(${JSON.stringify(ENGINE)}); const {scanKit,projectKit} = await import(${JSON.stringify(SCANNER)});
		process.exit(kitWriteCli(process.argv.slice(1), scanKit, (scan,dir,planned,files,forecast)=>projectKit(scan,dir,planned,undefined,forecast==="init")));`;
	const p = Bun.spawnSync([process.execPath, "-e", code, "--", "apply", draft.id, draft.effect, "--yes"],
		{ env: { ...f.env, SIMUL_KIT_TEST_CRASH: point, HOOK: hook, FILE: f.file }, stdout: "pipe", stderr: "pipe" });
	if (p.exitCode !== 0) throw new Error(`${p.stdout} ${p.stderr}`);
	return JSON.parse(p.stdout.toString()) as Reply;
}

/** Run `body` with a `git` on PATH that first runs `script` (shell, in the Kit folder) when Kit updates a ref. */
function beforeRefUpdate<T>(f: ReturnType<typeof repo>, script: string, body: () => T): T {
	const bin = f.rel("git-hook"), wrapper = path.join(bin, "git"), real = Bun.which("git")!, saved = f.env.PATH;
	write(wrapper, `#!/bin/sh\ncase " $* " in *" update-ref "*)\n${script.replaceAll("GIT", `'${real}'`)}\n;; esac\nexec '${real}' "$@"\n`);
	fs.chmodSync(wrapper, 0o755);
	f.env.PATH = `${bin}:${saved}`;
	try { return body(); } finally { f.env.PATH = saved; }
}

for (const [when, point] of [["before Kit's write", "intent:0"], ["after Kit's write", "effect:0"]])
test(`a body edit saved during an Apply, ${when}, stays out of its commit and in the file`, () => {
	const f = repo();
	try {
		const draft = f.plan({ op: "edit", path: f.file, fields: { description: "Kit value" } });
		const done = applyWith(f, draft, point, `fs.writeFileSync(process.env.FILE, fs.readFileSync(process.env.FILE, "utf8").replace("Body line 12", "Editor line"))`);
		expect(done.git?.state).toBe("committed");
		const live = fs.readFileSync(f.file, "utf8");
		expect(live).toContain("Kit value");
		expect(live).toContain("Editor line");
		const committed = live.replace("Editor line", "Body line 12");
		expect(f.sh(["show", `HEAD:${ITEM}`])).toBe(committed);
		expect(f.sh(["show", `:${ITEM}`])).toBe(committed);
		expect(f.gitOk("outside").files).toEqual([{ path: ITEM, change: "changed" }]);
	} finally { f.close(); }
});

test("a switch to another branch just before the ref update never moves that branch or its staging area", () => {
	const f = repo();
	try {
		const old = f.sh(["rev-parse", "main"]).trim();
		const done = beforeRefUpdate(f, "GIT switch -q -c other", () => f.edit("Kit value"));
		expect(done.git?.state).toBe("committed");
		expect(done.git?.notices?.join(" ")).toMatch(/no longer on main/);
		expect(f.sh(["symbolic-ref", "HEAD"]).trim()).toBe("refs/heads/other");
		expect(f.sh(["rev-parse", "other"]).trim()).toBe(old);
		expect(f.sh(["rev-parse", "main"]).trim()).toBe(done.git!.commit!);
		expect(f.sh(["rev-parse", "main^"]).trim()).toBe(old);
		expect(f.sh(["diff", "--cached", "--name-only"])).toBe("");
		expect(fs.readFileSync(f.file, "utf8")).toContain("Kit value");
	} finally { f.close(); }
});

test("a policy commit stays on the reviewed branch and leaves the other branch's snapshot and index alone", () => {
	const f = repo();
	try {
		const snapshot = "policy/spheres.json", old = f.sh(["rev-parse", "main"]).trim();
		const previous = f.sh(["show", `main:${snapshot}`]);
		fs.appendFileSync(f.policy, "\n");
		const outside = f.gitOk("outside");
		const done = beforeRefUpdate(f, `GIT switch -q -c other && rm ${snapshot} && echo editor > ${snapshot}`,
			() => f.gitOk("outside", outside.token!, "--yes"));
		expect(f.sh(["rev-parse", "--abbrev-ref", "HEAD"]).trim()).toBe("other");
		expect(f.sh(["rev-parse", "other"]).trim()).toBe(old);
		expect(f.sh(["rev-parse", "main^"]).trim()).toBe(old);
		expect(f.sh(["show", `main:${snapshot}`])).toBe(`${previous}\n`);
		expect(f.sh(["show", `:${snapshot}`])).toBe(previous);
		expect(fs.readFileSync(path.join(f.kit, snapshot), "utf8")).toBe("editor\n");
		expect(done.files).toContainEqual(expect.objectContaining({ path: snapshot }));
		expect(done.notices?.join(" ")).toContain("no longer on main");
		expect(f.kitGit("policy", "--yes").reply?.refused).toContain("no longer on main");
		expect(fs.readFileSync(path.join(f.kit, snapshot), "utf8")).toBe("editor\n");
		expect(f.sh(["show", `:${snapshot}`])).toBe(previous);
	} finally { f.close(); }
});

test("a staging area that Kit cannot repair twice is repaired by the next retry, without another commit", () => {
	const f = repo();
	try {
		const before = f.count(), index = path.join(f.kit, ".git/index");
		// From the ref update on, the index is a link to itself: Kit cannot copy it.
		const done = beforeRefUpdate(f, "mv .git/index .git/index.saved && ln -s index .git/index", () => f.edit("Kit value"));
		expect(done.git?.state).toBe("not-committed");
		const commit = f.sh(["rev-parse", "HEAD"]).trim();
		expect(f.count()).toBe(before + 1);
		expect(f.kitGit("retry", done.id, "--yes").status).toBe(1);
		fs.rmSync(index);
		fs.renameSync(`${index}.saved`, index);
		expect(f.sh(["diff", "--cached", "--name-only"]).trim()).toBe(ITEM);
		expect(f.gitOk("retry", done.id, "--yes").git).toMatchObject({ state: "committed", commit });
		expect(f.sh(["diff", "--cached", "--name-only"])).toBe("");
		expect(f.count()).toBe(before + 1);
	} finally { f.close(); }
});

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
		// A retry in a later process needs the sealed images, so this host has a Kit key.
		f.hostKey();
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
test("an item edit with a plaintext token is refused before it reaches a journal", () => {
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

// With a host key, Kit seals its snapshot images and a retry still finds the secret. Without one, an image with a
// secret stays in the Apply's process only, so a later retry has no record and refuses.
for (const sealed of Bun.which("age-keygen") ? [true, false] : [false])
test(`a token written outside Kit blocks an Undo commit, an outside commit and a push, and never appears in a reply (${sealed ? "sealed" : "no key"})`, () => {
	const f = repo();
	try {
		if (sealed) f.hostKey();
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
		if (sealed) expect((retry.reply as unknown as Reply).secrets).toEqual([{ path: notes, line: 1, category: "credential-token" }]);
		else expect(retry.reply?.refused).toMatch(/no longer has its record/);

		const list = f.gitOk("outside");
		expect(list.files).toEqual([{ path: ITEM, change: "added", kit: undone.id }, { path: notes, change: "added", kit: undone.id }]);
		const outside = f.kitGit("outside", list.token!, "--yes");
		expect(outside.status).toBe(1);
		expect(JSON.stringify(outside.reply)).not.toContain(TOKEN);
		expect((outside.reply as unknown as Reply).secrets).toEqual([{ path: notes, line: 1, category: "credential-token" }]);
		expect(f.count()).toBe(before);
		// Neither the Undo's recorded files nor the refused outside commit put the token in Git's object store.
		expect(f.stored(`Fixture token ${TOKEN}\n`)).toBe(false);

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

test("another remote URL has nothing pushed yet and keeps the branch's upstream", () => {
	const f = repo();
	try {
		const first = f.rel("first.git"), second = f.rel("second.git");
		for (const bare of [first, second]) f.sh(["init", "--bare", "-q", bare], f.root);
		f.gitOk("remote", "set", first, "--yes");
		f.gitOk("push", "--yes");
		f.gitOk("remote", "set", first, "--yes");
		expect(f.gitOk("status").ahead).toBe(0);
		f.gitOk("remote", "set", second, "--yes");
		expect(f.gitOk("status").ahead).toBe(f.count());
		expect(f.sh(["config", "branch.main.merge"]).trim()).toBe("refs/heads/main");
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

test("init leaves a linked .gitignore alone and does not commit one with a token in it", () => {
	const f = repo(false);
	try {
		const target = f.rel("elsewhere-ignore");
		write(target, "*.log\n");
		fs.symlinkSync(target, path.join(f.kit, ".gitignore"));
		const linked = f.gitOk("init", "--yes") as Reply & { reason?: string };
		expect(linked.committed).toBe(false);
		expect(linked.reason).toMatch(/link to another file/);
		expect(fs.readFileSync(target, "utf8")).toBe("*.log\n");
		expect(fs.lstatSync(path.join(f.kit, ".gitignore")).isSymbolicLink()).toBe(true);
	} finally { f.close(); }
	const g = repo(false);
	try {
		write(path.join(g.kit, ".gitignore"), `# old login ${TOKEN}\n*.yaml\n`);
		const init = g.gitOk("init", "--yes");
		expect(JSON.stringify(init)).not.toContain(TOKEN);
		expect(init.committed).toBe(false);
		expect(init.secrets).toEqual([{ path: ".gitignore", line: 1, category: "credential-token" }]);
		expect(g.stored(fs.readFileSync(path.join(g.kit, ".gitignore"), "utf8"))).toBe(false);
		// An earlier `*.yaml` rule does not keep the SOPS store out of the history.
		write(path.join(g.kit, "secrets.sops.yaml"), "token: ENC[AES256_GCM,data:abc,iv:def,tag:ghi,type:str]\n");
		expect(g.gitOk("outside").files).toContainEqual({ path: "secrets.sops.yaml", change: "added" });
	} finally { g.close(); }
});

test("a retry finishes a commit Kit published before it stopped, on the branch it reviewed", () => {
	const f = repo();
	try {
		const done = f.edit("Published value");
		const commit = done.git!.commit!, before = f.count();
		const j = JSON.parse(fs.readFileSync(f.journal(done.id), "utf8"));
		const [mode, , oid] = f.sh(["ls-tree", "HEAD", "--", ITEM]).split(/\s+/);
		j.git = { ...j.git, state: "not-committed", commit: undefined,
			publishing: { ref: "refs/heads/main", old: f.sh(["rev-parse", "HEAD^"]).trim(), commit, changes: [{ path: ITEM, to: { mode, oid } }] } };
		fs.writeFileSync(f.journal(done.id), JSON.stringify(j));
		f.sh(["checkout", "-q", "-b", "other"]);
		f.sh(["commit", "-q", "--allow-empty", "-m", "Other branch"]);
		const retried = f.gitOk("retry", done.id, "--yes");
		expect(retried.git).toMatchObject({ state: "committed", commit });
		expect(retried.git?.notices?.join(" ")).toMatch(/no longer on main/);
		expect(f.count()).toBe(before + 1);
		expect(f.sh(["rev-parse", "main"]).trim()).toBe(commit);
	} finally { f.close(); }
});

test("a retry without a recorded baseline refuses instead of committing outside work", () => {
	const f = repo();
	try {
		f.sh(["config", "user.name", ""]);
		const done = f.edit("No baseline");
		expect(done.git?.state).toBe("not-committed");
		const j = JSON.parse(fs.readFileSync(f.journal(done.id), "utf8"));
		delete j.git.before;
		fs.writeFileSync(f.journal(done.id), JSON.stringify(j));
		f.sh(["config", "--unset", "user.name"]);
		const before = f.count();
		const retry = f.kitGit("retry", done.id, "--yes");
		expect(retry.status).toBe(1);
		expect(retry.reply?.refused).toMatch(/no record of these files before Apply/);
		expect(f.count()).toBe(before);
	} finally { f.close(); }
});

test("an outside commit keeps a staged version that differs from the working tree", () => {
	const f = repo();
	try {
		write(f.file, text(body.with(9, "Staged line")));
		f.sh(["add", ITEM]);
		write(f.file, text(body.with(9, "Working line")));
		const list = f.gitOk("outside");
		const done = f.gitOk("outside", list.token!, "--yes") as Reply & { notices?: string[] };
		expect(f.sh(["show", `HEAD:${ITEM}`])).toContain("Working line");
		expect(f.sh(["show", `:${ITEM}`])).toContain("Staged line");
		expect(done.notices?.join(" ")).toMatch(/staged change was kept/);
	} finally { f.close(); }
});

test("push scans what the new destination lacks, even when old tracking refs have it", () => {
	const f = repo();
	try {
		const old = f.rel("old.git"), fresh = f.rel("fresh.git");
		f.sh(["init", "--bare", "-q", old], f.root);
		f.sh(["init", "--bare", "-q", fresh], f.root);
		f.gitOk("remote", "set", old, "--yes");
		write(path.join(f.kit, "notes.md"), `Fixture token ${TOKEN}\n`);
		f.sh(["add", "notes.md"]);
		f.sh(["commit", "-q", "-m", "Hand commit"]);
		f.sh(["push", "-q", "origin", "main"]);
		f.gitOk("remote", "set", fresh, "--yes");
		const push = f.kitGit("push", "--yes");
		expect(push.status).toBe(1);
		expect(JSON.stringify(push.reply)).not.toContain(TOKEN);
		expect((push.reply as unknown as Reply).secrets?.[0]).toMatchObject({ path: "notes.md", line: 1 });
		expect(Bun.spawnSync(["git", "--git-dir", fresh, "rev-parse", "--verify", "-q", "refs/heads/main"], { env: f.env }).exitCode).not.toBe(0);
	} finally { f.close(); }
});

test("remote set refuses a URL with a password or token and never stores or echoes it", () => {
	const f = repo();
	try {
		for (const url of ["https://kit:hunter2pass@example.org/kit.git", `https://${TOKEN}@github.com/me/kit.git`, "ssh://kit:hunter2pass@example.org/kit.git"]) {
			const refused = f.kitGit("remote", "set", url, "--yes");
			expect(refused.status).toBe(1);
			expect(refused.reply?.refused).toMatch(/credential helper/);
			expect(JSON.stringify(refused.reply)).not.toContain("hunter2pass");
			expect(JSON.stringify(refused.reply)).not.toContain(TOKEN);
		}
		const config = fs.readFileSync(path.join(f.kit, ".git/config"), "utf8");
		expect(config).not.toContain("hunter2pass");
		expect(config).not.toContain(TOKEN);
		expect(f.gitOk("remote", "set", "ssh://git@example.org/me/kit.git", "--yes")).toMatchObject({ remote: { name: "origin" } });
		expect(f.sh(["remote", "get-url", "origin"]).trim()).toBe("ssh://git@example.org/me/kit.git");
	} finally { f.close(); }
});

test("remote set refuses an incomplete remote, an explicit transport and a credential behind one, and keeps the old remote", () => {
	const f = repo();
	try {
		f.gitOk("remote", "set", "ssh://git@example.org/me/kit.git", "--yes");
		for (const url of ["https://", "https://example.org", "https://example.org/", "file://", "example.org:", "kit", "./",
			"ext::sh -c touch% /tmp/x", "https::https://example.org/me/kit.git", "https::https://kit:hunter2pass@example.org/kit.git"]) {
			const refused = f.kitGit("remote", "set", url, "--yes");
			expect(refused.status).toBe(1);
			expect(JSON.stringify(refused.reply)).not.toContain("hunter2pass");
		}
		expect(f.kitGit("remote", "set", "https::https://kit:hunter2pass@example.org/kit.git", "--yes").reply?.refused).toMatch(/credential helper/);
		expect(f.sh(["remote", "get-url", "origin"]).trim()).toBe("ssh://git@example.org/me/kit.git");
		for (const url of ["git@example.org:me/kit.git", "file:///srv/kit.git", "/srv/kit.git", "../kit.git", "https://example.org:8443/me/kit.git"]) {
			expect(f.gitOk("remote", "set", url, "--yes")).toMatchObject({ remote: { name: "origin", url } });
		}
	} finally { f.close(); }
});

test("a crash after the last effect leaves the Apply applied, not committed, and never commits a later edit", () => {
	const f = repo();
	try {
		const before = f.count();
		const draft = f.plan({ op: "edit", path: f.file, fields: { description: "Crashed value" } });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "effect:0").crash).toBeTruthy();
		write(f.file, fs.readFileSync(f.file, "utf8").replace("Body line 3", "Editor line"));
		const done = f.ok(["recover", draft.id, "finish", "--yes"]) as unknown as Reply;
		expect(done.git?.state).toBe("not-committed");
		expect(done.git?.reason).toMatch(/after Apply; use Commit outside changes/);
		expect(f.count()).toBe(before);
		expect(f.sh(["show", `HEAD:${ITEM}`])).not.toContain("Editor line");
	} finally { f.close(); }
});

test("an outside review on one branch does not commit on another branch at the same commit", () => {
	const f = repo();
	try {
		write(path.join(f.kit, "notes.md"), "Plain notes\n");
		const list = f.gitOk("outside");
		f.sh(["checkout", "-q", "-b", "other"]);
		const refused = f.kitGit("outside", list.token!, "--yes");
		expect(refused.status).toBe(1);
		expect(refused.reply?.refused).toMatch(/review them again/);
		expect(f.sh(["rev-parse", "main"]).trim()).toBe(f.sh(["rev-parse", "other"]).trim());
	} finally { f.close(); }
});

test("Kit clears its own index lock left by a stopped Kit process, and never another one", () => {
	const f = repo();
	try {
		const lock = path.join(f.kit, ".git/index.lock");
		write(lock, "kit:999999:0b7c6d1e-1111-4222-8333-944455556666\n");
		const done = f.edit("After a stale lock");
		expect(done.git?.state).toBe("committed");
		expect(done.git?.notices).toBeUndefined();
		expect(fs.existsSync(lock)).toBe(false);
		expect(f.sh(["diff", "--cached", "--name-only"])).toBe("");
		write(lock, "written by another Git\n");
		const other = f.edit("Beside a foreign lock");
		expect(other.git?.state).toBe("not-committed");
		expect(other.git?.reason).toMatch(/Another Git command/);
		const commit = f.sh(["rev-parse", "HEAD"]).trim();
		expect(f.sh(["show", `HEAD:${ITEM}`])).toContain("Beside a foreign lock");
		expect(f.kitGit("retry", other.id, "--yes").status).toBe(1);
		expect(fs.readFileSync(lock, "utf8")).toBe("written by another Git\n");
		fs.rmSync(lock);
		expect(f.gitOk("retry", other.id, "--yes").git).toMatchObject({ state: "committed", commit });
		expect(f.sh(["rev-parse", "HEAD"]).trim()).toBe(commit);
		expect(f.sh(["diff", "--cached", "--name-only"])).toBe("");
	} finally { f.close(); }
});

test("push scans against the push URL and refuses a push URL with credentials", () => {
	const f = repo();
	try {
		const old = f.rel("old.git"), fresh = f.rel("fresh.git");
		f.sh(["init", "--bare", "-q", old], f.root);
		f.sh(["init", "--bare", "-q", fresh], f.root);
		f.gitOk("remote", "set", old, "--yes");
		write(path.join(f.kit, "notes.md"), `Fixture token ${TOKEN}\n`);
		f.sh(["add", "notes.md"]);
		f.sh(["commit", "-q", "-m", "Hand commit"]);
		f.sh(["push", "-q", "origin", "main"]);
		// Fetches still come from the old remote, which has the commit; pushes go to the fresh one, which does not.
		f.sh(["config", "remote.origin.pushurl", fresh]);
		const push = f.kitGit("push", "--yes");
		expect(push.status).toBe(1);
		expect((push.reply as unknown as Reply).secrets?.[0]).toMatchObject({ path: "notes.md", line: 1 });
		expect(Bun.spawnSync(["git", "--git-dir", fresh, "rev-parse", "--verify", "-q", "refs/heads/main"], { env: f.env }).exitCode).not.toBe(0);
		f.sh(["config", "remote.origin.pushurl", "https://kit:hunter2pass@example.org/kit.git"]);
		const secret = f.kitGit("push", "--yes");
		expect(secret.status).toBe(1);
		expect(secret.reply?.refused).toMatch(/credential helper/);
		expect(JSON.stringify(secret.reply)).not.toContain("hunter2pass");
	} finally { f.close(); }
});

test("a current MCP secret hit names its field", () => {
	const f = repo();
	try {
		const mcp = "mcp.json";
		write(path.join(f.kit, mcp), JSON.stringify({ mcpServers: { gh: { command: "gh-mcp", env: { GH_TOKEN: TOKEN } } } }, null, 2) + "\n");
		const list = f.gitOk("outside");
		const refused = f.kitGit("outside", list.token!, "--yes");
		expect(refused.status).toBe(1);
		expect(JSON.stringify(refused.reply)).not.toContain(TOKEN);
		expect((refused.reply as unknown as Reply).secrets).toContainEqual(expect.objectContaining({ path: mcp, server: "gh", in: "env", key: "GH_TOKEN" }));
	} finally { f.close(); }
});

test("a secret hit on a line that two MCP fields share names one of them", () => {
	const f = repo();
	try {
		const env = { GH_TOKEN: TOKEN };
		// Either server is a right answer: the hit must name one that holds the token, and the order of the walk is no contract.
		write(path.join(f.kit, "mcp.json"), JSON.stringify({ mcpServers: { one: { command: "gh-mcp", env }, two: { command: "gh-mcp", env } } }) + "\n");
		const refused = f.kitGit("outside", f.gitOk("outside").token!, "--yes");
		expect((refused.reply as unknown as Reply).secrets).toEqual([expect.objectContaining({ path: "mcp.json", line: 1, server: expect.stringMatching(/^(one|two)$/), in: "env", key: "GH_TOKEN" })]);
	} finally { f.close(); }
});

test("init puts the SOPS store exception after an earlier *.yaml rule", () => {
	const f = repo(false);
	try {
		write(path.join(f.kit, ".gitignore"), "!/secrets.sops.yaml\n*.yaml\n");
		expect(f.gitOk("init", "--yes").committed).toBe(true);
		write(path.join(f.kit, "secrets.sops.yaml"), "token: ENC[AES256_GCM,data:abc,iv:def,tag:ghi,type:str]\n");
		expect(f.gitOk("outside").files).toContainEqual({ path: "secrets.sops.yaml", change: "added" });
	} finally { f.close(); }
});

test("without a host key Kit keeps no snapshot image on disk, and clears a temporary store a stopped command left", () => {
	const f = repo();
	try {
		const stale = f.rel("state/simul/kit-journal/git-objects/run-stopped/ab/cdef");
		write(stale, "plaintext candidate\n");
		f.sh(["config", "user.name", ""]);
		const done = f.edit("Kept in memory");
		expect(done.git?.state).toBe("not-committed");
		expect(fs.existsSync(stale)).toBe(false);
		const images = f.rel("state/simul/kit-journal/git-images");
		expect(fs.existsSync(images) ? fs.readdirSync(images) : []).toEqual([]);
		f.sh(["config", "--unset", "user.name"]);
		expect(f.kitGit("retry", done.id, "--yes").reply?.refused).toMatch(/no longer has its record/);
	} finally { f.close(); }
});

test("an Apply that stopped before its steps and finished later is not committed with a later edit", () => {
	const f = repo();
	try {
		const before = f.count();
		const draft = f.plan({ op: "edit", path: f.file, fields: { description: "Stopped value" } });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "pending").crash).toBeTruthy();
		write(f.file, fs.readFileSync(f.file, "utf8").replace("Body line 3", "Editor line"));
		const done = f.ok(["recover", draft.id, "finish", "--yes"]) as unknown as Reply;
		expect(done.git?.state).toBe("not-committed");
		expect(done.git?.reason).toMatch(/stopped and finished later/);
		expect(f.count()).toBe(before);
	} finally { f.close(); }
});

test("a commit moves the checked-out branch, and leaves no Kit lock files", () => {
	const f = repo();
	try {
		write(path.join(f.kit, ".git/kit-lock-stopped"), "kit:999999:0b7c6d1e-1111-4222-8333-944455556666\n");
		const done = f.edit("Checked value");
		expect(done.git?.state).toBe("committed");
		expect(f.sh(["rev-parse", "main"]).trim()).toBe(done.git!.commit!);
		expect(fs.readdirSync(path.join(f.kit, ".git")).filter(name => name.startsWith("kit-lock-") || name === "index.lock")).toEqual([]);
	} finally { f.close(); }
});

test("push refuses when a pushInsteadOf rewrite adds credentials, without echoing them", () => {
	const f = repo();
	try {
		f.gitOk("remote", "set", "https://example.invalid/me/kit.git", "--yes");
		f.sh(["config", "url.https://kit:hunter2pass@example.invalid/.pushInsteadOf", "https://example.invalid/"]);
		const push = f.kitGit("push", "--yes");
		expect(push.status).toBe(1);
		expect(push.reply?.refused).toMatch(/credential helper/);
		expect(JSON.stringify(push.reply)).not.toContain("hunter2pass");
	} finally { f.close(); }
});

test("push never forces: replaced history does not pass as a fast-forward", () => {
	const f = repo();
	try {
		const bare = f.rel("remote.git"), other = f.rel("other");
		f.sh(["init", "--bare", "-q", bare], f.root);
		f.gitOk("remote", "set", bare, "--yes");
		f.gitOk("push", "--yes");
		f.sh(["clone", "-q", bare, other], f.root);
		write(path.join(other, "notes.md"), "From another host\n");
		f.sh(["add", "notes.md"], other);
		f.sh(["commit", "-q", "-m", "Other host"], other);
		f.sh(["push", "-q", "origin", "main"], other);
		const remote = f.sh(["--git-dir", bare, "rev-parse", "refs/heads/main"], f.root).trim();
		f.sh(["fetch", "-q", "origin"]);
		const local = f.edit("Diverged value").git!.commit!;
		// A replacement makes the local commit look like a child of the remote tip.
		f.sh(["replace", "--graft", local, remote]);
		const push = f.kitGit("push", "--yes");
		expect(push.status).toBe(1);
		expect((push.reply as unknown as Reply).push?.reason).toBe("non-fast-forward");
		expect(f.sh(["--git-dir", bare, "rev-parse", "refs/heads/main"], f.root).trim()).toBe(remote);
	} finally { f.close(); }
});

test("Save remote waits for the Kit lock that a push holds, so a push cannot be redirected mid-scan", () => {
	const f = repo();
	try {
		const bare = f.rel("remote.git"), other = f.rel("other.git");
		f.sh(["init", "--bare", "-q", bare], f.root);
		f.gitOk("remote", "set", bare, "--yes");
		// This process holds the journal lock, as a push does while it scans and sends.
		const { dlopen } = require("bun:ffi") as typeof import("bun:ffi");
		const libc = dlopen(process.platform === "darwin" ? "/usr/lib/libSystem.B.dylib" : "libc.so.6", { flock: { args: ["i32", "i32"], returns: "i32" } });
		const fd = fs.openSync(f.rel("state/simul/kit-journal/.lock"), "r+");
		try {
			expect(libc.symbols.flock(fd, 2 | 4)).toBe(0);
			const busy = f.kitGit("remote", "set", other, "--yes");
			expect(busy.status).toBe(1);
			expect(busy.reply?.refused).toMatch(/Another Kit command/);
			expect(f.kitGit("push", "--yes").reply?.refused).toMatch(/Another Kit command/);
		} finally { fs.closeSync(fd); libc.close(); }
		expect(f.sh(["remote", "get-url", "origin"]).trim()).toBe(bare);
	} finally { f.close(); }
});

test("a file over core.bigFileThreshold is committed with its content", () => {
	const f = repo();
	try {
		write(f.rel(".gitconfig"), `${fs.readFileSync(f.rel(".gitconfig"), "utf8")}[core]\n\tbigFileThreshold = 64k\n`);
		const big = "bundles/new/skills/item/data.txt", content = "abcdefg\n".repeat(25_000);
		write(path.join(f.kit, big), content);
		const review = f.gitOk("outside");
		f.gitOk("outside", review.token!, "--yes");
		f.sh(["fsck", "--full"]);
		expect(f.sh(["show", `HEAD:${big}`])).toBe(content);
	} finally { f.close(); }
}, 120_000);

test("Kit's Git calls start no file watcher that the repository's config names", () => {
	const f = repo();
	try {
		const ran = f.rel("ran"), hook = f.rel("watch");
		write(hook, `#!/bin/sh\ntouch '${ran}'\n`);
		fs.chmodSync(hook, 0o755);
		f.sh(["config", "core.fsmonitor", hook]);
		f.gitOk("status");
		f.gitOk("outside");
		expect(fs.existsSync(ran)).toBe(false);
	} finally { f.close(); }
}, 120_000);

/** An Apply that stopped and finished later: Kit has no record of its files after it. */
function stoppedApply(f: ReturnType<typeof repo>) {
	const draft = f.plan({ op: "edit", path: f.file, fields: { description: "Stopped value" } });
	expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "effect:0").crash).toBeTruthy();
	f.ok(["recover", draft.id, "finish", "--yes"]);
	expect(f.gitOk("status").pending).toEqual([expect.objectContaining({ id: draft.id, review: true })]);
	return draft.id;
}

test("Commit outside changes settles a change that Kit could not commit by itself", () => {
	const f = repo();
	try {
		const id = stoppedApply(f);
		expect(f.kitGit("retry", id, "--yes").reply?.refused).toMatch(/use Commit outside changes/);
		const list = f.gitOk("outside");
		expect(f.gitOk("outside", list.token!, "--yes").settled).toEqual([id]);
		expect(f.gitOk("status").pending).toEqual([]);
	} finally { f.close(); }
});

test("a retry settles such a change once someone else has committed its files", () => {
	const f = repo();
	try {
		const id = stoppedApply(f);
		f.sh(["commit", "-am", "by hand"]);
		const before = f.count();
		expect((f.gitOk("retry", id, "--yes") as unknown as Reply).git?.state).toBe("unchanged");
		expect(f.gitOk("status").pending).toEqual([]);
		expect(f.count()).toBe(before);
	} finally { f.close(); }
});

test("Commit outside changes settles a change whose lines an outside commit overlaps", () => {
	const f = repo();
	try {
		f.sh(["config", "user.name", ""]);
		const id = f.edit("Kit value").id;
		f.sh(["config", "--unset", "user.name"]);
		write(f.file, text(body, "Hand value"));
		f.sh(["commit", "-am", "by hand"]);
		write(f.file, text(body, "Second hand value"));
		expect(f.kitGit("retry", id, "--yes").reply?.refused).toMatch(/use Commit outside changes/);
		const list = f.gitOk("outside");
		expect(f.gitOk("outside", list.token!, "--yes").settled).toEqual([id]);
	} finally { f.close(); }
});

test("a change of the spheres file does not settle while HEAD is detached", () => {
	const f = repo();
	try {
		const draft = f.plan({ op: "deny", path: f.file, spheres: ["a"] });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "effect:0").crash).toBeTruthy();
		f.ok(["recover", draft.id, "finish", "--yes"]);
		f.sh(["checkout", "--detach"]);
		expect(f.kitGit("retry", draft.id, "--yes").reply?.refused).toMatch(/use Commit outside changes/);
		expect(f.gitOk("status").pending?.map(row => row.id)).toEqual([draft.id]);
	} finally { f.close(); }
});

test("an outside commit of another file does not become the commit of a change that someone committed", () => {
	const f = repo();
	try {
		const id = stoppedApply(f);
		f.sh(["commit", "-am", "by hand"]);
		write(path.join(f.kit, "notes.md"), "Unrelated\n");
		expect(f.gitOk("status").pending?.[0].review).toBeUndefined();
		const list = f.gitOk("outside");
		const done = f.gitOk("outside", list.token!, "--yes");
		expect(done.settled).toEqual([id]);
		expect(JSON.parse(fs.readFileSync(f.rel(`state/simul/kit-journal/${id}.json`), "utf8")).git).toMatchObject({ state: "unchanged" });
	} finally { f.close(); }
});

/** An Undo of Remove that brings back a folder with a token in it: its commit is blocked. */
function blockedBySecret(f: ReturnType<typeof repo>) {
	const notes = path.join(path.dirname(f.file), "notes.md");
	write(notes, `Fixture token ${TOKEN}\n`);
	const remove = f.plan({ op: "remove", path: f.file });
	f.apply(remove);
	const undone = f.undo(remove) as unknown as Reply;
	expect(f.gitOk("status").pending).toEqual([expect.objectContaining({ id: undone.id, review: true })]);
	return { id: undone.id, notes };
}

test("a change that a secret blocked settles with the outside commit once the secret is gone", () => {
	const f = repo();
	try {
		const { id, notes } = blockedBySecret(f);
		fs.rmSync(notes);
		const list = f.gitOk("outside");
		expect(f.gitOk("outside", list.token!, "--yes").settled).toEqual([id]);
		expect(f.gitOk("status").pending).toEqual([]);
	} finally { f.close(); }
});

test("a change that a secret blocked settles on retry once nothing of it is left", () => {
	const f = repo();
	try {
		const { id } = blockedBySecret(f);
		fs.rmSync(path.dirname(f.file), { recursive: true });
		expect(f.gitOk("status").pending?.[0].review).toBeUndefined();
		expect((f.gitOk("retry", id, "--yes") as unknown as Reply).git?.state).toBe("unchanged");
		expect(f.gitOk("status").pending).toEqual([]);
	} finally { f.close(); }
});
