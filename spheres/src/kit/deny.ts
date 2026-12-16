import { itemDecision, type ItemDecision } from "../plan.ts";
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
	return { list, item: `${draft.kind}:${draft.id}`, copies, attachments, ...(projectAttachments.length && { projectAttachments }), policyChanges,
		spheres: [...names].map(sphere => ({ sphere })) };
}
