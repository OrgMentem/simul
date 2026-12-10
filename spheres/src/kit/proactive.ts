import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, projectFacts } from "../anchors";
import { whichExplain } from "../which";
import { projectsFolderOf } from "../spheres-file";
import { itemDecision } from "../plan";
import type { projectKit, KitScan } from "./scan";
import type { KitBundle, KitNotice } from "./types";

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
export interface StartProbe { startTokens: number; baseTokens?: number }

export function contextCosts(scan: KitScan, project: typeof projectKit, startBudget: number | null, probes: ReadonlyMap<string, StartProbe>) {
	if (!scan.policy.present) return [];
	const bundles = new Map(scan.bundles.map(bundle => [bundle.path, bundle]));
	return scan.policy.spheres.map(sphere => {
		const folder = projectsFolderOf(sphere);
		const selected = folder ? project(scan, folder, undefined, [], false, `none,+${sphere.name}`) : undefined;
		const skills = new Set<string>(), rules = new Set<string>(), contributions = new Map<string, number>();
		let descriptionTokens = 0, itemTokens = 0, sphereTokens = 0;
		for (const item of selected?.items ?? scan.items) {
			if (item.kind !== "skill" && item.kind !== "rule" || item.disabled ||
				selected?.filters.disabled.includes(`${item.kind}:${item.name}`)) continue;
			const bundle = item.bundle ? bundles.get(item.bundle) : undefined;
			if (!selected && (!bundle || bundle.kind !== "global" && bundle.kind !== "learned" && !bundle.spheres.includes(sphere.name))) continue;
			if (selected && !itemDecision(scan.policy, selected.plan.allow, selected.plan.deny, { kind: item.kind, id: item.name }).open) continue;
			let tokens: number;
			if (item.kind === "skill") {
				if (skills.has(item.name) || selected?.filters.ignoredSkills.includes(item.name)) continue;
				skills.add(item.name);
				if (item.hidden) continue;
				const description = item.descriptionTokens ?? Math.ceil((item.description?.replace(/\s+/g, " ").trim().length ?? 0) / 4);
				descriptionTokens += description;
				tokens = description + Math.ceil(item.name.length / 4);
			} else {
				if (!item.tokens) continue;
				const file = canonicalPath(item.path);
				if (rules.has(file)) continue;
				rules.add(file);
				tokens = item.tokens;
			}
			itemTokens += tokens;
			if (bundle?.kind === "sphere") sphereTokens += tokens;
			if (bundle) contributions.set(bundle.path, tokens + (contributions.get(bundle.path) ?? 0));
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
				startTokens, startBudget, estimateOnly: !probe, action: { verb: "view-kit", label: "View in Kit", request: { bundle } } });
		}
		return { sphere: sphere.name, skills: skills.size, descriptionTokens, startTokens, estimateOnly: !probe };
	});
}
