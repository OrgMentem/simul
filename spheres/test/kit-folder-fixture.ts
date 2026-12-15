import * as fs from "node:fs";
import * as path from "node:path";
import { fixture, read, skill, write, type Reply } from "./kit-engine-fixture";

export function layout() {
	const f = fixture();
	const own = path.join(f.aProject, ".agents"), file = skill(own, "item");
	const module = write(path.join(own, "extra.ts"), "export default () => {};\n");
	f.grant(own);
	return { ...f, own, file, module, destination: f.rel("config/simul/kit/bundles/a"), applyPlan: (draft: Reply) => f.ok(["apply", draft.id, draft.effect, "--yes"]) };
}

export function adopt(f: ReturnType<typeof layout>) {
	f.applyPlan(f.plan({ op: "setup-folder" }));
	return f.plan({ op: "adopt-bundle", path: f.own });
}

export function checkOriginals(f: { env: NodeJS.ProcessEnv; policy: string; destination: string }, draft: Reply, crash?: string) {
	const cli = path.join(import.meta.dir, "../src/kit/engine/cli.ts");
	const call = `import {checkRetained} from ${JSON.stringify(cli)};
		const [profile, policy, bundle, id] = JSON.parse(process.argv[1]);
		console.log(JSON.stringify(checkRetained(profile, { policy, bundles: new Set([bundle]), adoptions: new Set([id]) })));`;
	return Bun.spawnSync([process.execPath, "-e", call, "--", JSON.stringify([f.env.PI_CODING_AGENT_DIR, JSON.parse(read(f.policy)), f.destination, draft.id])],
		{ env: { ...f.env, SIMUL_KIT_TEST_CRASH: crash } });
}

export function recoveryPoints(steps: Reply["steps"]) {
	return ["pending", ...steps.flatMap(({ type, target }, i) => ["intent", "effect", "receipt",
		...(["stage-tree", "publish-bundle", "patch", "mkdir", "file"].includes(type) ? ["prepared"] : []),
		...(["stage-tree", "patch"].includes(type) || type === "hold-original" && target ? ["staged"] : [])].map(point => `${point}:${i}`)), "done"];
}

// Each boundary and choice is its own test: one test over every boundary started
// five CLI processes per point (44 points) and ran past 59 s in a busy release gate.
// The test checks that the plan still has exactly these boundaries, so a new step
// fails here instead of going untested.
export const adoptionPoints = ["pending", "intent:0", "effect:0", "receipt:0", "prepared:0", "intent:1", "effect:1", "receipt:1", "prepared:1", "staged:1",
	"intent:2", "effect:2", "receipt:2", "prepared:2", "staged:2", "intent:3", "effect:3", "receipt:3", "intent:4", "effect:4", "receipt:4", "prepared:4",
	"intent:5", "effect:5", "receipt:5", "prepared:5", "intent:6", "effect:6", "receipt:6", "intent:7", "effect:7", "receipt:7", "staged:7",
	"intent:8", "effect:8", "receipt:8", "staged:8", "intent:9", "effect:9", "receipt:9", "prepared:9", "staged:9", "done"];
export const cloneInitPoints = ["pending", "intent:0", "effect:0", "receipt:0", "intent:1", "effect:1", "receipt:1", "done"];
export const shelfSetupPoints = ["pending", "intent:0", "effect:0", "receipt:0", "prepared:0", "intent:1", "effect:1", "receipt:1", "prepared:1",
	"intent:2", "effect:2", "receipt:2", "prepared:2", "intent:3", "effect:3", "receipt:3", "intent:4", "effect:4", "receipt:4", "prepared:4", "staged:4", "done"];
// On another disk the Shelf is copied (stage-tree) and the original held (hold-original)
// instead of moved, so the plan has one more step and other boundaries.
export const shelfSetupPointsOtherDisk = ["pending", "intent:0", "effect:0", "receipt:0", "prepared:0", "intent:1", "effect:1", "receipt:1", "prepared:1",
	"intent:2", "effect:2", "receipt:2", "prepared:2", "intent:3", "effect:3", "receipt:3", "prepared:3", "staged:3", "intent:4", "effect:4", "receipt:4",
	"intent:5", "effect:5", "receipt:5", "prepared:5", "staged:5", "done"];
export const firstInitPoints = ["pending", "intent:0", "effect:0", "receipt:0", "prepared:0", "intent:1", "effect:1", "receipt:1", "prepared:1",
	"intent:2", "effect:2", "receipt:2", "intent:3", "effect:3", "receipt:3", "done"];
export const choices = ["finish", "put-back"] as const;

export const otherVolume = process.env.SIMUL_KIT_TEST_OTHER_VOLUME ?? (process.platform === "linux" && fs.existsSync("/dev/shm") ? "/dev/shm" : "");
