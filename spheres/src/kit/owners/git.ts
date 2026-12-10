import * as path from "node:path";
import { exists, refuse } from "../engine/disk";

export function gitOwner(file: string): string | null {
	for (let dir = path.dirname(file);;) {
		if (path.basename(dir).toLowerCase() === ".git") refuse(`Kit cannot edit Git internals: ${file}`, "Open source");
		if (exists(path.join(dir, ".git"))) return dir;
		const parent = path.dirname(dir);
		if (parent === dir) return null;
		dir = parent;
	}
}
