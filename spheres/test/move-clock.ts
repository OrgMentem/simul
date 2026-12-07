// Preload in a fixture CLI process only. Files and fixtures run normally;
// a scheduled rg call spends virtual time and can exhaust its supplied timeout.
import * as child from "node:child_process";
import { appendFileSync } from "node:fs";
import { basename } from "node:path";
import { mock } from "bun:test";

const spawn = child.spawnSync;
const schedule: Record<string, number> = JSON.parse(process.env.MOVE_CLOCK_RG ?? "{}");
const trace = process.env.MOVE_CLOCK_TRACE;
let now = 0;
performance.now = () => now;
mock.module("node:child_process", () => ({ ...child,
	spawnSync(file: string, args: string[], options: child.SpawnSyncOptionsWithStringEncoding) {
		if (basename(file) === "rg" && options.cwd && Object.hasOwn(schedule, options.cwd)) {
			if (trace) appendFileSync(trace, `${options.cwd}\n`);
			const cost = schedule[options.cwd];
			const timeout = options.timeout || Infinity;
			now += Math.min(cost, timeout);
			if (cost > timeout) return { status: null, signal: "SIGKILL", stdout: "", stderr: "",
				error: Object.assign(new Error("rg timed out"), { code: "ETIMEDOUT" }) };
		}
		// The parent fixture still has a watchdog for a stuck command.
		return spawn(file, args, { ...options, timeout: undefined });
	},
}));
