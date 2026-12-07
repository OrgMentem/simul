import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { readMcpCosts } from "../src/kit/mcp-cost.ts";

test("Kit estimates only complete, unexpired MCP tools for the matched identity", () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "kit-mcp-cost-"));
	try {
		const db = new Database(path.join(dir, "cache.db"));
		db.run("CREATE TABLE results (key, method, params, result, received_at, ttl_ms)");
		const put = db.query("INSERT INTO results VALUES (?, 'tools/list', ?, ?, ?, ?)");
		const one = { name: "ping", inputSchema: { type: "object" } };
		const two = { name: "pong", description: "Check status" };
		const now = Date.now();
		const later = 60_000;
		const next = { tools: [one], nextCursor: "next" };
		put.run("server", "{}", JSON.stringify(next), now, later);
		put.run("server", '{"cursor":"next"}', JSON.stringify({ tools: [two] }), now, later);
		put.run("missing-page", "{}", JSON.stringify(next), now, later);
		put.run("expired", "{}", JSON.stringify({ tools: [one] }), now - later * 2, later);
		db.close();
		const costs = readMcpCosts(dir)!;
		try {
			expect(costs.get("server")).toBe(Math.ceil((JSON.stringify(one).length + JSON.stringify(two).length) / 4));
			for (const identity of ["missing-page", "expired", "different-server"]) expect(costs.get(identity)).toBeUndefined();
		} finally { costs.close(); }
	} finally { fs.rmSync(dir, { recursive: true, force: true }); }
});
