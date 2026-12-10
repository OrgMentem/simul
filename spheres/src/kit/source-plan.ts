import type { Ref } from "./source-git";
import type { Change, Skill } from "./source-files";

export type Health = { kind: "unreachable" | "archived" | "ref-moved" | "renamed"; message: string };

export interface SourceDraft {
	id: string;
	bundle: string;
	name: string;
	remote: string;
	ref: Ref;
	before?: string;
	commit: string;
	spheres: string[];
	skills: Skill[];
	files: Change[];
	unresolved: number;
	original?: string;
	health?: Health;
	generation?: string;
	previousGeneration?: string;
	candidate?: string;
}
