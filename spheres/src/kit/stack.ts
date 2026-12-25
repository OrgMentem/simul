import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, projectFacts } from "../anchors";
import { isUnder } from "../paths";
import { itemDecision, skillMatches } from "../plan";
import { isMap } from "../spheres-file";
import { whichExplain } from "../which";
import { sourceRecord } from "../source-generation";
import { projectKit, type KitScan } from "./scan";

const MAX_BYTES = 128 * 1024;
const PROJECT_LIMIT = 96;
const PROJECT_CHILDREN = 192;
const PACKAGE_LIMIT = 16;
const SKILL_LIMIT = 48;
const WORKSPACE_DEPTH = 4;
const PACKAGE = /^(?:@[a-z0-9][a-z0-9._-]*\/)?[a-z0-9][a-z0-9._-]*$/;
const CURATED: Record<string, string[]> = { "vercel/next.js": ["nextjs"], "tanstack/intent": ["tanstack"], "tanstack/router": ["tanstack"] };
const VERSION = /^\d+\.\d+\.\d+(?:[-+][\w.-]+)?$/;

function localFile(root: string, file: string) {
	const real = canonicalPath(file);
	if (!isUnder(real, root)) return;
	let fd: number | undefined;
	try {
		fd = fs.openSync(real, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
		const info = fs.fstatSync(fd);
		if (!info.isFile() || info.size > MAX_BYTES) return;
		const buf = Buffer.allocUnsafe(info.size);
		return buf.toString("utf8", 0, fs.readSync(fd, buf));
	} catch { /* Absent, inaccessible, or outside the declared root. */ }
	finally { if (fd !== undefined) fs.closeSync(fd); }
}

function manifest(root: string, file: string) {
	const text = localFile(root, file);
	if (text === undefined) return;
	try {
		const data: unknown = file.endsWith(".toml") ? Bun.TOML.parse(text) : file.endsWith(".yaml") ? Bun.YAML.parse(text) : JSON.parse(text);
		if (isMap(data)) return data;
	} catch { /* Invalid manifests provide no stack evidence. */ }
}

function* children(dir: string, budget: { left: number }) {
	try {
		const handle = fs.opendirSync(dir);
		try {
			while (budget.left > 0) {
				const child = handle.readSync();
				if (!child) break;
				budget.left--;
				if (child.isDirectory() && !child.name.startsWith(".") && child.name !== "node_modules") yield path.join(dir, child.name);
			}
		} finally { handle.closeSync(); }
	} catch { /* Do not run a tool to resolve inaccessible roots. */ }
}

function* workspaces(root: string, patterns: unknown, budget: { left: number }) {
	if (!Array.isArray(patterns)) return;
	function* match(place: string, parts: string[], i: number, depth: number): Generator<string> {
		if (i === parts.length) { yield place; return; }
		const part = parts[i];
		if (part === "**") yield* match(place, parts, i + 1, depth);
		if (depth === WORKSPACE_DEPTH) return;
		if (part === "*" || part === "**") for (const child of children(place, budget))
			yield* match(child, parts, part === "*" ? i + 1 : i, depth + 1);
		else {
			const next = path.join(place, part);
			if (canonicalPath(next) === next) yield* match(next, parts, i + 1, depth + 1);
		}
	}
	for (const glob of patterns.slice(0, 32)) {
		if (typeof glob !== "string") continue;
		const parts = glob.replace(/^\.\//, "").replace(/\/$/, "").split("/");
		if (parts.length > WORKSPACE_DEPTH || parts.some(part => part !== "*" && part !== "**" && !/^[\w-][\w.-]*$/.test(part))) continue;
		yield* match(root, parts, 0, 0);
	}
}

interface Project { cwd: string; root: string; sphere: string; tags: Set<string>; dependencies: Set<string> }

function projects(scan: Pick<KitScan, "policy" | "home">) {
	if (!scan.policy.present) return [];
	const policy = scan.policy, remote = policy.spheres.some(s => s.auto_adds.some(row => row.kind === "remote"));
	const kata = policy.spheres.some(s => s.auto_adds.some(row => row.kind === "marker" && row.value.startsWith("kata:")));
	const candidates = new Map<string, string>(), out: Project[] = [];
	const add = (dir: string, root = dir) => {
		if (candidates.size >= PROJECT_LIMIT || !path.isAbsolute(dir)) return;
		const real = canonicalPath(dir), workspace = canonicalPath(root);
		if (!isUnder(real, workspace)) return;
		const old = candidates.get(real);
		if (!old || old === real && workspace !== real) candidates.set(real, workspace);
	};
	for (const [dir, sphere] of Object.entries(policy.placements)) if (sphere) add(dir);
	for (const sphere of policy.spheres) {
		const dir = sphere.projects_folder;
		if (!dir) continue;
		add(dir);
		for (const child of children(dir, { left: Math.ceil(PROJECT_CHILDREN / Math.max(1, policy.spheres.length)) })) add(child);
	}
	const workspaceBudget = { left: PROJECT_CHILDREN };
	for (const [cwd, root] of candidates) {
		const npm = manifest(cwd, path.join(cwd, "package.json"));
		const cargo = manifest(cwd, path.join(cwd, "Cargo.toml"));
		const python = manifest(cwd, path.join(cwd, "pyproject.toml"));
		const go = localFile(cwd, path.join(cwd, "go.mod"));
		const pnpm = manifest(cwd, path.join(cwd, "pnpm-workspace.yaml"));
		if (!npm && !cargo && !python && !go && !pnpm) continue;
		const facts = projectFacts(cwd, undefined, remote);
		if (kata && facts.kataUnavailable) continue;
		const sphere = whichExplain(facts, policy, scan.home).in_sphere;
		if (!sphere) continue;
		const tags = new Set<string>(), dependencies = new Set<string>();
		if (npm) {
			tags.add("javascript");
			for (const section of [npm.dependencies, npm.optionalDependencies, npm.devDependencies, npm.peerDependencies]) if (isMap(section)) {
				for (const [name, spec] of Object.entries(section)) if (PACKAGE.test(name) && typeof spec === "string") dependencies.add(name);
			}
			if (dependencies.has("next")) tags.add("nextjs");
			if ([...dependencies].some(name => name.startsWith("@tanstack/"))) tags.add("tanstack");
			if (dependencies.has("typescript")) tags.add("typescript");
			for (const member of workspaces(cwd, isMap(npm.workspaces) ? npm.workspaces.packages : npm.workspaces, workspaceBudget)) add(member, cwd);
		}
		for (const member of workspaces(cwd, pnpm?.packages, workspaceBudget)) add(member, cwd);
		if (cargo && (isMap(cargo.package) || isMap(cargo.workspace))) {
			tags.add("rust");
			if (isMap(cargo.workspace)) for (const member of workspaces(cwd, cargo.workspace.members, workspaceBudget)) add(member, cwd);
		}
		if (python && (isMap(python.project) || isMap(python.tool) && isMap(python.tool.poetry))) tags.add("python");
		if (go && /^module\s+[^\s]+/m.test(go)) tags.add("go");
		if (tags.size) out.push({ cwd, root, sphere, tags, dependencies });
	}
	return out;
}

interface LocalSkill { name: string; path: string }

function findSkills(root: string, folder: string, limit = SKILL_LIMIT): LocalSkill[] {
	const out: LocalSkill[] = [], budget = { left: 256 };
	const walk = (dir: string, depth: number) => {
		if (out.length >= limit || !isUnder(canonicalPath(dir), root)) return;
		const file = path.join(dir, "SKILL.md"), body = localFile(root, file);
		const head = /^(?:\uFEFF)?---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(body ?? "");
		if (head) try {
			const fields: unknown = Bun.YAML.parse(head[1]);
			if (isMap(fields) && typeof fields.name === "string" && /^[\w-]{1,128}$/.test(fields.name) &&
				typeof fields.description === "string" && fields.description.trim()) out.push({ name: fields.name, path: file });
		} catch { /* An invalid skill is not a suggestion. */ }
		if (depth < WORKSPACE_DEPTH) for (const child of children(dir, budget)) { if (out.length >= limit) break; walk(child, depth + 1); }
	};
	walk(folder, 0);
	return out;
}

function publicSource(dependency: string, version: string, pkg: Record<string, unknown>, skillRoot: string) {
	if (dependency === "next") return { input: "https://github.com/vercel/next.js.git", sourceHint: { tag: `v${version}`, prefix: skillRoot } };
	const repo = pkg.repository;
	const url = typeof repo === "string" ? repo : isMap(repo) ? repo.url : undefined;
	if (typeof url !== "string") return;
	const slug = /^\s*(?:git\+)?https:\/\/github\.com\/([\w-]+)\/([\w-][\w.-]*?)(?:\.git)?\/?\s*$/.exec(url);
	// The package name and the repository must both come from the vetted vendor.
	if (!slug || slug[1].toLowerCase() !== "tanstack" || !dependency.startsWith("@tanstack/")) return;
	const dir = isMap(repo) && typeof repo.directory === "string" ? repo.directory : "";
	if (dir && dir.split("/").some(part => !/^[\w-][\w.-]*$/.test(part))) return;
	return { input: `https://github.com/${slug[1]}/${slug[2]}.git`, sourceHint: { tag: `v${version}`, prefix: dir ? `${dir}/${skillRoot}` : skillRoot } };
}

// GitHub repository names ignore case and permit the clone suffix.
const sourceKey = (remote: string) => remote.toLowerCase().replace(/\/$/, "").replace(/\.git$/, "");

export function stackNotices(scan: KitScan) {
	let remaining = 32;
	const installed = new Map<string, { id: string; bundle: string }>();
	for (const bundle of scan.bundles) if (bundle.managedSource) {
		const record = sourceRecord(canonicalPath(bundle.path));
		if (record && !record.removed && typeof record.id === "string" && typeof record.remote === "string")
			installed.set(sourceKey(record.remote), { id: record.id, bundle: bundle.path });
	}
	for (const project of projects(scan)) {
		if (!project.dependencies.size) continue;
		const selected = projectKit(scan, project.cwd);
		const bundle = scan.bundles.find(row => row.kind === "sphere" && row.ownSphere === project.sphere);
		if (!bundle) continue;
		const seen = new Set(selected.items.filter(i => i.kind === "skill" && !i.disabled &&
			!selected.filters.ignoredSkills.some(glob => skillMatches(glob, i.name)) && !selected.filters.disabled.includes(`skill:${i.name}`) &&
			itemDecision(scan.policy, selected.plan.allow, selected.plan.deny, { kind: "skill", id: i.name }).open).map(i => i.name));
		for (const sub of [".agents", ".omp"]) for (const skill of findSkills(project.cwd, path.join(project.cwd, sub, "skills"))) seen.add(skill.name);
		const deps = [...project.dependencies].sort((a, b) => Number(b === "next" || b.startsWith("@tanstack/")) - Number(a === "next" || a.startsWith("@tanstack/"))).slice(0, PACKAGE_LIMIT);
		for (const dependency of deps) {
			const parent = [project.cwd, project.root].find(dir => fs.existsSync(path.join(dir, "node_modules", dependency)));
			if (!parent) continue;
			const allowed = path.join(parent, "node_modules"), root = canonicalPath(path.join(allowed, dependency));
			if (!isUnder(root, allowed)) continue;
			const pkg = manifest(root, path.join(root, "package.json"));
			if (!pkg || pkg.name !== dependency || typeof pkg.version !== "string" || !VERSION.test(pkg.version)) continue;
			if (dependency !== "next" && (isMap(pkg.intent) && pkg.intent.version !== undefined && pkg.intent.version !== 1 ||
				!dependency.startsWith("@tanstack/") && (!isMap(pkg.intent) || pkg.intent.version !== 1))) continue;
			const skillRoot = dependency === "next" ? ".agents/skills" : "skills";
			const skills = findSkills(root, path.join(root, skillRoot)).filter(skill => !seen.has(skill.name));
			if (!skills.length) continue;
			const origin = publicSource(dependency, pkg.version, pkg, skillRoot);
			const existing = origin && installed.get(sourceKey(origin.input));
			const canAttach = existing && !selected.plan.bundles.includes(canonicalPath(existing.bundle)) &&
				skills.every(skill => scan.items.some(item => item.bundle === existing.bundle && item.kind === "skill" && item.name === skill.name));
			const destination = canAttach ? { existingBundle: existing.bundle, existingSource: existing.id } : undefined;
			const evidence = { project: project.cwd, dependency, packageVersion: pkg.version, skills };
			scan.notices.push({ kind: "stack-skills", bundle: bundle.path, sphere: project.sphere, urgency: "review",
				message: `${dependency} ${pkg.version} offers ${skills.length === 1 ? "one skill" : `${skills.length} skills`}`,
				...evidence, ...destination, action: { verb: "review-skills", label: "Review skills", request: { ...evidence, ...destination, ...(!existing && origin) } } });
			if (--remaining === 0) return;
		}
	}
}

export function suggestedSpheres(scan: Pick<KitScan, "policy" | "home">, remote: string, tags: readonly string[]) {
	const url = new URL(remote);
	const slug = url.hostname === "github.com" ? url.pathname.slice(1).replace(/\.git$/, "").toLowerCase() : "";
	const wanted = new Set(tags.length ? tags : Object.hasOwn(CURATED, slug) ? CURATED[slug] : []);
	if (!wanted.size) return [];
	const groups = new Map<string, { sphere: string; projects: string[]; stacks: string[] }>();
	for (const project of projects(scan)) {
		const matching = [...project.tags].filter(tag => wanted.has(tag));
		if (!matching.length) continue;
		const group = groups.get(project.sphere) ?? { sphere: project.sphere, projects: [], stacks: [] };
		group.projects.push(project.cwd);
		for (const tag of matching) if (!group.stacks.includes(tag)) group.stacks.push(tag);
		groups.set(project.sphere, group);
	}
	return [...groups.values()].sort((a, b) => b.projects.length - a.projects.length || a.sphere.localeCompare(b.sphere));
}
