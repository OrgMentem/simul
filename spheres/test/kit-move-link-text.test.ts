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

test("the inverse move restores exact text for a dangling Kit link without a live bridge", () => {
	const f = fixture();
	try {
		const from = path.join(f.search, "kit"), to = f.to, link = path.join(f.search, "optional");
		for (const dir of ["bundles", "shelf"]) fs.mkdirSync(path.join(from, dir), { recursive: true });
		put(f.spheres, { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: from } } });
		const original = "./kit/missing.ts";
		fs.symlinkSync(original, link);
		const forward = f.json<Plan>(["plan", "--from", from, "--to", to]);
		expect(f.apply(forward, "dangling-forward")).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readlinkSync(link)).toBe(`${path.relative(f.search, to)}/missing.ts`);
		const back = f.json<Plan>(["plan", "--from", to, "--to", from]);
		expect(f.apply(back, "dangling-back")).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readlinkSync(link)).toBe(original);
		expect(fs.existsSync(link)).toBe(false);
	} finally { f.cleanup(); }
});

test("the Kit bridge keeps a bundle link into the moving sibling tree live", () => {
	const f = fixture();
	try {
		const kit = path.join(f.from, "kit"), bundle = path.join(kit, "bundles", "shared"), sibling = path.join(f.from, "rules");
		put(path.join(sibling, "policy.md"), "rules stay live");
		fs.mkdirSync(bundle, { recursive: true });
		fs.mkdirSync(path.join(kit, "shelf"));
		fs.symlinkSync(sibling, path.join(bundle, "rules"));
		const link = path.join(f.search, "kit");
		fs.symlinkSync(kit, link);
		put(f.spheres, { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: kit } } });
		const plan = f.plan(), id = "sibling-rule-link";
		const stopped = f.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { SIMUL_MOVE_TEST_CRASH: "after:omp" });
		expect(stopped.signal, stopped.stderr).toBe("SIGKILL");
		expect(fs.existsSync(f.from)).toBe(false);
		const viaLink = path.join(link, "bundles", "shared", "rules", "policy.md");
		expect(fs.readFileSync(viaLink, "utf8")).toBe("rules stay live");
		expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readFileSync(viaLink, "utf8")).toBe("rules stay live");
	} finally { f.cleanup(); }
});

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
			hook(point: string) { if (stop && point === "after:kit-bridge-entry-disposal") throw new Error("interrupted disposal"); },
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
			if (edited) fs.writeSync(copyFd, "modified", 0, "utf8");
			bridge = JSON.parse(receipt);
			stop = false;
			if (edited) {
				const index = bridge.discardEntries!.findIndex(entry => entry.name === "provider.ts");
				const retained = path.join(bridge.workspace, `discard-${index}`);
				expect(() => finishKitBridge(bridge, true, ops)).toThrow(retained);
				expect(fs.readFileSync(retained, "utf8")).toBe("modified provider");
			} else {
				finishKitBridge(bridge, true, ops);
				expect(fs.existsSync(discard)).toBe(false);
			}
			expect(fs.readFileSync(path.join(link, "provider.ts"), "utf8")).toBe("original provider");
		} finally { fs.closeSync(copyFd); }
	} finally { f.cleanup(); }
});

test.each([false, true])("keeps files saved from a process cwd during disposal (replace: %s)", replace => {
	const f = fixture();
	const kit = path.join(f.from, "kit"), link = path.join(f.search, "kit"), desired = path.join(f.to, "kit");
	const ready = path.join(f.root, "ready"), go = path.join(f.root, "go"), done = path.join(f.root, "done");
	const waitCell = new Int32Array(new SharedArrayBuffer(4));
	const waitFor = (file: string) => {
		const end = Date.now() + 2000;
		while (!fs.existsSync(file) && Date.now() < end) Atomics.wait(waitCell, 0, 0, 10);
		if (!fs.existsSync(file)) throw new Error(`The writer did not reach ${file}`);
	};
	let writer: { kill(): void } | undefined;
	try {
		put(path.join(kit, "nested", "existing"), "same bytes");
		fs.symlinkSync(kit, link);
		fs.mkdirSync(f.moves);
		const row: LinkChange = { id: `link:${link}`, kind: "link", path: link, target: { path: link, parent: dirIdentity(f.search)! },
			old: kit, expected: kit, new: desired, desired };
		const bridge = planKitBridge(f.moves, kit, f.from, f.to, [row], `${f.spheres}.lock`)!;
		const ops = {
			save() {},
			publishRoot() {},
			hook(point: string) {
				if (point !== "unsealed:kit-bridge-directory") return;
				put(go);
				waitFor(done);
			},
		};
		stageKitBridge(bridge, ops);
		writer = Bun.spawn(["/bin/sh", "-ec", `
			touch "$1"
			while [ ! -e "$2" ]; do sleep .01; done
			printf '%s' 'same bytes' > fresh
			if [ "$4" = true ]; then chmod 444 fresh; mv -f fresh existing; fi
			touch "$3"
		`, "kit-cwd-writer", ready, go, done, String(replace)], { cwd: path.join(link, "nested"), stderr: "inherit" });
		waitFor(ready);
		fs.renameSync(f.from, f.to);
		const index = 1; // The first child of the sealed root is the nested directory.
		const retained = path.join(bridge.workspace, `discard-${index}`, replace ? "existing" : "fresh");
		expect(() => finishKitBridge(bridge, true, ops)).toThrow(retained);
		expect(fs.readFileSync(retained, "utf8")).toBe("same bytes");
		expect(() => finishKitBridge(bridge, true, ops)).toThrow(retained);
		expect(fs.readFileSync(path.join(link, "nested", "existing"), "utf8")).toBe("same bytes");
	} finally {
		writer?.kill();
		f.cleanup();
	}
});

test("the inverse move restores exact sibling and dependent Kit link text", () => {
	const f = fixture();
	try {
		const kit = path.join(f.from, "kit"), rules = path.join(kit, "rules"), sibling = `${f.from}/./rules`;
		const relay = path.join(f.search, "relay"), dependent = path.join(f.search, "dependent");
		const original = `${f.from}/./kit/bundles`, through = "./relay";
		fs.mkdirSync(path.join(kit, "shelf"), { recursive: true });
		put(path.join(kit, "bundles", "file"), "bundle bytes");
		put(path.join(f.from, "rules", "file"), "rule bytes");
		fs.symlinkSync(sibling, rules);
		fs.symlinkSync(original, relay);
		fs.symlinkSync(through, dependent);
		put(f.spheres, { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: kit } } });
		expect(f.apply(f.plan(), "chain-forward")).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readlinkSync(dependent)).not.toBe(through);
		const back = f.json<Plan>(["plan", "--from", f.to, "--to", f.from]);
		expect(f.apply(back, "chain-back")).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readlinkSync(rules)).toBe(sibling);
		expect(fs.readlinkSync(relay)).toBe(original);
		expect(fs.readlinkSync(dependent)).toBe(through);
		expect(fs.readFileSync(path.join(dependent, "file"), "utf8")).toBe("bundle bytes");
	} finally { f.cleanup(); }
});
