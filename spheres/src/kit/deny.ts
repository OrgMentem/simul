import { itemDecision, itemMatches, startOnlyItems, type ItemDecision } from "../plan.ts";
import { normalize } from "../paths.ts";
import { canonicalPath, canonicalSpheresFile } from "../anchors.ts";
import { which } from "../which.ts";
import { isMap, listName, projectOwnLists, splitItem, startOnly, type ItemKind, type Raw, type SpheresFile } from "../spheres-file.ts";
import { RULE_ITEMS, ruleProfileSupport, selectRulePolicy, type RuleSupport } from "./deny-policy.ts";
import { KitRefusal, refuse } from "./engine/disk.ts";
import { get, value, type Edit, type Key } from "./engine/fields.ts";

export interface DenyRequest {
	op: string;
	list?: string;
	spheres?: string[];
	/** Project folders whose own entry denies the list, next to `spheres`. */
	inProjects?: string[];
	action?: unknown;
	restricted?: unknown;
}
interface DenyItem { kind: string; name: string; path: string }
export interface ListChange { list: string; kind: ItemKind; id: string; adding: boolean; edits: Edit[]; touchesReferences: boolean }
export interface ListReach {
	list: string;
	item: string;
	copies: string[];
	/** An allow (`allowEdits`): the sphere it opens the item in. */
	allowIn?: string;
	/** An allow: the other holders of the list that keep the deny, sphere names, then project folders. */
	kept?: string[];
	/** An allow past a restriction: the restricted entries that the sphere's own allow list now names. */
	opens?: string[];
	attachments?: string[];
	/** The project folders whose entry starts to deny the list. */
	projectAttachments?: string[];
	policyChanges: { sphere: string | null; project?: string; member: string; before?: ItemDecision; after: ItemDecision; pattern?: true }[];
	spheres: { sphere: string | null; before?: ListImpact; after?: ListImpact }[];
	projects?: { path: string; cells: { path: string; before: boolean; after: boolean }[] }[];
}

export type ListImpact = ItemDecision | { open: false; reason: "settings" | "file"; list: null };

export function requireRuleSupport(home: string, agentDir: string): RuleSupport {
	const support = ruleProfileSupport(home, agentDir);
	if (!support.supported) refuse(`Rule lists are not active on this host. ${support.warnings.join("; ")}`, "Check rule support", "Update the extension");
	return support;
}

/** The file has a project entry that denies a list: a host that reads it needs project-deny-v1. */
export function holdsProjectDenies(file: SpheresFile): boolean {
	return file.present && Object.values(file.projects).some(entry => entry.deny.length > 0);
}

/** An older extension ignores a project entry and would load what it denies. */
export function requireProjectDenySupport(home: string, agentDir: string): RuleSupport {
	const support = ruleProfileSupport(home, agentDir, process.env, true, "project-deny-v1");
	if (!support.supported) refuse(`Project denies are not active on this host. ${support.warnings.join("; ")}`, "Update the extension");
	return support;
}

/**
 * Whether `after` denies an item in some project entry that `before` does not: a new list in an entry, or a new
 * item in a list an entry already denies. Only such a write needs the project-deny-v1 extension on the host.
 */
export function projectDenyGrows(before: SpheresFile, after: SpheresFile): boolean {
	if (!after.present) return false;
	for (const [folder, entry] of Object.entries(after.projects)) {
		const prior = before.present ? before.projects[folder]?.deny ?? [] : [];
		for (const list of entry.deny) {
			const had = before.present && prior.includes(list) ? before.lists[list]?.items ?? [] : [];
			if ((after.lists[list]?.items ?? []).some(item => !had.includes(item))) return true;
		}
	}
	return false;
}

/** The key of a project entry: the spelling the file already uses for this folder, else `~/…` below home. */
export function projectKey(raw: Raw, folder: string, home: string): string {
	const real = canonicalPath(folder);
	const existing = isMap(raw.projects) ? Object.keys(raw.projects).find(key => {
		const local = normalize(key, home);
		return local !== null && canonicalPath(local) === real;
	}) : undefined;
	if (existing !== undefined) return existing;
	return folder.startsWith(`${home}/`) ? `~${folder.slice(home.length)}` : folder;
}

export class CopyListEdit extends KitRefusal {
	constructor(cause: KitRefusal, readonly manualEdit: { target: string; edits: Edit[]; reach: ListReach }) {
		super(cause.message, ["Copy edit", ...cause.actions]);
	}
}

export function draftPolicy(policy: SpheresFile, home: string) {
	return selectRulePolicy(policy, home, () => ({ supported: true, profiles: [], warnings: [] })).policy;
}

export function membership(raw: Raw, keys: Key[], member: string, adding: boolean, parents?: number[]): Edit | null {
	const current = get(raw, keys);
	if (current.present && !Array.isArray(current.value)) refuse("The selected field is not a list");
	const position = Array.isArray(current.value) ? current.value.indexOf(member) : -1;
	const present = position >= 0;
	return present === adding ? null : { keys, member, before: value(present), after: value(adding),
		position: present ? position : undefined, omitEmpty: !current.present, parents };
}

function mappingParents(data: Raw, keys: string[]) {
	const missing: number[] = [];
	let current: unknown = data;
	for (const [i, key] of keys.entries()) {
		if (!isMap(current) || !Object.hasOwn(current, key)) { current = undefined; missing.push(i); }
		else if (!isMap(current = current[key])) refuse(`The policy field ${key} is not an object`);
	}
	return missing;
}

/**
 * The list of one project's Off cell: the entry's own `Off in …` list, which keeps its old name after a folder
 * move; else a new `Off in ~/PATH`, numbered past every list that exists. `policy`: canonical; `real`: canonical folder.
 */
function projectCellList(policy: Extract<SpheresFile, { present: true }>, real: string, folder: string, home: string, lifting: boolean): string {
	const own = projectOwnLists(policy, real).find(list => list.startsWith("Off in "));
	if (own) return own;
	if (lifting) refuse("This project has no Off list of its own. Select Other list.");
	// A new cell takes a name no list has, so it never brings in the members of an existing list.
	const base = `Off in ${projectKey({}, folder, home)}`;
	for (let n = 1; ; n++) {
		const name = n === 1 ? base : `${base} ${n}`;
		if (!Object.hasOwn(policy.lists, name)) return name;
	}
}

export function listEdits(raw: Raw, policy: SpheresFile, req: DenyRequest, item: DenyItem, home: string): ListChange {
	if (!policy.present) refuse("Configure spheres before editing a list");
	const selected = [...new Set(req.spheres ?? [])];
	if (req.inProjects !== undefined && (!Array.isArray(req.inProjects) || req.inProjects.some(p => typeof p !== "string")))
		refuse("Give inProjects as a list of folders");
	const projects = [...new Set((req.inProjects ?? []).map(p => {
		const folder = normalize(p, home);
		if (folder === null || folder === home) refuse(`Give an absolute or ~/ project folder other than home: ${p}`);
		return folder;
	}))];
	const defaultCell = req.list === undefined && (req.op === "deny" || req.op === "lift");
	if (defaultCell && selected.length + projects.length !== 1) refuse("Select one sphere or one project for this cell");
	// Ownership compares folders as Kit's project check does: through their real paths.
	const canon = canonicalSpheresFile(policy), owners = projects.map(canonicalPath);
	if (!canon.present) refuse("Configure spheres before editing a list");
	const list = !defaultCell ? req.list : selected.length ? `Off in ${selected[0]}` : projectCellList(canon, owners[0], projects[0], home, req.op === "lift");
	if (typeof list !== "string" || !listName(list)) refuse(defaultCell && projects.length ? "The project folder name is too long for a list name. Select Other list." : "Enter a list name with 1 to 64 characters");
	if (req.op === "lift" && projects.length) {
		// A project lift removes the member from the list: only a list that each project denies and nothing else uses.
		const others = [...canon.spheres.filter(s => s.deny.includes(list) || s.allow.includes(list)).map(s => s.name),
			...Object.entries(canon.projects).filter(([dir, entry]) => !owners.includes(dir) && entry.deny.includes(list)).map(([dir]) => dir)];
		if (canon.lists[list]?.restricted || others.length)
			refuse(`The list ${list} also applies ${others.length ? `in ${others.join(", ")}` : "as a restricted list"}. Lift it in Other list.`);
		const missing = owners.filter(dir => !canon.projects[dir]?.deny.includes(list));
		if (missing.length) refuse(`The list ${list} does not deny in ${missing.join(", ")}`);
	}
	const label = `${item.kind}:${item.name}`, parsed = splitItem(label);
	if (!parsed || item.name.includes("*")) refuse(`Kit cannot write a deny for ${label}`);
	const [kind, id] = parsed;
	const existing = policy.lists[list], create = req.op === "new-list" || (req.op === "deny" && defaultCell && !existing);
	if (req.action !== undefined && (req.op !== "other-list" || (req.action !== "add" && req.action !== "remove"))) refuse("Choose add or remove for Other list");
	if (req.restricted !== undefined && (req.op !== "new-list" || typeof req.restricted !== "boolean")) refuse("Set restricted only for a new list");
	if (create && existing) refuse(`The list already exists: ${list}`);
	if (!create && !existing) refuse(`No such list: ${list}`);
	if (defaultCell && existing?.restricted) refuse(`The list ${list} is restricted. Select Other list.`);
	const adding = req.op !== "lift" && (req.op !== "other-list" || (req.action === undefined ? !existing?.items.includes(label) : req.action === "add"));
	const edits: Edit[] = [];
	if (create) edits.push({ keys: ["lists", list], before: { present: false },
		after: value({ ...(req.restricted ? { restricted: true } : {}), items: kind === "rule" ? [] : [label] }), parents: mappingParents(raw, ["lists"]) });
	const rootKeys = ["lists", list, "items"];
	// A manually authored rule can be lifted from its original list. Kit publishes new rule items only in the overlay.
	if (!create && (kind !== "rule" || !adding)) {
		const edit = membership(raw, rootKeys, label, adding);
		if (edit) edits.push(edit);
	}
	if (kind === "rule") {
		const container = ["editors", "simul", RULE_ITEMS];
		const onDisk = get(raw, rootKeys).value;
		if (!adding || !Array.isArray(onDisk) || !onDisk.includes(label)) {
			const edit = membership(raw, [...container, list], label, adding, mappingParents(raw, container));
			if (edit) edits.push(edit);
		}
	}
	let touchesReferences = create;
	for (const name of selected) {
		const sphere = policy.spheres.find(s => s.name === name);
		if (!sphere) refuse(`No such sphere: ${name}`);
		if (!adding) continue;
		const edit = membership(raw, ["spheres", { sphere: name }, "deny"], list, true);
		if (edit) {
			if (kind === "rule" && existing?.items.some(entry => !entry.startsWith("rule:")))
				refuse(`The list ${list} has other kinds of items. Attach the list in Edit spheres or choose a new list.`);
			edits.push(edit);
			touchesReferences = true;
		}
	}
	if (adding) for (const folder of projects) {
		const container = ["projects", projectKey(raw, folder, home)];
		const edit = membership(raw, [...container, "deny"], list, true, mappingParents(raw, container));
		if (edit) {
			if (kind === "rule" && existing?.items.some(entry => !entry.startsWith("rule:")))
				refuse(`The list ${list} has other kinds of items. Choose a new list.`);
			edits.push(edit);
			touchesReferences = true;
		}
	}
	return { list, kind, id, adding, edits, touchesReferences };
}

export interface AllowChange extends ListChange {
	allowIn: string;
	kept?: string[];
	opens?: string[];
	/** What the write does beyond the asked cell: the planner reports each line as a surprise. */
	notes: string[];
}

/** The spheres, other than `except`, and the project entries that use a list. */
function listUsers(policy: Extract<SpheresFile, { present: true }>, list: string, except: string): string[] {
	return [...policy.spheres.filter(s => s.name !== except && (s.deny.includes(list) || s.allow.includes(list))).map(s => s.name),
		...Object.entries(policy.projects).filter(([, entry]) => entry.deny.includes(list)).map(([dir]) => dir)];
}

/**
 * Allow in one sphere (`allow`): opens the item there and leaves every other sphere and project entry as it was.
 * - A deny list of the sphere: the list loses the item's own entry, and each other holder of the list (a sphere or a
 *   project entry that denies it) gets the item in its own Off list, made if needed, so its deny holds.
 * - A restricted list: the sphere's own restricted `Allow in <sphere>` list names each restricted entry that closes
 *   the item, by its exact text, since startup opens a restricted skill pattern only for an allowed list with the same
 *   text. The entries are restricted already, so the new list closes nothing anywhere else.
 * A case these edits cannot express exactly (a pattern entry, a restricted deny list, a list that a sphere allows, an
 * own list that another sphere or project uses) refuses with the reason.
 */
export function allowEdits(raw: Raw, policy: SpheresFile, req: DenyRequest, item: DenyItem, home: string): AllowChange {
	if (!policy.present) refuse("Configure spheres before editing a list");
	const asked = [...new Set(req.spheres ?? [])];
	if (asked.length !== 1 || req.inProjects?.length) refuse("Select one sphere to allow in");
	const name = asked[0], sphere = policy.spheres.find(s => s.name === name);
	if (!sphere) refuse(`No such sphere: ${name}`);
	const label = `${item.kind}:${item.name}`, parsed = splitItem(label);
	if (!parsed || item.name.includes("*")) refuse(`Kit cannot write an allow for ${label}`);
	const [kind, id] = parsed;
	// What startup removes, not the name-level decision: a restricted skill pattern stays closed unless an allowed
	// list names the same pattern, even when another allowed list names the skill itself.
	const closes = startupCloses(policy, sphere.allow, sphere.deny, kind, id);
	if (!closes.length) refuse("The policy already has this value");
	const { list, text: blocking } = closes[0];
	if (req.list !== undefined && req.list !== list) refuse(`List ${list} closes ${item.name} in ${name} now. Check again.`);
	const notes: string[] = [];
	if (sphere.deny.includes(list)) {
		const def = policy.lists[list];
		if (def.restricted) refuse(`List ${list} is restricted. Edit it in spheres.`);
		if (blocking !== label) refuse(`List ${list} denies ${item.name} through the pattern ${blocking}. Edit the list in spheres.`);
		const allowing = policy.spheres.filter(s => s.allow.includes(list)).map(s => s.name);
		if (allowing.length) refuse(`List ${list} is also an allowed list in ${allowing.join(", ")}. Edit it in spheres.`);
		// A sphere based on a template takes every deny the template adds: a template that keeps the deny by its own
		// list would pass it back. A sphere that bases another one on it passes its new list down as an override.
		const seen = new Set([name]);
		for (let link = policy.links[name]; link?.state === "linked" && !seen.has(link.sphere); link = policy.links[link.sphere]) {
			seen.add(link.sphere);
			if (policy.spheres.find(s => s.name === link!.sphere)?.deny.includes(list))
				refuse(`${name} takes its denies from ${link.sphere}, which also denies list ${list}. Allow it in ${link.sphere}, or edit the lists in spheres.`);
		}
		const edits = [...listEdits(raw, policy, { op: "lift", list, spheres: [name] }, item, home).edits];
		const kept: string[] = [];
		for (const other of policy.spheres) {
			if (other.name === name || !other.deny.includes(list)) continue;
			const own = `Off in ${other.name}`, existing = policy.lists[own];
			const users = listUsers(policy, own, other.name);
			if (existing?.restricted || users.length)
				refuse(`List ${own} also applies ${users.length ? `in ${users.join(", ")}` : "as a restricted list"}. Edit the lists in spheres.`);
			const extra = existing && !other.deny.includes(own) ? existing.items.filter(member => member !== label) : [];
			if (extra.length) notes.push(`${other.name}: list ${own} also denies ${extra.join(", ")}`);
			edits.push(...listEdits(raw, policy, { op: "deny", spheres: [other.name] }, item, home).edits);
			kept.push(other.name);
		}
		for (const [folder, entry] of Object.entries(policy.projects)) {
			if (!entry.deny.includes(list)) continue;
			edits.push(...listEdits(raw, policy, { op: "deny", inProjects: [folder] }, item, home).edits);
			kept.push(folder);
		}
		return { list, kind, id, adding: false, edits, touchesReferences: true, allowIn: name, kept, notes };
	}
	// A restricted list: every restricted entry that startup still closes the item by, with its exact text.
	const opens = closes.map(close => close.text);
	// A sphere allows only restricted lists. Each entry is restricted already, so the list closes nothing new.
	const own = `Allow in ${name}`, existing = policy.lists[own];
	const users = listUsers(policy, own, name);
	if (existing && !existing.restricted) refuse(`List ${own} is not restricted, so ${name} cannot allow it. Edit it in spheres.`);
	if (users.length || sphere.deny.includes(own))
		refuse(`List ${own} also applies ${users.length ? `in ${users.join(", ")}` : `as a deny in ${name}`}. Edit it in spheres.`);
	const edits: Edit[] = [];
	if (!existing) edits.push({ keys: ["lists", own], before: { present: false },
		after: value({ restricted: true, items: kind === "rule" ? [] : opens }), parents: mappingParents(raw, ["lists"]) });
	else if (kind !== "rule") for (const entry of opens) {
		const edit = membership(raw, ["lists", own, "items"], entry, true);
		if (edit) edits.push(edit);
	}
	if (kind === "rule") {
		const container = ["editors", "simul", RULE_ITEMS], parents = mappingParents(raw, container);
		for (const entry of opens) {
			const edit = membership(raw, [...container, own], entry, true, parents);
			if (edit) edits.push(edit);
		}
	}
	const extra = existing && !sphere.allow.includes(own) ? existing.items.filter(member => !opens.includes(member)) : [];
	if (extra.length) notes.push(`${name}: list ${own} also allows ${extra.join(", ")}`);
	const attach = membership(raw, ["spheres", { sphere: name }, "allow"], own, true);
	if (attach) edits.push(attach);
	return { list: own, kind, id, adding: true, edits, touchesReferences: true, allowIn: name, opens, notes };
}

/**
 * The entries that close an item at startup for these allow and deny lists, from the startup removals: the deny
 * lists' entries first, then each restricted entry that no allowed list opens (a skill pattern needs its own text).
 */
export function startupCloses(file: SpheresFile, allow: readonly string[], deny: readonly string[], kind: ItemKind, id: string) {
	const out: { text: string; list: string }[] = [];
	for (const [text, close] of startOnlyItems(file, allow, deny)) if (itemMatches(text, { kind, id })) out.push({ text, list: close.list });
	return out;
}

/**
 * What an allow does at startup, templates resolved, for each item it can turn (`labels`: the asked item first, then
 * the other items that a copied pattern matches): the asked item when it stays closed in the asked sphere, and every
 * other pair of sphere (or the sessions outside spheres) and item whose access turns. A template's change reaches the
 * spheres based on it, and their own exceptions decide whether it holds there.
 */
export function allowEffects(before: SpheresFile, after: SpheresFile, asked: string, labels: readonly string[]): string[] {
	if (!before.present || !after.present) return [];
	const closed = (file: SpheresFile & { present: true }, name: string | null, kind: ItemKind, id: string) => {
		const row = name === null ? { allow: [], deny: [] } : file.spheres.find(s => s.name === name);
		return row ? startupCloses(file, row.allow, row.deny, kind, id)[0] : undefined;
	};
	const out: string[] = [];
	const names = new Set<string | null>([null, ...before.spheres.map(s => s.name), ...after.spheres.map(s => s.name)]);
	for (const [i, label] of labels.entries()) {
		const [kind, id] = splitItem(label)!;
		for (const name of names) {
			const was = closed(before, name, kind, id), now = closed(after, name, kind, id);
			const scope = name ?? "Outside spheres";
			if (i === 0 && name === asked) {
				if (now) out.push(`${scope}: another list still closes ${label} (${now.list})`);
			} else if (Boolean(was) !== Boolean(now)) out.push(`${scope}: ${now ? "denies" : "allows"} ${label}`);
		}
	}
	return out;
}

export function listReach(before: SpheresFile, after: SpheresFile, draft: ListChange, copies: string[], home: string): ListReach {
	const list = draft.list;
	const names = new Set<string | null>();
	for (const policy of [before, after]) if (policy.present) {
		const restricted = policy.lists[list]?.restricted;
		if (restricted) names.add(null);
		for (const s of policy.spheres) if (restricted || s.deny.includes(list) || s.allow.includes(list)) names.add(s.name);
	}
	const policyChanges: ListReach["policyChanges"] = [];
	const members = new Set([before, after].flatMap(policy => policy.present ? policy.lists[list]?.items ?? [] : []));
	for (const sphere of names) {
		const prior = before.present ? before.spheres.find(s => s.name === sphere) : undefined;
		const next = after.present ? after.spheres.find(s => s.name === sphere) : undefined;
		for (const member of members) {
			const [kind, id] = splitItem(member)!;
			if (sphere !== null && id.includes("*") && next?.deny.includes(list) && !prior?.deny.includes(list)
				&& after.present && after.lists[list]?.items.includes(member)) {
				policyChanges.push({ sphere, member, after: { open: false, reason: "deny", list }, pattern: true });
				continue;
			}
			if (sphere !== null && ["skill", "rule", "mcp", "command", "agent", "extension"].includes(kind)) continue;
			const was = itemDecision(before, prior?.allow ?? [], prior?.deny ?? [], { kind, id });
			const now = itemDecision(after, next?.allow ?? [], next?.deny ?? [], { kind, id });
			if (was.open !== now.open || was.reason !== now.reason || was.list !== now.list)
				policyChanges.push({ sphere, member, before: was, after: now });
		}
	}
	// A project entry adds to the denies of its spheres: compare the whole policy at that folder.
	const projects = new Set<string>();
	for (const policy of [before, after]) if (policy.present)
		for (const [folder, entry] of Object.entries(policy.projects)) if (entry.deny.includes(list)) projects.add(folder);
	for (const project of projects) for (const member of members) {
		const [kind, id] = splitItem(member)!;
		const was = before.present ? which([project], before, home) : undefined;
		const now = after.present ? which([project], after, home) : undefined;
		if (!was?.deny.includes(list) && now?.deny.includes(list) && id.includes("*") && after.present && after.lists[list]?.items.includes(member)) {
			policyChanges.push({ sphere: null, project, member, after: { open: false, reason: "deny", list }, pattern: true });
			continue;
		}
		// The project's own check (ListReach.projects) shows the items omp loads at startup.
		if (startOnly(kind)) continue;
		const prior = itemDecision(before, was?.allow ?? [], was?.deny ?? [], { kind, id });
		const next = itemDecision(after, now?.allow ?? [], now?.deny ?? [], { kind, id });
		if (prior.open !== next.open || prior.reason !== next.reason || prior.list !== next.list)
			policyChanges.push({ sphere: null, project, member, before: prior, after: next });
	}
	const attachments = draft.edits.flatMap(edit => {
		const sphere = edit.keys[1];
		return edit.keys[0] === "spheres" && typeof sphere === "object" && "sphere" in sphere && edit.keys[2] === "deny" && edit.after.value === true
			? [sphere.sphere] : [];
	});
	const projectAttachments = draft.edits.flatMap(edit => edit.keys[0] === "projects" && typeof edit.keys[1] === "string" && edit.keys[2] === "deny" && edit.after.value === true
		? [normalize(edit.keys[1], home) ?? edit.keys[1]] : []);
	const { allowIn, kept, opens } = draft as Partial<AllowChange>;
	return { list, item: `${draft.kind}:${draft.id}`, copies, ...(allowIn && { allowIn }), ...(kept?.length && { kept }), ...(opens && { opens }), attachments,
		...(projectAttachments.length && { projectAttachments }), policyChanges, spheres: [...names].map(sphere => ({ sphere })) };
}
