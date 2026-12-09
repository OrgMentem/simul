import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { test } from "bun:test";
import { projectFacts } from "../src/anchors";
import { installedOmpVersion, matchingSdk } from "../src/kit/discover-sdk";
import { isolatedCommand } from "../src/kit/discovery-isolation";
import { readActivePolicy } from "../src/kit/deny-policy";
import { planStartup } from "../src/plan";
import { readSpheresFile } from "../src/spheres-file";
import { cases, drive, runCases } from "./based-on-oracle";
import { fixture, json, read, write, type Reply } from "./kit-engine-fixture";
import { cli as simul, git, repo } from "./move-fixture";

const { start } = cases();
const fields = ["bundles", "extensions", "skills.customDirectories"] as const;
type Setting = typeof fields[number];
type Sources = Partial<Record<Setting, string[]>>;
interface Source { setting: Setting; path: string }
interface Change extends Source { added: boolean; sphere?: string; project?: string; git?: "with" | "without"; unchecked?: boolean }

// Inputs name the fixture's matching spheres and the policy each sphere gives
// the session. This model never reads back a product plan to choose the matches.
// Startup combines sources, expands ~ against its host, and resolves relative
// settings against the launch folder. The same path is one source per setting.
function model(home: string, project: string, ...matches: Sources[]) {
	const found = new Map<string, Source>();
	for (const row of matches) for (const setting of fields) for (const entry of row[setting] ?? []) {
		const resolved = path.resolve(project, entry.replace(/^~(?=$|\/)/, home));
		found.set(`${setting}\0${resolved}`, { setting, path: resolved });
	}
	return found;
}

function see(file: string, home: string, dir: string, expected: ReadonlyMap<string, Source>) {
	const cli = readSpheresFile(file, home), omp = readActivePolicy(file, home, () => path.join(home, "omp")).policy;
	assert(cli.present && omp.present);
	assert.deepEqual(omp.spheres, cli.spheres);
	const facts = projectFacts(dir);
	const plan = planStartup({ spheresFile: omp, home, anchors: [...facts.anchors], project: facts,
		read: () => ({ kind: "array", value: [] }), refuse: () => null,
		isDir: file => fs.statSync(file, { throwIfNoEntry: false })?.isDirectory() === true,
		pathKey: input => path.resolve(dir, input.replace(/^~(?=$|\/)/, home)) });
	const roots: Sources[] = [{ bundles: plan.bundles }];
	for (const { id, value } of plan.sources.settings) {
		if ((id === "extensions" || id === "skills.customDirectories") && Array.isArray(value)) roots.push({ [id]: value });
	}
	assert.deepEqual(model(home, dir, ...roots), expected, `omp startup sources for ${dir}`);
}

function delta(before: ReadonlyMap<string, Source>, after: ReadonlyMap<string, Source>): Change[] {
	return [...before].filter(([key]) => !after.has(key)).map(([, item]) => ({ ...item, added: false }))
		.concat([...after].filter(([key]) => !before.has(key)).map(([, item]) => ({ ...item, added: true })));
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
		const common = { extensions: [write(f.rel("outside/common.ts"), "export default () => {};\n")] };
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
			...delta(new Map(), without).map(change => ({ ...change, unchecked: true }))]);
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
			const next = { "skills.customDirectories": [f.rel("outside/custom")] };
			fs.mkdirSync(next["skills.customDirectories"][0], { recursive: true });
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
			trace.push(`review Create for existing project (SDK=${withSdk})`, "outside swaps a template's extension for an external skill directory", "submit the old approval");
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
		json(f.policy, { version: 2, owner: "tools", spheres: [{ name: "template", bundles: [f.a], settings: { extensions } }] });
		const request = { op: "new-sphere", name: "child", destination, projectFolder: launch, template: "template" };
		const prior = f.plan(request);
		trace.push("review a linked Create", "Adjust removes the inherited extension and bundle, adds a skill directory and another bundle");
		const changed = f.plan({ ...request, reviewFrom: prior.id, adjustFrom: prior.id,
			adjusted: { ...prior.proposal!.sphere, bundles: [f.b], settings } });
		assert.notEqual(changed.effect, prior.effect);
		const before = read(f.policy);
		assert.equal(f.cli(["apply", changed.id, prior.effect, "--yes"]).status, 1);
		assert.equal(read(f.policy), before);
		f.apply(changed);
		fs.mkdirSync(launch, { recursive: true });
		const expected = model(f.root, launch, { bundles: [f.b], ...settings });
		see(f.policy, f.root, launch, expected);
		disclose(changed, delta(model(f.root, launch, { bundles: [f.a], extensions }), expected));
	} finally { f.close(); }
}), 15_000);
