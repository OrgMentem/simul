// PROTOTYPE (kit loadout): the Kit CLI for the sandbox, from fixture.json. It
// scans a made-up kit and keeps the writes it applies (turn off, turn on,
// move, remove) in $HOME/kit-loadout-state.json, so a tap shows its result and
// Undo takes it back. No real file outside the fixture HOME is read or written.
import fs from "node:fs";

type Item = { name: string; kind: string; tokens: number; at?: Record<string, string>; notice?: string };
type Bundle = { key: string; root: string; kind: string; spheres: string[]; items: Item[] };
type Ref = { name: string; path: string; kind: string };
type State = { at: Record<string, string>; bundle: Record<string, string>; gone: string[] };
const input: { spheres: string[]; bundles: Bundle[] } =
	JSON.parse(fs.readFileSync(new URL("../../kit-loadout-fixture.json", import.meta.url), "utf8"));
const home = process.env.HOME!;
const statePath = `${home}/kit-loadout-state.json`;
const plansPath = `${home}/kit-loadout-plans.json`;
const load = <T>(path: string, empty: T): T => fs.existsSync(path) ? JSON.parse(fs.readFileSync(path, "utf8")) : empty;
const state = (): State => load(statePath, { at: {}, bundle: {}, gone: [] });
const root = (bundle: Bundle) => `${home}/${bundle.root}`;
const itemPath = (bundle: Bundle, item: Item) => item.kind === "skill" ? `${root(bundle)}/skills/${item.name}/SKILL.md`
	: item.kind === "rule" ? `${root(bundle)}/rules/${item.name}.md`
	: item.kind === "agent" ? `${root(bundle)}/agents/${item.name}.md` : `${root(bundle)}/mcp.json`;
const act = (verb: string, label: string, request = {}) => ({ verb, label, request });

function cell(code: string | undefined, tokens: number) {
	if (!code || code === "open") return { state: "open", tokens };
	if (code === "absent") return undefined;
	if (code.startsWith("deny:")) return { state: "closed", list: code.slice(5) };
	if (code.startsWith("ns:")) return { state: "open", loadedAs: code.slice(3), tokens };
	if (code === "lost") return { state: "closed", reason: `Shadowed by ${home}/.omp/agent/skills/release-train` };
	if (code === "off") return { state: "closed", reason: "Off in its source file" };
	throw new Error(`Unknown cell code ${code}`);
}

// Every item where it is now: its own bundle, or the one a move put it in.
// State keys an item by its first bundle and its name (`id`): two bundles can
// hold items of the same name.
function placed() {
	const s = state();
	const rows: { id: string; bundle: Bundle; item: Item; path: string }[] = [];
	for (const seed of input.bundles) for (const item of seed.items) {
		const id = `${seed.key}/${item.name}`;
		if (s.gone.includes(id)) continue;
		const bundle = input.bundles.find(b => b.key === (s.bundle[id] ?? seed.key))!;
		rows.push({ id, bundle, item, path: itemPath(bundle, item) });
	}
	return { s, rows };
}

function scan() {
	const { s, rows } = placed();
	// acme and life keep their folder names; the others are @ folders.
	const columns = input.spheres.map(name => ({ name, project: `${home}/${name === "acme" || name === "life" ? name : "@" + name}`,
		checked: true, bundles: [] as string[],
		cells: {} as Record<string, unknown> }));
	for (const bundle of input.bundles) for (const col of columns) if (bundle.spheres.includes(col.name)) col.bundles.push(root(bundle));
	const items = [], notices = [];
	for (const bundle of input.bundles) for (const row of rows.filter(r => r.bundle === bundle)) {
		const { id, item, path } = row;
		items.push({ name: item.name, kind: item.kind, tokens: item.tokens, path, bundle: root(bundle),
			mtime: bundle.kind === "learned" ? 1 : undefined });
		for (const col of columns) if (bundle.spheres.includes(col.name)) {
			const value = cell(s.at[`${col.name}\0${id}`] ?? item.at?.[col.name], item.tokens);
			if (value) col.cells[String(items.length)] = value;
		}
		const common = { path, bundle: root(bundle), sphere: "orgmentem", urgency: "warning" };
		if (item.notice === "broken") notices.push({ ...common, kind: "broken-skill", category: "blank-description", action: act("open-skill", "Open skill") });
		if (item.notice === "secret") notices.push({ ...common, kind: "rule-secret", line: 17, category: "credential-assignment", action: act("review-rule", "Review rule") });
		if (item.notice === "mcp-fail") notices.push({ ...common, kind: "mcp-start-failure", name: item.name, action: act("review-server", "View error") });
		if (item.notice === "learned" && bundle.kind === "learned") notices.push({ ...common, kind: "learned-skill", skill: item.name,
			message: "Learned in projects in orgmentem", action: act("move-learned", "Review move") });
	}
	const contextCosts = input.spheres.map(sphere => ({ sphere, skills: 20, descriptionTokens: 4200, startTokens: 18000, estimateOnly: true }));
	return { home, columns, bundles: input.bundles.map(b => ({ kind: b.kind, path: root(b), exists: true })), items, notices,
		contextCosts, startBudget: 32000, omp: { status: "ready", version: "19.6.1" }, sourceSupport: true };
}

type Plan = { id: string; op: string; refs: Ref[]; spheres?: string[]; destination?: string; list?: string };
// Kit's draft request (lib/kit_write.luau item_request, picks_request), read from stdin.
type PlanRequest = Partial<Ref> & { op: string; items?: Ref[]; spheres?: string[]; destination?: string; list?: string };

function plan(req: PlanRequest) {
	const refs: Ref[] = req.items ?? (req.name ? [{ name: req.name, path: req.path ?? "", kind: req.kind ?? "skill" }] : []);
	const plans: Record<string, Plan> = load(plansPath, {});
	const id = `draft-${Object.keys(plans).length + 1}`;
	const op = req.op === "move-learned" ? "move" : req.op;
	const destination = req.op === "move-learned" ? root(input.bundles.find(b => b.key === "orgmentem")!) : req.destination;
	plans[id] = { id, op, refs, spheres: req.spheres, destination, list: req.list };
	fs.writeFileSync(plansPath, JSON.stringify(plans));
	const reach = req.spheres ? { item: `${refs[0].kind}:${refs[0].name}`, list: req.list ?? "kit", copies: [],
		spheres: req.spheres.map(sphere => ({ sphere, before: { open: op === "deny" }, after: { open: op !== "deny" } })) } : undefined;
	return { id, op, phase: "planned", effect: "reviewed", surprises: [], before: { projects: [] }, after: { projects: [] },
		selection: refs, destination, reach, steps: [], warnings: [] };
}

function apply(id: string) {
	const plans: Record<string, Plan> = load(plansPath, {});
	const p = plans[id];
	if (!p) throw new Error(`No draft ${id}`);
	const { s: before, rows } = placed();
	const after: State = JSON.parse(JSON.stringify(before));
	for (const ref of p.refs) {
		const id = rows.find(row => row.path === ref.path && row.item.name === ref.name)?.id;
		if (!id) throw new Error(`No item ${ref.name} at ${ref.path}`);
		if (p.op === "deny") for (const sphere of p.spheres ?? []) after.at[`${sphere}\0${id}`] = "deny:kit";
		else if (p.op === "lift") for (const sphere of p.spheres ?? []) after.at[`${sphere}\0${id}`] = "open";
		else if (p.op === "move") after.bundle[id] = input.bundles.find(b => root(b) === p.destination)?.key ?? after.bundle[id];
		else if (p.op === "remove" || p.op === "delete") after.gone.push(id);
		else throw new Error(`The fixture cannot apply ${p.op}`);
	}
	fs.writeFileSync(`${home}/kit-loadout-undo-${id}.json`, JSON.stringify(before));
	fs.writeFileSync(statePath, JSON.stringify(after));
	return { id, op: p.op, phase: "done" };
}

function undo(id: string) {
	const saved = `${home}/kit-loadout-undo-${id}.json`;
	if (fs.existsSync(saved)) fs.renameSync(saved, statePath);
	const plans: Record<string, Plan> = load(plansPath, {});
	return { id: `undo-${id}`, parent: id, op: plans[id]?.op ?? "change", phase: "done" };
}

function run(args: string[]) {
	// Kit adds flags (--json, --yes, --view, an effect); the verb leads, and a draft id or a word follows.
	const verb = args[0];
	const words = args.slice(1).filter(word => !word.startsWith("-"));
	const arg = words.find(word => /^draft-\d+$/.test(word)) ?? words[0];
	switch (verb) {
		case "--version": return {};
		// A refresh scans again: a write here changes what the scan says.
		case "scan": return scan();
		case "waiting-updates": return { count: 0, notices: [] };
		case "plan": return plan(JSON.parse(fs.readFileSync(0, "utf8")) as PlanRequest);
		case "move-learned": return plan({ op: "move-learned", name: process.argv[process.argv.indexOf("--skill") + 1], kind: "skill" });
		case "apply": return apply(arg);
		case "undo": return undo(arg);
		// After a reload Kit asks after its last write: done when applied, else nothing to finish.
		case "recover": {
			const plans: Record<string, Plan> = load(plansPath, {});
			return { id: arg, op: plans[arg]?.op ?? "change", phase: fs.existsSync(`${home}/kit-loadout-undo-${arg}.json`) ? "done" : "planned" };
		}
		case "done": return { id: arg, op: "change", phase: "done", closed: true };
		case "source":
			if (arg === "list") return { sources: [], notices: [], imports: [], spheres: input.spheres };
			if (arg === "close") return { closed: true };
	}
	throw new Error(`The fixture has no reply for: ${verb} ${arg ?? ""}`);
}

export async function kitReadCli(args: string[]) {
	fs.appendFileSync(`${home}/kit-loadout-calls.log`, `${args.join(" ")}\n`);
	const reply = run(args);
	console.log(JSON.stringify(args[0] === "waiting-updates" ? reply : { version: 1, ...reply }));
	return 0;
}
if (import.meta.main) process.exitCode = await kitReadCli(process.argv.slice(2));
