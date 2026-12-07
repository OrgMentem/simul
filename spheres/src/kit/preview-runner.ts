import { boundedOutput } from "./discovery-isolation";
import type { WorkerResult } from "./discovery-worker";

const { worker, jobs } = JSON.parse(await Bun.stdin.text()) as {
	worker: string[];
	jobs: { folder: string; input: string }[];
};
const env = Object.fromEntries(Object.entries(process.env).filter((entry): entry is [string, string] => entry[1] !== undefined));
let cursor = 0;
const deadline = performance.now() + 20_000;
const results = new Array<WorkerResult | null>(jobs.length).fill(null);
await Promise.all(Array.from({ length: Math.min(4, jobs.length) }, async () => {
	while (cursor < jobs.length) {
		const i = cursor++, { folder, input } = jobs[i];
		const ms = Math.min(14_000, Math.floor(deadline - performance.now()));
		if (ms <= 0) return;
		try {
			results[i] = JSON.parse(await boundedOutput(worker, { cwd: folder, env, ms, bytes: 2 * 1024 * 1024, input })) as WorkerResult;
		} catch { /* The caller reports this folder as unchecked. */ }
	}
}));
process.stdout.write(JSON.stringify(results));
