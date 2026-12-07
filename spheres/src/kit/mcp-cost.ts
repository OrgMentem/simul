import * as path from "node:path";
import { Database } from "bun:sqlite";

interface Page { result: string; received_at: number; ttl_ms: number }

// Match omp's exact cached request. Read-only access does not update recency, migrate the
// database, resolve credentials, connect to a server, or create a database on a new host.
export function readMcpCosts(dir: string) {
	let db: Database;
	try { db = new Database(path.join(dir, "cache.db"), { readonly: true, strict: true }); }
	catch { return; }
	try {
		const read = db.query<Page, [string, string]>(`SELECT result, received_at, ttl_ms FROM results
			WHERE method = 'tools/list' AND key = ? AND params = ? AND length(result) <= 262144`);
		return {
			close: () => db.close(),
			get(identity: string): number | undefined {
				let cursor: string | undefined, chars = 0;
				const now = Date.now(), visited = new Set<string>();
				for (let i = 0; i < 16; i++) {
					const params = cursor === undefined ? "{}" : JSON.stringify({ cursor });
					if (visited.has(params)) return;
					visited.add(params);
					try {
						const page = read.get(identity, params);
						if (!page || page.received_at + page.ttl_ms <= now) return;
						const { tools, nextCursor } = JSON.parse(page.result);
						if (!Array.isArray(tools) || nextCursor != null && typeof nextCursor !== "string") return;
						for (const tool of tools) chars += JSON.stringify(tool).length;
						if (nextCursor == null) return Math.ceil(chars / 4);
						cursor = nextCursor;
					} catch { return; }
				}
			},
		};
	} catch { db.close(); }
}
