import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { read } from "./kit-engine-fixture";
import { layout, adopt, recoveryPoints, adoptionPoints, choices } from "./kit-folder-fixture";

// The put-back half of this loop runs in kit-folder-adoption.test.ts, so neither file bounds the release gate.
for (const choice of choices.slice(0, 1)) for (const point of adoptionPoints) test(`${choice} recovers adoption at every journal boundary (${point})`, () => {
	const f = layout();
	try {
		const draft = adopt(f);
		expect(recoveryPoints(draft.steps)).toEqual(adoptionPoints);
		{
			const before = read(f.policy), bytes = read(f.file), info = fs.statSync(f.file);
			expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, point).crash).toBe("SIGKILL");
			if (choice === "finish") {
				f.ok(["recover", draft.id, "finish", "--yes"]);
				expect(fs.realpathSync(f.file)).toBe(path.join(f.destination, "skills/item/SKILL.md"));
				expect(read(f.file)).toBe(bytes);
				f.undo(draft);
			} else if (point === "done") f.undo(draft);
			else f.ok(["recover", draft.id, "put-back", "--yes"]);
			expect(read(f.policy)).toBe(before);
			expect(read(f.file)).toBe(bytes);
			expect(fs.statSync(f.file).ino).toBe(info.ino);
			expect(fs.existsSync(f.destination)).toBe(false);
		}
	} finally { f.close(); }
});
