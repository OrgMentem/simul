import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { digest, type Plan } from "../src/move/common.ts";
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
		const forward = f.json<Plan>(["plan", "--from", from, "--to", to]);
		expect(f.apply(forward, "exact-forward")).toMatchObject({ outcome: "success", failed: [] });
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
		for (const [file, value] of original) {
			expect(fs.readlinkSync(file)).toBe(file === edited ? "kit/bundles" : value);
			expect(fs.readFileSync(path.join(file, "provider.ts"), "utf8")).toBe("export default 1;\n");
		}
	} finally { f.cleanup(); }
}, 10_000);
