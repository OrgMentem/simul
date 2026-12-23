import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { installedOmp } from "../src/kit/omp-host";
import { isolatedCommand } from "../src/kit/discovery-isolation";
import "./omp-natives";

const hasOmp = Boolean(installedOmp(os.tmpdir()) && isolatedCommand([process.execPath]));
type Change = { items: { name: string; path: string; before: string; after: string }[] };

// The draft's check reads the planned files in a mirror outside the repository. omp skips what Git ignores, so the
// mirror must carry the rules that hold for the live files.
test.if(hasOmp)("a draft's check ignores what omp ignores on disk, before and after the change", () => {
	const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "simul-kit-ignore-")));
	const p = (...parts: string[]) => path.join(root, ...parts);
	const put = (file: string, text: string) => { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, text); return file; };
	const rule = (bundle: string, name: string) => put(path.join(bundle, "rules", `${name}.md`), `---\ndescription: The ${name} rule.\n---\nText.\n`);
	try {
		const env = { HOME: root, XDG_CONFIG_HOME: p("cfg"), XDG_STATE_HOME: p("state"), XDG_DATA_HOME: p("data"), XDG_CACHE_HOME: p("cache"),
			PI_CODING_AGENT_DIR: p("agent"), PATH: process.env.PATH, PI_NATIVES_DIR: process.env.PI_NATIVES_DIR };
		// The bundle sits inside a repository; `plain` is outside any. `linked` keeps its rules in another one, a worktree.
		const repo = p("dot"), bundle = p("dot", "bundle"), plain = p("plain"), linked = p("linked"), elsewhere = p("elsewhere");
		fs.mkdirSync(repo);
		expect(Bun.spawnSync(["git", "init", "-q", repo], { env: { PATH: "/usr/bin:/bin", HOME: root } }).success).toBe(true);
		put(path.join(elsewhere, ".git"), "gitdir: /nowhere\n");
		put(path.join(repo, ".gitignore"), "parent-*.md\n");
		put(path.join(repo, ".git", "info", "exclude"), "excluded.md\n");
		put(p("cfg", "git", "ignore"), "global-*.md\n");
		put(path.join(bundle, ".gitignore"), "bundle-ignored.md\n");
		put(path.join(bundle, "rules", ".gitignore"), "nested-ignored.md\n");
		const ignored = ["parent-ignored", "excluded", "global-ignored", "bundle-ignored", "nested-ignored"];
		for (const name of ignored) rule(bundle, name);
		const seen = rule(bundle, "seen");
		put(path.join(elsewhere, ".gitignore"), "far-ignored.md\n");
		for (const name of ["far-ignored", "far-seen"]) rule(elsewhere, name);
		fs.mkdirSync(linked, { recursive: true });
		fs.symlinkSync(path.join(elsewhere, "rules"), path.join(linked, "rules"));
		const junk = put(path.join(linked, "skills", "junk", "SKILL.md"), "---\nname: junk\ndescription: To delete.\n---\nText.\n");
		const moving = rule(plain, "parent-moved");
		fs.mkdirSync(p("agent"));
		fs.mkdirSync(p("proj"));
		put(p("cfg", "simul", "spheres.json"), JSON.stringify({ version: 2, owner: "tools",
			spheres: [{ name: "a", projects_folder: p("proj"), bundles: [bundle, plain, linked] }], lists: {} }));
		const kit = (args: string[], input?: unknown) => {
			const run = Bun.spawnSync([process.execPath, path.join(import.meta.dir, "../../bin/simul"), "kit", ...args, "--json"], { env,
				stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)) });
			if (!run.success) throw new Error(run.stdout.toString() || run.stderr.toString());
			return JSON.parse(run.stdout.toString());
		};
		for (const target of [bundle, plain, linked]) kit(["consent", "grant", "-", "--yes"], { target });
		const changes = (request: unknown) => {
			const draft = kit(["plan", "-"], request);
			for (const row of draft.after.projects) expect(row.checked).toBe(true);
			return (draft.changes as Change[]).flatMap(change => change.items.map(item => `${item.name}: ${item.before} → ${item.after}`)).sort();
		};

		// An edit that the check reads changes no other item, in the repository or behind the linked folder.
		expect(changes({ op: "edit", path: seen, name: "seen", kind: "rule", fields: { alwaysApply: true } })).toEqual([]);
		expect(changes({ op: "delete", path: junk, name: "junk", kind: "skill" })).toEqual(["junk: on → not present"]);
		// A rule that leaves the ignore rules loads, and one that moves under them no longer does.
		expect(changes({ op: "move", path: path.join(bundle, "rules", "excluded.md"), name: "excluded", kind: "rule", destination: plain }))
			.toEqual(["excluded: not loaded → not present", "excluded: not present → on"]);
		expect(changes({ op: "move", path: moving, name: "parent-moved", kind: "rule", destination: bundle }))
			.toEqual(["parent-moved: not present → not loaded", "parent-moved: on → not present"]);
	} finally { fs.rmSync(root, { recursive: true, force: true }); }
}, 120_000);
