// A one-page reader for `kit git policy log --before`. The parent accepts
// only a bounded answer. Git can walk an arbitrarily long interval between
// two snapshot commits, so closing the pipe at the last row is not enough.
import { spawn } from "node:child_process";
import { once } from "node:events";
import { createInterface } from "node:readline";

const [cursor, count, git, ...args] = Bun.argv.slice(2);
const child = spawn(git, args, {
	env: { ...process.env, GIT_FLUSH: "1" },
	stdio: ["ignore", "pipe", "inherit"],
});
const exited = once(child, "close");
let seen = false, left = Number(count);
for await (const hash of createInterface({ input: child.stdout })) {
	if (!seen) {
		if (hash !== cursor) continue;
		seen = true;
	} else left--;
	console.log(hash);
	if (left === 0) {
		child.kill("SIGTERM");
		break;
	}
}
const [code] = await exited;
// A short walk (including one that did not find the cursor) must succeed.
if (left > 0 && code !== 0) process.exitCode = 1;
