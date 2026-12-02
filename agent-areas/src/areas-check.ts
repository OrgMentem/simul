import { areasFileFrom, isMap, NAME_RE, names, type Raw } from "./areas-file.ts";
import { layoutJson } from "./json-text.ts";
import { normalize } from "./paths.ts";
import { planPolicy } from "./plan.ts";

/** What the check of a person's text found (dev/agent-areas/design-history.md "Edit the areas file" §1). `text`: the text to write, when no refusal. */
export interface EditCheck {
	refusals: string[];
	warnings: string[];
	text: string | null;
}

// The old keys (CONTRACT amendment 7, no alias): each is kept as written, with one warning that names the new key.
const OLD_TOP: Record<string, string> = { domains: "areas", grants: "restricted", limits: "deny" }; // old keys at the top level
const OLD_AREA: Record<string, string> = { grants: "allow", limits: "deny", base: "projects_folder" }; // old keys on an area

const show = (v: unknown): string => JSON.stringify(v) ?? String(v);

function oldKeys(map: Raw, table: Record<string, string>, prefix: string, warnings: string[]): void {
	for (const key of Object.keys(map))
		if (Object.hasOwn(table, key)) warnings.push(`${prefix}the old key "${key}" has no meaning; the key is now "${table[key]}"; it is kept as written`);
}

/**
 * The check of a person's text of the whole areas file (dev/agent-areas/design-history.md "Edit the areas file" §1 and §2). Pure. Every refusal
 * that it finds, and every warning; a key that it does not know is kept and refused never. With no refusal, `text` is
 * the text in the contract's format, each key and value in the person's order and spelling (`layoutJson`).
 */
export function checkAreasText(text: string, home: string): EditCheck {
	const refusals: string[] = [];
	const warnings: string[] = [];
	let raw: unknown;
	try {
		raw = JSON.parse(text);
	} catch (e) {
		return { refusals: [`not JSON: ${(e as Error).message}`], warnings, text: null };
	}
	const layout = layoutJson(text);
	for (const d of layout.duplicates) refusals.push(`${d.where || "the top level"}: the key ${show(d.key)} is there twice`);
	if (!isMap(raw)) return { refusals: [...refusals, "the areas file is not a JSON object"], warnings, text: null };

	if (raw.version !== 1) refusals.push(`version is ${show(raw.version)}; it must be 1`);
	if (raw.owner !== "tools" && raw.owner !== "hand") refusals.push(`owner is ${raw.owner === undefined ? "missing" : show(raw.owner)}; it must be "tools" or "hand"`);
	oldKeys(raw, OLD_TOP, "", warnings);

	const areas: Raw[] = [];
	if (!Array.isArray(raw.areas)) refusals.push("areas is not an array");
	else {
		const seen = new Map<string, number>();
		raw.areas.forEach((a: unknown, i: number) => {
			if (!isMap(a)) return void refusals.push(`areas[${i}] is not an object`);
			areas.push(a);
			const valid = typeof a.name === "string" && NAME_RE.test(a.name);
			const label = valid ? `area ${a.name}` : `areas[${i}]`;
			if (!valid) refusals.push(`areas[${i}]: the name ${show(a.name)} is not valid (1 to 32 of a-z 0-9 - _, starting with a letter or a digit)`);
			else if (seen.has(a.name as string)) refusals.push(`areas[${i}]: the name "${a.name}" is also the name of areas[${seen.get(a.name as string)}]`);
			else seen.set(a.name as string, i);
			if (!Array.isArray(a.paths) || a.paths.length === 0) refusals.push(`${label}: paths must be a list of one or more folders`);
			else for (const p of a.paths) if (normalize(p, home) === null) refusals.push(`${label}: the path ${show(p)} is not valid (absolute, or starting with ~/)`);
			oldKeys(a, OLD_AREA, `${label}: `, warnings);
		});
	}

	// The lines about a definition come from planPolicy, which needs no omp without a role resolver (§2).
	const file = areasFileFrom(raw, home);
	if (file.present) warnings.push(...planPolicy({ areasFile: file, allow: [], deny: [], read: () => undefined }).warnings);
	const restricted = isMap(raw.restricted) ? raw.restricted : {};
	const deny = isMap(raw.deny) ? raw.deny : {};
	const allowed = new Set<string>();
	areas.forEach((a, i) => {
		const label = typeof a.name === "string" ? a.name : `areas[${i}]`;
		for (const n of names(a.allow)) {
			allowed.add(n);
			if (!Object.hasOwn(restricted, n)) warnings.push(`area ${label} allows ${n}, which "restricted" does not define; it allows nothing`);
		}
		for (const n of names(a.deny))
			if (!Object.hasOwn(deny, n)) warnings.push(`area ${label} denies ${n}, which "deny" does not define; it blocks nothing`);
	});
	for (const [n, def] of Object.entries(restricted))
		if (isMap(def) && !allowed.has(n)) warnings.push(`restricted ${n}: no area allows it, so its models are blocked in every folder`);

	return { refusals, warnings, text: refusals.length ? null : layout.text };
}

