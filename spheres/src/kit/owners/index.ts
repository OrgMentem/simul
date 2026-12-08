import * as path from "node:path";
import * as os from "node:os";
import * as fs from "node:fs";
import { randomUUID } from "node:crypto";
import { files } from "../../paths";
import { absolute, equal, exists, KitRefusal, plainPath, readText, real, refuse, stat, under } from "../engine/disk";
import { gitOwner } from "./git";
import { managed, plainEntry, sourceDestination, type ChezmoiConfig } from "./chezmoi";
import { stowBinding, type StowConfig } from "./stow";

export interface Scope { target: string; source: string; exact: boolean }
export type Enrollment = Scope & ({ kind: "plain"; config?: ChezmoiConfig } | { kind: "chezmoi"; config: ChezmoiConfig }
	| { kind: "stow"; config: StowConfig } | { kind: "git"; root: string });
export type Owner = { kind: "kit" | "shelf" | "learned" | "policy" | "plain"; base: string; physical: string; checkConfig?: ChezmoiConfig }
	| { kind: "git"; base: string; physical: string; git: string; checkConfig?: ChezmoiConfig }
	| { kind: "chezmoi"; base: string; physical: string; enrollment: Enrollment & { kind: "chezmoi" } }
	| { kind: "stow"; base: string; physical: string; enrollment: Enrollment & { kind: "stow" } };
export interface LocalState { config: string; policy: string; kit: string; shelf: string; learned: string; global: string; dir: string; consent: string; host: string }
export class ConsentRequired extends KitRefusal {
	constructor(readonly file: string, readonly folder?: string) {
		super(`No local consent to change ${file}`, ["Grant consent to the exact item folder", "Open in editor"]);
	}
}
interface Anchor { path: string; dev: string; ino: string }
interface Grant { enrollment: Enrollment; anchors: Anchor[]; receipt?: string }
interface ConsentReceipt { target: string; before?: Grant }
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

export function localState(profile: string): LocalState {
	const f = files(), config = real(path.dirname(f.spheresFile)), base = real(path.dirname(f.focus));
	const kit = path.join(config, "kit");
	const host = os.hostname();
	// Follow directory aliases, but keep the file's own symlink for owner checks.
	return { config, policy: path.join(config, path.basename(f.spheresFile)), kit, shelf: exists(path.join(kit, "shelf")) ? path.join(kit, "shelf") : path.join(config, "shelf"),
		learned: path.join(real(profile), "managed-skills"), global: real(profile), dir: path.join(base, "kit-journal"), consent: path.join(base, "kit-consent.json"), host };
}
function anchor(file: string): Anchor {
	const info = stat(file);
	if (!info) refuse(`Cannot enroll a missing path: ${file}`);
	return { path: file, dev: String(info.dev), ino: String(info.ino) };
}
function consent(ctx: LocalState): Consent {
	if (!exists(ctx.consent)) return { version: 1, host: ctx.host, grants: [] };
	const info = stat(ctx.consent)!;
	if (Number(info.mode & 0o077n) || Number(info.uid) !== process.getuid!()) refuse(`Consent is not private on this host: ${ctx.consent}`);
	const value: Consent = JSON.parse(readText(ctx.consent));
	if (value.version !== 1 || value.host !== ctx.host || !Array.isArray(value.grants)) refuse(`Consent is not for this host: ${ctx.consent}`);
	return value;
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

function unmanaged(config: ChezmoiConfig, file: string) {
	if (exists(sourceDestination(config, file)) || Object.keys(managed(config, file)).length)
		refuse(`chezmoi owns an entry at ${file}`, "Enroll the chezmoi adapter", "Open source");
}

export function undoConsent(ctx: LocalState, receipt: string, save: (file: string, value: unknown) => void) {
	if (!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(receipt)) refuse("Expected a consent receipt from this host");
	const state = consent(ctx);
	const restored = state.undone?.[receipt];
	if (restored) return { target: restored, undone: true };
	const index = state.grants.findIndex(grant => grant.receipt === receipt);
	if (index < 0) refuse("This consent grant changed. Kit did not remove the current grant.");
	const { target, before } = state.receipts?.[receipt] ?? JSON.parse(readText(path.join(ctx.dir, `consent-${receipt}.json`))) as ConsentReceipt;
	if (state.grants[index].enrollment.target !== target) refuse("This consent receipt does not match its grant");
	state.grants.splice(index, 1, ...(before ? [before] : []));
	const undone = state.undone ??= {};
	undone[receipt] = target;
	save(ctx.consent, state);
	return { target, undone: true };
}

export function changeConsent(ctx: LocalState, value: Record<string, unknown>, revoke: boolean, save: (file: string, value: unknown) => void) {
	const requested = absolute(value.target);
	const target = policyTarget(ctx, requested);
	const state = consent(ctx);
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
	if (target === "/" || target === real(os.homedir()) || under(ctx.dir, target) || under(target, ctx.dir)) refuse(`Enroll the exact item folder, not ${target}`);
	const kind = value.kind ?? "plain", exact = value.exact === true;
	const source = absolute(value.source ?? target);
	if (target === ctx.policy && (!exact || kind === "plain")) refuse(`Enroll the exact policy source and a deployment adapter for ${target}`, "Open in editor");
	const anchors = [anchor(real(path.dirname(target))), anchor(real(path.dirname(source)))];
	if (!exact) anchors.push(anchor(real(target)));
	let enrollment: Enrollment;
	if (kind === "plain") {
		plainPath(target);
		if (exact || source !== target || !stat(target)?.isDirectory()) refuse("Plain consent applies to a real item folder");
		const config = value.config === undefined ? undefined : chezConfig(value.config, target, anchors);
		if (config) unmanaged(config, target);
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
	const result = { target, source, kind: enrollment.kind, exact, receipt };
	if (operation) (state.receipts ??= {})[receipt] = { target, before, request: value, result };
	else save(path.join(ctx.dir, `consent-${receipt}.json`), { target, before } satisfies ConsentReceipt);
	state.grants.push({ enrollment, anchors, receipt });
	save(ctx.consent, state);
	return result;
}

export function authorize(ctx: LocalState, file: string, use: "item" | "policy" | "learned" | "create" | "projects-folder" = "item"): Owner {
	if (use === "policy") file = policyTarget(ctx, file);
	if (under(file, ctx.dir) || file === ctx.consent || file === `${ctx.policy}.lock` || file.split(path.sep).some(p => [".git", "node_modules", ".tern-plugins"].includes(p)))
		refuse(`Kit cannot write this managed path: ${file}`, "Open source");
	if (use === "projects-folder" && (under(file, ctx.config) || under(file, ctx.global) || under(file, path.dirname(ctx.dir))))
		refuse(`Choose a projects folder outside the tool's files: ${file}`);
	if (use === "policy" && file !== ctx.policy) refuse(`Not the configured policy: ${file}`);
	if (use === "learned" && (!under(file, ctx.learned) || file === ctx.learned)) refuse(`Not a learned item: ${file}`);
	const matching = consent(ctx).grants.filter(({ enrollment }) => enrollment.exact
		? (use === "policy" ? policyTarget(ctx, enrollment.target) : enrollment.target) === file : under(file, enrollment.target))
		.sort((a, b) => Number(b.enrollment.exact) - Number(a.enrollment.exact) || b.enrollment.target.length - a.enrollment.target.length);
	if (use === "policy" && matching[0]?.enrollment.exact && matching[1]?.enrollment.exact)
		refuse(`The policy has more than one owner enrollment: ${file}`, "Enroll the owner again");
	const grant = matching[0], enrolled = grant?.enrollment;
	if (use === "policy" && enrolled?.exact && grant!.anchors[0]?.path !== ctx.config)
		refuse(`The enrolled policy directory changed: ${file}`, "Enroll the owner again");
	if (grant && !grant.anchors.every(a => exists(a.path) && equal(anchor(a.path), a))) refuse(`An enrolled path changed identity: ${enrolled!.target}`, "Enroll the owner again");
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
		const raw = exists(physical) ? JSON.parse(readText(physical)) : null;
		if (raw?.owner !== "tools" && (raw !== null || physical !== file) ||
			(physical !== path.join(ctx.config, "spheres.json") && physical !== path.join(real(ctx.kit), "spheres.json")))
			refuse(`The spheres file needs exact owner enrollment: ${file}`, "Open in editor", "Enroll source, target and adapter");
		return { kind: "policy", base: ctx.config, physical };
	}
	plainPath(file);
	// A reviewed directory creation grants no permission to edit its files.
	// Existing owner enrollment still governs this path.
	if (use === "projects-folder" && !enrolled) return { kind: "plain", base: file, physical: file };
	if (use === "learned") return { kind: "learned", base: ctx.learned, physical: file };
	if (under(file, ctx.shelf)) return { kind: "shelf", base: ctx.shelf, physical: file };
	if (under(file, path.join(ctx.kit, "bundles")) && stat(ctx.kit)?.isDirectory()) return { kind: "kit", base: ctx.kit, physical: file };
	if (enrolled?.kind !== "plain") throw new ConsentRequired(file);
	// An installed but unenrolled source can contain executable ignore rules. Do not query it implicitly.
	const home = real(os.homedir()), data = process.env.XDG_DATA_HOME || path.join(home, ".local", "share");
	if (enrolled.config) unmanaged(enrolled.config, file);
	else if (under(file, home) && exists(path.join(data, "chezmoi")))
		refuse(`An unenrolled chezmoi source may own ${file}`, "Grant plain consent with the trusted chezmoi config for an ownership check", "Enroll the chezmoi adapter");
	const git = gitOwner(file);
	const base = enrolled.target, checkConfig = enrolled.config;
	return git ? { kind: "git", git, base, physical: file, checkConfig } : { kind: "plain", base, physical: file, checkConfig };
}
