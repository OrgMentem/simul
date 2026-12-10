import type { Ref } from "./source-git";
import type { Change, Skill } from "./source-files";

export type Health = { kind: "unreachable" | "archived" | "ref-moved" | "renamed" | "check-refused"; message: string };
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
	skills: Skill[];
	renames?: SourceRename[];
	available?: Skill[];
	additions?: string[];
	files: Change[];
	unresolved: number;
	original?: string;
	health?: Health;
	generation?: string;
	previousGeneration?: string;
	applyGeneration?: string;
	candidate?: string;
}
