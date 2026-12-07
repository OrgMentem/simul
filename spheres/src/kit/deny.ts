import { itemDecision, type ItemDecision } from "../plan.ts";
import { isMap, listName, splitItem, type ItemKind, type Raw, type SpheresFile } from "../spheres-file.ts";
import { RULE_ITEMS, ruleProfileSupport, selectRulePolicy, type RuleSupport } from "./deny-policy.ts";
import { KitRefusal, refuse } from "./engine/disk.ts";
import { get, value, type Edit, type Key } from "./engine/fields.ts";

export interface DenyRequest {
	op: string;
	list?: string;
	spheres?: string[];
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
	policyChanges: { sphere: string | null; member: string; before?: ItemDecision; after: ItemDecision; pattern?: true }[];
	spheres: { sphere: string | null; before?: ListImpact; after?: ListImpact }[];
	projects?: { path: string; cells: { path: string; before: boolean; after: boolean }[] }[];
}

export type ListImpact = ItemDecision | { open: false; reason: "settings" | "file"; list: null };

export function requireRuleSupport(home: string, agentDir: string): RuleSupport {
	const support = ruleProfileSupport(home, agentDir);
	if (!support.supported) refuse(`Rule lists are not active on this host. ${support.warnings.join("; ")}`, "Check rule support", "Update the extension");
	return support;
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

export function listEdits(raw: Raw, policy: SpheresFile, req: DenyRequest, item: DenyItem): ListChange {
	if (!policy.present) refuse("Configure spheres before editing a list");
	const selected = [...new Set(req.spheres ?? [])];
	const defaultCell = req.list === undefined && (req.op === "deny" || req.op === "lift");
	if (defaultCell && selected.length !== 1) refuse("Select one sphere for this cell");
	const list = defaultCell ? `Off in ${selected[0]}` : req.list;
	if (typeof list !== "string" || !listName(list)) refuse("Enter a list name with 1 to 64 characters");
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
	return { list, kind, id, adding, edits, touchesReferences };
}

export function listReach(before: SpheresFile, after: SpheresFile, draft: ListChange, copies: string[]): ListReach {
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
	const attachments = draft.edits.flatMap(edit => {
		const sphere = edit.keys[1];
		return edit.keys[0] === "spheres" && typeof sphere === "object" && "sphere" in sphere && edit.keys[2] === "deny" && edit.after.value === true
			? [sphere.sphere] : [];
	});
	return { list, item: `${draft.kind}:${draft.id}`, copies, attachments, policyChanges, spheres: [...names].map(sphere => ({ sphere })) };
}
