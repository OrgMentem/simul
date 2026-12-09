import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { projectFacts } from "../src/anchors";
import { resolveBasedOn } from "../src/based-on";
import { readActivePolicy } from "../src/kit/deny-policy";
import { planStartup } from "../src/plan";
import { readSpheresFile, type Raw } from "../src/spheres-file";

export interface Role { path: string; role: "own" | "extra"; via?: "also-use" }
export interface Adoption { original: string; copy: string; attachment: string; keepSource: boolean }
interface Attachment extends Role { loadPath: string; side: "ordinary" | "original" | "kit" }

export function expandAttachments(home: string, dir: string, roles: Role[], adopted: Adoption[]) {
	const seen = new Set<string>(), order: Attachment[] = [];
	const absolute = (file: string) => path.resolve(dir, file.replace(/^~(?=$|\/)/, home));
	const canonical = (file: string) => {
		const resolved = absolute(file);
		try { return fs.realpathSync(resolved); } catch { return resolved; }
	};
	for (const entry of roles) {
		const original = canonical(entry.path);
		const migration = adopted.find(row => canonical(row.original) === original);
		const copy = migration && fs.statSync(migration.attachment, { throwIfNoEntry: false })?.isDirectory() && migration;
		const pieces: Attachment[] = [];
		if ((!copy || entry.role === "own" || copy.keepSource) && fs.statSync(original, { throwIfNoEntry: false })?.isDirectory())
			pieces.push({ ...entry, path: original, loadPath: original, side: copy ? "original" : "ordinary" });
		if (copy) pieces.push({ ...entry, path: canonical(copy.copy), loadPath: absolute(copy.attachment), side: "kit" });
		// A single input path can expand to different attachments depending on
		// its role. Only the expanded entries can safely collapse duplicates.
		for (const piece of pieces) if (!seen.has(piece.path)) {
			seen.add(piece.path);
			order.push(piece);
		}
	}
	return order;
}

export function startupPlans(file: string, home: string, dir: string) {
	const facts = projectFacts(dir);
	const cli = readSpheresFile(file, home), omp = readActivePolicy(file, home, () => path.join(home, "omp")).policy;
	assert(cli.present && omp.present);
	return ([["CLI", cli], ["omp", omp]] as const).map(([reader, spheresFile]) => {
		const plan = planStartup({ spheresFile, home, project: facts, anchors: [...facts.anchors],
			read: () => ({ kind: "array", value: [] }), refuse: () => null,
			isDir: file => fs.statSync(file, { throwIfNoEntry: false })?.isDirectory() === true,
			pathKey: input => {
				const file = path.resolve(dir, input.replace(/^~(?=$|\/)/, home));
				try { return fs.realpathSync(file); } catch { return file; }
			} });
		return { reader, spheresFile, plan };
	});
}

interface BundleRoles { bundleRoles?: Map<string, Role[]> }
interface ReaderRoles { bundleRoles?: Role[] }
export function expectAttachments(file: string, home: string, dir: string, roles: Role[], adopted: Adoption[] = [], inherited?: { sphere: string; roles: Role[] }) {
	const expected = expandAttachments(home, dir, roles, adopted);
	const paths = expected.map(row => ({ path: row.path, loadPath: row.loadPath }));
	const normalized = (rules: Role[] | undefined) => rules?.map(({ path: source, role }) => ({
		path: path.resolve(dir, source.replace(/^~(?=$|\/)/, home)), role,
	}));
	for (const { reader, spheresFile, plan } of startupPlans(file, home, dir)) {
		assert.deepEqual(plan.bundles, paths.map(row => row.path), `${reader} bundle order for ${dir}`);
		assert.deepEqual(plan.sources.bundles.map(row => ({ path: row.path, loadPath: row.loadPath ?? row.path })), paths,
			`${reader} load paths for ${dir}`);
		if (inherited) {
			const row = spheresFile.spheres.find(sphere => sphere.name === inherited.sphere) as (ReaderRoles | undefined);
			assert.deepEqual(normalized(row?.bundleRoles), normalized(inherited.roles), `${reader} roles for ${inherited.sphere}`);
		}
	}
	if (inherited) {
		const resolved = resolveBasedOn(JSON.parse(fs.readFileSync(file, "utf8")) as Raw, home) as BundleRoles;
		assert.deepEqual(normalized(resolved.bundleRoles?.get(inherited.sphere)), normalized(inherited.roles), `resolver roles for ${inherited.sphere}`);
	}
	return expected;
}
