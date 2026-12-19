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
	test(`based-on gate oracle: adoption and Break link preserve a template's own attachment (keep_source=${keepSource})`, () => runCases(start, 1, async (_seed, trace) => {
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
			const before = read(f.policy);
			const unlink = f.plan({ op: "break-link", name: "clients" });
			trace.push("Break link must keep the same load set for the child");
			f.apply(unlink);
			assert.deepEqual(startup(f.policy, f.root, child).bundles, ordered, "Break link lost the original source");
			assert(!f.raw().editors.simul.based_on.clients, "Break link left the live link");
			const previousReader = process.env.SIMUL_KIT_PREVIOUS_READER;
			if (!keepSource && previousReader) {
				// The gate extracts the previous release's reader to a temporary path.
				const { readSpheresFile: readPrevious } = await import(previousReader);
				const prior = readPrevious(f.policy, f.root);
				assert(prior.present);
				assert.deepEqual(prior.problems, [], "The previous reader must accept the frozen policy");
				assert.deepEqual(prior.spheres.find((row: { name: string }) => row.name === "clients").bundles, [own, f.a]);
			}
			f.ok(["undo", unlink.id, "--yes"]);
			assert.equal(read(f.policy), before, "Break link Undo must restore the exact policy bytes");
			const replaced = f.raw();
			trace.push("replace the template identity without changing the adopted bundle's owner path");
			replaced.spheres.find(row => row.name === "a")!.template_id = uuid(99);
			assert.equal(f.edit(replaced).status, 0);
			assert.deepEqual(startup(f.policy, f.root, child).bundles, ordered, "Detaching when the template's ID changed lost the original source");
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
for (const deployOutside of [false, true]) test.skipIf(!chez)(`based-on gate oracle: Put back before deploy intent (outside deployment=${deployOutside})`, () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const root = f.rel("chez-source"), destination = f.rel("config"), folder = f.rel("child");
		const config = { binary: chez, source: root, destination, config: write(f.rel("chez-conf/config.toml"), ""),
			state: f.rel("chez-state.db"), cache: f.rel("chez-cache") };
		const source = json(f.rel("chez-source/simul/spheres.json"), { version: 2, owner: "hand", lists: {}, spheres: f.spheres });
		const deploy = () => {
			const run = Bun.spawnSync([chez!, "-S", root, "-D", destination, "-c", config.config,
				"--persistent-state", config.state, "--cache", config.cache, "--refresh-externals=never", "--no-tty",
				"apply", "--error-on-conflict", f.policy], { env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
			assert(run.success, run.stderr.toString());
		};
		deploy();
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
		const patched = read(source), folderInode = fs.statSync(folder).ino;
		if (deployOutside) {
			trace.push("outside chezmoi deploys the patched source");
			deploy();
			assert.equal(read(f.policy), patched);
		}
		trace.push("choose Put back");
		if (!deployOutside) assert(f.ok(["recover", plan.id]).actions?.includes("put-back"));
		const recovery = f.cli(["recover", plan.id, "put-back", "--yes"]);
		if (deployOutside && recovery.status !== 0) {
			assert.match(recovery.reply.refused!, /deploy|source|spheres\.json/i);
			assert.equal(read(source), patched, "A refusal changed the source");
			assert.equal(read(f.policy), patched, "A refusal changed the deployed policy");
			assert.equal(fs.statSync(folder).ino, folderInode, "A refusal changed the created folder");
			return;
		}
		assert.equal(recovery.status, 0, recovery.reply.refused);
		assert.equal(read(source), original);
		assert.equal(read(f.policy), original, "Put back reported success but left the deployed sphere live");
		if (!deployOutside) assert.equal(fs.statSync(f.policy).ino, target.ino, "A deployment replaced the old target");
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
// A Spheres review checks the project in two isolated omp starts: about 1 s alone, 2-5 s
// with 12-20 copies of these cases at once, and 11.6 s at worst. So the processes of a host
// case share one deadline, which only stops a hung process; the case has the gate's 30 s.
const hostCaseMs = 28_000;
function child(label: string, deadline: number, argv: string[], options: { cwd?: string; env?: typeof process.env; stdin?: string } = {}) {
	const started = performance.now();
	const run = Bun.spawnSync(argv, { cwd: options.cwd, env: options.env, stdin: options.stdin === undefined ? "ignore" : Buffer.from(options.stdin),
		timeout: Math.max(1, Math.floor(deadline - started)) });
	// A stopped process has no reply for the host to replay.
	if (run.signalCode) throw new Error(`${label} ${run.exitedDueToTimeout ? "was still running at the case deadline" : `ended on ${run.signalCode}`}`
		+ ` after ${Math.round(performance.now() - started)} ms\nstdout: ${run.stdout}\nstderr: ${run.stderr}`);
	return run;
}

for (const flavor of ["simul", "spheres"]) for (const outsideEdit of ["delete", "claim", "same"]) {
	const action = outsideEdit === "delete" ? "refreshes an unadjusted draft after template deletion" :
		outsideEdit === "claim" ? "opens its first Adjust after a folder claim" : "opens Adjust when another window claimed the folder with the same name";
	test.skipIf(!luau)(`based-on gate oracle: ${flavor} ${action}`, () => runCases(start, 1, (_seed, trace) => {
		const deadline = performance.now() + hostCaseMs;
		const f = fixture(), scratch = fs.mkdtempSync(path.join(os.tmpdir(), "simul-setup-route-"));
		try {
			const folder = f.rel("clients");
			write(path.join(folder, ".template"), "");
			const initial = { version: 2, owner: "tools",
				spheres: [{ ...f.spheres[0], auto_adds: [{ kind: "marker", value: ".template" }] }, f.spheres[1]] };
			const before = JSON.stringify(initial);
			let after = JSON.stringify({ ...initial, spheres: outsideEdit === "delete" ? [f.spheres[1]] :
				[...initial.spheres, { name: "rival", projects_folder: folder }] });
			write(f.policy, before);
			// Bun's recursive cpSync fails on nested directories on NFS.
			const tests = path.join(scratch, "tests");
			fs.mkdirSync(tests);
			const copy = child("Copy host fixtures", deadline, ["cp", "-R", "tests/helpers", "tests/samples", tests], { cwd: repository });
			assert(copy.success, `Cannot copy host fixtures: ${copy.stderr}`);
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
			let outsideWritten = false;
			trace.push(`${flavor} host user opens setup and accepts the real template guess, without Adjust`);
			for (let i = 0; i < 8; i++) {
				const input = JSON.stringify({ home: f.root, policy: f.policy, folder, before, after, replies, outsideEdit });
				let delimiter = "=";
				while (input.includes(`]${delimiter}]`)) delimiter += "=";
				const main = write(path.join(scratch, "run.luau"),
					`require("./tests/helpers/based_on_host_oracle").run(${JSON.stringify(flavor)}, [${delimiter}[${input}]${delimiter}])\n`);
				const run = child("The luau host", deadline, [luau!, main], { cwd: scratch });
				assert(run.success, `The luau host exited with status ${run.exitCode}\n${run.stderr}`);
				const response = JSON.parse(run.stdout.toString()) as { done?: boolean; request?: KitRequest };
				if (response.done) {
					assert(outsideWritten, "The host never reached a review");
					assert.equal(read(f.policy), after, "The host changed policy without a second approval");
					return;
				}
				const ask = response.request!;
				assert.equal(ask.outside, outsideWritten, "The host changed steps before the outside edit");
				const [command] = ask.args;
				trace.push(`real Kit ${command}${command === "apply" && replies.some(entry => entry.ask.args[0] === "apply") ? " (same obsolete draft)" : ""}`);
				const entry = flavor === "simul" ? [simul, "kit"] : [path.join(repository, "spheres/src/kit/read-cli.ts")];
				const result = child(`Kit ${command}`, deadline, [process.execPath, ...entry, ...ask.args], { env: f.env, stdin: ask.stdin });
				replies.push({ ask, result: { status: result.exitCode, stdout: result.stdout.toString(), stderr: result.stderr.toString() } });
				if (command === "plan" && !outsideWritten && result.success) {
					assert.equal(read(f.policy), before, "Review changed policy");
					if (outsideEdit === "same") {
						const request = JSON.parse(ask.stdin!);
						trace.push(`another window Creates ${request.name} in the same folder`);
						// Only the other window's row is under test, not its review. Kit's write engine
						// writes the row without the review's omp project check.
						const claim = f.ok(["plan", "-"], { ...request, template: null });
						f.ok(["apply", claim.id, claim.effect, "--yes"]);
						after = read(f.policy);
						trace.push("press Create, then first Adjust");
					} else {
						trace.push(outsideEdit === "delete" ? "outside deletes the guessed template; press Create" :
							"outside assigns the folder to rival; press Create, then first Adjust");
						write(f.policy, after);
					}
					outsideWritten = true;
				}
			}
			throw new Error("The host did not settle after the outside change");
		} finally {
			fs.rmSync(scratch, { recursive: true, force: true });
			f.close();
		}
	}), hostCaseMs + 2_000);
}

test("based-on gate oracle: an explicit adopted path does not act like the template's own bundle", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const original = path.join(f.aProject, ".agents"), adopted = f.rel("config/simul/kit/bundles/a");
		skill(original, "sample");
		json(f.policy, { version: 2, owner: "tools", spheres: [f.spheres[0], { ...f.spheres[1], bundles: [original] }] });
		const setup = diskKit(f, ["plan", "-"], { op: "setup-folder" });
		diskKit(f, ["apply", setup.id, setup.effect, "--yes"]);
		diskKit(f, ["consent", "grant", "-", "--yes"], { target: original });
		const adoption = diskKit(f, ["plan", "-"], { op: "adopt-bundle", path: original });
		diskKit(f, ["apply", adoption.id, adoption.effect, "--yes"]);
		write(path.join(original, "rules/local.md"), "---\nalwaysApply: true\n---\nOwn folder only.\n");
		trace.push("b uses a/.agents explicitly, without a link", "adopt a/.agents with keep_source false", "add local rule to the original");
		assert.deepEqual(startup(f.policy, f.root, f.aProject).bundles, [original, adopted, f.a]);
		assert.deepEqual(startup(f.policy, f.root, f.bProject).bundles, [adopted], "The explicit path leaked the original bundle");
	} finally { f.close(); }
}), 15_000);

for (const laterException of [false, true]) test(`based-on gate oracle: Undo adoption follows a renamed template (later link edit=${laterException})`, () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const original = path.join(f.aProject, ".agents"), child = f.rel("child"), adopted = f.rel("config/simul/kit/bundles/a");
		const item = skill(original, "sample"), bytes = read(item);
		const created = diskKit(f, ["plan", "-"], { op: "new-sphere", name: "child", template: "a", destination: child, createFolder: true });
		diskKit(f, ["apply", created.id, created.effect, "--yes"]);
		const setup = diskKit(f, ["plan", "-"], { op: "setup-folder" });
		diskKit(f, ["apply", setup.id, setup.effect, "--yes"]);
		diskKit(f, ["consent", "grant", "-", "--yes"], { target: original });
		const adoption = diskKit(f, ["plan", "-"], { op: "adopt-bundle", path: original });
		diskKit(f, ["apply", adoption.id, adoption.effect, "--yes"]);
		const raw = JSON.parse(read(f.policy)), id = raw.spheres[0].template_id;
		raw.spheres[0].name = "renamed";
		raw.editors.simul.based_on.child.sphere = "renamed";
		raw.editors.simul.adopted_bundles.a.sphere = "renamed";
		trace.push("create a linked child; adopt the template's own bundle", "rename the template and update its references");
		const renamed = f.edit(raw);
		assert.equal(renamed.status, 0, renamed.error);
		if (laterException) {
			const competing = f.raw();
			competing.editors.simul.based_on.child.overrides = { bundles: { remove: [original] } };
			json(f.policy, competing);
			trace.push("another window adds a local bundle Off");
		}
		const before = read(f.policy);
		trace.push("Undo adoption");
		const undo = f.crash(["undo", adoption.id, "--yes"]);
		if (laterException) {
			assert.equal(undo.status, 1);
			assert.match(undo.reply?.refused ?? "", /policy now loads different items|spheres\.json/i);
			assert.equal(read(f.policy), before);
			assert(fs.statSync(adopted).isDirectory());
			assert(fs.lstatSync(path.join(original, "skills")).isSymbolicLink());
		} else {
			assert.equal(undo.status, 0, undo.reply?.refused);
			assert(!fs.existsSync(adopted));
			assert(!fs.lstatSync(path.join(original, "skills")).isSymbolicLink());
			assert.equal(read(item), bytes);
			assert.equal(f.readRow("renamed").template_id, id);
			assert.equal(f.raw().editors.simul.based_on.child.sphere, "renamed");
			assert.deepEqual(startup(f.policy, f.root, child).bundles, [original, f.a]);
		}
	} finally { f.close(); }
}), 15_000);

test("based-on gate oracle: a canceled Create does not make Move write a hand-owned policy", () => runCases(start, 1, (_seed, trace) => {
	const f = moveFixture();
	try {
		const spheres = [{ name: "template", projects_folder: path.join(f.home, "templates") }];
		put(f.spheres, { version: 2, owner: "tools", spheres });
		const request = { op: "new-sphere", name: "child", template: "template", destination: path.join(f.from, "child"), createFolder: true };
		const review = Bun.spawnSync([process.execPath, simul, "kit", "plan", "-", "--json"], { env: f.env,
			stdin: Buffer.from(JSON.stringify(request)), timeout: 5000 });
		assert(review.success, review.stdout.toString() || review.stderr.toString());
		assert.equal(JSON.parse(review.stdout.toString()).phase, "planned");
		trace.push("plan linked child inside folder, then cancel without Apply", "outside switches policy owner to hand");
		put(f.spheres, { version: 2, owner: "hand", spheres });
		const before = read(f.spheres), inode = fs.statSync(f.from).ino;
		trace.push("plan and apply the enclosing move");
		const move = f.plan();
		assert.equal(move.refuse, null);
		const result = f.apply(move, "move-after-cancel");
		assert(result.moved && result.failed.length === 0, JSON.stringify(result));
		assert.equal(read(f.spheres), before);
		assert.equal(fs.statSync(f.to).ino, inode);
		assert(!fs.existsSync(request.destination));
	} finally { f.cleanup(); }
}), 15_000);
