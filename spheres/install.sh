#!/bin/sh
# Link the policy extension and CLI. Use --remove to remove both links.
set -eu

# Keep the release's current symlink so the links follow later releases.
here=$(CDPATH= cd -L "$(dirname "$0")" && pwd -L)
ext_dir=${OMP_EXTENSIONS_DIR:-${PI_CODING_AGENT_DIR:-$HOME/.omp/agent}/extensions}
bin_dir=${SIMUL_BIN_DIR:-$HOME/.local/bin}
ext_link="$ext_dir/simul-spheres.ts"
bin_link="$bin_dir/simul"
# Links from the v1 installer.
legacy_ext="$ext_dir/agent-areas.ts"
legacy_bin="$bin_dir/agent-areas"

case ${1:-} in
	--remove)
		for link in "$ext_link" "$bin_link"; do
			if [ -L "$link" ]; then
				rm "$link"
				echo "removed $link"
			else
				echo "no link at $link"
			fi
		done
		exit 0 ;;
	'') ;;
	*) echo "usage: $0 [--remove]" >&2; exit 2 ;;
esac

ext_source="$here/extension/simul-spheres.ts"
bin_source="$here/../bin/simul"
for source in "$ext_source" "$bin_source"; do
	[ -f "$source" ] || { echo "missing $source" >&2; exit 1; }
done
bun - "$HOME" "$ext_link" "$bin_link" "$legacy_ext" "$legacy_bin" "$ext_source" "$bin_source" <<'JS'
import * as fs from "node:fs";
import * as path from "node:path";

const [home, ext, bin, oldExt, oldBin, extSource, binSource] = process.argv.slice(2);
const v1 = path.basename(oldBin);
const v1Data = path.join(home, ".local", "share", v1) + path.sep;
const groups = [
	{ link: ext, source: extSource, old: oldExt, suffix: path.join(v1, "extension", path.basename(oldExt)) },
	{ link: bin, source: binSource, old: oldBin, suffix: path.join(v1, "bin", v1) },
];
const undo = [];
const stages = [];
const created = [];
let failed = false;
let rollbackFailed = false;

function isLink(file) {
	const stat = fs.lstatSync(file, { throwIfNoEntry: false });
	if (!stat) return false;
	if (!stat.isSymbolicLink()) throw new Error(`${file} exists and is not a link; not touching it`);
	return true;
}

function move(from, to) {
	fs.renameSync(from, to);
	undo.push([to, from]);
}

try {
	// Check every link before changing any file.
	for (const g of groups) {
		g.hadLink = isLink(g.link);
		if (g.hadLink && fs.statSync(g.link, { throwIfNoEntry: false })?.isDirectory())
			throw new Error(`${g.link} links to a directory; not touching it`);
		g.hadOld = isLink(g.old);
		if (g.hadOld) {
			const target = path.resolve(path.dirname(g.old), fs.readlinkSync(g.old));
			if (!target.endsWith(path.sep + g.suffix) && !target.startsWith(v1Data))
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
	}
	for (const g of groups)
		if (g.hadOld) move(g.old, path.join(g.stage, "legacy"));
	for (const g of groups) {
		if (g.hadLink) move(g.link, path.join(g.stage, "previous"));
		move(path.join(g.stage, "new"), g.link);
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
echo "restart omp sessions to load the extension"
echo "next: simul doctor"
