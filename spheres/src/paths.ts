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
