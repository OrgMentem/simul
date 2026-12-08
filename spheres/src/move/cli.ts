import * as fs from "node:fs";
import * as path from "node:path";
import { Usage, takeFlag, takeOpt, noMore } from "../cli-args";
import { applyMove, busyMove, enrollMove, executionId, recoverMove, sealMove, statusMove, storedMovePlan, validatedPlan, type Journal, type Result } from "./apply.ts";
import { checkPlan, makePlan, type PlanSteps } from "./plan.ts";
import { envPath, type SphereContext } from "./common.ts";

function report(journal: Result & Pick<Journal, "session_snapshot">) {
	const { session_snapshot: _snapshot, ...result } = journal;
	return result;
}

export async function cmdMove(args: string[]): Promise<number> {
	const sub = args.shift();
	takeFlag(args, "--json");
	function required(flag: string): string {
		const value = takeOpt(args, flag);
		if (!value) throw new Usage(`${flag} is required`);
		return value;
	}
	function jsonFile(file: string): unknown {
		return JSON.parse(fs.readFileSync(file === "-" ? 0 : file, "utf8"));
	}
	function sphereContext(): SphereContext {
		const sphere = takeOpt(args, "--sphere"), folder = takeOpt(args, "--projects-folder");
		if ((sphere !== undefined || folder !== undefined) && (!sphere || !folder))
			throw new Usage("--sphere and --projects-folder are required together");
		return { sphere: sphere ?? null, projects_folder: folder ? envPath(folder) : null };
	}
	let result: unknown;
	switch (sub) {
		case "plan": {
			const from = required("--from"), to = required("--to");
			const file = takeOpt(args, "--projects"), search = takeOpt(args, "--search-ms"), progressFile = takeOpt(args, "--progress");
			const context = sphereContext();
			noMore(args);
			const projects = file ? jsonFile(file) : [];
			if (!Array.isArray(projects) || projects.some(p => typeof p !== "string" || !p))
				throw new Usage("--projects must name a JSON array of folder paths");
			const searchMs = search === undefined ? undefined : Number(search);
			if (searchMs !== undefined && !(Number.isInteger(searchMs) && searchMs >= 0 && searchMs <= 30000))
				throw new Usage("--search-ms must be a whole number of milliseconds from 0 to 30000");
			// The sheet reads this file while the plan runs; a rename keeps each read whole.
			const progress = progressFile ? (steps: PlanSteps) => {
				const temp = `${progressFile}.${process.pid}`;
				try { fs.writeFileSync(temp, JSON.stringify(steps)); fs.renameSync(temp, progressFile); } catch { /* the sheet keeps the steps it has */ }
			} : undefined;
			result = await makePlan(from, to, projects, context, { searchMs, progress });
			break;
		}
		case "apply": {
			const journal = takeOpt(args, "--journal");
			const request = takeOpt(args, "--request");
			if (request !== undefined) executionId(request);
			const id = takeOpt(args, "--exec-id") ?? (journal && path.basename(journal, ".json"));
			if (!id) throw new Usage("--exec-id is required");
			if (!enrollMove(id)) {
				const { journal: saved, resume } = busyMove(id);
				result = { ...(saved && report(saved)), version: 1, exec_id: id, outcome: "pending", moved: false, refused: "moves_locked", resume };
				break;
			}
			const planFile = takeOpt(args, "--plan"), context = sphereContext();
			const only: string[] = [];
			for (let i = args.indexOf("--only"); i >= 0; i = args.indexOf("--only")) {
				let end = i + 1;
				while (end < args.length && !args[end].startsWith("--")) end++;
				if (end === i + 1) throw new Usage("--only needs a change id");
				only.push(...args.splice(i, end - i).slice(1));
			}
			noMore(args);
			if (!planFile && !only.length) throw new Usage("--plan is required for a new move");
			const plan = planFile ? validatedPlan(jsonFile(planFile)) : storedMovePlan(id, only.every(change => change.startsWith("release:")));
			if ((!only.length || context.sphere !== null) &&
				(context.sphere !== plan.sphere || context.projects_folder !== plan.projects_folder))
				throw new Usage("The sphere context does not match the move plan");
			result = report(await applyMove(plan, id, only, journal, request));
			break;
		}
		case "check": {
			const file = takeOpt(args, "--plan"), id = takeOpt(args, "--exec-id");
			noMore(args);
			if ((!file && !id) || (file && id)) throw new Usage("Provide one of --plan or --exec-id");
			result = checkPlan(file ? validatedPlan(jsonFile(file)) : storedMovePlan(id!));
			break;
		}
		case "status": {
			const id = required("--exec-id");
			noMore(args);
			const status = statusMove(id);
			result = { ...status, journal: status.journal && report(status.journal) };
			break;
		}
		case "seal": case "recover": {
			const id = required("--exec-id");
			const confirmation = sub === "recover" ? takeOpt(args, "--confirm") : undefined;
			const request = sub === "recover" ? takeOpt(args, "--request") : undefined;
			if (request !== undefined) executionId(request);
			if (confirmation !== undefined && !/^[a-f0-9]{64}$/.test(confirmation))
				throw new Usage("--confirm needs the recovery evidence digest");
			noMore(args);
			if (sub === "seal") {
				const status = sealMove(id);
				result = { ...status, journal: status.journal && report(status.journal) };
			} else {
				const recovered = await recoverMove(id, confirmation, request);
				result = "busy" in recovered ? recovered : report(recovered);
			}
			break;
		}
		default: throw new Usage("move plan|apply|check|status|seal|recover");
	}
	console.log(JSON.stringify(result));
	return 0;
}
