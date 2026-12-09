import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { test } from "bun:test";
import { installedOmpVersion, matchingSdk } from "../src/kit/discover-sdk";
import { isolatedCommand } from "../src/kit/discovery-isolation";
import { expandAttachments, startupPlans } from "./based-on-attachments";
import { cases, drive, runCases } from "./based-on-oracle";
import { fixture, json, read, write, type Reply } from "./kit-engine-fixture";
import { cli as simul, git, repo } from "./move-fixture";

const { start } = cases();
const fields = ["bundles", "extensions", "skills.customDirectories"] as const;
type Setting = typeof fields[number];
type Sources = Partial<Record<Setting, string[]>>;
interface Source { setting: Setting; path: string }
interface Change extends Source { added: boolean; sphere?: string; project?: string; git?: "with" | "without"; unchecked?: boolean }
interface SourceOrder { setting: Setting; before: string[]; after: string[]; sphere?: string; project?: string; git?: "with" | "without"; unchecked?: true }

// Inputs name the fixture's matching spheres and the policy each sphere gives
// the session. This model never reads back a product plan to choose the matches.
// Compare order within each setting. The order between distinct settings
// does not affect precedence. These fixtures use only extra bundle paths.
function model(home: string, project: string, ...matches: Sources[]) {
	return fields.flatMap(setting => {
		const entries = matches.flatMap(row => row[setting] ?? []);
		const paths = setting === "bundles"
			? expandAttachments(home, project, entries.map(path => ({ path, role: "extra" })), []).map(item => item.loadPath)
			: [...new Set(entries.map(entry => path.resolve(project, entry.replace(/^~(?=$|\/)/, home))))];
		return paths.map(path => ({ setting, path }));
	});
}

function see(file: string, home: string, dir: string, expected: Source[]) {
	for (const { reader, plan } of startupPlans(file, home, dir)) {
		assert.deepEqual(fields.flatMap(setting => plan.startupSources.filter(item => item.setting === setting)), expected,
			`${reader} ordered startup sources for ${dir}`);
	}
}

function delta(before: Source[], after: Source[]): Change[] {
	const removed = before.filter(item => !after.some(next => next.setting === item.setting && next.path === item.path));
	const added = after.filter(item => !before.some(prior => prior.setting === item.setting && prior.path === item.path));
	return [...removed.map(item => ({ ...item, added: false })), ...added.map(item => ({ ...item, added: true }))];
}

function disclose(draft: Reply, expected: Change[]) {
	const actual = (draft.proposal as (Reply["proposal"] & { sourceChanges?: Change[] }))?.sourceChanges ?? [];
	const missing = expected.filter(wanted => !actual.some(found => Object.entries(wanted).every(([key, value]) =>
		found[key as keyof Change] === value)));
	assert.deepEqual(missing, [], `Review source changes: ${JSON.stringify(actual)}`);
}

const uuid = (id: number) => `00000000-0000-4000-8000-${String(id).padStart(12, "0")}`;

test("based-on source oracle: Use discloses added and removed sources for unchecked remote spheres", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const old = { extensions: [write(f.rel("outside/old.ts"), "export default () => {};\n")] };
		const next = { extensions: [write(f.rel("outside/new.ts"), "export default () => {};\n")] };
		const names = ["remote", "child"];
		json(f.policy, { version: 2, owner: "tools", spheres: [{ name: "template", template_id: uuid(5), settings: next },
			...names.map((name, i) => ({ name, template_id: uuid(i + 1), settings: old,
				auto_adds: [{ kind: "remote", value: `example.invalid/${name}` }] }))], editors: { simul: { based_on: {
				remote: { sphere: "gone", template_id: uuid(3), child_id: uuid(1) },
				child: { sphere: "remote", template_id: uuid(1), child_id: uuid(2) },
			} } } });
		for (const name of names) {
			repo(f.rel(name));
			git(f.rel(name), "remote", "add", "origin", `https://example.invalid/${name}.git`);
			see(f.policy, f.root, f.rel(name), model(f.root, f.rel(name), old));
		}
		trace.push("remote-only detached sphere and its linked child load old extension", "review Use with a template that loads a different extension; no checkout supplied");
		const review = f.plan({ op: "relink", name: "remote", template: "template" });
		const bytes = read(f.policy);
		// The source can change without any list or bundle changes.
		const third = { extensions: [write(f.rel("outside/newer.ts"), "export default () => {};\n")] };
		const changed = f.raw(); changed.spheres[0].settings = third; json(f.policy, changed);
		const outside = read(f.policy);
		assert.notEqual(outside, bytes);
		const rejected = f.cli(["apply", review.id, review.effect, "--yes"]);
		assert.equal(rejected.status, 1);
		assert.equal(read(f.policy), outside);
		const replacement = rejected.reply.draft!;
		assert(replacement && replacement.effect !== review.effect);
		f.apply(replacement);
		for (const name of names) see(f.policy, f.root, f.rel(name), model(f.root, f.rel(name), third));
		for (const [draft, candidate] of [[review, next], [replacement, third]] as const) {
			const changes = names.flatMap(sphere => delta(model(f.root, f.rel(sphere), old), model(f.root, f.rel(sphere), candidate))
				.map(change => ({ ...change, sphere, unchecked: true })));
			disclose(draft, changes);
		}
	} finally { f.close(); }
}), 15_000);

test("based-on source oracle: first Create discloses sources with and without Git", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const destination = f.rel("child"), launch = path.join(destination, "future");
		const external = f.rel("outside/custom");
		fs.mkdirSync(external, { recursive: true });
		const common = { extensions: ["z", "a"].map(name => write(f.rel(`outside/${name}.ts`), "export default () => {};\n")) };
		const onGit = { "skills.customDirectories": [external] };
		json(f.policy, { version: 2, owner: "tools", spheres: [{ name: "template", settings: common },
			{ name: "git-only", auto_adds: [{ kind: "marker", value: ".git/HEAD" }], settings: onGit }] });
		const without = model(f.root, launch, common), withGit = model(f.root, launch, common, onGit);
		trace.push("Git marker adds a skill directory", "review first linked Create for a nonexistent launch folder");
		const draft = f.plan({ op: "new-sphere", name: "child", destination, template: "template", projectFolder: launch });
		assert.equal(draft.proposal?.summary?.unknown, true);
		f.apply(draft);
		fs.mkdirSync(launch, { recursive: true });
		see(f.policy, f.root, launch, without);
		repo(launch);
		see(f.policy, f.root, launch, withGit);
		disclose(draft, [...delta(without, withGit).map(change => ({ ...change, git: "with" as const, unchecked: true })),
			...delta([], without).map(change => ({ ...change, unchecked: true }))]);
	} finally { f.close(); }
}), 15_000);

const version = installedOmpVersion(os.homedir());
const sdk = version && matchingSdk(os.homedir(), version, process.env.SIMUL_TEST_OMP_SDK_DIR);
for (const withSdk of [false, true]) test.skipIf(withSdk && (!sdk || !isolatedCommand([process.execPath])))(
	`based-on source oracle: replacement discloses edited startup sources (SDK=${withSdk})`, () => runCases(start, 1, (_seed, trace) => {
		const f = fixture();
		try {
			if (withSdk) {
				const cache = f.rel("state/simul/kit-sdk", version!);
				fs.mkdirSync(path.dirname(cache), { recursive: true });
				fs.symlinkSync(sdk!, cache);
			}
			const run = (args: string[], input?: object) => {
				const result = Bun.spawnSync([process.execPath, simul, "kit", ...args, "--json"], { env: f.env, timeout: 6000,
					stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)) });
				assert(result.stdout.length, result.stderr.toString());
				return { status: result.exitCode, reply: JSON.parse(result.stdout.toString()) as Reply };
			};
			const destination = f.rel("child"), launch = path.join(destination, "existing");
			fs.mkdirSync(launch, { recursive: true });
			const old = { extensions: [write(f.rel("outside/old.ts"), "export default () => {};\n")] };
			const next = { "skills.customDirectories": [f.rel("outside/z-custom"), f.rel("outside/a-custom")] };
			for (const dir of next["skills.customDirectories"]) fs.mkdirSync(dir, { recursive: true });
			const policy = { version: 2, owner: "tools", spheres: [{ name: "template", settings: old as Sources }] };
			json(f.policy, policy);
			const request = { op: "new-sphere", name: "child", destination, projectFolder: launch, template: "template" };
			const review = run(["plan", "-"], request);
			assert.equal(review.status, 0, review.reply.refused);
			const observed = review.reply.after.projects[0] as { checked?: boolean; unchecked?: string };
			if (withSdk) assert(observed.checked, observed.unchecked);
			else assert.match(observed.unchecked ?? "", /SDK|sandbox/);
			policy.spheres[0].settings = next; json(f.policy, policy);
			const bytes = read(f.policy);
			trace.push(`review Create for existing project (SDK=${withSdk})`, "outside swaps a template's extension for two ordered skill directories", "submit the old approval");
			const rejected = run(["apply", review.reply.id, review.reply.effect, "--yes"]);
			assert.equal(rejected.status, 1);
			assert.equal(read(f.policy), bytes);
			const draft = rejected.reply.draft!;
			assert(draft && draft.effect !== review.reply.effect);
			const accepted = run(["apply", draft.id, draft.effect, "--yes"]);
			assert.equal(accepted.status, 0, accepted.reply.refused);
			assert.equal(accepted.reply.effect, draft.effect);
			const expected = model(f.root, launch, next);
			see(f.policy, f.root, launch, expected);
			disclose(draft, delta(model(f.root, launch, old), expected).map(change => ({ ...change, ...(!withSdk && { unchecked: true }) })));
		} finally { f.close(); }
	}), 25_000);

test("based-on source oracle: Adjust reviews both source directions and needs its own hash", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const destination = f.rel("child"), launch = path.join(destination, "future");
		const extensions = [write(f.rel("outside/old.ts"), "export default () => {};\n")];
		const settings = { "skills.customDirectories": [f.rel("outside/custom")] };
		fs.mkdirSync(settings["skills.customDirectories"][0], { recursive: true });
		const extra = f.rel("z-extra");
		fs.mkdirSync(extra);
		const originalBundles = [f.a, f.b, extra], bundles = [extra, f.b];
		json(f.policy, { version: 2, owner: "tools", spheres: [{ name: "template", bundles: originalBundles, settings: { extensions } }] });
		const request = { op: "new-sphere", name: "child", destination, projectFolder: launch, template: "template" };
		const prior = f.plan(request);
		trace.push("review a linked Create", "Adjust removes an inherited extension and bundle, reverses two retained bundles, and adds a skill directory");
		const changed = f.plan({ ...request, reviewFrom: prior.id, adjustFrom: prior.id,
			adjusted: { ...prior.proposal!.sphere, bundles, settings } });
		assert.notEqual(changed.effect, prior.effect);
		const before = read(f.policy);
		assert.equal(f.cli(["apply", changed.id, prior.effect, "--yes"]).status, 1);
		assert.equal(read(f.policy), before);
		f.apply(changed);
		fs.mkdirSync(launch, { recursive: true });
		const expected = model(f.root, launch, { bundles, ...settings });
		see(f.policy, f.root, launch, expected);
		disclose(changed, delta(model(f.root, launch, { bundles: originalBundles, extensions }), expected));
	} finally { f.close(); }
}), 15_000);

test("based-on source oracle: Use discloses only a change in bundle order for an unchecked remote sphere", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const launch = f.rel("remote"), old = { bundles: [f.a, f.b] }, next = { bundles: [f.b, f.a] };
		json(f.policy, { version: 2, owner: "tools", spheres: [{ name: "template", template_id: uuid(5), ...next },
			{ name: "remote", template_id: uuid(1), ...old, auto_adds: [{ kind: "remote", value: "example.invalid/remote" }] }],
			editors: { simul: { based_on: { remote: { sphere: "gone", template_id: uuid(3), child_id: uuid(1) } } } } });
		repo(launch);
		git(launch, "remote", "add", "origin", "https://example.invalid/remote.git");
		const before = model(f.root, launch, old), after = model(f.root, launch, next);
		see(f.policy, f.root, launch, before);
		assert.deepEqual(delta(before, after), []);
		trace.push("remote-only detached sphere loads [A, B]", "review Use with a template that loads [B, A]; no checkout supplied");
		const draft = f.plan({ op: "relink", name: "remote", template: "template" });
		const bytes = read(f.policy);
		assert.equal(f.cli(["apply", draft.id, "0".repeat(draft.effect.length), "--yes"]).status, 1);
		assert.equal(read(f.policy), bytes);
		f.apply(draft);
		see(f.policy, f.root, launch, after);
		const orders = (draft.proposal as Reply["proposal"] & { sourceOrders?: SourceOrder[] })?.sourceOrders ?? [];
		assert.deepEqual(orders, [{ setting: "bundles", sphere: "remote", unchecked: true,
			before: before.map(item => item.path), after: after.map(item => item.path) }]);
	} finally { f.close(); }
}), 15_000);

test("based-on source oracle: Create and its two Git forecasts disclose attachment order", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const destination = f.rel("child"), launch = path.join(destination, "project");
		fs.mkdirSync(launch, { recursive: true });
		write(path.join(launch, ".review"), "");
		const prior = [f.a, f.b], reordered = [f.b, f.a];
		json(f.policy, { version: 2, owner: "tools", spheres: [
			{ name: "template" },
			{ name: "git-first", bundles: reordered, auto_adds: [{ kind: "marker", value: ".git/HEAD" }] },
			{ name: "always", bundles: prior, auto_adds: [{ kind: "marker", value: ".review" }] },
		] });
		trace.push("unchecked project matches .review; Git adds an earlier marker match with the same bundles in reverse");
		const draft = f.plan({ op: "new-sphere", name: "child", destination, projectFolder: launch, template: "template" });
		const orders = draft.proposal!.sourceOrders!;
		assert.deepEqual(orders.find(order => order.setting === "bundles" && order.git === "with"),
			{ setting: "bundles", before: prior, after: reordered, sphere: "child", project: launch, unchecked: true, git: "with" });
		assert(draft.proposal!.gitEstimate, "The order-only Git change needs both review choices");
		f.apply(draft);
		see(f.policy, f.root, launch, model(f.root, launch, { bundles: prior }));
		repo(launch);
		see(f.policy, f.root, launch, model(f.root, launch, { bundles: reordered }));
	} finally { f.close(); }
}), 15_000);

test("based-on source oracle: replacement and Adjust sign order without changing the available paths", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const destination = f.rel("child"), launch = path.join(destination, "project");
		fs.mkdirSync(launch, { recursive: true });
		const a = write(f.rel("extra/a.ts"), "export default () => {};\n"), b = write(f.rel("extra/b.ts"), "export default () => {};\n");
		const prior = { extensions: [a, b] }, next = { extensions: [b, a] };
		json(f.policy, { version: 2, owner: "tools", spheres: [{ name: "template", settings: prior }] });
		const request = { op: "new-sphere", name: "child", destination, projectFolder: launch, template: "template" };
		const approved = f.plan(request);
		trace.push("review an existing launch folder", "an outside save changes only the template source order");
		const raw = f.raw(); raw.spheres[0].settings = next; json(f.policy, raw);
		const before = read(f.policy);
		const reply = f.cli(["apply", approved.id, approved.effect, "--yes"]);
		assert.equal(reply.status, 1);
		assert.equal(read(f.policy), before);
		const replacement = reply.reply.draft!;
		assert(replacement && replacement.effect !== approved.effect);
		const orders = (draft: Reply) => draft.proposal?.sourceOrders?.find(order => order.setting === "extensions" && !order.git);
		const scope = { sphere: "child", project: launch, unchecked: true as const };
		assert.deepEqual(orders(replacement), { setting: "extensions", before: prior.extensions, after: next.extensions, ...scope });
		trace.push("Adjust moves the same two sources back");
		const adjusted = f.plan({ ...request, reviewFrom: replacement.id, adjustFrom: replacement.id,
			adjusted: { ...replacement.proposal!.sphere, settings: prior } });
		assert.deepEqual(orders(adjusted), { setting: "extensions", before: next.extensions, after: prior.extensions, ...scope });
		assert.notEqual(adjusted.effect, replacement.effect);
		assert.equal(f.cli(["apply", adjusted.id, replacement.effect, "--yes"]).status, 1);
		assert.equal(read(f.policy), before);
		f.apply(adjusted);
		see(f.policy, f.root, launch, model(f.root, launch, prior));
	} finally { f.close(); }
}), 15_000);
