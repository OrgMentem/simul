import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, projectFacts } from "../anchors";
import { whichExplain } from "../which";
import { projectsFolderOf } from "../spheres-file";
import { itemDecision } from "../plan";
import type { projectKit, KitScan } from "./scan";
import type { KitBundle, KitNotice } from "./types";

const credential = /\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|(?:AKIA|ASIA)[A-Z0-9]{16}|sk-(?:ant-)?[A-Za-z0-9_-]{20,}|xox[baprs]-[A-Za-z0-9-]{16,})\b/;
const privateKey = /-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----/;
const assignment = /\b(?:api[_-]?key|client[_-]?secret|access[_-]?token|password)\s*[:=]\s*["']?([A-Za-z0-9/+_.=-]{20,})/i;

export function ruleSecrets(text: string): { line: number; category: string }[] {
	const rows = [];
	let line = 0;
	for (const value of text.split("\n")) {
		line++;
		const match = assignment.exec(value)?.[1];
		const category = privateKey.test(value) ? "private-key" : credential.test(value) ? "credential-token"
			: match && /[a-z]/i.test(match) && /\d/.test(match) ? "credential-assignment" : undefined;
		if (category) rows.push({ line, category });
		if (rows.length === 16) break;
	}
	return rows;
}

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

export const HIGH_CONTEXT_MULTIPLE = 2;
export function contextCosts(scan: KitScan, project: typeof projectKit) {
	const costs = scan.policy.present ? scan.policy.spheres.map(sphere => {
		const folder = projectsFolderOf(sphere);
		const selected = folder ? project(scan, folder, undefined, [], false, `none,+${sphere.name}`) : undefined;
		const skills = new Set<string>(), contributions = new Map<string, number>();
		let descriptionTokens = 0;
		for (const item of selected?.items ?? scan.items) {
			if (item.kind !== "skill" || item.disabled || skills.has(item.name) || selected?.filters.ignoredSkills.includes(item.name)
				|| selected?.filters.disabled.includes(`skill:${item.name}`)) continue;
			if (!selected && !scan.bundles.some(b => b.path === item.bundle && (b.kind === "global" || b.kind === "learned" || b.spheres.includes(sphere.name)))) continue;
			if (selected && !itemDecision(scan.policy, selected.plan.allow, selected.plan.deny, { kind: "skill", id: item.name }).open) continue;
			skills.add(item.name);
			const tokens = item.hidden ? 0 : item.descriptionTokens ?? Math.ceil((item.description?.replace(/\s+/g, " ").trim().length ?? 0) / 4);
			descriptionTokens += tokens;
			if (tokens && item.bundle) contributions.set(item.bundle, tokens + (contributions.get(item.bundle) ?? 0));
		}
		return { sphere: sphere.name, skills: skills.size, descriptionTokens, contributions };
	}) : [];
	const sorted = costs.map(c => c.descriptionTokens).sort((a, b) => a - b);
	for (const cost of costs) {
		if (sorted.length < 2) break;
		const index = sorted.indexOf(cost.descriptionTokens), length = sorted.length - 1;
		const nth = (i: number) => sorted[i < index ? i : i + 1];
		const median = (nth(Math.floor((length - 1) / 2)) + nth(Math.floor(length / 2))) / 2;
		if (cost.descriptionTokens <= HIGH_CONTEXT_MULTIPLE * median) continue;
		const attached = [...cost.contributions].sort((a, b) => b[1] - a[1]);
		const bundle = attached.find(([root]) => scan.bundles.some(b => b.kind === "sphere" && canonicalPath(b.path) === canonicalPath(root))) ?? attached[0];
		if (!bundle) continue;
		scan.notices.push({ kind: "high-context-cost", bundle: bundle[0], sphere: cost.sphere, urgency: "warning", message: "High context cost",
			descriptionTokens: cost.descriptionTokens, medianDescriptionTokens: median, action: { verb: "view-kit", label: "View in Kit", request: { bundle: bundle[0] } } });
	}
	return costs.map(({ contributions: _contributions, ...cost }) => cost);
}
