import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { files } from "../paths";
import { isMap, type SpheresFile } from "../spheres-file";
import { KitRefusal } from "./engine/disk";

/**
 * The host that set up the Kit folder (`editors.simul.kit_owner`). Kit writes only there; every other
 * host, such as the devbox that omp-devbox-sync fills, shows the Kit read-only (PLAN slice 10).
 */
export interface KitOwner { id: string; name: string }

export class KitManagedElsewhere extends KitRefusal {
	readonly code = "managed-elsewhere";
	constructor(readonly host: string) { super(`This Kit is managed on ${host}`); }
}

/** The name people know this host by. SIMUL_KIT_TEST_HOST stands in for another host in tests. */
export function hostName() {
	return process.env.SIMUL_KIT_TEST_HOST || os.hostname().split(".")[0] || "this host";
}

/** A record Kit cannot read names no host, so no host may write. */
export function kitOwnerOf(file: SpheresFile): KitOwner | undefined {
	if (!file.present || !isMap(file.raw.editors) || !isMap(file.raw.editors.simul) || !("kit_owner" in file.raw.editors.simul)) return;
	const owner = file.raw.editors.simul.kit_owner;
	if (isMap(owner) && typeof owner.id === "string" && owner.id && typeof owner.name === "string" && owner.name) return { id: owner.id, name: owner.name };
	return { id: "", name: "another host" };
}

/**
 * The owner's name when another host owns this Kit. The host ID survives a renamed host; the name keeps
 * scratch homes on one machine (a second profile, the tests) one host.
 */
function kitManagedOn(file: SpheresFile, hostId: string | undefined): string | undefined {
	const owner = kitOwnerOf(file);
	if (!owner || (owner.id && owner.id === hostId) || owner.name.toLowerCase() === hostName().toLowerCase()) return;
	return owner.name;
}

/** The stored host ID is read, never created, so a scan or a refusal writes nothing. */
export function managedOn(file: SpheresFile, home: string): string | undefined {
	if (!kitOwnerOf(file)) return;
	let id: string | undefined;
	try { id = fs.readFileSync(path.join(path.dirname(files(process.env, home).focus), "kit-journal", ".host-id"), "utf8").trim() || undefined; }
	catch { /* A host without an ID has never written Kit, so it owns nothing. */ }
	return kitManagedOn(file, id);
}

export function refuseElsewhere(file: SpheresFile, home: string) {
	const host = managedOn(file, home);
	if (host !== undefined) throw new KitManagedElsewhere(host);
}
