// Tern 1.0.4 keeps `tern focus` in the welcome it sends on every reconnect.
// The CLI skips a layout edit that changes nothing else. Use the same local
// CLI protocol (app/tern/proto/daemon.proto), never the daemon's state file.
import { createConnection } from "node:net";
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

function request(tag: number, prefix: number[], text: string): Buffer {
	const data = Buffer.from(text);
	const body = [...prefix, ...varint(data.length)];
	const header = [...varint(tag * 8 + 2), ...varint(body.length + data.length), ...body];
	const len = Buffer.alloc(4);
	len.writeUInt32LE(header.length + data.length);
	return Buffer.concat([len, Buffer.from(header), data]);
}

function fields(bytes: Buffer) {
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
	const values = new Map<number, Buffer | number>();
	while (pos < bytes.length) {
		const key = integer(), tag = key >>> 3;
		if ((key & 7) === 0) values.set(tag, integer());
		else if ((key & 7) === 2) {
			const size = integer();
			if (size > bytes.length - pos) throw Error("Short field");
			values.set(tag, bytes.subarray(pos, pos + size));
			pos += size;
		} else throw Error("Unsupported field");
	}
	return values;
}

export async function clearReveal(path: string, window: string, pane: string) {
	const socket = createConnection(path);
	socket.setTimeout(3000, () => socket.destroy(Error("No reply")));
	try {
		// Hello: level 98, CLI, exact window key. No screens or subscriptions.
		socket.write(request(1, [8, 98, 24, 2, 34], window));
		let waiting = false;
		let pending = Buffer.alloc(0);
		for await (const chunk of socket) {
			pending = pending.length ? Buffer.concat([pending, chunk]) : chunk;
			while (pending.length >= 4) {
				const end = 4 + pending.readUInt32LE();
				if (end > 16 * 1024 * 1024) throw Error("Oversize reply");
				if (end > pending.length) break;
				const reply = fields(pending.subarray(4, end)).get(waiting ? 61 : 1);
				pending = pending.subarray(end);
				if (!Buffer.isBuffer(reply)) continue;
				const msg = fields(reply);
				if (waiting) return msg.get(2) === 1 ? "cleared" : "layout changed";
				const layout = msg.get(2);
				if (msg.get(7) !== 98 || msg.get(9)?.toString() !== window) return "unsupported";
				if (!Buffer.isBuffer(layout)) return "absent";
				const clean = withoutReveal(new TextDecoder("utf-8", { fatal: true }).decode(layout), pane);
				if (!clean) return "absent";
				// SwapLayout(id=1, base=0): on this same connection the daemon
				// takes max(base, welcome revision). A later edit wins; never retry.
				socket.write(request(74, [8, 1, 26], clean));
				waiting = true;
			}
		}
		throw Error("Tern disconnected");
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
