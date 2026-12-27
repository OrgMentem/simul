import * as path from "node:path";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { Budget, type Change, type LinkChange, type Manual, type Plan, type ProviderChange, type SphereContext, cmp, digest, dirIdentity, endpoints, envPath, insideSummary, layerManual, lstat, markerAt, markerName, ompPaths, ordered, rebase, sameIdentity, text, markerRefusal, type Refusal } from "./common.ts";
import { remoteFindings, worktreeChanges, pointerRows } from "./git.ts";
import { externalManual, localFacts, localManual, type LocalFacts } from "./manual.ts";
import { linkChange, scanEditRoots, searchReferences, searchRoots, walk } from "./search.ts";
import { protectedStore, rulesOnly, sphereChange } from "./spheres.ts";
import { unfinishedMove } from "./apply.ts";
import { syncRows, syncthingConfigs } from "./sync.ts";
import { discoverPrograms, startProviderPlans, type ProviderPlan } from "./providers.ts";
import { chezmoiRows } from "./chezmoi.ts";
import { duplicateKey } from "../json-text.ts";
import { adoptionInMove } from "../kit/journal";
import { KitRefusal } from "../kit/engine/disk";
import { localState } from "../kit/owners/index";
import { subtreeCopyRefusal } from "../kit/move-bridge";

const order: Record<Change["kind"], number> = { omp_mv: 0, worktree: 1, link: 2, remote: 3, spheres_file: 4, provider: 5 };

export function executionOrder(a: Change, b: Change) { return order[a.kind] - order[b.kind] || cmp(a.id, b.id); }

function writtenFiles(change: Change) {
	switch (change.kind) {
		case "provider": return [change.file];
		case "spheres_file": return [change.target.path, ...(change.kit?.files ?? [])];
		case "link": return [change.path];
		case "remote": return [change.target.file];
		case "worktree": return change.target.map(file => file.path);
		default: return [];
	}
}

function mergeProviders(plan: Plan, reply: ProviderPlan) {
	if (reply.providers.length) plan.providers = reply.providers;
	if (!plan.refuse && reply.providers.some(provider => provider.refuse)) plan.refuse = "provider";
	plan.manual.push(...reply.manual);
	const claimed = new Map<string, ProviderChange[]>();
	for (const change of reply.changes) {
		const file = rebase(change.file, plan.from, plan.to);
		const claims = claimed.get(file);
		if (claims) claims.push(change); else claimed.set(file, [change]);
	}
	const collisions = new Set<string>();
	const mandatory = new Set<string>();
	for (const change of plan.changes) if (change.kind === "spheres_file" && change.kit) {
		// A provider that claims the spheres file takes over a repair of placements and folder rules alone.
		if (!rulesOnly(change)) mandatory.add(change.id);
		for (const id of change.kit.links) mandatory.add(id);
		// The fence ends only after each worktree names the new checkout: its denies depend on it.
		if (change.expected.projects || change.kit.rules) for (const row of plan.changes) if (row.kind === "worktree") mandatory.add(row.id);
	}
	plan.changes = plan.changes.filter(change => {
		let keep = true;
		for (const file of writtenFiles(change)) {
			const entry = change.kind === "link"
				? path.join(canonicalPath(path.dirname(file)), path.basename(file))
				: canonicalPath(file);
			const write = rebase(entry, plan.from, plan.to);
			if (!claimed.has(write)) continue;
			collisions.add(write);
			if (mandatory.has(change.id)) {
				plan.refuse ??= "provider";
				if (plan.refuse === "provider") plan.refuse_at ??= write;
			} else keep = false;
		}
		return keep;
	});
	for (const [file, claims] of claimed) {
		if (claims.length === 1 && !collisions.has(file)) { plan.changes.push(claims[0]); continue; }
		const label = claims[0].label, provider = claims[0].provider;
		const writers = [...(collisions.has(file) ? ["Simul"] : []), ...claims.map(change => change.label)];
		plan.manual.push({ id: `provider_collision:${file}`, kind: "provider_collision", provider, label, file,
			todo: `Change the path in ${file}`, why: `${writers.join(" and ")} plan to change the same file` });
	}
	plan.changes.sort(executionOrder);
}

function knownFiles(changes: Change[], manual: Manual[], at: (p: string) => string, incomplete?: ReadonlySet<string>) {
	const out = new Set<string>();
	for (const change of changes) {
		if (change.kind === "spheres_file") { out.add(at(change.file)); out.add(at(change.target.path)); }
		else if (change.kind === "link") out.add(at(change.path));
		else if (change.kind === "remote") out.add(at(change.target.file));
		else if (change.kind === "worktree") for (const file of change.target) out.add(at(file.path));
		else if (change.kind === "provider") out.add(at(change.file));
	}
	// Only a completed manual check can cover a reference in the same file.
	for (const row of manual) {
		if (row.evidence && !incomplete?.has(row.evidence.path)) out.add(row.evidence.path);
		else if (layerManual(row)) out.add(row.file);
	}
	return out;
}

// 3 s by default. The sheet's Search longer asks for more, at most 30 s; the
// test variable can only make it shorter.
function referenceBudget(ms = 3000) {
	const test = process.env.SIMUL_MOVE_TEST_SEARCH_MS, limit = test === undefined ? ms : Math.min(3000, Number(test));
	return new Budget(Number.isFinite(limit) ? Math.max(0, Math.min(30000, limit)) : 3000);
}

// What the sheet shows while a plan runs: each check waits, then is done.
// Providers are named before they answer.
type StepState = "wait" | "done";
export interface PlanSteps { links?: StepState; search?: StepState; providers?: { names: string[]; state: StepState } }
export interface PlanOptions { searchMs?: number; progress?: (steps: PlanSteps) => void }

export async function makePlan(rawFrom: string, rawTo: string, rawProjects: string[] = [], context: SphereContext = { sphere: null, projects_folder: null },
	options: PlanOptions = {}): Promise<Plan> {
	const steps: PlanSteps = {};
	const report = (update: PlanSteps) => {
		if (!options.progress) return;
		Object.assign(steps, update);
		options.progress({ ...steps });
	};
	const limit = Number(process.env.SIMUL_MOVE_TEST_DISCOVERY_MS ?? 5000);
	const discovery = new Budget(Number.isFinite(limit) ? Math.max(0, Math.min(5000, limit)) : 5000);
	const ends = endpoints(envPath(rawFrom), envPath(rawTo)), { from, to, source, parent } = ends;
	const projects = ordered(rawProjects.map(p => canonicalPath(envPath(p))));
	const omp = ompPaths();
	const plan: Plan = { version: 1, id: "", ...ends, ...context, omp_profile: omp.dir, omp_sessions: omp.sessions, omp_env: omp.env, projects,
		change_projects: [], changes_complete: true, needles: ordered([from, envPath(rawFrom)]),
		sync: [], changes: [], manual: [], found: [], searched: discovery.search([]) };
	const marker = plan.refuse ? null : markerAt(from, to, path.join(omp.sessions, markerName));
	// omp would refuse to move, but only after the agents stopped.
	if (marker) plan.refuse = markerRefusal(marker);
	plan.refuse ??= unfinishedMove(from, to);
	const ctx = plan.refuse ? undefined : localState(omp.dir);
	if (ctx) plan.refuse = protectedStore(ctx, from, to);
	if (ctx && !plan.refuse) {
		const adoption = adoptionInMove(ctx, from, to);
		if (adoption) { plan.refuse = "kit_adoption"; plan.adoption = adoption; }
	}
	if (!plan.refuse && source && parent && ctx) {
		let providerNames: string[] = [];
		try { providerNames = discoverPrograms().map(program => program.id); } catch { /* startProviderPlans names the unreadable folder */ }
		report({ links: "wait", search: "wait", ...(providerNames.length ? { providers: { names: providerNames, state: "wait" } } : {}) });
		const providerPlans = startProviderPlans(from, to);
		if (providerNames.length) void providerPlans.then(() => report({ providers: { names: providerNames, state: "done" } }));
		const rootBudget = new Budget(500);
		const configs = syncthingConfigs(), roots = searchRoots(from, projects, configs, rootBudget);
		discovery.merge(rootBudget);
		const links = new Map<string, LinkChange>(), repos = new Set<string>(), changeProjects = new Set<string>();
		const venvs = { folders: new Set<string>(), links: new Set<string>() };
		const otherProjects = projects.filter(project => !isUnder(project, from));
		const manifestIndex = Bun.which("rg") ? undefined : new Map<string, string[]>();
		if (lstat(path.join(from, "HEAD"))?.isFile() && lstat(path.join(from, "objects"))?.isDirectory() &&
			lstat(path.join(from, "refs"))?.isDirectory()) repos.add(from);
		scanEditRoots([...roots.filter(root => !root.project), ...roots.filter(root => root.project)], from, discovery, repos, (file, root) => {
			if (!isUnder(file, from) && otherProjects.some(project => isUnder(file, project))) venvs.links.add(file);
			if (links.has(file)) return;
			const link = linkChange(file, from, to);
			if (link) {
				links.set(file, link);
				if (root.project) changeProjects.add(root.path);
			}
		}, dir => {
			if (otherProjects.some(project => isUnder(dir, project))) venvs.folders.add(dir);
		}, manifestIndex);
		plan.changes.push({ id: "omp", kind: "omp_mv", target: to, expected: { source, parent }, desired: { destination: source } });
		let spheres;
		try { spheres = sphereChange(from, to, discovery, ctx, links); }
		catch (error) {
			if (!(error instanceof KitRefusal)) throw error;
			plan.refuse = `In the spheres file ${error.message}`;
		}
		const refusal = plan.refuse ?? subtreeCopyRefusal(spheres?.kit?.root, from, links.values());
		if (refusal) {
			await providerPlans;
			plan.refuse = refusal;
			plan.changes = [];
			plan.id = digest(plan);
			return plan;
		}
		if (spheres) plan.changes.push(spheres);
		const worktrees = worktreeChanges(repos, from, to, discovery);
		// The repositories in the folder move too: their remotes can name a
		// place in it, or a place outside it by a relative path.
		const known = [...new Set([...projects, ...repos])];
		const remotes = remoteFindings(known, from, to, discovery);
		for (const remote of remotes.changes) if (!isUnder(remote.repo, from)) changeProjects.add(remote.repo);
		plan.changes.push(...worktrees, ...remotes.changes, ...links.values());
		plan.changes.sort(executionOrder);
		plan.change_projects = ordered(changeProjects);
		plan.changes_complete = !discovery.incomplete.size;
		if (!plan.changes_complete) {
			plan.refuse = "changes_incomplete";
			plan.refuse_at = discovery.incomplete.values().next().value!;
		} else if (spheres?.conflict) {
			// The repair cannot write this change, so the folder must not move.
			plan.refuse = spheres.conflict as Refusal;
		} else if (spheres && !spheres.kit?.readOnlyPolicy) {
			// The repair would refuse to rewrite this file, after the folder moved.
			const twice = duplicateKey(text(spheres.target.path) ?? "{}");
			if (twice) plan.refuse = `In the spheres file ${twice}`;
		}
		report({ links: "done" });
		const sync = new Budget(1600);
		plan.sync = syncRows(from, to, configs, sync);
		const manual = new Budget(1100);
		const local: LocalFacts[] = [];
		walk(roots.filter(root => root.path === from), from, manual, (file, entry) => {
			if (!entry.isFile() && !entry.isDirectory()) return;
			const fact = localFacts(file, entry.isDirectory());
			if (fact) local.push(fact);
		});
		plan.manual = [...localManual(local, from, from, manual), ...externalManual(from, from, to, projects, manual, { venvs }), ...remotes.manual,
			...pointerRows(known, from, to, false, manual)]
			.sort((a, b) => cmp(a.id, b.id));
		const search = referenceBudget(options.searchMs);
		search.merge(rootBudget);
		search.merge(sync);
		search.merge(manual);
		for (const kind of discovery.skipped) search.skipped.add(kind);
		const references = searchReferences(roots, from, plan.needles, knownFiles(plan.changes, plan.manual, p => p), search,
			plan.changes_complete ? manifestIndex : undefined);
		report({ search: "done" });
		const elapsed = Math.round(performance.now() - search.start);
		const providers = await providerPlans;
		mergeProviders(plan, providers);
		const chezmoi = chezmoiRows(plan.changes.flatMap(change => change.kind === "provider" || change.kind === "spheres_file" ? writtenFiles(change) : []));
		plan.manual.push(...chezmoi.manual);
		plan.manual.sort((a, b) => cmp(a.id, b.id));
		const claimed = knownFiles(plan.changes, plan.manual, p => p);
		for (const change of providers.changes) claimed.add(change.file);
		plan.found = references.found.filter(hit => !claimed.has(hit.file));
		const inside = insideSummary(references.inside.filter(hit => !claimed.has(hit.file)));
		if (inside) plan.inside = inside;
		search.merge(chezmoi.budget);
		plan.searched = { ...search.search(roots.map(r => r.path)), ms: elapsed };
		if (chezmoi.budget.incomplete.size) plan.searched.chezmoi_incomplete = ordered(chezmoi.budget.incomplete);
	}
	plan.id = digest(plan);
	return plan;
}

export function checkPlan(plan: Plan) {
	const { from, to, id } = plan, probes = new Budget(1500);
	const project = sameIdentity(dirIdentity(to), plan.source) ? to : from;
	const at = (p: string) => rebase(p, from, project);
	const local: LocalFacts[] = [];
	const projects = plan.projects.map(at), roots = searchRoots(project, projects, syncthingConfigs(), probes, from);
	// The repositories that moved with the folder: their remotes need the
	// same check as the projects' (makePlan's `repos`).
	const nested = new Set<string>();
	if (lstat(path.join(project, "HEAD"))?.isFile() && lstat(path.join(project, "objects"))?.isDirectory() &&
		lstat(path.join(project, "refs"))?.isDirectory()) nested.add(project);
	walk(roots.filter(r => r.path === project), project, probes, (file, entry) => {
		if (path.basename(file) === ".git" && (entry.isDirectory() || entry.isFile() || entry.isSymbolicLink())) nested.add(path.dirname(file));
		if (!entry.isFile() && !entry.isDirectory()) return;
		const fact = localFacts(file, entry.isDirectory());
		if (fact) local.push(fact);
	});
	const known = [...new Set([...projects, ...nested])];
	const remotes = remoteFindings(known, from, to, probes);
	const manual = [...localManual(local, project, from, probes, project === to ? plan.manual : undefined),
		...externalManual(from, project, to, projects, probes, { prior: plan.manual }), ...remotes.manual,
		...pointerRows(known, from, to, project === to, probes)];
	for (const row of plan.manual) if (layerManual(row)) manual.push({ ...row, file: at(row.file) });
	const budget = referenceBudget();
	budget.merge(probes);
	const references = searchReferences(roots, project, plan.needles, knownFiles(plan.changes, manual, at, probes.incomplete), budget);
	if (budget.incomplete.size) {
		const ids = new Set(manual.map(m => m.id));
		for (const row of plan.manual) {
			if (ids.has(row.id)) continue;
			if (row.evidence && [...budget.incomplete].some(root => isUnder(at(row.evidence!.path), root)))
				manual.push({ ...row, file: at(row.file), evidence: { ...row.evidence, path: at(row.evidence.path) } });
		}
	}
	const inside = insideSummary(references.inside);
	return { version: 1, id, manual: manual.sort((a, b) => cmp(a.id, b.id)), found: references.found, ...(inside ? { inside } : {}),
		searched: budget.search(roots.map(r => r.path)) };
}
