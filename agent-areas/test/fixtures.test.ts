import { describe, expect, test } from "bun:test";
import { projectsFolderOf, focusLooks, focusMatches, focusView, knownModes, parseAreasFile, areasFileFrom, seedMerge, which, type Raw } from "../src/index.ts";
import whichF from "../../tests/fixtures/agent-areas/which.json";
import regF from "../../tests/fixtures/agent-areas/areas-file.json";
import focusF from "../../tests/fixtures/agent-areas/focus.json";
import seedF from "../../tests/fixtures/agent-areas/seed.json";
import baseF from "../../tests/fixtures/agent-areas/projects-folder.json";
import modesF from "../../tests/fixtures/agent-areas/focus-modes.json";
import looksF from "../../tests/fixtures/agent-areas/focus-looks.json";

describe("which.json", () => {
	const reg = areasFileFrom(whichF.areas_file, whichF.home);
	for (const c of whichF.cases) test(c.name, () => expect(which(c.anchors, reg, whichF.home)).toEqual(c.expect));
});

describe("areas-file.json", () => {
	for (const c of regF.cases)
		test(c.name, () => {
			const text = c.file === null ? null : typeof c.file === "string" ? c.file : JSON.stringify(c.file);
			const r = parseAreasFile(text, "/Users/u");
			if (!c.expect.present) return expect(r.present).toBe(false);
			if (!r.present) throw new Error("expected present");
			expect({ present: true, owner: r.owner, names: r.areas.map(d => d.name) }).toEqual(c.expect);
		});
});

describe("focus.json", () => {
	const reg = areasFileFrom(focusF.areas_file, "/Users/u");
	for (const c of focusF.resolve) test(c.name, () => expect(focusView(c.file, reg)).toEqual(c.expect));
	for (const c of focusF.matches) test(c.name, () => expect(focusMatches(c.view, c.areas)).toBe(c.expect));
});

describe("focus-modes.json", () => {
	const reg = areasFileFrom(modesF.areas_file, "/Users/u");
	for (const c of modesF.resolve) test(c.name, () => expect(focusView(c.file, reg)).toEqual(c.expect));
	for (const c of modesF.known) test(c.name, () => expect(knownModes(c.file)).toEqual(c.expect));
});

const byName = (r: Raw) => ({ ...r, areas: [...(r.areas as Raw[])].sort((a, b) => String(a.name).localeCompare(String(b.name))) });

describe("focus-looks.json", () => {
	const reg = areasFileFrom(looksF.areas_file, "/Users/u");
	for (const c of looksF.looks) test(c.name, () => expect(focusLooks(c.file)).toEqual(c.expect));
	for (const c of looksF.resolve) test(c.name, () => expect(focusView(c.file, reg)).toEqual(c.expect));
});

describe("seed.json", () => {
	for (const c of seedF.cases)
		test(c.name, () => {
			let raw = c.start as Raw | null;
			let refused = false;
			for (const s of c.steps) {
				if (raw && raw.owner !== "tools") { refused = true; break; }
				raw = seedMerge(raw, s.source as "seed" | "import", s.entries, seedF.home).raw;
			}
			expect(refused).toBe(Boolean((c as { refused?: boolean }).refused));
			expect(byName(raw!)).toEqual(byName(c.expect));
		});
});

describe("projects-folder.json", () => {
	for (const c of baseF.cases)
		test(c.name, () => {
			const r = areasFileFrom({ version: 1, areas: [c.area] }, baseF.home);
			if (!r.present) throw new Error("expected present");
			expect(projectsFolderOf(r.areas[0])).toBe(c.expect.projects_folder);
		});
});
