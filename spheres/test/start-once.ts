/**
 * Start a program that a test just wrote, as an installed one has been.
 *
 * macOS checks a new executable at its first start, over the network: 0.3 s as
 * a rule, up to 5.8 s on 2026-12-24. Later starts skip the check. A test whose
 * program first starts under a time limit measures that check, and fails now
 * and then. `file` must answer `--version` with exit code 0 and leave no trace.
 */
export function startOnce(file: string): void {
	const run = Bun.spawnSync([file, "--version"], { stdin: "ignore", stdout: "ignore", stderr: "pipe" });
	if (!run.success) throw new Error(`${file} --version: ${run.stderr.toString() || run.signalCode || run.exitCode}`);
}
