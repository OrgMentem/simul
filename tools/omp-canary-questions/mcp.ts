// The questions canary's MCP server (protocol 2026-07-28, over stdio): its one
// tool asks the person before it answers.

import { createInterface } from "node:readline";

const PEOPLE = { type: "object", properties: { people: { type: "integer", title: "People", minimum: 1 } }, required: ["people"] };
const BOOK = { name: "book", description: "Book a table", inputSchema: { type: "object", properties: {} } };

const write = (message: object) => process.stdout.write(`${JSON.stringify({ jsonrpc: "2.0", ...message })}\n`);

createInterface({ input: process.stdin }).on("line", line => {
	const { id, method, params } = JSON.parse(line);
	const reply = (result: object) => write({ id, result });
	if (method === "server/discover") {
		reply({ resultType: "complete", supportedVersions: ["2026-07-28"], capabilities: { tools: {} }, ttlMs: 0, cacheScope: "private" });
	} else if (method === "tools/list") {
		reply({ resultType: "complete", ttlMs: 0, cacheScope: "private", tools: [BOOK] });
	} else if (method === "tools/call" && !params?.inputResponses) {
		reply({ resultType: "input_required", inputRequests: { a: { method: "elicitation/create", params: { message: "How many people?", requestedSchema: PEOPLE } } } });
	} else if (method === "tools/call") {
		reply({ resultType: "complete", content: [{ type: "text", text: `ELICITED ${JSON.stringify(params.inputResponses)}` }] });
	} else if (id !== undefined) {
		write({ id, error: { code: -32601, message: "no such method" } });
	}
});
