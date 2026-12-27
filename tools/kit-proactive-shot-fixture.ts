// Used only as read-cli.ts in the two screenshot sandboxes. No real sources or files.
import fs from "node:fs";

type Item = { kind: string; name: string; tokens: number };
type Bundle = { key: string; label: string; kind: string; spheres: string[]; items: Item[] };
type Update = { id: string; before: string; after: string; skill: string; path: string; script: boolean };
const input: { home: string; spheres: string[]; bundles: Bundle[]; updates: Update[]; part: number } =
	JSON.parse(fs.readFileSync(new URL("../../kit-proactive-fixture.json", import.meta.url), "utf8"));
const home = input.home;
if (!home || home !== process.env.HOME) throw new Error("Kit needs its scratch home");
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
const nextUrl = "https://example.invalid/frontend/next.js.git";
const sourceHint = { tag: "v16.5.1", prefix: ".agents/skills" };
const nextSkill = { name: "next-best-practices", path: ".agents/skills/next-best-practices", files: [] };
const matching = [
	{ sphere: "Studio", projects: [`${project("Studio")}/design-system`, `${project("Studio")}/site`], stacks: ["nextjs"] },
	{ sphere: "Storefront", projects: [`${project("Storefront")}/shop`], stacks: ["nextjs"] },
	{ sphere: "Docs", projects: [`${project("Docs")}/handbook`], stacks: ["nextjs"] },
];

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
			// No line: Review stays in Kit instead of opening a file in a desktop editor.
			if (item.name === "deploy") notices.push({ ...common, kind: "rule-secret", category: "credential-assignment",
				action: act("review-rule", "Review rule") });
			// Synthetic positive event for the UI. omp does not emit revision evidence today.
			if (item.name === "preview-tools") notices.push({ ...common, kind: "mcp-start-failure", name: item.name,
				action: act("review-server", "View error") });
			if (item.name === learned && !moved) notices.push({ ...common, kind: "learned-skill", skill: learned,
				message: "Learned in projects in Studio", action: act("move-learned", "Review move") });
			if (input.part === 2 && item.name === "legacy-webpack") notices.push({ ...common, kind: "unused-skill", skill: item.name,
				urgency: "info", message: "Not read in 30 days", action: act("turn-off", "Deny in that sphere",
					{ op: "deny", path, name: item.name, kind: "skill", spheres: ["Studio"] }) });
		}
	}
	if (input.part === 2) {
		for (const { sphere, projects } of matching) for (const cwd of projects) {
			const dig = { project: cwd, dependency: "next", packageVersion: "16.5.1",
				skills: [{ name: nextSkill.name, path: `${cwd}/node_modules/next/${nextSkill.path}/SKILL.md` }] };
			notices.push({ ...dig, kind: "stack-skills", bundle: root(sphere.toLowerCase()), sphere, urgency: "review",
				message: "next 16.5.1 offers one skill", action: act("review-skills", "Review skills", { ...dig, input: nextUrl, sourceHint }) });
		}
		const project = `${home}/Lab/atlas`;
		const dig = { project, dependency: "@tanstack/react-router", packageVersion: "1.171.0",
			skills: [{ name: "router", path: `${project}/node_modules/@tanstack/react-router/skills/router/SKILL.md` }] };
		notices.push({ ...dig, kind: "stack-skills", bundle: root("lab"), sphere: "Lab", urgency: "review",
			message: "@tanstack/react-router 1.171.0 offers one skill", action: act("review-skills", "Review skills", dig) });
	}
	const contextCosts = names.map((sphere, i) => ({ sphere, skills: [8, 4, 3, 4][i],
		descriptionTokens: [8760, 1015, 685, 770][i], startTokens: [47260, 12150, 9750, 8900][i], estimateOnly: true }));
	for (const { sphere, startTokens, estimateOnly } of contextCosts) {
		if (startBudget !== null && startTokens > startBudget) notices.push({ kind: "high-context-cost", bundle: root("studio"),
			sphere, startTokens, startBudget, estimateOnly, urgency: "warning", action: act("view-kit", "View in Kit") });
	}
	return { home, columns, bundles, items, notices, contextCosts, startBudget, omp: { status: "ready", version: "19.6.1" }, sourceSupport: true };
}

function run([verb, arg, ...args]: string[]) {
	if (verb === "apply" || verb === "undo" || (verb === "source" && arg === "skip")) {
		fs.appendFileSync(`${home}/kit-mutations`, `${verb}:${arg}\n`);
	}
	switch (verb) {
		case "--version": return {};
		case "secret":
			if (arg === "status") return { items: [], findings: [] };
			break;
		case "scan": {
			const opt = args.indexOf("--start-budget");
			const value = opt < 0 ? "32000" : args[opt + 1];
			return arg === "--refresh" ? { unchanged: true, sourceSupport: true } : scan(value === "off" ? null : Number(value));
		}
		case "waiting-updates": {
			const notices = args[0]?.endsWith("/design-system") ? waiting : [];
			return { count: notices.length, notices };
		}
		case "plan": {
			const req = JSON.parse(fs.readFileSync(0, "utf8"));
			if (req.op === "file-in" && req.name === learned && req.learnedSphere === "Studio") {
				return { id: "move-draft", op: "move", phase: "planned", effect: "reviewed",
					selection: [{ name: learned }], destination: root("studio"), before: { projects: [] }, after: { projects: [] },
					lostReach: ["Storefront", "Docs", "Lab", "Other"], shadowing: [skillPath("web", learned)], warnings: [],
					surprises: ["A skill with the same name is already in Web skills."] };
			}
			if (req.op !== "deny" || req.name !== "legacy-webpack" || req.path !== skillPath("studio", req.name) ||
				req.kind !== "skill" || JSON.stringify(req.spheres) !== '["Studio"]') throw new Error("Unexpected deny request");
			const cwd = `${project("Studio")}/design-system`;
			return { id: "deny-draft", op: "deny", phase: "planned", effect: "reviewed",
				surprises: ["The deny also affects other copies of this skill."],
				before: { projects: [{ path: cwd, checked: true, count: 10, tokens: 8760 }] },
				after: { projects: [{ path: cwd, checked: true, count: 9, tokens: 8420 }] },
				selection: [req], steps: [], warnings: [], reach: { item: `skill:${req.name}`, list: "Studio", copies: [],
					spheres: [{ sphere: "Studio", before: { open: true }, after: { open: false } }] } };
		}
		case "apply": fs.writeFileSync(statePath, ""); return { id: "move-draft", op: "move", phase: "done" };
		case "undo": fs.rmSync(statePath); return { id: "undo-draft", parent: "move-draft", op: "move", phase: "done" };
		case "source": {
			const req: { id: string; input?: string; sourceHint?: typeof sourceHint } = JSON.parse(fs.readFileSync(0, "utf8"));
			if (arg === "list") return { sources: source, notices: [], imports: [], spheres: names };
			if (arg === "close") return { closed: true };
			if (arg === "resolve" && req.input === nextUrl && req.sourceHint?.tag === sourceHint.tag && req.sourceHint?.prefix === sourceHint.prefix) {
				return { candidate: "next", name: "Next.js", commit: "d98b4c1", skills: [nextSkill], suggestedSpheres: matching };
			}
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
