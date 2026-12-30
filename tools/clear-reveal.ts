// Tern 1.0.4 keeps `tern focus` in the welcome it sends on every reconnect.
// The CLI skips a layout edit that changes nothing else. Use the same local
// CLI protocol (app/tern/proto/daemon.proto), never the daemon's state file.
import { createConnection, type Socket } from "node:net";
import { join } from "node:path";

// Keep all other bytes, notably pane IDs too large for a JS number. A nested
// field, a different jump or a change in Tern's format is not ours to edit.
export function withoutReveal(layout: string, pane: string): string | undefined {
	const hit = /,"reveal":(\d+)(?=[,}])/.exec(layout);
	if (!hit || hit[1] !== pane || !Object.hasOwn(JSON.parse(layout), "reveal")) return;
	const clean = layout.slice(0, hit.index) + layout.slice(hit.index + hit[0].length);
	if (Object.hasOwn(JSON.parse(clean), "reveal")) return;
	return clean;
}

// Only length-delimited fields and unsigned integers occur in these messages.
function varint(n: number): number[] {
	const out = [];
	while (n >= 128) { out.push((n & 127) | 128); n >>>= 7; }
	return [...out, n];
}

function request(tag: number, prefix: number[], text?: string): Buffer {
	const data = Buffer.from(text ?? "");
	const body = text === undefined ? prefix : [...prefix, ...varint(data.length)];
	const header = [...varint(tag * 8 + 2), ...varint(body.length + data.length), ...body];
	const len = Buffer.alloc(4);
	len.writeUInt32LE(header.length + data.length);
	return Buffer.concat([len, Buffer.from(header), data]);
}

function* fields(bytes: Buffer): Generator<[number, number | Buffer]> {
	let pos = 0;
	function integer() {
		let n = 0;
		for (let shift = 0; shift < 64; shift += 7) {
			const byte = bytes.readUInt8(pos++);
			n += (byte & 127) * 2 ** shift;
			if (byte < 128) return n;
		}
		throw Error("Invalid integer");
	}
	while (pos < bytes.length) {
		const key = integer(), tag = key >>> 3;
		if ((key & 7) === 0) yield [tag, integer()];
		else if ((key & 7) === 2) {
			const size = integer();
			if (size > bytes.length - pos) throw Error("Short field");
			yield [tag, bytes.subarray(pos, pos + size)];
			pos += size;
		} else throw Error("Unsupported field");
	}
}

async function* frames(socket: Socket) {
	let pending = Buffer.alloc(0);
	for await (const chunk of socket) {
		pending = pending.length ? Buffer.concat([pending, chunk]) : chunk;
		while (pending.length >= 4) {
			const end = 4 + pending.readUInt32LE();
			if (end > 16 * 1024 * 1024) throw Error("Oversize reply");
			if (end > pending.length) break;
			yield* fields(pending.subarray(4, end));
			pending = pending.subarray(end);
		}
	}
}

// The daemon levels this knows the messages of. Tern only adds to them
// (app/tern/proto/daemon.proto, read at level 104, Tern 1.0.7).
const LEVELS = new Set<unknown>([98, 102, 103, 104]);

// No pane: only check if the other window has a pending jump.
async function clearReveal(path: string, window: string, pane?: string): Promise<string> {
	const socket = createConnection(path);
	socket.setTimeout(3000, () => socket.destroy(Error("No reply")));
	const replies = frames(socket);
	async function ask(packet: Buffer, expected: number) {
		socket.write(packet);
		while (true) {
			const result = await replies.next();
			if (result.done) throw Error("Tern disconnected");
			const [tag, body] = result.value;
			if (tag === expected && Buffer.isBuffer(body)) return body;
		}
	}
	try {
		// Hello: level 98, CLI, exact window key. No screens. The daemon
		// names its own level, whichever the client sends.
		const welcome = new Map(fields(await ask(request(1, [8, 98, 24, 2, 34], window), 1)));
		if (!LEVELS.has(welcome.get(7)) || welcome.get(9)?.toString() !== window) return "unsupported";
		const layout = welcome.get(2);
		if (!Buffer.isBuffer(layout)) return "absent";
		const text = new TextDecoder("utf-8", { fatal: true }).decode(layout);
		if (pane === undefined) return Object.hasOwn(JSON.parse(text), "reveal") ? "pending" : "absent";
		const clean = withoutReveal(text, pane);
		if (!clean) return "absent";

		// A swap also broadcasts the merged layout. Do not uncover an old
		// jump from a different window (every.rs:merge). Attention lists both
		// attached and detached keys; only numbered keys and "" participate.
		const summary = await ask(request(64, [8, 1]), 51);
		for (const [tag, value] of fields(summary)) {
			if ((tag !== 5 && tag !== 6) || !Buffer.isBuffer(value)) continue;
			const key = value.toString();
			if (key !== window && /^[0-9]*$/.test(key) && await clearReveal(path, key) !== "absent") {
				return "another window";
			}
		}

		// SwapLayout(id=1, base=0): on this same connection the daemon
		// takes max(base, welcome revision). A later edit wins; never retry.
		const answer = new Map(fields(await ask(request(74, [8, 1, 26], clean), 61)));
		return answer.get(2) === 1 ? "cleared" : "layout changed";
	} finally { socket.destroy(); }
}

if (import.meta.main) {
	const [window, pane] = process.argv.slice(2);
	const env = process.env;
	const linux = process.platform === "linux";
	const config = env.TERN_CONFIG_DIR || (linux ? join(env.XDG_CONFIG_HOME || join(env.HOME!, ".config"), "tern")
		: join(env.HOME!, "Library/Application Support/Tern"));
	const dir = linux && env.XDG_RUNTIME_DIR ? join(env.XDG_RUNTIME_DIR, "tern") : config;
	try {
		console.log(await clearReveal(env.TERN_DAEMON_SOCKET || join(dir, "daemon.sock"), window, pane));
	} catch {
		// Never print a layout, including in a parse error.
		process.exitCode = 1;
	}
}
