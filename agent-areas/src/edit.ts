import * as fs from "node:fs";
import * as path from "node:path";
import { checkAreasText } from "./areas-check.ts";
import { linkTarget, rawForWrite, Refused, withLock, writeTextAtomic } from "./write.ts";

/** The start text when there is no areas file (CONTRACT §5: a program may create one with `owner: "tools"`). */
export const EMPTY_AREAS_FILE = `${JSON.stringify({ version: 1, owner: "tools", areas: [] }, null, 2)}\n`;

export interface EditIo {
	/** The areas file. Through a symbolic link: the file that it names (`linkTarget`). Its lock is that path plus `.lock`. */
	file: string;
	/** The folder of the kept texts (dev/agent-areas/design-history.md "Edit the areas file" §4). */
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
 * `agent-areas edit` (dev/agent-areas/design-history.md "Edit the areas file" §3): the editor runs on a copy with no lock held; the lock is
 * taken only for the write, which happens only when the areas file still has the bytes read before the editor.
 * Returns the exit code: 0 a write or no change; 1 a refusal; 2 no editor or an editor that failed; 3 a busy lock.
 */
export function editAreasFile(io: EditIo): number {
	const refused = (line: string) => io.err(`agent-areas: refused: ${line}`);
	let before: Buffer | null;
	try {
		// A symbolic link stays a link: the reads, the lock and the write are at the file that it names.
		io = { ...io, file: linkTarget(io.file) };
		before = readBytes(io.file);
		if (before !== null) rawForWrite(io.file, before.toString("utf8"));
	} catch (e) {
		if (!(e instanceof Refused)) refused(`cannot read ${io.file}: ${(e as Error).message}`);
		else refused(e.code === "owner-hand" ? `${e.message}; edit it with any editor` : e.message);
		return 1;
	}
	const editor = io.env.VISUAL || io.env.EDITOR;
	if (!editor) {
		io.err("agent-areas: no editor: set VISUAL or EDITOR");
		return 2;
	}
	const start = before ?? Buffer.from(EMPTY_AREAS_FILE);
	fs.mkdirSync(io.editsDir, { recursive: true });
	// A name of its own for each run: a kept text is never overwritten by a later one.
	const stamp = new Date().toISOString().replace(/[-:]/g, "").replace(/\.\d+/, "");
	const tmp = path.join(io.editsDir, `areas-${stamp}-${process.pid}-${crypto.randomUUID().slice(0, 8)}.json`);
	fs.writeFileSync(tmp, start, { flag: "wx" });
	const keep = () => io.err(`agent-areas: your text is kept in ${tmp}`);
	const done = () => fs.rmSync(tmp, { force: true });

	const run = Bun.spawnSync(["sh", "-c", `${editor} "$1"`, "sh", tmp], { stdio: ["inherit", "inherit", "inherit"], env: io.env });
	const after = readBytes(tmp);
	if (run.exitCode !== 0) {
		io.err(`agent-areas: the editor ${run.exitCode === null ? `ended by signal ${run.signalCode}` : `exited with ${run.exitCode}`}; nothing written`);
		if (after !== null && !after.equals(start)) keep();
		else done();
		return 2;
	}
	if (after === null) {
		io.err("agent-areas: the editor removed the file of the text; nothing written");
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
	const check = checkAreasText(person, io.home);
	for (const w of check.warnings) io.err(`agent-areas: warning: ${w}`);
	if (check.text === null) {
		for (const r of check.refusals) refused(r);
		keep();
		return 1;
	}
	const text = check.text;
	let result: "wrote" | "same" | "changed";
	try {
		result = withLock(`${io.file}.lock`, () => {
			const now = readBytes(io.file);
			if (now === null || before === null ? now !== before : !now.equals(before)) return "changed";
			if (now !== null && now.equals(Buffer.from(text))) return "same";
			writeTextAtomic(io.file, text);
			return "wrote";
		});
	} catch (e) {
		if (!(e instanceof Refused)) {
			io.err(`agent-areas: ${(e as Error).message}; nothing written`);
			keep();
			return 2;
		}
		refused(e.message);
		keep();
		return 3;
	}
	if (result === "changed") {
		refused("the areas file changed during the edit; nothing written; run agent-areas edit again");
		keep();
		return 1;
	}
	done();
	io.out(result === "same" ? "no change" : `wrote ${io.file}`);
	return 0;
}
