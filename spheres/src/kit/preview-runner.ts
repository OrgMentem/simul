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

// One omp start checks a group's folders in turn, as the scan does: starting omp takes about 2 s. The groups
// run side by side, each in its own omp, so omp's caches never mix two policies or two mirrors.
async function check(jobs: { folder: string; input: DeclarativeInput }[]): Promise<(WorkerResult | string)[]> {
	const results: (WorkerResult | string | null)[] = jobs.map(() => null);
	let first = 0;
	while (first < jobs.length) {
		const ms = Math.min(discoveryLimit(14_000 + 1_500 * (jobs.length - first - 1)), Math.floor(deadline - performance.now()));
		if (ms <= 0) break;
		const rest = jobs.slice(first);
		let replies: (WorkerResult | string | null)[];
		try {
			replies = await runHostedWorker<(WorkerResult | string | null)[]>(omp,
				{ mode: "declarative-batch", agentDir, home, jobBytes: JOB_BYTES, jobs: rest.map(({ folder, input }) => ({ project: folder, input })) },
				{ env, profile, ms, bytes: JOB_BYTES * rest.length + 64 * 1024 });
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

process.stdout.write(JSON.stringify(await Promise.all(groups.map(check))));
