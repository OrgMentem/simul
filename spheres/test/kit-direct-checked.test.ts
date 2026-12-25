import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { installedOmp } from "../src/kit/omp-host";
import { fixture, json, manifest, read, skill, write, type Reply } from "./kit-engine-fixture";

// What applies at once after omp's own check of each projects folder (`kit plan` through the read CLI).

const omp = installedOmp(os.homedir());
const cli = path.join(import.meta.dir, "../src/kit/read-cli.ts");

function checked() {
	const f = fixture();
	// Apply rebuilds the draft, so it needs the same checks as the plan.
	const run = (args: string[], input?: unknown) => {
		const p = Bun.spawnSync([process.execPath, cli, ...args, "--json"], { env: f.env, stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)) });
		return JSON.parse(p.stdout.toString()) as Reply;
	};
	return { ...f, plan: (input: unknown) => run(["plan", "-"], input), apply: (draft: Reply) => run(["apply", draft.id, draft.effect, "--yes"]) };
}

test.if(!!omp)("a Move into a sphere's own .agents applies at once although omp cannot check that folder", () => {
	const f = checked();
	try {
		const own = path.join(f.aProject, ".agents");
		fs.mkdirSync(own);
		f.grant(own);
		f.grant(f.b);
		const file = skill(f.b, "review");
		const request = { op: "move", path: file, name: "review", kind: "skill", destination: own };
		const moved = f.plan(request);
		expect(moved.surprises).toEqual([]);
		expect(moved.loses).toEqual([{ sphere: "b", items: 1 }]);
		// An ignore file at the new path hides the skill from omp.
		write(path.join(own, ".gitignore"), "skills/review\n");
		expect(f.plan(request).surprises).toEqual([`No project that omp checked loads review from ${own}`]);
		fs.rmSync(path.join(own, ".gitignore"));
		// A list that keeps it off there is named.
		const raw = JSON.parse(read(f.policy));
		raw.lists = { quiet: { items: ["skill:review"] } };
		raw.spheres[0].deny = ["quiet"];
		json(f.policy, raw);
		expect(f.plan(request).surprises).toContain("a: a list or omp setting keeps review off");
	} finally { f.close(); }
}, 120_000);

test.if(!!omp)("Move to Kit applies at once when every sphere with the bundle is checked and keeps its items, and Undo restores it", () => {
	const f = checked();
	try {
		const own = path.join(f.aProject, ".agents");
		skill(own, "item");
		f.grant(own);
		f.apply(f.plan({ op: "setup-folder" }));
		const roots = [f.aProject, f.policy];
		const before = manifest(roots);
		const draft = f.plan({ op: "adopt-bundle", path: own });
		expect(draft.surprises).toEqual([]);
		expect(f.apply(draft).phase).toBe("done");
		expect(fs.lstatSync(path.join(own, "skills")).isSymbolicLink()).toBe(true);
		f.undo(draft);
		expect(manifest(roots)).toEqual(before);
	} finally { f.close(); }
}, 120_000);

test.if(!!omp)("Move to Kit keeps its draft for a sphere omp cannot check", () => {
	const f = checked();
	try {
		const own = path.join(f.aProject, ".agents");
		skill(own, "item");
		f.grant(own);
		f.apply(f.plan({ op: "setup-folder" }));
		const raw = JSON.parse(read(f.policy));
		raw.spheres.push({ name: "c", bundles: [own] });
		json(f.policy, raw);
		expect(f.plan({ op: "adopt-bundle", path: own }).surprises).toContain("c: omp did not check what loads");
	} finally { f.close(); }
}, 120_000);

test.if(!!omp)("a Move that arrives under another loaded name is a surprise although the skill stays on", () => {
	const f = checked();
	try {
		f.grant(f.a);
		f.grant(f.b);
		// The sphere's own "review" keeps the name: omp loads a namesake whose folder is called otherwise as "a/review".
		skill(path.join(f.aProject, ".agents"), "review");
		const file = write(path.join(f.b, "skills/other/SKILL.md"), "---\nname: review\ndescription: A short description\n---\none\n");
		const draft = f.plan({ op: "move", path: file, name: "review", kind: "skill", destination: f.a });
		expect(draft.surprises).toEqual([`${f.aProject}: review not present → on as a/review`]);
	} finally { f.close(); }
}, 120_000);

test.if(!!omp)("a Move into a sphere's own .agents keeps its draft for a server, and for a skill that omp's settings leave out there", () => {
	const f = checked();
	try {
		const own = path.join(f.aProject, ".agents");
		fs.mkdirSync(own);
		f.grant(own);
		f.grant(f.b);
		const file = skill(f.b, "review"), servers = path.join(f.b, "mcp.json");
		json(servers, { mcpServers: { tracker: { command: "true" } } });
		const raw = JSON.parse(read(f.policy));
		raw.spheres[0].settings = { "mcp.allowedServers": ["other"] };
		json(f.policy, raw);
		const server = f.plan({ op: "move", path: servers, name: "tracker", kind: "mcp", destination: own });
		expect(server.surprises).toContain(`No project that omp checked loads tracker from ${own}`);
		const request = { op: "move", path: file, name: "review", kind: "skill", destination: own };
		expect(f.plan(request).surprises).toEqual([]);
		// omp also reads this file, and the proof does not: the draft stays.
		const settings = write(path.join(f.aProject, ".omp/settings.json"), "{}\n");
		expect(f.plan(request).surprises).toEqual([`No project that omp checked loads review from ${own}`]);
		fs.rmSync(settings);
		// The config of the sphere's own folder names the only skills its sessions load.
		write(path.join(f.aProject, ".omp/config.yml"), "skills:\n  includeSkills: [deploy-*]\n");
		expect(f.plan(request).surprises).toEqual([`No project that omp checked loads review from ${own}`]);
	} finally { f.close(); }
}, 120_000);
