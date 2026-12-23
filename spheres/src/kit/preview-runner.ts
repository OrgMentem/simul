import { discoveryLimit, DISCOVERY_TIMEOUT } from "./discovery-isolation";
import type { DeclarativeInput, WorkerResult } from "./discovery-worker";
import { runHostedWorker, type OmpHost } from "./omp-host";

const { omp, agentDir, home, profile, groups, budget } = JSON.parse(await Bun.stdin.text()) as {
	omp: OmpHost;
	agentDir: string;
	home: string;
	profile: string;
	/** Each group shares one policy and one planned-file mirror, such as a draft's folders before or after the change. */
	groups: { folder: string; input: DeclarativeInput }[][];
	budget: number;
};
const env = Object.fromEntries(Object.entries(process.env).filter((entry): entry is [string, string] => entry[1] !== undefined));
const JOB_BYTES = 2 * 1024 * 1024;
const deadline = performance.now() + Math.min(20_000, budget);
const HUNG = `${DISCOVERY_TIMEOUT}: the check reached its deadline before this project`;

type Job = { folder: string; input: DeclarativeInput };
type Reply = WorkerResult | string;

// One omp start checks several folders in turn, as the scan does: starting omp takes about 2 s, and more omps at
// once mostly slow each other. So one omp checks a group's folders. When it has not answered after `LATE` ms, a
// folder may hang: the group also splits into up to four batches, as many as the four checks that ran side by
// side before, each folder with the time of a check of its own, and each folder takes the first result. So a
// folder that hangs cannot push healthy folders out unchecked. Every batch runs in its own omp, so omp's caches
// never mix two policies or two mirrors. A budget under 10 s leaves no time to wait first: the group splits at once.
const BATCHES = 4;
const LATE = budget < 10_000 ? 0 : Math.min(5_000, budget / 4);
async function group(jobs: Job[]): Promise<Reply[]> {
	const whole = new AbortController(), first = check(jobs, whole.signal);
	if (jobs.length < 2) return first;
	const late = Promise.withResolvers<null>(), timer = setTimeout(late.resolve, LATE, null);
	const early = await Promise.race([first, late.promise]);
	clearTimeout(timer);
	if (early) return early;
	const parts = new AbortController(), second = split(jobs, parts.signal);
	const winner = await Promise.race([first.then(replies => ({ replies, other: second, stop: parts })),
		second.then(replies => ({ replies, other: first, stop: whole }))]);
	if (winner.replies.every(reply => typeof reply !== "string")) {
		winner.stop.abort();
		return winner.replies;
	}
	const rest = await winner.other;
	return winner.replies.map((reply, i) => typeof reply !== "string" ? reply : typeof rest[i] !== "string" || reply === HUNG ? rest[i] : reply);
}

async function split(jobs: Job[], signal: AbortSignal): Promise<Reply[]> {
	const parts = Array.from({ length: Math.min(BATCHES, jobs.length) }, (_, part) => jobs.flatMap((job, i) => i % BATCHES === part ? [{ job, i }] : []));
	const results = new Array<Reply>(jobs.length);
	await Promise.all(parts.map(async part => {
		const replies = await check(part.map(({ job }) => job), signal);
		for (const [n, { i }] of part.entries()) results[i] = replies[n];
	}));
	return results;
}

async function check(jobs: Job[], signal: AbortSignal): Promise<Reply[]> {
	const results: (Reply | null)[] = jobs.map(() => null);
	let first = 0;
	while (first < jobs.length && !signal.aborted) {
		const ms = Math.min(discoveryLimit(14_000 * (jobs.length - first)), Math.floor(deadline - performance.now()));
		if (ms <= 0) break;
		const rest = jobs.slice(first);
		let replies: (Reply | null)[];
		try {
			replies = await runHostedWorker<(Reply | null)[]>(omp,
				{ mode: "declarative-batch", agentDir, home, jobBytes: JOB_BYTES, jobs: rest.map(({ folder, input }) => ({ project: folder, input })) },
				{ env, profile, ms, bytes: JOB_BYTES * rest.length + 64 * 1024, signal });
		} catch (error) {
			// Carry the child's own reason to the CLI and the Kit page.
			const reason = error instanceof Error ? error.message : "The isolated omp discovery check failed";
			for (let i = first; i < jobs.length; i++) results[i] = reason;
			break;
		}
		const stopped = rest.findIndex((_, i) => replies[i] == null);
		for (const [i, reply] of replies.entries()) if (reply != null) results[first + i] = reply;
		if (stopped < 0) break;
		// The batch stopped at a folder that took too long: that one timed out, and a new omp checks the rest.
		results[first + stopped] = HUNG;
		first += stopped + 1;
	}
	return results.map(result => result ?? HUNG);
}

process.stdout.write(JSON.stringify(await Promise.all(groups.map(group))));
