import { ANY_PROJECT, type FileReason, type SpheresFile } from "./spheres-file.ts";

export type UnavailableReason = FileReason | "plan_failed" | "rollback_failed";
export type DegradedReason = "deny_skipped" | "rewrite_failed" | "needs_restart";
export type PolicyState =
	| { state: "unavailable"; reason: UnavailableReason }
	| { state: "degraded"; reason: DegradedReason }
	| { state: "applied" | "not_configured"; reason?: undefined };
/** A start-only item a touch closed after startup (plan.ts `restartItems`). */
export interface RestartItem { item: string; spheres: string[] }
export interface PolicyBridge extends Omit<PolicyState, "reason"> {
	version: 1;
	binding: string;
	cwd: string;
	reason?: UnavailableReason | DegradedReason;
	/** With reason `needs_restart`: the items a restart would close. Absent when the restart has another cause. */
	restart?: readonly RestartItem[];
	/** Run in the caller's startup after the roles are ready, or queue for the policy's startup handler. */
	afterRoles(job: () => Promise<void> | void): Promise<void> | undefined;
	modelAllowed(plain: string, routed?: string): boolean;
}
export const POLICY_BRIDGE = Symbol.for("simul-spheres.policy");
const unavailableOrder: readonly UnavailableReason[] = ["unreadable", "invalid_file", "wrong_version", "plan_failed", "rollback_failed"];
const degradedOrder: readonly DegradedReason[] = ["deny_skipped", "rewrite_failed", "needs_restart"];

export function policyState(file: SpheresFile, reasons: ReadonlySet<UnavailableReason | DegradedReason> = new Set()): PolicyState {
	const unavailable = unavailableOrder.find(r => reasons.has(r) || (!file.present && file.reason === r));
	if (unavailable) return { state: "unavailable", reason: unavailable };
	const degraded = degradedOrder.find(r => reasons.has(r));
	if (degraded) return { state: "degraded", reason: degraded };
	return { state: file.present ? "applied" : "not_configured" };
}

/** `projects`: the project entries in force (Explained.projectEntries). */
export function hasSkippedDeny(file: SpheresFile, deny: readonly string[], holding: readonly string[], projects: readonly string[] = []): boolean {
	return file.present && file.issues.some(issue =>
		issue.list !== undefined && (file.lists[issue.list]?.restricted || deny.includes(issue.list)) ||
		issue.sphere !== undefined && holding.includes(issue.sphere) ||
		issue.project !== undefined && (issue.project === ANY_PROJECT || projects.includes(issue.project)),
	);
}
