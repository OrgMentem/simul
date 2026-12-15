import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { inspect } from "node:util";
import { resolveBasedOn } from "../src/based-on";
import { editSpheresFile } from "../src/edit";
import { kitWriteCli } from "../src/kit/engine/cli";
import { readActivePolicy } from "../src/kit/deny-policy";
import { projectKit, scanKit } from "../src/kit/scan";
import { itemDecision, planStartup, type Plan } from "../src/plan";
import { readSpheresFile, type Raw } from "../src/spheres-file";
import { which } from "../src/which";
import { fixture, json, read, write, type Reply } from "./kit-engine-fixture";

// This model works with sphere objects and user choices, not materialized rows or
// resolver output. UUIDs, JSON fields, and journal IDs belong to the test driver.
const fields = ["bundles", "allow", "deny"] as const;
type Field = typeof fields[number];
type Policy = Record<Field, string[]> & { modes: string[]; settings: Raw };
type Choice = { on?: string[]; off?: string[]; first?: string[] };
type Exceptions = Partial<Record<Field, Choice>>;
type Sphere = { id: number; name: string; dir: string; local: Policy; link?: Link };
type Link = { target: Sphere; choices: Exceptions };
type Startup = Pick<Plan, "bundles" | "allow" | "deny" | "spheres">;
type Observer = (dir: string, tools: string[]) => Promise<Startup & { tools: Record<string, boolean> }>;
const uuid = (id: number) => `00000000-0000-4000-8000-${id.toString().padStart(12, "0")}`;
const lists = {
	private: { restricted: true, items: ["tool:write"] }, audit: { restricted: true, items: ["tool:edit"] },
	closed: { items: ["tool:grep", "tool:write"] }, quiet: { items: ["tool:read"] },
};
const probes = ["write", "edit", "grep", "read", "list"];
function policy(bundles: string[] = [], allow: string[] = [], deny: string[] = [], modes: string[] = [], settings: Raw = {}): Policy {
	return { bundles, allow, deny, modes, settings };
}
function policyOf(row: Raw): Policy {
	const [bundles, allow, deny, modes] = [...fields, "modes"].map(field => (row[field] ?? []) as string[]);
	return policy(bundles, allow, deny, modes, (row.settings ?? {}) as Raw);
}
const own = (node: Sphere) => path.join(node.dir, ".agents");
const merge = (basis: string[], change: Choice = {}) => {
	const selected = new Set(basis.filter(value => !change.off?.includes(value)).concat(change.on ?? []));
	const first = (change.first ?? []).filter(value => selected.delete(value));
	return first.concat([...selected]);
};
class Model {
	readonly nodes: Sphere[] = [];
	constructor(readonly directory: (id: number) => string) {}
	add(id: number, name: string, local = policy(), link?: Link) {
		const sphere = { id, name, dir: this.directory(id), local, link };
		this.nodes.push(sphere);
		return sphere;
	}
	remove(node: Sphere) { this.nodes.splice(this.nodes.indexOf(node), 1); }
	effective(node: Sphere, path: Sphere[] = []): Policy {
		if (path.includes(node)) throw new Error("cycle");
		const link = node.link;
		if (!link || !this.nodes.includes(link.target)) return node.local;
		const parent = this.effective(link.target, [...path, node]);
		return policy(merge([own(link.target), ...parent.bundles], link.choices.bundles),
			merge(parent.allow, link.choices.allow), merge(parent.deny, link.choices.deny), parent.modes, parent.settings);
	}
	publish() {
		for (const [node, effective] of this.nodes.map(node => [node, this.effective(node)] as const)) node.local = effective;
	}
}

const row = (node: Sphere) => ({ name: node.name, projects_folder: node.dir, template_id: uuid(node.id), ...node.local });
function wireLink(node: Sphere) {
	const { target, choices } = node.link!;
	const overrides = Object.fromEntries(Object.entries(choices).map(([field, choice]) => [field, {
		add: choice.on, remove: choice.off, order: choice.first,
	}]));
	return { sphere: target.name, template_id: uuid(target.id), child_id: uuid(node.id), overrides };
}

// Separate random draws from the driver, so a refusal does not change later seeds.
function random(seed: number) {
	let state = seed | 0;
	return (limit: number) => {
		// Mix the high bits so adjacent replay seeds also vary the chain depth.
		state = (state + 0x9e3779b9) | 0;
		const high = Math.imul(state ^ state >>> 16, 0x21f0aaad);
		const low = Math.imul(high ^ high >>> 15, 0x735a2d97);
		return Math.floor(((low ^ low >>> 15) >>> 0) / 0x100000000 * limit);
	};
}
export function cases(key = "SIMUL_BASED_ON_CASES", fallback = 6) {
	const start = Number(process.env.SIMUL_BASED_ON_SEED ?? 741893);
	const count = Number(process.env[key] ?? fallback);
	assert(Number.isSafeInteger(start) && start >= 0 && start <= 0xffffffff, "Invalid oracle seed");
	assert(Number.isSafeInteger(count) && count > 0 && count <= 100000, "Invalid oracle count");
	return { start, count };
}

export async function runCases(start: number, count: number, run: (seed: number, trace: string[]) => void | Promise<void>) {
	let failures = 0;
	for (let i = 0; i < count; i++) {
		const seed = (start + i) >>> 0;
		const trace: string[] = [];
		try { await run(seed, trace); }
		catch (error) {
			failures++;
			// The stack and fields too: a failed assert can have an empty message.
			console.error(`based-on oracle seed=${seed} trace=${trace.join(" → ")}\n${inspect(error)}`);
		}
	}
	assert.equal(failures, 0, `based-on oracle: ${failures} failures in ${count} sequences from seed ${start}`);
}

export function drive() {
	const f = fixture();
	const env = { ...f.env, SIMUL_SPHERES: undefined, SIMUL_SPHERES_TEST_FAULT: undefined, SIMUL_KIT_TEST_CRASH: undefined };
	const saved = new Map<string, string | undefined>();
	function remember(key: string, value: string | undefined) {
		if (!saved.has(key)) saved.set(key, process.env[key]);
		if (value === undefined) delete process.env[key]; else process.env[key] = value;
	}
	// Set only the fixture's overrides, not every environment variable.
	for (const key of ["HOME", "XDG_CONFIG_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME", "OMP_PROFILE", "PI_CODING_AGENT_DIR",
		"SIMUL_SPHERES", "SIMUL_SPHERES_TEST_FAULT", "SIMUL_KIT_TEST_CRASH", "SIMUL_SPHERES_STARTUP", "SIMUL_SPHERES_MODULES"]) {
		remember(key, env[key as keyof typeof env]);
	}
	const raw = () => JSON.parse(read(f.policy)) as Raw & { spheres: Raw[]; editors: { simul: { based_on: Record<string, Raw> } } };
	const readRow = (name: string) => raw().spheres.find(row => row.name === name)!;
	function cli(command: string[], request?: unknown) {
		const args = request === undefined ? command : [...command, json(f.rel("request.json"), request)];
		const prior = console.log;
		let reply: Reply | undefined;
		console.log = (text: string) => { reply = JSON.parse(text) as Reply; };
		try {
			const status = kitWriteCli(args, scanKit, (scan, dir, planned, files, forecast) => projectKit(scan, dir, planned, undefined, forecast === "init"));
			assert(reply, `No response from kit ${command[0]}`);
			return { status, reply };
		} finally { console.log = prior; }
	}
	function ok(command: string[], request?: unknown) {
		const result = cli(command, request);
		assert.equal(result.status, 0, result.reply.refused);
		return result.reply;
	}
	function plan(request: Raw) {
		const before = read(f.policy);
		const result = ok(["plan"], request);
		assert.equal(read(f.policy), before, "Planning published policy");
		return result;
	}
	const apply = (plan: Reply) => {
		const result = ok(["apply", plan.id, plan.effect, "--yes"]);
		assert.equal(result.phase, "done");
		assert.equal(result.effect, plan.effect);
	};
	function edit(candidate: Raw, competing?: Raw) {
		json(f.rel("draft.json"), candidate);
		if (competing) json(f.rel("competing.json"), competing);
		const script = write(f.rel("editor.sh"), `#!/bin/sh\ncp "$HOME/draft.json" "$1"\n${competing ? 'cp "$HOME/competing.json" "$XDG_CONFIG_HOME/simul/spheres.json"\n' : ""}`);
		let error = "";
		const status = editSpheresFile({ file: f.policy, home: f.root, editsDir: f.rel("edits"), env: { ...f.env, VISUAL: undefined, EDITOR: `/bin/sh ${script}` },
			out() {}, err(line) { error += `${line}\n`; } });
		return { status, error };
	}
	return { ...f, cli, ok, plan, apply, edit, raw, readRow, close() {
		for (const [key, value] of saved) {
			if (value === undefined) delete process.env[key]; else process.env[key] = value;
		}
		f.close();
	}, crash: f.cli };
}
type Driver = ReturnType<typeof drive>;

function setup(f: Driver, depth: number) {
	const model = new Model(id => f.rel(`p${id}`));
	const a = model.add(1, "a", policy([f.a, f.b], ["private"], ["closed"], ["Work"], { "skills.ignoredSkills": ["draft-*"] }));
	const b = model.add(2, "b", policy([f.b], ["audit"], ["quiet"], ["Read"]));
	let parent = a;
	for (let i = 0; i < depth; i++) {
		parent = model.add(3 + i, `link${i}`, policy(), { target: parent, choices: i % 2 === 0 ? { deny: { on: ["quiet"] } } : {} });
	}
	for (const node of model.nodes) fs.mkdirSync(own(node), { recursive: true });
	model.publish();
	json(f.policy, { version: 2, owner: "tools", spheres: model.nodes.map(row), lists,
		editors: { simul: { based_on: Object.fromEntries(model.nodes.filter(node => node.link).map(node => [node.name, wireLink(node)])) } } });
	return { model, a, b, parent };
}

async function check(f: Driver, model: Model, observer?: Observer) {
	const resolved = resolveBasedOn(f.raw(), f.root);
	const cli = readSpheresFile(f.policy, f.root);
	const startup = readActivePolicy(f.policy, f.root, () => f.env.PI_CODING_AGENT_DIR).policy;
	assert(cli.present && startup.present, "The policy is not readable");
	assert.deepEqual(resolved.problems, []);
	assert.deepEqual(cli.problems, []);
	assert.deepEqual(startup.problems, []);
	const rows = resolved.raw.spheres as Raw[];
	assert.deepEqual(rows.map(row => row.name).sort(), model.nodes.map(node => node.name).sort());
	for (const node of model.nodes) {
		const expected = model.effective(node);
		const label = `effective ${node.name}`;
		const liveLink = node.link !== undefined && model.nodes.includes(node.link.target);
		for (const links of [resolved.states, cli.links, startup.links])
			assert.equal(links[node.name]?.state === "linked", liveLink, `link ${node.name}`);
		assert.deepEqual(policyOf(rows.find(row => row.name === node.name)!), expected, `resolver ${label}`);
		assert.deepEqual(policyOf(cli.spheres.find(row => row.name === node.name) as unknown as Raw), expected, `CLI ${label}`);
		assert.deepEqual(policyOf(startup.spheres.find(row => row.name === node.name) as unknown as Raw), expected, `omp reader ${label}`);
		const observed = which([node.dir], cli, f.root);
		assert.deepEqual(observed, { in_sphere: node.name, spheres: [node.name], allow: expected.allow, deny: expected.deny });
		const facts = { anchors: [node.dir], project_keys: [node.dir], remotes: [], kata_project: null };
		const planned = planStartup({ spheresFile: startup, anchors: facts.anchors, project: facts, home: f.root,
			read: () => undefined, refuse: () => null, pathKey: dir => dir, isDir: dir => fs.existsSync(dir) });
		const bundles = [...new Set([own(node), ...expected.bundles])].filter(dir => fs.existsSync(dir));
		const startupExpected = { bundles, allow: expected.allow, deny: expected.deny, spheres: [node.name] };
		const startupObserved = { bundles: planned.bundles, allow: planned.allow, deny: planned.deny, spheres: planned.spheres };
		assert.deepEqual(startupObserved, startupExpected, `startup ${label}`);
		const tools: Record<string, boolean> = {};
		for (const id of probes) {
			const applies = (name: string) => (lists[name as keyof typeof lists]?.items ?? []).includes(`tool:${id}`);
			const restricted = Object.entries(lists).filter(([, list]) => "restricted" in list).some(([name]) => applies(name));
			const open = !expected.deny.some(applies) && (!restricted || expected.allow.some(applies));
			assert.equal(itemDecision(startup, planned.allow, planned.deny, { kind: "tool", id }).open, open, `${label} tool:${id}`);
			tools[id] = open;
		}
		if (observer) assert.deepEqual(await observer(node.dir, probes), { ...startupExpected, tools }, `extension ${label}`);
	}
}

function setRow(f: Driver, node: Sphere, fields: Partial<Policy>) {
	const data = f.raw();
	Object.assign(data.spheres.find(row => row.name === node.name)!, fields);
	return data;
}
function hand(f: Driver, node: Sphere, fields: Partial<Policy>) {
	json(f.policy, setRow(f, node, fields));
	Object.assign(node.local, fields);
}
function savedEdit(f: Driver, candidate: Raw) {
	const result = f.edit(candidate);
	assert.equal(result.status, 0, result.error);
}

export async function graphSequence(seed: number, trace: string[], observer?: Observer) {
	const f = drive(), pick = random(seed);
	try {
		const { model, a, b, parent } = setup(f, pick(4));
		const step = async (name: string) => { trace.push(name); await check(f, model, observer); };
		await step(`start chain=${model.nodes.length - 2}`);
		const request: Raw = { op: "new-sphere", name: "child", destination: f.rel("p9"), template: parent.name };
		const review = f.plan(request);
		const before = read(f.policy);
		const basis = model.effective(parent);
		const inherited = { ...basis, bundles: [own(parent), ...basis.bundles] };
		assert.deepEqual(policyOf(review.proposal!.sphere), inherited);
		const removedPath = inherited.bundles[pick(inherited.bundles.length)];
		const extra = f.rel("extra"); fs.mkdirSync(extra);
		const wantAllow = pick(2) ? ["audit"] : [];
		const extras: Exceptions = { bundles: { off: [removedPath], on: [extra] }, allow: { off: ["private"], on: wantAllow }, deny: { on: ["quiet"] } };
		const bundleOrder = inherited.bundles.filter(bundle => bundle !== removedPath).concat(extra);
		if (pick(2)) { bundleOrder.reverse(); extras.bundles!.first = bundleOrder; }
		// Quiet may already be inherited. It is a local addition only when Adjust actually changes it.
		if (inherited.deny.includes("quiet")) delete extras.deny;
		const desired = { ...inherited, bundles: bundleOrder, allow: wantAllow, deny: merge(inherited.deny, extras.deny) };
		const adjustRequest = { ...request, adjustFrom: review.id, adjusted: { ...review.proposal!.sphere, ...desired } };
		let adjusted = f.plan(adjustRequest);
		assert.deepEqual(policyOf(adjusted.proposal!.sphere), desired);
		assert.equal(read(f.policy), before);
		await step(`Adjust bundles off=${path.relative(f.root, removedPath)} on=extra order=${extras.bundles!.first ? "reverse" : "keep"}, allow=${wantAllow}, deny=quiet`);
		// Discarding a draft is Cancel: no journal operation has authority to change the file yet.
		if (pick(2)) {
			await step("Cancel Adjust without publishing");
			adjusted = f.plan(adjustRequest);
			await step("review the reopened Adjust");
		}
		const wrongHash = f.cli(["apply", adjusted.id, review.effect, "--yes"]);
		assert.equal(wrongHash.status, 1);
		assert.match(wrongHash.reply.refused!, /effect hash/);
		assert.equal(read(f.policy), before);
		await step("Apply wrong hash refused");
		// A parent edit before Create must leave the reviewed removal intact, even
		// when it is no longer needed by the replacement plan.
		hand(f, a, { allow: [], deny: [] });
		await step("outside removes template Allow and Deny");
		const changed = read(f.policy);
		const stale = f.cli(["apply", adjusted.id, adjusted.effect, "--yes"]);
		assert.equal(stale.status, 1, "Stale approval published");
		assert.match(stale.reply.refused!, /draft changed/i);
		assert.equal(read(f.policy), changed);
		const replacement = stale.reply.draft!;
		assert(replacement && replacement.effect !== adjusted.effect);
		await step("stale Apply returns replacement");
		f.apply(replacement);
		const child = model.add(9, "child", policy(), { target: parent, choices: extras });
		fs.mkdirSync(own(child), { recursive: true });
		model.publish();
		const childId = f.readRow(child.name).template_id;
		assert.match(String(childId), /^[0-9a-f-]{36}$/);
		await step("approve replacement");
		hand(f, a, { allow: ["private"], deny: ["closed"] });
		await step("outside restores template access; child keeps its exception");
		const frozen = child.local;

		const branch = seed % 6;
		if (branch === 0) {
			// A later edit to a distinct row must survive Undo.
			hand(f, b, { deny: ["closed", "quiet"] });
			await step("another window changes independent row");
			f.ok(["undo", replacement.id, "--yes"]);
			model.remove(child);
			await step("Undo New sphere");
		} else if (branch === 1) {
			const undoable = f.plan({ op: "break-link", name: child.name });
			model.publish();
			const previous = child.link;
			f.apply(undoable); child.link = undefined;
			await step("Break link");
			hand(f, a, { deny: ["quiet"] });
			await step("outside changes former template");
			f.ok(["undo", undoable.id, "--yes"]); child.link = previous;
			await step("Undo Break link");
		} else if (branch === 2) {
			// Publish the restored parent first. The edited child's stored row now
			// contains Closed, so a text editor can express its removal.
			savedEdit(f, setRow(f, b, { deny: [] })); b.local.deny = []; model.publish();
			await step("publish current inherited fields");
			// The candidate is made by a text editor, not by the reference model's resolver.
			let candidate = f.raw();
			const old = parent.name, renamed = `${old}-renamed`;
			candidate.spheres.find(row => row.name === old)!.name = renamed;
			if (candidate.editors.simul.based_on[old]) {
				candidate.editors.simul.based_on[renamed] = candidate.editors.simul.based_on[old];
				delete candidate.editors.simul.based_on[old];
			}
			candidate.editors.simul.based_on[child.name].sphere = renamed;
			candidate.spheres.find(row => row.name === child.name)!.deny = ["quiet"];
			trace.push("simul edit renames template and turns off child Closed");
			savedEdit(f, candidate);
			parent.name = renamed;
			extras.deny = { ...extras.deny, off: ["closed"] };
			model.publish();
			await step("publish rename and Off");
			candidate = f.raw();
			candidate.spheres.find(row => row.name === child.name)!.name = "renamed-child";
			candidate.editors.simul.based_on["renamed-child"] = candidate.editors.simul.based_on[child.name];
			delete candidate.editors.simul.based_on[child.name];
			savedEdit(f, candidate); child.name = "renamed-child";
			assert.equal(f.readRow(child.name).template_id, childId);
			await step("rename child; keep its identity and choices");
		} else if (branch === 3) {
			// Delete/reuse is deliberately an outside edit: no product writer sees the gap.
			const candidate = f.raw();
			const old = parent.name;
			json(f.policy, { ...candidate, spheres: candidate.spheres.filter(row => row.name !== old) });
			model.remove(parent);
			await step(`outside deletes template ${old}`);
			const returned = model.add(8, old, policy([f.b], ["private", "audit"], []));
			fs.mkdirSync(own(returned), { recursive: true });
			const outside = f.raw(); outside.spheres.push(row(returned)); json(f.policy, outside);
			await step(`outside reuses ${old} with another identity`);
			const use = f.plan({ op: "relink", name: child.name, template: returned.name });
			await step("review Use without reconnecting");
			hand(f, returned, { deny: ["closed"] });
			await step("outside changes the replacement template after Use review");
			const disk = read(f.policy);
			const refused = f.cli(["apply", use.id, use.effect, "--yes"]);
			assert.equal(refused.status, 1);
			assert.match(refused.reply.refused!, /draft changed/i);
			assert.equal(read(f.policy), disk, "Use published under the old approval");
			const reviewed = refused.reply.draft!;
			assert(reviewed && reviewed.effect !== use.effect);
			f.apply(reviewed); child.link!.target = returned; model.publish();
			await step("approve replacement Use");
			f.ok(["undo", reviewed.id, "--yes"]); child.link!.target = parent;
			// Undo restores the last published policy, not the later resolved row.
			child.local = frozen;
			await step("Undo Use restores detached policy");
			const reuseChild = f.raw();
			reuseChild.spheres = reuseChild.spheres.filter(row => row.name !== child.name);
			model.remove(child);
			const unrelated = model.add(10, child.name, policy([f.a], ["private"], ["quiet"]));
			reuseChild.spheres.push(row(unrelated)); json(f.policy, reuseChild);
			fs.mkdirSync(own(unrelated), { recursive: true });
			await step("outside reuses child name; stale link has the old child ID");
		} else if (branch === 4) {
			const next = setRow(f, child, { deny: ["closed"] });
			const rival = setRow(f, b, { allow: ["private", "audit"] });
			const conflict = f.edit(next, rival);
			assert.equal(conflict.status, 1);
			assert.match(conflict.error, /changed|review/i);
			b.local.allow = ["private", "audit"];
			await step("other writer wins text editor race; old draft did not publish");
			savedEdit(f, setRow(f, child, { deny: ["closed"] }));
			if (basis.deny.includes("quiet")) extras.deny = { off: ["quiet"] }; else delete extras.deny;
			model.publish();
			await step("retry child row edit");
		} else {
			const explicitDeny = ["private"];
			const candidate = setRow(f, child, { deny: explicitDeny });
			candidate.spheres = candidate.spheres.filter(row => row.name !== parent.name);
			trace.push("simul edit deletes the template and edits the child Deny");
			const prior = model.effective(child);
			savedEdit(f, candidate);
			model.remove(parent);
			child.local = { ...prior, deny: explicitDeny };
			await step("detached child keeps the edited Deny and the rest of its last policy");
		}
	} finally { f.close(); }
}

export async function cycleSequence(seed: number, trace: string[]) {
	const f = drive();
	try {
		const { model, a, parent } = setup(f, 1 + random(seed)(3));
		await check(f, model);
		const invalid = f.raw();
		a.link = { target: parent, choices: {} };
		invalid.editors.simul.based_on[a.name] = wireLink(a);
		trace.push(`outside link ${a.name} → ${parent.name} closes cycle`);
		assert.throws(() => model.effective(a), /cycle/);
		const before = read(f.policy);
		assert.match(f.edit(invalid).error, /based_on_cycle/);
		assert.equal(read(f.policy), before);
		json(f.policy, invalid);
		const sources = [resolveBasedOn(invalid, f.root), readSpheresFile(f.policy, f.root), readActivePolicy(f.policy, f.root, () => f.env.PI_CODING_AGENT_DIR).policy];
		for (const source of sources) assert(source.problems.some(problem => problem.code === "based_on_cycle"));
		const plan = f.cli(["plan"], { op: "new-sphere", name: "child", destination: f.rel("child"), template: parent.name });
		assert.equal(plan.status, 1);
		assert.match(plan.reply.refused!, /cycle|based on/i);
		assert.deepEqual(f.raw(), invalid);
		trace.push("outside removes cycle; read recovers");
		write(f.policy, before); delete a.link;
		await check(f, model);
	} finally { f.close(); }
}

// A text editor can save between any two UI commands. Explore those saves
// without the CLI's per-command journal sync, which the graph cases exercise.
export async function outsideSequence(seed: number, trace: string[]) {
	const f = drive(), pick = random(seed);
	try {
		const { model, a, b, parent } = setup(f, 1 + pick(4));
		trace.push(`start chain=${model.nodes.length - 2}`);
		await check(f, model);
		let replacement: Sphere | undefined;
		const name = a.name;
		for (let step = 0; step < 4 + (seed % 4); step++) {
			const action = pick(5);
			const live = model.nodes.includes(a) ? a : replacement ?? b;
			if (action === 0) {
				const allow = pick(2) ? ["private"] : ["audit", "private"];
				const deny = pick(2) ? [] : ["quiet", "closed"];
				trace.push(`outside edits ${live.name} Allow=${allow} Deny=${deny}`);
				hand(f, live, { allow, deny });
			} else if (action === 1) {
				const allow = pick(2) ? [] : ["audit"];
				const deny = pick(2) ? [] : ["closed"];
				trace.push(`outside edits published ${parent.name} Allow=${allow} Deny=${deny}`);
				hand(f, parent, { allow, deny });
			} else if (action === 2) {
				const choices = parent.link!.choices;
				choices.bundles = { first: pick(2) ? [f.a, f.b] : [f.b, f.a], off: pick(2) ? [f.a] : [] };
				choices.deny = pick(2) ? { on: ["closed"] } : { off: ["closed"] };
				trace.push(`outside edits ${parent.name} exceptions: ${JSON.stringify(choices).replaceAll(f.root, "<root>")}`);
				const draft = f.raw();
				draft.editors.simul.based_on[parent.name] = wireLink(parent);
				json(f.policy, draft);
			} else if (action === 3) {
				const draft = f.raw();
				if (model.nodes.includes(live) && live !== b) {
					trace.push(`outside deletes ${live.name} id=${live.id}`);
					model.remove(live);
					draft.spheres = draft.spheres.filter(row => row.name !== live.name);
					replacement = undefined;
				} else {
					trace.push(`outside reuses ${name} with a new id`);
					replacement = model.add(20 + step, name, policy([f.b], ["audit"], ["quiet"]));
					draft.spheres.push(row(replacement));
					fs.mkdirSync(own(replacement), { recursive: true });
				}
				json(f.policy, draft);
			} else {
				const draft = f.raw();
				const old = live.name, renamed = `${old}-r`;
				trace.push(`outside renames ${old} to ${renamed}; retains id`);
				draft.spheres.find(row => row.name === old)!.name = renamed;
				for (const node of model.nodes) if (node.link?.target === live) draft.editors.simul.based_on[node.name].sphere = renamed;
				live.name = renamed;
				json(f.policy, draft);
			}
			await check(f, model);
		}
	} finally { f.close(); }
}
