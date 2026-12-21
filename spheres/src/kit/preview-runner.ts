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
// One omp start checks a group's folders in turn, as the scan does: starting omp takes about 2 s. The groups
// run side by side, each in its own omp, so omp's caches never mix two policies or two mirrors.
const results = await Promise.all(groups.map(async jobs => {
	const ms = Math.min(discoveryLimit(14_000 + 1_500 * (jobs.length - 1)), 20_000, budget);
	try {
		const replies = await runHostedWorker<(WorkerResult | string | null)[]>(omp,
			{ mode: "declarative-batch", agentDir, home, jobBytes: JOB_BYTES, jobs: jobs.map(({ folder, input }) => ({ project: folder, input })) },
			{ env, profile, ms, bytes: JOB_BYTES * jobs.length + 64 * 1024 });
		return jobs.map((_, i) => replies[i] ?? `${DISCOVERY_TIMEOUT}: the check reached its deadline before this project`);
	} catch (error) {
		// Carry the child's own reason to the CLI and the Kit page.
		const reason = error instanceof Error ? error.message : "The isolated omp discovery check failed";
		return jobs.map(() => reason);
	}
}));
process.stdout.write(JSON.stringify(results));
