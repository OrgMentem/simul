import * as fs from "node:fs";
import * as path from "node:path";
import { createHash } from "node:crypto";
import { spawn } from "node:child_process";
import { canonicalPath } from "../anchors.ts";
import { Budget, canonicalJSON, cmp, envPath, home, lstat, rebase, syncFile, type Manual, type ProviderChange, type ProviderEdit, type MoveProvider, type Plan } from "./common.ts";

const describe = { simul_layer: 1, dirs: [], forge: [] };
const maxAnswer = 1024 * 1024;
const maxRows = 64;
const layerDirectory = () => path.join(process.env.XDG_CONFIG_HOME || path.join(home(), ".config"), "simul", "layers");
const phaseTime = { plan: 8000, prepare: 10000, apply: 30000, release: 10000 } as const;
export type ProviderPhase = keyof typeof phaseTime;
export function providerDeadline(phase: ProviderPhase) {
	const max = phaseTime[phase], test = Number(process.env[`SIMUL_MOVE_TEST_PROVIDER_${phase.toUpperCase()}_MS`] ?? max);
	return new Budget(Number.isFinite(test) ? Math.max(0, Math.min(test, max)) : max);
}

export interface LayerProgram { id: string; entry: string }
export interface ProviderPlan { providers: MoveProvider[]; changes: ProviderChange[]; manual: Manual[] }

export function discoverPrograms(): LayerProgram[] {
	const dir = layerDirectory();
	let names: fs.Dirent[];
	try { names = fs.readdirSync(dir, { withFileTypes: true }); }
	catch (err) {
		if (["ENOENT", "ENOTDIR"].includes((err as NodeJS.ErrnoException).code ?? "")) return [];
		throw err;
	}
	const found: LayerProgram[] = [], reserved = new Set<string>();
	for (const name of names.sort((a, b) => cmp(a.name, b.name))) {
		const id = name.name.split(".", 1)[0];
		// Match the host: a symlink reserves its ID even if its target is unusable.
		if (name.isDirectory() || !/^[a-z0-9][a-z0-9_-]{0,31}$/.test(id) || /^(?:agents|git|forge|health|context|run|repos|history)$/.test(id) || reserved.has(id)) continue;
		reserved.add(id);
		const entry = path.join(dir, name.name);
		try {
			if (!fs.statSync(entry).isFile()) continue;
			fs.accessSync(entry, fs.constants.X_OK);
			found.push({ id, entry });
		} catch { continue; }
	}
	return found;
}

function fingerprint(entry: string, budget: Budget) {
	const real = fs.realpathSync(entry);
	fs.accessSync(real, fs.constants.X_OK);
	const fd = fs.openSync(real, fs.constants.O_RDONLY | fs.constants.O_NONBLOCK | fs.constants.O_NOFOLLOW);
	try {
		const before = fs.fstatSync(fd, { bigint: true });
		if (!before.isFile()) throw new Error("The program is not a regular file");
		const buf = Buffer.allocUnsafe(64 * 1024), hash = createHash("sha256");
		for (;;) {
			if (!budget.left) throw new ProviderTimeout();
			const n = fs.readSync(fd, buf);
			if (!n) break;
			hash.update(buf.subarray(0, n));
		}
		const after = fs.statSync(real, { bigint: true });
		if (fs.realpathSync(entry) !== real || before.dev !== after.dev || before.ino !== after.ino ||
			before.size !== after.size || before.mtimeNs !== after.mtimeNs || before.ctimeNs !== after.ctimeNs)
			throw new Error("The provider changed while Simul read it");
		return { path: real, sha256: hash.digest("hex") };
	} finally { fs.closeSync(fd); }
}

export interface CheckedProgram { path: string; sha256: string; label: string }
export function currentProvider(provider: MoveProvider, plan: Plan, budget: Budget, phase: Exclude<ProviderPhase, "plan">, moved: boolean): CheckedProgram {
	const rebased = rebase(provider.path, plan.from, plan.to);
	const oldPlace = phase === "release" && !moved && rebased !== provider.path && !fs.existsSync(provider.path) && fs.existsSync(rebased);
	const expected = moved || oldPlace ? rebased : provider.path;
	if (phase === "release") {
		// A release link can point at a newer version. Cleanup uses the pinned file.
		return pinnedProgram({ ...provider, path: expected }, budget);
	}
	try {
		const entry = discoverPrograms().find(program => program.id === provider.id)?.entry;
		// A layer link can still name the old path when there is no link repair in scope.
		const actual = entry ? fingerprint(entry, budget) : expected !== provider.path ? fingerprint(expected, budget) : undefined;
		if (actual?.path === expected && actual.sha256 === provider.sha256) return { ...actual, label: provider.label };
	} catch { /* missing or unreadable executables cannot act on the move */ }
	throw new Error(`${provider.label} changed since the preview`);
}

function pinnedProgram(program: CheckedProgram, budget: Budget): CheckedProgram {
	try {
		const actual = fingerprint(program.path, budget);
		if (actual.path === program.path && actual.sha256 === program.sha256) return { ...actual, label: program.label };
	} catch (error) { if (error instanceof ProviderTimeout) throw error; }
	throw new Error(`${program.label} changed since the preview`);
}

export class ProviderTimeout extends Error {
	constructor() { super("The provider timed out"); }
}

export class ProviderChanged extends Error {
	constructor(label: string) { super(`${label} changed while Simul ran it`); }
}

function invoke(file: string, request: object, budget: Budget): Promise<unknown> {
	const remaining = budget.left;
	if (!remaining) return Promise.reject(new ProviderTimeout());
	const child = spawn(file, [], {
		env: { ...process.env, PATH: `/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:${home()}/.local/bin` }, detached: true,
		stdio: ["pipe", "pipe", "ignore"],
	});
	const { promise, resolve, reject } = Promise.withResolvers<unknown>();
	const chunks: Buffer[] = [];
	let bytes = 0, failure: Error | undefined;
	function killGroup() {
		if (child.pid) try { process.kill(-child.pid, "SIGKILL"); } catch { /* already exited */ }
	}
	function stop(reason: Error) {
		failure ??= reason;
		killGroup();
		child.stdout?.destroy();
		child.stdin?.destroy();
	}
	const timer = setTimeout(() => stop(new ProviderTimeout()), remaining);
	child.once("exit", () => {
		// Background descendants must not outlive the provider call.
		killGroup();
	});
	child.stdout!.on("data", (chunk: Buffer) => {
		if (failure) return;
		bytes += chunk.length;
		if (bytes > maxAnswer) stop(new Error("The provider answered more than 1 MiB"));
		else chunks.push(chunk);
	});
	child.on("error", () => { failure ??= new Error("Simul could not start the provider"); });
	child.stdin!.on("error", () => { /* close supplies the provider outcome */ });
	child.stdin!.end(JSON.stringify(request));
	child.once("close", (code, signal) => {
		clearTimeout(timer);
		if (failure || code !== 0) { reject(failure ?? new Error(`The provider exited with ${signal ?? `status ${code}`}`)); return; }
		try { resolve(JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(Buffer.concat(chunks, bytes)))); }
		catch { reject(new Error("The provider did not answer with valid JSON")); }
	});
	return promise;
}

export interface PhaseRequest { program: CheckedProgram; request: object; deadline: number; timeoutFile: string }
interface PhaseAnswer { answer: unknown; changedWhileRunning: boolean }

async function invokeChecked(program: CheckedProgram, request: object, budget: Budget): Promise<PhaseAnswer> {
	let answer: unknown, failure: unknown, changedWhileRunning: boolean;
	try { answer = await invoke(program.path, request, budget); }
	catch (error) {
		if (error instanceof ProviderTimeout) throw error;
		failure = error;
	}
	try {
		const after = fingerprint(program.path, new Budget(1000));
		changedWhileRunning = after.path !== program.path || after.sha256 !== program.sha256;
	} catch { changedWhileRunning = true; }
	if (failure && !changedWhileRunning) throw failure;
	return { answer, changedWhileRunning };
}

export async function runProviderPhase(input: PhaseRequest) {
	try {
		const budget = new Budget(Math.max(0, input.deadline - Date.now()));
		if (!budget.left) throw new ProviderTimeout();
		pinnedProgram(input.program, budget);
		const { move } = input.request as { move: { phase: string; from: string; to: string; changes?: { file: string }[] } };
		if (move.phase === "apply" && move.changes) {
			for (const { file } of move.changes) {
				// The request keeps the planned name, but the provider opens the file at its new path.
				const target = rebase(file, move.from, move.to);
				try {
					if (!lstat(target)?.isSymbolicLink() && canonicalPath(target) === target) continue;
				} catch { /* cannot prove the file */ }
				throw new Error(`${target} is not the file you approved; Simul did not run the batch`);
			}
		}
		return await invokeChecked(input.program, input.request, budget);
	} catch (error) {
		if (error instanceof ProviderTimeout) {
			// The watchdog owns this receipt, even if its executor is already dead.
			const fd = fs.openSync(input.timeoutFile, "wx", 0o600);
			try { fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
			syncFile(path.dirname(input.timeoutFile));
		}
		return { error: (error as Error).message };
	}
}

function phaseCall(program: CheckedProgram, request: object, budget: Budget, lease: number, timeoutFile: string): Promise<PhaseAnswer> {
	const child = spawn(process.execPath, [path.join(import.meta.dir, "provider_worker.ts"), "--phase"], {
		detached: true, stdio: ["pipe", "pipe", "ignore", lease],
	});
	const { promise, resolve, reject } = Promise.withResolvers<PhaseAnswer>();
	let reply = "";
	child.stdout!.setEncoding("utf8").on("data", chunk => { reply += chunk; });
	child.stdin!.on("error", () => { /* close supplies the worker outcome */ });
	child.on("error", reject);
	child.once("close", code => {
		try {
			if (code !== 0) throw new Error("The provider watchdog stopped without an answer");
			const result: PhaseAnswer | { error: string } = JSON.parse(reply);
			if ("error" in result) throw new Error(result.error);
			resolve(result);
		} catch (error) { reject(error); }
	});
	const input: PhaseRequest = { program, request, deadline: Date.now() + budget.left, timeoutFile };
	child.stdin!.end(JSON.stringify(input));
	return promise;
}

function invalid(): never { throw new Error("The provider gave an invalid move answer"); }
function object(value: unknown, allowed?: string[]): Record<string, unknown> {
	if (!value || typeof value !== "object" || Array.isArray(value)) invalid();
	const row = value as Record<string, unknown>;
	if (allowed && Object.keys(row).some(key => !allowed.includes(key))) invalid();
	return row;
}
function rows(value: unknown, min = 0): unknown[] {
	if (!Array.isArray(value) || value.length < min || value.length > maxRows) invalid();
	return value;
}
function text(value: unknown): string {
	if (typeof value !== "string" || !value.trim() || [...value].length > 200) invalid();
	return value;
}
function field(value: unknown): string {
	if (typeof value !== "string" || Buffer.byteLength(value) > 1024) invalid();
	return value;
}
function fileName(value: unknown): string {
	const raw = field(value);
	if (!(path.isAbsolute(raw) || raw.startsWith("~/")) || raw.includes("\0")) invalid();
	const file = canonicalPath(envPath(raw));
	if (Buffer.byteLength(file) > 1024) invalid();
	return file;
}
function moveAnswer(value: unknown, fields: string[]) {
	const answer = object(value, ["simul_layer", "move"]);
	if (answer.simul_layer !== 4) invalid();
	return object(answer.move, fields);
}

function parsePlan(value: unknown, provider: MoveProvider): ProviderPlan {
	const answer = moveAnswer(value, ["changes", "manual", "holds", "refuse"]);
	if (typeof answer.holds !== "boolean") invalid();
	const refuse = answer.refuse === null ? null : text(answer.refuse);
	const { id, label } = provider, claimed = new Set<string>(), manualIds = new Set<string>();
	const changes = rows(answer.changes).map(raw => {
		const row = object(raw, ["file", "what", "edits"]), file = fileName(row.file), keys = new Set<string>();
		if (claimed.has(file)) invalid();
		claimed.add(file);
		const edits = rows(row.edits, 1).map(value => {
			const edit = object(value, ["key", "from", "to"]), key = field(edit.key);
			if (!key || keys.has(key)) invalid();
			keys.add(key);
			return { key, from: field(edit.from), to: field(edit.to) } satisfies ProviderEdit;
		});
		const what = row.what === undefined ? undefined : text(row.what);
		return { id: `provider:${id}:${file}`, kind: "provider", provider: id, label, file, ...(what === undefined ? {} : { what }), edits } satisfies ProviderChange;
	});
	const manual = rows(answer.manual).map(raw => {
		const row = object(raw, ["file", "todo", "why"]), file = fileName(row.file), todo = text(row.todo), why = text(row.why);
		const rowId = `provider_manual:${id}:${createHash("sha256").update(canonicalJSON([file, todo, why])).digest("hex")}`;
		if (manualIds.has(rowId)) invalid();
		manualIds.add(rowId);
		return { id: rowId, kind: "provider", provider: id, label, file, todo, why } satisfies Manual;
	});
	return { providers: [{ ...provider, holds: answer.holds, refuse }], changes, manual };
}

function offline(id: string, file: string, label: string): Manual {
	return { id: `provider_unavailable:${id}`, kind: "provider_unavailable", provider: id, label, file,
		todo: `${label} did not answer`, why: "Its files may still name the old folder" };
}

export async function providerPlans(programs: LayerProgram[], from: string, to: string): Promise<ProviderPlan> {
	const budget = providerDeadline("plan"), result: ProviderPlan = { providers: [], changes: [], manual: [] };
	let next = 0;
	await Promise.all(Array.from({ length: Math.min(4, programs.length) }, async () => {
		for (;;) {
			const program = programs[next++];
			if (!program) return;
			const { id, entry } = program;
			let label = id;
			let provider: MoveProvider | undefined;
			try {
				const identity = fingerprint(entry, budget);
				provider = { id, label, ...identity, holds: false, refuse: null };
				const described = await invokeChecked(provider, describe, budget);
				if (described.changedWhileRunning) throw new ProviderChanged(label);
				const answer = object(described.answer);
				if (answer.simul_layer !== 1 && answer.simul_layer !== 2 && answer.simul_layer !== 3) invalid();
				label = text(answer.label);
				if (answer.moves === undefined || answer.moves === false) continue;
				if (answer.moves !== true) invalid();
				provider.label = label;
				const now = fingerprint(entry, budget);
				if (now.path !== identity.path || now.sha256 !== identity.sha256) throw new Error(`${label} changed during the preview`);
				const planned = await invokeChecked(provider, { simul_layer: 4, move: { phase: "plan", from, to } }, budget);
				if (planned.changedWhileRunning) throw new ProviderChanged(label);
				const plan = parsePlan(planned.answer, provider);
				result.providers.push(...plan.providers);
				result.changes.push(...plan.changes);
				result.manual.push(...plan.manual);
			} catch {
				result.manual.push(offline(id, entry, label));
				if (provider) result.providers.push({ ...provider, label });
			}
		}
	}));
	result.providers.sort((a, b) => cmp(a.id, b.id));
	result.changes.sort((a, b) => cmp(a.id, b.id));
	result.manual.sort((a, b) => cmp(a.id, b.id));
	return result;
}

export function startProviderPlans(from: string, to: string): Promise<ProviderPlan> {
	let programs: LayerProgram[] = [];
	try { programs = discoverPrograms(); }
	catch { return Promise.resolve({ providers: [], changes: [], manual: [offline("layers", layerDirectory(), "Layer providers")] }); }
	if (!programs.length) return Promise.resolve({ providers: [], changes: [], manual: [] });
	const { promise, resolve } = Promise.withResolvers<ProviderPlan>();
	const failed: ProviderPlan = { providers: [], changes: [], manual: [] };
	let worker: Worker | undefined;
	function offlinePrograms() {
		for (const p of programs) failed.manual.push(offline(p.id, p.entry, p.id));
		worker?.terminate();
		resolve(failed);
	}
	try {
		worker = new Worker(new URL("./provider_worker.ts", import.meta.url));
		worker.onmessage = event => { worker!.terminate(); resolve(event.data); };
		worker.onerror = offlinePrograms;
		worker.postMessage({ programs, from, to });
	} catch { offlinePrograms(); }
	return promise;
}

export type PrepareAnswer = { untrusted: true; undo?: string } | { untrusted?: false; refuse: string | null; undo?: string };

function prepareUndo(raw: unknown) {
	if (raw === undefined) return;
	const undo = field(raw);
	if (!undo.trim()) invalid();
	return undo;
}

export async function prepareProvider(program: CheckedProgram, from: string, to: string, id: string, budget: Budget, lease: number, timeoutFile: string): Promise<PrepareAnswer> {
	const result = await phaseCall(program, { simul_layer: 4, move: { phase: "prepare", from, to, id } }, budget, lease, timeoutFile);
	if (result.changedWhileRunning) {
		// A hold can exist even when Simul cannot trust the prepare answer.
		// Keep only bounded undo instructions for the person who must recover it.
		try { return { untrusted: true, undo: prepareUndo(moveAnswer(result.answer, ["held", "refuse", "undo"]).undo) }; }
		catch { return { untrusted: true }; }
	}
	const answer = moveAnswer(result.answer, ["held", "refuse", "undo"]);
	const undo = prepareUndo(answer.undo);
	if (answer.held === true && !Object.hasOwn(answer, "refuse")) return { refuse: null, undo };
	if (!Object.hasOwn(answer, "held")) return { refuse: text(answer.refuse), undo };
	return invalid();
}

export async function applyProvider(program: CheckedProgram, from: string, to: string, id: string, changes: ProviderChange[], budget: Budget, lease: number, timeoutFile: string) {
	const approved = changes.map(({ file, what, edits }) => ({ file, what, edits }));
	const result = await phaseCall(program, { simul_layer: 4, move: { phase: "apply", from, to, id, changes: approved } }, budget, lease, timeoutFile);
	if (result.changedWhileRunning) throw new ProviderChanged(program.label);
	const answer = moveAnswer(result.answer, ["done", "failed"]);
	const sent = new Map(changes.map(c => [c.file, c.id])), done: string[] = [], failed: { id: string; why: string }[] = [];
	for (const raw of rows(answer.done)) {
		const file = fileName(object(raw, ["file"]).file), change = sent.get(file);
		if (!change) invalid();
		sent.delete(file);
		done.push(change);
	}
	for (const raw of rows(answer.failed)) {
		const row = object(raw, ["file", "why"]), file = fileName(row.file), change = sent.get(file);
		if (!change) invalid();
		sent.delete(file);
		failed.push({ id: change, why: text(row.why) });
	}
	for (const missing of sent.values()) failed.push({ id: missing, why: "The provider did not report this file" });
	return { done, failed };
}

export interface ReleaseFailure { file: string; why: string }

export async function releaseProvider(program: CheckedProgram, from: string, to: string, id: string, outcome: "moved" | "aborted", budget: Budget, lease: number, timeoutFile: string) {
	const { answer: raw, changedWhileRunning } = await phaseCall(program, { simul_layer: 4, move: { phase: "release", from, to, id, outcome } }, budget, lease, timeoutFile);
	try {
		const answer = moveAnswer(raw, ["released", "failed"]);
		if (answer.released === true && !Object.hasOwn(answer, "failed")) return { failed: [], changedWhileRunning };
		if (Object.hasOwn(answer, "released")) invalid();
		const files = new Set<string>();
		const failed: ReleaseFailure[] = rows(answer.failed, 1).map(raw => {
			const row = object(raw, ["file", "why"]), file = fileName(row.file);
			if (files.has(file)) invalid();
			files.add(file);
			return { file, why: text(row.why) };
		});
		return { failed, changedWhileRunning };
	} catch (error) {
		if (changedWhileRunning) return { failed: [], changedWhileRunning };
		throw error;
	}
}
