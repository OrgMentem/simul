import * as path from "node:path";
import * as os from "node:os";
import * as fs from "node:fs";
import { randomUUID } from "node:crypto";
import { activePolicyFile, files, policyAddress } from "../../paths";
import { absolute, equal, exists, KitRefusal, nodeId, plainPath, readText, real, refuse, sameNode, stat, under } from "../engine/disk";
import { kitFolderOf, readSpheresFile, type Raw } from "../../spheres-file";
import { parseKitJson } from "../engine/fields";
import { checkMoveFence, entries, hostId } from "../journal";
import { sameInode } from "../engine/folder-steps";
import { gitOwner } from "./git";
import { assertUnmanaged, plainEntry, sourceDestination, type ChezmoiConfig } from "./chezmoi";
import { stowBinding, type StowConfig } from "./stow";
import { checkHostOwners, type HostOwnerCheck } from "../scan-owners";
import { checkSkillInstaller } from "../source-import";

export interface Scope { target: string; source: string; exact: boolean }
export type Enrollment = Scope & ({ kind: "plain"; config?: ChezmoiConfig } | { kind: "chezmoi"; config: ChezmoiConfig }
	| { kind: "stow"; config: StowConfig } | { kind: "git"; root: string });
export type Owner = { kind: "kit" | "shelf" | "learned" | "policy" | "plain"; base: string; physical: string; checkConfig?: ChezmoiConfig }
	| { kind: "git"; base: string; physical: string; git: string; checkConfig?: ChezmoiConfig }
	| { kind: "chezmoi"; base: string; physical: string; enrollment: Enrollment & { kind: "chezmoi" } }
	| { kind: "stow"; base: string; physical: string; enrollment: Enrollment & { kind: "stow" } };
export interface LocalState { config: string; policy: string; kit: string; shelf: string; learned: string; global: string; dir: string; consent: string; host: string; kitNeedsConsent?: boolean }
/** `folder`: the folder to ask about; `folders`: every folder one draft needs, asked together (the first is `folder`). */
export class ConsentRequired extends KitRefusal {
	constructor(readonly file: string, readonly folder?: string, readonly folders: string[] = folder ? [folder] : []) {
		super(`No local consent to change ${file}`, ["Grant consent to the exact item folder", "Open in editor"]);
	}
}
interface Anchor { path: string; dev: string; ino: string; birth?: string }
interface Grant { enrollment: Enrollment; anchors: Anchor[]; receipt?: string }
/** `created`: the grant made its empty folder (a sphere's first own bundle); `with`: the other folders of the same Allow. */
interface ConsentReceipt { target: string; before?: Grant; created?: true; with?: { target: string; before?: Grant; created?: true }[] }
interface ConsentOutcome extends ConsentReceipt {
	request: Record<string, unknown>;
	result: { target: string; source: string; kind: Enrollment["kind"]; exact: boolean; receipt: string };
}
interface Consent { version: 1; host: string; grants: Grant[]; receipts?: Record<string, ConsentOutcome>; undone?: Record<string, string> }

function policyTarget(ctx: LocalState, file: string) {
	// Resolve the configured directory alias, not the deployed file's own link.
	return file !== ctx.policy && path.basename(file) === path.basename(ctx.policy) && real(path.dirname(file)) === ctx.config
		? ctx.policy : file;
}

export function localState(profile: string, policy?: string, homePath = os.homedir()): LocalState {
	const f = files(process.env, homePath), base = real(path.dirname(f.focus));
	const selected = policy ? activePolicyFile(path.resolve(policy), process.env, homePath) : f.spheresFile;
	const location = policyAddress(selected, process.env, homePath), config = real(path.dirname(location));
	const target = path.join(config, path.basename(location));
	const home = real(homePath), declared = kitFolderOf(readSpheresFile(target, home), home);
	const kit = declared ? real(declared.path) : path.join(config, "kit");
	const dir = path.join(base, "kit-journal"), consentFile = path.join(base, "kit-consent.json");
	let host: string | undefined;
	const ctx: LocalState = { config, policy: target, kit, shelf: declared || exists(path.join(kit, "shelf")) ? path.join(kit, "shelf") : path.join(config, "shelf"),
		learned: path.join(real(profile), "managed-skills"), global: real(profile), dir, consent: consentFile,
		// Read or store the ID only when a journal or consent needs it, so a scan on a new install writes nothing.
		get host() { return host ??= hostId(dir, consentFile); } };
	if (declared) {
		ctx.kitNeedsConsent = true;
		for (const j of entries(ctx, "setup-folder")) {
			if (j.plan.op !== "setup-folder" || j.phase !== "done" || j.plan.kitFolder?.path !== kit) continue;
			const created = j.plan.steps.find(step => step.type === "mkdir" && step.path === kit);
			const identity = j.plan.kitFolder.identity ?? (created?.type === "mkdir" ? created.created : undefined);
			if (identity && sameInode(kit, identity)) {
				ctx.kitNeedsConsent = false;
				break;
			}
		}
	}
	return ctx;
}
function anchor(file: string): Anchor {
	const info = stat(file);
	if (!info) refuse(`Cannot enroll a missing path: ${file}`);
	return { path: file, dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs) };
}
/** A new grant replaces consent saved for another host. Kit never honours that consent. */
function consent(ctx: LocalState, replaceForeign = false): Consent {
	// A new consent file takes the host ID when it is saved.
	if (!exists(ctx.consent)) return { version: 1, host: "", grants: [] };
	const info = stat(ctx.consent)!;
	if (Number(info.mode & 0o077n) || Number(info.uid) !== process.getuid!()) refuse(`Consent is not private on this host: ${ctx.consent}`);
	const value: Consent = JSON.parse(readText(ctx.consent));
	if (value.version !== 1 || !Array.isArray(value.grants)) refuse(`Consent is not for this host: ${ctx.consent}`);
	if (value.host === ctx.host) return value;
	if (replaceForeign) return { version: 1, host: "", grants: [] };
	refuse(`Consent is not for this host: ${ctx.consent}`);
}

function grantFor(grants: Grant[], file: string) {
	let best: Grant | undefined;
	for (const grant of grants) {
		const { target, exact } = grant.enrollment;
		if (exact ? file === target : under(file, target)) {
			if (!best || (exact && !best.enrollment.exact) || (exact === best.enrollment.exact && target.length > best.enrollment.target.length))
				best = grant;
		}
	}
	return best;
}

function validGrant(grant: Grant) {
	return grant.anchors.length > 0 && grant.anchors.every(a => {
		const info = stat(a.path);
		return info && !info.isSymbolicLink() && sameNode(nodeId(info), a);
	});
}

/** Use the writer's scope and inode checks for the scan's writable labels. */
export function plainConsent(ctx: LocalState): (file: string) => string | undefined {
	const grants = consent(ctx).grants;
	const verified = new Map<Grant, boolean>();
	return file => {
		const grant = grantFor(grants, file);
		if (grant?.enrollment.kind !== "plain") return;
		let valid = verified.get(grant);
		if (valid === undefined) verified.set(grant, valid = validGrant(grant));
		if (valid) return grant.enrollment.target;
	};
}

export function assertKitPolicyConsent(ctx: LocalState, physical: string) {
	if (!ctx.kitNeedsConsent || physical !== path.join(ctx.kit, "spheres.json")) return;
	const grant = grantFor(consent(ctx).grants, ctx.kit);
	if (grant?.enrollment.kind !== "plain" || grant.enrollment.target !== ctx.kit || !validGrant(grant)) throw new ConsentRequired(physical, ctx.kit);
}

function chezConfig(value: unknown, target: string, anchors: Anchor[]) {
	const input = value as Partial<ChezmoiConfig> | undefined;
	const config: ChezmoiConfig = { binary: absolute(input?.binary ?? Bun.which("chezmoi")), source: absolute(input?.source), destination: absolute(input?.destination),
		config: absolute(input?.config), state: absolute(input?.state), cache: absolute(input?.cache) };
	for (const p of [config.source, config.destination, config.config, config.state, config.cache]) plainPath(p);
	if (!under(target, config.destination)) refuse("The enrollment is outside the chezmoi destination");
	anchors.push(anchor(config.source), anchor(config.destination), anchor(real(config.binary)));
	if (exists(config.config)) anchors.push(anchor(config.config));
	return config;
}

export function undoConsent(ctx: LocalState, receipt: string, save: (file: string, value: unknown) => void) {
	if (!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(receipt)) refuse("Expected a consent receipt from this host");
	const state = consent(ctx);
	const restored = state.undone?.[receipt];
	if (restored) return { target: restored, undone: true };
	const index = state.grants.findIndex(grant => grant.receipt === receipt);
	if (index < 0) refuse("This consent grant changed. Kit did not remove the current grant.");
	const record: ConsentReceipt = state.receipts?.[receipt] ?? JSON.parse(readText(path.join(ctx.dir, `consent-${receipt}.json`)));
	const { target } = record, rows = [record, ...record.with ?? []];
	if (state.grants[index].enrollment.target !== target) refuse("This consent receipt does not match its grant");
	if (rows.some(row => !state.grants.some(grant => grant.receipt === receipt && grant.enrollment.target === row.target)))
		refuse("This consent grant changed. Kit did not remove the current grant.");
	state.grants = state.grants.filter(grant => grant.receipt !== receipt);
	for (const { before } of rows) if (before) state.grants.push(before);
	const undone = state.undone ??= {};
	undone[receipt] = target;
	save(ctx.consent, state);
	// An empty folder the grant made goes with it; once it holds an item, it stays.
	for (const row of rows) if (row.created) try { fs.rmdirSync(row.target); } catch { /* not empty */ }
	return { target, undone: true };
}

/** A missing folder whose parent is a real folder: an Allow makes it empty, so that a sphere's first own item can
 * move in. Returns whether it made it. */
function makeFolder(target: string) {
	if (exists(target) || !stat(plainPath(path.dirname(target)))?.isDirectory()) return false;
	fs.mkdirSync(target);
	return true;
}

function itemFolder(ctx: LocalState, target: string) {
	if (target === "/" || target === real(os.homedir()) || under(ctx.dir, target) || under(target, ctx.dir)) refuse(`Enroll the exact item folder, not ${target}`);
}

export function changeConsent(ctx: LocalState, value: Record<string, unknown>, revoke: boolean, save: (file: string, value: unknown) => void) {
	const requested = absolute(value.target);
	const target = policyTarget(ctx, requested);
	// A grant may replace consent saved for another host. A revoke must not erase it.
	const state = consent(ctx, !revoke);
	state.host = ctx.host;
	const operation = value.operation;
	if (operation !== undefined) {
		if (typeof operation !== "string" || !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(operation) || revoke)
			refuse("Expected a consent operation ID");
		const recorded = state.receipts?.[operation];
		if (recorded) {
			if (!equal(recorded.request, value)) refuse("The consent operation ID has a different request");
			return recorded.result;
		}
	}
	const before = state.grants.find(g => policyTarget(ctx, g.enrollment.target) === target);
	state.grants = state.grants.filter(g => policyTarget(ctx, g.enrollment.target) !== target);
	if (revoke) { save(ctx.consent, state); return { target, revoked: true }; }
	itemFolder(ctx, target);
	const kind = value.kind ?? "plain", exact = value.exact === true;
	const source = absolute(value.source ?? target);
	if (target === ctx.policy && (!exact || kind === "plain")) refuse(`Enroll the exact policy source and a deployment adapter for ${target}`, "Open in editor");
	// `with`: the other plain folders the same draft needs. One Allow grants them all under one receipt.
	if (value.with !== undefined && (kind !== "plain" || !Array.isArray(value.with) || value.with.length > 8)) refuse("Allow only plain item folders together");
	const others = [...new Set((value.with as unknown[] | undefined ?? []).map(entry => absolute(entry)))].filter(folder => folder !== target);
	const created = kind === "plain" && !exact && source === target && makeFolder(target) || undefined;
	const anchors = [anchor(real(path.dirname(target))), anchor(real(path.dirname(source)))];
	if (!exact) anchors.push(anchor(real(target)));
	let enrollment: Enrollment;
	if (kind === "plain") {
		plainPath(target);
		if (exact || source !== target || !stat(target)?.isDirectory()) refuse("Plain consent applies to a real item folder");
		const config = value.config === undefined ? undefined : chezConfig(value.config, target, anchors);
		if (config) assertUnmanaged(config, target);
		enrollment = { kind, target, source, exact, config };
	} else if (kind === "chezmoi") {
		const config = chezConfig(value.config, target, anchors);
		if (!under(source, config.source)) refuse("The enrollment is outside the chezmoi source");
		if (exact && plainEntry(config, target).source !== source) refuse("The policy enrollment does not match the chezmoi source");
		if (!exact && sourceDestination(config, target) !== source) refuse("The enrollment does not match the chezmoi source folder");
		enrollment = { kind, target, source, exact, config };
	} else if (kind === "stow") {
		const input = value.config as Partial<StowConfig> | undefined;
		if (typeof input?.package !== "string" || !/^[a-zA-Z0-9][a-zA-Z0-9_.-]*$/.test(input.package)) refuse("Choose the Stow package");
		const directory = absolute(input.directory), root = absolute(input.target);
		const config: StowConfig = { binary: absolute(input.binary ?? Bun.which("stow")), directory,
			target: target === ctx.policy ? real(root) : root, package: input.package };
		if (stowBinding(config, target).physical !== source || (target === ctx.policy && (real(target) !== source || !stat(source)?.isFile())))
			refuse("The enrollment does not match the deployed Stow file");
		anchors.push(anchor(path.join(config.directory, config.package)), anchor(config.target));
		enrollment = { kind, target, source, exact, config };
	} else if (kind === "git") {
		const root = gitOwner(plainPath(source));
		if (target !== ctx.policy || !exact || !root || !stat(source)?.isFile() || source === target || real(target) !== source)
			refuse("Enroll the policy link and its exact source in the other Git repository", "Open in editor");
		anchors.push(anchor(root));
		enrollment = { kind, target, source, exact, root };
	} else refuse(`Unknown owner adapter: ${String(kind)}`);
	const receipt = operation ?? randomUUID();
	const also = others.map(folder => {
		itemFolder(ctx, folder);
		const prior = state.grants.find(grant => grant.enrollment.target === folder);
		state.grants = state.grants.filter(grant => grant.enrollment.target !== folder);
		const made = makeFolder(folder) || undefined;
		plainPath(folder);
		if (!stat(folder)?.isDirectory()) refuse("Plain consent applies to a real item folder");
		const parent = anchor(real(path.dirname(folder)));
		const grant: Grant = { enrollment: { kind: "plain", target: folder, source: folder, exact: false }, anchors: [parent, parent, anchor(real(folder))], receipt };
		return { row: { target: folder, before: prior, created: made }, grant };
	});
	const record: ConsentReceipt = { target, before, created, ...(also.length && { with: also.map(entry => entry.row) }) };
	const result = { target, source, kind: enrollment.kind, exact, receipt };
	if (operation) (state.receipts ??= {})[receipt] = { ...record, request: value, result };
	else save(path.join(ctx.dir, `consent-${receipt}.json`), record);
	state.grants.push({ enrollment, anchors, receipt }, ...also.map(entry => entry.grant));
	save(ctx.consent, state);
	return result;
}

/**
 * `ownerField`: the write changes only the owner record of the configured spheres file (`kit owner claim` and its
 * Undo). Its confirmation stands in for the Kit folder consent a linked clone's spheres file needs; the host has no
 * other way to get that consent, because only the managing host may grant it.
 */
export function authorize(ctx: LocalState, file: string, use: "item" | "link" | "policy" | "learned" | "create" | "projects-folder",
	checkHost: HostOwnerCheck | false, ownerField = false): Owner {
	if (use === "policy") file = policyTarget(ctx, file);
	if (under(file, ctx.dir) || file === ctx.consent || file === `${ctx.policy}.lock` || file.split(path.sep).some(p => [".git", "node_modules", ".tern-plugins"].includes(p.toLowerCase())))
		refuse(`Kit cannot write this managed path: ${file}`, "Open source");
	if (use === "projects-folder" && (under(file, ctx.config) || under(file, ctx.kit) || under(file, ctx.global) || under(file, path.dirname(ctx.dir))))
		refuse(`Choose a projects folder outside the tool's files: ${file}`);
	if (use === "policy" && file !== ctx.policy) refuse(`Not the configured policy: ${file}`);
	if (use === "learned" && (!under(file, ctx.learned) || file === ctx.learned)) refuse(`Not a learned item: ${file}`);
	const grants = consent(ctx).grants;
	let grant: Grant | undefined;
	if (use === "policy") {
		if (!ownerField) assertKitPolicyConsent(ctx, real(file));
		const exact = grants.filter(({ enrollment }) => enrollment.exact && policyTarget(ctx, enrollment.target) === file);
		if (exact.length > 1) refuse(`The policy has more than one owner enrollment: ${file}`, "Enroll the owner again");
		grant = exact[0] ?? grantFor(grants, file);
		if (grant?.enrollment.exact && grant.anchors[0]?.path !== ctx.config)
			refuse(`The enrolled policy directory changed: ${file}`, "Enroll the owner again");
	} else grant = grantFor(grants, file);
	const enrolled = grant?.enrollment;
	if (grant && !validGrant(grant)) refuse(`An enrolled path changed identity: ${enrolled!.target}`, "Enroll the owner again");
	// The link and its inverse change a directory entry, never its target.
	if (use === "link") {
		plainPath(path.dirname(file));
		if (enrolled && enrolled.kind !== "plain") refuse(`An enrolled owner handles this link: ${file}`, "Open source");
		checkSkillInstaller(file);
	}
	if (enrolled?.kind === "git") {
		const { source, root } = enrolled;
		if (use !== "policy" || !enrolled.exact || real(file) !== source || !stat(source)?.isFile() || gitOwner(plainPath(source)) !== root)
			refuse(`The enrolled Git policy link changed: ${file}`, "Enroll the owner again", "Open source");
		return { kind: "git", git: root, base: root, physical: source };
	}
	if (enrolled?.kind === "chezmoi" || enrolled?.kind === "stow") {
		if (use === "policy" && !enrolled.exact) refuse(`Deploying ${file} needs exact source and target enrollment`, "Enroll the owner", "Open in editor");
		const physical = enrolled.kind === "stow"
			? stowBinding(use === "policy" ? { ...enrolled.config, target: real(enrolled.config.target) } : enrolled.config, file).physical
			: enrolled.exact ? enrolled.source : sourceDestination(enrolled.config, file);
		if (enrolled.exact ? physical !== enrolled.source || (use === "policy" && enrolled.kind === "stow" && real(file) !== physical) : !under(physical, enrolled.source))
			refuse(`The owner source changed: ${file}`);
		return enrolled.kind === "chezmoi" ? { kind: enrolled.kind, enrollment: enrolled, base: enrolled.target, physical }
			: { kind: enrolled.kind, enrollment: enrolled, base: enrolled.target, physical };
	}
	if (use === "policy") {
		const physical = real(file);
		const raw = exists(physical) ? parseKitJson(readText(physical), "The spheres file is not valid JSON") as Raw : null;
		if (raw?.owner !== "tools" && (raw !== null || physical !== file) ||
			(physical !== path.join(ctx.config, "spheres.json") && physical !== path.join(real(ctx.kit), "spheres.json")))
			refuse(`The spheres file needs exact owner enrollment: ${file}`, "Open in editor", "Enroll source, target and adapter");
		return { kind: "policy", base: ctx.config, physical };
	}
	const builtin = use === "learned" ? { kind: "learned", base: ctx.learned } as const
		: under(file, path.join(ctx.config, "shelf")) ? { kind: "shelf", base: path.join(ctx.config, "shelf") } as const
		: !ctx.kitNeedsConsent && under(file, ctx.shelf) ? { kind: "shelf", base: ctx.shelf } as const
		: !ctx.kitNeedsConsent && under(file, path.join(ctx.kit, "bundles")) && stat(ctx.kit)?.isDirectory()
			? { kind: "kit", base: ctx.kit } as const : undefined;
	// An item behind a link is written where its bytes are, with consent for that folder.
	// The host check allows only a deployed chezmoi link into a shared folder of its source.
	const physical = use === "link" ? file : real(file);
	const linked = !builtin && physical !== file && use === "item" && checkHost !== false && under(physical, real(os.homedir()));
	if (!linked && use !== "link") plainPath(file);
	else if (under(physical, ctx.dir) || physical.split(path.sep).some(p => [".git", "node_modules", ".tern-plugins"].includes(p.toLowerCase())))
		refuse(`Kit cannot write this managed path: ${physical}`, "Open source");
	if (builtin) {
		if (checkHost) checkHost([file]);
		return { ...builtin, physical: file };
	}
	const held = linked ? grantFor(grants, physical) : grant;
	if (linked && held && !validGrant(held)) refuse(`An enrolled path changed identity: ${held.enrollment.target}`, "Enroll the owner again");
	const consented = held?.enrollment;
	// A directory effect grants no consent to edit that directory's files.
	if (consented?.kind !== "plain" && use !== "projects-folder") {
		// Ask for a folder only when the link itself may be written through.
		if (linked) checkHostOwners(os.homedir(), [physical], [file]);
		throw new ConsentRequired(use === "link" ? path.dirname(file) : file);
	}
	const checkConfig = consented?.kind === "plain" ? consented.config : undefined;
	if (checkConfig) {
		assertUnmanaged(checkConfig, physical);
		// A trusted config checks destinations. It cannot show that a file in its own source is safe to change.
		if (under(physical, real(checkConfig.source))) refuse(`Kit cannot change a file in the chezmoi source: ${physical}`, "Open source");
	}
	if (linked && checkHost) checkHost([physical], [file]);
	else if (!checkConfig && checkHost) checkHost([file]);
	const git = gitOwner(physical);
	const base = consented?.target ?? file;
	return git ? { kind: "git", git, base, physical, checkConfig } : { kind: "plain", base, physical, checkConfig };
}

if (import.meta.main) {
	try {
		const [file, physical] = process.argv.slice(2);
		const ctx = localState(physical, file);
		checkMoveFence(ctx.dir);
		assertKitPolicyConsent(ctx, physical);
	} catch (error) {
		console.error(error instanceof Error ? error.message : String(error));
		process.exitCode = 1;
	}
}
