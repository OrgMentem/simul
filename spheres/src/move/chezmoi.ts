import * as path from "node:path";
import { Budget, cmp, run, type Manual } from "./common.ts";

export function chezmoiRows(files: string[]) {
	const budget = new Budget(2000), manual: Manual[] = [];
	const command = process.env.SIMUL_MOVE_TEST_CHEZMOI_BIN ?? Bun.which("chezmoi");
	if (!command) return { budget, manual };
	const env = { ...process.env, LC_ALL: "C" }, seen = new Set<string>();
	for (const file of files.sort(cmp)) {
		if (!budget.left) { budget.expire(file); continue; }
		const r = run([command, "source-path", file], budget.left, { env });
		if (r.status === 1 && r.stderr?.trim() === `chezmoi: ${file}: not managed`) continue;
		const source = r.stdout?.replace(/\r?\n$/, "");
		if (r.status !== 0 || !source || !path.isAbsolute(source) || /[\0\r\n]/.test(source)) {
			if (r.signal === "SIGKILL" || (r.error as NodeJS.ErrnoException | undefined)?.code === "ETIMEDOUT") budget.expire(file);
			else budget.mark(file);
			continue;
		}
		if (seen.has(source)) continue;
		seen.add(source);
		manual.push({ id: `chezmoi:${source}`, kind: "chezmoi", label: "chezmoi", file: source,
			todo: `Change the path in ${source}`, why: "chezmoi apply would put the old path back" });
	}
	return { budget, manual };
}
