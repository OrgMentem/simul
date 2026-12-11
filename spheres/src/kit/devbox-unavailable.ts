import * as fs from "node:fs";
import { isMap } from "../spheres-file";

/**
 * omp-devbox-sync leaves an MCP server that needs a Kit secret out of the devbox copy, so omp never starts it
 * without the value. It records the server beside the MCP file, in `<file>.kit-unavailable.json`, which omp does not
 * load: version 1, `servers: { NAME: { reason, references: [{ in, key, value }] } }`. `value` is the reference
 * command Kit wrote (`!SOPS_AGE_KEY_FILE=… sops -d …` or `!security …`), never a secret.
 */
export const UNAVAILABLE_SUFFIX = ".kit-unavailable.json";
/** The cell reason for such a server, in estimated and checked results alike. */
export const UNAVAILABLE_REASON = "Not on this host: its secret is not readable here";

export interface UnavailableServer {
	server: string;
	reason: string;
	references: { in: "env" | "headers"; key: string; value: string }[];
}

/** The servers recorded beside `file`; none when the record is missing or not version 1. */
export function unavailableServers(file: string): UnavailableServer[] {
	let raw: unknown;
	try { raw = JSON.parse(fs.readFileSync(file + UNAVAILABLE_SUFFIX, "utf8")); } catch { return []; }
	if (!isMap(raw) || raw.version !== 1 || !isMap(raw.servers)) return [];
	const rows: UnavailableServer[] = [];
	for (const [server, entry] of Object.entries(raw.servers)) {
		if (!isMap(entry) || typeof entry.reason !== "string" || !Array.isArray(entry.references)) continue;
		const references = entry.references.flatMap(ref => isMap(ref) && (ref.in === "env" || ref.in === "headers")
			&& typeof ref.key === "string" && typeof ref.value === "string" ? [{ in: ref.in, key: ref.key, value: ref.value }] : []);
		rows.push({ server, reason: entry.reason, references });
	}
	return rows;
}
