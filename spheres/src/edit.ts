import * as fs from "node:fs";
import * as path from "node:path";
import { checkSpheresText } from "./spheres-check.ts";
import { rawForWrite, Refused, withLock, writeTextAtomic } from "./write.ts";
import { withImage } from "./kit/policy-image.ts";
import { linkTarget } from "./paths.ts";
import { hasBasedOnPolicy, prepareBasedOn } from "./based-on.ts";
import { layoutJson, parseWriterJson } from "./json-text.ts";
import type { Raw } from "./spheres-file.ts";

/** The start text when there is no spheres file (CONTRACT §5: a program may create one with `owner: "tools"`). */
export const EMPTY_SPHERES_FILE = `${JSON.stringify({ version: 2, owner: "tools", spheres: [] }, null, 2)}\n`;

export interface EditIo {
	/** The spheres file. Its lock is the real destination (`linkTarget`) plus `.lock`. */
	file: string;
	/** The folder of the kept texts (dev/spheres/design-history.md "Edit the spheres file" §4). */
	editsDir: string;
	home: string;
	/** `VISUAL`, `EDITOR`, and the environment of the editor. */
	env: Record<string, string | undefined>;
	out(line: string): void;
	err(line: string): void;
}

function readBytes(file: string): Buffer | null {
	try {
		return fs.readFileSync(file);
	} catch (e) {
		if ((e as NodeJS.ErrnoException).code === "ENOENT") return null;
		throw e;
	}
}

/**
 * `simul edit` (dev/spheres/design-history.md "Edit the spheres file" §3): the editor runs on a copy with no lock held; the lock is
 * taken only for the write, which happens only when the spheres file still has the bytes read before the editor.
 * Returns the exit code: 0 a write or no change; 1 a refusal; 2 no editor or an editor that failed; 3 a busy lock.
 */
export function editSpheresFile(io: EditIo): number {
	const refused = (line: string) => io.err(`simul: refused: ${line}`);
	let before: Buffer | null;
	const original = io.file;
	try {
		// A symbolic link stays a link: the reads, the lock and the write are at the file that it names.
		io = { ...io, file: linkTarget(io.file) };
		before = readBytes(io.file);
		if (before !== null) rawForWrite(io.file, before.toString("utf8"), "keep");
	} catch (e) {
		if (!(e instanceof Refused)) refused(`cannot read ${io.file}: ${(e as Error).message}`);
		else refused(e.code === "owner-hand" ? `${e.message}; edit it with any editor` : e.message);
		return 1;
	}
	const editor = io.env.VISUAL || io.env.EDITOR;
	if (!editor) {
		io.err("simul: no editor: set VISUAL or EDITOR");
		return 2;
	}
	const start = before ?? Buffer.from(EMPTY_SPHERES_FILE);
	fs.mkdirSync(io.editsDir, { recursive: true });
	// A name of its own for each run: a kept text is never overwritten by a later one.
	const stamp = new Date().toISOString().replace(/[-:]/g, "").replace(/\.\d+/, "");
	const tmp = path.join(io.editsDir, `spheres-${stamp}-${process.pid}-${crypto.randomUUID().slice(0, 8)}.json`);
	fs.writeFileSync(tmp, start, { flag: "wx" });
	const keep = () => io.err(`simul: your text is kept in ${tmp}`);
	const done = () => fs.rmSync(tmp, { force: true });

	const run = Bun.spawnSync(["sh", "-c", `${editor} "$1"`, "sh", tmp], { stdio: ["inherit", "inherit", "inherit"], env: io.env });
	const after = readBytes(tmp);
	if (run.exitCode !== 0) {
		io.err(`simul: the editor ${run.exitCode === null ? `ended by signal ${run.signalCode}` : `exited with ${run.exitCode}`}; nothing written`);
		if (after !== null && !after.equals(start)) keep();
		else done();
		return 2;
	}
	if (after === null) {
		io.err("simul: the editor removed the file of the text; nothing written");
		return 2;
	}
	if (after.equals(start)) {
		done();
		io.out("no change");
		return 0;
	}

	let person: string;
	try {
		person = new TextDecoder("utf-8", { fatal: true }).decode(after);
	} catch {
		refused("the text is not UTF-8");
		keep();
		return 1;
	}
	try {
		const old = parseWriterJson(start.toString("utf8")) as Raw;
		// A materialized draft must not hide duplicate keys in the person's text.
		const input = parseWriterJson(person) as Raw;
		if (input && typeof input === "object" && Array.isArray(input.spheres) && (hasBasedOnPolicy(old) || hasBasedOnPolicy(input)) &&
			layoutJson(person).duplicates.length === 0) {
			const next = prepareBasedOn(old, input, "stored", { home: io.home });
			if (JSON.stringify(next) !== JSON.stringify(input))
				person = JSON.stringify(next, null, 2) + "\n";
		}
	} catch (e) {
		refused((e as Error).message);
		keep();
		return 1;
	}
	const check = checkSpheresText(person, io.home);
	for (const w of check.warnings) io.err(`simul: warning: ${w}`);
	if (check.text === null) {
		for (const r of check.refusals) refused(r);
		keep();
		return 1;
	}
	const text = check.text;
	let result: "wrote" | "same" | "changed";
	try {
		result = withLock(`${io.file}.lock`, () => {
			if (linkTarget(original) !== io.file) return "changed";
			const now = readBytes(io.file);
			if (now === null || before === null ? now !== before : !now.equals(before)) return "changed";
			if (now !== null && now.equals(Buffer.from(text))) return "same";
			if (now !== null) rawForWrite(io.file, now.toString("utf8"), "keep");
			withImage(io.file, text, "simul edit", temp => writeTextAtomic(io.file, text, temp, before));
			return "wrote";
		});
	} catch (e) {
		if (!(e instanceof Refused)) {
			io.err(`simul: ${(e as Error).message}; nothing written`);
			keep();
			return 2;
		}
		if (e.code !== "target-changed") {
			refused(e.message);
			keep();
			return e.code === "lock-busy" ? 3 : 1;
		}
		result = "changed";
	}
	if (result === "changed") {
		refused("the spheres file changed during the edit; nothing written; run simul edit again");
		keep();
		return 1;
	}
	done();
	io.out(result === "same" ? "no change" : `wrote ${io.file}`);
	return 0;
}
