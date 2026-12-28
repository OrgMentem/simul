export const KIT_VERSION = 1;

export type KitKind = "skill" | "command" | "agent" | "rule" | "mcp" | "extension";
export type KitOwner = {
	kind: "kit" | "consented" | "chezmoi" | "stow" | "git" | "package" | "skills-cli" | "unmanaged" | "unknown";
	/** The item itself is a link into another repository, not a file under a linked parent. */
	link?: string;
	root: string;
	/** Whether this owner has a write route. The write engine still checks local enrollment and identity. */
	writable: boolean;
	reason?: string;
	source?: string;
};

export interface KitItem {
	kind: KitKind;
	/** The name in the source, before omp namespaces a collision. */
	name: string;
	path: string;
	bundle: string | null;
	description?: string;
	tokens?: number;
	descriptionTokens?: number;
	hidden?: boolean;
	/** Explicitly disabled in the source file. */
	disabled?: boolean;
	/** The user's own omp settings, or `disabledServers` in the user's mcp.json, switch it off in every project. */
	switchedOff?: true;
	/** Front matter that omp can reject: discovery names it when omp does not load the item. */
	skip?: "no-description" | "name-separator";
	/** Only in the devbox record (devbox-unavailable.ts): the file omp loads has no such server. Read-only. */
	unavailable?: string;
	owner?: KitOwner;
}

export interface KitBundle {
	path: string;
	/** The path that the bundle had before Move to Kit. The spheres file still uses it. */
	movedFrom?: string;
	/** Other paths in the spheres file that lead to the bundle, such as a link. */
	names?: string[];
	kind: "sphere" | "global" | "learned" | "external" | "package" | "shelf" | "spheres";
	spheres: string[];
	/** Project entries that name this bundle directly, not projects that inherit it from a sphere. */
	projects?: string[];
	/** The path itself is an existing directory, not a link. Required to add a project attachment. */
	plainDirectory?: boolean;
	owner: KitOwner;
	ownSphere?: string;
	managedSource?: true;
	adoptable?: boolean;
	/** Why Move to Kit has nothing to move here: no Kit items, or only links (into `target`, when one folder holds them). */
	adoptBlock?: { why: "empty" | "links"; target?: string };
	localShelf?: true;
	/** A consent grant covers this bundle, whatever owner the scan found. */
	consent?: true;
}

export type KitCell = KitItem & {
	state: "open" | "closed" | "unknown";
	loadedAs?: string;
	reason?: string;
	/** omp skipped the file for a cause in the file or its folder (`discover.ts` SKIPPED), not for a list or a setting. */
	cause?: "no-description" | "name-separator" | "git-ignored";
	list?: string;
	policyClose?: { reason: "deny" | "restricted"; member: string };
	/** The path at which omp saw a symlinked item. */
	loadedFrom?: string;
};

export interface KitNotice {
	path?: string;
	message: string;
	ownerCheckFailed?: true;
	kind?: string;
	bundle?: string;
	sphere?: string | null;
	urgency?: "info" | "review" | "warning";
	action?: { verb: string; label: string; request: Record<string, unknown> };
	line?: number;
	category?: string;
	skill?: string;
	name?: string;
	startTokens?: number;
	startBudget?: number;
	estimateOnly?: boolean;
	/** A high context cost: the heaviest items that put the sphere over its budget. */
	heavy?: { kind: string; name: string; path: string; tokens: number }[];
	project?: string;
	dependency?: string;
	packageVersion?: string;
	skills?: { name: string; path: string }[];
	existingBundle?: string;
	existingSource?: string;
}
