import * as fs from "node:fs";
import * as path from "node:path";
import { createHash } from "node:crypto";
import { fileURLToPath } from "node:url";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { Budget, type Manual, envPath, home, lstat, managedDirectoryNames, rebase, run, text } from "./common.ts";

export function evidence(file: string): Manual["evidence"] {
	const st = lstat(file);
	if (st?.isFile()) return { path: file, stamp: `${st.dev}:${st.ino}:${st.mtimeNs}:${st.size}` };
}

export interface LocalFacts { marker: string; kind: "venv" | "direnv" | "mise" | "cmake" }
export function localFacts(file: string, directory: boolean): LocalFacts | undefined {
	const name = path.basename(file);
	if (directory) {
		if ([".venv", "venv", "env", ".env"].includes(name)) {
			const marker = path.join(file, "pyvenv.cfg");
			if (lstat(marker)?.isFile()) return { marker, kind: "venv" };
		}
		if (["build", "out", "dist", ".build"].includes(name)) {
			const marker = path.join(file, "CMakeCache.txt");
			if (lstat(marker)?.isFile()) return { marker, kind: "cmake" };
		}
	} else if (name === "pyvenv.cfg") return { marker: file, kind: "venv" };
	else if (name === ".envrc") return { marker: file, kind: "direnv" };
	else if (name === "mise.toml" || name === ".mise.toml") return { marker: file, kind: "mise" };
	else if (name === "CMakeCache.txt") return { marker: file, kind: "cmake" };
}

function direnvAllowed(file: string, budget: Budget) {
	if (!Bun.which("direnv")) return false;
	if (!budget.left) { budget.expire(file); return false; }
	const r = run(["direnv", "status", "--json"], Math.min(350, budget.left), { cwd: path.dirname(file) });
	if ((r.error as NodeJS.ErrnoException | undefined)?.code === "ETIMEDOUT" || r.signal === "SIGKILL") {
		budget.expire(file);
		return false;
	}
	if (r.status !== 0) { budget.mark(file); return false; }
	try {
		const rc = JSON.parse(r.stdout).state.foundRC;
		return rc?.path === file && rc.allowed === 0;
	} catch { budget.mark(file); return false; }
}

function miseAllowed(file: string, budget: Budget) {
	const trustedPaths = process.env.MISE_TRUSTED_CONFIG_PATHS?.split(":").filter(Boolean) ?? [];
	if (trustedPaths.some(p => isUnder(file, canonicalPath(envPath(p))))) return true;
	const cache = process.env.MISE_CACHE_DIR || path.join(process.env.XDG_CACHE_HOME || path.join(home(), ".cache"), "mise");
	const state = process.env.MISE_STATE_DIR || path.join(process.env.XDG_STATE_HOME || path.join(home(), ".local", "state"), "mise");
	for (const dir of [path.join(cache, "trusted-configs"), path.join(state, "trusted-configs")]) {
		for (const entry of entries(dir, budget, false)) {
			if (!budget.left) return false;
			if (entry.isSymbolicLink() && canonicalPath(path.join(dir, entry.name)) === file) return true;
		}
	}
	return false;
}

export function localManual(facts: LocalFacts[], project: string, from: string, budget: Budget, prior?: Manual[]): Manual[] {
	const seen = new Set<string>(), old = new Map(prior?.map(row => [row.id, row]));
	const out: Manual[] = [];
	for (const { marker, kind } of facts) {
		if (!budget.left) { budget.mark(project); break; }
		if (seen.has(marker)) continue;
		seen.add(marker);
		const stamp = evidence(marker);
		if (!stamp) continue;
		const file = kind === "venv" ? path.dirname(marker) : marker;
		const relative = path.relative(project, file) || ".", id = `${kind}:${relative}`;
		if (prior) {
			if (kind === "direnv" && direnvAllowed(file, budget)) continue;
			if (kind === "mise" && miseAllowed(file, budget)) continue;
			if (kind === "cmake" && !text(marker)?.includes(from)) continue;
			if (kind === "venv" && old.get(id)?.evidence?.stamp !== stamp.stamp) {
				const scripts = path.join(file, "bin");
				let stale = text(marker)?.includes(from);
				for (const entry of entries(scripts, budget, false)) {
					if (stale || !budget.left) break;
					if (entry.isFile() && Number(lstat(path.join(scripts, entry.name))?.size) < 1024 * 1024)
						stale = text(path.join(scripts, entry.name))?.includes(from);
				}
				if (!stale) continue;
			}
		}
		let todo: string, why: string;
		if (kind === "venv") {
			todo = `Make the Python environment ${relative} again`;
			why = `Its scripts name ${from}, so its commands fail until you make it again`;
		} else if (kind === "cmake") {
			todo = `Remove ${relative} and configure CMake again`;
			why = `CMake refuses the build folder because its cache still names ${from}`;
		} else {
			const tool = kind === "direnv" ? "direnv" : "mise";
			todo = `Allow ${relative} again: ${tool} ${kind === "direnv" ? "allow" : "trust"}`;
			why = `${tool} trusts a file by its path, so it blocks ${relative} at the new place until you allow it`;
		}
		out.push({ id, kind, file, todo, why, evidence: stamp });
	}
	return out;
}

function entries(dir: string, budget: Budget, coverage: boolean): fs.Dirent[] {
	if (!budget.left) { if (coverage) budget.mark(dir); return []; }
	try { return fs.readdirSync(dir, { withFileTypes: true }); }
	catch (e) {
		if (coverage && !["ENOENT", "ENOTDIR"].includes((e as NodeJS.ErrnoException).code ?? "")) budget.mark(dir);
		return [];
	}
}

function references(file: string, from: string, direct: boolean) {
	const s = text(file);
	if (!s) return false;
	if (direct) {
		try {
			const { url, dir_info } = JSON.parse(s);
			if (dir_info?.editable !== true || typeof url !== "string" || !url.startsWith("file://")) return false;
			const p = fileURLToPath(url);
			return isUnder(p, from) || isUnder(canonicalPath(p), from);
		} catch { return false; }
	}
	return s.split(/\r?\n/).some(line => {
		if (!line || line.startsWith("#") || /^import[ \t]/.test(line)) return false;
		const p = path.resolve(path.dirname(file), line);
		return isUnder(p, from) || isUnder(canonicalPath(p), from);
	});
}

function sitePackages(env: string, budget: Budget): string[] {
	const lib = path.join(env, "lib");
	return entries(lib, budget, true).filter(e => e.name.startsWith("python") && e.isDirectory()).map(e => path.join(lib, e.name, "site-packages"));
}

function* editableEntries(site: string, from: string, budget: Budget, legacy: boolean) {
	for (const entry of entries(site, budget, true)) {
		if (!budget.left) { budget.mark(site); return; }
		const p = path.join(site, entry.name);
		if (entry.isDirectory() && entry.name.endsWith(".dist-info")) {
			const direct = path.join(p, "direct_url.json");
			if (references(direct, from, true)) yield { path: direct, name: entry.name.replace(/-[^-]+\.dist-info$/, "") };
		} else if (legacy && entry.isFile() && /\.(pth|egg-link)$/.test(entry.name) && references(p, from, false)) {
			yield { path: p, name: entry.name.replace(/^__editable__\./, "").replace(/\.(pth|egg-link)$/, "") };
		}
	}
}

function pipUserSites(h: string, budget: Budget) {
	const base = process.env.PYTHONUSERBASE;
	if (base) {
		const dir = envPath(base);
		return [...sitePackages(dir, budget), path.join(dir, "lib/python/site-packages")];
	}
	const sites = sitePackages(path.join(h, ".local"), budget);
	if (process.platform === "darwin") {
		const lib = path.join(h, "Library", "Python");
		for (const entry of entries(lib, budget, true)) {
			if (/^\d+\.\d+$/.test(entry.name) && entry.isDirectory()) sites.push(path.join(lib, entry.name, "lib/python/site-packages"));
		}
	}
	return sites;
}

export interface VenvHints { folders: ReadonlySet<string>; links: ReadonlySet<string> }

function externalVenvs(projects: string[], from: string, project: string, budget: Budget, hints?: VenvHints) {
	const envs = new Set(hints?.folders);
	const active = process.env.VIRTUAL_ENV;
	if (active) {
		const env = canonicalPath(envPath(active));
		if (!isUnder(env, project) && !isUnder(env, from)) {
			try { if (lstat(env)?.isDirectory()) envs.add(env); else budget.mark(env); }
			catch { budget.mark(env); }
		}
	}
	function linkedVenv(file: string) {
		try {
			const env = canonicalPath(file);
			if (!isUnder(env, project) && !isUnder(env, from) && lstat(path.join(env, "pyvenv.cfg"))?.isFile()) envs.add(env);
		} catch { budget.mark(file); }
	}
	if (hints) {
		for (const link of hints.links) {
			if (!budget.left) { budget.expire(path.dirname(link)); break; }
			linkedVenv(link);
		}
		return envs;
	}
	const visited = new Set<string>();
	for (const root of projects) {
		if (isUnder(root, project) || isUnder(root, from)) continue;
		const pending = [root];
		while (pending.length) {
			if (!budget.left) { budget.mark(root); break; }
			const dir = pending.pop()!;
			if (visited.has(dir) || isUnder(dir, project) || isUnder(dir, from)) continue;
			visited.add(dir);
			const list = entries(dir, budget, true);
			if (list.some(e => e.name === "pyvenv.cfg" && e.isFile())) { envs.add(dir); continue; }
			for (const e of list) {
				if (!budget.left) { budget.mark(root); break; }
				if (Object.hasOwn(managedDirectoryNames, e.name) || e.name === ".git" || e.name === "sessions" || e.name === "logs") continue;
				const file = path.join(dir, e.name);
				if (e.isDirectory()) pending.push(file);
				else if (e.isSymbolicLink()) linkedVenv(file);
			}
		}
	}
	return envs;
}

export function externalManual(from: string, project: string, to: string, projects: string[], budget: Budget,
	options?: { prior?: Manual[]; venvs?: VenvHints }): Manual[] {
	const { prior, venvs } = options ?? {};
	const rows = new Map<string, Manual>(), h = home();
	const data = process.env.XDG_DATA_HOME || path.join(h, ".local", "share");
	const envRoots: ["uv_tool" | "pipx", string][] = [["uv_tool", process.env.UV_TOOL_DIR || path.join(data, "uv", "tools")],
		["pipx", path.join(process.env.PIPX_HOME || path.join(data, "pipx"), "venvs")]];
	if (!process.env.PIPX_HOME) envRoots.push(["pipx", path.join(h, ".local", "pipx", "venvs")], ["pipx", path.join(h, "Library", "Application Support", "pipx", "venvs")]);
	for (const [kind, root] of envRoots) {
		for (const tool of entries(root, budget, true)) {
			if (!budget.left) { budget.mark(root); break; }
			if (!tool.isDirectory()) continue;
			let hit: string | undefined;
			for (const site of sitePackages(path.join(root, tool.name), budget)) {
				for (const found of editableEntries(site, from, budget, kind === "pipx")) { hit = found.path; break; }
				if (hit) break;
			}
			if (hit) {
				const toolName = kind === "uv_tool" ? "uv tool" : "pipx tool";
				const id = `${kind}:${tool.name}`;
				rows.set(id, { id, kind, file: tool.name, todo: `Install the ${toolName} ${tool.name} again`,
					why: `It runs the code in ${from}, so it fails until you install it again from the new place`, evidence: evidence(hit) });
			}
		}
	}
	const sitesSeen = new Set<string>();
	function scanPipSite(site: string, limit: Budget) {
		if (sitesSeen.has(site)) return;
		sitesSeen.add(site);
		for (const found of editableEntries(site, from, limit, true)) {
			const id = `pip:${site}:${found.name}`;
			if (!rows.has(id)) rows.set(id, { id, kind: "pip", file: found.path,
				todo: `Install the pip package ${found.name} again`,
				why: `Its editable install still names ${from}`, evidence: evidence(found.path) });
		}
	}
	for (const site of pipUserSites(h, budget)) scanPipSite(site, budget);
	const venvBudget = new Budget(Math.min(600, budget.left));
	for (const env of externalVenvs(projects, from, project, venvBudget, venvs)) {
		for (const site of sitePackages(env, venvBudget)) scanPipSite(site, venvBudget);
	}
	budget.merge(venvBudget);
	const cache = process.env.XDG_CACHE_HOME || path.join(h, ".cache");
	const poetryCache = process.env.POETRY_CACHE_DIR || (process.platform === "darwin" && !process.env.XDG_CACHE_HOME ? path.join(h, "Library", "Caches", "pypoetry") : path.join(cache, "pypoetry"));
	const poetry = process.env.POETRY_VIRTUALENVS_PATH || path.join(poetryCache, "virtualenvs");
	const pipenv = process.env.WORKON_HOME || path.join(data, "virtualenvs");
	const token = createHash("sha256").update(from).digest("base64url").slice(0, 8);
	const pipToken = createHash("sha256").update(path.join(from, "Pipfile")).digest("base64url").slice(0, 8);
	for (const [kind, root, manifest] of [["poetry", poetry, "pyproject.toml"], ["pipenv", pipenv, "Pipfile"]] as const) {
		if (!lstat(path.join(project, manifest))?.isFile()) continue;
		for (const entry of entries(root, budget, true)) {
			if (!budget.left) { budget.mark(root); break; }
			if (!entry.isDirectory()) continue;
			const file = path.join(root, entry.name), marker = path.join(file, "pyvenv.cfg");
			if (!lstat(marker)?.isFile()) continue;
			const origin = text(path.join(file, ".project"))?.trim();
			if (kind === "poetry" ? !entry.name.includes(`-${token}-py`) : origin !== from && !entry.name.endsWith(`-${pipToken}`)) continue;
			const nextToken = createHash("sha256").update(kind === "poetry" ? to : path.join(to, "Pipfile")).digest("base64url").slice(0, 8);
			if (prior && entries(root, budget, true).some(e => e.isDirectory() && e.name.includes(`-${nextToken}`) && lstat(path.join(root, e.name, "pyvenv.cfg"))?.isFile())) continue;
			const tool = kind === "poetry" ? "Poetry" : "Pipenv", id = `${kind}:${file}`;
			rows.set(id, { id, kind, file, todo: `Install the ${tool} environment again`,
				why: `The ${tool} environment still belongs to ${from}`, evidence: evidence(marker) });
		}
	}
	docker(from, to, budget, rows, prior);
	return [...rows.values()];
}

function docker(from: string, to: string, budget: Budget, rows: Map<string, Manual>, prior?: Manual[]) {
	const start = performance.now();
	const left = () => Math.min(budget.left, Math.max(0, Math.floor(550 - (performance.now() - start))));
	const preserve = () => { for (const row of prior ?? []) if (row.kind === "docker") rows.set(row.id, row); };
	if (!left() || !Bun.which("docker")) { preserve(); return; }
	const ps = run(["docker", "ps", "-aq"], left());
	if (ps.status !== 0) { preserve(); return; }
	const ids = ps.stdout.trim().split(/\s+/).filter(Boolean);
	if (!ids.length) return;
	if (!left() || ids.length > 256 || ids.some(id => !/^[0-9a-f]+$/.test(id))) { preserve(); return; }
	const r = run(["docker", "inspect", ...ids], left());
	if (r.status !== 0) { preserve(); return; }
	try {
		const affected = (JSON.parse(r.stdout) as { Id: string; Mounts?: { Source?: string }[]; Config?: { Labels?: Record<string, string> } }[])
			.filter(c => c.Mounts?.some(m => m.Source && (isUnder(m.Source, from) || isUnder(canonicalPath(m.Source), from))));
		if (!affected.length) return;
		const compose = new Map<string, NonNullable<Manual["compose"]>[number]>();
		for (const c of affected) {
			const labels = c.Config?.Labels ?? {}, project = labels["com.docker.compose.project"];
			if (!project) continue;
			const cwd = labels["com.docker.compose.project.working_dir"];
			const files = (labels["com.docker.compose.project.config_files"] ?? "").split(",").filter(Boolean).map(p => rebase(p, from, to));
			const row = { project, files, cwd: cwd && rebase(cwd, from, to) };
			compose.set(JSON.stringify(row), row);
		}
		const id = `docker:${affected.map(c => c.Id).sort().join(",")}`, count = affected.length;
		rows.set(id, { id, kind: "docker", file: `${count} ${count === 1 ? "container" : "containers"}`,
			todo: "Start its containers again from the new place",
			why: `Their mounts still name ${from}, so they use a folder that is gone until you start them again`,
			compose: [...compose.keys()].sort().map(k => compose.get(k)!) });
	} catch { preserve(); }
}
