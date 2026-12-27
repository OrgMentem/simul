import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, projectFacts } from "../anchors";
import { whichExplain } from "../which";
import { projectsFolderOf } from "../spheres-file";
import { itemDecision, skillMatches, type Plan } from "../plan";
import { isUnder } from "../paths";
import type { projectKit, KitScan } from "./scan";
import type { KitBundle, KitItem, KitNotice } from "./types";

export function itemNotice(bundle: KitBundle, file: string, kind: string, message: string, verb: string, label: string, extra: Partial<KitNotice> = {}): KitNotice {
	return { kind, bundle: bundle.path, sphere: bundle.ownSphere ?? bundle.spheres[0] ?? null, urgency: "warning", path: file,
		message, action: { verb, label, request: { path: file } }, ...extra };
}

export function provenanceSphere(scan: KitScan, projects: readonly string[]) {
	let agreed: string | undefined;
	if (!scan.policy.present || !projects.length) return;
	for (const project of projects) {
		if (!path.isAbsolute(project)) return;
		try { if (!fs.statSync(project, { throwIfNoEntry: false })?.isDirectory()) return; }
		catch { return; }
		const facts = projectFacts(project, undefined, scan.policy.spheres.some(s => s.auto_adds.some(a => a.kind === "remote")));
		const name = whichExplain(facts, scan.policy, scan.home).in_sphere;
		if (!name || agreed !== undefined && agreed !== name) return;
		agreed = name;
	}
	return agreed;
}

export const DEFAULT_START_BUDGET = 32_000;

/** The fewest of the heaviest items (at most three) whose removal brings a session's start under the budget: the
 * items that put the sphere over it. A rule here always loads (only an always-loaded rule adds its text). */
export function heaviest(weights: readonly { kind: string; name: string; path: string; tokens: number }[], startTokens: number, budget: number) {
	const out: { kind: string; name: string; path: string; tokens: number }[] = [];
	let left = startTokens;
	for (const weight of [...weights].sort((a, b) => b.tokens - a.tokens || a.name.localeCompare(b.name))) {
		if (left <= budget || out.length === 3) break;
		out.push(weight);
		left -= weight.tokens;
	}
	return out;
}

/** The place of a skill's bundle in the start order, Infinity for a skill outside the start's bundles, or undefined
 * when the start does not load the skill from its bundle. */
export function skillOrder({ bundles, skillDirs }: Pick<Plan, "bundles" | "skillDirs">) {
	const orders = new Map(bundles.map((bundle, index) => [bundle, index]));
	return (item: KitItem): number | undefined => {
		if (!item.bundle) return Infinity;
		const folder = path.dirname(item.path);
		// A skill that Move to Kit kept in its source has the Kit bundle, but omp loads it from the source.
		const bundle = canonicalPath(isUnder(item.path, item.bundle) ? item.bundle : path.resolve(folder, "../.."));
		const order = orders.get(bundle);
		if (order === undefined) return Infinity;
		const dir = skillDirs.get(bundle);
		return dir !== undefined && fs.existsSync(path.join(dir, path.basename(folder), "SKILL.md")) ? order : undefined;
	};
}

export interface StartProbe { startTokens: number; baseTokens?: number }

export function contextCosts(scan: KitScan, project: typeof projectKit, startBudget: number | null, probes: ReadonlyMap<string, StartProbe>) {
	if (!scan.policy.present) return [];
	const bundles = new Map(scan.bundles.map(bundle => [bundle.path, bundle]));
	return scan.policy.spheres.map(sphere => {
		const selected = project(scan, projectsFolderOf(sphere) ?? scan.home, undefined, [], false, `none,+${sphere.name}`);
		const orderOf = skillOrder(selected.plan);
		const skills = new Map<string, { order: number; item: KitScan["items"][number] }>();
		const rules = new Set<string>(), contributions = new Map<string, number>();
		const weights: { kind: string; name: string; path: string; tokens: number }[] = [];
		let descriptionTokens = 0, itemTokens = 0, sphereTokens = 0;
		const add = (root: string | null, tokens: number) => {
			itemTokens += tokens;
			if (!root) return;
			if (bundles.get(root)?.kind === "sphere") sphereTokens += tokens;
			contributions.set(root, tokens + (contributions.get(root) ?? 0));
		};
		for (const item of selected.items) {
			if (item.kind !== "skill" && item.kind !== "rule" || item.disabled ||
				selected.filters.disabled.includes(`${item.kind}:${item.name}`)) continue;
			if (!itemDecision(scan.policy, selected.plan.allow, selected.plan.deny, { kind: item.kind, id: item.name }).open) continue;
			if (item.kind === "skill") {
				if (selected.filters.ignoredSkills.some(glob => skillMatches(glob, item.name))) continue;
				const order = orderOf(item);
				if (order === undefined) continue;
				const winner = skills.get(item.name);
				if (!winner || order < winner.order) skills.set(item.name, { order, item });
			} else if (item.tokens) {
				const file = canonicalPath(item.path);
				if (rules.has(file)) continue;
				rules.add(file);
				add(item.bundle, item.tokens);
				weights.push({ kind: item.kind, name: item.name, path: item.path, tokens: item.tokens });
			}
		}
		for (const { item } of skills.values()) {
			if (item.hidden) continue;
			const description = item.descriptionTokens ?? Math.ceil((item.description?.replace(/\s+/g, " ").trim().length ?? 0) / 4);
			descriptionTokens += description;
			const tokens = description + Math.ceil(item.name.length / 4);
			add(item.bundle, tokens);
			weights.push({ kind: item.kind, name: item.name, path: item.path, tokens });
		}
		const probe = probes.get(sphere.name);
		// An empty-folder baseline already includes the common items.
		const startTokens = !probe ? itemTokens : probe.baseTokens === undefined ? probe.startTokens
			: Math.max(probe.startTokens, probe.baseTokens + sphereTokens);
		if (startBudget !== null && startTokens > startBudget) {
			const ranked = [...contributions].sort((a, b) => b[1] - a[1]);
			const bundle = ranked.find(([root]) => bundles.get(root)?.kind === "sphere")?.[0] ?? ranked[0]?.[0] ??
				scan.bundles.find(entry => entry.ownSphere === sphere.name)?.path ?? scan.agentDir;
			const message = `High context cost: ${startTokens.toLocaleString("en-US")} tokens vs. ${startBudget.toLocaleString("en-US")} budget${probe ? "" : " (items only, no probe)"}`;
			scan.notices.push({ kind: "high-context-cost", bundle, sphere: sphere.name, urgency: "warning", message,
				startTokens, startBudget, estimateOnly: !probe, heavy: heaviest(weights, startTokens, startBudget),
				action: { verb: "view-kit", label: "View in Kit", request: { bundle } } });
		}
		return { sphere: sphere.name, skills: skills.size, descriptionTokens, startTokens, estimateOnly: !probe };
	});
}
