import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { discoveryEnv } from "./discovery-isolation.ts";
import { kitLocation } from "./scan.ts";

const PACKAGE = "@oh-my-pi/pi-coding-agent";
const VERSION = /^omp\/(\d+\.\d+\.\d+(?:-[\w.-]+)?)(?:\s|$)/;

export function installedOmpVersion(home: string): string | undefined {
	const omp = Bun.which("omp", { PATH: process.env.PATH });
	if (!omp) return;
	const result = Bun.spawnSync([omp, "--version"], { cwd: home, env: discoveryEnv(home), timeout: 2500, maxBuffer: 4096, stdin: "ignore", stderr: "ignore" });
	return result.success ? VERSION.exec(result.stdout.toString())?.[1] : undefined;
}

function sdkRoot(home: string): string {
	return path.join(kitLocation(home).stateDir, "kit-sdk");
}

export function matchingSdk(home: string, version: string, sdkDir?: string): string | undefined {
	const dir = sdkDir ?? path.join(sdkRoot(home), version);
	try {
		const manifest = JSON.parse(fs.readFileSync(path.join(dir, "node_modules", PACKAGE, "package.json"), "utf8"));
		if (manifest.name === PACKAGE && manifest.version === version) return dir;
	} catch { /* Offline or not installed. Do not substitute a different version. */ }
}

export interface KitSdkState {
	status: "omp_unavailable" | "ready" | "mismatch" | "missing";
	installedVersion: string | null;
	cachedVersions: string[];
}

// The 19.4.8 cold dependency tree is 116 MB with gzip, before local cache reuse.
export const KIT_SDK_DOWNLOAD_MB = 120;

export function kitSdkState(home: string): KitSdkState {
	const installedVersion = installedOmpVersion(home) ?? null;
	let versions: string[];
	try { versions = fs.readdirSync(sdkRoot(home)); }
	catch { versions = []; }
	const cachedVersions = versions.filter(version => /^\d+\.\d+\.\d+(?:-[\w.-]+)?$/.test(version) && matchingSdk(home, version)).sort();
	const status = installedVersion === null ? "omp_unavailable" : cachedVersions.includes(installedVersion) ? "ready"
		: cachedVersions.length ? "mismatch" : "missing";
	return { status, installedVersion, cachedVersions };
}

/** Manual installs can retry after a failed automatic attempt. */
export function installKitSdk(home = os.homedir(), expectedVersion?: string): boolean {
	const version = installedOmpVersion(home);
	if (!version) { console.error("Kit: cannot read the installed omp version"); return false; }
	if (expectedVersion !== undefined && version !== expectedVersion) {
		console.error(`Kit: omp changed from ${expectedVersion} to ${version}; open Kit again to check the new version`);
		return false;
	}
	return cacheSdkVersion(home, version);
}

function cacheSdkVersion(home: string, version: string): boolean {
	if (matchingSdk(home, version)) return true;
	const root = sdkRoot(home);
	fs.mkdirSync(root, { recursive: true, mode: 0o700 });
	const stage = fs.mkdtempSync(path.join(root, ".install-"));
	try {
		fs.writeFileSync(path.join(stage, "package.json"), '{"private":true}\n', { mode: 0o600 });
		const env = { ...discoveryEnv(stage), BUN_INSTALL_CACHE_DIR: path.join(stage, ".cache"), BUN_CONFIG_POLICY: path.join(stage, "bunfig.toml") };
		// A fresh SDK install fetches about 120 MB without using the host's Bun cache.
		const result = Bun.spawnSync([process.execPath, "add", "--exact", "--ignore-scripts", "--no-progress", "--registry", "https://registry.npmjs.org", `${PACKAGE}@${version}`], {
			cwd: stage, env, timeout: 60_000, maxBuffer: 64 * 1024, stdin: "ignore", stderr: "pipe",
		});
		if (!result.success || !matchingSdk(home, version, stage)) {
			console.error(`Kit: the SDK for omp ${version} is unavailable. Discovery will show unchecked cells.`);
			return false;
		}
		fs.rmSync(path.join(stage, ".cache"), { recursive: true, force: true });
		try { fs.renameSync(stage, path.join(root, version)); }
		catch (error) { if (!matchingSdk(home, version)) throw error; }
		return true;
	} finally {
		fs.rmSync(stage, { recursive: true, force: true });
	}
}

function upgradeRecord(home: string, version: string): string {
	return path.join(sdkRoot(home), ".upgrades", version);
}

/** The host worker opts in with `install-sdk --after-upgrade`. Read commands never call this. */
export function updateKitSdkAfterUpgrade(home = os.homedir(), install = cacheSdkVersion): boolean {
	const { installedVersion: version, cachedVersions, status } = kitSdkState(home);
	if (!version) return false;
	if (status === "ready") return true;
	// First installs and downgrades need a manual request.
	if (!cachedVersions.length || cachedVersions.some(cached => Bun.semver.order(version, cached) <= 0)) return false;
	const record = upgradeRecord(home, version);
	fs.mkdirSync(path.dirname(record), { recursive: true, mode: 0o700 });
	try { fs.mkdirSync(record, { mode: 0o700 }); }
	catch (error) {
		if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
		return Boolean(matchingSdk(home, version));
	}
	let ready = false;
	try {
		ready = install(home, version);
		return ready;
	} finally {
		if (!ready) fs.writeFileSync(path.join(record, "failed"), "", { mode: 0o600 });
	}
}

export function kitSdkUnavailableReason(home: string, version: string): string {
	const record = upgradeRecord(home, version);
	if (fs.existsSync(path.join(record, "failed"))) return "automatic SDK update failed; run simul kit install-sdk to retry";
	if (fs.existsSync(record)) return "automatic SDK update already requested; run simul kit install-sdk to retry";
	return "matching SDK unavailable";
}
