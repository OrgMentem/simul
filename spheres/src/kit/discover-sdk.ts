import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { discoveryEnv } from "./discovery-isolation.ts";
import { kitLocation } from "./scan.ts";

const PACKAGE = "@oh-my-pi/pi-coding-agent";
const VERSION = /^omp\/(\d+\.\d+\.\d+(?:-[\w.-]+)?)(?:\s|$)/;

export function installedOmpVersion(home: string): string | undefined {
	const omp = Bun.which("omp");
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

export function kitSdkState(home: string) {
	const installedVersion = installedOmpVersion(home) ?? null;
	let versions: string[];
	try { versions = fs.readdirSync(sdkRoot(home)); }
	catch { versions = []; }
	const cachedVersions = versions.filter(version => /^\d+\.\d+\.\d+(?:-[\w.-]+)?$/.test(version) && matchingSdk(home, version)).sort();
	const status = installedVersion === null ? "omp_unavailable" : cachedVersions.includes(installedVersion) ? "ready"
		: cachedVersions.length ? "mismatch" : "missing";
	return { status, installedVersion, cachedVersions };
}

/** Explicit install action only. `scan` and `discover` never fetch a dependency. */
export function installKitSdk(home = os.homedir()): boolean {
	const version = installedOmpVersion(home);
	if (!version) { console.error("Kit: cannot read the installed omp version"); return false; }
	if (matchingSdk(home, version)) return true;
	const root = sdkRoot(home);
	fs.mkdirSync(root, { recursive: true, mode: 0o700 });
	const stage = fs.mkdtempSync(path.join(root, ".install-"));
	try {
		fs.writeFileSync(path.join(stage, "package.json"), '{"private":true}\n', { mode: 0o600 });
		const env = { ...discoveryEnv(stage), BUN_INSTALL_CACHE_DIR: path.join(stage, ".cache") };
		const result = Bun.spawnSync([process.execPath, "add", "--exact", "--ignore-scripts", "--no-progress", "--registry", "https://registry.npmjs.org", `${PACKAGE}@${version}`], {
			cwd: stage, env, timeout: 20_000, maxBuffer: 64 * 1024, stdin: "ignore", stdout: "ignore", stderr: "pipe",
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
