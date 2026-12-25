import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { test } from "bun:test";
import type { Raw } from "../src/spheres-file";
import { expectAttachments, type Adoption, type Role } from "./based-on-attachments";
import { cases, drive, runCases } from "./based-on-oracle";
import { json, read, skill, write, type Reply } from "./kit-engine-fixture";
import { HANG_MS } from "./scratch";

const { start } = cases();
const ordered = cases("SIMUL_BASED_ON_ATTACHMENT_CASES", 4);
const luau = Bun.which("luau");
const resolver = path.resolve(import.meta.dir, "../src/based-on-write.ts");
const writer = path.resolve(import.meta.dir, "../../tools/spheres-write.sh");
const sheet = path.resolve(import.meta.dir, "../../tests/helpers/linked_undo.luau");

function adoptedOwner(f: { rel(...parts: string[]): string; aProject: string; policy: string }, alsoUse = false): Adoption {
	const original = path.join(f.aProject, ".agents");
	const roots = [
		{ name: "owner", projects_folder: f.aProject },
		...(alsoUse ? [{ name: "dev", auto_adds: [{ kind: "folder", value: f.rel("checkout") }], bundles: [original], also_use: ["owner"] }] : []),
	];
	json(f.policy, { version: 2, owner: "tools", spheres: roots });
	skill(original, "adopted-skill");
	return { original, keepSource: false, copy: f.rel("config/simul/kit/bundles/owner"), attachment: f.rel("config/simul/kit/bundles/.attach/owner/.agents") };
}

interface Adopter { policy: string; ok(args: string[], request: unknown): Reply; plan(request: Raw): Reply; apply(plan: Reply): void }
function exerciseAdoption(f: Adopter, model: Adoption) {
	f.ok(["consent", "grant", "--yes"], { target: model.original });
	f.apply(f.plan({ op: "setup-folder" }));
	f.apply(f.plan({ op: "adopt-bundle", path: model.original }));
	const record = JSON.parse(read(f.policy)).editors.simul.adopted_bundles.owner;
	assert.equal(record.keep_source === true, model.keepSource);
}

test("based-on attachment oracle: extra and Also use expand before deduplication", () => runCases(ordered.start, ordered.count, (seed, trace) => {
	const f = drive();
	try {
		const adopted = adoptedOwner(f, true), child = f.rel("clients"), dev = f.rel("checkout");
		fs.mkdirSync(dev);
		exerciseAdoption(f, adopted);
		const extra = seed & 1 ? f.b : undefined;
		const alias = seed & 2 ? `~${adopted.original.slice(f.root.length)}` : adopted.original;
		const raw = f.raw(), extras = extra ? [alias, extra] : [alias];
		raw.spheres[1].bundles = extras;
		json(f.policy, raw);
		const roles: Role[] = [...extras.map(path => ({ path, role: "extra" as const })),
			{ path: adopted.original, role: "own", via: "also-use" }];
		// Give the original and the Kit copy the same server name. Its address
		// depends on attachment order; no fixture connects to either address.
		json(path.join(adopted.original, "mcp.json"), { mcpServers: { fixture: { url: "http://127.0.0.1:9/original" } } });
		json(path.join(adopted.copy, "mcp.json"), { mcpServers: { fixture: { url: "http://127.0.0.1:9/copied" } } });
		trace.push("dev lists the adopted source as an extra path, then Also uses its owner", "create clients based on dev");
		const reference = expectAttachments(f.policy, f.root, dev, roles, [adopted]);
		assert.deepEqual(reference.map(row => row.side), extra ? ["kit", "ordinary", "original"] : ["kit", "original"]);
		const draft = f.plan({ op: "new-sphere", name: "clients", template: "dev", destination: child, createFolder: true });
		f.apply(draft);
		expectAttachments(f.policy, f.root, child, roles, [adopted], { sphere: "clients", roles });
		const linked = read(f.policy), unlink = f.plan({ op: "break-link", name: "clients" });
		trace.push("Break link keeps the interleaved role order; Undo restores exact bytes");
		f.apply(unlink);
		expectAttachments(f.policy, f.root, child, roles, [adopted], { sphere: "clients", roles });
		f.ok(["undo", unlink.id, "--yes"]);
		assert.equal(read(f.policy), linked);
	} finally { f.close(); }
}), 120_000);

test("based-on attachment oracle: direct template deletion retains last published own role", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const adopted = adoptedOwner(f), child = f.rel("clients");
		exerciseAdoption(f, adopted);
		f.apply(f.plan({ op: "new-sphere", name: "clients", template: "owner", destination: child, createFolder: true }));
		write(path.join(adopted.original, "rules/own.md"), "---\nalwaysApply: true\n---\nKept by the own attachment.\n");
		const roles: Role[] = [{ path: adopted.original, role: "own" }];
		expectAttachments(f.policy, f.root, child, roles, [adopted]);
		trace.push("adopt a template's own .agents with keep_source false", "create a linked child", "delete only the template row in a text editor");
		const raw = f.raw(); raw.spheres = raw.spheres.filter(row => row.name !== "owner"); json(f.policy, raw);
		expectAttachments(f.policy, f.root, child, roles, [adopted], { sphere: "clients", roles });
	} finally { f.close(); }
}), 120_000);

for (const flavor of ["simul", "spheres"]) test.skipIf(!luau)(`based-on attachment oracle: ${flavor} Edit spheres Undo restores frozen own role`, () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const adopted = adoptedOwner(f), child = f.rel("clients");
		exerciseAdoption(f, adopted);
		for (const name of ["clients", "still-linked"])
			f.apply(f.plan({ op: "new-sphere", name, template: "owner", destination: f.rel(name), createFolder: true }));
		f.apply(f.plan({ op: "break-link", name: "clients" }));
		const roles: Role[] = [{ path: adopted.original, role: "own" }];
		expectAttachments(f.policy, f.root, child, roles, [adopted]);
		const exe = f.rel(".bun/bin/bun");
		fs.mkdirSync(path.dirname(exe), { recursive: true });
		fs.symlinkSync(process.execPath, exe);
		function cli(args: string[], bytes?: string) {
			const result = Bun.spawnSync(args, { env: f.env, stdin: bytes === undefined ? "ignore" : Buffer.from(bytes), timeout: HANG_MS });
			assert(result.success, result.stderr.toString() || result.stdout.toString());
			return result.stdout.toString();
		}
		function publish(draft: string) {
			const before = read(f.policy);
			const pending = write(f.rel("edit.json"), draft);
			cli(["/bin/sh", writer, f.policy, `${f.policy}.lock`, pending, "present", resolver], before);
		}
		const view = [process.execPath, resolver, "--resolve"];
		const initial = cli(view, read(f.policy)), edit = [luau!, sheet, "-a", initial, f.root];
		trace.push("break clients link to adopted owner; leave another link live", "Edit spheres removes the frozen own bundle");
		publish(cli([...edit, "", "", adopted.original, flavor]));
		expectAttachments(f.policy, f.root, child, []);
		const published = read(f.policy);
		const later = f.raw(), sim = later.editors.simul as Raw, id = f.readRow("clients").template_id as string;
		(sim.bundle_sources as Raw)[id] = [{ role: "extra", path: adopted.original }];
		trace.push("a later hand edit changes only the frozen source record");
		json(f.policy, later);
		const edited = read(f.policy);
		const refused = Bun.spawnSync([...edit, published, cli(view, edited), adopted.original, flavor], { env: f.env, timeout: HANG_MS });
		assert(!refused.success);
		assert.match(refused.stderr.toString(), /The spheres file changed/);
		assert.equal(read(f.policy), edited);
		write(f.policy, published);
		trace.push("Undo Edit spheres through the shell writer");
		publish(cli([...edit, published, cli(view, published), adopted.original, flavor]));
		expectAttachments(f.policy, f.root, child, roles, [adopted], { sphere: "clients", roles });
	} finally { f.close(); }
}), 120_000);
