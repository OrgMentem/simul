import { afterAll, beforeEach, describe, expect, spyOn, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { editSpheresFile } from "../src/edit.ts";
import { updateSpheresFile } from "../src/write.ts";

// Every run: a scratch XDG_CONFIG_HOME and XDG_STATE_HOME, and a fake editor (a shell script that rewrites the file);
// VISUAL and EDITOR of the person's shell never reach the command.
const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "simul-spheres-edit-")));
afterAll(() => fs.rmSync(ROOT, { recursive: true, force: true }));
const BIN = path.join(import.meta.dir, "..", "..", "bin", "simul");
let dir = "";
let n = 0;
beforeEach(() => {
	dir = path.join(ROOT, `t${n++}`);
	fs.mkdirSync(dir, { recursive: true });
});
const spheresFile = () => path.join(dir, "config/simul/spheres.json");
const editsDir = () => path.join(dir, "state/simul/edits");
const kept = () => (fs.existsSync(editsDir()) ? fs.readdirSync(editsDir()).map(f => path.join(editsDir(), f)) : []);

const START = { version: 2, owner: "tools", spheres: [{ name: "oss", projects_folder: "~/@oss" }], editors: { simul: { view: "All" } } };
const startText = `${JSON.stringify(START, null, 2)}\n`;
function writeStart(text = startText) {
	fs.mkdirSync(path.dirname(spheresFile()), { recursive: true });
	fs.writeFileSync(spheresFile(), text);
}

/** A fake editor: a shell script with this body; `$1` is the file of the text. */
function editor(body: string): string {
	const f = path.join(dir, `editor-${Math.random().toString(36).slice(2)}.sh`);
	fs.writeFileSync(f, `#!/bin/sh\n${body}\n`, { mode: 0o755 });
	return f;
}
/** An editor that writes this text. */
const writes = (text: string) => {
	const src = path.join(dir, "new.json");
	fs.writeFileSync(src, text);
	return editor(`cat '${src}' > "$1"`);
};

function edit(env: Record<string, string | undefined>) {
	const r = Bun.spawnSync([BIN, "edit"], {
		env: { PATH: process.env.PATH, HOME: process.env.HOME, XDG_CONFIG_HOME: path.join(dir, "config"), XDG_STATE_HOME: path.join(dir, "state"), SPHERES_PATH: spheresFile(), ...env },
	});
	return { code: r.exitCode, out: r.stdout.toString(), err: r.stderr.toString() };
}
/** No lock of this command is left: no lock folder, no break folder. */
function noLock() {
	expect(fs.existsSync(`${spheresFile()}.lock`)).toBe(false);
	expect(fs.existsSync(`${spheresFile()}.lock.break`)).toBe(false);
}

describe("simul edit (brief 4C2A)", () => {
	test("a write: the person's text, in the contract's format, keys of other programs and their order kept; the temp file is removed", () => {
		writeStart();
		const text = `{"version":2,"spheres":[{"projects_folder":"~/@oss","name":"oss","allow":["my-no-train"]}],"owner":"tools","lists":{"my-no-train":{"restricted":true,"items":["model:*/meta/muse-*"]}},"x-new":1.50}`;
		const r = edit({ EDITOR: writes(text) });
		expect(r.code).toBe(0);
		expect(r.out).toBe(`wrote ${spheresFile()}\n`);
		expect(r.err).toBe("");
		// editors.simul is gone: the person removed it.
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(`{
  "version": 2,
  "spheres": [
    {
      "projects_folder": "~/@oss",
      "name": "oss",
      "allow": [
        "my-no-train"
      ]
    }
  ],
  "owner": "tools",
  "lists": {
    "my-no-train": {
      "restricted": true,
      "items": [
        "model:*/meta/muse-*"
      ]
    }
  },
  "x-new": 1.50
}
`);
		expect(kept()).toEqual([]);
		noLock();
	});

	test("a write with warnings: the warnings on stderr, and the text written", () => {
		writeStart();
		const r = edit({ EDITOR: writes(JSON.stringify({ ...START, lists: { "client-x-only": { restricted: true, items: ["model:*glm*"] } } })) });
		expect(r.code).toBe(0);
		expect(r.err).toBe("simul: warning: restricted list client-x-only: no sphere allows it, so its items are closed in every folder\n");
		expect(JSON.parse(fs.readFileSync(spheresFile(), "utf8")).lists).toEqual({ "client-x-only": { restricted: true, items: ["model:*glm*"] } });
		noLock();
	});

	test("no change: EDITOR=true; also a text that differs only in its spacing", () => {
		writeStart();
		const t0 = fs.statSync(spheresFile()).mtimeMs;
		let r = edit({ EDITOR: "true" });
		expect([r.code, r.out]).toEqual([0, "no change\n"]);
		r = edit({ EDITOR: writes(JSON.stringify(START)) });
		expect([r.code, r.out]).toEqual([0, "no change\n"]);
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(startText);
		expect(fs.statSync(spheresFile()).mtimeMs).toBe(t0);
		expect(kept()).toEqual([]);
		noLock();
	});

	const refused: [string, string][] = [
		["not JSON", "{ nope"],
		["not an object", "[]"],
		["a key twice", '{"version":2,"version":2,"owner":"tools","spheres":[]}'],
		["another version", JSON.stringify({ ...START, version: 42 })],
		["an owner that is neither tools nor hand", JSON.stringify({ ...START, owner: "radar" })],
		["no owner", JSON.stringify({ ...START, owner: undefined })],
		["spheres not an array", JSON.stringify({ ...START, spheres: {} })],
		["an sphere not an object", JSON.stringify({ ...START, spheres: [1] })],
		["a name not valid", JSON.stringify({ ...START, spheres: [{ name: "-x", projects_folder: "/x" }] })],
		["a name twice", JSON.stringify({ ...START, spheres: [{ name: "x", projects_folder: "/x" }, { name: "x", projects_folder: "/y" }] })],
		["bad auto-add kind", JSON.stringify({ ...START, spheres: [{ name: "x", auto_adds: [{ kind: "tag", value: "/x" }] }] })],
		["marker escapes the root", JSON.stringify({ ...START, spheres: [{ name: "x", auto_adds: [{ kind: "marker", value: "../x" }] }] })],
		["a path not valid", JSON.stringify({ ...START, spheres: [{ name: "x", projects_folder: "x" }] })],
	];
	for (const [what, text] of refused)
		test(`refused: ${what}; nothing written; the person's text kept and named`, () => {
			writeStart();
			const r = edit({ EDITOR: writes(text) });
			expect(r.code).toBe(1);
			expect(r.err).toContain("simul: refused: ");
			expect(fs.readFileSync(spheresFile(), "utf8")).toBe(startText);
			const [k] = kept();
			expect(kept().length).toBe(1);
			expect(fs.readFileSync(k, "utf8")).toBe(text);
			expect(r.err.trimEnd().split("\n").at(-1)).toBe(`simul: your text is kept in ${k}`);
			noLock();
		});

	test("another writer changed the spheres file during the edit: nothing written, its change stays, the text kept", () => {
		writeStart();
		const other = `${JSON.stringify({ ...START, spheres: [...START.spheres, { name: "dev", projects_folder: "~/@dev" }] }, null, 2)}\n`;
		fs.writeFileSync(path.join(dir, "other.json"), other);
		const mine = JSON.stringify({ ...START, lists: { "my-no-train": { restricted: true, items: ["model:a/*"] } }, spheres: [{ ...START.spheres[0], allow: ["my-no-train"] }] });
		fs.writeFileSync(path.join(dir, "mine.json"), mine);
		const r = edit({ EDITOR: editor(`cp '${dir}/other.json' "$SPHERES_PATH"; cat '${dir}/mine.json' > "$1"`) });
		expect(r.code).toBe(1);
		expect(r.err).toContain("simul: refused: the spheres file changed during the edit; nothing written");
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(other);
		expect(kept().map(k => fs.readFileSync(k, "utf8"))).toEqual([mine]);
		noLock();
	});

	test("retargeted config link during the edit: neither file changes, the text is kept", () => {
		writeStart();
		const first = path.join(dir, "first");
		const second = path.join(dir, "second");
		const config = path.join(dir, "config");
		fs.renameSync(config, first);
		fs.cpSync(first, second, { recursive: true });
		fs.symlinkSync(first, config);
		const mine = JSON.stringify({ ...START, spheres: [] });
		fs.writeFileSync(path.join(dir, "mine.json"), mine);
		const r = edit({ EDITOR: editor(`rm '${config}' && ln -s '${second}' '${config}' && cat '${dir}/mine.json' > "$1"`) });
		expect(r.code).toBe(1);
		expect(r.err).toContain("the spheres file changed during the edit");
		for (const parent of [first, second]) {
			expect(fs.readFileSync(path.join(parent, "simul/spheres.json"), "utf8")).toBe(startText);
		}
		expect(kept().map(k => fs.readFileSync(k, "utf8"))).toEqual([mine]);
	});

	test("a linked spheres file: the text goes to the file that the link names, and the link stays", () => {
		const real = path.join(dir, "simul/spheres.json");
		fs.mkdirSync(path.dirname(real), { recursive: true });
		fs.writeFileSync(real, startText);
		fs.mkdirSync(path.dirname(spheresFile()), { recursive: true });
		fs.symlinkSync(real, spheresFile());
		const text = `${JSON.stringify({ ...START, spheres: [{ ...START.spheres[0], modes: ["Work"] }] }, null, 2)}\n`;
		const r = edit({ EDITOR: writes(text) });
		expect([r.code, r.out]).toEqual([0, `wrote ${real}\n`]);
		expect(fs.lstatSync(spheresFile()).isSymbolicLink()).toBe(true);
		expect(fs.readFileSync(real, "utf8")).toBe(text);
		expect(fs.readdirSync(path.dirname(spheresFile()))).toEqual(["spheres.json"]);
		expect(fs.readdirSync(path.dirname(real))).toEqual(["spheres.json"]);
		expect(kept()).toEqual([]);
	});

	test("the lock is not held while the editor runs", () => {
		writeStart();
		const seen = path.join(dir, "seen");
		const r = edit({ EDITOR: editor(`if [ -e "$SPHERES_PATH.lock" ]; then echo held > '${seen}'; else echo free > '${seen}'; fi; echo ' ' >> "$1"`) });
		expect(fs.readFileSync(seen, "utf8")).toBe("free\n");
		expect([r.code, r.out]).toEqual([0, "no change\n"]);
		noLock();
	});

	test("a busy lock at the write: exit 3 after 2 s, nothing written, the other lock left as it is, the text kept", () => {
		writeStart();
		const text = JSON.stringify({ ...START, spheres: [{ ...START.spheres[0], modes: ["Work"] }] });
		fs.writeFileSync(path.join(dir, "mine.json"), text);
		// The editor takes the lock as a live program would: the pid of this test process.
		const r = edit({ EDITOR: editor(`mkdir "$SPHERES_PATH.lock" && echo ${process.pid} > "$SPHERES_PATH.lock/pid"; cat '${dir}/mine.json' > "$1"`) });
		expect(r.code).toBe(3);
		expect(r.err).toContain(`locked by process ${process.pid}`);
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(startText);
		expect(fs.readFileSync(`${spheresFile()}.lock/pid`, "utf8")).toBe(`${process.pid}\n`);
		expect(fs.existsSync(`${spheresFile()}.lock.break`)).toBe(false);
		expect(kept().map(k => fs.readFileSync(k, "utf8"))).toEqual([text]);
		fs.rmSync(`${spheresFile()}.lock`, { recursive: true });
	});

	test("an edit through a symlinked parent waits for the physical lock", () => {
		const parent = path.join(dir, "dotfiles/config");
		const real = path.join(dir, "dotfiles/spheres.json");
		fs.mkdirSync(path.join(parent, "simul"), { recursive: true });
		fs.symlinkSync(parent, path.join(dir, "config"));
		fs.symlinkSync("../../spheres.json", spheresFile());
		fs.writeFileSync(real, startText);
		fs.mkdirSync(`${real}.lock`);
		fs.writeFileSync(`${real}.lock/pid`, `${process.pid}\n`);
		const text = JSON.stringify({ ...START, spheres: [] });
		const r = edit({ EDITOR: writes(text) });
		expect(r.code).toBe(3);
		expect(r.err).toContain(`${real}.lock`);
		expect(fs.readFileSync(real, "utf8")).toBe(startText);
		expect(kept().map(k => fs.readFileSync(k, "utf8"))).toEqual([text]);
	});

	test("owner hand: exit 1 before any editor and any write", () => {
		const hand = `${JSON.stringify({ ...START, owner: "hand" }, null, 2)}\n`;
		writeStart(hand);
		const ran = path.join(dir, "ran");
		const r = edit({ EDITOR: editor(`touch '${ran}'`) });
		expect(r.code).toBe(1);
		expect(r.err).toContain(`simul: refused: ${spheresFile()} has owner "hand"; programs do not write it; edit it with any editor`);
		expect(fs.existsSync(ran)).toBe(false);
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(hand);
		expect(fs.existsSync(editsDir())).toBe(false);
		noLock();
	});

	test("an spheres file that is not JSON: exit 1 before any editor", () => {
		writeStart("{ nope");
		const ran = path.join(dir, "ran");
		const r = edit({ EDITOR: editor(`touch '${ran}'`) });
		expect(r.code).toBe(1);
		expect(fs.existsSync(ran)).toBe(false);
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe("{ nope");
		noLock();
	});

	test("an spheres file that cannot be read: exit 1 before any editor", () => {
		writeStart();
		fs.chmodSync(spheresFile(), 0o000);
		const ran = path.join(dir, "ran");
		const r = edit({ EDITOR: editor(`touch '${ran}'`) });
		fs.chmodSync(spheresFile(), 0o644);
		expect(r.code).toBe(1);
		expect(r.err).toContain(`simul: refused: cannot read ${spheresFile()}`);
		expect(fs.existsSync(ran)).toBe(false);
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(startText);
		noLock();
	});

	test("a text that is not UTF-8: refused, its bytes kept as written", () => {
		writeStart();
		const r = edit({ EDITOR: editor(`printf '{"version":2,"owner":"tools","spheres":[],"x":"\\377"}' > "$1"`) });
		expect(r.code).toBe(1);
		expect(r.err).toContain("simul: refused: the text is not UTF-8");
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(startText);
		const [k] = kept();
		expect(fs.readFileSync(k).includes(0xff)).toBe(true);
		noLock();
	});

	test("a kept text never overwrites an older one of the same second and process", () => {
		writeStart();
		// Old kept texts with the names that a stamp and a pid alone would give, for this second and the next ones.
		fs.mkdirSync(editsDir(), { recursive: true });
		const old = [0, 1, 2, 3, 4, 5].map(s => {
			const stamp = new Date(Date.now() + s * 1000).toISOString().replace(/[-:]/g, "").replace(/\.\d+/, "");
			return path.join(editsDir(), `spheres-${stamp}-${process.pid}.json`);
		});
		for (const f of old) fs.writeFileSync(f, "{ old");
		const io = { file: spheresFile(), editsDir: editsDir(), home: "/h", env: { PATH: process.env.PATH, EDITOR: writes("{ new") }, out: () => {}, err: () => {} };
		expect(editSpheresFile(io)).toBe(1);
		expect(kept().map(k => fs.readFileSync(k, "utf8")).sort()).toEqual(["{ new", ...old.map(() => "{ old")]);
	});

	test("no editor set: exit 2, nothing written, no temp file", () => {
		writeStart();
		const r = edit({ VISUAL: "", EDITOR: undefined });
		expect(r.code).toBe(2);
		expect(r.err).toBe("simul: no editor: set VISUAL or EDITOR\n");
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(startText);
		expect(fs.existsSync(editsDir())).toBe(false);
		noLock();
	});

	test("VISUAL wins over EDITOR", () => {
		writeStart();
		const ran = path.join(dir, "ran");
		expect(edit({ VISUAL: editor(`touch '${ran}'`), EDITOR: writes("{ nope") }).code).toBe(0);
		expect(fs.existsSync(ran)).toBe(true);
	});

	test("an editor that exits non-zero: exit 2, nothing written; a changed text is kept, an unchanged one is not", () => {
		writeStart();
		let r = edit({ EDITOR: "false" });
		expect(r.code).toBe(2);
		expect(r.err).toContain("the editor exited with 1; nothing written");
		expect(kept()).toEqual([]);
		r = edit({ EDITOR: editor(`echo '{"half":' > "$1"; exit 3`) });
		expect(r.code).toBe(2);
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(startText);
		expect(kept().map(k => fs.readFileSync(k, "utf8"))).toEqual(['{"half":\n']);
		noLock();
	});

	test("no spheres file: the editor starts from an empty one with owner tools; an unchanged text creates none", () => {
		const seen = path.join(dir, "seen");
		let r = edit({ EDITOR: editor(`cp "$1" '${seen}'`) });
		expect([r.code, r.out]).toEqual([0, "no change\n"]);
		expect(JSON.parse(fs.readFileSync(seen, "utf8"))).toEqual({ version: 2, owner: "tools", spheres: [] });
		expect(fs.existsSync(spheresFile())).toBe(false);
		r = edit({ EDITOR: writes(JSON.stringify(START)) });
		expect(r.code).toBe(0);
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(startText);
		noLock();
	});

	test("no spheres file at the start, one at the write: nothing written", () => {
		const other = JSON.stringify(START);
		fs.writeFileSync(path.join(dir, "other.json"), other);
		const r = edit({ EDITOR: editor(`mkdir -p "$(dirname "$SPHERES_PATH")"; cp '${dir}/other.json' "$SPHERES_PATH"; echo '{"version":2,"owner":"tools","spheres":[{"name":"a","projects_folder":"/a"}]}' > "$1"`) });
		expect(r.code).toBe(1);
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(other);
		expect(kept().length).toBe(1);
		noLock();
	});
});

const inProcess = (env: string) => ({ file: spheresFile(), editsDir: editsDir(), home: "/h", env: { PATH: process.env.PATH, EDITOR: env }, out: () => {}, err: () => {} });

test("a save from outside during the write itself stays; the person's text is kept", () => {
	const mine = `${JSON.stringify({ ...START, note: "mine" }, null, 2)}\n`, outside = `${JSON.stringify({ ...START, note: "outside" })}\n`;
	for (const first of [true, false]) {
		fs.rmSync(path.dirname(spheresFile()), { recursive: true, force: true });
		fs.rmSync(editsDir(), { recursive: true, force: true });
		if (!first) writeStart();
		else fs.mkdirSync(path.dirname(spheresFile()), { recursive: true });
		// The writer syncs its temp file after its compare under the lock: the latest point an editor can save.
		const sync = fs.fsyncSync;
		const spy = spyOn(fs, "fsyncSync").mockImplementationOnce(fd => { sync(fd); fs.writeFileSync(spheresFile(), outside); });
		try { expect(editSpheresFile(inProcess(writes(mine)))).toBe(1); }
		finally { spy.mockRestore(); }
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(outside);
		expect(kept().map(k => fs.readFileSync(k, "utf8"))).toEqual([mine]);
		expect(fs.readdirSync(path.dirname(spheresFile()))).toEqual(["spheres.json"]);
	}
});

test("a duplicate key: programs refuse to rewrite the file, and simul edit can still remove it", () => {
	const twice = startText.replace('"name": "oss",', '"name": "oss",\n      "deny": ["a"],\n      "deny": ["b"],');
	writeStart(twice);
	expect(() => updateSpheresFile(spheresFile(), raw => raw!)).toThrow('the key "deny" is there twice');
	expect(fs.readFileSync(spheresFile(), "utf8")).toBe(twice);
	expect(editSpheresFile(inProcess(writes(startText)))).toBe(0);
	expect(fs.readFileSync(spheresFile(), "utf8")).toBe(startText);
});

test("a held history queue refuses simul edit with its holder and lock, and nothing is written", async () => {
	writeStart();
	const queue = path.join(dir, "state/simul/kit-journal/policy-images");
	const holder = Bun.spawn(["sleep", "30"]);
	try {
		fs.mkdirSync(path.join(queue, "queue.lock"), { recursive: true });
		fs.writeFileSync(path.join(queue, "enabled"), '{"version":1,"snapshot":"x"}');
		fs.writeFileSync(path.join(queue, "queue.lock/pid"), `${holder.pid}\n`);
		const r = edit({ EDITOR: writes(`${JSON.stringify({ ...START, note: "mine" })}\n`) });
		expect(r.code).toBe(3);
		expect(r.err).toContain(`simul: refused: The spheres file history queue is locked by process ${holder.pid} (`);
		expect(r.err).toContain("policy-images/queue.lock)");
		expect(fs.readFileSync(spheresFile(), "utf8")).toBe(startText);
	} finally {
		holder.kill();
		await holder.exited;
	}
}, 30_000);
