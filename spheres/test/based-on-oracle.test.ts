import assert from "node:assert/strict";
import * as fs from "node:fs";
import { test } from "bun:test";
import { normalize } from "../src/paths";
import { cases, cycleSequence, drive, graphSequence, outsideSequence, runCases } from "./based-on-oracle";
import { json, read, write } from "./kit-engine-fixture";

const { start, count } = cases(undefined, 10);
test("based-on oracle: seeded graph and policy operations", () => runCases(start, count, graphSequence), 600_000);
test("based-on oracle: named cycle refusals", () => runCases(start, Math.min(count, 8), cycleSequence));
const outside = cases("SIMUL_BASED_ON_OUTSIDE_CASES", 10);
test("based-on oracle: seeded outside edits", () => runCases(outside.start, outside.count, outsideSequence), 600_000);

// These are external kill points, not thrown exceptions. Restart the real CLI
// for recovery; the journal and the bytes on disk are the only surviving state.
const publish = ["pending", ...[0, 1].flatMap(i => ["intent", "prepared", "staged", "effect", "receipt"].map(at => `${at}:${i}`)), "done"];
const rollback = ["pending", "intent:0", "effect:0", "receipt:0", "intent:1", "prepared:1", "staged:1", "effect:1", "receipt:1", "done"];

// One test per case: each case restarts the CLI four to six times, so the whole
// sweep in one test outlasts the gate's limit under load.
for (const [operation, boundaries] of [["apply", publish], ["undo", rollback]] as const) for (let index = 0; index < 2 * boundaries.length; index++) {
	test(`based-on oracle: ${operation} boundaries, Finish or Put back (${index < boundaries.length ? "" : "Finish killed at "}${boundaries[index % boundaries.length]})`, () => runCases((start + index) >>> 0, 1, (seed, trace) => {
		const point = boundaries[index % boundaries.length];
		const restart = index >= boundaries.length;
		const f = drive();
		try {
			const destination = f.rel("child");
			const before = read(f.policy);
			const request = { op: "new-sphere", name: "child", destination, template: "a", createFolder: true };
			const planned = f.crash(["plan", "-"], request);
			assert.equal(planned.status, 0, planned.reply?.refused);
			const plan = planned.reply!;
			assert.equal(read(f.policy), before);
			assert.equal(plan.steps.length, 2);
			const command = operation === "apply" ? ["apply", plan.id, plan.effect, "--yes"] : ["undo", plan.id, "--yes"];
			let published: string | undefined;
			if (operation === "undo") {
				const result = f.crash(["apply", plan.id, plan.effect, "--yes"]);
				assert.equal(result.status, 0, JSON.stringify(result.reply));
				published = read(f.policy);
			}
			trace.push(`plan linked child with folder → kill ${operation} at ${restart ? "pending" : point}`);
			const interrupted = f.crash(command, undefined, restart ? "pending" : point);
			assert.equal(interrupted.crash, "SIGKILL", JSON.stringify(interrupted.reply));
			if (restart) {
				const ticket = f.ok(["recover", plan.id]);
				const id = operation === "undo" ? ticket.undo! : plan.id;
				trace.push(`kill Finish at ${point}`);
				const stopped = f.crash(["recover", id, "finish", "--yes"], undefined, point);
				assert.equal(stopped.crash, "SIGKILL", JSON.stringify(stopped.reply));
			}
			const state = f.ok(["recover", plan.id]);
			const target = (operation === "undo" && state.undo) || plan.id;
			const recovery = target === plan.id ? state : f.ok(["recover", target]);
			const actions = recovery.actions ?? [];
			if (recovery.phase === "pending") assert(actions.length > 0, "No action offered for interrupted publication");
			if (point === "receipt:0" || operation === "apply" && point === "pending")
				assert(actions.includes("put-back"), "The completed steps can be put back");
			const putBack = seed % 2 === 0 && actions.includes("put-back");
			if (putBack) {
				trace.push("choose Put back");
				f.ok(["recover", target, "put-back", "--yes"]);
				assert.equal(read(f.policy), operation === "apply" ? before : published);
				assert.equal(fs.existsSync(destination), operation === "undo");
			} else {
				trace.push("choose Finish");
				f.ok(["recover", target, "finish", "--yes"]);
				if (operation === "apply") {
					assert.equal(normalize(f.readRow("child").projects_folder, f.root), destination);
					assert.deepEqual(f.readRow("child").bundles, [f.rel("ap/.agents"), f.a]);
					assert.equal(fs.existsSync(destination), true);
					f.ok(["undo", plan.id, "--yes"]);
				}
				assert.equal(read(f.policy), before);
				assert.equal(fs.existsSync(destination), false);
			}
			assert.deepEqual(fs.readdirSync(f.root).filter(name => name.startsWith(".kit-held-")), []);
		} finally { f.close(); }
	}));
}

const returnBoundaries = ["pending", "intent:0", "effect:0", "receipt:0", "done"];
for (const [index, point] of returnBoundaries.entries()) test(`based-on oracle: Put back survives a crash at every folder return boundary (${point})`, () => runCases((start + index) >>> 0, 1, (seed, trace) => {
	const f = drive();
	try {
		const folder = f.rel("child"), before = read(f.policy);
		const plan = f.plan({ op: "new-sphere", name: "child", destination: folder, template: "a", createFolder: true });
		f.apply(plan);
		const approved = read(f.policy), inode = fs.statSync(folder).ino;
		trace.push("create linked child", "kill Undo after staging folder");
		const undo = f.crash(["undo", plan.id, "--yes"], undefined, "receipt:0");
		assert.equal(undo.crash, "SIGKILL", JSON.stringify(undo.reply));
		const id = f.ok(["recover", plan.id]).undo!;
		assert(f.ok(["recover", id]).actions?.includes("put-back"));
		trace.push(`kill Put back at ${point}`, "Finish the folder return");
		const stopped = f.crash(["recover", id, "put-back", "--yes"], undefined, point);
		assert.equal(stopped.crash, "SIGKILL", JSON.stringify(stopped.reply));
		const recovery = f.ok(["recover", id]);
		assert(recovery.actions?.includes("finish"));
		f.ok(["recover", id, "finish", "--yes"]);
		assert.equal(fs.statSync(folder).ino, inode, "Recovery created a different directory");
		assert.equal(read(f.policy), approved);
		f.ok(["undo", plan.id, "--yes"]);
		assert.equal(read(f.policy), before);
		assert.equal(fs.existsSync(folder), false);
	} finally { f.close(); }
}));

test("based-on oracle: a new policy owner cannot inherit an approval", () => {
	const f = drive();
	try {
		const plan = f.plan({ op: "new-sphere", name: "child", destination: f.rel("child"), template: "a", createFolder: true });
		json(f.policy, { ...f.raw(), owner: "hand" });
		const hand = read(f.policy);
		const response = f.cli(["apply", plan.id, plan.effect, "--yes"]);
		assert.equal(response.status, 1);
		assert.match(response.reply.refused!, /owner|hand|permission/i);
		assert.equal(read(f.policy), hand);
		assert.equal(fs.existsSync(f.rel("child")), false);
	} finally { f.close(); }
});

test("based-on oracle: folder-only recovery does not need write access to policy", () => runCases(start, 1, (seed, trace) => {
	const f = drive();
	try {
		const destination = f.rel("child");
		const plan = f.plan({ op: "new-sphere", name: "child", destination, template: "a", createFolder: true });
		f.apply(plan);
		trace.push("create linked child and folder", "kill Undo after policy receipt and journal done");
		const stopped = f.crash(["undo", plan.id, "--yes"], undefined, "done");
		assert.equal(stopped.crash, "SIGKILL", JSON.stringify(stopped.reply));
		const undo = f.ok(["recover", plan.id]).undo!;
		assert(undo);
		const data = f.raw();
		assert(!data.spheres.some(row => row.name === "child"), "The inverse policy step has not completed");
		json(f.policy, { ...data, owner: "hand" });
		const hand = read(f.policy);
		trace.push("outside changes owner to hand", "Finish folder cleanup");
		f.ok(["recover", undo, "finish", "--yes"]);
		assert.equal(read(f.policy), hand);
		assert.equal(fs.existsSync(destination), false);
		assert.deepEqual(fs.readdirSync(f.root).filter(name => name.startsWith(".kit-held-")), []);
	} finally { f.close(); }
}));

test("based-on oracle: cleanup protects references of a new sphere with a reused name", () => runCases(start, 1, (seed, trace) => {
	const f = drive();
	try {
		const destination = f.rel("child");
		const plan = f.plan({ op: "new-sphere", name: "child", destination, template: "a", createFolder: true });
		f.apply(plan);
		trace.push("create linked child and folder", "kill Undo after inverse policy receipt");
		const stopped = f.crash(["undo", plan.id, "--yes"], undefined, "receipt:1");
		assert.equal(stopped.crash, "SIGKILL", JSON.stringify(stopped.reply));
		const undo = f.ok(["recover", plan.id]).undo!;
		const seen = f.raw();
		assert(!seen.spheres.some(row => row.name === "child"), "The inverse policy step has not completed");
		seen.spheres.push({ name: "child", projects_folder: destination, template_id: "00000000-0000-4000-8000-000000000029" });
		json(f.policy, seen);
		const reused = read(f.policy);
		trace.push("outside adds a different child with the same name and folder", "Finish Cleanup");
		const response = f.cli(["recover", undo, "finish", "--yes"]);
		assert.equal(read(f.policy), reused, "Recovery changed the new sphere");
		if (response.status === 0) {
			assert((response.reply.keptFolders?.length ?? 0) > 0 || fs.existsSync(destination), "Recovery removed a folder the new sphere references");
		} else {
			assert(response.reply.refused?.includes(destination) || response.reply.refused?.includes("child"), response.reply.refused);
			const actions = f.ok(["recover", undo]).actions;
			assert(actions?.length, "Recovery refused and no action remained");
		}
	} finally { f.close(); }
}));

test("based-on oracle: a competing write leaves an actionable publication conflict", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const folder = f.rel("child");
		const request = { op: "new-sphere", name: "child", destination: folder, template: "a", createFolder: true };
		const planned = f.crash(["plan", "-"], request);
		assert.equal(planned.status, 0, planned.reply?.refused);
		const plan = planned.reply!;
		trace.push("plan linked child", "kill Apply after creating its folder");
		const stopped = f.crash(["apply", plan.id, plan.effect, "--yes"], undefined, "receipt:0");
		assert.equal(stopped.crash, "SIGKILL", JSON.stringify(stopped.reply));
		const data = f.raw();
		data.spheres.push({ name: "child", projects_folder: f.rel("rival"), deny: ["another-window"] });
		data.lists = { "another-window": { items: ["tool:write"] } };
		json(f.policy, data);
		const competing = read(f.policy);
		trace.push("outside creates a different child", "Finish");
		const result = f.cli(["recover", plan.id, "finish", "--yes"]);
		assert.equal(result.status, 1);
		assert.match(result.reply.refused!, /child|spheres\.json/);
		assert.equal(read(f.policy), competing, "Finish overwrote the competing writer");
		const ticket = f.ok(["recover", plan.id]);
		assert(ticket.actions?.includes("keep"), "The operator cannot keep the other window's write");
		trace.push("Keep the competitor's policy and the created folder");
		f.ok(["recover", plan.id, "keep", "--yes"]);
		assert.equal(read(f.policy), competing);
		assert(fs.statSync(folder).isDirectory());
		assert.equal(f.ok(["recover", plan.id]).phase, "kept");
	} finally { f.close(); }
}));

const chez = Bun.which("chezmoi");

function enrollPolicy(f: ReturnType<typeof drive>) {
	const root = f.rel("chez-source"), destination = f.rel("config");
	const config = { binary: chez, source: root, destination, config: write(f.rel("chez-conf/config.toml"), ""),
		state: f.rel("chez-state.db"), cache: f.rel("chez-cache") };
	const source = json(f.rel("chez-source/simul/spheres.json"), { version: 2, owner: "hand", lists: {}, spheres: f.spheres });
	const init = Bun.spawnSync([chez!, "-S", root, "-D", destination, "-c", config.config,
		"--persistent-state", config.state, "--cache", config.cache, "--refresh-externals=never", "--no-tty",
		"apply", "--error-on-conflict"], { env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
	assert(init.success, init.stderr.toString());
	f.ok(["consent", "grant", "--yes"], { kind: "chezmoi", target: f.policy, source, exact: true, config });
	return source;
}

for (const cut of ["receipt:1", "intent:2"]) test.skipIf(!chez)(`new sphere Put back restores an undeployed chezmoi source (${cut})`, () => {
	const f = drive();
	try {
		const source = enrollPolicy(f), before = read(source), folder = f.rel("child");
		const reviewed = f.crash(["plan", "-"], { op: "new-sphere", name: "child", destination: folder, template: "a", createFolder: true });
		assert.equal(reviewed.status, 0, reviewed.reply?.refused);
		const plan = reviewed.reply!;
		assert.deepEqual(plan.steps.map(step => step.type), ["mkdir", "patch", "deploy"]);
		const stopped = f.crash(["apply", plan.id, plan.effect, "--yes"], undefined, cut);
		assert.equal(stopped.crash, "SIGKILL", stopped.reply?.refused);
		assert.notEqual(read(source), before);
		assert.equal(read(f.policy), before);
		assert(f.ok(["recover", plan.id]).actions?.includes("put-back"));
		// Stop the inverse after it publishes the old source, before its receipt.
		const inverse = f.crash(["recover", plan.id, "put-back", "--yes"], undefined, "effect:1");
		assert.equal(inverse.crash, "SIGKILL", inverse.reply?.refused);
		f.ok(["recover", plan.id, "finish", "--yes"]);
		assert.equal(read(source), before);
		assert.equal(read(f.policy), before);
		assert(!fs.existsSync(folder));
	} finally { f.close(); }
});

test.skipIf(!chez)("based-on oracle: Put back after a refused chezmoi Undo deploy", () => runCases(start, 1, (_seed, trace) => {
	const f = drive();
	try {
		const source = enrollPolicy(f), folder = f.rel("child");
		const before = read(source);
		const plan = f.plan({ op: "new-sphere", name: "child", destination: folder, template: "a", createFolder: true });
		assert.deepEqual(plan.steps.map(step => step.type), ["mkdir", "patch", "deploy"]);
		f.apply(plan);
		const approved = read(f.policy), inode = fs.statSync(folder).ino;
		assert.equal(read(source), approved);
		trace.push("create linked child through chezmoi", "kill Undo after inverse source patch");
		const stopped = f.crash(["undo", plan.id, "--yes"], undefined, "receipt:1");
		assert.equal(stopped.crash, "SIGKILL", JSON.stringify(stopped.reply));
		const id = f.ok(["recover", plan.id]).undo!;
		assert.equal(read(source), before);
		assert.equal(read(f.policy), approved);
		assert(!fs.existsSync(folder), "Undo has not staged the folder");

		const outside = `${approved}\n`;
		write(f.policy, outside);
		trace.push("edit only deployed policy", "Finish refuses to overwrite deployed policy");
		const failed = f.cli(["recover", id, "finish", "--yes"]);
		assert.equal(failed.status, 1);
		assert.match(failed.reply.refused!, /spheres\.json/);
		assert.equal(read(f.policy), outside);
		assert.equal(read(source), before);

		trace.push("choose Put back");
		const actions = f.ok(["recover", id]).actions;
		const rollback = f.cli(["recover", id, "put-back", "--yes"]);
		assert(actions?.includes("put-back"),
			`The journal offers ${JSON.stringify(actions)}; Put back says: ${rollback.reply.refused}`);
		assert.equal(rollback.status, 0, rollback.reply.refused);
		assert.equal(read(source), approved, "Put back did not restore the chezmoi source");
		assert.equal(read(f.policy), outside, "Put back overwrote the deployed edit");
		assert.equal(fs.statSync(folder).ino, inode, "Put back did not return the original folder");
		assert.deepEqual(fs.readdirSync(f.root).filter(name => name.startsWith(".kit-held-")), []);
	} finally { f.close(); }
}));
