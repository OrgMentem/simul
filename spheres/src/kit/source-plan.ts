import type { Ref } from "./source-git";
import type { Change, Skill } from "./source-files";

export type Health = { kind: "unreachable" | "archived" | "ref-moved" | "renamed" | "check-refused" | "login-changed"; message: string };
export interface SourceRename { from: string; to: string; fromPath: string; toPath: string }

export interface SourceDraft {
	id: string;
	bundle: string;
	name: string;
	remote: string;
	ref: Ref;
	before?: string;
	commit: string;
	spheres: string[];
	attachSpheres?: string[];
	/** Stop using: the spheres whose `bundles` lose the source. */
	detachSpheres?: string[];
	/** Remove source: the spheres the source's details showed as using it, when the window sent them. */
	shown?: string[];
	skills: Skill[];
	renames?: SourceRename[];
	available?: Skill[];
	additions?: string[];
	files: Change[];
	unresolved: number;
	original?: string;
	health?: Health;
	/** A Check's own update draft: it applies under the lock that made it. */
	auto?: true;
	generation?: string;
	previousGeneration?: string;
	applyGeneration?: string;
	/** Add and Use in: Apply checks the surprises again under the lock, against the original choices. */
	direct?: { spheres: string[]; fresh: string[] };
	candidate?: string;
}
