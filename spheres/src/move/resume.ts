import * as path from "node:path";
import { readText } from "../kit/engine/disk";
import { files } from "../paths.ts";
import { spheresFileFrom } from "../spheres-file.ts";
import type { Journal } from "./apply.ts";
import { dirIdentity, home, lstat, sameIdentity } from "./common.ts";

type ResumeReason = { id: string; why: string; action?: "recover" };
export type Resume = { state: "allowed" } | { state: "blocked"; reasons: ResumeReason[] };

/** Read the receipts under the move lock. A permission is a reply, never a saved receipt. */
export function resumePermission(file: string, journal: Journal | null, live: boolean, unsealed = false): Resume {
	const reasons: ResumeReason[] = [];
	if (live) reasons.push({ id: "move", why: "A move is still running" });
	else if (unsealed || journal?.outcome === "pending" || journal?.outcome === "unknown")
		reasons.push({ id: "move", why: "The move has no confirmed outcome" });

	const bridge = journal?.kit_bridge, rollback = bridge && (!bridge.done || bridge.relayBlocked);
	const conflict = rollback && journal?.outcome === "refused" && bridge.relayBlocked?.startsWith("link:/")
		&& journal.failed.some(row => row.id === bridge.relayBlocked);
	if (rollback && !conflict) reasons.push({ id: "rollback", why: "The Kit links still need a check" });
	if (journal) for (const id of journal.steps) {
		if (id === "spheres" && journal.outcome === "success" && !journal.done.includes(id)) {
			reasons.push({ id, why: journal.failed.find(row => row.id === id)?.why ?? "The spheres file still needs a check" });
		} else if (id.startsWith("release:")) {
			const provider = id.slice(8);
			const last = journal.provider_calls?.findLast(call => call.phase === "release" && call.provider === provider);
			if (last?.result?.status !== "released" || !journal.done.includes(id))
				reasons.push({ id, why: last?.result?.why ?? `No confirmed release from ${provider}` });
		}
	}

	const configured = files(), fence = path.join(path.dirname(configured.focus), "kit-journal", ".folder-move");
	let fenceWhy: string | undefined, action: ResumeReason["action"];
	try {
		const saved = JSON.parse(readText(fence)), policy = saved?.policy;
		if (saved?.file === file && !conflict) action = "recover";
		// Only this move's known conflict may retain a fence while old-path panes start.
		if (!conflict || saved?.file !== file || !journal.from || !journal.to || policy?.configured !== configured.spheresFile
			|| policy.from !== journal.from || policy.to !== journal.to || !policy.source || !spheresFileFrom(policy.before, home()).present
			|| (journal.intent && !sameIdentity(journal.intent.source, policy.source))
			|| !sameIdentity(dirIdentity(journal.from), policy.source) || lstat(journal.to) || (journal.marker && lstat(journal.marker)))
			fenceWhy = "Check the folder move that holds the Kit policy";
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code !== "ENOENT") fenceWhy = `Cannot read the Kit move fence: ${fence}`;
		else if (rollback) fenceWhy = "The Kit move fence is missing";
	}
	if (fenceWhy) reasons.push({ id: "fence", why: fenceWhy, action });
	return reasons.length ? { state: "blocked", reasons } : { state: "allowed" };
}
