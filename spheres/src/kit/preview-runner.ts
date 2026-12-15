import { discoveryLimit, DISCOVERY_TIMEOUT } from "./discovery-isolation";
import type { DeclarativeInput, WorkerResult } from "./discovery-worker";
import { runHostedWorker, type OmpHost } from "./omp-host";

const { omp, agentDir, home, profile, jobs, budget } = JSON.parse(await Bun.stdin.text()) as {
	omp: OmpHost;
	agentDir: string;
	home: string;
	profile: string;
	jobs: { folder: string; input: DeclarativeInput }[];
	budget: number;
};
const env = Object.fromEntries(Object.entries(process.env).filter((entry): entry is [string, string] => entry[1] !== undefined));
let cursor = 0;
const deadline = performance.now() + Math.min(20_000, budget);
const results = new Array<WorkerResult | string | null>(jobs.length).fill(null);
await Promise.all(Array.from({ length: Math.min(4, jobs.length) }, async () => {
	while (cursor < jobs.length) {
		const i = cursor++, { folder, input } = jobs[i];
		const ms = Math.min(discoveryLimit(14_000), Math.floor(deadline - performance.now()));
		if (ms <= 0) { results[i] = `${DISCOVERY_TIMEOUT}: no time remained to start a project check`; continue; }
		try {
			results[i] = await runHostedWorker<WorkerResult>(omp, { mode: "declarative", agentDir, home, project: folder, input }, { env, profile, ms, bytes: 2 * 1024 * 1024 });
		} catch (error) {
			// Carry the child's own reason to the CLI and the Kit page.
			results[i] = error instanceof Error ? error.message : "The isolated omp discovery check failed";
		}
	}
}));
process.stdout.write(JSON.stringify(results));
