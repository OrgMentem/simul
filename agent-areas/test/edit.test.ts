import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { editAreasFile } from "../src/edit.ts";

// Every run: a scratch XDG_CONFIG_HOME and XDG_STATE_HOME, and a fake editor (a shell script that rewrites the file);
// VISUAL and EDITOR of the person's shell never reach the command.
const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "agent-areas-edit-")));
afterAll(() => fs.rmSync(ROOT, { recursive: true, force: true }));
const BIN = path.join(import.meta.dir, "..", "bin", "agent-areas");
let dir = "";
let n = 0;
beforeEach(() => {
	dir = path.join(ROOT, `t${n++}`);
	fs.mkdirSync(dir, { recursive: true });
});
const areasFile = () => path.join(dir, "config/agent-areas/areas.json");
const editsDir = () => path.join(dir, "state/agent-areas/edits");
const kept = () => (fs.existsSync(editsDir()) ? fs.readdirSync(editsDir()).map(f => path.join(editsDir(), f)) : []);

const START = { version: 1, owner: "tools", areas: [{ name: "oss", paths: ["~/@oss"] }], editors: { simul: { view: "All" } } };
const startText = `${JSON.stringify(START, null, 2)}\n`;
function writeStart(text = startText) {
	fs.mkdirSync(path.dirname(areasFile()), { recursive: true });
	fs.writeFileSync(areasFile(), text);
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
		env: { PATH: process.env.PATH, HOME: process.env.HOME, XDG_CONFIG_HOME: path.join(dir, "config"), XDG_STATE_HOME: path.join(dir, "state"), AREAS: areasFile(), ...env },
	});
	return { code: r.exitCode, out: r.stdout.toString(), err: r.stderr.toString() };
}
/** No lock of this command is left: no lock folder, no break folder. */
function noLock() {
	expect(fs.existsSync(`${areasFile()}.lock`)).toBe(false);
	expect(fs.existsSync(`${areasFile()}.lock.break`)).toBe(false);
}

describe("agent-areas edit (brief 4C2A)", () => {
	test("a write: the person's text, in the contract's format, keys of other programs and their order kept; the temp file is removed", () => {
		writeStart();
		const text = `{"version":1,"areas":[{"paths":["~/@oss"],"name":"oss","allow":["my-no-train"]}],"owner":"tools","restricted":{"my-no-train":{"models":["*/meta/muse-*"]}},"x-new":1.50}`;
		const r = edit({ EDITOR: writes(text) });
		expect(r.code).toBe(0);
		expect(r.out).toBe(`wrote ${areasFile()}\n`);
		expect(r.err).toBe("");
		// editors.simul is gone: the person removed it.
		expect(fs.readFileSync(areasFile(), "utf8")).toBe(`{
  "version": 1,
  "areas": [
    {
      "paths": [
        "~/@oss"
      ],
      "name": "oss",
      "allow": [
        "my-no-train"
      ]
    }
  ],
  "owner": "tools",
  "restricted": {
    "my-no-train": {
      "models": [
        "*/meta/muse-*"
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
		const r = edit({ EDITOR: writes(JSON.stringify({ ...START, restricted: { "client-x-only": { models: ["*glm*"] } } })) });
		expect(r.code).toBe(0);
		expect(r.err).toBe("agent-areas: warning: restricted client-x-only: no area allows it, so its models are blocked in every folder\n");
		expect(JSON.parse(fs.readFileSync(areasFile(), "utf8")).restricted).toEqual({ "client-x-only": { models: ["*glm*"] } });
		noLock();
	});

	test("no change: EDITOR=true; also a text that differs only in its spacing", () => {
		writeStart();
		const t0 = fs.statSync(areasFile()).mtimeMs;
		let r = edit({ EDITOR: "true" });
		expect([r.code, r.out]).toEqual([0, "no change\n"]);
		r = edit({ EDITOR: writes(JSON.stringify(START)) });
		expect([r.code, r.out]).toEqual([0, "no change\n"]);
		expect(fs.readFileSync(areasFile(), "utf8")).toBe(startText);
		expect(fs.statSync(areasFile()).mtimeMs).toBe(t0);
		expect(kept()).toEqual([]);
		noLock();
	});

	const refused: [string, string][] = [
		["not JSON", "{ nope"],
		["not an object", "[]"],
		["a key twice", '{"version":1,"version":1,"owner":"tools","areas":[]}'],
		["another version", JSON.stringify({ ...START, version: 2 })],
		["an owner that is neither tools nor hand", JSON.stringify({ ...START, owner: "radar" })],
		["no owner", JSON.stringify({ ...START, owner: undefined })],
		["areas not an array", JSON.stringify({ ...START, areas: {} })],
		["an area not an object", JSON.stringify({ ...START, areas: [1] })],
		["a name not valid", JSON.stringify({ ...START, areas: [{ name: "-x", paths: ["/x"] }] })],
		["a name twice", JSON.stringify({ ...START, areas: [{ name: "x", paths: ["/x"] }, { name: "x", paths: ["/y"] }] })],
		["paths not an array", JSON.stringify({ ...START, areas: [{ name: "x", paths: "/x" }] })],
		["paths empty", JSON.stringify({ ...START, areas: [{ name: "x", paths: [] }] })],
		["a path not valid", JSON.stringify({ ...START, areas: [{ name: "x", paths: ["x"] }] })],
	];
	for (const [what, text] of refused)
		test(`refused: ${what}; nothing written; the person's text kept and named`, () => {
			writeStart();
			const r = edit({ EDITOR: writes(text) });
			expect(r.code).toBe(1);
			expect(r.err).toContain("agent-areas: refused: ");
			expect(fs.readFileSync(areasFile(), "utf8")).toBe(startText);
			const [k] = kept();
			expect(kept().length).toBe(1);
			expect(fs.readFileSync(k, "utf8")).toBe(text);
			expect(r.err.trimEnd().split("\n").at(-1)).toBe(`agent-areas: your text is kept in ${k}`);
			noLock();
		});

	test("another writer changed the areas file during the edit: nothing written, its change stays, the text kept", () => {
		writeStart();
		const other = `${JSON.stringify({ ...START, areas: [...START.areas, { name: "dev", paths: ["~/@dev"] }] }, null, 2)}\n`;
		fs.writeFileSync(path.join(dir, "other.json"), other);
		const mine = JSON.stringify({ ...START, restricted: { "my-no-train": { models: ["a/*"] } }, areas: [{ ...START.areas[0], allow: ["my-no-train"] }] });
		fs.writeFileSync(path.join(dir, "mine.json"), mine);
		const r = edit({ EDITOR: editor(`cp '${dir}/other.json' "$AREAS"; cat '${dir}/mine.json' > "$1"`) });
		expect(r.code).toBe(1);
		expect(r.err).toContain("agent-areas: refused: the areas file changed during the edit; nothing written");
		expect(fs.readFileSync(areasFile(), "utf8")).toBe(other);
		expect(kept().map(k => fs.readFileSync(k, "utf8"))).toEqual([mine]);
		noLock();
	});

	test("a linked areas file: the text goes to the file that the link names, and the link stays", () => {
		const real = path.join(dir, "simul/areas.json");
		fs.mkdirSync(path.dirname(real), { recursive: true });
		fs.writeFileSync(real, startText);
		fs.mkdirSync(path.dirname(areasFile()), { recursive: true });
		fs.symlinkSync(real, areasFile());
		const text = `${JSON.stringify({ ...START, areas: [{ ...START.areas[0], modes: ["Work"] }] }, null, 2)}\n`;
		const r = edit({ EDITOR: writes(text) });
		expect([r.code, r.out]).toEqual([0, `wrote ${real}\n`]);
		expect(fs.lstatSync(areasFile()).isSymbolicLink()).toBe(true);
		expect(fs.readFileSync(real, "utf8")).toBe(text);
		expect(fs.readdirSync(path.dirname(areasFile()))).toEqual(["areas.json"]);
		expect(fs.readdirSync(path.dirname(real))).toEqual(["areas.json"]);
		expect(kept()).toEqual([]);
	});

	test("the lock is not held while the editor runs", () => {
		writeStart();
		const seen = path.join(dir, "seen");
		const r = edit({ EDITOR: editor(`if [ -e "$AREAS.lock" ]; then echo held > '${seen}'; else echo free > '${seen}'; fi; echo ' ' >> "$1"`) });
		expect(fs.readFileSync(seen, "utf8")).toBe("free\n");
		expect([r.code, r.out]).toEqual([0, "no change\n"]);
		noLock();
	});

	test("a busy lock at the write: exit 3 after 2 s, nothing written, the other lock left as it is, the text kept", () => {
		writeStart();
		const text = JSON.stringify({ ...START, areas: [{ ...START.areas[0], modes: ["Work"] }] });
		fs.writeFileSync(path.join(dir, "mine.json"), text);
		// The editor takes the lock as a live program would: the pid of this test process.
		const r = edit({ EDITOR: editor(`mkdir "$AREAS.lock" && echo ${process.pid} > "$AREAS.lock/pid"; cat '${dir}/mine.json' > "$1"`) });
		expect(r.code).toBe(3);
		expect(r.err).toContain(`locked by process ${process.pid}`);
		expect(fs.readFileSync(areasFile(), "utf8")).toBe(startText);
		expect(fs.readFileSync(`${areasFile()}.lock/pid`, "utf8")).toBe(`${process.pid}\n`);
		expect(fs.existsSync(`${areasFile()}.lock.break`)).toBe(false);
		expect(kept().map(k => fs.readFileSync(k, "utf8"))).toEqual([text]);
		fs.rmSync(`${areasFile()}.lock`, { recursive: true });
	});

	test("owner hand: exit 1 before any editor and any write", () => {
		const hand = `${JSON.stringify({ ...START, owner: "hand" }, null, 2)}\n`;
		writeStart(hand);
		const ran = path.join(dir, "ran");
		const r = edit({ EDITOR: editor(`touch '${ran}'`) });
		expect(r.code).toBe(1);
		expect(r.err).toContain(`agent-areas: refused: ${areasFile()} has owner "hand"; programs do not write it; edit it with any editor`);
		expect(fs.existsSync(ran)).toBe(false);
		expect(fs.readFileSync(areasFile(), "utf8")).toBe(hand);
		expect(fs.existsSync(editsDir())).toBe(false);
		noLock();
	});

	test("an areas file that is not JSON: exit 1 before any editor", () => {
		writeStart("{ nope");
		const ran = path.join(dir, "ran");
		const r = edit({ EDITOR: editor(`touch '${ran}'`) });
		expect(r.code).toBe(1);
		expect(fs.existsSync(ran)).toBe(false);
		expect(fs.readFileSync(areasFile(), "utf8")).toBe("{ nope");
		noLock();
	});

	test("an areas file that cannot be read: exit 1 before any editor", () => {
		writeStart();
		fs.chmodSync(areasFile(), 0o000);
		const ran = path.join(dir, "ran");
		const r = edit({ EDITOR: editor(`touch '${ran}'`) });
		fs.chmodSync(areasFile(), 0o644);
		expect(r.code).toBe(1);
		expect(r.err).toContain(`agent-areas: refused: cannot read ${areasFile()}`);
		expect(fs.existsSync(ran)).toBe(false);
		expect(fs.readFileSync(areasFile(), "utf8")).toBe(startText);
		noLock();
	});

	test("a text that is not UTF-8: refused, its bytes kept as written", () => {
		writeStart();
		const r = edit({ EDITOR: editor(`printf '{"version":1,"owner":"tools","areas":[],"x":"\\377"}' > "$1"`) });
		expect(r.code).toBe(1);
		expect(r.err).toContain("agent-areas: refused: the text is not UTF-8");
		expect(fs.readFileSync(areasFile(), "utf8")).toBe(startText);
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
			return path.join(editsDir(), `areas-${stamp}-${process.pid}.json`);
		});
		for (const f of old) fs.writeFileSync(f, "{ old");
		const io = { file: areasFile(), editsDir: editsDir(), home: "/h", env: { PATH: process.env.PATH, EDITOR: writes("{ new") }, out: () => {}, err: () => {} };
		expect(editAreasFile(io)).toBe(1);
		expect(kept().map(k => fs.readFileSync(k, "utf8")).sort()).toEqual(["{ new", ...old.map(() => "{ old")]);
	});

	test("no editor set: exit 2, nothing written, no temp file", () => {
		writeStart();
		const r = edit({ VISUAL: "", EDITOR: undefined });
		expect(r.code).toBe(2);
		expect(r.err).toBe("agent-areas: no editor: set VISUAL or EDITOR\n");
		expect(fs.readFileSync(areasFile(), "utf8")).toBe(startText);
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
		expect(fs.readFileSync(areasFile(), "utf8")).toBe(startText);
		expect(kept().map(k => fs.readFileSync(k, "utf8"))).toEqual(['{"half":\n']);
		noLock();
	});

	test("no areas file: the editor starts from an empty one with owner tools; an unchanged text creates none", () => {
		const seen = path.join(dir, "seen");
		let r = edit({ EDITOR: editor(`cp "$1" '${seen}'`) });
		expect([r.code, r.out]).toEqual([0, "no change\n"]);
		expect(JSON.parse(fs.readFileSync(seen, "utf8"))).toEqual({ version: 1, owner: "tools", areas: [] });
		expect(fs.existsSync(areasFile())).toBe(false);
		r = edit({ EDITOR: writes(JSON.stringify(START)) });
		expect(r.code).toBe(0);
		expect(fs.readFileSync(areasFile(), "utf8")).toBe(startText);
		noLock();
	});

	test("no areas file at the start, one at the write: nothing written", () => {
		const other = JSON.stringify(START);
		fs.writeFileSync(path.join(dir, "other.json"), other);
		const r = edit({ EDITOR: editor(`mkdir -p "$(dirname "$AREAS")"; cp '${dir}/other.json' "$AREAS"; echo ' ' >> "$1"; echo '{"version":1,"owner":"tools","areas":[{"name":"a","paths":["/a"]}]}' > "$1"`) });
		expect(r.code).toBe(1);
		expect(fs.readFileSync(areasFile(), "utf8")).toBe(other);
		expect(kept().length).toBe(1);
		noLock();
	});
});
