import { expect, test } from "bun:test";
import { withoutReveal } from "../tools/clear-reveal";

const id = "288230371857793023";
const prefix = `{"tabs":[{"name":"café","focus":${id}}],"active":288230371857793022`;

test("a reconnect keeps the selected tab without repeating the jump or rounding IDs", () => {
	for (const tail of ["}", ',"window":[800,600]}']) {
		const saved = withoutReveal(`${prefix},"reveal":${id}${tail}`, id);
		expect(saved).toBe(prefix + tail);
		expect(withoutReveal(saved!, id)).toBeUndefined();
	}
});

test("an earlier jump cannot erase a later target, even if both round to the same number", () => {
	expect(withoutReveal(`${prefix},"reveal":${id}}`, "288230371857793022")).toBeUndefined();
});

test("a nested reveal belongs to the pane, not the window", () => {
	expect(withoutReveal(`{"pane":{"id":1,"reveal":${id}}}`, id)).toBeUndefined();
	expect(withoutReveal(`{"pane":{"id":1,"reveal":${id}},"reveal":12}`, id)).toBeUndefined();
});
