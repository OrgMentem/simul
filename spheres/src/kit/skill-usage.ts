import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, projectFacts } from "../anchors";
import { SPHERES_BUNDLE } from "../bundle";
import { ompPaths } from "../move/common";
import { itemDecision, skillMatches } from "../plan";
import { GENERATION_ID, sourceGeneration } from "../source-generation";
import { isMap } from "../spheres-file";
import { whichExplain } from "../which";
import { hash } from "./engine/disk";
import { JournalBusy, save, withJournal } from "./journal";
import { kitLocation, projectKit, type KitScan } from "./scan";
import type { KitNotice } from "./types";

// A reader that counts more kinds of read must parse old sessions again.
const CACHE_VERSION = 3;
const DAY = 86_400_000;
const WINDOW = 30 * DAY;
// Transcripts of the last 30 days; their cursors fit in CACHE_LIMIT. The clock alone bounds the walk over older ones.
const MAX_FILES = 32_768;
const TRANSCRIPT = /\.jsonl(?:\.gz)?$/;
const MAX_LINE = 1024 * 1024;
const BYTE_LIMIT = 16 * 1024 ** 3;
const CLOCK_LIMIT = 42_000;
const GRACE = 6 * 60 * 60 * 1000;
// A scan that a limit stopped would read every folder and stop again, so it waits before the next one.
const RETRY = 60 * 60 * 1000;
// omp takes a read selector after the path (`:raw`, `:1-50`) and records the source without it.
const URI = /^(skill:\/\/[\w.-]+(?:\/SKILL\.md)?)(?::[\w+,:-]*)?$/;
const SKILL_FILE = /(?:^|[/\\])SKILL\.md(?::[\w+,:-]*)?$/;
const PATH_LIMIT = 4096;
const CACHE_LIMIT = 32 * 1024 * 1024;
const MAX_EVIDENCE = 12_000;

interface Header { id: string; cwd: string; start: number }
interface Cursor {
	key: string; mtime: number; ctime: number; size: number; offset: number; anchor?: string;
	header?: Header; activity?: number; ignored?: true; titles?: number;
	calls: Record<string, string>; uses: Record<string, { file: string; at: number }>; uncertain?: true; compacted?: true;
}
interface UsageRow { path: string; sphere: string; reads: number }
interface Snapshot { version: typeof CACHE_VERSION; at: number; policy: string; complete: boolean; limited?: true; rows: UsageRow[]; unused: { notice: KitNotice; stamp: string }[] }
interface Cache { version: typeof CACHE_VERSION; at: number; cursors: Record<string, Cursor> }
interface Limits { bytes: number; deadline: number }

function cacheDir(scan: KitScan) {
	return path.join(kitLocation(scan.home).stateDir, "kit-usage", hash(scan.agentDir).slice(0, 16));
}

function load<T extends { version: typeof CACHE_VERSION }>(file: string): T | undefined {
	try {
		const stat = fs.lstatSync(file, { throwIfNoEntry: false });
		if (!stat?.isFile() || stat.size > CACHE_LIMIT) return;
		const data = JSON.parse(fs.readFileSync(file, "utf8")) as T;
		if (data?.version === CACHE_VERSION) return data;
	} catch { /* A corrupt cache provides no evidence. */ }
}

const epoch = (value: unknown) => typeof value === "number" ? value : typeof value === "string" ? Date.parse(value) : NaN;
const absolute = (value: unknown): value is string => typeof value === "string" && value.length <= PATH_LIMIT && path.isAbsolute(value);
const identity = (value: unknown): value is string => typeof value === "string" && /^[\w.:-]{1,256}$/.test(value);
const seal = (s: fs.Stats) => `${s.dev}:${s.ino}:${s.birthtimeMs}:${s.ctimeMs}:${s.size}:${s.mtimeMs}`;
const fileKey = (s: fs.Stats) => `${s.dev}:${s.ino}:${s.birthtimeMs}`;

function sessionFiles(roots: string[], cutoff: number, deadline: number) {
	const files = new Map<string, fs.Stats>(), visited = new Set<string>();
	let complete = true, limited = false;
	const stop = () => { complete = false; limited = true; };
	const read = (dir: string) => {
		const entries: fs.Dirent[] = [];
		try {
			const handle = fs.opendirSync(dir);
			try {
				while (performance.now() < deadline) {
					const entry = handle.readSync();
					if (!entry) return entries;
					if (!entry.name.startsWith(".") && (entry.isDirectory() || entry.isFile() && TRANSCRIPT.test(entry.name))) entries.push(entry);
				}
				stop();
			} finally { handle.closeSync(); }
		} catch (e) { if ((e as NodeJS.ErrnoException).code !== "ENOENT") complete = false; }
		return entries;
	};
	const walk = (folder: string, depth: number, bucketRoot = false) => {
		if (visited.has(folder)) return;
		if (performance.now() >= deadline) { stop(); return; }
		try {
			if (!fs.lstatSync(folder, { throwIfNoEntry: false })?.isDirectory()) return;
		} catch { complete = false; return; }
		visited.add(folder);
		const entries = read(folder), folders = new Set(entries.filter(entry => entry.isDirectory()).map(entry => entry.name));
		const transcripts = entries.filter(entry => entry.isFile() && entry.name !== "changes.jsonl");
		const stems = new Set(transcripts.map(entry => entry.name.replace(/\.jsonl(?:\.gz)?$/, "")));
		if (depth > 5) {
			if (transcripts.length) stop();
			return;
		}
		const names = new Set(transcripts.map(entry => entry.name));
		for (const entry of transcripts) {
			const stem = entry.name.replace(/\.jsonl(?:\.gz)?$/, ""), file = path.join(folder, entry.name);
			if (entry.name.endsWith(".gz") && names.has(`${stem}.jsonl`)) continue;
			try {
				const stat = fs.lstatSync(file, { throwIfNoEntry: false });
				if (!stat?.isFile()) complete = false;
				else if (stat.mtimeMs >= cutoff) {
					if (entry.name.endsWith(".gz") || files.size >= MAX_FILES) stop();
					else files.set(file, stat);
				}
			} catch { complete = false; }
			if (folders.has(stem)) walk(path.join(folder, stem), depth + 1);
		}
		if (bucketRoot) for (const bucket of folders) if (!stems.has(bucket)) walk(path.join(folder, bucket), depth + 1);
	};
	for (const root of roots) if (path.isAbsolute(root)) walk(canonicalPath(root), 0, true);
	return { files, complete, limited };
}

function startupHeader(row: Record<string, unknown>): Header | undefined {
	const start = epoch(row.timestamp);
	if (row.type === "session" && (row.version === 3 || row.version === 2) && identity(row.id) && absolute(row.cwd) && Number.isFinite(start))
		return { id: row.id, cwd: row.cwd, start };
}

function usageLine(cursor: Cursor, line: string, cutoff: number, now: number) {
	let row: unknown;
	try { row = JSON.parse(line); } catch { cursor.uncertain = true; return; }
	if (!isMap(row)) return;
	if (!cursor.header) {
		if (row.type === "title" && (cursor.titles ?? 0) < 2) { cursor.titles = (cursor.titles ?? 0) + 1; return; }
		cursor.header = startupHeader(row);
		if (!cursor.header) cursor.ignored = true;
		else if (cursor.header.start >= cutoff && cursor.header.start <= now) cursor.activity = cursor.header.start;
		return;
	}
	const msg = row.message;
	const at = epoch(row.timestamp ?? (isMap(msg) && msg.timestamp));
	if (!(at >= cutoff && at >= cursor.header.start && at <= now)) return;
	cursor.activity = Math.max(cursor.activity ?? 0, at);
	let file: unknown, event = identity(row.id) ? row.id : undefined;
	if (row.type === "custom_message" && row.customType === "skill-prompt" && (row.attribution === "user" || row.attribution === "agent") &&
		isMap(row.details) && typeof row.details.name === "string") file = row.details.path;
	if (row.type === "message" && isMap(msg)) {
		if (msg.role === "assistant" && Array.isArray(msg.content)) for (const call of msg.content) {
			if (!isMap(call) || call.type !== "toolCall" || call.name !== "read" || !identity(call.id) || !isMap(call.arguments) ||
				typeof call.arguments.path !== "string") continue;
			const uri = URI.exec(call.arguments.path)?.[1];
			if (uri === undefined && !SKILL_FILE.test(call.arguments.path)) continue;
			if (Object.keys(cursor.calls).length >= 256) { cursor.uncertain = true; break; }
			// Empty for a file path: the result names the file that omp read.
			cursor.calls[call.id] = uri === undefined ? "" : hash(uri);
		}
		if (msg.role === "toolResult" && msg.toolName === "read" && identity(msg.toolCallId) && Object.hasOwn(cursor.calls, msg.toolCallId)) {
			const requested = cursor.calls[msg.toolCallId];
			event ??= msg.toolCallId;
			delete cursor.calls[msg.toolCallId];
			const source = msg.isError === false && isMap(msg.details) && isMap(msg.details.meta) && isMap(msg.details.meta.source) ? msg.details.meta.source : undefined;
			if (typeof source?.value === "string") {
				if (!requested) file = source.type === "path" ? source.value : undefined;
				else if (source.type === "internal" && hash(source.value) === requested) file = (msg.details as Record<string, unknown>).resolvedPath;
			}
		}
	}
	if (event && absolute(file) && path.basename(file) === "SKILL.md") {
		const id = `${at}:${event}`;
		if (!Object.hasOwn(cursor.uses, id) && Object.keys(cursor.uses).length >= 512) { cursor.uncertain = true; return; }
		cursor.uses[id] = { file, at };
	}
}

function cursorAnchor(fd: number, end: number) {
	const bytes = Buffer.allocUnsafe(Math.min(end, 128));
	const n = fs.readSync(fd, bytes, 0, bytes.length, end - bytes.length);
	return hash(bytes.subarray(0, n));
}

function readSession(file: string, info: fs.Stats, previous: Cursor | undefined, limits: Limits, cutoff: number, now: number, chunk: Buffer) {
	const key = fileKey(info);
	if (previous?.key === key && previous.ctime === info.ctimeMs && previous.mtime === info.mtimeMs && previous.size === info.size && previous.offset === info.size) return previous;
	const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
	try {
		const actual = fs.fstatSync(fd);
		if (!actual.isFile() || key !== fileKey(actual)) return;
		const same = previous?.key === key && (info.size > previous.size || info.size === previous.size && info.ctimeMs === previous.ctime && info.mtimeMs === previous.mtime) &&
			cursorAnchor(fd, previous.offset) === previous.anchor;
		const cursor: Cursor = same ? previous : { key, mtime: info.mtimeMs, ctime: info.ctimeMs, size: info.size, offset: 0, calls: Object.create(null), uses: Object.create(null) };
		cursor.mtime = info.mtimeMs;
		cursor.ctime = info.ctimeMs;
		cursor.size = info.size;
		let offset = cursor.offset, prefix: Buffer | undefined, long = false;
		while (offset < info.size && limits.bytes > 0 && performance.now() < limits.deadline) {
			const length = fs.readSync(fd, chunk, 0, Math.min(chunk.length, info.size - offset, limits.bytes), offset);
			if (!length) break;
			limits.bytes -= length;
			const data = chunk.subarray(0, length);
			let start = 0;
			for (let end = data.indexOf(10); end !== -1; end = data.indexOf(10, start)) {
				const bytes = data.subarray(start, end);
				if (long || bytes.length + (prefix?.length ?? 0) > MAX_LINE) cursor.uncertain = true;
				else if (!cursor.ignored) {
					const content = prefix ? Buffer.concat([prefix, bytes]) : bytes;
					if (!cursor.header || content.includes('"skill-prompt"') || content.includes("skill://") || content.includes("SKILL.md") || content.includes('"toolCallId"'))
						usageLine(cursor, content.toString("utf8"), cutoff, now);
				}
				cursor.offset = offset + end + 1;
				prefix = undefined;
				long = false;
				start = end + 1;
			}
			if (cursor.ignored) { cursor.offset = info.size; break; }
			if (start < length && !long) {
				const tail = data.subarray(start);
				if (tail.length + (prefix?.length ?? 0) > MAX_LINE) { long = true; prefix = undefined; }
				else prefix = prefix ? Buffer.concat([prefix, tail]) : Buffer.from(tail);
			}
			offset += length;
		}
		cursor.anchor = cursorAnchor(fd, cursor.offset);
		for (const [id, use] of Object.entries(cursor.uses)) if (use.at < cutoff) delete cursor.uses[id];
		return cursor;
	} finally { fs.closeSync(fd); }
}

function scopeStamp(scan: KitScan) {
	return hash(JSON.stringify([scan.policy.present && scan.policy.raw, scan.baseline,
		scan.bundles.map(b => [b.path, b.spheres, b.managedSource ? sourceGeneration(b.path) : undefined])]));
}

// Match retired skills and scoped views by the same bundle and installed skill folder.
function sourceSkillPath(file: string) {
	const skill = path.dirname(file), view = path.dirname(skill), generation = path.dirname(view), generations = path.dirname(generation);
	if (path.basename(generations) !== "generations" || !GENERATION_ID.test(path.basename(generation))) return;
	const folder = path.basename(view);
	if (folder !== "skills" && !/^view-[a-f0-9]{64}$/.test(folder)) return;
	return { bundle: path.dirname(generations), skill: path.basename(skill) };
}

function snapshot(scan: KitScan, cursors: Record<string, Cursor>, complete: boolean, now: number): Snapshot {
	const result: Snapshot = { version: CACHE_VERSION, at: now, complete, policy: scopeStamp(scan), rows: [], unused: [] };
	if (!scan.policy.present) return result;
	const active = new Map<string, Set<string>>(), counts = new Map<string, Map<string, Set<string>>>();
	const scopes = new Map<string, string | null>(), cutoff = now - WINDOW;
	const skills = new Set<string>(), sources = new Map<string, Map<string, string>>();
	const managed = new Map(scan.bundles.filter(bundle => bundle.managedSource).map(bundle => [bundle.path, canonicalPath(bundle.path)]));
	for (const row of scan.items) if (row.kind === "skill") {
		const file = canonicalPath(row.path);
		skills.add(file);
		const bundle = row.bundle && managed.get(row.bundle);
		if (!bundle) continue;
		const source = sourceSkillPath(file);
		if (source?.bundle !== bundle) continue;
		const live = sources.get(bundle) ?? new Map<string, string>();
		live.set(source.skill, file);
		sources.set(bundle, live);
	}
	const policy = scan.policy, remote = policy.spheres.some(s => s.auto_adds.some(a => a.kind === "remote"));
	const kata = policy.spheres.some(s => s.auto_adds.some(a => a.kind === "marker" && a.value.startsWith("kata:")));
	const unknown = new Set<string>(), unchecked = new Set<string>();
	const deadline = performance.now() + 6_000;
	for (const row of Object.values(cursors)) {
		if (performance.now() >= deadline) { result.complete = false; result.limited = true; break; }
		const header = row.header;
		if (!header || (row.activity ?? 0) < cutoff) continue;
		let sphere = scopes.get(header.cwd);
		if (sphere === undefined) {
			sphere = null;
			try {
				if (fs.statSync(header.cwd, { throwIfNoEntry: false })?.isDirectory()) {
					const facts = projectFacts(header.cwd, undefined, remote);
					if (kata && facts.kataUnavailable) result.complete = false;
					else sphere = whichExplain(facts, policy, scan.home).in_sphere;
				}
			} catch { result.complete = false; }
			scopes.set(header.cwd, sphere);
		}
		if (sphere) {
			if (row.uncertain) unchecked.add(sphere);
			const sessions = active.get(sphere) ?? new Set<string>();
			sessions.add(header.id);
			active.set(sphere, sessions);
		}
		for (const [event, { file, at }] of Object.entries(row.uses)) {
			if (at < cutoff) continue;
			const read = canonicalPath(file);
			const origin = sources.size && !skills.has(read) ? sourceSkillPath(read) : undefined;
			const key = origin ? sources.get(origin.bundle)?.get(origin.skill) : read;
			if (!key || !skills.has(key)) continue;
			if (!sphere) { unknown.add(key); continue; }
			const byPath = counts.get(sphere) ?? new Map<string, Set<string>>(), sessions = byPath.get(key) ?? new Set<string>();
			sessions.add(event);
			byPath.set(key, sessions);
			counts.set(sphere, byPath);
		}
	}
	for (const [sphere, files] of counts) for (const [file, sessions] of files) result.rows.push({ sphere, path: file, reads: sessions.size });
	if (!result.complete) return result;
	for (const sphere of policy.spheres) {
		if (performance.now() >= deadline) { result.complete = false; result.limited = true; result.unused.length = 0; return result; }
		if (!sphere.projects_folder || unchecked.has(sphere.name) || (active.get(sphere.name)?.size ?? 0) < 2) continue;
		const project = projectKit(scan, sphere.projects_folder, undefined, [], false, `none,+${sphere.name}`);
		const exposed = new Map(project.plan.sources.bundles.filter(bundle => bundle.loadPath).map(bundle => [canonicalPath(bundle.path), bundle.loadPath!]));
		const names = new Map<string, number>();
		for (const item of project.items) if (item.kind === "skill") names.set(item.name, (names.get(item.name) ?? 0) + 1);
		for (const item of project.items) {
			// Spheres ships its own skill for the rare task that needs it; a month without a read is expected.
			if (item.kind !== "skill" || !item.bundle || item.bundle === SPHERES_BUNDLE || item.disabled || item.hidden ||
				names.get(item.name) !== 1 ||
				project.filters.ignoredSkills.some(glob => skillMatches(glob, item.name)) || project.filters.disabled.includes(`skill:${item.name}`) ||
				!itemDecision(policy, project.plan.allow, project.plan.deny, { kind: "skill", id: item.name }).open) continue;
			const generation = exposed.get(canonicalPath(item.bundle));
			if (generation && !fs.existsSync(path.join(generation, path.basename(path.dirname(item.path)), "SKILL.md"))) continue;
			const file = canonicalPath(item.path);
			if (unknown.has(file) || counts.get(sphere.name)?.has(file)) continue;
			let stat: fs.Stats | undefined;
			try { stat = fs.statSync(file, { throwIfNoEntry: false }); } catch { continue; }
			if (!stat?.isFile() || Math.max(stat.birthtimeMs, stat.mtimeMs) >= cutoff) continue;
			const request = { op: "deny", path: item.path, name: item.name, kind: "skill", spheres: [sphere.name] };
			result.unused.push({ stamp: seal(stat), notice: { kind: "unused-skill", bundle: item.bundle, sphere: sphere.name,
				path: item.path, skill: item.name, urgency: "info", message: "Not read in 30 days",
				action: { verb: "turn-off", label: "Deny in that sphere", request } } });
			if (result.unused.length === 256) return result;
		}
	}
	return result;
}

export function refreshSkillUsage(scan: KitScan, now = Date.now(), cacheBudget = CACHE_LIMIT) {
	if (!scan.policy.present || !scan.policy.spheres.length || !scan.items.some(item => item.kind === "skill")) return { version: 1, unchanged: true };
	const dir = cacheDir(scan);
	try {
		return withJournal({ dir: path.dirname(dir) }, () => {
			const cache = path.join(dir, "cursors.json"), old = load<Cache>(cache), cutoff = now - WINDOW;
			const summary = path.join(dir, "snapshot.json"), previous = load<Snapshot>(summary);
			// A file that failed, or a read that ran out of its budget, goes on at the next call.
			const pause = previous?.complete ? GRACE : previous?.limited ? RETRY : 0;
			if (previous && previous.policy === scopeStamp(scan) && now - previous.at >= 0 && now - previous.at < pause)
				return { version: 1, unchanged: true };
			const roots = [ompPaths().sessions, ...(process.env.OMP_SESSION_DIRS ?? "").split(path.delimiter)];
			const limits = { bytes: BYTE_LIMIT, deadline: performance.now() + CLOCK_LIMIT };
			const inventory = sessionFiles(roots, cutoff, limits.deadline), chunk = Buffer.allocUnsafe(256 * 1024);
			let complete = inventory.complete, limited = inventory.limited, remaining = MAX_EVIDENCE;
			const cursors: Cache["cursors"] = Object.create(null);
			let space = Math.min(CACHE_LIMIT, cacheBudget) - Buffer.byteLength(JSON.stringify({ version: CACHE_VERSION, at: now, cursors }) + "\n");
			for (const [file, stat] of inventory.files) {
				try {
					const row = readSession(file, stat, old?.cursors[file], limits, cutoff, now, chunk);
					if (row) {
						const evidence = Object.keys(row.uses).length + Object.keys(row.calls).length;
						const keyBytes = Buffer.byteLength(JSON.stringify(file)) + 2;
						let bytes = keyBytes + Buffer.byteLength(JSON.stringify(row));
						if (bytes > space || evidence > remaining) {
							row.compacted = true;
							row.uncertain = true;
							row.calls = Object.create(null);
							row.uses = Object.create(null);
							bytes = keyBytes + Buffer.byteLength(JSON.stringify(row));
						} else remaining -= evidence;
						if (bytes > space) { complete = false; limited = true; break; }
						space -= bytes;
						cursors[file] = row;
					}
					// A cursor that the cache could not hold whole stays so until its file changes.
					if (row?.compacted) limited = true;
					if (!row || row.offset !== stat.size || row.compacted || row.uncertain && !row.header) complete = false;
				} catch { complete = false; }
			}
			save(cache, { version: CACHE_VERSION, at: now, cursors });
			const result = snapshot(scan, cursors, complete, now);
			if (limited) result.limited = true;
			save(summary, result);
			return { version: 1, complete: result.complete, files: Object.keys(cursors).length, bytes: BYTE_LIMIT - limits.bytes };
		});
	} catch (error) {
		if (!(error instanceof JournalBusy)) throw error;
		return { version: 1, busy: true };
	}
}

export function skillUsageNotices(scan: KitScan, now = Date.now()) {
	const cached = load<Snapshot>(path.join(cacheDir(scan), "snapshot.json"));
	if (!cached?.complete || cached.policy !== scopeStamp(scan) || now - cached.at < 0 || now - cached.at > DAY) return;
	for (const { notice, stamp } of cached.unused) {
		try {
			const stat = fs.statSync(notice.path!, { throwIfNoEntry: false });
			if (stat?.isFile() && seal(stat) === stamp) scan.notices.push(notice);
		} catch { /* The item changed or is unavailable. */ }
	}
}
