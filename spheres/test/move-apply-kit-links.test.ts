import * as fs from "node:fs";
import * as path from "node:path";
import { afterEach, expect, test } from "bun:test";
import { cli, fixture, put, type Fixture } from "./move-fixture.ts";
import { kitCommand } from "./move-apply-fixture.ts";
import type { Journal } from "../src/move/apply.ts";
import type { Plan } from "../src/move/common.ts";
import { withJournal } from "../src/kit/journal";
import { skill } from "./kit-engine-fixture.ts";
import { planStartup } from "../src/plan.ts";
import { readSpheresFile } from "../src/spheres-file.ts";
import { HANG_MS } from "./scratch.ts";

let f: Fixture | undefined;
afterEach(() => { f?.cleanup(); f = undefined; });

test.each(["app", "renamed-store"])("A source rename keeps %s loadable on a host without the source", storeName => {
	f = fixture();
	const clone = path.join(f.root, "kit"), store = path.join(clone, "bundles", storeName), kit = kitCommand(f);
	const item = skill(store, "portable-rule"), to = path.join(path.dirname(f.to), "team");
	fs.mkdirSync(path.join(clone, "shelf"));
	if (storeName !== "app") fs.mkdirSync(path.join(clone, "bundles/.attach", storeName), { recursive: true });
	const raw = { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.search, bundles: [f.from] }],
		editors: { simul: { kit_folder: clone, adopted_bundles: { [storeName]: { source: f.from, entries: ["skills"] } } } } };
	put(f.spheres, JSON.stringify(raw, null, 2) + "\n");
	kit(["init", "--existing", clone, "--yes"]);
	const original = fs.readFileSync(f.spheres);
	const forward = f.json<Plan>(["plan", "--from", f.from, "--to", to]);
	expect(f.apply(forward, "source-name")).toMatchObject({ outcome: "success", failed: [] });
	const view = planStartup({ spheresFile: readSpheresFile(f.spheres, f.home), home: f.home,
		anchors: [f.search], read: () => undefined, refuse: () => null, isDir: p => p !== to && Boolean(fs.statSync(p, { throwIfNoEntry: false })?.isDirectory()),
		pathKey: p => fs.existsSync(p) ? fs.realpathSync(p) : p });
	expect(view.sources.bundles, JSON.stringify({ spheres: view.spheres, warnings: view.warnings, raw: JSON.parse(fs.readFileSync(f.spheres, "utf8")) })).toHaveLength(1);
	const attachment = view.sources.bundles[0].loadPath ?? view.sources.bundles[0].path;
	expect(path.basename(attachment)).toBe("app");
	expect(fs.realpathSync(path.join(attachment, "skills/portable-rule/SKILL.md"))).toBe(item);
	const back = f.json<Plan>(["plan", "--from", to, "--to", f.from]);
	expect(f.apply(back, "return-name")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readFileSync(f.spheres)).toEqual(original);
});

test.each(["ordinary", "after:kit-policy-receipt", "fence:kit"])("A source-only move preserves the attachment and the older init Undo (%s)", point => {
	f = fixture();
	const kit = kitCommand(f);
	const clone = path.join(f.root, "kit"), alias = path.join(f.config, "simul/linked-kit");
	const source = path.join(f.from, "shared"), file = skill(path.join(clone, "bundles/shared"), "cloned");
	const retained = path.join(source, "rules/keep.md");
	put(retained, "Keep these bytes at the source.\n");
	fs.mkdirSync(path.join(clone, "shelf"));
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", bundles: [source] }],
		editors: { simul: { kit_folder: alias, adopted_bundles: { shared: { source, entries: ["skills"],
			keep_source: true, source_entries: ["rules"] } } } } });
	const init = kit(["plan", "-"], { op: "init-existing", destination: clone });
	kit(["apply", init.id, init.effect, "--yes"]);
	const destination = path.join(f.to, "shared");
	const id = "source-only", plan = f.plan(), fence = path.join(f.env.XDG_STATE_HOME, "simul/kit-journal/.folder-move");
	if (point !== "ordinary") {
		const crash = f.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { SIMUL_MOVE_TEST_CRASH: point });
		expect(crash.signal).toBe("SIGKILL");
		expect(fs.existsSync(fence)).toBe(true);
		expect(f.json(["status", "--exec-id", id])).toMatchObject({ resume: { state: "blocked" } });
		if (point === "fence:kit") {
			expect(f.json(["seal", "--exec-id", id])).toMatchObject({ journal: { outcome: "refused" }, resume: { state: "blocked" } });
			expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "refused", resume: { state: "allowed" } });
			expect(fs.existsSync(fence)).toBe(false);
			expect(fs.existsSync(destination)).toBe(false);
			expect(f.callsCount()).toBe(0);
		} else {
			const bytes = fs.readFileSync(f.spheres);
			expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [], resume: { state: "allowed" } });
			expect(fs.readFileSync(f.spheres)).toEqual(bytes);
			expect(fs.existsSync(fence)).toBe(false);
			expect(f.callsCount()).toBe(1);
		}
	}
	if (point !== "after:kit-policy-receipt")
		expect(f.apply(plan, "source-complete")).toMatchObject({ outcome: "success", failed: [], resume: { state: "allowed" } });
	const policy = JSON.parse(fs.readFileSync(f.spheres, "utf8"));
	expect(policy.editors.simul.kit_folder).toBe(alias);
	expect(policy.spheres[0].bundles).toEqual([destination]);
	expect(policy.editors.simul.adopted_bundles.shared.source).toBe(destination);
	expect(fs.realpathSync(path.join(destination, "skills/cloned/SKILL.md"))).toBe(file);
	kit(["undo", init.id, "--yes"]);
	expect(fs.existsSync(path.join(destination, "skills"))).toBe(false);
	expect(fs.existsSync(alias)).toBe(false);
	expect(fs.readFileSync(path.join(destination, "rules/keep.md"), "utf8")).toBe("Keep these bytes at the source.\n");
	expect(fs.readFileSync(file, "utf8")).toContain("name: cloned");
});

// The link-first case makes two extra Retry calls and verifies a saved failure.
for (const scenario of ["ordinary", "interrupted", "conflict", "conflict after receipt", "parent replaced", "missing", "permission", "loop", "dependent permission",
	"foreign active fence", "foreign completed fence", "destination replaced", "refused rollback", "refused replaced store", "refused link first", "refused provider first", "refused together", "refused neither", "refused crash between"])
test(`settles an outside relay before restoring its dependent Kit link (${scenario})`, () => {
	f = fixture();
	const kit = kitCommand(f), clone = path.join(f.root, "kit"), source = path.join(f.from, ".agents");
	const stored = skill(path.join(clone, "bundles/shared"), "relayed");
	fs.mkdirSync(source);
	fs.mkdirSync(path.join(clone, "shelf"));
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", bundles: [source] }],
		editors: { simul: { kit_folder: clone, adopted_bundles: { shared: { source, entries: ["skills"], keep_source: true } } } } });
	const init = kit(["plan", "-"], { op: "init-existing", destination: clone });
	kit(["apply", init.id, init.effect, "--yes"]);
	const relay = path.join(f.search, "relay"), dependent = path.join(f.from, "via-relay");
	const originalRelay = path.join(source, "skills"), original = path.relative(f.from, relay);
	fs.symlinkSync(originalRelay, relay);
	fs.symlinkSync(original, dependent);
	const to = path.join(path.dirname(f.to), "deeper", "app");
	fs.mkdirSync(path.dirname(to));
	const events = path.join(f.root, "provider-events");
	const conflict = scenario !== "ordinary" && scenario !== "interrupted";
	if (conflict) put(path.join(f.config, "simul/layers/independent"), `#!${process.execPath}
import { appendFileSync } from "node:fs";
const { move } = JSON.parse(await Bun.stdin.text());
if (!move) console.log(JSON.stringify({ simul_layer: 3, label: "Independent", moves: true }));
else {
  if (move.phase !== "plan") appendFileSync(${JSON.stringify(events)}, move.phase + "\\n");
  if (move.phase === "release" && process.env.KEEP_HELD) process.exit(7);
  const moveReply = move.phase === "plan" ? { changes: [], manual: [], holds: true, refuse: null }
    : move.phase === "prepare" ? { held: true } : { released: true };
  console.log(JSON.stringify({ simul_layer: 4, move: moveReply }));
}`, 0o755);
	const plan = f.json<Plan>(["plan", "--from", f.from, "--to", to]);
	const overlapping = scenario.startsWith("foreign ");
	const forward = f.apply(plan, "relay-forward", overlapping ? { KEEP_HELD: "yes" } : {});
	expect(forward).toMatchObject({ outcome: "success", failed: overlapping ? [{ id: "release:independent" }] : [] });
	const back = f.json<Plan>(["plan", "--from", to, "--to", f.from]), id = "relay-back";
	const exact = back.changes.find(row => row.kind === "link" && row.path === path.join(to, "via-relay"));
	expect(exact?.kind === "link" && exact.desired).toBe(original);
	if (overlapping) {
		const point = scenario === "foreign active fence" ? "fence:kit" : "after:kit-policy-receipt";
		const parked = f.cmd(["apply", "--plan", "-", "--exec-id", id], back, { SIMUL_MOVE_TEST_CRASH: point });
		expect(parked.signal, parked.stderr).toBe("SIGKILL");
		const fence = path.join(f.env.XDG_STATE_HOME, "simul/kit-journal/.folder-move"), owner = path.join(f.moves, `${id}.json`);
		const bytes = fs.readFileSync(fence), receipt = fs.readFileSync(owner), policy = fs.readFileSync(f.spheres), calls = f.callsCount();
		expect(JSON.parse(bytes.toString()).file).toBe(owner);
		const older = f.json(["apply", "--exec-id", "relay-forward", "--only", "release:independent"]);
		const movedBack = point === "after:kit-policy-receipt";
		expect(older).toMatchObject({ outcome: "success", failed: [], done: expect.arrayContaining(["release:independent"]),
			resume: { state: "blocked", reasons: movedBack ? [{ id: "move" }, { id: "fence" }] : [{ id: "fence" }] } });
		expect(fs.readFileSync(fence)).toEqual(bytes);
		expect(fs.readFileSync(owner)).toEqual(receipt);
		expect(fs.readFileSync(f.spheres)).toEqual(policy);
		expect(f.callsCount()).toBe(calls);
		expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: point === "fence:kit" ? "refused" : "success", resume: { state: "allowed" } });
		expect(fs.existsSync(fence)).toBe(false);
		// Releasing the hold still works. Only a pane whose original folder
		// remains at the recorded destination can resume there.
		expect(f.json(["status", "--exec-id", "relay-forward"])).toMatchObject({
			resume: movedBack ? { state: "blocked", reasons: [{ id: "move" }] } : { state: "allowed" },
		});
		return;
	}
	if (scenario === "destination replaced") {
		const stopped = f.cmd(["apply", "--plan", "-", "--exec-id", id], back, { SIMUL_MOVE_TEST_CRASH: "after:omp" });
		expect(stopped.signal, stopped.stderr).toBe("SIGKILL");
		const saved = path.join(f.root, "keep"), before = f.json<{ journal: Journal }>(["status", "--exec-id", id]).journal;
		expect(before.kit_bridge?.links?.length).toBeGreaterThan(0);
		const fence = path.join(f.env.XDG_STATE_HOME, "simul/kit-journal/.folder-move");
		const held = fs.readFileSync(fence);
		fs.renameSync(f.from, saved);
		fs.mkdirSync(f.from);
		const request = ["recover", "--exec-id", id, "--request", "try-repair"];
		const refused = f.json<Journal>(request);
		expect(refused).toMatchObject({ outcome: "success", resume: { state: "blocked" }, kit_bridge: before.kit_bridge });
		expect(refused.repairs?.["try-repair"]?.why).toContain(f.from);
		expect(fs.readFileSync(fence)).toEqual(held);
		expect(fs.readdirSync(f.from)).toEqual([]);
		fs.rmdirSync(f.from);
		fs.renameSync(saved, f.from);
		expect(f.json<Journal>(request).repairs).toEqual(refused.repairs);
		expect(f.json(["recover", "--exec-id", id, "--request", "try-again"])).toMatchObject({
			outcome: "success", failed: [], resume: { state: "allowed" },
		});
		expect(f.callsCount()).toBe(2);
		expect(fs.realpathSync(path.join(dependent, "relayed/SKILL.md"))).toBe(stored);
		return;
	}
	if (scenario.startsWith("refused")) {
		put(events);
		const stopped = f.cmd(["apply", "--plan", "-", "--exec-id", id], back, { MOVE_OUTCOME: "refused", SIMUL_MOVE_TEST_CRASH: "after:omp" });
		expect(stopped.signal, stopped.stderr).toBe("SIGKILL");
		const affected = path.join(to, "via-relay"), blockedId = `link:${affected}`, staged = fs.readlinkSync(affected);
		const fence = path.join(f.env.XDG_STATE_HOME, "simul/kit-journal/.folder-move");
		fs.unlinkSync(affected);
		fs.symlinkSync("new-editor-target", affected);
		type Answer = { resume: { state: string; reasons?: { id: string; why: string }[] } };
		const verdict = (answer: Answer, reasons: string[]) => {
			expect(answer.resume?.state).toBe(reasons.length ? "blocked" : "allowed");
			expect(answer.resume.reasons?.map(row => row.id).sort() ?? []).toEqual(reasons.sort());
		};
		const release = "release:independent", hold = scenario !== "refused rollback";
		const status = () => f!.json<Answer>(["status", "--exec-id", id]);
		const recover = () => f!.json<Journal & Answer>(["recover", "--exec-id", id], undefined, { KEEP_HELD: hold ? "yes" : undefined });
		const retry = () => f!.json<Answer>(["apply", "--exec-id", id, "--only", release, "--request", "release-again"]);
		const before = status();
		verdict(before, ["rollback", release, "fence"]);
		for (let attempt = 0; attempt < 2; attempt++) {
			const result = f.json<Journal & Answer>(["recover", "--exec-id", id, "--request", `rollback-${attempt}`], undefined, { KEEP_HELD: hold ? "yes" : undefined });
			expect(result).toMatchObject({ outcome: "refused", kit_bridge: { relayBlocked: blockedId } });
			expect(result.failed.find(row => row.id === blockedId)?.why).toContain(affected);
			expect(status()).toMatchObject({ journal: { repairs: { [`rollback-${attempt}`]: { op: "rollback-retry", why: expect.stringContaining(affected) } } } });
			verdict(result, hold ? [release] : []);
			verdict(status(), hold ? [release] : []);
			expect(fs.readFileSync(events, "utf8")).toBe("prepare\nrelease\n");
			expect(fs.readlinkSync(affected)).toBe("new-editor-target");
			expect(fs.existsSync(fence)).toBe(true);
		}
		if (scenario === "refused replaced store") {
			const saved = clone + "-original", moveFile = path.join(f.moves, id + ".json");
			const why = `The Kit move bridge changed: ${clone}`;
			fs.renameSync(clone, saved); fs.mkdirSync(clone); put(path.join(clone, "keep"), "not the original");
			for (const [token, args, scope] of [
				["kit-check", ["recover"], { op: "rollback-retry" }],
				["release-check", ["apply", "--only", release], { op: "retry", change: release }],
			] as const) {
				const command = [...args, "--exec-id", id, "--request", token];
				withJournal({ dir: path.dirname(fence) }, () => { f!.cmd(command); }, moveFile);
				expect(f.json<{ journal: Journal }>(["status", "--exec-id", id]).journal.repairs?.[token]).toBeUndefined();
				f.cmd(command); // Discard the worker's reply.
				expect(status()).toMatchObject({ journal: { repairs: { [token]: { ...scope, why } } } });
			}
			expect(fs.readFileSync(path.join(clone, "keep"), "utf8")).toBe("not the original");
			fs.renameSync(clone, clone + "-replacement"); fs.renameSync(saved, clone);
			expect(f.json(["recover", "--exec-id", id, "--request", "kit-check"])).toMatchObject({ repairs: { "kit-check": { why } } });
			expect(f.json(["apply", "--exec-id", id, "--only", release, "--request", "release-check"])).toMatchObject({ repairs: { "release-check": { why } } });
			expect(fs.readlinkSync(affected)).toBe("new-editor-target");
			expect(fs.readFileSync(events, "utf8")).toBe("prepare\nrelease\n");
			fs.unlinkSync(affected); fs.symlinkSync(staged, affected);
			expect(f.json(["recover", "--exec-id", id, "--request", "new-check"])).toMatchObject({ kit_bridge: { done: true },
				repairs: { "new-check": { op: "rollback-retry" }, "kit-check": { why } } });
			verdict(retry(), []);
			expect(f.callsCount()).toBe(2);
			return;
		}
		if (scenario === "refused neither") {
			const contents = fs.readFileSync(fence);
			fs.unlinkSync(fence);
			verdict(status(), ["fence", release]);
			put(fence, { ...JSON.parse(contents.toString()), file: path.join(f.moves, "other.json") });
			verdict(status(), ["fence", release]);
			fs.writeFileSync(fence, contents);
			return;
		}
		if (!hold) {
			const original = fs.readFileSync(fence), saved = JSON.parse(original.toString());
			for (const policy of [{ ...saved.policy, from: f.from }, { ...saved.policy, before: {} }]) {
				put(fence, { ...saved, policy });
				verdict(status(), ["fence"]);
			}
			fs.writeFileSync(fence, original);
			verdict(status(), []);
		}
		if (scenario === "refused provider first") verdict(retry(), []);
		fs.unlinkSync(affected);
		if (!exact || exact.kind !== "link") throw new Error("Missing planned link");
		expect(staged).not.toBe(exact.expected);
		fs.symlinkSync(exact.expected, affected);
		if (scenario === "refused together") verdict(retry(), []);
		let result = recover();
		if (scenario === "refused link first" || scenario === "refused crash between") {
			verdict(result, [release]);
			verdict(status(), [release]);
			if (scenario === "refused link first") {
				const command = ["apply", "--exec-id", id, "--only", release, "--request", "release-fails"];
				f.json(command, undefined, { KEEP_HELD: "yes" });
				const first = fs.readFileSync(events, "utf8");
				f.json(command);
				expect(fs.readFileSync(events, "utf8")).toBe(first);
				expect(status()).toMatchObject({ journal: { repairs: { "release-fails": { op: "retry", change: release, why: expect.any(String) } } } });
			}
			if (scenario === "refused crash between") {
				const crash = f.cmd(["apply", "--exec-id", id, "--only", release], undefined, { SIMUL_MOVE_TEST_CRASH: `after:${release}` });
				expect(crash.signal).toBe("SIGKILL");
				verdict(status(), [release]);
				verdict(f.json<Answer>(["recover", "--exec-id", id]), []);
			} else verdict(retry(), []);
			result = recover();
		}
		verdict(result, []);
		expect(result).toMatchObject({ outcome: "refused", failed: [], kit_bridge: { done: true } });
		expect(result.done).not.toContain(blockedId);
		expect(fs.readlinkSync(affected)).toBe(exact.expected);
		expect(fs.realpathSync(path.join(affected, "relayed/SKILL.md"))).toBe(stored);
		expect(fs.existsSync(fence)).toBe(false);
		const releases = scenario === "refused crash between" || scenario === "refused link first" ? 3 : hold ? 2 : 1;
		expect(fs.readFileSync(events, "utf8")).toBe("prepare\n" + "release\n".repeat(releases));
		expect(f.callsCount()).toBe(2); // The forward move and the refused move.
		return;
	}
	if (conflict) {
		put(events);
		const crash = scenario === "conflict after receipt" ? "after:kit-relay-receipt" : "after:omp";
		const stopped = f.cmd(["apply", "--plan", "-", "--exec-id", id], back, { SIMUL_MOVE_TEST_CRASH: crash });
		expect(stopped.signal, stopped.stderr).toBe("SIGKILL");
		const before = fs.readlinkSync(relay), blocked = scenario === "dependent permission" ? dependent : relay;
		let restore: () => void, reason: string;
		if (scenario === "parent replaced") {
			const saved = path.join(f.root, "saved-search"), elsewhere = path.join(f.root, "elsewhere");
			fs.mkdirSync(elsewhere);
			fs.renameSync(f.search, saved);
			fs.symlinkSync(elsewhere, f.search);
			restore = () => { fs.unlinkSync(f!.search); fs.renameSync(saved, f!.search); };
			reason = "no longer names the planned folder";
		} else if (scenario.endsWith("permission")) {
			const parent = path.dirname(blocked), mode = fs.statSync(parent).mode & 0o777;
			fs.chmodSync(parent, mode & ~0o222);
			restore = () => fs.chmodSync(parent, mode);
			reason = "EACCES";
		} else {
			fs.unlinkSync(relay);
			const alternative = scenario === "loop" ? path.basename(relay) : path.join(f.root, "elsewhere");
			if (scenario !== "missing") fs.symlinkSync(alternative, relay);
			restore = () => { if (scenario !== "missing") fs.unlinkSync(relay); fs.symlinkSync(before, relay); };
			reason = scenario === "missing" ? "is not the planned symbolic link"
				: scenario === "conflict after receipt" ? "changed after its repair" : "changed since the plan";
		}
		try {
			const first = f.json<{ outcome: string; done: string[]; failed: { id: string; why: string }[] }>(["recover", "--exec-id", id]);
			expect(first.outcome).toBe("success");
			expect(first.done).toContain("release:independent");
			const failedId = `link:${blocked === dependent ? path.join(to, "via-relay") : blocked}`;
			expect(first.failed.find(row => row.id === failedId)?.why).toContain(reason);
			expect(first.failed.some(row => row.id === "spheres" && row.why.includes(blocked))).toBe(true);
			expect(fs.realpathSync(path.join(dependent, "relayed/SKILL.md"))).toBe(stored);
			expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: first.failed });
			expect(fs.readFileSync(events, "utf8")).toBe("prepare\nrelease\n");
		} finally { restore(); }
		expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readFileSync(events, "utf8")).toBe("prepare\nrelease\n");
	} else if (scenario === "interrupted") {
		const stopped = f.cmd(["apply", "--plan", "-", "--exec-id", id], back, { SIMUL_MOVE_TEST_CRASH: `after:link:${relay}` });
		expect(stopped.signal, stopped.stderr).toBe("SIGKILL");
		expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
	} else expect(f.apply(back, id)).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readlinkSync(relay)).toBe(originalRelay);
	expect(fs.readlinkSync(dependent)).toBe(original);
	expect(fs.realpathSync(path.join(dependent, "relayed/SKILL.md"))).toBe(stored);
}, scenario === "refused link first" ? 12000 : undefined);

test.each(["simul edit", "shell writer"])("%s waits for an interrupted policy and receipt repair", writer => {
	f = fixture();
	const kit = kitCommand(f);
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	kit(["consent", "grant", "-", "--yes"], { target: f.from });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const plan = f.plan(), id = "policy-fence";
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { SIMUL_MOVE_TEST_CRASH: "published:kit-policy" }).signal).toBe("SIGKILL");
	const policy = fs.readFileSync(f.spheres), after = JSON.parse(policy.toString());
	after.user_note = "This came from a different editor";
	const tmp = path.join(f.root, "new-policy"), editor = path.join(f.bin, "write-policy");
	fs.mkdirSync(path.join(f.home, ".bun/bin"), { recursive: true });
	fs.symlinkSync(process.execPath, path.join(f.home, ".bun/bin/bun"));
	put(editor, `#!/bin/sh\ncat '${tmp}' > \"$1\"\n`, 0o700);
	function writePolicy() {
		put(tmp, after);
		return writer === "simul edit" ? Bun.spawnSync([process.execPath, cli, "edit"], { env: { ...f!.env, EDITOR: editor, VISUAL: editor } })
			: Bun.spawnSync(["/bin/sh", path.join(import.meta.dir, "../tools/spheres-write.sh"), f!.spheres, `${f!.spheres}.lock`, tmp, "present"],
				{ env: f!.env, stdin: policy });
	}
	const blocked = writePolicy();
	expect(blocked.success).toBe(false);
	expect(blocked.stdout.toString() + blocked.stderr.toString()).toContain(id);
	expect(fs.readFileSync(f.spheres)).toEqual(policy);
	expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
	expect(writePolicy().success).toBe(true);
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).user_note).toBe(after.user_note);
});

test.each(["success", "wrong"])("The Kit move worker records native %s after its caller dies", async outcome => {
	const d = f = fixture(), kit = kitCommand(d);
	kit(["consent", "grant", "-", "--yes"], { target: d.from });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const plan = d.plan(), id = "worker-owns-receipt", ready = path.join(d.root, "ready"), release = path.join(d.root, "release");
	const child = Bun.spawn([process.execPath, cli, "move", "apply", "--plan", "-", "--exec-id", id, "--json"], {
		env: { ...d.env, MOVE_READY: ready, MOVE_RELEASE: release, MOVE_OUTCOME: outcome }, stdin: new Blob([JSON.stringify(plan)]), stdout: "pipe", stderr: "pipe",
	});
	try {
		// Wait for the real native child and then for its inherited leases.
		const deadline = performance.now() + HANG_MS;
		while (!fs.existsSync(ready) && performance.now() < deadline) await Bun.sleep(10);
		expect(fs.existsSync(ready)).toBe(true);
		child.kill("SIGKILL");
		await child.exited;
		expect(d.json(["recover", "--exec-id", id])).toMatchObject({ busy: true });
		put(release);
		let status;
		do { await Bun.sleep(10); status = d.json<{ live: boolean; journal: Journal }>(["status", "--exec-id", id]); }
		while (status.live && performance.now() < deadline);
		expect(status.live).toBe(false);
		// Both outcomes have the same destination inode. Only the native success
		// receipt proves that omp finished migrating its sessions.
		expect(fs.statSync(d.to).ino.toString()).toBe(plan.source!.ino);
		expect(status.journal.outcome).toBe(outcome === "success" ? "success" : "unknown");
		if (outcome === "success") {
			expect(d.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
			kit(["undo", setup.id, "--yes"]);
			expect(fs.existsSync(d.spheres)).toBe(false);
		} else expect(d.apply(plan, id).outcome).toBe("unknown");
		expect(d.callsCount()).toBe(1);
	} finally { put(release); await child.exited; }
}, 120_000);
