import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

/** CONTRACT §3 normal form. Returns null for a path that is not valid. */
export function normalize(p: unknown, home: string): string | null {
	if (typeof p !== "string" || p === "") return null;
	let s = p;
	if (s === "~") s = home;
	else if (s.startsWith("~/")) s = home + s.slice(1);
	if (!s.startsWith("/")) return null;
	const out: string[] = [];
	for (const seg of s.split("/")) {
		if (seg === "" || seg === ".") continue;
		if (seg === "..") out.pop();
		else out.push(seg);
	}
	return "/" + out.join("/");
}

/**
 * The real destination, including when the leaf is missing. Resolve each parent before following its leaf link,
 * so a relative link is interpreted from its physical folder, as in the shell writer.
 */
export function linkTarget(file: string): string {
	const resolve = (p: string, depth: number): string => {
		if (depth >= 40) throw new Error(`${file}: too many symbolic links or missing parents`);
		const slash = p.lastIndexOf("/");
		let parent = p.slice(0, slash) || "/";
		// Like cd -P: keep ".." until the filesystem has followed the preceding links.
		parent = fs.statSync(parent, { throwIfNoEntry: false })?.isDirectory()
			? fs.realpathSync.native(parent)
			: resolve(parent, depth + 1);
		const target = `${parent.replace(/\/$/, "")}/${p.slice(slash + 1)}`;
		if (!fs.lstatSync(target, { throwIfNoEntry: false })?.isSymbolicLink()) return target;
		const next = fs.readlinkSync(target);
		return resolve(next.startsWith("/") ? next : `${parent.replace(/\/$/, "")}/${next}`, depth + 1);
	};
	return resolve(file.startsWith("/") ? file : `${process.cwd()}/${file}`, 0);
}

/** A normal path is under a normal folder when equal to it or continuing it after a `/`. */
export function isUnder(p: string, folder: string): boolean {
	if (folder === "/") return p.startsWith("/");
	return p === folder || p.startsWith(folder + "/");
}

/** Number of segments of a normal path; "/" has 0. */
export function depth(p: string): number {
	return p === "/" ? 0 : p.split("/").length - 1;
}

export interface Files {
	spheresFile: string;
	lock: string;
	focus: string;
}

/** CONTRACT §1 file paths. */
export function files(env: Record<string, string | undefined> = process.env, home: string = os.homedir()): Files {
	const config = env.XDG_CONFIG_HOME || path.join(home, ".config");
	const state = env.XDG_STATE_HOME || path.join(home, ".local", "state");
	const spheresFile = path.join(config, "simul", "spheres.json");
	return { spheresFile, lock: `${spheresFile}.lock`, focus: path.join(state, "simul", "focus.json") };
}

export const spheresFilePath = () => files().spheresFile;
