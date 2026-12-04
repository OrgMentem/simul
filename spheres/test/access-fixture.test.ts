import { expect, test } from "bun:test";
import fixture from "../../tests/fixtures/spheres/access.json";
import { itemDecision, planStartup, type Item, type ItemDecision, type Plan } from "../src/plan.ts";
import { parseSpheresFile, splitItem, type SpheresFile } from "../src/spheres-file.ts";
import { starPattern, which, type ProjectFacts } from "../src/which.ts";

function concrete(text: string): Item | null {
	const [kind, raw] = splitItem(text)!;
	if (kind === "tool" || kind === "provider") {
		const { exact } = starPattern(raw, true);
		return exact === null ? null : { kind, id: exact };
	}
	if (kind === "model") {
		if (raw.includes("*")) return null;
		const routed = /^([^/]+\/[^@]+)@.+$/.exec(raw);
		return routed ? { kind, id: routed[1], routed: raw } : { kind, id: raw };
	}
	if (kind === "skill" && /[*?\[\]{}!\\]/.test(raw)) return null;
	return { kind, id: raw };
}

function projectFacts(root: string, key: string, remotes: string[] = []) {
	const paths = root === key ? [root] : [root, key];
	return { anchors: paths, project_keys: paths, remotes, kata_project: null };
}

function decisions(file: SpheresFile, facts: ProjectFacts & { anchors: string[] }, home: string) {
	const { deny, allow } = which(facts, file, home);
	let startup: Plan | undefined;
	return (item: Item): ItemDecision => {
		const result = itemDecision(file, allow, deny, item);
		if (item.kind !== "skill") return result;
		startup ??= planStartup({
			spheresFile: file, anchors: facts.anchors, project: facts, home,
			read: () => undefined, refuse: () => null, isDir: () => false, pathKey: path => path,
		});
		for (const { list, setting, value } of startup.sources.remove) {
			if ((setting === "disabledExtensions" && value === `skill:${item.id}`) ||
				(setting === "skills.ignoredSkills" && new Bun.Glob(value).match(item.id)))
				return { open: false, reason: deny.includes(list) ? "deny" : "restricted", list };
		}
		return result.open ? result : { open: true, reason: "unlisted", list: null };
	};
}

function patternTakes(file: SpheresFile, list: string, pattern: string, item: Item): boolean {
	const [kind, id] = splitItem(pattern)!;
	if (kind === "skill") return item.kind === kind && (/[*?[]/.test(id) ? new Bun.Glob(id).match(item.id) : id === item.id);
	const single = { ...file, lists: { [list]: { restricted: false, items: [pattern] } } };
	return itemDecision(single, [], [list], item).reason === "deny";
}

for (const c of fixture.cases) test(`access: ${c.name}`, () => {
	const home = fixture.home;
	const before = parseSpheresFile(JSON.stringify(c.before), home);
	const after = parseSpheresFile(JSON.stringify(c.after), home);
	if (!before.present || !after.present) throw new Error("invalid access fixture");
	const texts = new Set([before, after].flatMap(file => Object.values(file.lists).flatMap(list => list.items)));
	const opened = new Map<string, string[]>();
	const witnesses = new Map<string, Item[]>();
	const incompleteRoots = new Set<string>();
	const unknown = new Map<string, { list: string; item: Item }[]>();
	for (const { key, remotes, incomplete, identity_incomplete, root = key } of c.projects) {
		if (incomplete || identity_incomplete || c.policy_paths_unknown) {
			incompleteRoots.add(root);
			continue;
		}
		const facts = projectFacts(root, key, remotes);
		const was = decisions(before, facts, home);
		const now = decisions(after, facts, home);
		const items: Item[] = [];
		witnesses.set(root, items);
		for (const text of texts) {
			const item = concrete(text);
			if (!item) continue;
			const prior = was(item);
			if (prior.reason !== "deny" || !now(item).open) continue;
			items.push(item);
			const id = JSON.stringify([prior.list, text]);
			const keys = opened.get(id);
			if (keys) keys.push(root);
			else opened.set(id, [root]);
		}
	}
	for (const probe of c.probes ?? []) {
		const root = probe.root ?? probe.key;
		const facts = projectFacts(root, probe.key, probe.remotes);
		const item = concrete(probe.item)!;
		const prior = decisions(before, facts, home)(item);
		const later = decisions(after, facts, home)(item);
		expect([prior.reason, later.reason]).toEqual([probe.was, probe.now]);
		if (prior.reason === "deny" && later.open) {
			witnesses.get(root)?.push(item);
			if (incompleteRoots.has(root)) {
				const found = unknown.get(root) ?? [];
				found.push({ list: prior.list!, item });
				unknown.set(root, found);
			}
		}
	}
	const expectedOpen = c.expect.filter(([, , state]) => state === "opened");
	const uncertain = c.expect.filter(([, , state]) => state === "uncertain");
	const actual = [...opened].sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0).flatMap(([id, keys]) => {
		const [list, text] = JSON.parse(id);
		const [, , , ...expectedKeys] = expectedOpen.find(([l, t]) => l === list && t === text) ?? [];
		const reported = keys.filter(key => {
			if (expectedKeys.includes(key)) return true;
			// If Luau declines to prove a concrete opening, its warning
			// must still cover it.
			const item = concrete(text)!;
			expect(uncertain.some(([l, pattern, , ...roots]) => l === list && roots.includes(key) &&
				patternTakes(before, list, pattern, item))).toBe(true);
			return false;
		});
		return reported.length ? [[list, text, "opened", ...reported.sort()]] : [];
	});
	expect(actual).toEqual(expectedOpen);
	expect([...unknown.keys()].sort()).toEqual((c.unknown ?? []).map(e => e.root));
	for (const { root, lists } of c.unknown ?? []) {
		const probes = unknown.get(root)!;
		for (const { list, patterns } of lists) {
			for (const text of patterns) {
				expect(before.lists[list].items).toContain(text);
				expect(probes.some(p => p.list === list && patternTakes(before, list, text, p.item))).toBe(true);
			}
		}
		for (const { list, item } of probes) {
			const patterns = lists.find(l => l.list === list)?.patterns ?? [];
			expect(patterns.some(pattern => patternTakes(before, list, pattern, item))).toBe(true);
		}
	}
	for (const [list, text, state, ...keys] of c.expect) {
		if (state !== "uncertain") continue;
		// The CLI decides about actual items, not possible ones. Check that
		// each uncertain pattern has a concrete counterexample to safety.
		expect(before.lists[list].items).toContain(text);
		for (const key of keys)
			expect(witnesses.get(key)?.some(item => patternTakes(before, list, text, item))).toBe(true);
	}
});
