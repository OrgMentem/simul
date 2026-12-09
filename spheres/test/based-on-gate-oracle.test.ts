import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { test } from "bun:test";
import { projectFacts } from "../src/anchors";
import { readActivePolicy } from "../src/kit/deny-policy";
import { planStartup } from "../src/plan";
import { readSpheresFile } from "../src/spheres-file";
import { cases, drive, runCases } from "./based-on-oracle";
import { fixture, json, read, skill, write, type Reply } from "./kit-engine-fixture";
import { cli as simul, fixture as moveFixture, git, put, repo } from "./move-fixture";

const { start } = cases();

// Run checks of home-relative spelling in a CLI born with the fixture's
// HOME. Bun can cache os.homedir() before the test swaps the environment.
function diskKit(f: { crash(args: string[], input?: unknown): { status: number | null; reply: Reply | null } }, args: string[], input?: object) {
	const result = f.crash(args, input);
	assert.equal(result.status, 0, result.reply?.refused);
	return result.reply!;
}
const uuid = (i: number) => `00000000-0000-4000-8000-${String(i).padStart(12, "0")}`;
function startup(file: string, home: string, folder: string) {
	const cli = readSpheresFile(file, home);
	const omp = readActivePolicy(file, home, () => path.join(home, "omp")).policy;
	assert(cli.present && omp.present);
	assert.deepEqual(cli.spheres, omp.spheres);
	const facts = projectFacts(folder);
	const plan = planStartup({ spheresFile: omp, anchors: [...facts.anchors], project: facts, home,
		read: () => ({ kind: "array", value: [] }), refuse: () => null, isDir: dir => fs.statSync(dir, { throwIfNoEntry: false })?.isDirectory() === true,
		pathKey: input => path.resolve(folder, input.replace(/^~(?=$|\/)/, home)) });
	const setting = (id: string) => plan.writes.find(write => write.id === id)?.value ?? [];
	return { ...plan, setting };
}

// No project is supplied to the review. The two repos are independent runtime
// witnesses for the policy the review must disclose without checking a project.
test("based-on gate oracle: Use names each unchecked sphere that loses a startup block", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		json(f.rel("omp/mcp.json"), { mcpServers: { private: { url: "http://127.0.0.1:9/" } } });
		const remote = (name: string) => ({ kind: "remote", value: `example.invalid/${name}` });
		const blocked = { disabledExtensions: ["mcp:private"] };
		const definitions = [
			{ name: "remote", template_id: uuid(1), auto_adds: [remote("remote")], settings: blocked },
			{ name: "child", template_id: uuid(2), auto_adds: [remote("child")], settings: blocked },
		];
		json(f.policy, { version: 2, owner: "tools", spheres: [f.spheres[1], ...definitions], editors: { simul: { based_on: {
			remote: { sphere: "gone", template_id: uuid(3), child_id: uuid(1) }, child: { sphere: "remote", template_id: uuid(1), child_id: uuid(2) },
		} } } });
		for (const { name } of definitions) {
			repo(f.rel(name));
			git(f.rel(name), "remote", "add", "origin", `https://example.invalid/${name}.git`);
			const observed = startup(f.policy, f.root, f.rel(name));
			assert.deepEqual(observed.spheres, [name]);
			assert.deepEqual(observed.setting("disabledExtensions"), ["mcp:private"]);
		}
		trace.push("detached Git remote sphere blocks mcp:private and passes the block to a linked Git remote child", "review Use with template b; no matching checkout supplied");
		const preview = f.plan({ op: "relink", name: "remote", template: "b" });
		f.apply(preview);
		for (const { name } of definitions) {
			const observed = startup(f.policy, f.root, f.rel(name));
			assert.deepEqual(observed.spheres, [name]);
			assert.deepEqual(observed.setting("disabledExtensions"), []);
		}
		for (const { name } of definitions) {
			assert(preview.warnings.some(line => line.startsWith(`${name}:`) && /unchecked|no project checked/.test(line)), `No unchecked reach warning for ${name}`);
			const changes = preview.proposal?.policyChanges ?? [];
			assert(changes.some(change => change.sphere === name && change.member === "mcp:private" &&
				change.before?.open === false && change.after.open), `The review does not name ${name}'s removed mcp:private block: ${JSON.stringify(changes)}`);
		}
	} finally { f.close(); }
}), 15_000);

for (const setting of ["skills.customDirectories", "extensions"]) {
	test(`based-on gate oracle: unchecked replacement review discloses ${setting} sources`, () => runCases(start, 1, (_seed, trace) => {
		const f = drive();
		try {
			const destination = f.rel("clients"), projectFolder = path.join(destination, "future");
			const source = setting === "skills.customDirectories"
				? path.dirname(path.dirname(skill(f.rel("extra"), "new-source")))
				: write(f.rel("extra/new-source.ts"), "export default () => {};\n");
			const request = { op: "new-sphere", name: "clients", destination, projectFolder, template: "a" };
			const reviewed = f.plan(request);
			const changed = f.raw(); changed.spheres[0].settings = { [setting]: [source] }; json(f.policy, changed);
			const before = read(f.policy);
			trace.push("review a linked sphere for a missing project", `outside adds a ${setting} source to a`, "try Create with the old hash");
			const rejected = f.cli(["apply", reviewed.id, reviewed.effect, "--yes"]);
			assert.equal(rejected.status, 1);
			assert.equal(read(f.policy), before);
			const replacement = rejected.reply.draft!;
			assert(replacement && replacement.effect !== reviewed.effect);
			assert.equal(replacement.proposal?.summary?.unknown, true);
			f.apply(replacement);
			fs.mkdirSync(projectFolder, { recursive: true });
			const loaded = startup(f.policy, f.root, projectFolder);
			assert.deepEqual(loaded.spheres, ["clients"]);
			assert((loaded.setting(setting) as string[]).includes(source), `omp did not load ${source}`);
			// The operator sees only the review, not settings serialized into the proposal row or comparison scopes.
			const { sphere, adjustment, scope, gitScope, ...disclosed } = replacement.proposal!;
			const review = JSON.stringify([replacement.warnings, disclosed]);
			assert(review.includes(source) || review.includes(`~/${path.relative(f.root, source)}`),
				`No review entry for the effective ${setting} source; preview: ${review.replaceAll(f.root, "<home>")}`);
		} finally { f.close(); }
	}), 15_000);
}

for (const keepSource of [false, true]) {
	test(`based-on gate oracle: adoption preserves a template's own attachment (keep_source=${keepSource})`, () => runCases(start, 1, (_seed, trace) => {
		const f = drive();
		try {
			const own = path.join(f.aProject, ".agents"), child = f.rel("clients"), kit = f.rel("config/simul/kit/bundles/a");
			skill(own, "sample");
			if (keepSource) {
				write(f.rel("ap/shared.ts"), "export const keep = 1;\n");
				write(path.join(own, "keep.ts"), "export { keep } from '../shared.ts';\n");
			}
			f.apply(f.plan({ op: "new-sphere", name: "clients", template: "a", destination: child, createFolder: true }));
			const skip = { op: "new-sphere", name: "skip-own", template: "a", destination: f.rel("skip-own"), createFolder: true };
			const inherit = f.plan(skip);
			const shown = inherit.proposal!.sphere;
			f.apply(f.plan({ ...skip, adjustFrom: inherit.id, adjusted: { ...shown,
				bundles: (shown.bundles as string[]).filter(bundle => bundle !== own) } }));
			f.ok(["consent", "grant", "--yes"], { target: own });
			f.apply(f.plan({ op: "setup-folder" }));
			trace.push("create outside child linked to a", `adopt a/.agents (keep_source=${keepSource})`, "add a new rule to the original bundle");
			f.apply(f.plan({ op: "adopt-bundle", path: own }));
			const record = JSON.parse(read(f.policy)).editors.simul.adopted_bundles.a;
			assert.equal(record.keep_source === true, keepSource);
			write(path.join(own, "rules/new-rule.md"), "---\nalwaysApply: true\n---\nNew source rule.\n");
			const ordered = [own, kit, f.a];
			assert.deepEqual(startup(f.policy, f.root, f.aProject).bundles, ordered, "Template's own source must stay first");
			assert.deepEqual(startup(f.policy, f.root, child).bundles, ordered, "The child lost the template's own source or its attachment order");
			assert.deepEqual(startup(f.policy, f.root, skip.destination).bundles, [f.a], "Adoption bypassed the child's explicit bundle Off");
		} finally { f.close(); }
	}), 15_000);
}

test("based-on gate oracle: adoption journals against stored rows after an outside template folder edit", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const original = path.join(f.aProject, ".agents");
		skill(original, "old");
		const child = f.rel("clients"), moved = f.rel("new-projects"), own = path.join(moved, ".agents");
		const linked = diskKit(f, ["plan", "-"], { op: "new-sphere", name: "clients", template: "a", destination: child, createFolder: true });
		diskKit(f, ["apply", linked.id, linked.effect, "--yes"]);
		const setup = diskKit(f, ["plan", "-"], { op: "setup-folder" });
		diskKit(f, ["apply", setup.id, setup.effect, "--yes"]);
		const item = skill(own, "new");
		// Only the template row changes. The stored linked row remains behind.
		const doc = f.raw(); doc.spheres[0].projects_folder = moved; json(f.policy, doc);
		assert((f.readRow("clients").bundles as string[]).some(bundle => bundle === original || bundle === "~/ap/.agents"),
			`Outside edit already changed the stored child: ${JSON.stringify(f.readRow("clients").bundles)}`);
		diskKit(f, ["consent", "grant", "-", "--yes"], { target: own });
		const bytes = read(item);
		trace.push("create a linked child", "outside gives its template a different projects folder", "approve adoption of the new .agents");
		const plan = diskKit(f, ["plan", "-"], { op: "adopt-bundle", path: own });
		const applied = f.crash(["apply", plan.id, plan.effect, "--yes"]);
		assert.equal(applied.status, 0, `${applied.reply.refused}; originals already moved: ${fs.lstatSync(path.join(own, "skills")).isSymbolicLink()}`);
		assert.equal(read(item), bytes);
		const actual = startup(f.policy, f.root, child).bundles;
		assert(actual.includes(own), `The new own bundle is not attached: ${JSON.stringify(actual)}`);
		assert(!actual.includes(original), `The old own bundle is still attached: ${JSON.stringify(actual)}`);
		diskKit(f, ["undo", plan.id, "--yes"]);
		const restored = startup(f.policy, f.root, child);
		assert.deepEqual(restored.bundles, [own, f.a], "Undo changed the outside folder edit");
		assert(!Object.hasOwn(f.raw().editors.simul, "adopted_bundles"));
		assert.equal(read(item), bytes);
		assert(!fs.lstatSync(path.join(own, "skills")).isSymbolicLink());
	} finally { f.close(); }
}), 15_000);

const chez = Bun.which("chezmoi");
test.skipIf(!chez)("based-on gate oracle: Put back before the Create deployment intent", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const root = f.rel("chez-source"), destination = f.rel("config"), folder = f.rel("child");
		const config = { binary: chez, source: root, destination, config: write(f.rel("chez-conf/config.toml"), ""),
			state: f.rel("chez-state.db"), cache: f.rel("chez-cache") };
		const source = json(f.rel("chez-source/simul/spheres.json"), { version: 2, owner: "hand", lists: {}, spheres: f.spheres });
		const init = Bun.spawnSync([chez!, "-S", root, "-D", destination, "-c", config.config,
			"--persistent-state", config.state, "--cache", config.cache, "--refresh-externals=never", "--no-tty",
			"apply", "--error-on-conflict"], { env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
		assert(init.success, init.stderr.toString());
		f.ok(["consent", "grant", "--yes"], { kind: "chezmoi", target: f.policy, source, exact: true, config });
		const original = read(source), target = fs.statSync(f.policy);
		const request = { op: "new-sphere", name: "child", destination: folder, template: "a", createFolder: true };
		const plan = f.crash(["plan", "-"], request).reply!;
		assert.deepEqual(plan.steps.map(step => step.type), ["mkdir", "patch", "deploy"]);
		trace.push("approve linked Create via exact chezmoi owner", "kill Apply at receipt:1 (source patched, deploy intent absent)");
		const stopped = f.crash(["apply", plan.id, plan.effect, "--yes"], undefined, "receipt:1");
		assert.equal(stopped.crash, "SIGKILL", JSON.stringify(stopped.reply));
		assert.notEqual(read(source), original);
		assert.equal(read(f.policy), original);
		trace.push("choose the offered Put back");
		assert(f.ok(["recover", plan.id]).actions?.includes("put-back"));
		f.ok(["recover", plan.id, "put-back", "--yes"]);
		assert.equal(read(source), original);
		assert.equal(read(f.policy), original);
		assert.equal(fs.statSync(f.policy).ino, target.ino, "A deployment replaced the old target");
		assert(!fs.existsSync(folder));
	} finally { f.close(); }
}), 15_000);

for (const kitFolder of [false, true]) {
	test(`based-on gate oracle: move relocates linked Create's receipt (Kit folder=${kitFolder})`, () => runCases(start, 1, (_seed, trace) => {
		const f = moveFixture();
		try {
			function kit(args: string[], input?: object) {
				const cmd = Bun.spawnSync([process.execPath, simul, "kit", ...args, "--json"], { env: f.env, timeout: 5000,
					stdin: input ? Buffer.from(JSON.stringify(input)) : "ignore" });
				assert.equal(cmd.exitCode, 0, cmd.stdout.toString() || cmd.stderr.toString());
				return JSON.parse(cmd.stdout.toString()) as Reply;
			}
			put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
			if (kitFolder) { const setup = kit(["plan", "-"], { op: "setup-folder" }); kit(["apply", setup.id, setup.effect, "--yes"]); }
			const request = { op: "new-sphere", name: "clients", template: "work", destination: path.join(f.from, "clients"), createFolder: true };
			const local = path.join(f.from, "local-kit");
			skill(local, "client-note");
			const reviewed = kit(["plan", "-"], request);
			const shown = reviewed.proposal!.sphere;
			const draft = kit(["plan", "-"], { ...request, adjustFrom: reviewed.id,
				adjusted: { ...shown, bundles: [...((shown.bundles ?? []) as string[]), local] } });
			kit(["apply", draft.id, draft.effect, "--yes"]);
			const inode = fs.statSync(request.destination).ino;
			trace.push(`create linked folder (Kit folder=${kitFolder})`, "move its enclosing folder");
			const move = f.plan();
			assert.equal(move.refuse, null);
			const moved = f.apply(move, "move-linked-receipt");
			assert(moved.moved, JSON.stringify(moved));
			assert.deepEqual(moved.failed, []);
			const child = path.join(f.to, "clients");
			assert.equal(fs.statSync(child).ino, inode);
			const attached = startup(f.spheres, f.home, child);
			assert(attached.spheres.includes("clients"));
			const relocated = path.join(f.to, "local-kit");
			assert(attached.bundles.includes(relocated), "Move lost the child's local bundle");
			trace.push("Undo the same Create receipt");
			assert.equal(kit(["undo", draft.id, "--yes"]).phase, "done");
			assert(!fs.existsSync(child));
			assert.deepEqual(JSON.parse(read(f.spheres)).spheres, [{ name: "work", projects_folder: f.to }]);
			assert(read(path.join(relocated, "skills/client-note/SKILL.md")).includes("name: client-note"));
		} finally { f.cleanup(); }
	}), 15_000);
}

test("based-on gate oracle: a home-relative linked sphere works on another host", () => runCases(start, 1, (_seed, trace) => {
	const a = drive(), b = fixture();
	try {
		json(a.policy, { version: 2, owner: "tools", spheres: [{ name: "template", projects_folder: "~/dev", deny: ["closed"] }],
			lists: { closed: { items: ["mcp:private"] } } });
		trace.push("host A creates a linked sphere at ~/clients", "deploy unchanged policy bytes on host B with a different home");
		fs.mkdirSync(a.rel("dev/.agents"), { recursive: true });
		fs.mkdirSync(b.rel("dev/.agents"), { recursive: true });
		const plan = diskKit(a, ["plan", "-"], { op: "new-sphere", name: "clients", template: "template", destination: a.rel("clients"), createFolder: true });
		diskKit(a, ["apply", plan.id, plan.effect, "--yes"]);
		const first = startup(a.policy, a.root, a.rel("clients"));
		assert.deepEqual(first.deny, ["closed"]);
		assert.deepEqual(first.bundles, [a.rel("dev/.agents")]);
		write(b.policy, read(a.policy));
		fs.mkdirSync(b.rel("clients"));
		const result = startup(b.policy, b.root, b.rel("clients"));
		assert.deepEqual(result.spheres, ["clients"], `The row uses host A's folder: ${a.readRow("clients").projects_folder}`);
		assert.deepEqual(result.deny, ["closed"]);
		assert.deepEqual(result.bundles, [b.rel("dev/.agents")]);
		assert.equal(a.readRow("clients").projects_folder, "~/clients");
	} finally { b.close(); a.close(); }
}), 15_000);

const luau = Bun.which("luau");
const repository = path.resolve(import.meta.dir, "../..");
interface KitRequest { args: string[]; stdin?: string; outside: boolean }
interface Exchange { ask: KitRequest; result: { status: number | null; stdout: string; stderr: string } }

for (const flavor of ["simul", "spheres"]) {
	test.skipIf(!luau)(`based-on gate oracle: ${flavor} host refreshes an unadjusted draft after its template vanishes`, () => runCases(start, 1, (_seed, trace) => {
		const f = fixture(), scratch = fs.mkdtempSync(path.join(os.tmpdir(), "simul-setup-route-"));
		try {
			const folder = f.rel("clients");
			write(path.join(folder, ".template"), "");
			const before = JSON.stringify({ version: 2, owner: "tools",
				spheres: [{ ...f.spheres[0], auto_adds: [{ kind: "marker", value: ".template" }] }, f.spheres[1]] });
			const after = JSON.stringify({ version: 2, owner: "tools", spheres: [f.spheres[1]] });
			write(f.policy, before);
			for (const dir of ["tests/helpers", "tests/samples"]) {
				fs.cpSync(path.join(repository, dir), path.join(scratch, dir), { recursive: true });
			}
			// Inject the same isolated Tern API as roster_harness.sh and host_harness.sh.
			const sources = flavor === "simul" ? ["lib", "roster.luau"] : ["lib", "spheres/lib", "spheres/host.luau"];
			for (const locus of sources) {
				const at = path.join(repository, locus);
				const files = fs.statSync(at).isDirectory() ? fs.readdirSync(at).filter(name => name.endsWith(".luau")).map(name => path.join(locus, name)) : [locus];
				for (const file of files) {
					const runtime = path.relative(path.dirname(file), "tests/helpers/focus_runtime").replace(/^(?!\.)/, "./");
					const inject = `local TestRuntime = require(${JSON.stringify(runtime)})\nsetfenv(1, setmetatable({tern=TestRuntime.tern, os=setmetatable({time=TestRuntime.time or os.time},{__index=os})},{__index=getfenv()}))\n`;
					const exports = file === "roster.luau" ? "\nreturn { init=new_roster, adopt=adopt }\n" : file === "spheres/host.luau" ? "\nreturn true\n" : "";
					write(path.join(scratch, file), inject + read(path.join(repository, file)) + exports);
				}
			}
			const replies: Exchange[] = [];
			let deleted = false;
			trace.push(`${flavor} host user opens setup and accepts the real template guess, without Adjust`);
			for (let i = 0; i < 8; i++) {
				const input = JSON.stringify({ home: f.root, policy: f.policy, folder, before, after, replies });
				let delimiter = "=";
				while (input.includes(`]${delimiter}]`)) delimiter += "=";
				const main = write(path.join(scratch, "run.luau"),
					`require("./tests/helpers/based_on_host_oracle").run(${JSON.stringify(flavor)}, [${delimiter}[${input}]${delimiter}])\n`);
				const run = Bun.spawnSync([luau!, main], { cwd: scratch, timeout: 3000 });
				assert(run.success, run.stderr.toString());
				const response = JSON.parse(run.stdout.toString()) as { done?: boolean; request?: KitRequest };
				if (response.done) {
					if (!deleted) write(f.policy, after);
					assert.equal(read(f.policy), after, "The host changed policy without a second approval");
					return;
				}
				const ask = response.request!;
				if (ask.outside && !deleted) {
					trace.push("outside deletes the guessed template", "submit from the host");
					write(f.policy, after); deleted = true;
				}
				const [command] = ask.args;
				trace.push(`real Kit ${command}${command === "apply" && replies.some(entry => entry.ask.args[0] === "apply") ? " (same obsolete draft)" : ""}`);
				const entry = flavor === "simul" ? [simul, "kit"] : [path.join(repository, "spheres/src/kit/read-cli.ts")];
				const result = Bun.spawnSync([process.execPath, ...entry, ...ask.args], { env: f.env, timeout: 3000,
					stdin: ask.stdin === undefined ? "ignore" : Buffer.from(ask.stdin) });
				replies.push({ ask, result: { status: result.exitCode, stdout: result.stdout.toString(), stderr: result.stderr.toString() } });
			}
			throw new Error("The host did not settle after the outside change");
		} finally {
			fs.rmSync(scratch, { recursive: true, force: true });
			f.close();
		}
	}), 20_000);
}
