import { parseWriterJson } from "../../json-text";
import { isMap, type Raw } from "../../spheres-file";
import { equal, refuse } from "./disk";
import { renderMcp } from "./jsonc";
import { ruleSecrets, secretValue } from "../rule-secrets";

export type Key = string | { sphere: string };
export interface Value { present: boolean; value?: unknown }
export interface Edit { keys: Key[]; before: Value; after: Value; member?: string; sphere?: string; position?: number; omitEmpty?: boolean; parents?: number[] }
export type Format = "policy" | "json" | "mcp" | "markdown" | "rule";

export function parseKitJson(text: string, message: string): unknown {
	try { return JSON.parse(text.replace(/^\uFEFF/, "")); }
	catch { refuse(message); }
}

export function checkRuleEdit(text: string, edits?: unknown) {
	if (ruleSecrets(text).length || secretValue(edits)) refuse("Review this rule in an editor", "Open source");
}

export function document(text: string, format: Format): { data: Raw; render: () => string } {
	// The JSON readers refuse a byte order mark. The text written back keeps it, except in the spheres file: its
	// loaders refuse one too.
	if (text.startsWith("\uFEFF") && format !== "markdown" && format !== "rule") {
		const doc = document(text.slice(1), format);
		return format === "policy" ? doc : { data: doc.data, render: () => `\uFEFF${doc.render()}` };
	}
	if (format === "mcp") {
		let original: unknown;
		try { original = Bun.JSONC.parse(text); }
		catch { refuse("The MCP configuration is not valid JSONC", "Open in editor"); }
		if (!isMap(original)) refuse("Expected a JSON object");
		const data = structuredClone(original);
		return { data, render: () => renderMcp(text, original, data) };
	}
	if (format !== "markdown" && format !== "rule") {
		let data: unknown;
		try { data = parseWriterJson(text); }
		catch {
			if (format === "json") refuse("The source record or skills CLI lock is not valid JSON");
			refuse("The spheres file is not valid JSON", "Open in editor");
		}
		if (!isMap(data)) refuse("Expected a JSON object");
		return { data, render: () => `${JSON.stringify(data, null, 2)}\n` };
	}
	if (format === "rule") checkRuleEdit(text);
	const front = /^(?:\uFEFF)?---\r?\n([\s\S]*?)^---[ \t]*(?:\r?\n|$)/m.exec(text);
	if (front?.index !== 0) refuse("The item has no YAML frontmatter", "Open in editor");
	const yaml = front[1];
	let parsed: unknown;
	try { parsed = Bun.YAML.parse(yaml) ?? Object.create(null); }
	catch { refuse("Kit cannot read the YAML frontmatter", "Open in editor"); }
	if (!isMap(parsed)) refuse("Expected a YAML frontmatter mapping", "Open in editor");
	const data: Raw = Object.assign(Object.create(null), parsed);
	const keys = [...yaml.matchAll(/^([A-Za-z_][\w-]*):(?:[ \t]|$)/gm)];
	if (keys.length !== Object.keys(data).length || new Set(keys.map(m => m[1])).size !== keys.length || keys.some(m => !Object.hasOwn(data, m[1])))
		refuse("Kit cannot edit this YAML layout without changing other fields", "Open in editor");
	const nl = text.includes("\r\n") ? "\r\n" : "\n";
	return { data, render: () => {
		let next = yaml.slice(0, keys[0]?.index ?? yaml.length);
		for (const [i, match] of keys.entries()) {
			const key = match[1], old = yaml.slice(match.index, keys[i + 1]?.index ?? yaml.length);
			if (Object.hasOwn(data, key) && equal(data[key], parsed[key])) { next += old; continue; }
			if (Object.hasOwn(data, key)) next += `${key}: ${JSON.stringify(data[key])}${nl}`;
			next += old.split(/(?<=\n)/).filter(line => /^#|^\r?\n$/.test(line)).join("");
		}
		for (const [key, value] of Object.entries(data)) if (!Object.hasOwn(parsed, key)) next += `${key}: ${JSON.stringify(value)}${nl}`;
		const offset = front[0].indexOf("\n") + 1;
		return text.slice(0, offset) + next + text.slice(offset + yaml.length);
	} };
}

function location(data: Raw, keys: Key[], make?: number[]): [Raw | undefined, string] {
	let current: unknown = data;
	const key = keys.at(-1);
	if (typeof key !== "string") refuse("The field location is invalid");
	for (const [depth, part] of keys.slice(0, -1).entries()) {
		if (typeof part === "string") {
			if (!isMap(current)) refuse(`The field container is invalid: ${part}`);
			if (!Object.hasOwn(current, part)) {
				if (!make?.includes(depth)) return [undefined, key];
				Object.defineProperty(current, part, { value: Object.create(null), configurable: true, enumerable: true, writable: true });
			}
			current = current[part];
		} else {
			const { rows, index } = sphereRow(current, part.sphere);
			current = rows[index];
		}
	}
	if (!isMap(current)) refuse("The field location is invalid");
	return [current, key];
}
export function get(data: Raw, keys: Key[]): Value {
	const [container, key] = location(data, keys);
	return container && Object.hasOwn(container, key) ? { present: true, value: container[key] } : { present: false };
}
export function set(data: Raw, keys: Key[], next: Value, parents?: number[]) {
	const [container, key] = location(data, keys, next.present ? parents : undefined);
	if (!container) {
		if (next.present) refuse(`The field container is missing: ${showKey(keys)}`);
		return;
	}
	if (next.present) Object.defineProperty(container, key, { value: next.value, configurable: true, enumerable: true, writable: true });
	else {
		delete container[key];
		for (const depth of (parents ?? []).toReversed()) {
			const [parent, name] = location(data, keys.slice(0, depth + 1));
			if (parent && isMap(parent[name]) && !Object.keys(parent[name] as Raw).length) delete parent[name];
		}
	}
}
export const value = (v: unknown): Value => ({ present: true, value: v });
export function compare(a: Value, b: Value) {
	return a.present === b.present && (!a.present || JSON.stringify(a.value) === JSON.stringify(b.value) || equal(a.value, b.value));
}
export const showKey = (keys: Key[]) => keys.map(key => typeof key === "string" ? key : key.sphere).join(" / ");
/** Only an insertion or the published side of a removal can match an absent row. */
export function sphereRow(rows: unknown, name: string, optional = false) {
	if (!Array.isArray(rows)) refuse("Expected an array of spheres");
	let index = -1;
	for (let i = 0; i < rows.length; i++) {
		const row = rows[i];
		if (!isMap(row) || row.name !== name) continue;
		if (index >= 0) refuse(`The sphere is not unique: ${name}`);
		index = i;
	}
	if (index < 0 && !optional) refuse(`The sphere is missing or has a new name: ${name}`);
	return { rows, index };
}
export function patch(data: Raw, edits: Edit[], file: string): "before" | "after" {
	let before = 0, after = 0;
	for (const edit of edits) {
		const field = get(data, edit.keys);
		if (edit.member !== undefined && field.present && !Array.isArray(field.value)) refuse(`Expected a list in ${showKey(edit.keys)}`);
		const row = edit.sphere === undefined ? undefined : sphereRow(field.value, edit.sphere, true);
		const current = row ? row.index >= 0 ? value(row.rows[row.index]) : { present: false }
			: edit.member === undefined ? field : value(Array.isArray(field.value) && field.value.includes(edit.member));
		if (compare(current, edit.before)) before++;
		else if (compare(current, edit.after)) after++;
		else refuse(`The field ${showKey(edit.keys)} changed in ${file}`, "Keep the disk as it is", "Open in editor");
	}
	if (before && after) refuse(`Only some approved fields match in ${file}`, "Keep the disk as it is", "Open in editor");
	if (after) return "after";
	for (const edit of edits) {
		if (edit.sphere !== undefined) {
			const { rows, index } = sphereRow(get(data, edit.keys).value, edit.sphere, true);
			if (index >= 0) rows.splice(index, 1);
			if (edit.after.present) rows.splice(edit.position ?? rows.length, 0, edit.after.value);
			continue;
		}
		if (edit.member === undefined) { set(data, edit.keys, edit.after, edit.parents); continue; }
		const field = get(data, edit.keys), list = Array.isArray(field.value) ? field.value.slice() : [];
		if (edit.after.value) list.splice(edit.position ?? list.length, 0, edit.member);
		else for (let i = list.length - 1; i >= 0; i--) if (list[i] === edit.member) list.splice(i, 1);
		set(data, edit.keys, list.length || !edit.omitEmpty ? value(list) : { present: false }, edit.parents);
	}
	return "before";
}

const mdFields = ["name", "description"], ruleFields = [...mdFields, "alwaysApply", "condition", "question", "scope", "globs", "interruptMode"];
const mcpFields = ["command", "args", "url", "type", "timeout"];
export function editableFields(kind: string) {
	return kind === "mcp" ? mcpFields : kind === "rule" ? ruleFields : ["skill", "agent"].includes(kind) ? mdFields : [];
}
/** Fields that only a verb sets, never a field in the details: Turn on takes `enabled: false` out of the file. */
const verbFields: Record<string, string[]> = { skill: ["enabled"], rule: ["enabled"], mcp: ["enabled"] };

export function ruleRegex(condition: string) {
	const prefix = /^\(\?([ims]+)\)/.exec(condition);
	try { return new RegExp(condition.slice(prefix?.[0].length ?? 0), prefix?.[1]); }
	catch { return refuse("The rule condition is not a valid regular expression"); }
}

// Match omp's file-glob shorthand before compiling a stream expression.
export function isRulePathFilter(condition: string): boolean {
	const token = condition.trim();
	return !/[\\^$+|()]/.test(token) && /[?*[\]{}]/.test(token) &&
		(token.includes("/") || /^\*\.[^\s/]+$/.test(token));
}

export function validField(kind: string, key: string, field: unknown) {
	const allowed = editableFields(kind);
	if (!allowed.includes(key) && !verbFields[kind]?.includes(key)) refuse(`Kit cannot edit ${kind}.${key}`, "Open in editor");
	if (field === null) { if (key === "name") refuse("An item name is required"); return; }
	if (key === "enabled" || key === "alwaysApply") {
		if (typeof field !== "boolean") refuse(`${key} must be true or false`);
	} else if (["args", "globs", "scope", "condition"].includes(key) && !(["scope", "condition"].includes(key) && typeof field === "string")) {
		if (!Array.isArray(field) || field.some(v => typeof v !== "string")) refuse(`${key} must be a list of text values`);
	} else if (key === "timeout") {
		if (typeof field !== "number" || !Number.isFinite(field) || field <= 0) refuse("timeout must be a positive number");
	} else if (typeof field !== "string") refuse(`${key} must be text`);
	if (key === "condition") for (const condition of Array.isArray(field) ? field : [field]) if (!isRulePathFilter(condition)) ruleRegex(condition);
}
