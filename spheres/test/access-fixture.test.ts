import { expect, test } from "bun:test";
import fixture from "../../tests/fixtures/spheres/access.json";
import { itemDecision, startOnlyItems, type Item, type ItemDecision } from "../src/plan.ts";
import { parseSpheresFile, splitItem, type SpheresFile } from "../src/spheres-file.ts";
import { starPattern, which, type Which } from "../src/which.ts";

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
	if (kind === "skill" && /[*?[]/.test(raw)) return null;
	return { kind, id: raw };
}

function projectFacts(root: string, key: string, remotes: string[] = []) {
	const paths = root === key ? [root] : [root, key];
	return { anchors: paths, project_keys: paths, remotes, kata_project: null };
}

function decision(file: SpheresFile, { allow, deny }: Which, item: Item): ItemDecision {
	const result = itemDecision(file, allow, deny, item);
	if (!result.open || item.kind !== "skill") return result;
	// At startup, ignoredSkills closes a restricted skill glob unless an
	// allowed list names the same glob. Concrete itemDecision does not do this.
	for (const [text, { list }] of startOnlyItems(file, allow, deny)) {
		const [kind, pattern] = splitItem(text)!;
		if (kind === "skill" && /[*?[]/.test(pattern) && new Bun.Glob(pattern).match(item.id))
			return { open: false, reason: "restricted", list };
	}
	return result;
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
		const was = which(facts, before, home);
		const now = which(facts, after, home);
		const items: Item[] = [];
		witnesses.set(root, items);
		for (const text of texts) {
			const item = concrete(text);
			if (!item) continue;
			const prior = decision(before, was, item);
			if (prior.reason !== "deny" || !decision(after, now, item).open) continue;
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
		const was = which(facts, before, home);
		const now = which(facts, after, home);
		const prior = decision(before, was, item);
		const later = decision(after, now, item);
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
	const actual = [...opened].sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0).map(([id, keys]) => {
		const [list, text] = JSON.parse(id);
		return [list, text, "opened", ...keys.sort()];
	});
	expect(actual).toEqual(c.expect.filter(([, , state]) => state === "opened"));
	expect([...unknown.keys()].sort()).toEqual((c.unknown ?? []).map(e => e.root));
	for (const { root, lists } of c.unknown ?? []) {
		const probes = unknown.get(root)!;
		for (const { list, patterns } of lists) {
			for (const text of patterns) {
				expect(before.lists[list].items).toContain(text);
				const single = { ...before, lists: { [list]: { restricted: false, items: [text] } } };
				expect(probes.some(p => p.list === list && itemDecision(single, [], [list], p.item).reason === "deny")).toBe(true);
			}
		}
		for (const { list, item } of probes) {
			const patterns = lists.find(l => l.list === list)?.patterns ?? [];
			const selected = { ...before, lists: { [list]: { restricted: false, items: patterns } } };
			expect(itemDecision(selected, [], [list], item).reason).toBe("deny");
		}
	}
	for (const [list, text, state, ...keys] of c.expect) {
		if (state !== "uncertain") continue;
		// The CLI decides about actual items, not possible ones. Check that
		// each uncertain pattern has a concrete counterexample to safety.
		expect(before.lists[list].items).toContain(text);
		const single = { ...before, lists: { [list]: { restricted: false, items: [text] } } };
		for (const key of keys)
			expect(witnesses.get(key)?.some(item => itemDecision(single, [], [list], item).reason === "deny")).toBe(true);
	}
});
