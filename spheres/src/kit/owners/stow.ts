import * as fs from "node:fs";
import * as path from "node:path";
import * as os from "node:os";
import { command, exists, plainPath, real, refuse, stat, under } from "../engine/disk";

export interface StowConfig { binary: string; directory: string; target: string; package: string }
export interface StowBinding { physical: string; folded: boolean; link: string | null }
export function stowBinding(c: StowConfig, file: string): StowBinding {
	const root = path.join(c.directory, c.package);
	if (!under(file, c.target) || file === c.target) refuse(`Outside the Stow target: ${file}`);
	const physical = plainPath(path.join(root, path.relative(c.target, file)));
	if (!under(physical, root) || !stat(root)?.isDirectory()) refuse(`Stow package is not a plain directory: ${root}`);
	const destination = real(file);
	if (destination === physical) {
		const leaf = stat(file)?.isSymbolicLink();
		return { physical, folded: !leaf, link: leaf ? fs.readlinkSync(file) : null };
	}
	if (destination !== file || (exists(file) && !(stat(file)?.isDirectory() && (!exists(physical) || stat(physical)?.isDirectory()))))
		refuse(`The Stow target does not point into ${root}: ${file}`, "Open source");
	return { physical, folded: false, link: null };
}
export function stowArgs(c: StowConfig, simulate = false) {
	return [c.binary, ...(simulate ? ["--simulate", "--verbose=2"] : []), "--dir", c.directory, "--target", c.target, c.package];
}

export function stowOne(c: StowConfig, file: string, link: string, fds: number[]) {
	const env = { ...process.env, LC_ALL: "C" };
	if ([os.homedir(), c.directory, c.target].some(dir => exists(path.join(dir, ".stowrc"))))
		refuse("A Stow configuration may add actions beyond the preview", "Open source", "Run Stow yourself");
	const report = command(stowArgs(c, true), env, c.directory, fds, true);
	const actual = report.split("\n").filter(line => /^(?:LINK|UNLINK|MKDIR|RMDIR|MV): /.test(line));
	if (actual.length !== 1 || actual[0] !== `LINK: ${path.relative(c.target, file)} => ${link}`)
		refuse(`Stow would not create only the approved link: ${file}`, "Open source", "Run Stow yourself");
	command(stowArgs(c), env, c.directory, fds);
	if (!stat(file)?.isSymbolicLink() || fs.readlinkSync(file) !== link) refuse(`Stow did not create the approved link: ${file}`);
}
