// Used only as read-cli.ts in the two screenshot sandboxes. No real sources or files.
import fs from "node:fs";

type Item = { kind: string; name: string; tokens: number };
type Bundle = { key: string; label: string; kind: string; spheres: string[]; items: Item[] };
type Update = { id: string; before: string; after: string; skill: string; path: string; script: boolean };
const input: { spheres: string[]; bundles: Bundle[]; updates: Update[] } =
	JSON.parse(fs.readFileSync(new URL("../../kit-proactive-fixture.json", import.meta.url), "utf8"));
const home = process.env.HOME!;
const names: string[] = input.spheres;
const project = (sphere: string) => `${home}/${sphere}`;
const root = (key: string) => key === "studio" || key === "storefront" || key === "docs" || key === "lab"
	? `${project(names.find(name => name.toLowerCase() === key)!)}/.agents` : `${home}/kit/${key}`;
const skillPath = (bundle: string, name: string) => `${root(bundle)}/skills/${name}/SKILL.md`;
const learned = "review-visual-diffs";
const statePath = `${home}/moved`;
const act = (verb: string, label: string, request = {}) => ({ verb, label, request });
const source = input.updates.map(update => ({ id: update.id, bundle: root(update.id),
	name: input.bundles.find(bundle => bundle.key === update.id)!.label,
	remote: `https://example.invalid/${update.id}`, spheres: ["Studio"], commit: update.before,
	ref: { kind: "branch", name: "main" }, setting: "text", login: false,
	pending: { commit: update.after, changes: 1, conflicts: 0 },
	skills: [{ name: update.skill, path: `skills/${update.skill}`, files: [] }] }));
const waiting = source.map((row, i) => ({ kind: "update", bundle: row.bundle,
	sphere: "Studio", urgency: "review", name: row.name, message: i === 0 ? "Script changed" : "Skill instructions changed",
	action: act("review", "Review update", { id: row.id }) }));

function scan(startBudget: number | null) {
	const moved = fs.existsSync(statePath);
	const columns = names.map(name => ({ name, project: project(name), checked: true, bundles: [] as string[],
		cells: {} as Record<string, { state: string; tokens?: number }> }));
	const bundles = [], items = [], notices = [];
	for (const seed of input.bundles) {
		if (moved && seed.key === "learned") continue;
		const bundle = root(seed.key);
		bundles.push({ kind: seed.kind, path: bundle, exists: true });
		const rows = moved && seed.key === "studio" ? [...seed.items, { name: learned, kind: "skill", tokens: 210 }] : seed.items;
		for (const col of columns) if (seed.spheres.includes(col.name)) col.bundles.push(bundle);
		for (const item of rows) {
			const path = item.kind === "skill" ? skillPath(seed.key, item.name)
				: item.kind === "rule" ? `${bundle}/rules/${item.name}.md` : `${bundle}/mcp.json`;
			items.push({ ...item, path, bundle, mtime: seed.kind === "learned" ? 1 : undefined });
			for (const col of columns) if (seed.spheres.includes(col.name)) {
				col.cells[String(items.length)] = { state: "open", tokens: item.tokens };
			}
			const common = { path, bundle, sphere: "Studio", urgency: "warning" };
			if (item.name === "release-check") notices.push({ ...common, kind: "broken-skill", category: "blank-description",
				action: act("open-skill", "Open skill") });
			if (item.name === "deploy") notices.push({ ...common, kind: "rule-secret", line: 17, category: "credential-assignment",
				action: act("review-rule", "Review rule") });
			// Synthetic positive event for the UI. omp does not emit revision evidence today.
			if (item.name === "preview-tools") notices.push({ ...common, kind: "mcp-start-failure", name: item.name,
				action: act("review-server", "View error") });
			if (item.name === learned && !moved) notices.push({ ...common, kind: "learned-skill", skill: learned,
				message: "Learned in projects in Studio", action: act("move-learned", "Review move") });
		}
	}
	const contextCosts = names.map((sphere, i) => ({ sphere, skills: [8, 4, 3, 4][i],
		descriptionTokens: [8760, 1015, 685, 770][i], startTokens: [47260, 12150, 9750, 8900][i], estimateOnly: true }));
	for (const { sphere, startTokens, estimateOnly } of contextCosts) {
		if (startBudget !== null && startTokens > startBudget) notices.push({ kind: "high-context-cost", bundle: root("studio"),
			sphere, startTokens, startBudget, estimateOnly, urgency: "warning", action: act("view-kit", "View in Kit") });
	}
	return { home, columns, bundles, items, notices, contextCosts, startBudget, sdk: { status: "ready" }, sourceSupport: true };
}

function run([verb, arg, ...args]: string[]) {
	if (verb === "apply" || verb === "undo" || (verb === "source" && arg === "skip")) {
		fs.appendFileSync(`${home}/kit-mutations`, `${verb}:${arg}\n`);
	}
	switch (verb) {
		case "--version": return {};
		case "scan": {
			const opt = args.indexOf("--start-budget");
			const value = opt < 0 ? "32000" : args[opt + 1];
			return arg === "--refresh" ? { unchanged: true, sourceSupport: true } : scan(value === "off" ? null : Number(value));
		}
		case "waiting-updates": {
			const notices = args[0]?.endsWith("/design-system") ? waiting : [];
			return { count: notices.length, notices };
		}
		case "move-learned": return { id: "move-draft", op: "move", phase: "planned", effect: "reviewed",
			selection: [{ name: learned }], destination: root("studio"), before: { projects: [] }, after: { projects: [] },
			lostReach: ["Storefront", "Docs", "Lab", "Other"], shadowing: [skillPath("web", learned)], warnings: [] };
		case "apply": fs.writeFileSync(statePath, ""); return { id: "move-draft", op: "move", phase: "done" };
		case "undo": fs.rmSync(statePath); return { id: "undo-draft", parent: "move-draft", op: "move", phase: "done" };
		case "source": {
			const req: { id: string } = JSON.parse(fs.readFileSync(0, "utf8"));
			if (arg === "list") return { sources: source, notices: [], imports: [], spheres: names };
			if (arg === "close") return { closed: true };
			if (arg === "review") {
				const row = source.find(s => s.id === req.id)!;
				const file = input.updates.find(update => update.id === req.id)!;
				return { draft: { id: "source-draft", op: "source-update", phase: "planned", effect: "reviewed",
					source: { ...row, before: row.commit, commit: row.pending.commit, additions: [], unresolved: 0,
						files: [{ key: "changed", status: "changed", skill: file.skill, path: file.path, script: file.script }] } } };
			}
		}
	}
	throw new Error(`Unexpected fixture request: ${verb} ${arg}`);
}

export async function kitReadCli(args: string[]) {
	const reply = run(args);
	console.log(JSON.stringify(args[0] === "waiting-updates" ? reply : { version: 1, ...reply }));
	return 0;
}
if (import.meta.main) process.exitCode = await kitReadCli(process.argv.slice(2));
