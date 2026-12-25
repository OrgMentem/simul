import { equal, refuse } from "./disk";
import { isMap, type Raw } from "../../spheres-file";

interface Token { text: string; at: number; end: number }
interface Property { name: string; key: Token; start: Token; end: Token; comma?: Token }

function tokens(text: string): Token[] {
	const scan = /\s+|\/\/[^\r\n]*|\/\*[\s\S]*?\*\/|"(?:[^"\\]|\\[\s\S])*"|[{}\[\]:,]|[^\s{}\[\]:,\/]+/g;
	const result: Token[] = [];
	for (const match of text.matchAll(scan)) if (!/^[\s/]/.test(match[0])) result.push({ text: match[0], at: match.index, end: match.index + match[0].length });
	return result;
}
function tail(index: number, input: Token[]) {
	if (input[index].text !== "{" && input[index].text !== "[") return index;
	let depth = 1;
	for (let i = index + 1; i < input.length; i++) {
		if (["{", "["].includes(input[i].text)) depth++;
		if (["}", "]"].includes(input[i].text) && --depth === 0) return i;
	}
	refuse("Cannot find the end of the MCP field", "Open in editor");
}
function object(input: Token[], at: number) {
	if (input[at]?.text !== "{") refuse("The MCP field is not a JSON object", "Open in editor");
	const entries: Property[] = [];
	for (++at; input[at]?.text !== "}"; ) {
		const key = input[at++];
		if (!key || input[at++]?.text !== ":") refuse("Cannot write this MCP configuration", "Open in editor");
		const start = input[at], end = tail(at, input);
		const comma = input[end + 1]?.text === "," ? input[end + 1] : undefined;
		const name = JSON.parse(key.text) as string;
		if (entries.some(entry => entry.name === name)) refuse(`More than one MCP field is named ${name}`, "Open in editor");
		entries.push({ name, key, start, end: input[end], comma });
		at = end + (comma ? 2 : 1);
	}
	return { entries, close: input[at] };
}
/** The line of each value of a parsed JSON or JSONC text, by `JSON.stringify` of its key path: for a property, the line
 * of its name. Two objects can use one name, so only the path tells which field a line holds. */
export function keyLines(text: string) {
	const input = tokens(text), lines = new Map<string, number>();
	let i = 0, line = 1, next = text.indexOf("\n");
	const lineAt = (at: number) => {
		for (; next >= 0 && next < at; next = text.indexOf("\n", next + 1)) line++;
		return line;
	};
	const walk = (keys: (string | number)[]) => {
		const open = input[i++].text;
		if (open !== "{" && open !== "[") return;
		for (let n = 0; input[i] && input[i].text !== "}" && input[i].text !== "]"; n++) {
			const at = input[i].at;
			let key: string | number = n;
			if (open === "{") { key = JSON.parse(input[i].text) as string; i += 2; }
			const path = [...keys, key];
			lines.set(JSON.stringify(path), lineAt(at));
			walk(path);
			if (input[i]?.text === ",") i++;
		}
		i++;
	};
	walk([]);
	return lines;
}

function edit(text: string, keys: string[], has: boolean, value: unknown) {
	const input = tokens(text);
	let i = 0;
	for (const key of keys.slice(0, -1)) {
		const entry = object(input, i).entries.find(property => property.name === key);
		if (!entry) refuse(`Missing MCP field container: ${key}`);
		i = input.indexOf(entry.start);
	}
	const { entries, close } = object(input, i), key = keys.at(-1)!, index = entries.findIndex(entry => entry.name === key), entry = entries[index];
	if (!has && entry) {
		const left = entries[index - 1];
		const prefix = !entry.comma && left?.comma ? text.slice(0, left.comma.at) + text.slice(left.comma.end, entry.key.at) : text.slice(0, entry.key.at);
		return prefix + text.slice(entry.comma?.end ?? entry.end.end);
	}
	if (entry) return text.slice(0, entry.start.at) + JSON.stringify(value) + text.slice(entry.end.end);
	const last = entries.at(-1), field = `${JSON.stringify(key)}: ${JSON.stringify(value)}`;
	if (!last) return text.slice(0, close.at) + field + text.slice(close.at);
	const offset = last.comma?.end ?? last.end.end;
	return text.slice(0, offset) + (last.comma ? " " : ", ") + field + text.slice(offset);
}

export function renderMcp(text: string, original: Raw, updated: Raw) {
	const walk = (before: Raw, after: Raw, keys: string[]) => {
		for (const key of new Set([...Object.keys(before), ...Object.keys(after)])) {
			const old = Object.hasOwn(before, key), next = Object.hasOwn(after, key);
			if (old === next && equal(before[key], after[key])) continue;
			const at = [...keys, key];
			if (old && next && isMap(before[key]) && isMap(after[key])) walk(before[key], after[key], at);
			else text = edit(text, at, next, after[key]);
		}
	};
	walk(original, updated, []);
	return text.endsWith("\n") ? text : text + "\n";
}
