import { expect, test } from "bun:test";
import { mkdtempSync, rmSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { withoutReveal } from "../tools/clear-reveal";

const id = "288230371857793023";
const prefix = `{"tabs":[{"name":"café","focus":${id}}],"active":288230371857793022`;

test("a reconnect keeps the selected tab without repeating the jump or rounding IDs", () => {
	for (const tail of ["}", ',"window":[800,600]}']) {
		const saved = withoutReveal(`${prefix},"reveal":${id}${tail}`, id);
		expect(saved).toBe(prefix + tail);
		expect(withoutReveal(saved!, id)).toBeUndefined();
	}
});

test("an earlier jump cannot erase a later target, even if both round to the same number", () => {
	expect(withoutReveal(`${prefix},"reveal":${id}}`, "288230371857793022")).toBeUndefined();
});

test("a nested reveal belongs to the pane, not the window", () => {
	expect(withoutReveal(`{"pane":{"id":1,"reveal":${id}}}`, id)).toBeUndefined();
	expect(withoutReveal(`{"pane":{"id":1,"reveal":${id}},"reveal":12}`, id)).toBeUndefined();
});

// One message of a daemon: a tag and its fields, all shorter than 128 bytes.
function reply(tag: number, body: number[]): Buffer {
	const bytes = [...(tag < 16 ? [tag * 8 + 2] : [((tag * 8 + 2) & 127) | 128, (tag * 8 + 2) >> 7]), body.length, ...body];
	const size = Buffer.alloc(4);
	size.writeUInt32LE(bytes.length);
	return Buffer.concat([size, Buffer.from(bytes)]);
}

async function run(level: number): Promise<{ said: string; asked: number }> {
	const dir = mkdtempSync(join(tmpdir(), "reveal-"));
	const layout = [...Buffer.from(`{"active":1,"reveal":${id}}`)];
	const answers = [
		reply(1, [18, layout.length, ...layout, 56, level, 74, 1, 50]), // Welcome of window "2"
		reply(51, [42, 1, 50]), // Attention: no other window
		reply(61, [8, 1, 16, 1]), // LayoutSwapped
	];
	let asked = 0;
	const daemon = createServer((socket) => socket.on("data", () => socket.write(answers[asked++]!)));
	await new Promise<void>((done) => daemon.listen(join(dir, "s"), done));
	try {
		const child = Bun.spawn(["bun", join(import.meta.dir, "../tools/clear-reveal.ts"), "2", id],
			{ env: { ...process.env, TERN_DAEMON_SOCKET: join(dir, "s") }, stdout: "pipe" });
		return { said: (await new Response(child.stdout).text()).trim(), asked };
	} finally {
		daemon.close();
		rmSync(dir, { recursive: true });
	}
}

test("the jump goes away on Tern 1.0.7 (level 104), and an unknown level is left alone", async () => {
	expect(await run(98)).toEqual({ said: "cleared", asked: 3 });
	expect(await run(104)).toEqual({ said: "cleared", asked: 3 });
	expect(await run(105)).toEqual({ said: "unsupported", asked: 1 });
});
