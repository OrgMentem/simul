const credential = /\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|(?:AKIA|ASIA)[A-Z0-9]{16}|sk-(?:ant-)?[A-Za-z0-9_-]{20,}|xox[baprs]-[A-Za-z0-9-]{16,})\b/;
const privateKey = /-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----/;
const assignment = /\b(?:api[_-]?key|client[_-]?secret|access[_-]?token|password)\s*[:=]\s*["']?([A-Za-z0-9/+_.=-]{20,})/i;
const frontmatter = /^(?:\uFEFF)?---\r?\n([\s\S]*?)^---[ \t]*(?:\r?\n|$)/m;

function category(text: string) {
	if (privateKey.test(text)) return "private-key";
	if (credential.test(text)) return "credential-token";
	const match = assignment.exec(text)?.[1];
	if (match && /[a-z]/i.test(match) && /\d/.test(match)) return "credential-assignment";
}

export function secretValue(value: unknown, key?: string) {
	const todo: [unknown, string?][] = [[value, key]], seen = new Set<object>();
	while (todo.length) {
		const [node, key] = todo.pop()!;
		if (typeof node === "string") {
			const found = category(key ? `${key}: ${node}` : node);
			if (found) return found;
		} else if (node && typeof node === "object" && !seen.has(node)) {
			seen.add(node);
			for (const [field, child] of Object.entries(node)) todo.push([child, field]);
		}
	}
}

export function ruleSecrets(text: string): { line: number; category: string }[] {
	const rows = [];
	const lines = text.split("\n");
	for (const [i, value] of lines.entries()) {
		const found = category(value);
		if (found) rows.push({ line: i + 1, category: found });
		if (rows.length === 16) return rows;
	}
	const front = frontmatter.exec(text);
	if (front?.index !== 0) return rows;
	let decoded: unknown;
	try { decoded = Bun.YAML.parse(front[1]); } catch { return rows; }
	if (!decoded || typeof decoded !== "object") return rows;
	for (const [key, value] of Object.entries(decoded)) {
		const found = secretValue(value, key);
		if (!found) continue;
		// A folded or escaped value may not have a single raw line. Point to its field.
		const idx = lines.findIndex((line, i) => i > 0 && line.startsWith(`${key}:`));
		const line = idx < 0 ? 1 : idx + 1;
		if (!rows.some(row => row.line === line && row.category === found)) rows.push({ line, category: found });
		if (rows.length === 16) break;
	}
	return rows;
}
