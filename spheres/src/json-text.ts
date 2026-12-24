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

/** Why a program must not rewrite this valid JSON: one object holds a key twice, and a rewrite keeps only the last. */
export function duplicateKey(text: string): string | null {
	// Kit takes a spheres file with a byte order mark, which the layout does not read past.
	const [twice] = layoutJson(text.replace(/^\uFEFF/, "")).duplicates;
	return twice ? `the key ${JSON.stringify(twice.key)} is there twice` : null;
}

/** Keep a non-round-tripping number with its JSON text on the writer path only. */
export function parseWriterJson(text: string): unknown {
	return JSON.parse(text, (_key, value, context?: { source: string }) =>
		typeof value === "number" && context && context.source !== JSON.stringify(value) ? JSON.rawJSON(context.source) : value);
}

/** Interpret a known numeric field without changing its spelling in the object. */
export function numericValue(value: unknown): unknown {
	if (JSON.isRawJSON(value) && value && typeof value === "object" && "rawJSON" in value) return Number(value.rawJSON);
	return value;
}
