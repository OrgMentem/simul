import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalExisting, canonicalPath } from "../../anchors";
import { moduleFileProblem } from "../../bundle";
import { linkTarget, portablePath } from "../../paths";
import { array, folderPath, isMap, KIT_ITEMS, kitAttachmentPath, kitFolderOf, kitItemName, NAME_RE, parseSpheresFile, type SpheresFile, problemText, sphereFolders } from "../../spheres-file";
import { entries as journals } from "../journal";
import type { HostOwnerCheck } from "../scan-owners";
import type { LocalState, Owner } from "../owners/index";
import { absolute, accessList, attributes, equal, evidence, exists, FieldRefusal, matches, plainPath, readText, real, refuse, refuseAt, refuseNotPlain, stat, under, type AccessEntry } from "./disk";
import { linkedEntries, linkFolder } from "../../paths";
import { get, value, type Edit, type Key } from "./fields";
import type { Item, Request, Scan } from "./plan";
import { stepPaths, type Plan, type StepBuilder, type PolicyGuard } from "./steps";
import { sameInode } from "./folder-steps";
import { providerMoves, providerPathType, retainedImports } from "./module-closure";
import { ClaimInSource, deliveredCopy, hostName, managedOn } from "../kit-owner";
import { scanBlobs } from "../secrets";
import { holdsProjectDenies, requireProjectDenySupport } from "../deny";
import { PlaintextSecret } from "../secret-steps";

interface FolderPlanner {
	ctx: LocalState; scan: Scan; builder: StepBuilder; reserve(): string;
	checkChezmoi: HostOwnerCheck;
	owner(file: string, use?: "item" | "policy" | "create"): Owner;
	policyEdit(edits: Edit[], guard: Omit<PolicyGuard, "before" | "after">): void;
	shelfRelocation?: Plan["shelfRelocation"];
	policy: SpheresFile;
	warnings: Set<string>; preview: Item[];
	/** The one policy edit changes only the owner record (`authorize`'s `ownerField`). */
	ownerField: boolean;
}

const root = ["editors", "simul"];
const disk = (file: string) => stat(file)?.isDirectory() === true;
const overlap = (a: string, b: string) => under(a, b) || under(b, a);
const strictDirectory = (file: string) => {
	plainPath(file);
	if (!disk(file)) refuse(`No folder at ${file}`);
};
function policyEdit(p: FolderPlanner, keys: Key[], next: unknown, parents?: number[]) {
	const { policy } = p.scan;
	if (!policy.present) {
		if (policy.reason === "no file") refuse("Set up the spheres file first");
		refuse(problemText(policy.problems[0]), "Open in editor");
	}
	return { keys, before: get(p.scan.policy.raw, keys), after: value(next), parents };
}
function localSafety(ctx: LocalState, file: string) {
	plainPath(file);
	if (overlap(file, ctx.dir) || under(ctx.policy, file) || overlap(file, ctx.global) || overlap(file, path.join(ctx.config, "shelf")) ||
		file.split(path.sep).some(part => [".git", "node_modules", ".tern-plugins"].includes(part))) refuse(`Choose a different Kit folder: ${file}`);
}
function checkedKitFolder(policy: SpheresFile, home: string) {
	const kit = kitFolderOf(policy, home);
	if (!policy.present) return kit;
	const editor = get(policy.raw, root).value;
	if (!isMap(editor)) return kit;
	if ("kit_folder" in editor && !kit) refuse("The Kit folder in the spheres file is invalid", "Open in editor");
	const records = editor.adopted_bundles;
	if (records !== undefined && (!kit || !isMap(records) || Object.keys(records).length !== Object.keys(kit.bundles).length))
		refuse("The adopted bundles in the spheres file are invalid", "Open in editor");
	return kit;
}

/** An unfinished change to these folders is recovered first. Finished ones stay open to Undo: an older one is
 * refused once this change touches the same files (`laterChange`). */
function busy(p: FolderPlanner, roots: string[]) {
	for (const j of journals(p.ctx)) {
		if (j.phase !== "pending") continue;
		const files = j.plan.steps.flatMap(stepPaths);
		if (files.some(file => roots.some(root => overlap(file, root))))
			refuse(`Open recovery entry ${j.plan.id} touches ${roots[0]}`, "Review journal");
	}
}
function space(target: string, files: string[]) {
	let dir = target;
	while (!disk(dir)) dir = path.dirname(dir);
	const diskSpace = fs.statfsSync(dir, { bigint: true });
	let need = 0n;
	const free = diskSpace.bavail * diskSpace.bsize;
	const measure = (file: string) => {
		const info = stat(file);
		refuseNotPlain(file, info);
		need += ((info.size + diskSpace.bsize - 1n) / diskSpace.bsize + 1n) * diskSpace.bsize;
		if (need > free) refuse(`Not enough space at ${dir}`);
		if (info.isDirectory()) for (const child of fs.readdirSync(file)) measure(path.join(file, child));
	};
	for (const file of files) measure(file);
}

export function setupFolder(p: FolderPlanner, request: Request): NonNullable<Plan["kitFolder"]> {
	const { ctx, scan, builder } = p;
	if (checkedKitFolder(scan.policy, scan.home)) refuse("The Kit folder is already set up");
	const dest = request.destination === undefined ? ctx.kit : absolute(request.destination);
	localSafety(ctx, dest);
	// Move folder must leave Kit in place. Name the closest known folder that would have to stay with it.
	let enclosing: string | undefined;
	const consider = (folder: string) => {
		if ((!enclosing || folder.length > enclosing.length) && under(dest, folder)) enclosing = folder;
	};
	if (scan.policy.present) {
		for (const sphere of scan.policy.spheres) for (const folder of sphereFolders(sphere)) consider(folder);
		for (let dir = dest; dir !== path.dirname(dir); dir = path.dirname(dir)) {
			if (Object.hasOwn(scan.policy.placements, dir) || Object.hasOwn(scan.policy.projects, dir)) {
				consider(dir);
				break;
			}
		}
	}
	for (const project of request.projects ?? []) consider(canonicalPath(absolute(project)));
	if (enclosing) p.warnings.add(`You cannot move ${enclosing} with Move folder while the Kit folder is here.`);
	if (!under(dest, ctx.config)) p.owner(path.dirname(dest), "create");
	const shelf = plainPath(path.join(ctx.config, "shelf")), nextShelf = path.join(dest, "shelf");
	busy(p, [shelf, dest]);
	const current = stat(dest);
	if (current && !current.isDirectory()) refuse(`The Kit folder path is occupied: ${dest}`);
	p.checkChezmoi([dest, shelf]);
	if (exists(nextShelf) && (exists(shelf) || !disk(nextShelf))) refuse(`The Shelf path is occupied: ${nextShelf}`);
	if (!scan.policy.present) builder.mkdir(ctx.config);
	builder.mkdir(path.join(dest, "bundles", ".attach"));
	if (exists(shelf)) {
		strictDirectory(shelf);
		let parent = dest;
		while (!disk(parent)) parent = path.dirname(parent);
		const item = evidence(shelf)!;
		if (String(stat(parent)!.dev) === item.dev) {
			builder.move(shelf, nextShelf, item);
			p.shelfRelocation = { from: shelf, to: nextShelf, nodes: [] };
		}
		else {
			space(nextShelf, [shelf]);
			const nodes: NonNullable<Plan["shelfRelocation"]>["nodes"] = [];
			const seen = new Set<string>();
			for (const j of journals(ctx)) {
				if (j.phase !== "done" || j.parent || j.closed) continue;
				for (const step of j.inverse) {
					if (!step) continue;
					const file = step.type === "move" ? step.from : step.type === "file" || step.type === "rmdir" ? step.path : undefined;
					const proof = step.type === "move" ? step.item : step.type === "file" || step.type === "rmdir" ? step.created : undefined;
					if (!file || !proof || !under(file, shelf) || seen.has(file)) continue;
					const current = evidence(file);
					if (!current || (step.type === "rmdir" ? !sameInode(file, proof) : !matches(current, proof))) continue;
					seen.add(file);
					nodes.push({ path: file, item: current });
				}
			}
			const hold = path.join(ctx.config, `.kit-shelf-${p.reserve()}`);
			const stage = path.join(path.dirname(dest), `.kit-shelf-${p.reserve()}`);
			builder.steps.push({ type: "stage-tree", from: shelf, to: nextShelf, item, stage },
				{ type: "hold-original", from: shelf, to: hold, item, copy: nextShelf });
			p.shelfRelocation = { from: shelf, to: nextShelf, nodes };
		}
		for (let i = 0; i < p.preview.length; i++) {
			const item = p.preview[i];
			if (item.bundle === shelf) p.preview[i] = { ...item, path: path.join(nextShelf, path.relative(shelf, item.path)), bundle: nextShelf };
		}
		p.warnings.add(`Move the Shelf to ${nextShelf}`);
	} else builder.mkdir(nextShelf);
	// The host that sets up the Kit folder owns it: other hosts show it read-only.
	const owner = { id: ctx.host, name: hostName() };
	if (!scan.policy.present && scan.policy.reason === "no file") {
		const file = plainPath(ctx.policy);
		p.checkChezmoi([file]);
		const text = JSON.stringify({ version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: portablePath(dest, scan.home), kit_owner: owner } } }, null, 2) + "\n";
		builder.steps.push({ type: "file", path: file, text, create: true });
		p.policy = parseSpheresFile(text, scan.home);
	} else p.policyEdit([policyEdit(p, [...root, "kit_folder"], portablePath(dest, scan.home), [0, 1]), policyEdit(p, [...root, "kit_owner"], owner, [0, 1])],
		{ kind: "kit", key: dest });
	return { path: dest, ...(current && { identity: { dev: String(current.dev), ino: String(current.ino), birth: String(current.birthtimeNs) } }) };
}

/** The first bytes of well-known binary formats (images, fonts, PDF, zip and Office, gzip, wasm, SQLite, Mach-O, ELF):
 * files that hold no plain text to check for secrets. */
const BINARY = /^(\x89PNG|\xff\xd8\xff|GIF8|RIFF[^]{4}WEBP|[^]{4}ftyp(avif|heic|heix|mif1)|\0\0\x01\0|\0\x01\0\0|OTTO|true|ttcf|wOFF|wOF2|%PDF-|PK(\x03\x04|\x05\x06)|\x1f\x8b|\0asm|SQLite forma|\x7fELF|\xfe\xed\xfa[\xce\xcf]|[\xce\xcf]\xfa\xed\xfe|\xca\xfe\xba\xbe)/;

export function adoptFolder(p: FolderPlanner, request: Request) {
	const { ctx, scan, builder } = p;
	const kit = checkedKitFolder(scan.policy, scan.home);
	if (!kit || !scan.policy.present) refuse("Set up the Kit folder first");
	const kitPath = real(kit.path);
	strictDirectory(kitPath);
	const source = absolute(request.path);
	strictDirectory(source);
	const roots = scan.policy.spheres.flatMap(s => [ ...(s.projects_folder ? [path.join(s.projects_folder, ".agents")] : []), ...s.bundles ]);
	if (!roots.includes(source) || overlap(source, kitPath) || overlap(source, ctx.global)) refuse(`Select a sphere bundle outside the Kit folder: ${source}`);
	const own = scan.policy.spheres.filter(s => s.projects_folder && real(path.join(s.projects_folder, ".agents")) === source);
	if (own.length > 1) refuse(`Two spheres have the same own bundle: ${source}`);
	if (request.ownSphere !== undefined && request.ownSphere !== own[0]?.name) refuse(`The sphere for ${source} changed. Choose the bundle again.`);
	const name = request.name === undefined ? own[0]?.name ?? path.basename(source) : request.name;
	if (typeof name !== "string" || !NAME_RE.test(name)) throw new FieldRefusal("Give the bundle a name with lower-case letters, numbers, underscores or dashes", "name");
	if (Object.values(kit.bundles).some(b => real(b.source) === source)) refuse(`The bundle is already in Kit: ${source}`);
	const dest = path.join(kitPath, "bundles", name);
	if (exists(dest) || Object.hasOwn(kit.bundles, name)) throw new FieldRefusal(`The bundle name or path is already in use: ${dest}`, "name");
	plainPath(dest);
	if ([...roots, ...Object.values(kit.bundles).map(b => b.source)].some(root => real(root) !== source && overlap(real(root), source) || overlap(real(root), dest)))
		refuse(`An attachment root overlaps ${source} or ${dest}`, "Open in editor");
	if (["package.json", "plugin.json"].some(file => exists(path.join(source, file)))) refuse(`A package owns ${source}`, "Open source");
	const sourceNames = fs.readdirSync(source).sort();
	// A marker auto-add can name a file inside this bundle. An adopted entry
	// becomes a link outside the project, and omp's marker check accepts only a
	// path inside the project root. Keep such an entry where it is, and say which
	// marker holds it, so the session keeps the sphere and its denies.
	// `why` is the draft's Stays text, `problem` the provider-move cause.
	const heldEntries = new Map<string, { why: string; problem: string }>();
	// A matching marker resolves inside the project root. Any ancestor of the
	// bundle, or the bundle itself, can be that root.
	const ancestors: string[] = [];
	for (let dir = source; ; dir = path.dirname(dir)) {
		ancestors.push(dir);
		if (dir === path.dirname(dir)) break;
	}
	for (const sphere of scan.policy.spheres) {
		for (const add of sphere.auto_adds) {
			if (add.kind !== "marker" || add.value.startsWith("kata:")) continue;
			for (const root of ancestors) {
				const target = canonicalExisting(path.resolve(root, add.value));
				if (!target.exists || target.path === source || !under(target.path, source)) continue;
				const entry = path.relative(source, target.path).split(path.sep, 1)[0];
				const marker = `${sphere.name}: ${add.value}`;
				if (!heldEntries.has(entry)) heldEntries.set(entry, { why: `marker ${marker} points into it`, problem: `stays for marker ${marker}` });
			}
		}
	}
	// A linked entry lives in another folder (a dotfiles tool, often): it stays, and it stays
	// that folder's to edit.
	const links = linkedEntries(source, sourceNames);
	for (const [name, target] of links) {
		if (!heldEntries.has(name)) heldEntries.set(name, { why: `link to ${target}`, problem: `is a link to ${target}` });
	}
	const providers = providerMoves(source, dest, sourceNames, new Map([...heldEntries].map(([name, held]) => [name, held.problem])));
	const held = sourceNames.filter(name => heldEntries.has(name) && (kitItemName(name) || providers.modules.has(name)));
	const adoptedEntries = sourceNames.filter(name => providers.moving.has(name));
	if (!adoptedEntries.length) {
		if (held.length && held.every(name => links.has(name))) {
			const folder = linkFolder(held.map(name => links.get(name)!), scan.home);
			refuseAt(folder ?? source, `The items in ${source} are links ${folder ? `into ${folder}` : "to other folders"}. Edit them there.`, "Open source");
		}
		refuse(held.length ? `No Kit items can move from ${source}: ${held.map(name => `${path.join(source, name)} (${heldEntries.get(name)!.why})`).join(", ")}`
			: `No Kit items to move in ${source}`, "Open in editor");
	}
	// What stays in the source folder, and why: the draft shows each one.
	const stays = [
		...held.map(name => ({ path: path.join(source, name), why: heldEntries.get(name)!.why })),
		...providers.staying.map(({ file, why }) => ({ path: file, why })),
	];
	const inputs = adoptedEntries.map(name => path.join(source, name));
	// Undo puts back the files, not their attributes or access lists; a secret in them would move into the Kit folder.
	// Each keeps the draft (`adoptSurprises` reads the warnings), and so does text the secret scan cannot read.
	// macOS gives each new file the access entries its folders pass on. Kit stages the copy in the Kit folder, and Undo
	// stages its own beside the source folder, so a file keeps its list only when it holds exactly what the source
	// folder, its parent and the Kit folder all pass on.
	let kitParent = path.dirname(dest);
	while (!exists(kitParent)) kitParent = path.dirname(kitParent);
	const passed = (folder: string) => accessList(folder).filter(({ flags }) => flags.includes("file_inherit") || flags.includes("directory_inherit"));
	const given = passed(source), shape = (rows: AccessEntry[]) => rows.map(({ rule, flags }) => `${rule} ${flags.filter(flag => flag.endsWith("_inherit")).sort()}`).sort();
	const provable = [kitParent, path.dirname(source)].every(folder => equal(shape(given), shape(passed(folder)))) && !given.some(({ flags }) => flags.includes("limit_inherit"));
	const attributed: string[] = [], secrets: string[] = [], unread: string[] = [];
	const inspect = (file: string) => {
		const info = fs.lstatSync(file), shown = path.relative(source, file), found = attributes(file);
		const held = accessList(file), wanted = given.filter(({ flags }) => flags.includes("file_inherit") || info.isDirectory() && flags.includes("directory_inherit"));
		if ((held.length || wanted.length) && !(provable && held.every(({ flags }) => flags.includes("inherited"))
			&& equal(held.map(({ rule }) => rule).sort(), wanted.map(({ rule }) => rule).sort()))) found.push("an access control list");
		if (found.length) attributed.push(`${shown} (${found.join(", ")})`);
		if (info.isDirectory()) for (const entry of fs.readdirSync(file).sort()) inspect(path.join(file, entry));
		else if (info.isFile()) {
			const bytes = fs.readFileSync(file), head = bytes.toString("latin1", 0, 12);
			// UTF-16 says so in its first bytes (UTF-32 starts alike). Other zero bytes mean a binary file or unmarked text.
			const encoding = head.startsWith("\xff\xfe\0\0") ? undefined : head.startsWith("\xff\xfe") ? "utf-16le"
				: head.startsWith("\xfe\xff") ? "utf-16be" : bytes.includes(0) ? undefined : "utf-8";
			// A binary file can hold plain text too (a zip stores small files as they are), so its bytes are read as well.
			const text = encoding ? new TextDecoder(encoding).decode(bytes) : bytes.toString("latin1");
			for (const hit of scanBlobs([{ path: file, text }])) secrets.push(`${shown} line ${hit.line} (${hit.category})`);
			if (!encoding && !BINARY.test(head)) unread.push(shown);
		}
	};
	inputs.forEach(inspect);
	for (const [rows, problem] of [[attributed, "Undo cannot put back extended attributes or access lists"],
		[secrets, "Possible plaintext secret moves to the Kit folder"], [unread, "Kit cannot check for a secret in"]] as const)
		if (rows.length) p.warnings.add(`${problem}: ${rows.slice(0, 2).join(", ")}${rows.length > 2 ? ` and ${rows.length - 2} more` : ""}`);
	busy(p, [source, dest]);
	p.owner(ctx.policy, "policy");
	if (!["kit", "plain", "git"].includes(p.owner(dest, "create").kind)) refuse(`Another tool manages ${dest}`, "Open source");
	const owner = p.owner(source);
	if (owner.kind !== "plain" && owner.kind !== "git") refuse(`Another tool manages ${source}`, "Open source");
	p.checkChezmoi([dest, ...inputs]);
	space(dest, inputs);
	const stagedRoot = path.join(path.dirname(dest), `.kit-bundle-${p.reserve()}`);
	builder.mkdir(stagedRoot);
	builder.made.add(dest);
	const entries = adoptedEntries.map(name => {
		const sourcePath = path.join(source, name), copy = path.join(stagedRoot, name), item = evidence(sourcePath)!;
		builder.steps.push({ type: "stage-tree", from: sourcePath, to: copy, item, stage: path.join(path.dirname(dest), `.kit-${p.reserve()}`) });
		return { source: sourcePath, copy, item };
	});
	builder.steps.push({ type: "check-staged", root: source, stagedRoot, sourceNames, names: adoptedEntries, entries },
		{ type: "publish-bundle", from: stagedRoot, to: dest });
	const attachment = kitAttachmentPath(kitPath, name, source);
	if (attachment !== dest) {
		if (exists(attachment)) throw new FieldRefusal(`The attachment path is occupied: ${attachment}`, "name");
		plainPath(attachment);
		builder.mkdir(path.dirname(attachment));
		builder.made.add(attachment);
		builder.steps.push({ type: "link", path: attachment, target: path.relative(path.dirname(attachment), dest), create: true, attachment: true });
	}
	for (const { source, copy, item } of entries) {
		const retain = path.join(path.dirname(path.dirname(source)), `.kit-original-${p.reserve()}`);
		const published = path.join(dest, path.basename(copy));
		if (exists(retain) || exists(`${retain}-dispose`)) refuse(`A journal path is occupied: ${retain}`);
		builder.steps.push({ type: "hold-original", from: source, to: retain, item, copy: published,
			link: path.relative(path.dirname(source), published) });
	}
	const retained = sourceNames.filter(name => !providers.moving.has(name) && (KIT_ITEMS as readonly string[]).includes(name));
	const adoption = policyEdit(p, [...root, "adopted_bundles", name], { source: portablePath(source, scan.home), entries: adoptedEntries,
		...(own[0] && { sphere: own[0].name }),
		...(providers.staying.length || retained.length ? { keep_source: true } : {}),
		...(providers.staying.length && { source_modules: providers.staying.map(({ file }) => path.relative(source, file)) }),
		...(providers.imports && { source_imports: providers.imports }),
		...(retained.length && { source_entries: retained }) }, [0, 1, 2]);
	const common: Edit[] = [adoption], paths: Edit[] = [], converted: Edit[] = [], converts: Edit[] = [];
	for (const sphere of scan.policy.spheres) {
		const keys = ["spheres", { sphere: sphere.name }];
		if (sphere === own[0] && sphere.projects_folder) {
			const folder = portablePath(sphere.projects_folder, scan.home), field = [...keys, "projects_folder"];
			if (get(scan.policy.raw, field).value !== folder) common.push(policyEdit(p, field, folder));
		}
		const field = [...keys, "bundles"], previous = array(get(scan.policy.raw, field).value);
		const attaches = (entry: unknown) => {
			const folder = folderPath(entry, scan.home);
			return folder !== null && real(folder) === source;
		};
		const normalized = previous.map(entry => attaches(entry) ? portablePath(source, scan.home) : entry);
		const rewritten = normalized.some((entry, i) => entry !== previous[i]);
		if (rewritten) paths.push(policyEdit(p, field, normalized));
		const kept = previous.filter(entry => !attaches(entry));
		if (!own[0] || sphere === own[0] || kept.length === previous.length) {
			if (rewritten) converted.push(policyEdit(p, field, normalized));
			continue;
		}
		const uses = get(scan.policy.raw, [...keys, "also_use"]);
		if (uses.value != null && !Array.isArray(uses.value)) refuse(`The also_use of ${sphere.name} is not a list`, "Fix the spheres file");
		const alsoUse = policyEdit(p, [...keys, "also_use"], [...new Set([...sphere.also_use, own[0].name])]);
		converted.push(policyEdit(p, field, kept), alsoUse);
		converts.push({ keys: field, before: value(normalized), after: value(kept) }, alsoUse);
	}
	if (request.alsoUse === true && !converts.length) refuse("No paths can change to Also use");
	p.policyEdit([...common, ...(request.alsoUse === true ? converted : paths)], { kind: "kit", key: source });
	for (let i = 0; i < p.preview.length; i++) {
		const item = p.preview[i];
		if (item.bundle !== source) continue;
		if (entries.some(entry => under(item.path, entry.source)))
			p.preview[i] = { ...item, bundle: dest, path: path.join(dest, path.relative(source, item.path)) };
		else p.preview[i] = { ...item, bundle: dest };
	}
	// Kit's check of what loads reads neither prompts nor executable providers: they move unchanged.
	const unchecked = [
		...(adoptedEntries.includes("prompts") ? ["prompts"] : []),
		...(providers.modules.size || adoptedEntries.some(name => /\.[jt]s$/.test(name)) ? ["providers"] : []),
	];
	return { source, dest, converts, moves: adoptedEntries, stays, unchecked };
}

/**
 * `kit owner claim`: this host manages the Kit from now on. The host that managed it reads the change with the
 * spheres file, and its own copy then turns read-only. A copy omp-devbox-sync delivers is refused: the next
 * push would replace every change made here.
 */
export function claimOwner(p: FolderPlanner) {
	const { ctx, scan } = p;
	const kit = checkedKitFolder(scan.policy, scan.home);
	if (!kit || !scan.policy.present) refuse("Set up the Kit folder first");
	const host = managedOn(scan.policy, scan.home);
	if (host === undefined) refuse("This host already manages this Kit");
	if (deliveredCopy(kit.path, scan.home)) refuse(`This Kit is a copy omp-devbox-sync delivers from ${host}. The next push would replace any change here. Change Kit on ${host}.`);
	p.ownerField = true;
	// A claim and its Undo stay recoverable only as one owner-record patch: no chezmoi deployment step.
	const writer = p.owner(ctx.policy, "policy");
	if (writer.kind === "chezmoi") throw new ClaimInSource(writer.physical);
	p.policyEdit([policyEdit(p, [...root, "kit_owner"], { id: ctx.host, name: hostName() }, [0, 1])], { kind: "kit", key: kit.path });
	p.warnings.add(`${host} stops managing this Kit once it reads this spheres file`);
}

export function linkExisting(p: FolderPlanner, request: Request): NonNullable<Plan["kitFolder"]> {
	const { ctx, scan, builder } = p;
	// Only the last part can be an alias: a linked parent (a Stow `~/.config`) is the same folder.
	const place = (file: string) => path.join(real(path.dirname(file)), path.basename(file));
	const existing = place(absolute(request.destination));
	// A host that does not manage the Kit gets it delivered at its configured path, often as a link to the
	// owner's current generation (omp-devbox-sync). Links go through that stable path, never into one
	// generation, and this host writes nothing inside the Kit: the owner ships the rest.
	const alias = fs.lstatSync(existing, { throwIfNoEntry: false })?.isSymbolicLink() === true;
	const phys = alias ? real(existing) : existing;
	strictDirectory(phys);
	localSafety(ctx, phys);
	// A clone with spheres file history holds its snapshot at policy/spheres.json. This host gets a plain copy of it;
	// Kit links only to the old <kit>/spheres.json of a clone without that snapshot: a link into a clone with history
	// would let a checkout change this host's live file.
	const linked = path.join(phys, "spheres.json"), snapshot = path.join(phys, "policy", "spheres.json");
	const cloned = exists(snapshot) ? snapshot : linked;
	const present = scan.policy.present;
	// Without its byte order mark: the spheres file loaders refuse one, and this text becomes the host's file.
	const policyText = present || !exists(cloned) ? null : readText(plainPath(cloned)).replace(/^\uFEFF/, "");
	const policy: SpheresFile = present ? scan.policy : parseSpheresFile(policyText, scan.home);
	const kit = checkedKitFolder(policy, scan.home);
	if (!kit || policy.problems.length) refuse("This host needs the spheres file with the Kit folder and adopted bundles", "Copy the spheres file from the first host");
	// An imported spheres file's project denies need an extension that reads them on this host.
	if (!present && holdsProjectDenies(policy)) requireProjectDenySupport(scan.home, scan.agentDir);
	const elsewhere = managedOn(policy, scan.home) !== undefined;
	// Only the delivered Kit path itself may be a link, and only on a host that does not manage the Kit.
	if (alias && !(elsewhere && place(kit.path) === existing)) plainPath(existing);
	const kitRoots = [existing, phys, kit.path, real(kit.path)];
	const insideKit = (file: string) => kitRoots.some(root => under(file, root) || under(real(path.dirname(file)), root));
	/** A path below the Kit, checked for links at its physical place. */
	const inKit = (file: string) => { plainPath(path.join(phys, path.relative(existing, file))); return file; };
	const missing = new Map<string, string>();
	const need = (file: string, kind?: "file" | "dir") => {
		if (kind || !missing.has(file)) missing.set(file, kind ? `This host needs a ${kind === "dir" ? "folder" : "file"} at ${file}` : `This host needs ${file}`);
	};
	for (const name of ["bundles", "shelf"]) {
		const file = plainPath(path.join(phys, name));
		if (!exists(file)) need(file); else strictDirectory(file);
	}
	if (!present) builder.mkdir(ctx.config);
	function link(file: string, target: string) {
		if (real(file) === real(target) && stat(file)?.isSymbolicLink()) return;
		plainPath(path.dirname(file));
		if (exists(file)) refuse(`The link path is occupied: ${file}`, "Open in editor");
		if (!disk(path.dirname(file)) && !builder.made.has(path.dirname(file))) { need(path.dirname(file)); return; }
		builder.steps.push({ type: "link", path: file, target: path.relative(path.dirname(file), target), create: true });
		return file;
	}
	const newLinks: string[] = [];
	const configured = place(kit.path);
	const add = (file: string, target: string) => {
		// The one write at the Kit path itself: the configured path, absent, as this host's alias to the copy.
		if (elsewhere && !(file === configured && target === existing) && insideKit(file)) {
			if (!(real(file) === real(target) && stat(file)?.isSymbolicLink())) need(file);
			return;
		}
		if (link(file, target)) newLinks.push(file);
	};
	// A configured path that already reaches this folder needs no link.
	if (real(configured) !== phys) {
		localSafety(ctx, configured);
		add(configured, existing);
	}
	if (!present && cloned === snapshot) {
		plainPath(path.dirname(ctx.policy));
		if (exists(ctx.policy)) refuse(`The spheres file path is occupied: ${ctx.policy}`, "Open in editor");
		// The file step holds the whole text in the plaintext draft: a secret in the clone's snapshot refuses first.
		const [hit] = scanBlobs([{ path: snapshot, text: policyText! }]);
		if (hit) throw new PlaintextSecret(hit);
		builder.steps.push({ type: "file", path: ctx.policy, text: policyText!, create: true });
		p.warnings.add(`Copy ${snapshot} to ${ctx.policy} as this host's spheres file`);
	// Through the given path, as every link: an alias's generation can go.
	} else if (!present) add(ctx.policy, path.join(existing, "spheres.json"));
	for (const [name, record] of Object.entries(kit.bundles)) {
		const dest = path.join(existing, "bundles", name);
		localSafety(ctx, record.source);
		if (overlap(record.source, existing) || overlap(record.source, kit.path)) refuse(`A bundle source overlaps the Kit folder: ${record.source}`);
		if (record.sphere && !policy.spheres.some(s => s.name === record.sphere && s.projects_folder && real(path.join(s.projects_folder, ".agents")) === real(record.source)))
			refuse(`The own bundle path differs on this host: ${record.source}`, "Open in editor");
		const attachment = kitAttachmentPath(existing, name, record.attachmentBase ?? record.source);
		if (attachment !== dest && exists(dest)) add(attachment, dest);
		for (const entry of record.sourceModules ?? []) {
			const file = path.join(record.source, entry);
			const problem = moduleFileProblem(file);
			if (!problem) continue;
			if (problem === "ENOENT" || problem === "ENOTDIR") {
				if (fs.lstatSync(file, { throwIfNoEntry: false })?.isSymbolicLink()) {
					p.warnings.add(`Broken provider link: ${file} → ${fs.readlinkSync(file)}`);
					need(linkTarget(file));
				} else need(file);
			} else if (problem === "ELOOP") p.warnings.add(`Provider link loops: ${file}`);
			else p.warnings.add(`${problem === "not-file" ? "Not a provider file" : "Cannot read provider"}: ${file}`);
		}
		if (record.sourceModules?.length) {
			const imports = record.imports ?? retainedImports(record.source, record.sourceModules);
			for (const entry of imports.paths) {
				const [name, kind] = typeof entry === "string" ? [entry] : entry;
				const file = path.resolve(record.source, name);
				let actual = providerPathType(file);
				if (actual === "missing" && record.entries.some(name => under(file, path.join(record.source, name))))
					actual = providerPathType(path.join(dest, path.relative(record.source, file)));
				if (actual === "missing") need(file);
				else if (!kind || actual === "unchecked") p.warnings.add(`Unchecked provider path: ${file}`);
				else if (actual !== kind) need(file, kind);
			}
			for (const [name, spec] of imports.packages) {
				const file = path.resolve(record.source, name);
				try { Bun.resolveSync(spec, path.dirname(file)); }
				catch { p.warnings.add(`This host needs package ${spec} for ${file}`); }
			}
			for (const name of imports.unchecked) p.warnings.add(`Other imports of ${path.resolve(record.source, name)} are unchecked`);
		}
		for (const entry of record.sourceEntries ?? []) {
			const file = path.join(record.source, entry);
			if (!fs.existsSync(file)) need(file);
		}
		if (record.keepSource && (record.sourceModules?.length || !record.sourceEntries?.length)) {
			// These providers still load from the original folder, beside their helpers.
			p.warnings.add(record.sourceModules?.length ? `Keep provider files in ${record.source}: ${record.sourceModules.join(", ")}`
				: `Keep provider helpers in ${record.source}`);
		}
		for (const entry of record.entries) {
			const target = inKit(path.join(dest, entry));
			if (!exists(target)) { need(target); continue; }
			const file = path.join(record.source, entry);
			add(file, target);
		}
	}
	p.checkChezmoi(newLinks);
	for (const message of missing.values()) p.warnings.add(message);
	p.warnings.add("No consent on this host changes");
	return { path: existing, portable: kit.path, missing: [...missing.keys()], consent: true };
}
