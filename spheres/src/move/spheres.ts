import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, canonicalSpheresFile } from "../anchors.ts";
import { files, isUnder, linkTarget, normalize, policyPaths } from "../paths.ts";
import { array, isMap, kitAttachmentPath, kitFolderOf, parseSpheresFile, spheresFileFrom, type Raw } from "../spheres-file.ts";
import { which } from "../which.ts";
import { basedOn, bundleSources, prepareBasedOn } from "../based-on.ts";
import { rawForWrite, Refused, withLock, writeJsonAtomic } from "../write.ts";
import { withImage } from "../kit/policy-image.ts";
import { Budget, type LinkChange, type Plan, type SphereOperands, type SpheresChange, dirIdentity, equal, home, lstat, rebase, requireParent, requireRegular, syncFile, text } from "./common.ts";
import { linkChange, linkTargetAfterMove } from "./search.ts";
import { duplicateKey, numericValue, parseWriterJson } from "../json-text.ts";
import { evidence, KitRefusal, refuseNotPlain } from "../kit/engine/disk";
import { kitMoveReceipts, kitReceiptPaths, moveBundleSource, moveParents, relocateBundleRoles, relocateChoices, relocatedFolderPath, relocatedPath, relocatePlacements } from "../kit/relocate";
import type { LocalState } from "../kit/owners/index";
import { load } from "../kit/journal";
import { stepPaths } from "../kit/engine/steps";
import { policyEntryMoves, restoreKitLinkText, type PolicyEntryMove } from "../kit/move-bridge";

/** The keys the plan changes, before and after. Older plans did not move Discovery choices. */
type PolicyKeys = Record<"placements" | "projects", Set<string>> & { choices?: Set<string>; otherChoices?: Raw };

function choiceFolder(key: string) {
	return key.startsWith("repo-in:") ? key.slice(8) : key.startsWith("repo-out:") ? key.slice(9) : null;
}

function operands(raw: Raw, from: string, to: string, h: string, knownKeys: PolicyKeys, names: Set<string>, records: ReadonlySet<string>,
	captureOtherChoices?: Raw): SphereOperands {
	const placements: SphereOperands["placements"] = Object.create(null), folders: SphereOperands["folders"] = Object.create(null);
	const projects: Record<string, unknown> = Object.create(null);
	for (const [field, out] of [["placements", placements], ["projects", projects]] as const) {
		const entries = raw[field];
		if (isMap(entries)) for (const [key, value] of Object.entries(entries)) {
			const local = normalize(key, h);
			if (knownKeys[field].has(key) || (local && (isUnder(local, from) || isUnder(local, to)))) out[key] = value;
		}
	}
	for (const sphere of array(raw.spheres)) {
		if (!isMap(sphere) || typeof sphere.name !== "string" || !names.has(sphere.name)) continue;
		if (Object.hasOwn(folders, sphere.name)) throw new Error(`More than one sphere is named ${sphere.name}`);
		const part = folders[sphere.name] = {};
		if (Object.hasOwn(sphere, "projects_folder")) part.projects_folder = sphere.projects_folder;
		if (Object.hasOwn(sphere, "auto_adds")) part.auto_adds = sphere.auto_adds;
		if (Object.hasOwn(sphere, "bundles")) part.bundles = sphere.bundles;
		if (Object.hasOwn(sphere, "logo")) part.logo = sphere.logo;
	}
	// An adopted bundle records its source. A move of the sphere's projects
	// folder changes that source, and the link from the old place must go with
	// it, or startup stops attaching the Kit copy.
	const adopted: NonNullable<SphereOperands["adopted"]> = Object.create(null);
	const editor = isMap(raw.editors) && isMap(raw.editors.simul) ? raw.editors.simul : undefined;
	if (isMap(editor?.adopted_bundles)) for (const [name, record] of Object.entries(editor.adopted_bundles)) {
		if (!isMap(record) || typeof record.source !== "string") continue;
		const local = normalize(record.source, h);
		// An alias can name the folder, so the plan's records stay in view whatever their text.
		if (!local || !(records.has(name) || isUnder(local, from) || isUnder(local, to))) continue;
		adopted[name] = { source: record.source, ...(Object.hasOwn(record, "attachment_base") && { attachment_base: record.attachment_base }) };
	}
	const choices: Raw = Object.create(null);
	if (knownKeys.choices && editor) for (const [key, value] of Object.entries(editor)) {
		const local = normalize(choiceFolder(key), h);
		if (!local) continue;
		if (knownKeys.choices.has(key) || isUnder(local, from) || isUnder(local, to)) choices[key] = value;
		else {
			// Only an unchanged key can reuse a negative decision. Check new choices against the live paths.
			if (knownKeys.otherChoices && Object.hasOwn(knownKeys.otherChoices, key) && equal(knownKeys.otherChoices[key], value)) continue;
			const real = canonicalPath(local);
			if (isUnder(real, from) || isUnder(real, to)) choices[key] = value;
			else if (captureOtherChoices) captureOtherChoices[key] = value;
		}
	}
	const kit_folder = editor?.kit_folder;
	return { placements, folders, ...(knownKeys.choices && { choices }), ...(Object.keys(projects).length && { projects }), ...(Object.keys(adopted).length && { adopted }), ...(typeof kit_folder === "string" && { kit_folder }) };
}

/** A fence for placements and folder rules alone. Only what moves must match the plan: other edits of the spheres
 * file do not change it. */
export const rulesOnly = ({ kit, expected }: SpheresChange) =>
	Boolean(kit?.rules && !kit.root && !kit.receipts.length && !expected.projects);

export function sphereContextMatches(plan: Plan, lockedFile: string, ctx: LocalState): boolean {
	const repair = plan.changes.find((change): change is SpheresChange => change.kind === "spheres_file");
	if (!repair && plan.sphere === null && !lstat(lockedFile)) return true;
	try {
		// Another writer can attach a folder or a bundle after the move review,
		// even if this plan originally required no policy repair.
		const budget = new Budget(3000);
		const links = new Map(plan.changes.flatMap(change => change.kind === "link" ? [[change.path, change] as const] : []));
		const liveRepair = sphereChange(plan.from, plan.to, budget, ctx, links);
		if (budget.incomplete.size || repair && liveRepair?.conflict) return false;
		// Compare older plans without adding proofs that their writer did not save.
		if (repair && liveRepair) {
			if (!repair.expected.choices && equal(liveRepair.expected.choices, liveRepair.desired.choices)) {
				delete liveRepair.expected.choices;
				delete liveRepair.desired.choices;
			}
			if (!repair.otherChoices) delete liveRepair.otherChoices;
			if (liveRepair.kit && !repair.kit?.receiptAliases) delete liveRepair.kit.receiptAliases;
		}
		if (!equal(liveRepair, repair ?? null)) {
			if (repair && liveRepair && rulesOnly(repair) && rulesOnly(liveRepair)) {
				if (!equal(liveRepair.expected, repair.expected) || !equal(liveRepair.desired, repair.desired) || !equal(liveRepair.bundlePaths, repair.bundlePaths)) return false;
			} else if (repair?.kit || liveRepair?.kit && (repair || !rulesOnly(liveRepair))) return false;
			else if (repair) {
				// The policy writer checks changes to already reviewed operands.
				// Do not start a move that would need a repair of a new operand.
				if (!equal(liveRepair?.bundlePaths, repair.bundlePaths)) return false;
				const live = liveRepair?.expected;
				if (live && (Object.keys(live.folders).some(name => !Object.hasOwn(repair.expected.folders, name)) ||
					Object.keys(live.placements).some(key => !Object.hasOwn(repair.expected.placements, key)))) return false;
			} else if (liveRepair) {
				// A provider collision can make an ordinary repair a manual step.
				const manual = rebase(liveRepair.target.path, plan.from, plan.to);
				if (!plan.manual.some(row => row.kind === "provider_collision" && row.file === manual)) return false;
			}
		}
		if (plan.sphere === null) return true;
		if (plan.projects_folder === null) return false;
		const live = canonicalSpheresFile(parseSpheresFile(text(lockedFile), home()));
		if (!live.present || live.placements[plan.from] !== plan.sphere) return false;
		const folder = live.spheres.find(sphere => sphere.name === plan.sphere)?.projects_folder;
		return folder === canonicalPath(plan.projects_folder) && folder === path.dirname(plan.to);
	} catch { return false; }
}

/** Follow each component: a link can enter the move and then link back outside it. */
export function protectedStore(ctx: LocalState, from: string, to: string) {
	const moves = (p: string) => isUnder(p, from) || isUnder(p, to);
	const entryMoves = (file: string) => {
		if (moves(file)) return true;
		let current = "/", hops = 0;
		const pending = path.resolve(file).split("/").reverse();
		while (pending.length) {
			const part = pending.pop()!;
			if (!part || part === ".") continue;
			if (part === "..") { current = path.dirname(current); continue; }
			const entry = path.join(current, part);
			if (moves(entry)) return true;
			if (!lstat(entry)?.isSymbolicLink()) { current = entry; continue; }
			if (++hops > 40) throw new Error(`Cannot verify the symbolic links in ${file}`);
			const target = fs.readlinkSync(entry);
			if (path.isAbsolute(target)) current = "/";
			pending.push(...target.split("/").reverse());
		}
		return false;
	};
	for (const file of new Set([policyPaths().configured, files().spheresFile, ctx.policy]))
		if (entryMoves(file)) return "The spheres file lock must stay outside the move";
	const configured = kitFolderOf(parseSpheresFile(lstat(ctx.policy) ? text(ctx.policy) : null, home()), home());
	if (moves(ctx.kit) || configured && entryMoves(configured.path)) return "The Kit folder must stay outside the move";
	return null;
}

export function sphereChange(from: string, to: string, budget: Budget, ctx: LocalState, links: Map<string, LinkChange>): SpheresChange | null {
	const h = home(), file = files().spheresFile;
	const folder = path.dirname(file);
	try {
		const target = linkTarget(file), st = lstat(target), parent = dirIdentity(path.dirname(target));
		if (!st) return null;
		if (!parent || !st.isFile() || st.size > 2_000_000n || !budget.left) { budget.mark(folder); return null; }
		const raw = JSON.parse(fs.readFileSync(target, "utf8"));
		if (!isMap(raw) || raw.version !== 2 || !Array.isArray(raw.spheres)) { budget.mark(folder); return null; }
		const declared = kitFolderOf(spheresFileFrom(raw, h), h), kitRoot = declared && canonicalPath(declared.path);
		const kitMoving = kitRoot !== undefined && isUnder(kitRoot, from);
		const kitLinks: string[] = [];
		if (declared && kitRoot) {
			const entry = policyPaths().entry;
			const stable = path.join(canonicalPath(path.dirname(entry)), path.basename(entry));
			links.delete(stable);
			const candidates = [ctx.policy, declared.path];
			for (const [name, bundle] of Object.entries(declared.bundles)) {
				if (!kitMoving && !isUnder(bundle.source, from) && !isUnder(canonicalPath(bundle.source), from)) continue;
				candidates.push(kitAttachmentPath(kitRoot, name, bundle.attachmentBase ?? bundle.source));
				for (const entry of bundle.entries) candidates.push(path.join(bundle.source, entry));
			}
			const visited = new Set<string>();
			for (const candidate of candidates) {
				for (let p = candidate; path.dirname(p) !== p && !visited.has(p); p = path.dirname(p)) {
					visited.add(p);
					const linkPath = path.join(canonicalPath(path.dirname(p)), path.basename(p));
					if (linkPath === stable || !lstat(linkPath)?.isSymbolicLink()) continue;
					const change = links.get(linkPath) ?? linkChange(linkPath, from, to);
					if (change) { links.set(linkPath, change); kitLinks.push(change.id); }
				}
			}
			for (const id of restoreKitLinkText(ctx.global, kitRoot, from, to, links, budget))
				if (!kitLinks.includes(id)) kitLinks.push(id);
		}
		const placements = isMap(raw.placements) ? raw.placements : {};
		const nextSpheres: unknown[] = [], movedKeys = new Set<string>(), names = new Set<string>();
		let conflict: string | undefined;
		const folderPaths: Record<string, string> = Object.create(null);
		function folderPath(file: string) {
			if (!budget.left) throw new Error("The folder search ran out of time");
			if (Object.hasOwn(folderPaths, file)) return folderPaths[file];
			const next = relocatedFolderPath(file, from, to, h);
			if (next !== relocatedPath(file, from, to, h)) folderPaths[file] = next;
			return next;
		}
		// A bundle, a logo or an adopted source that names the folder by another path keeps that text when the path
		// still reaches the moved place, through a link that moves with it or that this plan repairs.
		const aliasPaths: Record<string, string> = Object.create(null);
		let projected: Map<string, string> | undefined;
		function bundlePath(file: string) {
			if (Object.hasOwn(aliasPaths, file)) return aliasPaths[file];
			const spelled = relocatedPath(file, from, to, h);
			if (spelled !== file) return spelled;
			const next = relocatedFolderPath(file, from, to, h);
			if (next === file) return file;
			projected ??= new Map([...links.values()].map(link => [rebase(link.path, from, to), link.desired]));
			const local = normalize(file, h)!;
			if (linkTargetAfterMove("/", local, from, to, projected) === rebase(canonicalPath(local), from, to)) return file;
			return aliasPaths[file] = next;
		}
		const bindings = basedOn(raw), sources = bundleSources(raw), bundlePaths: NonNullable<SpheresChange["bundlePaths"]> = [];
		let movedRules = false;
		for (const sphere of raw.spheres) {
			if (!budget.left) { budget.mark(folder); return null; }
			if (!isMap(sphere) || typeof sphere.name !== "string") { nextSpheres.push(sphere); continue; }
			if (bindings || sources) {
				const link = bindings?.[sphere.name], delta = isMap(link) && isMap(link.overrides) && link.overrides.bundles;
				const id = typeof sphere.template_id === "string" ? sphere.template_id : undefined;
				for (const field of ["bundles", "add", "remove", "order", "bundle_sources"] as const) {
					const expected = field === "bundles" ? sphere.bundles
						: field === "bundle_sources" ? id && sources?.[id] : isMap(delta) ? delta[field] : undefined;
					if (!Array.isArray(expected)) continue;
					const desired = field === "bundle_sources" ? relocateBundleRoles(expected, bundlePath)
						: expected.map(value => typeof value === "string" ? bundlePath(value) : value);
					if (!equal(expected, desired)) bundlePaths.push({ sphere: sphere.name, field, expected, desired,
						...(id !== undefined && { sphereId: id }),
						...(field !== "bundles" && field !== "bundle_sources" &&
							isMap(link) && typeof link.template_id === "string" && { parentId: link.template_id }) });
				}
			}
			const projects_folder = typeof sphere.projects_folder === "string" ? folderPath(sphere.projects_folder) : sphere.projects_folder;
			const auto_adds = Array.isArray(sphere.auto_adds) ? sphere.auto_adds.map(add => {
				if (!isMap(add) || add.kind !== "folder" || typeof add.value !== "string") return add;
				const value = folderPath(add.value);
				return value === add.value ? add : { ...add, value };
			}) : sphere.auto_adds;
			movedRules ||= projects_folder !== sphere.projects_folder || !equal(auto_adds, sphere.auto_adds);
			const bundles = Array.isArray(sphere.bundles)
				? sphere.bundles.map(value => typeof value === "string" ? bundlePath(value) : value)
				: sphere.bundles;
			const logo = typeof sphere.logo === "string" ? bundlePath(sphere.logo) : sphere.logo;
			if (projects_folder === sphere.projects_folder && equal(auto_adds, sphere.auto_adds) && equal(bundles, sphere.bundles) && logo === sphere.logo) nextSpheres.push(sphere);
			else { names.add(sphere.name); nextSpheres.push({ ...sphere, projects_folder, auto_adds, ...(Object.hasOwn(sphere, "bundles") && { bundles }), ...(Object.hasOwn(sphere, "logo") && { logo }) }); }
		}
		const nextPlacements = relocatePlacements(placements, key => {
			const next = folderPath(key);
			if (next !== key) movedKeys.add(key);
			return next;
		}, h, why => { conflict = why; });
		const editor = isMap(raw.editors) && isMap(raw.editors.simul) ? raw.editors.simul : undefined;
		const nextEditor = editor && relocateChoices(editor, folderPath, h);
		const movedChoices = editor !== nextEditor;
		if (!budget.left) { budget.mark(folder); return null; }
		movedRules ||= movedKeys.size > 0 || movedChoices;
		// A project and one of its bundles can move together or independently.
		const projectEntries = isMap(raw.projects) ? raw.projects : undefined, nextProjects: Raw = Object.create(null);
		const movedProjects = new Set<string>();
		const projectOrigins = new Map<string, Map<string, string>>();
		function projectEntry(key: string, entry: unknown) {
			if (!isMap(entry) || !Array.isArray(entry.bundles)) return entry;
			let bundles: unknown[] | undefined;
			for (const [i, file] of entry.bundles.entries()) {
				if (typeof file !== "string") continue;
				const next = bundlePath(file);
				if (next !== file) (bundles ??= entry.bundles.slice())[i] = next;
			}
			// Include unchanged paths under every spelling of the same project.
			// Otherwise two distinct assignments can collapse into one during the move.
			const folder = normalize(key, h);
			if (folder && entry.bundles.length) {
				const project = canonicalPath(folder);
				let origins = projectOrigins.get(project);
				if (!origins) projectOrigins.set(project, origins = new Map());
				for (const [i, file] of (bundles ?? entry.bundles).entries()) {
					const local = normalize(file, h);
					if (!local) continue;
					const next = canonicalPath(local), prior = origins.get(next);
					const source = normalize(entry.bundles[i], h)!;
					if (prior && prior !== source && canonicalPath(prior) !== canonicalPath(source))
						conflict = `The project ${key} already uses ${next}`;
					origins.set(next, source);
				}
			}
			return bundles ? { ...entry, bundles } : entry;
		}
		if (projectEntries) {
			const projectKeys = new Set(Object.keys(projectEntries).map(key => {
				const p = normalize(key, h);
				return p && canonicalPath(p);
			}));
			for (const [key, value] of Object.entries(projectEntries)) {
				if (!budget.left) { budget.mark(folder); return null; }
				const nextKey = folderPath(key), entry = projectEntry(key, value);
				nextProjects[nextKey] = entry;
				if (nextKey === key && entry === value) continue;
				movedProjects.add(key);
				movedProjects.add(nextKey);
				if (nextKey !== key) {
					const next = normalize(nextKey, h)!;
					if (projectKeys.has(next)) conflict = `A project entry already names ${next}`;
					projectKeys.add(next);
				}
			}
		}
		// Keep each adopted bundle's source with its sphere's projects folder.
		const nextRecords: Record<string, unknown> = {};
		const records = new Set<string>();
		if (isMap(raw.editors) && isMap(raw.editors.simul) && isMap(raw.editors.simul.adopted_bundles))
			for (const [name, record] of Object.entries(raw.editors.simul.adopted_bundles)) {
				if (!budget.left) { budget.mark(folder); return null; }
				if (!isMap(record)) { nextRecords[name] = record; continue; }
				const source = typeof record.source === "string" ? bundlePath(record.source) : record.source;
				if (source === record.source) { nextRecords[name] = record; continue; }
				records.add(name);
				const next = { ...record };
				moveBundleSource(next, source as string);
				nextRecords[name] = next;
			}
		// Every placement moves with its folder, also where a folder rule shows the same sphere there: it also
		// narrows the allows, and it holds for the linked worktrees and checkouts in other folders.
		const drops: SpheresChange["drops"] = [];
		const known: PolicyKeys = { placements: movedKeys, projects: movedProjects, choices: new Set<string>() };
		const nextRaw = { ...raw, spheres: nextSpheres, placements: nextPlacements, ...(projectEntries && { projects: nextProjects }) };
		if (records.size || kitMoving || movedChoices) {
			const editors = isMap(raw.editors) ? raw.editors : {};
			nextRaw.editors = { ...editors, simul: {
				...nextEditor,
				...(records.size && { adopted_bundles: nextRecords }),
				...(kitMoving && typeof editor?.kit_folder === "string" && { kit_folder: relocatedPath(editor.kit_folder, from, to, h) }),
			} };
		}
		const otherChoices: Raw = Object.create(null);
		const expected = operands(raw, from, to, h, known, names, records, otherChoices);
		known.otherChoices = otherChoices;
		const desired = operands(nextRaw, from, to, h, known, names, records);
		const writesPolicy = movedKeys.size || movedChoices || movedProjects.size || names.size || records.size || kitMoving || bundlePaths.length;
		if (writesPolicy && raw.owner !== "tools") conflict = `${file} has owner "hand"; programs do not write it`;
		const parents = moveParents(from, to);
		const receiptAliases: Record<string, string> = Object.create(null);
		const receipts = kitMoveReceipts(ctx, { from, to, parents, home: h, policy: target, links: [...links.values()], drops, folderPath, bundlePath, receiptAliases });
		// A moved project entry, placement or folder rule goes through the fenced path: startups read the before or
		// after policy for the folder's actual place until the repair, so a sphere's deny holds there too.
		// A receipt whose steps or access reach into the Kit folder (or a consent record) keeps its checks. A
		// receipt that only writes the spheres file, such as a project deny, does not depend on the Kit folder:
		// the policy text it keeps can name the folder without using it.
		const rootReceipt = (key: string) => {
			if (key.startsWith("consent") || !kitRoot || !declared) return true;
			const { plan } = load(ctx, key);
			return [...plan.steps.flatMap(stepPaths), ...plan.access.map(entry => entry.path)]
				.some(file => isUnder(file, declared.path) || isUnder(canonicalPath(file), kitRoot));
		};
		const rootRepair = kitMoving || (declared !== undefined && policyEntryMoves(file, target, from)) || kitLinks.length > 0
			|| receipts.some(row => rootReceipt(row.key));
		const needsKit = rootRepair || receipts.length > 0 || movedProjects.size > 0 || movedRules;
		if (!writesPolicy && !needsKit) return null;
		if (writesPolicy && !needsKit) refuseNotPlain(target, st);
		const policy = needsKit ? evidence(target) : null;
		// The Kit folder can be offline when the move does not reach it.
		const fencedRoot = rootRepair ? kitRoot : undefined;
		const kitStat = needsKit && fencedRoot ? lstat(fencedRoot) : null;
		if (needsKit && (!policy || fencedRoot && !kitStat?.isDirectory())) throw new Error(`The Kit folder or spheres file changed: ${fencedRoot ?? target}`);
		const kit = policy ? Object.assign(fencedRoot && kitStat ? { root: fencedRoot,
			identity: { dev: String(kitStat.dev), ino: String(kitStat.ino), birth: String(kitStat.birthtimeNs) } } : {}, { parents, policy,
			receipts, files: kitReceiptPaths(ctx, receipts), links: kitLinks.sort(),
			...(!writesPolicy && { readOnlyPolicy: true as const }),
			...(movedRules && { rules: true as const }),
			...(Object.keys(folderPaths).length ? { folderPaths } : {}),
			...(receipts.length ? { receiptAliases } : {}),
			...(Object.keys(aliasPaths).length ? { aliasPaths } : {}) }) : undefined;
		const change: SpheresChange = { id: "spheres", kind: "spheres_file", file, target: { path: target, parent }, expected, desired, drops,
			...(Object.keys(otherChoices).length && { otherChoices }),
			...(kit && { kit }), ...(bundlePaths.length && { bundlePaths }), ...(conflict && { conflict }) };
		if ((bindings || sources) && writesPolicy) try { patchMovePolicy(structuredClone(raw), change, from, to, h); }
		catch (error) { budget.mark(file); change.conflict = error instanceof Error ? error.message : String(error); }
		return change;
	} catch (error) {
		if (error instanceof KitRefusal) throw error;
		budget.mark(folder);
		return null;
	}
}

/** A startup reads the same Kit through its verified physical root or the
 * move's stable link. Keep portable aliases unchanged in the actual policy. */
export function kitStartupViews(raw: Raw, change: SpheresChange, from: string, to: string, h: string, bridgeRoot?: string) {
	const root = change.kit!.root;
	const after = change.kit!.readOnlyPolicy ? structuredClone(raw) : patchMovePolicy(structuredClone(raw), change, from, to, h);
	keepOldPaths(after, change);
	if (!root) return { configured: change.file, from, to, before: raw, after };
	const next = rebase(root, from, to), before = structuredClone(raw);
	function project(view: Raw, activeRoot: string) {
		if (!isMap(view.editors) || !isMap(view.editors.simul)) return;
		view.editors.simul.kit_folder = activeRoot;
		function translate(value: unknown) {
			const local = normalize(value, h);
			if (!local) return value;
			const real = canonicalPath(local);
			if (isUnder(real, root)) return rebase(real, root, activeRoot);
			if (isUnder(real, next)) return rebase(real, next, activeRoot);
			return value;
		}
		for (const sphere of array(view.spheres))
			if (isMap(sphere) && Array.isArray(sphere.bundles)) sphere.bundles = sphere.bundles.map(translate);
		if (isMap(view.projects)) for (const [key, entry] of Object.entries(view.projects))
			if (isMap(entry) && Array.isArray(entry.bundles)) view.projects[key] = { ...entry, bundles: entry.bundles.map(translate) };
		for (const entry of Object.values(basedOn(view) ?? {})) {
			const bundles = isMap(entry) && isMap(entry.overrides) && entry.overrides.bundles;
			if (isMap(bundles)) for (const field of ["add", "remove", "order"] as const)
				if (Array.isArray(bundles[field])) bundles[field] = bundles[field].map(translate);
		}
	}
	project(before, bridgeRoot ?? root);
	project(after, bridgeRoot ?? next);
	return { configured: change.file, from, to, before, after };
}

/** A linked worktree can still name the old primary checkout until its Git repair. Keep denies there,
 * but do not grant the moved project's bundles to a new folder at the old path. */
function keepOldPaths(after: Raw, change: SpheresChange) {
	const projects: Raw = isMap(after.projects) ? after.projects : {};
	for (const [key, entry] of Object.entries(change.expected.projects ?? {})) {
		if (Object.hasOwn(projects, key)) continue;
		if (!isMap(entry)) projects[key] = entry;
		else if (Object.hasOwn(entry, "deny")) projects[key] = { deny: entry.deny };
	}
	const spheres = array(after.spheres).filter(isMap);
	const keep = (folder: string, name: unknown) => {
		const deny = array(spheres.find(sphere => sphere.name === name)?.deny);
		if (!deny.length) return;
		const entry = isMap(projects[folder]) ? projects[folder] : {};
		projects[folder] = { ...entry, deny: [...new Set([...array(entry.deny), ...deny])] };
	};
	for (const [key, name] of Object.entries(change.expected.placements)) if (!Object.hasOwn(change.desired.placements, key)) keep(key, name);
	const rules = (part: Raw) => [...(typeof part.projects_folder === "string" ? [part.projects_folder] : []),
		...array(part.auto_adds).flatMap(add => isMap(add) && add.kind === "folder" && typeof add.value === "string" ? [add.value] : [])];
	for (const [name, part] of Object.entries(change.expected.folders)) {
		const now = rules(change.desired.folders[name]);
		for (const folder of rules(part)) if (!now.includes(folder)) keep(folder, name);
	}
	if (Object.keys(projects).length) after.projects = projects;
}

function patchBundlePaths(raw: Raw, change: SpheresChange) {
	let changedBundle = false;
	for (const edit of change.bundlePaths ?? []) {
		const row = array(raw.spheres).find(s => isMap(s) && s.name === edit.sphere);
		const link = basedOn(raw)?.[edit.sphere];
		const sources = edit.field === "bundle_sources";
		const target = edit.field === "bundles" ? row : sources ? bundleSources(raw) : isMap(link) && isMap(link.overrides) && link.overrides.bundles;
		if (!isMap(row) || row.template_id !== edit.sphereId || !isMap(target) ||
			(sources ? !edit.sphereId : edit.field !== "bundles" && (!isMap(link) || link.template_id !== edit.parentId)))
			throw new Error(`${edit.sphere} no longer owns the planned bundle paths`);
		const key = sources ? edit.sphereId! : edit.field;
		if (equal(target[key], edit.desired)) continue;
		if (!equal(target[key], edit.expected)) throw new Error(`The bundle paths for ${edit.sphere} changed`);
		target[key] = edit.desired;
		changedBundle = true;
	}
	return changedBundle;
}

/** Project exactly the approved fields for the live startup reader and the final write. */
export function patchMovePolicy(raw: Raw, change: SpheresChange, from: string, to: string, h: string): Raw {
	patchBundlePaths(raw, change);
	// Replay the planned spellings in file order. A coalesced alias has no destination
	// key of its own. A choice already at the destination keeps its original position.
	const aliases = change.kit?.folderPaths;
	const folderPath = (key: string) => aliases && Object.hasOwn(aliases, key) ? aliases[key] : relocatedPath(key, from, to, h);
	function rename(entries: Raw, expected: Raw, desired: Raw, choices: boolean) {
		const next: Raw = Object.create(null);
		for (const [key, value] of Object.entries(entries)) {
			if (!Object.hasOwn(expected, key) || Object.hasOwn(desired, key)) { next[key] = value; continue; }
			const folder = choices ? choiceFolder(key)! : key;
			const target = key.slice(0, key.length - folder.length) + folderPath(folder);
			if (Object.hasOwn(desired, target) && !Object.hasOwn(expected, target)) next[target] = desired[target];
		}
		for (const key of Object.keys(desired)) if (!Object.hasOwn(next, key)) throw new Error(`The policy entry for ${key} changed since the plan`);
		return next;
	}
	if (isMap(raw.placements) && Object.keys(change.expected.placements).length)
		raw.placements = rename(raw.placements, change.expected.placements, change.desired.placements, false);
	if (change.expected.choices && Object.keys(change.expected.choices).length && change.desired.choices && isMap(raw.editors) && isMap(raw.editors.simul))
		raw.editors.simul = rename(raw.editors.simul, change.expected.choices, change.desired.choices, true);
	if (change.expected.projects && isMap(raw.projects)) {
		// Overlapping entries supply bundles in file order. Rename in place rather than appending.
		const next: Raw = Object.create(null);
		for (const [key, entry] of Object.entries(raw.projects)) {
			if (!Object.hasOwn(change.expected.projects, key)) { next[key] = entry; continue; }
			const folder = folderPath(key);
			if (!change.desired.projects || !Object.hasOwn(change.desired.projects, folder))
				throw new Error(`The project entry for ${key} changed since the plan`);
			next[folder] = change.desired.projects[folder];
		}
		raw.projects = next;
	}
	for (const sphere of array(raw.spheres)) {
		if (!isMap(sphere) || typeof sphere.name !== "string" || !Object.hasOwn(change.desired.folders, sphere.name)) continue;
		const next = change.desired.folders[sphere.name];
		for (const field of ["projects_folder", "auto_adds", "bundles"] as const) {
			if (Object.hasOwn(next, field)) sphere[field] = next[field];
			else delete sphere[field];
		}
		// A plan from before logos does not name one: it leaves the logo alone.
		if (Object.hasOwn(next, "logo")) sphere.logo = next.logo;
	}
	const adopted = change.desired.adopted ?? {};
	if (Object.keys(adopted).length && isMap(raw.editors) && isMap(raw.editors.simul) && isMap(raw.editors.simul.adopted_bundles)) {
		for (const [name, record] of Object.entries(adopted)) {
			const current = raw.editors.simul.adopted_bundles[name];
			if (!isMap(current) || current.source !== change.expected.adopted?.[name]?.source)
				throw new Error(`The adopted bundle ${name} changed since the plan`);
			if (typeof record.source === "string") moveBundleSource(current, record.source);
		}
	}
	if (change.kit?.root && isMap(raw.editors) && isMap(raw.editors.simul)) raw.editors.simul.kit_folder = change.desired.kit_folder;
	return prepareBasedOn(null, raw, "stored", { home: h });
}

/** A rule or bundle left under `from` can come from an outside save in an entry the plan did not cover. */
function leftBehind(raw: Raw, from: string, to: string, h: string): boolean {
	// A bundle or a logo can keep another path to the folder on purpose: only its text counts.
	const relocate = (value: string) => relocatedPath(value, from, to, h);
	const moved = (value: unknown) => typeof value === "string" && relocate(value) !== value;
	const folder = (value: unknown) => typeof value === "string" && relocatedFolderPath(value, from, to, h) !== value;
	return array(raw.spheres).some(sphere => isMap(sphere) && (folder(sphere.projects_folder) || moved(sphere.logo)
			|| array(sphere.bundles).some(moved) || array(sphere.auto_adds).some(add => isMap(add) && add.kind === "folder" && folder(add.value))))
		|| (isMap(raw.placements) && Object.keys(raw.placements).some(folder))
		|| (isMap(raw.projects) && Object.entries(raw.projects).some(([key, entry]) =>
			folder(key) || isMap(entry) && array(entry.bundles).some(moved)))
		|| Object.values(basedOn(raw) ?? {}).some(link => isMap(link) && isMap(link.overrides) && isMap(link.overrides.bundles)
			&& Object.values(link.overrides.bundles).some(list => array(list).some(moved)))
		|| Object.values(bundleSources(raw) ?? {}).some(roles => !equal(roles, relocateBundleRoles(array(roles), relocate)));
}

export function applySpheres(change: SpheresChange, from: string, to: string, at: (p: string) => string,
	kit?: { move: string; policyEntry?: PolicyEntryMove;
		/** Whether the planned policy bytes went before this step wrote them: a save from outside. */
		arrived(file: string): boolean;
		/** False: the file no longer holds `base`, and nothing was written. */
		publish(file: string, raw: Raw, base: string): boolean; finish(file: string): void }, h = home()) {
	const file = at(change.target.path);
	const sides = [change.expected, change.desired];
	const knownKeys = { placements: new Set(sides.flatMap(side => Object.keys(side.placements))),
		projects: new Set(sides.flatMap(side => Object.keys(side.projects ?? {}))),
		choices: change.expected.choices && new Set(sides.flatMap(side => Object.keys(side.choices ?? {}))),
		otherChoices: change.otherChoices };
	const names = new Set(Object.keys(change.expected.folders)), records = new Set(Object.keys(change.expected.adopted ?? {}));
	requireParent(file, change.target.parent);
	withLock(`${file}.lock`, () => {
		requireParent(file, change.target.parent);
		requireRegular(file);
		if (kit?.policyEntry) {
			const current = linkTarget(kit.policyEntry.entry);
			if (current !== kit.policyEntry.stage && current !== file) throw new Error(`${kit.policyEntry.entry} no longer names the Kit policy`);
		} else if (linkTarget(at(change.file)) !== file) throw new Error(`${change.file} no longer names ${file}`);
		// A save from outside between the read and the write: make the change again on the new text.
		for (let attempt = 0; attempt < 5; attempt++) {
			// The whole file can differ from the plan: the operands below decide.
			// An unfenced repair has no evidence that rules outside its planned fields stayed put.
			const outside = !kit || kit.arrived(file);
			if (change.kit?.readOnlyPolicy && !outside) { kit!.finish(file); return; }
			const current = kit ? text(file) : fs.readFileSync(file);
			const source = current?.toString();
			if (source === undefined) throw new Error(`Cannot read ${file}`);
			let raw: unknown;
			try { raw = kit || change.conflict ? parseWriterJson(source) : rawForWrite(file, source); }
			catch (error) {
				// An ordinary (unfenced) repair can also have arrived by hand.
				if (!(error instanceof Refused && error.code === "owner-hand")) throw error;
				raw = parseWriterJson(source);
			}
			if (!isMap(raw) || numericValue(raw.version) !== 2 || !Array.isArray(raw.spheres))
				throw new Error(`${file} is not a version 2 spheres file`);
			const twice = (kit || change.conflict || raw.owner !== "tools") && duplicateKey(source);
			if (twice) throw new Error(`${file}: ${twice}`);
			const actual = operands(raw, from, to, h, knownKeys, names, records);
			const matches = equal(actual, change.desired);
			if (matches && !patchBundlePaths(raw, change)) {
				if ((outside || change.conflict || raw.owner !== "tools") && leftBehind(raw, from, to, h))
					throw new Error(change.conflict ?? `${file} has different placement or folder rules`);
				kit?.finish(file);
				return;
			}
			if (change.conflict) throw new Error(change.conflict);
			if (change.kit?.readOnlyPolicy) throw new Error(`${file} has different placement or folder rules`);
			if (raw.owner !== "tools") throw new Error(`${file} must have the tools owner`);
			if (!matches && !equal(actual, change.expected)) throw new Error(`${file} has different placement or folder rules`);
			refuseNotPlain(file, lstat(file) ?? null);
			const next = matches ? prepareBasedOn(null, raw, "stored", { home: h }) : patchMovePolicy(raw, change, from, to, h);
			if (outside && leftBehind(next, from, to, h)) throw new Error(`${file} has different placement or folder rules`);
			if (change.drops.length) {
				const policy = canonicalSpheresFile(spheresFileFrom({ ...next, placements: {} }, h));
				for (const drop of change.drops) {
					if (which([drop.path], policy, h).in_sphere !== drop.sphere)
						throw new Error(`${drop.path} no longer has the planned display sphere`);
				}
			}
			if (kit) {
				if (!kit.publish(file, next, source)) continue;
				kit.finish(file);
				return;
			}
			try {
				withImage(file, JSON.stringify(next, null, 2) + "\n", "folder move", temp => writeJsonAtomic(file, next, temp, current));
			} catch (error) {
				if (error instanceof Refused && error.code === "target-changed") continue;
				throw error;
			}
			syncFile(file);
			syncFile(path.dirname(file));
			return;
		}
		throw new Error(`The spheres file changed: ${file}`);
	}, { move: kit?.move });
}
