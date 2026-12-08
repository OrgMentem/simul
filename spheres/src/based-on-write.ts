import * as fs from "node:fs";
import { prepareBasedOn, resolveBasedOn } from "./based-on.ts";
import { parseWriterJson, numericValue } from "./json-text.ts";
import { isMap } from "./spheres-file.ts";
import { rawForWrite } from "./write.ts";

// Called by the shell writer after it has compared the starting text under the lock.
const [, , target, scratch, mode, from, to] = process.argv;
try {
	if (target === "--resolve") {
		const base = parseWriterJson(fs.readFileSync(0, "utf8"));
		if (!isMap(base) || numericValue(base.version) !== 2 || !Array.isArray(base.spheres))
			throw new Error("The current policy is not a version 2 spheres file");
		const { raw, problems } = resolveBasedOn(base);
		console.log(JSON.stringify(raw));
		if (problems.length) {
			console.error(problems.map(p => `${p.code} at ${p.at}`).join("; "));
			process.exitCode = 1;
		}
	} else if (target === "--preview") {
		const { before, after, rename } = JSON.parse(fs.readFileSync(0, "utf8"));
		const base = rawForWrite("Starting policy", before);
		const next = prepareBasedOn(base, rawForWrite("Proposed policy", after), "effective", { rename });
		console.log(JSON.stringify({ before: JSON.stringify(resolveBasedOn(base).raw), after: JSON.stringify(next) }));
	} else {
		const before = mode === "absent" ? null : rawForWrite(target, fs.readFileSync(target, "utf8"));
		const next = prepareBasedOn(before, rawForWrite(scratch, fs.readFileSync(scratch, "utf8")), "effective",
			{ rename: from && to ? [from, to] : undefined });
		fs.writeFileSync(scratch, JSON.stringify(next, null, 2) + "\n");
	}
} catch (error) {
	console.log(error instanceof Error ? error.message : String(error));
	process.exitCode = 1;
}
