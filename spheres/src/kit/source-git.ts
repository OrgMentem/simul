import * as fs from "node:fs";
import * as path from "node:path";
import * as os from "node:os";
import { spawnSync, type SpawnSyncReturns } from "node:child_process";
import { createHash } from "node:crypto";
import { fileURLToPath } from "node:url";
import { isUnder } from "../paths";
import { real, refuse } from "./engine/disk";

export type Ref = { kind: "branch" | "tag" | "commit"; name: string };
export type SourceTrack = Ref | string | { kind: "prefer-tag"; name: string };
export const OID = /^[0-9a-f]{40}$/;
const MB = 1024 * 1024;
const FETCH_BYTES = 128 * MB;
const FETCH_METADATA_BYTES = 64 * 1024;
export const TREE_BYTES = 24 * MB;
const NAME = /^[A-Za-z0-9_.-]+$/;

export function parseSource(input: unknown) {
	if (typeof input !== "string" || input.length > 2048) refuse("Enter an owner/repo, Git URL, or skills.sh page");
	let [address, wanted] = input.trim().split("#", 2);
	let selected: string | undefined;
	let prefix: string | undefined;
	if (/^[\w.-]+\/[\w.-]+$/.test(address)) address = `https://github.com/${address.replace(/\.git$/, "")}.git`;
	const scp = /^([\w-]+)@([\w.-]+):([\w./-]+)$/.exec(address);
	if (scp) address = `ssh://${scp[1]}@${scp[2]}/${scp[3]}`;
	let url: URL;
	try { url = new URL(address); } catch { refuse("Enter an owner/repo, Git URL, or skills.sh page"); }
	const tree = url.origin === "https://github.com" && !url.username && !url.password && !url.search &&
		/^\/([\w.-]+)\/([\w.-]+)\/tree\/([\w.+-]+)\/((?:\.?[\w-][\w.-]*\/)*\.?[\w-][\w.-]*)\/?$/.exec(url.pathname);
	if (tree) {
		wanted ??= tree[3];
		prefix = tree[4];
		url = new URL(`https://github.com/${tree[1]}/${tree[2].replace(/\.git$/, "")}.git`);
	}
	if (url.origin === "https://skills.sh" && !url.username && !url.password && !url.search) {
		const [, owner, repo, skill, tail] = url.pathname.split("/");
		if (!owner || !repo || !skill || tail || ![owner, repo, skill].every(part => NAME.test(part) && part !== "." && part !== ".."))
			refuse("Enter a skills.sh page that names one skill");
		selected = skill;
		url = new URL(`https://github.com/${owner}/${repo.replace(/\.git$/, "")}.git`);
	}
	if (!['https:', 'http:', 'ssh:'].includes(url.protocol) || !url.hostname || url.password || url.search ||
		(url.username && (url.protocol !== "ssh:" || !/^\w[\w-]*$/.test(url.username))) ||
		!/^\/(?:[\w.@+-]+\/)*[\w.@+-]+\/?$/.test(url.pathname)) refuse("Use a Git URL without credentials or query parameters");
	const name = path.posix.basename(url.pathname).replace(/\.git$/, "");
	if (!name || name === "." || name === "..") refuse("The Git source needs a repository name");
	if (wanted === "") wanted = undefined;
	return { name, remote: url.href, selected, wanted, prefix };
}

function environment(home = "/var/empty"): NodeJS.ProcessEnv {
	return {
		HOME: home, XDG_CONFIG_HOME: "/var/empty", PATH: "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
		LANG: "C", GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_SYSTEM: "/dev/null", GIT_CONFIG_GLOBAL: "/dev/null",
		GIT_TERMINAL_PROMPT: "0", GIT_ASKPASS: "/usr/bin/false", SSH_ASKPASS: "/usr/bin/false", GIT_NO_REPLACE_OBJECTS: "1",
		GCM_INTERACTIVE: "never",
		GIT_LFS_SKIP_SMUDGE: "1", GIT_SSH_COMMAND: "ssh -F /dev/null -o BatchMode=yes -o IdentityAgent=none -o IdentitiesOnly=yes -o IdentityFile=none -o StrictHostKeyChecking=yes",
	};
}

function configEntries(args: string[], env: NodeJS.ProcessEnv, name: string) {
	const run = spawnSync("git", ["config", ...args, "--no-includes", "--null", "--list"], { env, cwd: "/", timeout: 10_000, maxBuffer: MB });
	// A killed read must not pass for an empty file: that would drop URL rewrites and credential helpers.
	if (run.error || run.signal) throw new FetchFailure(`Kit cannot read the ${name}`);
	if (run.status !== 0) return [];
	return run.stdout.toString().split("\0").filter(Boolean).map(line => {
		const n = line.indexOf("\n");
		return n < 0 ? [line, ""] : [line.slice(0, n), line.slice(n + 1)];
	});
}

function config(file: string, home: string) {
	if (!path.isAbsolute(file) || !fs.statSync(file, { throwIfNoEntry: false })?.isFile()) return [];
	return configEntries(["--file", file], environment(home), `Git config ${file}`);
}

/** The system config of the Git that Kit runs. Apple Git also reads a file in its share folder, which `--system` does not name. */
function systemConfig() {
	const env = environment();
	for (const key of ["GIT_CONFIG_NOSYSTEM", "GIT_CONFIG_SYSTEM"]) {
		if (process.env[key] === undefined) delete env[key];
		else env[key] = process.env[key];
	}
	return configEntries([], env, "system Git config");
}

/** Git's own answer to whether a `credential.<pattern>.*` setting applies to this URL. */
function appliesTo(pattern: string, remote: string) {
	// The environment form keeps a "=" in the pattern, which `-c` would split at.
	const run = spawnSync("git", ["config", "--get-urlmatch", "credential.kitprobe", remote], {
		env: { ...environment(), GIT_CONFIG_COUNT: "1", GIT_CONFIG_KEY_0: `credential.${pattern}.kitprobe`, GIT_CONFIG_VALUE_0: "1" },
		cwd: "/", timeout: 10_000, maxBuffer: MB,
	});
	if (run.error || run.signal) throw new FetchFailure("Kit cannot match the Git credential settings to this address");
	return run.status === 0;
}

/**
 * The credential helpers that Git would ask for this URL, in Git's order: system config, then the user's.
 * Every entry that `git config --get-urlmatch` matches counts, and an empty value drops the ones before it.
 * Git also matches a partial URL pattern (`github.com`, `https://`, `/o/r.git`); Kit does not read those.
 * Git reads none for SSH or plain HTTP.
 */
function loginHelpers(remote: string) {
	const url = new URL(remote);
	if (url.protocol !== "https:") return [];
	const home = os.homedir(), xdg = process.env.XDG_CONFIG_HOME || path.join(home, ".config");
	const entries = [...systemConfig(), ...config(path.join(xdg, "git", "config"), home), ...config(path.join(home, ".gitconfig"), home)];
	const matches = new Map<string, boolean>();
	let helpers: string[] = [];
	for (const [key, value] of entries) {
		if (key !== "credential.helper") {
			if (!key.startsWith("credential.") || !key.endsWith(".helper")) continue;
			const pattern = key.slice("credential.".length, -".helper".length);
			let match = matches.get(pattern);
			if (match === undefined) matches.set(pattern, match = appliesTo(pattern, remote));
			if (!match) continue;
		}
		if (value) helpers.push(value);
		else helpers = [];
	}
	return helpers;
}

const digest = (helpers: string[]) => createHash("sha256").update(JSON.stringify(helpers)).digest("hex");

/** What the consent sheet shows, and the mark that binds the consent to exactly this list. */
export function loginConsent(remote: string) {
	const helpers = loginHelpers(remote);
	return { helpers, approve: digest(helpers) };
}

const quoted = (text: string) => `'${text.replaceAll("'", "'\\''")}'`;

/**
 * The helper as Git would run it, with the user's home folder for its own shell only. Git, its transports and
 * the rest keep the empty home, so Git still reads no .netrc, hook or config of the user.
 */
function inHome(helper: string) {
	const command = helper.startsWith("!") ? helper.slice(1) : path.isAbsolute(helper) ? helper : `git credential-${helper}`;
	const home = `export HOME=${quoted(os.homedir())}`, xdg = process.env.XDG_CONFIG_HOME;
	return `!${xdg ? `${home} XDG_CONFIG_HOME=${quoted(xdg)}` : `${home}; unset XDG_CONFIG_HOME`}; ${command}`;
}

function hostOptions(remote: string, approved: string | undefined) {
	const url = new URL(remote), home = os.homedir();
	const fixture = process.env.SIMUL_KIT_TEST_GIT_CONFIG;
	const options: string[] = [];
	const credentialHelpers = new Set<string>();
	const actualHome = fs.realpathSync(home);
	if (fixture && path.isAbsolute(fixture) && isUnder(real(fixture), actualHome)) {
		for (const [key, value] of config(fixture, home)) {
			if (key.startsWith("url.file://") && key.endsWith(".insteadof") && value === remote) {
				const target = key.slice(4, -".insteadof".length);
				if (isUnder(real(fileURLToPath(target)), actualHome))
					return { options: ["-c", "protocol.file.allow=always", "-c", `url.${target}.insteadOf=${remote}`], fixture: true, credentialHelpers };
			}
			if (url.protocol === "https:" && url.hostname === "127.0.0.1" && key === `http.${url.origin}.sslcainfo` &&
				path.isAbsolute(value) && isUnder(real(value), actualHome)) options.push("-c", `http.${url.origin}.sslCAInfo=${value}`);
		}
	}
	if (approved !== undefined && url.protocol === "https:") {
		const { helpers, approve } = loginConsent(remote);
		if (approve !== approved) throw new LoginChanged("Your Git credential helpers changed. Turn on Use my Git login again to approve them.");
		for (const helper of helpers) {
			options.push("-c", `credential.${url.origin}.helper=${inHome(helper)}`);
			const name = /^[A-Za-z0-9][A-Za-z0-9_.-]*(?=\s|$)/.exec(helper)?.[0];
			if (name) credentialHelpers.add(`git-credential-${name}`);
		}
	}
	return { options, fixture: false, credentialHelpers };
}

export class FetchFailure extends Error {}
/** The helpers are not the ones the user approved, so Kit runs none of them. */
export class LoginChanged extends FetchFailure {}

function git(repo: string, args: string[], options: string[] = [], input?: string, maxBuffer = MB, fileBytes = FETCH_BYTES, execPath?: string) {
	const cmd = ["git", "-C", repo,
		"-c", "core.hooksPath=/dev/null", "-c", "init.templateDir=", "-c", "protocol.allow=never", "-c", "protocol.https.allow=always",
		"-c", "protocol.http.allow=always", "-c", "protocol.ssh.allow=always", "-c", "http.followRedirects=false",
		"-c", "http.lowSpeedLimit=1", "-c", "http.lowSpeedTime=15", "-c", "fetch.fsckObjects=true", "-c", "fetch.unpackLimit=1",
		"-c", "credential.helper=", "-c", "submodule.recurse=false", "-c", "gc.auto=0", ...options, ...args];
	return spawnSync("/bin/sh", ["-c", 'ulimit -f "$1" || exit 1; shift; exec "$@"', "git-kit", String(Math.floor(fileBytes / 512)), ...cmd], {
		env: { ...environment(), ...(execPath && { GIT_EXEC_PATH: execPath }) }, stdio: [input === undefined ? "ignore" : "pipe", "pipe", "pipe"],
		input, timeout: 30_000, maxBuffer, killSignal: "SIGKILL",
	});
}

function output(run: SpawnSyncReturns<Buffer>, message: string) {
	if (run.status !== 0) throw new FetchFailure(message);
	return run.stdout;
}

function qualified(text: string): Ref | undefined {
	if (OID.test(text)) return { kind: "commit", name: text };
	for (const [prefix, kind] of [["refs/heads/", "branch"], ["refs/tags/", "tag"]] as const) {
		if (text.startsWith(prefix) && text.length > prefix.length) return { kind, name: text.slice(prefix.length) };
	}
	return undefined;
}

const qualifiedName = (ref: Ref) => ref.kind === "commit" ? ref.name : `refs/${ref.kind === "branch" ? "heads" : "tags"}/${ref.name}`;

export function fetchSource(repo: string, remote: string, track: SourceTrack | undefined, approved?: string, fetchBytes = FETCH_BYTES, gitInstallation?: string, within?: Ref) {
	const { options, fixture, credentialHelpers } = hostOptions(remote, approved);
	fs.mkdirSync(repo, { mode: 0o700 });
	output(git(repo, ["init", "--bare", "--quiet", "--template="]), "Kit cannot create the Git cache");
	// Leave the transport tools and this origin's approved named helpers in the
	// private exec path. A server cannot delegate packs to another origin.
	const execPath = path.join(repo, "kit-transport");
	const installed = gitInstallation ?? output(git(repo, ["--exec-path"]), "Kit cannot find Git's transport helpers").toString().trim();
	fs.mkdirSync(execPath, { mode: 0o700 });
	for (const name of ["git-remote-http", "git-remote-https", "git-upload-pack", ...credentialHelpers]) {
		const helper = path.join(installed, name);
		if (fs.statSync(helper, { throwIfNoEntry: false })?.isFile()) fs.symlinkSync(helper, path.join(execPath, name));
	}
	fs.writeFileSync(path.join(execPath, "git-http-fetch"), "#!/bin/sh\nexit 1\n", { flag: "wx", mode: 0o700 });
	const preferred = typeof track === "object" && track.kind === "prefer-tag" ? `refs/tags/${track.name}` : undefined;
	let ref: Ref | undefined = typeof track === "string" ? qualified(track) : track?.kind === "prefer-tag" ? undefined : track;
	const runRemote = (args: string[]) => git(repo, args, options, undefined, MB, FETCH_BYTES, execPath);
	if (!ref) {
		const wanted = typeof track === "string" ? track : "HEAD";
		if (wanted === "HEAD") {
			const head = output(runRemote(["ls-remote", "--symref", "--", remote, "HEAD", ...(preferred ? [preferred] : [])]), "The repository is gone or unreachable").toString();
			const tag = preferred && head.split("\n").some(line => {
				const [oid, name] = line.split("\t");
				return name === preferred && OID.test(oid);
			});
			const name = tag ? preferred : /^ref: (refs\/heads\/[^\t\n]+)\tHEAD$/m.exec(head)?.[1];
			ref = name ? qualified(name) : undefined;
		} else {
			const names = [`refs/heads/${wanted}`, `refs/tags/${wanted}`];
			const refs = output(runRemote(["ls-remote", "--refs", "--", remote, ...names]), "The repository is gone or unreachable").toString();
			const hits = refs.trim().split("\n").map(line => line.split("\t")[1]).filter(name => names.includes(name));
			if (hits.length === 1) ref = qualified(hits[0]);
		}
	}
	if (!ref) refuse("Kit cannot identify one tracked Git ref");
	const full = qualifiedName(ref);
	if (ref.kind !== "commit" && git(repo, ["check-ref-format", full]).status !== 0) refuse("The tracked Git ref is not valid");
	const web = !fixture && /^https?:/.test(remote);
	// A depth request makes Git refuse static HTTP before it downloads loose objects.
	// Git treats this depth as infinite, so ancestry checks still get the full history.
	const depth = web ? ["--depth=2147483647"] : [];
	// Protocol v0 receives one pack and one index, plus up to two shallow files.
	// Reserve room for the bare layout, ref, and short-lived pack keep file.
	const fileBytes = Math.floor((fetchBytes - FETCH_METADATA_BYTES) / 4);
	if (fileBytes < 512) refuse("The Git cache budget is too small");
	const download = (source: string) => git(repo, ["fetch", "--quiet", "--no-recurse-submodules", "--no-tags", "--no-auto-gc", "--no-write-fetch-head", "--keep",
		...depth, "--", remote, `+${source}:refs/kit/candidate`],
		[...options, "-c", "protocol.version=0", "-c", "pack.writeReverseIndex=false"], undefined, MB, fileBytes, execPath);
	let result = download(full);
	let selected = "refs/kit/candidate";
	// Some servers only advertise branch tips in v0. If they reject the object
	// before ingestion, try the branch or tag that held the commit, else the default branch, but still use the exact commit.
	if (ref.kind === "commit" && result.status !== 0 && /unadvertised object|not our ref|cannot fetch by sha1/.test(result.stderr.toString()) &&
		fs.readdirSync(path.join(repo, "objects")).every(name => (name === "info" || name === "pack") && !fs.readdirSync(path.join(repo, "objects", name)).length) &&
		!fs.existsSync(path.join(repo, "shallow"))) {
		result = download(within && within.kind !== "commit" ? qualifiedName(within) : "HEAD");
		selected = full;
	}
	output(result, "The repository or ref is unreachable, or the fetch exceeds Kit's size or time limit");
	const commit = output(git(repo, ["rev-parse", "--verify", `${selected}^{commit}`]), "The ref does not name a commit").toString().trim();
	if (!OID.test(commit)) refuse("The ref does not name a supported Git commit");
	return { ref, commit, archived: !fixture && isArchived(remote), ...(preferred && ref.kind !== "tag" && { fellBack: true as const }) };
}

function isArchived(remote: string) {
	const url = new URL(remote);
	if (url.hostname !== "github.com" || url.port) return false;
	const route = /^\/([\w.-]+)\/([\w.-]+)\/?$/.exec(url.pathname);
	if (!route) return false;
	const run = spawnSync("curl", ["--disable", "--noproxy", "*", "--silent", "--fail", "--max-time", "4", "--max-filesize", String(MB),
		"--proto", "=https", "--header", "Accept: application/vnd.github+json", "--", `https://api.github.com/repos/${route[1]}/${route[2].replace(/\.git$/, "")}`],
		{ cwd: "/", env: environment(), timeout: 5000, maxBuffer: MB });
	if (run.status !== 0) return false;
	try { return JSON.parse(run.stdout.toString()).archived === true; } catch { return false; }
}

export function descends(repo: string, before: string, after: string) {
	return git(repo, ["merge-base", "--is-ancestor", before, after]).status === 0;
}

export interface GitFile { path: string; oid: string; mode: "100644" | "100755" | "120000" | "160000"; size: number }
export function gitFiles(repo: string, commit: string): GitFile[] {
	const text = output(git(repo, ["ls-tree", "-rlz", "--full-tree", commit], [], undefined, 4 * MB), "Kit cannot read the bounded Git tree");
	const parsed = new TextDecoder("utf-8", { fatal: true }).decode(text);
	const files: GitFile[] = [];
	for (const row of parsed.split("\0")) {
		if (!row) continue;
		const match = /^(100644|100755|120000|160000) (?:blob|commit) ([a-f0-9]{40}) +([0-9]+|-)\t([\s\S]+)$/.exec(row);
		if (!match) refuse("The source contains an unsupported Git tree entry");
		const [, mode, oid, size, name] = match;
		files.push({ path: name, mode: mode as GitFile["mode"], oid, size: size === "-" ? 0 : Number(size) });
	}
	return files;
}

export function blobs(repo: string, files: readonly GitFile[]) {
	const unique = [...new Map(files.map(file => [file.oid, file])).values()];
	if (unique.reduce((sum, file) => sum + file.size, 0) > TREE_BYTES || unique.length > 12_000) refuse("The selected skills exceed Kit's size limit");
	const result = new Map<string, Buffer>();
	if (!unique.length) return result;
	const data = output(git(repo, ["cat-file", "--batch"], [], unique.map(file => file.oid).join("\n") + "\n", TREE_BYTES + MB),
		"Kit cannot read the selected Git files");
	let offset = 0;
	for (const { oid, size } of unique) {
		const eol = data.indexOf(10, offset);
		if (eol < 0 || data.toString("ascii", offset, eol) !== `${oid} blob ${size}` || data[eol + size + 1] !== 10)
			refuse("Kit cannot verify a Git blob");
		result.set(oid, data.subarray(eol + 1, eol + size + 1));
		offset = eol + size + 2;
	}
	return result;
}
