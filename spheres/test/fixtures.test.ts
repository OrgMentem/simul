import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import registry from "../../tests/fixtures/spheres/spheres-file.json";
import membership from "../../tests/fixtures/spheres/membership.json";
import policy from "../../tests/fixtures/spheres/policy.json";
import migration from "../../tests/fixtures/spheres/migrate.json";
import seed from "../../tests/fixtures/spheres/seed.json";
import focus from "../../tests/fixtures/spheres/focus.json";
import folder from "../../tests/fixtures/spheres/projects-folder.json";
import {
	canonicalPath, focusLooks, focusMatches, focusMode, focusView, hasSkippedDeny, isMap, itemDecision, knownModes,
	type DegradedReason, type Item, type ModelName, type PathClass, type Plan, type Problem, type Raw, type SettingView,
	type SpheresFile, type UnavailableReason, startState, transition,
	seedMerge, startOnlyItems, unavailable, updateSpheresFile, validFocus, whichExplain, writeFocus, writeMode,
	migrateSpheresFile, modelAllowed, parseSpheresFile, planPolicy, planStartup, policyState, readSpherePolicy, Refused,
} from "../src/index.ts";

const text = (x: unknown) => x === null ? null : typeof x === "string" ? x : JSON.stringify(x);
const parse = (x: unknown, home: string) => parseSpheresFile(text(x), home);
const sorted = <T>(entries: readonly T[]) => [...entries].sort((a, b) => JSON.stringify(a).localeCompare(JSON.stringify(b)));
function scratch(run: (dir: string) => void) {
	const dir = canonicalPath(fs.mkdtempSync(path.join(os.tmpdir(), "spheres-test-")));
	try { run(dir); } finally { fs.rmSync(dir, { recursive: true, force: true }); }
}

for (const c of registry.cases) test(`spheres file: ${c.name}`, () => {
	const file = c.read_error ? unavailable("unreadable") : parse(c.file, c.home);
	const actual = file.present ? { owner: file.owner, spheres: file.spheres, placements: file.placements, lists: file.lists } : null;
	expect(file.present ? "read" : file.reason === "no file" ? "missing" : "unavailable").toBe(c.expect.state);
	expect(actual).toEqual(c.expect.parsed);
	expect(sorted(file.problems)).toEqual(sorted(c.expect.problems));
	if (c.editor_patch && c.expect.write) scratch(dir => {
		const p = path.join(dir, "spheres.json");
		if (c.file !== null) fs.writeFileSync(p, text(c.file)!);
		const { id, values } = c.editor_patch!;
		let result = "written";
		try {
			updateSpheresFile(p, existing => {
				const raw = existing ?? { version: 2, owner: "tools", spheres: [] };
				const editors = isMap(raw.editors) ? raw.editors : {};
				return { ...raw, editors: { ...editors, [id]: { ...(isMap(editors[id]) ? editors[id] : {}), ...values } } };
			});
		} catch (error) {
			if (!(error instanceof Refused) || error.code !== "owner-hand") throw error;
			result = "owner_hand";
		}
		expect({ result, file: JSON.parse(fs.readFileSync(p, "utf8")) }).toEqual(c.expect.write);
	});
});

for (const c of membership.cases) for (const q of c.queries) test(`membership: ${q.name}`, () => {
	const w = whichExplain(q.project, parse(c.file, c.home), c.home);
	expect({ holding: w.hits.map(({ name, rank }) => ({ sphere: name, rank })), display: w.in_sphere }).toEqual(q.expect);
});

for (const c of folder.cases) test(`projects folder: ${c.name}`, () => {
	const f = parse(c.file, c.home);
	expect(f.present ? f.spheres.find(s => s.name === c.sphere)?.projects_folder ?? null : null).toEqual(c.expect.projects_folder);
});

for (const c of seed.cases) test(`seed: ${c.name}`, () => {
	let raw: Raw | null = c.start;
	let result = "unchanged";
	for (const s of c.steps) {
		try {
			const merged = seedMerge(raw, s.source as "seed" | "import", s.entries, c.home);
			if (!raw || merged.changes.length) result = "written";
			raw = merged.raw;
		}
		catch (error) {
			if (!(error instanceof Refused) || error.code !== "owner-hand") throw error;
			result = "owner_hand";
		}
	}
	expect(result).toBe(c.expect.result);
	expect({ ...raw, spheres: sorted(raw?.spheres as Raw[]) }).toEqual({ ...c.expect.file, spheres: sorted(c.expect.file.spheres) });
});

for (const c of focus.cases) for (const q of c.queries) test(`focus: ${q.name}`, () => {
	let f: unknown = null;
	try { f = JSON.parse(text(q.file) ?? "null"); } catch {}
	const view = focusView(f, parse(c.spheres_file, c.home));
	const valid = validFocus(f);
	expect({ view, mode: focusMode(f), modes: knownModes(f), looks: focusLooks(f), at: valid && typeof f.at === "number" ? f.at : null, by: valid && typeof f.by === "string" ? f.by : null }).toEqual(q.expect);
	for (const card of q.cards ?? []) expect(focusMatches(view, card.display)).toBe(card.expect);
	if (q.write) scratch(dir => {
		const f = path.join(dir, "focus.json");
		if (q.file !== null) fs.writeFileSync(f, text(q.file)!);
		const w = q.write!;
		if (w.kind === "mode") writeMode(f, w.value as string, w.by, undefined, undefined, w.at * 1000);
		else writeFocus(f, w.value as string[] | null, w.by, w.at * 1000);
		expect(JSON.parse(fs.readFileSync(f, "utf8"))).toEqual(w.expect);
	});
});

// Migration cases use the two v1 fixture sources and compare their untouched bytes after each operation.
for (const c of migration.cases) for (const op of c.operations) test(`migration: ${c.name} (${op.trigger})`, () => scratch(dir => {
	const p = path.join(dir, "spheres.json");
	const real = new Map<string, string>();
	const sourcePaths: string[] = [];
	for (const [i, src] of Object.values(c.sources).entries()) {
		const loc = path.join(dir, `v1-link-${i}`);
		sourcePaths.push(loc);
		if (!src) continue;
		let target = real.get(src.path);
		if (!target) { target = path.join(dir, `v1-source-${i}`); real.set(src.path, target); fs.writeFileSync(target, src.text); }
		fs.symlinkSync(target, loc);
	}
	const origPath = (p: string) => [...real].find(([, target]) => target === p)?.[0] ?? p;
	if (c.spheres_file !== null) {
		const raw = structuredClone(c.spheres_file);
		if (typeof raw === "object" && raw.editors?.simul?.migrated_from) {
			const m = raw.editors.simul.migrated_from;
			m.path = real.get(m.path) ?? m.path;
		}
		fs.writeFileSync(p, text(raw)!);
	}
	const r = op.trigger === "focus" ? null : op.trigger === "reader" ? readSpherePolicy(p, sourcePaths, c.home) : migrateSpheresFile(p, sourcePaths, c.home, c.at);
	if (!r) writeFocus(path.join(dir, "focus.json"), ["source"], "test");
	expect(r?.effect ?? "none").toBe(op.effect);
	let raw: unknown = r?.file.present ? r.file.raw : fs.existsSync(p) ? fs.readFileSync(p, "utf8") : null;
	const expected = structuredClone(c.expect.file);
	if (isMap(raw) && isMap(raw.editors) && isMap(raw.editors.simul) && isMap(raw.editors.simul.migrated_from)) {
		const m = raw.editors.simul.migrated_from;
		m.path = origPath(m.path as string);
	}
	if (op.migrated_from && isMap(expected)) {
		const editors = isMap(expected.editors) ? expected.editors : {};
		expected.editors = { ...editors, simul: { ...(isMap(editors.simul) ? editors.simul : {}), migrated_from: op.migrated_from } };
	}
	expect(raw).toEqual(expected);
	expect(sorted(r?.report ?? [])).toEqual(sorted(c.expect.report));
	if (c.expect.state && r) {
		expect(policyState(r.file)).toEqual({ state: c.expect.state, reason: c.expect.reason });
		if (c.expect.problems) expect(sorted(r.file.problems)).toEqual(sorted(c.expect.problems));
	}
	if (c.expect.conflict_paths) expect(r?.conflict_paths?.map(origPath)).toEqual(c.expect.conflict_paths);
	if (op.warnings) expect(r?.warnings.map(w => w.split(":", 1)[0])).toEqual(op.warnings);
	expect(fs.existsSync(p)).toBe(op.effect === "written" || op.effect === "existing");
	for (const src of Object.values(c.sources)) if (src) expect(fs.readFileSync(real.get(src.path)!, "utf8")).toBe(src.text);
}));

const POLICY_SETTINGS: Record<string, SettingView["kind"]> = {
	extensions: "array", disabledProviders: "array", disabledExtensions: "array", "skills.ignoredSkills": "array", "task.disabledAgents": "array",
};
const name = (x: Item): ModelName => ({ plain: x.id, routed: x.routed ?? x.id });
interface StartupEnforcement {
	startup: {
		disabled_providers?: string[];
		model_roles?: Record<string, Item[]>;
		chains?: Record<string, Item[]>;
		current_model?: Item;
		expect: Record<string, unknown>;
		active_tools?: { before: string[]; expect: string[] };
	};
}
function enforcement(plan: Plan, file: SpheresFile, e: StartupEnforcement) {
	const s = e.startup;
	const values = Object.fromEntries([...plan.writes, ...plan.policy].map(w => [w.id, w.value]));
	const baseline = s.disabled_providers ?? [];
	const rule = planPolicy({ spheresFile: file, allow: plan.allow, deny: plan.deny, read: id => id === "disabledProviders" ? { kind: "array", value: baseline } : undefined });
	const filter = (map: Record<string, Item[]>) => Object.fromEntries(Object.entries(map).map(([key, entries]) => [key, entries.filter(x => modelAllowed(name(x), rule))]));
	const actual: Record<string, unknown> = {
		disabled_providers: rule.disabledProviders,
		model_roles: filter(s.model_roles ?? {}), chains: filter(s.chains ?? {}),
		disabled_extensions: values.disabledExtensions ?? [], ignored_skills: values["skills.ignoredSkills"] ?? [], disabled_agents: values["task.disabledAgents"] ?? [],
	};
	if (s.current_model) actual.corrected_model = modelAllowed(name(s.current_model), rule) ? s.current_model : (actual.model_roles as Record<string, Item[]>).default?.[0] ?? null;
	for (const [k, v] of Object.entries(s.expect)) expect(actual[k]).toEqual(v);
	if (s.active_tools) expect(s.active_tools.before.filter((id: string) => itemDecision(file, plan.allow, plan.deny, { kind: "tool", id }).open)).toEqual(s.active_tools.expect);
}

for (const c of policy.cases) for (const s of c.sessions) test(`policy: ${s.name}`, () => {
	let file = c.read_error ? unavailable("unreadable") : parse(c.file, c.home);
	if (!file.present && file.reason === "no file" && c.legacy_file) scratch(dir => {
		const legacy = path.join(dir, "v1.json");
		fs.writeFileSync(legacy, text(c.legacy_file)!);
		file = readSpherePolicy(path.join(dir, "spheres.json"), [legacy], c.home).file;
	});
	const settingSchema: Record<string, string> = c.setting_schema;
	const read = (id: string): SettingView | undefined => {
		const schema = settingSchema[id];
		const kind = schema === "array" || schema === "record" ? schema : schema ? "other" : POLICY_SETTINGS[id];
		return kind ? { kind, value: kind === "array" ? [] : kind === "record" ? {} : undefined } : undefined;
	};
	const plan = planStartup({ spheresFile: file, home: c.home, anchors: s.project.anchors, project: s.project, envSpheres: s.SIMUL_SPHERES ?? undefined,
		read, refuse: (k, v) => {
			const kind = Array.isArray(v) ? "array" : isMap(v) ? "record" : typeof v;
			return settingSchema[k] && settingSchema[k] !== kind ? "wrong shape" : null;
		},
		isDir: p => c.bundle_folders.includes(p) || Object.hasOwn(c.bundle_aliases ?? {}, p), pathKey: p => (c.bundle_aliases as Record<string, string> | undefined)?.[p] ?? p,
		loadedExtensions: new Set(s.enforcement?.startup?.loaded_extensions),
	});
	const reasons = new Set<UnavailableReason | DegradedReason>(plan.policyState.reason ? [plan.policyState.reason] : []);
	if (s.fault) reasons.add(s.fault as UnavailableReason | DegradedReason);
	const base = policyState(file, reasons);
	const effective = base.state === "unavailable" ? parse(null, c.home) : file;
	const enabled = base.state !== "unavailable";
	const settings = enabled ? Object.fromEntries(plan.writes.filter(w => Object.hasOwn(settingSchema, w.id) && plan.sources.settings.some(source => source.id === w.id)).map(w =>
		[w.id, w.id === "extensions" ? (w.value as string[]).filter(p => !plan.bundles.includes(p) || plan.sources.settings.some(s => s.id === "extensions" && (s.value as string[]).includes(p))) : w.value],
	)) : {};
	let state = startState(enabled ? plan.allow : [], enabled ? plan.deny : []);
	const checkItems = (items: { item: Item; expect: unknown }[] = []) => {
		for (const x of items) expect(itemDecision(effective, state.allow, state.deny, x.item)).toEqual(x.expect);
	};
	expect({ bundles: enabled ? plan.bundles : [], settings, allow: state.allow, deny: state.deny, state: base.state, reason: base.reason ?? null, problems: sorted(plan.problems) })
		.toEqual({ ...s.expect, problems: sorted(s.expect.problems as Problem[]) });
	checkItems(s.items as { item: Item; expect: unknown }[]);
	if (s.enforcement) enforcement(plan, file, s.enforcement as StartupEnforcement);
	for (const t of s.touches ?? []) {
		const w = whichExplain(t.project, file, c.home);
		const projectPath = t.project.folder.replace(/^~(?=\/)/, c.home);
		const unchanged = !t.exists || !w.spheres.length || plan.bundles.some(b => projectPath === b || projectPath.startsWith(`${b}/`));
		const cpath = { kind: unchanged ? "unchanged" : "inSphere", path: projectPath, via: null, spheres: w.spheres, allow: w.allow, deny: w.deny, denySpheres: {} } as PathClass;
		state = transition(state, [cpath], 0).state;
		if (!unchanged && hasSkippedDeny(file, state.deny, w.spheres)) reasons.add("deny_skipped");
		if ([...startOnlyItems(file, state.allow, state.deny).keys()].some(id => !plan.startOnly.has(id))) reasons.add("needs_restart");
		const status = policyState(file, reasons);
		expect({ allow: state.allow, deny: state.deny, state: status.state, reason: status.reason ?? null }).toEqual(t.expect);
		checkItems(t.items as { item: Item; expect: unknown }[]);
		const e = t.enforcement;
		if (e?.active_tools) expect(e.active_tools.before.filter(id => itemDecision(file, state.allow, state.deny, { kind: "tool", id }).open)).toEqual(e.active_tools.expect);
		if (e?.startup_only) for (const x of e.startup_only) expect(plan.startOnly.has(`${x.item.kind}:${x.item.id}`)).toBe(!x.expect.open);
		if (e?.before_tool) {
			const { tool, model: current, fallbacks, expect: wanted } = e.before_tool;
			const decision = itemDecision(file, state.allow, state.deny, { kind: "tool", id: tool });
			const model = [current, ...fallbacks].find(m => itemDecision(file, state.allow, state.deny, m as Item).open);
			const list = !decision.open ? decision.list : !model ? itemDecision(file, state.allow, state.deny, current as Item).list : null;
			expect({ refused: !decision.open || !model, model: model ?? current, ...(wanted.list !== undefined ? { list } : {}) }).toEqual(wanted);
		}
	}
});
