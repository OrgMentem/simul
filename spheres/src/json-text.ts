/**
 * Valid JSON text in the contract's format (CONTRACT §5: two-space indents, a final newline), laid out from the text
 * itself, not from a parsed value: each key and each value keeps the order and the spelling of the text (a number its
 * digits, a string its escapes). Also every key that one object holds twice, with its place. Pure. The text must be
 * valid JSON (`JSON.parse` first); the result of other text is not defined.
 */
export function layoutJson(text: string, pointer = false): { text: string; duplicates: { where: string; key: string }[] } {
	const duplicates: { where: string; key: string }[] = [];
	let i = 0;
	const ws = () => {
		while (i < text.length && " \t\n\r".includes(text[i])) i++;
	};
	const str = (): string => {
		const start = i++;
		while (text[i] !== '"') i += text[i] === "\\" ? 2 : 1;
		return text.slice(start, ++i);
	};
	const value = (indent: string, where: string): string => {
		ws();
		const c = text[i];
		if (c === '"') return str();
		if (c !== "{" && c !== "[") {
			const start = i;
			while (i < text.length && !",]} \t\n\r".includes(text[i])) i++;
			return text.slice(start, i);
		}
		const close = c === "{" ? "}" : "]";
		const inner = `${indent}  `;
		const parts: string[] = [];
		const keys = new Set<string>();
		i++;
		ws();
		if (text[i] === close) {
			i++;
			return c + close;
		}
		for (;;) {
			ws();
			if (c === "{") {
				const raw = str();
				const key = JSON.parse(raw) as string;
				if (keys.has(key)) duplicates.push({ where, key });
				keys.add(key);
				ws();
				i++; // the colon
				const child = pointer ? `${where}/${key.replaceAll("~", "~0").replaceAll("/", "~1")}` : where ? `${where}.${key}` : key;
				parts.push(`${inner}${raw}: ${value(inner, child)}`);
			} else parts.push(`${inner}${value(inner, pointer ? `${where}/${parts.length}` : `${where}[${parts.length}]`)}`);
			ws();
			if (text[i++] === close) break; // else the comma
		}
		return `${c}\n${parts.join(",\n")}\n${indent}${close}`;
	};
	const out = value("", "");
	return { text: `${out}\n`, duplicates };
}

// Keep original lexemes out of the parsed values so policy and merge code use ordinary values.
type Source = { value: unknown; source: string; get?: () => unknown };
const sources = new WeakMap<object, Map<string, Source>>();

function originalSource(object: object, key: string): Source | undefined {
	const entry = sources.get(object)?.get(key);
	return entry?.get && Object.getOwnPropertyDescriptor(object, key)?.get !== entry.get ? undefined : entry;
}

/** An assignment is a write even when JavaScript rounds both values to the same number. */
export function trackJsonWrites(value: unknown): void {
	if (value === null || typeof value !== "object") return;
	for (const child of Object.values(value)) trackJsonWrites(child);
	const fields = sources.get(value);
	if (!fields) return;
	for (const [key, entry] of fields) {
		const get = () => entry.value;
		fields.set(key, { ...entry, get });
		Object.defineProperty(value, key, {
			enumerable: true, configurable: true, get,
			set(next) {
				Object.defineProperty(this, key, { value: next, enumerable: true, configurable: true, writable: true });
				fields.delete(key);
			},
		});
	}
}

export function parseJsonSources(text: string): unknown {
	return JSON.parse(text, function (this: object, key: string, value: unknown, context?: { source: string }) {
		if (typeof context?.source === "string" && typeof value !== "boolean" && value !== null && context.source !== JSON.stringify(value)) {
			let fields = sources.get(this);
			if (!fields) sources.set(this, fields = new Map());
			fields.set(key, { value, source: context.source });
		}
		return value;
	});
}

/** Carry the source of each unchanged scalar through an object or array copy. */
export function copyJsonSources(keys: object, target: object, from = keys): void {
	const fields = sources.get(from);
	if (!fields || from === target) return;
	for (const key of fields.keys()) {
		const entry = originalSource(from, key);
		if (!entry || !Object.hasOwn(keys, key) || !Object.hasOwn(target, key) || !Object.is(entry.value, Reflect.get(target, key))) continue;
		let dest = sources.get(target);
		if (!dest) sources.set(target, dest = new Map());
		if (!dest.has(key)) dest.set(key, { source: entry.source, value: entry.value });
	}
}

export function stringifyJsonSources(value: unknown, space?: number): string {
	return JSON.stringify(value, function (this: object, key, current) {
		const entry = originalSource(this, key);
		if (entry && Object.is(entry.value, current)) return JSON.rawJSON(entry.source);
		return current;
	}, space);
}

export function copyUnchangedJsonSources(original: unknown, copy: unknown): void {
	if (original === copy || original === null || typeof original !== "object" || copy === null || typeof copy !== "object") return;
	if (Array.isArray(original) !== Array.isArray(copy)) return;
	copyJsonSources(original, copy);
	for (const key of Object.keys(copy)) if (Object.hasOwn(original, key))
		copyUnchangedJsonSources(Reflect.get(original, key), Reflect.get(copy, key));
}
