import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { finishKitBridge, planKitBridge, stageKitBridge } from "../src/kit/move-bridge";
import { digest, dirIdentity, type LinkChange, type Plan } from "../src/move/common.ts";
import { fixture, put } from "./move-fixture.ts";

test("the inverse Kit move restores exact link text only when the forward receipt still matches", () => {
	const f = fixture();
	try {
		const from = path.join(f.search, "kit"), to = f.to, nested = path.join(f.search, "nested");
		for (const dir of [nested, path.join(f.search, "x"), path.join(from, "bundles"), path.join(from, "shelf")])
			fs.mkdirSync(dir, { recursive: true });
		put(path.join(from, "bundles", "provider.ts"), "export default 1;\n");
		put(f.spheres, { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: from } } });
		const original = new Map([
			[path.join(f.search, "dot"), "./kit/bundles"],
			[path.join(nested, "parent"), "../x/../kit/bundles"],
			[path.join(f.search, "slash"), "kit/bundles/"],
			[path.join(f.search, "absolute"), `${f.search}/./kit/bundles`],
			[path.join(f.search, "edited"), "./kit/bundles/"],
		]);
		for (const [file, value] of original) fs.symlinkSync(value, file);
		const dangling = path.join(f.search, "dangling");
		fs.symlinkSync(path.join(from, "missing.ts"), dangling);
		const forward = f.json<Plan>(["plan", "--from", from, "--to", to]);
		expect(f.apply(forward, "exact-forward")).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readlinkSync(dangling)).toBe(path.join(to, "missing.ts"));
		expect(fs.existsSync(dangling)).toBe(false);
		const edited = path.join(f.search, "edited");
		fs.unlinkSync(edited);
		fs.symlinkSync(`${path.relative(f.search, to)}/./bundles`, edited);
		const back = f.json<Plan>(["plan", "--from", to, "--to", from]);
		expect(back.refuse).toBeNull();
		expect(digest(back)).toBe(back.id);
		for (const [file, value] of original) {
			const row = back.changes.find(change => change.kind === "link" && change.path === file);
			expect(row?.kind === "link" && row.desired).toBe(file === edited ? "kit/bundles" : value);
			if (file === edited) expect(row?.kind === "link" && row.notice).toContain("no longer matches");
		}
		expect(f.apply(back, "exact-back")).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readlinkSync(dangling)).toBe(path.join(from, "missing.ts"));
		expect(fs.existsSync(dangling)).toBe(false);
		for (const [file, value] of original) {
			expect(fs.readlinkSync(file)).toBe(file === edited ? "kit/bundles" : value);
			expect(fs.readFileSync(path.join(file, "provider.ts"), "utf8")).toBe("export default 1;\n");
		}
	} finally { f.cleanup(); }
}, 10_000);

test.each([false, true])("resuming Kit copy disposal with a surviving edit: %s", edited => {
	const f = fixture();
	try {
		const kit = path.join(f.from, "kit"), provider = path.join(kit, "provider.ts"), link = path.join(f.search, "kit");
		const removable = path.join(kit, "nested", "other.ts");
		put(provider, "original provider", 0o755);
		put(removable, "already removed in the interrupted disposal");
		fs.linkSync(provider, path.join(f.root, "other-hard-link"));
		const optional = "./optional-not-installed/";
		fs.symlinkSync(optional, path.join(kit, "optional"));
		fs.symlinkSync(kit, link);
		fs.mkdirSync(f.moves);
		const desired = path.join(f.to, "kit");
		const row: LinkChange = { id: `link:${link}`, kind: "link", path: link, target: { path: link, parent: dirIdentity(f.search)! },
			old: kit, expected: kit, new: desired, desired };
		let bridge = planKitBridge(f.moves, kit, f.from, f.to, [row], `${f.spheres}.lock`)!;
		let receipt = JSON.stringify(bridge), stop = true;
		const ops = {
			save() { receipt = JSON.stringify(bridge); },
			hook(point: string) { if (stop && point === "deleting:kit-bridge-disposal") throw new Error("interrupted disposal"); },
			publishRoot() {},
		};
		stageKitBridge(bridge, ops);
		const staged = path.join(bridge.workspace, "copy", "provider.ts");
		expect(fs.readFileSync(staged, "utf8")).toBe("original provider");
		expect(fs.lstatSync(staged).nlink).toBe(1);
		expect(fs.lstatSync(provider).nlink).toBe(2);
		expect(fs.lstatSync(staged).mode & 0o777).toBe(0o555);
		expect(fs.readlinkSync(path.join(link, "optional"))).toBe(optional);
		expect(() => fs.closeSync(fs.openSync(path.join(link, "provider.ts"), "r+"))).toThrow(/EACCES|EPERM/);
		expect(() => fs.closeSync(fs.openSync(path.join(link, "nested", "new.ts"), "wx"))).toThrow(/EACCES|EPERM/);
		const substitute = path.join(f.search, "substitute");
		put(substitute, "replacement");
		expect(() => fs.renameSync(substitute, path.join(link, "nested", "other.ts"))).toThrow(/EACCES|EPERM/);
		// Deliberately undo the seal long enough to model a writer that already has a descriptor.
		fs.chmodSync(staged, 0o755);
		const copyFd = fs.openSync(staged, "r+");
		try {
			fs.fchmodSync(copyFd, 0o555);
			fs.renameSync(f.from, f.to);
			expect(() => finishKitBridge(bridge, true, ops)).toThrow("interrupted disposal");
			const discard = path.join(bridge.workspace, "discard");
			fs.unlinkSync(path.join(discard, "nested", "other.ts"));
			if (edited) fs.writeSync(copyFd, "modified", 0, "utf8");
			bridge = JSON.parse(receipt);
			stop = false;
			if (edited) {
				expect(() => finishKitBridge(bridge, true, ops)).toThrow(path.join(discard, "provider.ts"));
				expect(fs.readFileSync(path.join(discard, "provider.ts"), "utf8")).toBe("modified provider");
			} else {
				finishKitBridge(bridge, true, ops);
				expect(fs.existsSync(discard)).toBe(false);
			}
			expect(fs.readFileSync(path.join(link, "provider.ts"), "utf8")).toBe("original provider");
		} finally { fs.closeSync(copyFd); }
	} finally { f.cleanup(); }
});
