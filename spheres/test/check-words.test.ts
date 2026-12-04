import { describe, expect, test } from "bun:test";
import { findWords } from "../scripts/check-words.ts";

describe("the retired names", () => {
	// The examples name the v1 words that the scanner must refuse.
	for (const word of ["Area", "areas", "AGENT_AREAS_TRACE", "agent-areas", "in_area", "readAreasFile", "AREA_LIST"]) {
		test(`reports ${word} in ordinary code`, () => {
			expect(findWords("src/which.ts", `// keep\nconst ${word} = 1\n`)).toEqual([`src/which.ts:2: const ${word} = 1`]);
		});
	}
	test("accepts the cutover names", () => {
		expect(findWords("extension/simul-spheres.ts", "const roots = readSpheresFile(); // SIMUL_SPHERES\n")).toEqual([]);
	});
	test("only the named files may name v1 inputs", () => {
		for (const file of ["src/migrate.ts", "test/migration.test.ts", "tests/fixtures/spheres/migrate.json"])
			expect(findWords(file, '// v1: "areas": []')).toEqual([]);
		expect(findWords("src/future-migration.ts", '// v1: "areas": []')).toHaveLength(1);
	});
});
