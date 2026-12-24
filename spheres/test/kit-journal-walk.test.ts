import { afterAll, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "simul-kit-walk-")));
afterAll(() => fs.rmSync(root, { recursive: true, force: true }));

// Journals are never removed, so a scan parses only those of the operation that it reads.
test("a scan reads its closed adoption and parses no journal of another operation", () => {
	const dir = path.join(root, "state/simul/kit-journal"), host = "00000000-0000-0000-0000-000000000000";
	const adopted = "11111111-1111-1111-1111-111111111111";
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	fs.mkdirSync(path.join(root, "home"));
	const put = (name: string, text: string) => fs.writeFileSync(path.join(dir, name), text, { mode: 0o600 });
	put(".host-id", `${host}\n`);
	put(`${adopted}.json`, `${JSON.stringify({ version: 1, host, plan: { id: adopted, op: "adopt-bundle" }, phase: "done", closed: true })}\n`);
	put("22222222-2222-2222-2222-222222222222.json", "{damaged");
	const run = Bun.spawnSync([process.execPath, path.join(import.meta.dir, "../src/kit/read-cli.ts"), "scan", "--json"], {
		env: { PATH: process.env.PATH, HOME: path.join(root, "home"), XDG_STATE_HOME: path.join(root, "state") },
		stdin: "ignore",
	});
	expect(run.stderr.toString()).toBe("");
	expect(JSON.parse(run.stdout.toString()).closedAdoptions).toEqual([adopted]);
});
