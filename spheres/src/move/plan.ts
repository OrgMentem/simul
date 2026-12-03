import * as path from "node:path";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { Budget, type Change, type LinkChange, type Manual, type Plan, type SphereContext, cmp, digest, dirIdentity, endpoints, envPath, lstat, ompProfile, ordered, rebase, sameIdentity } from "./common.ts";
import { remoteFindings, worktreeChanges } from "./git.ts";
import { externalManual, localFacts, localManual, type LocalFacts } from "./manual.ts";
import { linkChange, searchReferences, searchRoots, walk } from "./search.ts";
import { sphereChange } from "./spheres.ts";
import { syncRows, syncthingConfigs } from "./sync.ts";

const order: Record<Change["kind"], number> = { omp_mv: 0, worktree: 1, link: 2, remote: 3, spheres_file: 4 };
export function executionOrder(a: Change, b: Change) { return order[a.kind] - order[b.kind] || cmp(a.id, b.id); }

function knownFiles(changes: Change[], manual: Manual[], at: (p: string) => string) {
	const out = new Set<string>();
	for (const change of changes) {
		if (change.kind === "spheres_file") { out.add(at(change.file)); out.add(at(change.target.path)); }
		else if (change.kind === "link") out.add(at(change.path));
		else if (change.kind === "remote") out.add(at(change.target.file));
		else if (change.kind === "worktree") for (const file of change.target) out.add(at(file.path));
	}
	for (const row of manual) if (row.evidence) out.add(row.evidence.path);
	return out;
}

export function makePlan(rawFrom: string, rawTo: string, rawProjects: string[] = [], context: SphereContext = { sphere: null, projects_folder: null }): Plan {
	const budget = new Budget(), ends = endpoints(envPath(rawFrom), envPath(rawTo)), { from, to, source, parent } = ends;
	const projects = ordered(rawProjects.map(p => canonicalPath(envPath(p))));
	const plan: Plan = { version: 1, id: "", ...ends, ...context, omp_profile: ompProfile(), projects,
		needles: ordered([from, envPath(rawFrom)]), sync: [], changes: [], manual: [], found: [], searched: budget.search([]) };
	if (!ends.refuse && source && parent) {
		const configs = syncthingConfigs(), roots = searchRoots(from, projects, configs, budget);
		const links = new Map<string, LinkChange>(), local: LocalFacts[] = [], repos = new Set<string>();
		if (lstat(path.join(from, "HEAD"))?.isFile() && lstat(path.join(from, "objects"))?.isDirectory() &&
			lstat(path.join(from, "refs"))?.isDirectory()) repos.add(from);
		function scan(list: typeof roots) {
			walk(list, from, budget, (file, entry) => {
				if (entry.isSymbolicLink()) {
					if (links.has(file)) return;
					const link = linkChange(file, from, to);
					if (link) links.set(file, link);
				} else if (isUnder(file, from)) {
					if (path.basename(file) === ".git") repos.add(path.dirname(file));
					if (entry.isFile() || entry.isDirectory()) {
						const fact = localFacts(file, entry.isDirectory());
						if (fact) local.push(fact);
					}
				}
			});
		}
		scan(roots.filter(r => r.path === from));
		plan.changes.push({ id: "omp", kind: "omp_mv", target: to, expected: { source, parent }, desired: { destination: source } });
		const spheres = sphereChange(from, to, budget);
		if (spheres) plan.changes.push(spheres);
		const worktrees = worktreeChanges(repos, from, to, budget);
		const remotes = remoteFindings(projects, from, to, budget);
		plan.changes.push(...worktrees, ...remotes.changes);
		plan.sync = syncRows(from, to, configs, budget);
		plan.manual = [...localManual(local, from, from, budget), ...externalManual(from, from, to, projects, budget), ...remotes.manual]
			.sort((a, b) => cmp(a.id, b.id));
		scan(roots.filter(r => r.path !== from));
		plan.changes.push(...links.values());
		plan.changes.sort(executionOrder);
		plan.found = searchReferences(roots, from, plan.needles, knownFiles(plan.changes, plan.manual, p => p), budget);
		plan.searched = budget.search(roots.map(r => r.path));
	}
	plan.id = digest(plan);
	return plan;
}

export function checkPlan(plan: Plan) {
	const { from, to, id } = plan, budget = new Budget();
	const project = sameIdentity(dirIdentity(to), plan.source) ? to : from;
	const at = (p: string) => rebase(p, from, project);
	const local: LocalFacts[] = [];
	const projects = plan.projects.map(at), roots = searchRoots(project, projects, syncthingConfigs(), budget, from);
	walk(roots.filter(r => r.path === project), project, budget, (file, entry) => {
		if (!entry.isFile() && !entry.isDirectory()) return;
		const fact = localFacts(file, entry.isDirectory());
		if (fact) local.push(fact);
	});
	const remotes = remoteFindings(projects, from, to, budget);
	const manual = [...localManual(local, project, from, budget, project === to ? plan.manual : undefined),
		...externalManual(from, project, to, projects, budget, plan.manual), ...remotes.manual];
	const found = searchReferences(roots, project, plan.needles, knownFiles(plan.changes, manual, at), budget);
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
