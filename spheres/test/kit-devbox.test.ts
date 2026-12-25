import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { kitPlan } from "../src/kit/scan.ts";
import { parseSpheresFile } from "../src/spheres-file.ts";
import { scratch } from "./scratch.ts";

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
	write(path.join(kit, ".sops.yaml"), "creation_rules:\n  - age: age1pq1fixturerecipient\n");
	write(path.join(kit, "secrets.sops.yaml"), "tools_token: ENC[AES256_GCM,data:fixture-secret-marker,type:str]\n");
	write(path.join(kit, "age.txt"), "AGE-SECRET-KEY-1FIXTUREHOSTKEYMARKER\n");
	write(f.rel("state/simul/kit-age.txt"), "AGE-SECRET-KEY-1FIXTUREHOSTKEYMARKER\n");
	write(path.join(kit, ".git/config"), "[core]\n");
	return { ...f, kit };
}

/** A devbox scratch home: what the Mac home holds below `config`, plus a clone of the project. */
function devbox(root: string, host = "devbox") {
	const rel = (...p: string[]) => path.join(root, ...p);
	const env = { ...process.env, HOME: root, XDG_CONFIG_HOME: rel("config"), XDG_CONFIG_DIRS: rel("config-dirs"), XDG_STATE_HOME: rel("state"),
		XDG_DATA_HOME: rel("data"), XDG_DATA_DIRS: rel("data-dirs"), XDG_CACHE_HOME: rel("cache"), OMP_PROFILE: "", PI_CODING_AGENT_DIR: rel("omp"),
		SIMUL_KIT_TEST_HOST: host };
	fs.mkdirSync(rel("ap"), { recursive: true });
	fs.mkdirSync(rel("omp"), { recursive: true });
	function cli(args: string[], input?: unknown, crash?: string) {
		const p = Bun.spawnSync([process.execPath, "-e", code, "--", ...args], { env: { ...env, SIMUL_KIT_TEST_CRASH: crash },
			stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)), stdout: "pipe", stderr: "pipe" });
		return { status: p.exitCode, signal: p.signalCode, reply: JSON.parse(p.stdout.toString() || "null") };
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
	const f = mac(), root = fs.realpathSync(scratch("devbox")), home = path.join(root, "dev");
	try {
		const staged = Bun.spawnSync(["/bin/bash", script, "kit-stage", home, home], { env: { ...f.env, OMP_DEVBOX_SYNC_BUN: process.execPath, OMP_DEVBOX_SYNC_SIMUL: simul } });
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

test.skipIf(!staging)("a server whose Kit secret stays on the Mac is not in the devbox copy omp loads, and Kit still shows it and why", () => {
	const f = mac(), root = fs.realpathSync(scratch("devbox")), home = path.join(root, "dev");
	try {
		const file = path.join(f.kit, "bundles/a/mcp.json"), mcp = JSON.parse(read(file));
		const ref = `!SOPS_AGE_KEY_FILE="$HOME/state/simul/kit-age.txt" sops -d --extract '["vault_key"]' "$HOME/config/simul/kit/secrets.sops.yaml"`;
		mcp.mcpServers.vault = { command: "vault-mcp", env: { KEY: ref } };
		write(file, JSON.stringify(mcp) + "\n");
		const staged = Bun.spawnSync(["/bin/bash", script, "kit-stage", home, home], { env: { ...f.env, OMP_DEVBOX_SYNC_BUN: process.execPath, OMP_DEVBOX_SYNC_SIMUL: simul } });
		expect(staged.exitCode).toBe(0);
		const d = devbox(home), copy = path.join(d.kit, "bundles/a/mcp.json");
		expect(Object.keys(JSON.parse(read(copy)).mcpServers)).toEqual(["tools"]);
		const scanned = JSON.parse(Bun.spawnSync([process.execPath, simul, "kit", "scan", "--json"], { env: d.env }).stdout.toString());
		expect(scanned.items).toContainEqual(expect.objectContaining({ kind: "mcp", name: "vault", path: copy, unavailable: "secret-not-readable-on-devbox" }));
		// What loads: closed with its reason, never counted as a server that starts.
		const reach = JSON.parse(Bun.spawnSync([process.execPath, simul, "kit", "scan", "--reach", "--json"], { env: d.env }).stdout.toString());
		const vault = reach.items.findIndex((item: { name: string }) => item.name === "vault");
		expect(vault).toBeGreaterThanOrEqual(0);
		const column = reach.columns.find((col: { name: string }) => col.name === "a");
		expect(column.cells[vault + 1]).toMatchObject({ state: "closed", reason: "Not on this host: its secret is not readable here" });
		const { reply } = d.cli(["secret", "status", "-"], {});
		expect(reply.items).toContainEqual(expect.objectContaining({ path: copy, server: "vault", in: "env", key: "KEY", state: "not-readable", name: "vault_key" }));
	} finally { f.close(); fs.rmSync(root, { recursive: true, force: true }); }
});

test.skipIf(!staging)("a credential in the Kit folder stages nothing and names only its place", () => {
	const f = mac(), root = fs.realpathSync(scratch("devbox")), home = path.join(root, "dev");
	try {
		const token = "ghp_" + "Q".repeat(36);
		write(path.join(f.kit, "bundles/a/skills/item/notes.md"), `Use ${token}\n`);
		const staged = Bun.spawnSync(["/bin/bash", script, "kit-stage", home, home], { env: { ...f.env, OMP_DEVBOX_SYNC_BUN: process.execPath, OMP_DEVBOX_SYNC_SIMUL: simul } });
		expect(staged.exitCode).toBe(1);
		expect(staged.stdout.toString()).toBe("");
		expect(staged.stderr.toString()).toContain("config/simul/kit/bundles/a/skills/item/notes.md:1 credential-token");
		expect(staged.stderr.toString()).not.toContain(token);
		expect(fs.existsSync(home)).toBe(false);
	} finally { f.close(); fs.rmSync(root, { recursive: true, force: true }); }
});

test("Kit on a host that did not set it up refuses every write verb and says which host manages it", () => {
	const f = mac(), root = fs.realpathSync(scratch("devbox"));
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

/** A copy of the Mac's config on a second host, as the push delivers it. */
function copied(f: ReturnType<typeof mac>, host?: string) {
	const root = fs.realpathSync(scratch("devbox"));
	const d = devbox(root, host);
	fs.cpSync(f.rel("config"), d.rel("config"), { recursive: true, verbatimSymlinks: true });
	return { ...d, root, snapshot: () => tree(d.rel("config")).map(file => [file, fs.lstatSync(file).isFile() ? read(file) : fs.lstatSync(file).isSymbolicLink() ? fs.readlinkSync(file) : ""]) };
}

test("a host that does not manage the Kit still links itself to the copy, and only that", () => {
	const f = mac(), d = copied(f);
	try {
		const before = d.snapshot();
		fs.mkdirSync(d.rel("ap/.agents"));
		const { status, reply } = d.cli(["init", "--existing", d.kit]);
		expect(reply.refused).toBeUndefined();
		expect(status).toBe(0);
		// Local links into the project, nothing in the Kit, the policy or the owner record.
		const own = d.rel("ap/.agents/skills");
		expect(fs.lstatSync(own).isSymbolicLink()).toBe(true);
		expect(fs.realpathSync(path.join(own, "item/SKILL.md"))).toBe(path.join(d.kit, "bundles/a/skills/item/SKILL.md"));
		expect(d.snapshot()).toEqual(before);
		// Undo of the link stays open; every other draft and Apply stays refused.
		expect(d.cli(["undo", reply.id, "--yes"]).status).toBe(0);
		expect(fs.existsSync(own)).toBe(false);
		const plan = d.cli(["plan", "-"], { op: "setup-folder" });
		expect(plan.reply).toMatchObject({ code: "managed-elsewhere", managedOn: ownHost });
	} finally { f.close(); fs.rmSync(d.root, { recursive: true, force: true }); }
});

test("a delivered Kit link: project links go through the stable path, and the Kit's own attachment stays the owner's", () => {
	const f = mac(), root = fs.realpathSync(scratch("devbox"));
	try {
		// omp-devbox-sync's layout: the spheres file and the Kit folder path are links into the live generation.
		const d = devbox(root), gen = d.rel("gens/current/config/simul");
		fs.cpSync(f.rel("config/simul"), gen, { recursive: true, verbatimSymlinks: true });
		fs.mkdirSync(path.dirname(d.policy), { recursive: true });
		fs.symlinkSync(path.join(gen, "spheres.json"), d.policy);
		fs.symlinkSync(path.join(gen, "kit"), d.kit);
		// The attachment alias inside the Kit is missing on this copy; only the owner may make it.
		const attachment = path.join(gen, "kit/bundles/.attach/a/.agents");
		fs.unlinkSync(attachment);
		fs.mkdirSync(d.rel("ap/.agents"));
		const before = tree(d.rel("gens")).map(file => [file, fs.lstatSync(file).isSymbolicLink() ? fs.readlinkSync(file) : ""]);
		const { status, reply } = d.cli(["init", "--existing", d.kit]);
		expect(reply.refused).toBeUndefined();
		expect(status).toBe(0);
		const own = d.rel("ap/.agents/skills");
		expect(path.resolve(path.dirname(own), fs.readlinkSync(own))).toBe(path.join(d.kit, "bundles/a/skills"));
		expect(reply.warnings).toContain(`This host needs ${path.join(d.kit, "bundles/.attach/a/.agents")}`);
		expect(fs.existsSync(attachment)).toBe(false);
		expect(tree(d.rel("gens")).map(file => [file, fs.lstatSync(file).isSymbolicLink() ? fs.readlinkSync(file) : ""])).toEqual(before);
	} finally { f.close(); fs.rmSync(root, { recursive: true, force: true }); }
});

test("a host with a delivered Kit link and no spheres file links the file through that link, not into one generation", () => {
	const f = mac(), root = fs.realpathSync(scratch("devbox"));
	try {
		const d = devbox(root), gen = d.rel("gens/current/config/simul");
		fs.cpSync(f.rel("config/simul"), gen, { recursive: true, verbatimSymlinks: true });
		// A Kit folder from before the spheres file history holds the file itself.
		fs.rmSync(path.join(gen, "kit/policy"), { recursive: true, force: true });
		fs.copyFileSync(path.join(gen, "spheres.json"), path.join(gen, "kit/spheres.json"));
		fs.mkdirSync(path.dirname(d.kit), { recursive: true });
		fs.symlinkSync(path.join(gen, "kit"), d.kit);
		fs.mkdirSync(d.rel("ap/.agents"));
		const { reply } = d.cli(["init", "--existing", d.kit]);
		expect(reply.refused).toBeUndefined();
		expect(path.resolve(path.dirname(d.policy), fs.readlinkSync(d.policy))).toBe(path.join(d.kit, "spheres.json"));
	} finally { f.close(); fs.rmSync(root, { recursive: true, force: true }); }
});

test("a host that does not manage the Kit links its configured Kit path to a copy elsewhere, and Undo removes only that link", () => {
	const f = mac(), d = copied(f);
	try {
		const clone = d.rel("clone");
		fs.renameSync(d.kit, clone);
		fs.mkdirSync(d.rel("ap/.agents"));
		const { status, reply } = d.cli(["init", "--existing", clone]);
		expect(reply.refused).toBeUndefined();
		expect(status).toBe(0);
		expect(fs.readlinkSync(d.kit)).toBe("../../clone");
		expect(reply.warnings.filter((text: string) => text === `This host needs ${d.kit}`)).toEqual([]);
		expect(fs.realpathSync(d.rel("ap/.agents/skills/item/SKILL.md"))).toBe(path.join(clone, "bundles/a/skills/item/SKILL.md"));
		expect(d.cli(["undo", reply.id, "--yes"]).status).toBe(0);
		expect(fs.existsSync(d.kit)).toBe(false);
		expect(fs.existsSync(path.join(clone, "bundles/a/skills/item/SKILL.md"))).toBe(true);
	} finally { f.close(); fs.rmSync(d.root, { recursive: true, force: true }); }
});

test("kit owner claim makes a host that copied the Kit manage it, after a confirm", () => {
	const f = mac(), d = copied(f);
	try {
		expect(f.cli(["owner", "claim", "--yes"]).reply).toMatchObject({ refused: "This host already manages this Kit" });
		expect(d.cli(["owner", "claim"]).reply).toMatchObject({ refused: "Confirm kit owner claim with --yes" });
		const { status, reply } = d.cli(["owner", "claim", "--yes"]);
		expect(reply.refused).toBeUndefined();
		expect(status).toBe(0);
		const owner = JSON.parse(read(d.policy)).editors.simul.kit_owner;
		expect(owner).toEqual({ id: read(d.rel("state/simul/kit-journal/.host-id")).trim(), name: "devbox" });
		expect(d.cli(["plan", "-"], { op: "new-bundle", name: "fresh", spheres: ["a"] }).reply.code).not.toBe("managed-elsewhere");
		// The Mac reads the new owner with the spheres file and turns read-only.
		write(f.policy, read(d.policy).replaceAll(d.root, f.root));
		expect(f.cli(["plan", "-"], { op: "new-bundle", name: "other", spheres: ["a"] }).reply).toMatchObject({ code: "managed-elsewhere", managedOn: "devbox" });
	} finally { f.close(); fs.rmSync(d.root, { recursive: true, force: true }); }
});

test("the claiming host finishes a stopped claim and a stopped Undo of it, for the owner record only", () => {
	const f = mac(), d = copied(f);
	try {
		const owner = () => JSON.parse(read(d.policy)).editors.simul.kit_owner;
		const mine = () => ({ id: read(d.rel("state/simul/kit-journal/.host-id")).trim(), name: "devbox" });
		const original = owner();
		const journal = (op: string) => {
			const dir = d.rel("state/simul/kit-journal");
			return fs.readdirSync(dir).filter(name => name.endsWith(".json")).map(name => JSON.parse(read(path.join(dir, name))))
				.find(entry => entry.plan?.op === op);
		};
		// Stopped before the owner record changed: this host does not manage the Kit yet, and still finishes its claim.
		expect(d.cli(["owner", "claim", "--yes"], undefined, "intent:0").signal).toBe("SIGKILL");
		expect(owner()).toEqual(original);
		const claim = journal("claim-owner");
		const finished = d.cli(["recover", claim.plan.id, "finish", "--yes"]);
		expect(finished.reply.refused).toBeUndefined();
		expect(owner()).toEqual(mine());
		// Undo stopped after it put the Mac back as owner: this host finishes that Undo.
		expect(d.cli(["undo", claim.plan.id, "--yes"], undefined, "effect:0").signal).toBe("SIGKILL");
		expect(owner()).toEqual(original);
		const undo = journal("undo-claim-owner");
		const done = d.cli(["recover", undo.plan.id, "finish", "--yes"]);
		expect(done.reply.refused).toBeUndefined();
		expect(owner()).toEqual(original);
		// Every other write stays with the managing host.
		expect(d.cli(["plan", "-"], { op: "new-bundle", name: "fresh", spheres: ["a"] }).reply.code).toBe("managed-elsewhere");
	} finally { f.close(); fs.rmSync(d.root, { recursive: true, force: true }); }
});

test("a linked clone claims the Kit without Kit folder consent, which every other write still needs", () => {
	const f = mac(), root = fs.realpathSync(scratch("devbox"));
	try {
		const d = devbox(root), clone = d.rel("clone");
		fs.cpSync(f.kit, clone, { recursive: true, verbatimSymlinks: true });
		fs.copyFileSync(f.policy, path.join(clone, "spheres.json"));
		fs.mkdirSync(d.rel("ap/.agents"));
		expect(d.cli(["init", "--existing", clone]).status).toBe(0);
		expect(fs.realpathSync(d.policy)).toBe(path.join(clone, "spheres.json"));
		const { status, reply } = d.cli(["owner", "claim", "--yes"]);
		expect(reply.refused).toBeUndefined();
		expect(status).toBe(0);
		expect(JSON.parse(read(path.join(clone, "spheres.json"))).editors.simul.kit_owner.name).toBe("devbox");
		expect(fs.existsSync(d.rel("state/simul/kit-consent.json"))).toBe(false);
		const write = d.cli(["plan", "-"], { op: "new-bundle", name: "fresh", spheres: ["a"] }).reply;
		expect(write.code).not.toBe("managed-elsewhere");
		expect(write.refused).toBeDefined();
	} finally { f.close(); fs.rmSync(root, { recursive: true, force: true }); }
});

const chez = Bun.which("chezmoi");
test.skipIf(!chez)("kit owner claim refuses a spheres file chezmoi deploys, before any write, and names the source", () => {
	const f = mac(), d = copied(f);
	try {
		const src = d.rel("chez-source"), dest = d.rel("config");
		const config = { binary: chez, source: src, destination: dest, config: write(d.rel("chez-conf/config.toml"), ""),
			state: d.rel("chez-state.db"), cache: d.rel("chez-cache") };
		const owned = JSON.parse(read(d.policy)), { kit_owner: _owner, ...editor } = owned.editors.simul;
		const source = path.join(src, "simul/spheres.json");
		const deploy = (doc: unknown) => {
			write(source, JSON.stringify(doc, null, 2) + "\n");
			const run = Bun.spawnSync([chez!, "-S", src, "-D", dest, "-c", config.config, "--persistent-state", config.state, "--cache", config.cache,
				"--refresh-externals=never", "--no-tty", "--force", "apply"], { env: d.env });
			if (!run.success) throw new Error(run.stderr.toString());
		};
		// The enrollment was made while no host managed the Kit; the synced source now names the Mac.
		deploy({ ...owned, editors: { ...owned.editors, simul: editor } });
		expect(d.cli(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target: d.policy, source, exact: true, config }).status).toBe(0);
		deploy(owned);
		const before = [read(source), read(d.policy)];
		const { status, reply } = d.cli(["owner", "claim", "--yes"]);
		expect(status).toBe(1);
		expect(reply).toMatchObject({ code: "owner", refused: expect.stringContaining(source) });
		expect([read(source), read(d.policy)]).toEqual(before);
		const dir = d.rel("state/simul/kit-journal");
		expect(fs.readdirSync(dir).some(name => name.endsWith(".json") && JSON.parse(read(path.join(dir, name))).plan?.op === "claim-owner")).toBe(false);
	} finally { f.close(); fs.rmSync(d.root, { recursive: true, force: true }); }
});

test("kit owner claim refuses a Kit that omp-devbox-sync delivers", () => {
	const f = mac(), root = fs.realpathSync(scratch("devbox"));
	try {
		const d = devbox(root), gen = d.rel(".local/state/omp-devbox-sync/kit/current/config/simul");
		fs.cpSync(f.rel("config/simul"), gen, { recursive: true, verbatimSymlinks: true });
		fs.mkdirSync(path.dirname(d.policy), { recursive: true });
		fs.symlinkSync(path.join(gen, "spheres.json"), d.policy);
		fs.symlinkSync(path.join(gen, "kit"), d.kit);
		const before = read(d.policy);
		const { status, reply } = d.cli(["owner", "claim", "--yes"]);
		expect(status).toBe(1);
		expect(reply.refused).toContain("a copy omp-devbox-sync delivers");
		expect(read(d.policy)).toBe(before);
		const scanned = JSON.parse(Bun.spawnSync([process.execPath, simul, "kit", "scan", "--json"], { env: d.env }).stdout.toString());
		expect(scanned).toMatchObject({ managedOn: ownHost, deliveredCopy: true });
	} finally { f.close(); fs.rmSync(root, { recursive: true, force: true }); }
});

test("a host with the owner's name but another host ID does not manage the Kit", () => {
	const f = mac(), d = copied(f, ownHost);
	try {
		const { status, reply } = d.cli(["plan", "-"], { op: "new-bundle", name: "fresh", spheres: ["a"] });
		expect(status).toBe(1);
		expect(reply).toMatchObject({ code: "managed-elsewhere", managedOn: ownHost });
	} finally { f.close(); fs.rmSync(d.root, { recursive: true, force: true }); }
});

test("an open adoption keeps its originals when a synced spheres file hands the Kit to another host", () => {
	const f = mac();
	try {
		const dir = f.rel("state/simul/kit-journal");
		const j = fs.readdirSync(dir).filter(name => name.endsWith(".json")).map(name => JSON.parse(read(path.join(dir, name))))
			.find(entry => entry.plan?.op === "adopt-bundle");
		const held: string[] = j.plan.steps.filter((step: { type: string }) => step.type === "hold-original").map((step: { to: string }) => step.to);
		expect(held.length).toBeGreaterThan(0);
		for (const file of held) expect(fs.existsSync(file)).toBe(true);
		const raw = JSON.parse(read(f.policy));
		raw.editors.simul.kit_owner = { id: "another-host-id", name: "studio" };
		json(f.policy, raw);
		const journal = () => read(path.join(dir, `${j.plan.id}.json`));
		const before = journal();
		const done = Bun.spawnSync([process.execPath, simul, "kit", "done", j.plan.id, "--yes", "--json"], { env: f.env });
		expect(done.exitCode).not.toBe(0);
		expect(JSON.parse(done.stdout.toString())).toMatchObject({ code: "managed-elsewhere", managedOn: "studio" });
		// A reach scan reads; it disposes of nothing and records no progress.
		const cli = path.join(import.meta.dir, "../src/kit/engine/cli.ts");
		const call = `import {checkRetained} from ${JSON.stringify(cli)};
			const [profile, policy, bundle, id] = JSON.parse(process.argv[1]);
			console.log(JSON.stringify(checkRetained(profile, { policy, bundles: new Set([bundle]), adoptions: new Set([id]) })));`;
		const reach = Bun.spawnSync([process.execPath, "-e", call, "--", JSON.stringify([f.env.PI_CODING_AGENT_DIR, raw, j.plan.kitFolder.path, j.plan.id])], { env: f.env });
		expect(reach.exitCode).toBe(0);
		for (const file of held) expect(fs.existsSync(file)).toBe(true);
		expect(journal()).toBe(before);
	} finally { f.close(); }
});
