import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath } from "../anchors";
import { ompLogLocations } from "../move/common";
import { isMap } from "../spheres-file";
import { itemNotice } from "./proactive";
import type { KitScan } from "./scan";

const LOG_NAME = /^omp\.\d{4}-\d{2}-\d{2}\.\d+\.log(?:\.\d+)?$/;
const START_FAILURE = "MCP tool load failed";
const TAIL_BYTES = 256 * 1024;
const LOG_LIMIT = 8;
const ENTRY_LIMIT = 2048;

function logTail(file: string) {
	let fd: number | undefined;
	try {
		fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NONBLOCK | fs.constants.O_NOFOLLOW);
		const stat = fs.fstatSync(fd);
		if (!stat.isFile() || !stat.size) return "";
		const start = Math.max(0, stat.size - TAIL_BYTES), bytes = Buffer.allocUnsafe(stat.size - start);
		const size = fs.readSync(fd, bytes, 0, bytes.length, start);
		const offset = start ? bytes.subarray(0, size).indexOf(10) + 1 : 0;
		return start && offset === 0 ? "" : bytes.toString("utf8", offset, size);
	} catch { return ""; }
	finally { if (fd !== undefined) fs.closeSync(fd); }
}

function* logs() {
	const { debug, rotating } = ompLogLocations();
	yield debug;
	const files: { file: string; mtime: number }[] = [];
	try {
		const dir = fs.opendirSync(rotating);
		try {
			for (let i = 0; i < ENTRY_LIMIT; i++) {
				const entry = dir.readSync();
				if (!entry) break;
				if (!entry.isFile() || !LOG_NAME.test(entry.name)) continue;
				const file = path.join(rotating, entry.name), stat = fs.lstatSync(file, { throwIfNoEntry: false });
				if (stat?.isFile()) files.push({ file, mtime: stat.mtimeMs });
			}
		} finally { dir.closeSync(); }
	} catch { /* No rotating logs are accessible. */ }
	files.sort((a, b) => b.mtime - a.mtime);
	for (let i = 0; i < Math.min(LOG_LIMIT, files.length); i++) yield files[i].file;
}

export function mcpStartupNotices(scan: KitScan) {
	// The log names a server, not its bundle. Two links to one file still name one definition.
	const bundles = new Map(scan.bundles.filter(bundle => bundle.kind !== "shelf").map(bundle => [bundle.path, bundle]));
	const servers = new Map<string, KitScan["items"][number] | null>();
	for (const item of scan.items) {
		if (item.kind !== "mcp" || item.disabled || item.unavailable || !item.bundle || !bundles.has(item.bundle)) continue;
		const key = `mcp:${item.name}`;
		const first = servers.get(key);
		if (first === undefined) servers.set(key, item);
		else if (first && canonicalPath(first.path) !== canonicalPath(item.path)) servers.set(key, null);
	}
	if (!servers.size) return;
	const failures = new Map<string, number>();
	for (const file of logs()) for (const line of logTail(file).split("\n")) {
		if (!line.includes(START_FAILURE)) continue;
		let row: unknown;
		try { row = JSON.parse(line); } catch { continue; }
		if (!isMap(row) || row.message !== START_FAILURE || row.level !== "error" || typeof row.error !== "string" ||
			typeof row.path !== "string" || !servers.get(row.path) || typeof row.timestamp !== "string") continue;
		const at = Date.parse(row.timestamp);
		if (at > (failures.get(row.path) ?? 0)) failures.set(row.path, at);
	}
	if (!failures.size) return;
	const stamps = new Map<string, number>();
	for (const [key, item] of servers) {
		if (!item) continue;
		const at = failures.get(key), bundle = item.bundle && bundles.get(item.bundle);
		if (at === undefined || !bundle) continue;
		let mtime = stamps.get(item.path);
		if (mtime === undefined) {
			try { mtime = fs.statSync(item.path, { throwIfNoEntry: false })?.mtimeMs ?? Infinity; }
			catch { mtime = Infinity; }
			stamps.set(item.path, mtime);
		}
		if (at <= mtime) continue;
		// Even a single upstream error line can include headers, environment, or stderr.
		scan.notices.push(itemNotice(bundle, item.path, "mcp-start-failure", "MCP server failed to start", "review-server", "View error",
			{ name: item.name, action: { verb: "review-server", label: "View error", request: { path: item.path, name: item.name } } }));
	}
}
