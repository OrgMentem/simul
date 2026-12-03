import * as path from "node:path";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { Budget, type Change, type LinkChange, type Manual, type Plan, type SphereContext, cmp, digest, dirIdentity, endpoints, envPath, lstat, ompPaths, ordered, rebase, sameIdentity } from "./common.ts";
import { remoteFindings, worktreeChanges } from "./git.ts";
import { externalManual, localFacts, localManual, type LocalFacts } from "./manual.ts";
import { linkChange, scanEditRoots, searchReferences, searchRoots, walk } from "./search.ts";
import { sphereChange } from "./spheres.ts";
import { syncRows, syncthingConfigs } from "./sync.ts";

const order: Record<Change["kind"], number> = { omp_mv: 0, worktree: 1, link: 2, remote: 3, spheres_file: 4 };
export function executionOrder(a: Change, b: Change) { return order[a.kind] - order[b.kind] || cmp(a.id, b.id); }

function knownFiles(changes: Change[], manual: Manual[], at: (p: string) => string, incomplete?: ReadonlySet<string>) {
	const out = new Set<string>();
	for (const change of changes) {
		if (change.kind === "spheres_file") { out.add(at(change.file)); out.add(at(change.target.path)); }
		else if (change.kind === "link") out.add(at(change.path));
		else if (change.kind === "remote") out.add(at(change.target.file));
		else if (change.kind === "worktree") for (const file of change.target) out.add(at(file.path));
	}
	// Only a completed manual check can cover a reference in the same file.
	for (const row of manual) if (row.evidence && !incomplete?.has(row.evidence.path)) out.add(row.evidence.path);
	return out;
}

function referenceBudget() {
	const limit = Number(process.env.SIMUL_MOVE_TEST_SEARCH_MS ?? 3000);
	return new Budget(Number.isFinite(limit) ? Math.max(0, Math.min(3000, limit)) : 3000);
}

export function makePlan(rawFrom: string, rawTo: string, rawProjects: string[] = [], context: SphereContext = { sphere: null, projects_folder: null }): Plan {
	const limit = Number(process.env.SIMUL_MOVE_TEST_DISCOVERY_MS ?? 5000);
	const discovery = new Budget(Number.isFinite(limit) ? Math.max(0, Math.min(5000, limit)) : 5000);
	const ends = endpoints(envPath(rawFrom), envPath(rawTo)), { from, to, source, parent } = ends;
	const projects = ordered(rawProjects.map(p => canonicalPath(envPath(p))));
	const omp = ompPaths();
	const plan: Plan = { version: 1, id: "", ...ends, ...context, omp_profile: omp.dir, omp_sessions: omp.sessions, omp_env: omp.env, projects,
		change_projects: [], changes_complete: true, needles: ordered([from, envPath(rawFrom)]),
		sync: [], changes: [], manual: [], found: [], searched: discovery.search([]) };
	if (!ends.refuse && source && parent) {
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
		const spheres = sphereChange(from, to, discovery);
		if (spheres) plan.changes.push(spheres);
		const worktrees = worktreeChanges(repos, from, to, discovery);
		const remotes = remoteFindings(projects, from, to, discovery);
		for (const remote of remotes.changes) changeProjects.add(remote.repo);
		plan.changes.push(...worktrees, ...remotes.changes, ...links.values());
		plan.changes.sort(executionOrder);
		plan.change_projects = ordered(changeProjects);
		plan.changes_complete = !discovery.incomplete.size;
		if (!plan.changes_complete) {
			plan.refuse = "changes_incomplete";
			plan.refuse_at = discovery.incomplete.values().next().value!;
		}
		const sync = new Budget(1600);
		plan.sync = syncRows(from, to, configs, sync);
		const manual = new Budget(1100);
		const local: LocalFacts[] = [];
		walk(roots.filter(root => root.path === from), from, manual, (file, entry) => {
			if (!entry.isFile() && !entry.isDirectory()) return;
			const fact = localFacts(file, entry.isDirectory());
			if (fact) local.push(fact);
		});
		plan.manual = [...localManual(local, from, from, manual), ...externalManual(from, from, to, projects, manual, { venvs }), ...remotes.manual]
			.sort((a, b) => cmp(a.id, b.id));
		const search = referenceBudget();
		search.merge(rootBudget);
		search.merge(sync);
		search.merge(manual);
		for (const kind of discovery.skipped) search.skipped.add(kind);
		plan.found = searchReferences(roots, from, plan.needles, knownFiles(plan.changes, plan.manual, p => p), search,
			plan.changes_complete ? manifestIndex : undefined);
		plan.searched = search.search(roots.map(r => r.path));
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
	walk(roots.filter(r => r.path === project), project, probes, (file, entry) => {
		if (!entry.isFile() && !entry.isDirectory()) return;
		const fact = localFacts(file, entry.isDirectory());
		if (fact) local.push(fact);
	});
	const remotes = remoteFindings(projects, from, to, probes);
	const manual = [...localManual(local, project, from, probes, project === to ? plan.manual : undefined),
		...externalManual(from, project, to, projects, probes, { prior: plan.manual }), ...remotes.manual];
	const budget = referenceBudget();
	budget.merge(probes);
	const found = searchReferences(roots, project, plan.needles, knownFiles(plan.changes, manual, at, probes.incomplete), budget);
	if (budget.incomplete.size) {
		const ids = new Set(manual.map(m => m.id));
		for (const row of plan.manual) {
			if (ids.has(row.id)) continue;
			if (row.evidence && [...budget.incomplete].some(root => isUnder(at(row.evidence!.path), root)))
				manual.push({ ...row, file: at(row.file), evidence: { ...row.evidence, path: at(row.evidence.path) } });
		}
	}
	return { version: 1, id, manual: manual.sort((a, b) => cmp(a.id, b.id)), found, searched: budget.search(roots.map(r => r.path)) };
}
