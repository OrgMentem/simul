#!/bin/sh
# Link the policy extension and CLI. Use --remove to remove both links.
set -eu

if [ "$#" -ne 0 ] && { [ "$#" -ne 1 ] || [ "$1" != --remove ]; }; then
	echo "usage: $0 [--remove]" >&2
	exit 2
fi

# Keep the release's current symlink so the links follow later releases.
here=$(CDPATH= cd -L "$(dirname "$0")" && pwd -L)
. "$here/../tools/omp-agent-dir.sh"
ext_dir=${OMP_EXTENSIONS_DIR:-$(omp_agent_dir)/extensions}
bin_dir=${SIMUL_BIN_DIR:-$HOME/.local/bin}
ext_link="$ext_dir/simul-spheres.ts"
bin_link="$bin_dir/simul"
# Links from the v1 installer.
legacy_ext="$ext_dir/agent-areas.ts"
legacy_bin="$bin_dir/agent-areas"
if [ "$#" -eq 1 ]; then
	for link in "$ext_link" "$bin_link"; do
		if [ -L "$link" ]; then
			rm "$link"
			echo "removed $link"
		else
			echo "no link at $link"
		fi
	done
	exit 0
fi

ext_source="$here/extension/simul-spheres.ts"
bin_source="$here/../bin/simul"
for source in "$ext_source" "$bin_source"; do
	[ -f "$source" ] || { echo "missing $source" >&2; exit 1; }
done
bun - "$HOME" "$ext_link" "$bin_link" "$legacy_ext" "$legacy_bin" "$ext_source" "$bin_source" <<'JS' &
import * as fs from "node:fs";
import * as path from "node:path";

const [home, ext, bin, oldExt, oldBin, extSource, binSource] = process.argv.slice(2);
const v1 = path.basename(oldBin);
const groups = [
	{ link: ext, source: extSource, old: oldExt, suffix: path.join(v1, "extension", path.basename(oldExt)) },
	{ link: bin, source: binSource, old: oldBin, suffix: path.join(v1, "bin", v1) },
];
const undo = [];
const stages = [];
const created = [];
let failed = false;
let rollbackFailed = false;
let interrupted;
for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"]) process.on(signal, () => { interrupted ??= signal; });

function checkSignal() {
	if (interrupted) throw new Error(`installation interrupted by ${interrupted}`);
}

// Give the signal handlers a turn after each filesystem operation we may need to undo.
async function checkpoint() {
	await Bun.sleep(0);
	checkSignal();
}

function isLink(file) {
	const stat = fs.lstatSync(file, { throwIfNoEntry: false });
	if (!stat) return false;
	if (!stat.isSymbolicLink()) throw new Error(`${file} exists and is not a link; not touching it`);
	return true;
}

// Resolve aliases before handling "..", keeping names from removed releases.
function legacyPath(file) {
	let resolved = path.isAbsolute(file) ? path.sep : process.cwd();
	for (const part of file.split(path.sep)) {
		if (!part || part === ".") continue;
		resolved = path.join(resolved, part);
		try { resolved = fs.realpathSync(resolved); }
		catch (error) {
			if (error.code !== "ENOENT") throw error;
		}
	}
	return resolved;
}

async function move(from, to) {
	checkSignal();
	fs.renameSync(from, to);
	undo.push([to, from]);
	await checkpoint();
}

try {
	// Check every link before changing any file.
	for (const g of groups) {
		g.hadLink = isLink(g.link);
		if (g.hadLink && fs.statSync(g.link, { throwIfNoEntry: false })?.isDirectory())
			throw new Error(`${g.link} links to a directory; not touching it`);
		g.hadOld = isLink(g.old);
		if (g.hadOld) {
			// Relative links start in the physical directory. The old target may be gone.
			const raw = fs.readlinkSync(g.old);
			const target = legacyPath(path.isAbsolute(raw) ? raw : `${path.dirname(g.old)}/${raw}`);
			const share = `${home}/.local/share`;
			const v1Data = legacyPath(`${share}/${v1}`) + path.sep;
			const releases = legacyPath(`${share}/tern-plugins/simul`) + path.sep;
			const release = target.startsWith(releases) ? target.slice(releases.length).split("/") : [];
			const releaseId = release[0] === "releases" || release[0] === "versions" ? release[1] : release[0];
			const isRelease = releaseId === "current" || /^\d+\.\d+\.\d+(?:[-+][\w.-]+)?$/.test(releaseId ?? "");
			const underStore = target.startsWith(v1Data) || isRelease;
			if (!underStore || !target.endsWith(path.sep + g.suffix))
				throw new Error(`${g.old} does not point to a v1 install; not touching it`);
		}
	}
	for (const g of groups) {
		const parent = path.dirname(g.link);
		const first = fs.mkdirSync(parent, { recursive: true });
		if (first) created.push([parent, first]);
		g.stage = fs.mkdtempSync(path.join(parent, ".simul-spheres-install."));
		stages.push(g.stage);
		fs.symlinkSync(g.source, path.join(g.stage, "new"));
		await checkpoint();
	}
	for (const g of groups)
		if (g.hadOld) await move(g.old, path.join(g.stage, "legacy"));
	for (const g of groups) {
		if (g.hadLink) await move(g.link, path.join(g.stage, "previous"));
		await move(path.join(g.stage, "new"), g.link);
	}
} catch (error) {
	failed = true;
	console.error(error.message);
	for (const [from, to] of undo.reverse()) {
		try { fs.renameSync(from, to); }
		catch (restore) {
			rollbackFailed = true;
			console.error(`cannot restore ${to} from ${from}: ${restore.message}`);
		}
	}
} finally {
	if (!rollbackFailed) for (const dir of stages) fs.rmSync(dir, { recursive: true });
	if (failed && !rollbackFailed) for (const [parent, first] of created.reverse()) {
		for (let dir = path.resolve(parent); ; dir = path.dirname(dir)) {
			fs.rmdirSync(dir);
			if (dir === path.resolve(first)) break;
		}
	}
}
if (failed) process.exit(1);
for (const g of groups) if (g.hadOld) console.log(`removed ${g.old}`);
for (const g of groups) console.log(`linked ${g.link} -> ${g.source}`);
JS
child=$!
forward() {
	kill -TERM "$child" 2>/dev/null || :
}
trap forward INT TERM HUP
status=0
while :; do
	wait "$child" && { status=0; break; }
	status=$?
	kill -0 "$child" 2>/dev/null || break
done
trap - INT TERM HUP
[ "$status" -eq 0 ] || exit "$status"
# Kit checks with the installed omp now; its own copies of omp are no longer used.
rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/simul/kit-sdk"
echo "restart omp sessions to load the extension"
echo "next: simul doctor"
