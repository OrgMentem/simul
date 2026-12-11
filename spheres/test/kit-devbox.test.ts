import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { kitPlan } from "../src/kit/scan.ts";
import { parseSpheresFile } from "../src/spheres-file.ts";

// PLAN slice 10: omp-devbox-sync sends the Kit folder and the spheres file to the devbox,
// and Kit is read-only on every host but the one that set it up. The script lives in the
// dotfiles repository; OMP_DEVBOX_SYNC_SCRIPT names a checkout of it.
const script = process.env.OMP_DEVBOX_SYNC_SCRIPT ?? path.join(os.homedir(), ".local/share/chezmoi/dot_local/bin/executable_omp-devbox-sync");
const staging = fs.existsSync(script) && Bun.spawnSync(["/bin/bash", script, "--help"]).stdout.toString().includes("kit-stage");
const engine = path.join(import.meta.dir, "../src/kit/engine/cli.ts"), scanner = path.join(import.meta.dir, "../src/kit/scan.ts");
const code = `import {kitWriteCli} from ${JSON.stringify(engine)}; import {scanKit,projectKit} from ${JSON.stringify(scanner)}; process.exit(kitWriteCli(process.argv.slice(1), scanKit, (scan,dir,planned,files,forecast)=>projectKit(scan,dir,planned,undefined,forecast==="init")));`;
const simul = path.join(import.meta.dir, "../../bin/simul");
const ownHost = os.hostname().split(".")[0];

function tree(dir: string): string[] {
	return fs.readdirSync(dir, { recursive: true, encoding: "utf8" }).map(file => path.join(dir, file));
}

/** A Mac scratch home whose own bundle was given to Simul: setup-folder, then adopt-bundle. */
function mac() {
	const f = fixture();
	json(f.policy, { version: 2, owner: "tools", spheres: [{ name: "a", projects_folder: f.aProject }], lists: {} });
	const own = path.join(f.aProject, ".agents");
	skill(own, "item");
	skill(own, "second");
	write(path.join(own, "mcp.json"), JSON.stringify({ mcpServers: { tools: { command: f.rel("tools/server"), env: { TOKEN: "${TOOLS_TOKEN}" } } } }) + "\n");
	f.grant(own);
	f.apply(f.plan({ op: "setup-folder" }));
	f.apply(f.plan({ op: "adopt-bundle", path: own }));
	const kit = f.rel("config/simul/kit");
	// Kit's secret store and the host key it must never send (slice 8).
	write(path.join(kit, ".sops.yaml"), "creation_rules:\n  - age: age1fixturerecipient\n");
	write(path.join(kit, "secrets.sops.yaml"), "tools_token: ENC[AES256_GCM,data:fixture-secret-marker,type:str]\n");
	write(path.join(kit, "age.txt"), "AGE-SECRET-KEY-1FIXTUREHOSTKEYMARKER\n");
	write(f.rel("state/simul/kit-age.txt"), "AGE-SECRET-KEY-1FIXTUREHOSTKEYMARKER\n");
	write(path.join(kit, ".git/config"), "[core]\n");
	return { ...f, kit };
}

/** A devbox scratch home: what the Mac home holds below `config`, plus a clone of the project. */
function devbox(root: string) {
	const rel = (...p: string[]) => path.join(root, ...p);
	const env = { ...process.env, HOME: root, XDG_CONFIG_HOME: rel("config"), XDG_CONFIG_DIRS: rel("config-dirs"), XDG_STATE_HOME: rel("state"),
		XDG_DATA_HOME: rel("data"), XDG_DATA_DIRS: rel("data-dirs"), XDG_CACHE_HOME: rel("cache"), OMP_PROFILE: "", PI_CODING_AGENT_DIR: rel("omp"),
		SIMUL_KIT_TEST_HOST: "devbox" };
	fs.mkdirSync(rel("ap"), { recursive: true });
	fs.mkdirSync(rel("omp"), { recursive: true });
	function cli(args: string[], input?: unknown) {
		const p = Bun.spawnSync([process.execPath, "-e", code, "--", ...args], { env,
			stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)), stdout: "pipe", stderr: "pipe" });
		return { status: p.exitCode, reply: JSON.parse(p.stdout.toString() || "null") };
	}
	return { rel, env, cli, policy: rel("config/simul/spheres.json"), kit: rel("config/simul/kit") };
}

/** The skills a new session in the project loads: the spheres extension's own plan. */
function sessionSkills(policy: string, home: string, project: string) {
	const plan = kitPlan(parseSpheresFile(read(policy), home), home, project, { read: () => undefined, refuse: () => null });
	return [...new Set(plan.bundles.flatMap(bundle => {
		const dir = path.join(bundle, "skills");
		return fs.existsSync(dir) ? fs.readdirSync(dir).filter(name => fs.existsSync(path.join(dir, name, "SKILL.md"))) : [];
	}))].sort();
}

test.skipIf(!staging)("the devbox gets the Kit rewritten to its home, with no secret file or value, and loads the Mac's skills", () => {
	const f = mac(), root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "simul-kit-devbox-"))), home = path.join(root, "dev");
	try {
		const staged = Bun.spawnSync(["/bin/bash", script, "kit-stage", home, home], { env: { ...f.env, OMP_DEVBOX_SYNC_BUN: process.execPath } });
		expect(staged.stderr.toString()).toBe("");
		expect(staged.stdout.toString()).toBe("spheres config/simul/spheres.json\nkit config/simul/kit\n");
		const d = devbox(home);
		const files = tree(home).filter(file => fs.lstatSync(file).isFile());
		// The Mac home appears nowhere: not in the spheres file, the bundle's MCP command or a link.
		for (const file of files) expect(read(file)).not.toContain(f.root);
		for (const file of tree(home).filter(file => fs.lstatSync(file).isSymbolicLink())) expect(fs.readlinkSync(file)).not.toContain(f.root);
		const policy = JSON.parse(read(d.policy));
		// Kit keeps paths below the home portable (`~/ap`); an absolute one names the devbox home.
		// Either way the devbox reads its own project folder.
		expect(policy.spheres[0].projects_folder).not.toContain(f.root);
		const parsed = parseSpheresFile(read(d.policy), home);
		expect(parsed.present && parsed.spheres[0].projects_folder).toBe(d.rel("ap"));
		expect(policy.editors.simul.kit_owner.name).toBe(ownHost);
		const mcp = JSON.parse(read(path.join(d.kit, "bundles/a/mcp.json")));
		expect(mcp.mcpServers.tools).toEqual({ command: d.rel("tools/server"), env: { TOKEN: "${TOOLS_TOKEN}" } });
		// No secret file and no secret value; the recipients stay, so a devbox key can be added later.
		expect(fs.existsSync(path.join(d.kit, ".sops.yaml"))).toBe(true);
		for (const left of ["secrets.sops.yaml", "age.txt", ".git"]) expect(fs.existsSync(path.join(d.kit, left))).toBe(false);
		expect(fs.existsSync(d.rel("state"))).toBe(false);
		for (const file of files) expect(read(file)).not.toMatch(/fixture-secret-marker|FIXTUREHOSTKEYMARKER/);
		// Same project, same skills: the Mac loads them through its own bundle's links and the
		// Kit folder; the devbox clone has no .agents and loads them from the Kit folder.
		const before = sessionSkills(f.policy, f.root, f.aProject);
		expect(before).toEqual(["item", "second"]);
		expect(sessionSkills(d.policy, home, d.rel("ap"))).toEqual(before);
	} finally { f.close(); fs.rmSync(root, { recursive: true, force: true }); }
});

test.skipIf(!staging)("a credential in the Kit folder stages nothing and names only its place", () => {
	const f = mac(), root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "simul-kit-devbox-"))), home = path.join(root, "dev");
	try {
		const token = "ghp_" + "Q".repeat(36);
		write(path.join(f.kit, "bundles/a/skills/item/notes.md"), `Use ${token}\n`);
		const staged = Bun.spawnSync(["/bin/bash", script, "kit-stage", home, home], { env: { ...f.env, OMP_DEVBOX_SYNC_BUN: process.execPath } });
		expect(staged.exitCode).toBe(1);
		expect(staged.stdout.toString()).toBe("");
		expect(staged.stderr.toString()).toContain("config/simul/kit/bundles/a/skills/item/notes.md:1 credential-token");
		expect(staged.stderr.toString()).not.toContain(token);
		expect(fs.existsSync(home)).toBe(false);
	} finally { f.close(); fs.rmSync(root, { recursive: true, force: true }); }
});

test("Kit on a host that did not set it up refuses every write verb and says which host manages it", () => {
	const f = mac(), root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "simul-kit-devbox-")));
	try {
		// The copy the push delivers: the spheres file names the Kit folder and its owner.
		const d = devbox(root);
		fs.cpSync(f.rel("config"), d.rel("config"), { recursive: true, verbatimSymlinks: true });
		const owner = JSON.parse(read(f.policy)).editors.simul.kit_owner;
		expect(owner).toEqual({ id: expect.any(String), name: ownHost });
		const before = tree(d.rel("config")).map(file => [file, fs.lstatSync(file).isFile() ? read(file) : ""]);
		const item = path.join(d.kit, "bundles/a/skills/item/SKILL.md");
		const writes: [string[], unknown?][] = [
			[["plan", "-"], { op: "new-bundle", name: "fresh", spheres: ["a"] }],
			[["plan", "-"], { op: "edit", path: item, name: "item", fields: { description: "Edited" } }],
			[["plan", "-"], { op: "setup-folder" }],
			[["init", "--existing", d.kit]],
			[["consent", "grant", "-", "--yes"], { target: d.kit }],
			[["apply", "00000000-0000-4000-8000-000000000000", "effect", "--yes"]],
			[["undo", "00000000-0000-4000-8000-000000000000", "--yes"]],
			[["source", "add", "-"], { input: "https://example.invalid/skills.git" }],
		];
		for (const [args, input] of writes) {
			const { status, reply } = d.cli(args, input);
			expect(status).toBe(1);
			expect(reply).toMatchObject({ refused: `This Kit is managed on ${ownHost}`, code: "managed-elsewhere", managedOn: ownHost });
		}
		expect(tree(d.rel("config")).map(file => [file, fs.lstatSync(file).isFile() ? read(file) : ""])).toEqual(before);
		expect(fs.existsSync(d.rel("state/simul/kit-journal"))).toBe(false);
		// The Kit page reads the same fact from the scan; the Mac's own scan has none.
		const scan = (env: NodeJS.ProcessEnv) => JSON.parse(Bun.spawnSync([process.execPath, simul, "kit", "scan", "--json"], { env }).stdout.toString());
		expect(scan(d.env).managedOn).toBe(ownHost);
		expect(scan(f.env).managedOn).toBeUndefined();
		// The owning host still writes.
		expect(f.cli(["plan", "-"], { op: "new-bundle", name: "fresh", spheres: ["a"] }).status).toBe(0);
	} finally { f.close(); fs.rmSync(root, { recursive: true, force: true }); }
});
