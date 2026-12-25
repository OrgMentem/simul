import { isMap, spheresFileFrom } from "./spheres-file.ts";
import { layoutJson } from "./json-text.ts";
import { resolveBasedOn } from "./based-on.ts";

export interface EditCheck { refusals: string[]; warnings: string[]; text: string | null }
const REFUSE: Record<string, true> = {
	invalid_sphere_name: true, duplicate_sphere_name: true, invalid_projects_folder: true,
	invalid_auto_add: true, invalid_bundle: true, invalid_placement_path: true,
	based_on_cycle: true, invalid_based_on: true,
};

/** Check the draft without changing the person's key order or JSON spelling. */
export function checkSpheresText(text: string, home: string): EditCheck {
	let raw: unknown;
	try { raw = JSON.parse(text); }
	catch (e) { return { refusals: [`not JSON: ${(e as Error).message}`], warnings: [], text: null }; }
	const layout = layoutJson(text);
	const refusals = layout.duplicates.map(d => `${d.where || "the top level"}: the key ${JSON.stringify(d.key)} is there twice`);
	const warnings: string[] = [];
	if (!isMap(raw)) return { refusals: [...refusals, "the spheres file is not a JSON object"], warnings, text: null };
	if (raw.version !== 2) refusals.push(`version is ${JSON.stringify(raw.version)}; it must be 2`);
	if (raw.owner !== "tools" && raw.owner !== "hand") refusals.push(`owner is ${raw.owner === undefined ? "missing" : JSON.stringify(raw.owner)}; it must be "tools" or "hand"`);
	if (!Array.isArray(raw.spheres)) refusals.push("spheres is not an array");
	const file = spheresFileFrom(raw, home);
	if (file.present) {
		for (const { code, at } of file.problems) (Object.hasOwn(REFUSE, code) ? refusals : warnings).push(`${code} at ${at}`);
		for (const { code, at } of resolveBasedOn(raw, home).notes) warnings.push(`${code} at ${at}`);
		const allowed = new Set(file.spheres.flatMap(s => s.allow));
		for (const [name, list] of Object.entries(file.lists))
			if (list.restricted && !allowed.has(name)) warnings.push(`restricted list ${name}: no sphere allows it, so its items are closed in every folder`);
	}
	return { refusals, warnings, text: refusals.length ? null : layout.text };
}
