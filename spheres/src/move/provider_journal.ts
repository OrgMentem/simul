import * as fs from "node:fs";
import { randomUUID } from "node:crypto";
import type { Journal } from "./apply.ts";
import type { MoveProvider, Plan, ProviderChange } from "./common.ts";
import { applyProvider, currentProvider, prepareProvider, providerDeadline, releaseProvider, ProviderChanged, ProviderTimeout,
	type CheckedProgram, type PrepareAnswer, type ReleaseFailure } from "./providers.ts";

type Failure = { id: string; why: string };
interface Receipt {
	status: "held" | "refused" | "failed" | "applied" | "released";
	why?: string;
	done?: string[];
	failed?: Failure[];
	release_failed?: ReleaseFailure[];
	undo?: string;
	unconfirmed?: true;
}
export interface ProviderCall {
	phase: "prepare" | "apply" | "release";
	provider: string;
	files?: string[];
	outcome?: "moved" | "aborted";
	token?: string;
	request?: string;
	result?: Receipt;
}

export class ProviderPhases {
	constructor(private plan: Plan, private journal: Journal, private lease: number, private journalFile: string,
		private save: () => void, private checkpoint: (point: string) => void, private request?: string) {}
	private intent(call: ProviderCall) {
		if (this.request) call.request = this.request;
		(this.journal.provider_calls ??= []).push(call);
		this.save();
	}

	private timeoutFile(token: string) {
		if (!/^[0-9a-f-]{36}$/.test(token)) throw new Error("Invalid provider call token");
		return `${this.journalFile}.provider-${token}.timeout`;
	}

	private watch(call: ProviderCall, pending = false) {
		call.token ??= randomUUID();
		if (pending) this.save(); else this.intent(call);
		return this.timeoutFile(call.token);
	}

	reconcileTimeouts() {
		for (const call of this.journal.provider_calls ?? []) {
			if (call.result || !call.token || !fs.existsSync(this.timeoutFile(call.token))) continue;
			const why = new ProviderTimeout().message;
			const failed = call.phase === "apply" ? (call.files ?? []).map(file => ({
				id: `provider:${call.provider}:${file}`, why,
			})) : call.phase === "release" ? [{ id: `release:${call.provider}`, why }] : [];
			this.receipt(call, { status: "failed", why, ...(call.phase === "apply" ? { failed } : {}) }, [], failed);
		}
	}

	assertRetry(only: ReadonlySet<string>) {
		for (const call of this.journal.provider_calls ?? []) {
			if (call.phase !== "apply" || call.result) continue;
			for (const id of only) {
				if (id === `release:${call.provider}` || id.startsWith(`provider:${call.provider}:`))
					throw new Error(`Recover the unanswered apply batch for ${call.provider} before Retry`);
			}
		}
	}

	private receipt(call: ProviderCall, result: Receipt, done: string[] = [], failed: Failure[] = []) {
		call.result = result;
		const j = this.journal, updated = new Set([...done, ...failed.map(row => row.id)]);
		if (updated.size) {
			j.done = j.done.filter(id => !updated.has(id));
			j.failed = j.failed.filter(row => !updated.has(row.id));
			j.done.push(...done);
			j.failed.push(...failed);
		}
		this.save();
		if (call.token) fs.rmSync(this.timeoutFile(call.token), { force: true });
	}

	async prepare() {
		const { from, to } = this.plan, j = this.journal;
		for (const provider of this.plan.providers ?? []) {
			if (!provider.holds) continue;
			const call: ProviderCall = { phase: "prepare", provider: provider.id };
			const budget = providerDeadline("prepare"), release = `release:${provider.id}`;
			let executable: CheckedProgram;
			try { executable = currentProvider(provider, this.plan, budget, "prepare", false); }
			catch (error) {
				call.result = { status: "failed", why: String((error as Error).message) };
				this.intent(call);
				continue;
			}
			// Any attempted prepare can leave a hold behind, even without a reply.
			j.steps.push(release);
			const timeout = this.watch(call);
			this.checkpoint(`before:prepare:${provider.id}`);
			let answer: PrepareAnswer;
			try { answer = await prepareProvider(executable, from, to, j.exec_id, budget, this.lease, timeout); }
			catch (error) { this.receipt(call, { status: "failed", why: (error as Error).message }); continue; }
			this.checkpoint(`after:prepare:${provider.id}`);
			if (answer.untrusted) {
				this.receipt(call, { status: "failed", why: new ProviderChanged(provider.label).message, unconfirmed: true, undo: answer.undo });
				continue;
			}
			const { refuse, undo } = answer;
			if (refuse) {
				j.steps = j.steps.filter(id => id !== release);
				j.outcome = "refused";
				j.refused = refuse;
				j.prepare_refusal = { provider: provider.id, label: provider.label, why: refuse };
				this.receipt(call, { status: "refused", why: refuse, undo });
				return;
			}
			this.receipt(call, { status: "held", undo });
		}
	}

	private async batch(provider: MoveProvider, changes: ProviderChange[], confirm: () => void, pending?: ProviderCall) {
		const { from, to } = this.plan, j = this.journal;
		const call: ProviderCall = pending ?? { phase: "apply", provider: provider.id, files: changes.map(change => change.file) };
		const timeout = this.watch(call, Boolean(pending));
		this.checkpoint(`before:provider:${provider.id}`);
		let result: Receipt;
		try {
			confirm();
			const budget = providerDeadline("apply"), executable = currentProvider(provider, this.plan, budget, "apply", true);
			const { done, failed } = await applyProvider(executable, from, to, j.exec_id, changes, budget, this.lease, timeout);
			result = { status: "applied", done, failed };
		} catch (error) {
			const why = (error as Error).message;
			result = { status: "failed", why, failed: changes.map(change => ({ id: change.id, why })) };
		}
		this.checkpoint(`after:provider:${provider.id}`);
		this.receipt(call, result, result.done, result.failed);
	}

	async apply(only: ReadonlySet<string>, confirm: () => void) {
		const j = this.journal;
		const changes = this.plan.changes.filter(change => change.kind === "provider");
		for (const provider of this.plan.providers ?? []) {
			const owned = changes.filter(change => change.provider === provider.id);
			const pending = j.provider_calls?.filter(call => call.phase === "apply" && call.provider === provider.id && !call.result) ?? [];
			if (!only.size) for (const call of pending) {
				const batch = call.files!.map(file => owned.find(change => change.file === file));
				if (batch.some(change => !change)) throw new Error("The pending provider batch does not match the stored plan");
				await this.batch(provider, batch as ProviderChange[], confirm, call);
			}
			const settled = new Set(j.done);
			if (!only.size) for (const row of j.failed) settled.add(row.id);
			const files = owned.filter(change => !settled.has(change.id) && (!only.size || only.has(change.id)));
			if (!files.length) continue;
			await this.batch(provider, files, confirm);
		}
	}

	private releaseReason(provider: MoveProvider, why: string) {
		if (why !== `${provider.label} changed since the preview`) return why;
		const undo = this.journal.provider_calls?.findLast(call => call.phase === "prepare" && call.provider === provider.id)?.result?.undo;
		return undo ? `${why}\n${undo}` : why;
	}

	async release(only: ReadonlySet<string>) {
		const { from, to } = this.plan, j = this.journal;
		for (const provider of this.plan.providers ?? []) {
			const id = `release:${provider.id}`;
			if (!j.steps.includes(id) || j.done.includes(id) || (only.size && !only.has(id))) continue;
			const pending = j.provider_calls?.findLast(call => call.phase === "release" && call.provider === provider.id && !call.result);
			if (!pending && !only.size && j.failed.some(row => row.id === id)) continue;
			const call: ProviderCall = pending ?? { phase: "release", provider: provider.id, outcome: j.moved ? "moved" : "aborted" };
			const budget = providerDeadline("release");
			let executable: CheckedProgram;
			try { executable = currentProvider(provider, this.plan, budget, "release", j.moved); }
			catch (error) {
				const why = this.releaseReason(provider, (error as Error).message);
				if (!pending) this.intent(call);
				this.receipt(call, { status: "failed", why }, [], [{ id, why }]);
				continue;
			}
			const timeout = this.watch(call, Boolean(pending));
			this.checkpoint(`before:release:${provider.id}`);
			let receipt: Receipt;
			try {
				const { failed, changedWhileRunning } = await releaseProvider(executable, from, to, j.exec_id, call.outcome!, budget, this.lease, timeout);
				if (changedWhileRunning) receipt = { status: "failed", why: new ProviderChanged(provider.label).message, unconfirmed: true,
					...(failed.length ? { release_failed: failed } : {}) };
				else if (failed.length) receipt = { status: "failed", why: failed.map(row => row.why).join("\n"), release_failed: failed };
				else receipt = { status: "released" };
			} catch (error) { receipt = { status: "failed", why: this.releaseReason(provider, (error as Error).message) }; }
			this.checkpoint(`after:release:${provider.id}`);
			if (receipt.status === "released") this.receipt(call, receipt, [id]);
			else this.receipt(call, receipt, [], [{ id, why: receipt.why! }]);
		}
	}
}
