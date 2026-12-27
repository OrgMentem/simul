// One made-up home of new-kit-oracle.test.ts, in a process with that home: `bun new-kit-home.ts <seed>`. The line of the
// New agent form (lib/new_kit.luau) mirrors rules of the planner. Here the line has to say what `projectKit` gives the new
// project, and Kit's write has to give the project what the line showed.
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, canonicalSpheresFile } from "../src/anchors";
import { selectRulePolicy } from "../src/kit/deny-policy";
import { skillOrder } from "../src/kit/proactive";
import { projectKit, scanKit } from "../src/kit/scan";
import { itemDecision, skillMatches } from "../src/plan";
import { kitAttachmentPath, projectBundleScope, spheresFileFrom, type Raw } from "../src/spheres-file";

const home = process.env.HOME!, agentDir = process.env.PI_CODING_AGENT_DIR!, repo = path.resolve(import.meta.dir, "../..");
let state = Number(process.argv[2]) | 0;
function random() {
	state = (state + 0x9e3779b9) | 0;
	const high = Math.imul(state ^ state >>> 16, 0x21f0aaad), low = Math.imul(high ^ high >>> 15, 0x735a2d97);
	return ((low ^ low >>> 15) >>> 0) / 0x100000000;
}
const chance = (p: number) => random() < p, pick = <T>(list: readonly T[]) => list[Math.floor(random() * list.length)];
const some = <T>(list: readonly T[], p: number) => list.filter(() => chance(p));
const at = (...parts: string[]) => path.join(home, ...parts);
function put(file: string, text: string) { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, text); }

// Items. A name has one text in every bundle, because omp loads one copy of it.
const SKILLS = ["s1", "s2", "s3", "s4", "s5", "s6", "s7"];
function bundle(dir: string, p = .35) {
	fs.mkdirSync(path.join(dir, "skills"), { recursive: true });
	for (const name of some(SKILLS, p)) put(path.join(dir, "skills", name, "SKILL.md"),
		`---\nname: ${name}\ndescription: ${"Words that say it. ".repeat(3 + SKILLS.indexOf(name) * 2)}\n${name === "s6" && chance(.4) ? "enabled: false\n" : ""}${name === "s7" ? "hide: true\n" : ""}---\nBody\n`);
	for (const name of some(["r1", "r2"], p / 2)) put(path.join(dir, "rules", `${name}.md`), `---\nalwaysApply: true\n---\n${"A rule. ".repeat(name === "r1" ? 9 : 17)}\n`);
	if (chance(p / 2)) put(path.join(dir, "mcp.json"), JSON.stringify({ mcpServers: Object.fromEntries(["m1", "m2", "m3"].map(name =>
		[name, { command: "true", ...(chance(.2) && { enabled: false }) }])) }));
	if (chance(p / 4)) put(path.join(dir, "agents/a1.md"), "---\nname: a1\ndescription: An agent.\n---\nBody\n");
	if (chance(p / 4) && dir !== agentDir) put(path.join(dir, "e1.ts"), "export default () => {};\n");
}
bundle(agentDir, .3);
fs.mkdirSync(path.join(agentDir, "extensions"));
fs.symlinkSync(path.join(repo, "spheres/extension/simul-spheres.ts"), path.join(agentDir, "extensions/simul-spheres.ts"));
if (chance(.4)) bundle(at(".agents"), .25);
if (chance(.3)) {
	bundle(at("pack"), .3);
	put(at("pack/package.json"), '{"name":"pack","version":"1.0.0","omp":{"skills":["skills"]}}\n');
}
const allowedServers = chance(.15) ? some(["m1", "m2"], .7) : [], disabledServers = some(["m2", "m3"], .1);
put(path.join(agentDir, "config.yml"), Bun.YAML.stringify({ extensions: fs.existsSync(at("pack")) ? [at("pack")] : [], mcp: { allowedServers },
	disabledExtensions: some(["skill:s2", "mcp:m1", "rule:r1", "extension-module:e1"], .2), skills: { ignoredSkills: some(["s3", "s[45]"], .15) },
	task: { disabledAgents: some(["a1"], .3) } }));
if (disabledServers.length) {
	const file = path.join(agentDir, "mcp.json");
	put(file, JSON.stringify({ ...(fs.existsSync(file) && JSON.parse(fs.readFileSync(file, "utf8"))), disabledServers }));
}

// Bundles: in the Kit folder (perhaps behind a link), one that moved there, one that a link leads to, and one that is gone.
const kitLink = at(".config/simul/kit"), kit = chance(.3) ? at("sync/kit") : kitLink;
for (const name of ["made", "moved"]) bundle(path.join(kit, "bundles", name));
fs.mkdirSync(at(".config/simul"), { recursive: true });
if (kit !== kitLink) fs.symlinkSync(kit, kitLink);
for (const name of ["b1", "b2"]) bundle(at("bundles", name));
fs.symlinkSync(at("bundles/b1"), at("bundles/link"));
const folders = ["w1", "w1/in", "w2", "w3"], owners = some(["w1", "w1/in", "w2"], .6);
for (const folder of [...folders, "w1/area", "x"]) fs.mkdirSync(at(folder), { recursive: true });
for (const folder of owners) bundle(at(folder, ".agents"));
const source = !chance(.6) ? undefined : owners.length && chance(.3) ? `${owners[0]}/.agents` : "bundles/old";
if (source) {
	fs.rmSync(at(source), { recursive: true, force: true });
	const attachment = kitAttachmentPath(kit, "moved", at(source));
	fs.mkdirSync(path.dirname(attachment), { recursive: true });
	fs.symlinkSync(path.join(kit, "bundles/moved"), attachment);
}
const paths = ["bundles/b1", "bundles/b2", "bundles/link", "bundles/gone", ".config/simul/kit/bundles/made", source ?? ".config/simul/kit/bundles/moved"].map(name => `~/${name}`);

// The spheres file.
const lists: Record<string, { restricted?: true; items: string[] }> = {};
for (const name of ["l1", "l2", "l3"]) lists[name] = { ...(chance(.2) && { restricted: true as const }),
	items: some([...SKILLS.map(skill => `skill:${skill}`), "skill:s*", "rule:r1", "mcp:m1", "mcp:m3"], .18) };
const open = Object.keys(lists).filter(name => !lists[name].restricted), restricted = Object.keys(lists).filter(name => lists[name].restricted);
const names = ["one", "two", "three"].slice(0, 1 + Math.floor(random() * 3)), free = [...folders.slice(0, 3)];
const spheres: Raw[] = names.map(name => {
	const folder = chance(.75) ? free.splice(Math.floor(random() * free.length), 1)[0] : undefined, p = folder ? .15 : .5;
	const adds = [...(chance(p) ? [{ kind: "folder", value: `~/${pick(["w3", "w1/area", "w1/in"])}` }] : []),
		...(chance(p) ? [{ kind: "marker", value: pick([".git", ".git/HEAD", "tool.toml"]) }] : [])];
	return { name, ...(folder && { projects_folder: `~/${folder}` }), auto_adds: adds, bundles: some(paths, .22), deny: chance(.4) ? some(open, .5) : [],
		allow: chance(.4) ? some(restricted, .7) : [], also_use: chance(.2) ? names.filter(other => other !== name).slice(0, 1) : [] };
});
const parent = pick([...folders, "w1/area", "x"]), project = at(parent, "fresh"), entry = `~/${parent}/fresh`, git = chance(.6);
if (chance(.25)) assert(Bun.spawnSync(["git", "init", "-q", at(parent)]).success);
if (chance(.1)) put(at("w1/tool.toml"), "");
const projects: Record<string, { bundles?: string[]; deny?: string[] }> = {};
for (const folder of ["w1/area", "x", "w3", parent, `${parent}/fresh`, `${parent}/sib1`, `${parent}/sib2`]) if (chance(.3))
	projects[`~/${folder}`] = { ...(chance(.7) && { bundles: some(paths, .35) }), ...(chance(.35) && { deny: some(open, .5) }) };
const raw: Raw = { version: 2, owner: "tools", spheres, lists, projects,
	placements: Object.fromEntries(some(folders, .06).map(folder => [`~/${folder}`, pick([...names, null])])),
	editors: { simul: { seeded: 1, kit_folder: "~/.config/simul/kit", ...(source && { adopted_bundles: { moved: { source: `~/${source}`, entries: ["skills"] } } }),
		...(open.length && chance(.3) && { rule_items: { [pick(open)]: ["rule:r2"] } }) } } };
const file = at(".config/simul/spheres.json");
put(file, JSON.stringify(raw, null, 2) + "\n");

/** What omp loads in the new project. */
interface Planned { skills: string[]; servers: string[]; tokens: number; agents: number }
/** What the form said and, for the last one, what its start tells Kit (tests/helpers/new_kit_line.luau). */
interface Line { kind: string; skills: number; servers: number; names: string[]; tokens: number; unsure: boolean; offers: string[]; use: string[]; stop: string[] }

// What the planner gives the new project, counted as Kit counts a sphere's cost (`contextCosts`).
const policyOf = (doc: Raw) => canonicalSpheresFile(selectRulePolicy(spheresFileFrom(structuredClone(doc), home), home,
	() => ({ supported: true, profiles: [], warnings: [] })).policy);
const scan = scanKit({ policy: policyOf(raw), chezmoi: false });
function planned(doc: Raw) {
	const policy = policyOf(doc), { plan, filters, items } = projectKit({ ...scan, policy }, project, undefined, git ? [] : undefined, git);
	assert(policy.present);
	const loads = ({ kind, name, disabled, unavailable }: typeof items[number]) => !disabled && !unavailable
		&& !filters.disabled.includes(`${kind === "extension" ? "extension-module" : kind}:${name}`) && !(kind === "agent" && filters.disabledAgents.includes(name))
		&& !(kind === "mcp" && (disabledServers.includes(name) || allowedServers.length && !allowedServers.includes(name)))
		&& !(kind === "skill" && filters.ignoredSkills.some(glob => skillMatches(glob, name))) && itemDecision(policy, plan.allow, plan.deny, { kind, id: name }).open;
	const order = skillOrder(plan), skills = new Map<string, number>(), rules = new Map<string, number>(), servers = new Set<string>();
	let agents = 0;
	for (const item of items) {
		if (!loads(item)) continue;
		if (item.kind === "mcp") servers.add(item.name);
		else if (item.kind === "agent") agents = item.tokens ?? 0;
		else if (item.kind === "rule") rules.set(canonicalPath(item.path), item.tokens ?? 0);
		else if (item.kind === "skill" && order(item) !== undefined) skills.set(item.name, item.hidden ? 0 : (item.descriptionTokens ?? 0) + Math.ceil(item.name.length / 4));
	}
	return { policy, loads, bundles: new Set(plan.bundles), skills: [...skills.keys()].sort(), servers: [...servers].sort(), agents,
		tokens: [...skills.values(), ...rules.values()].reduce((sum, n) => sum + n, 0) };
}
function withEntry(bundles: string[]) {
	const doc = structuredClone(raw), all = doc.projects as typeof projects;
	if (bundles.length) (all[entry] ??= {}).bundles = bundles; else if (all[entry]) delete all[entry].bundles;
	return doc;
}
const plain = (file: string) => file.replace(/^\/private\//, "/"), same = (a: string, b: string) => canonicalPath(a) === canonicalPath(b);
const full = (name: string) => at(name.slice(2)), nameOf = (row: typeof scan.bundles[number]) => plain(row.movedFrom ?? row.path);
// Kit attaches no link, so an entry that has one stays as it is.
const linked = (projects[entry]?.bundles ?? []).filter(name => scan.bundles.some(row => row.kind === "sphere" && !row.managedSource && !row.plainDirectory && same(row.path, full(name))));
const base = planned(withEntry(linked)), takes = (folder: string) => projectBundleScope(base.policy, canonicalPath(folder), canonicalPath(home));
const offers = !takes(project) ? [] : scan.bundles.filter(row => row.kind === "sphere" && !row.managedSource && row.plainDirectory && fs.existsSync(row.path) && takes(row.path)
	&& !base.bundles.has(canonicalPath(row.path)) && scan.items.some(item => item.bundle === row.path && base.loads(item)));
const choices = [[], ...offers.map(row => [row])], taps = some(offers, .45);

function run(command: string[], input?: unknown) {
	const result = Bun.spawnSync(command, { env: { ...process.env, PATH: "/usr/bin:/bin" }, stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)) });
	assert(result.success, result.stderr.toString() || result.stdout.toString());
	return result.stdout.toString();
}
const simul = [process.execPath, path.join(repo, "bin/simul"), "kit"], reply = run([...simul, "scan", "--refresh", "--json"]);
const there: string[] = [], texts: Record<string, string> = {};
(function walk(dir: string, depth: number) {
	for (const name of fs.readdirSync(dir)) {
		const file = path.join(dir, name), info = fs.statSync(file, { throwIfNoEntry: false });
		if (info) there.push(file);
		if (name === "config" && path.basename(dir) === ".git") texts[file] = fs.readFileSync(file, "utf8");
		if (info?.isDirectory() && depth < 8) walk(file, depth + 1);
	}
})(home, 0);
const output = run([process.env.LUAU!, path.join(repo, "tests/helpers/new_kit_line.luau"), "-a", JSON.stringify({ home, project, git, policy: JSON.stringify(raw), reply, there, texts,
	choices: choices.map(rows => rows.map(nameOf)), taps: taps.map(nameOf) })]);
const lines = JSON.parse(output) as Line[], start = lines.pop();
if (!start) { assert.deepEqual(offers, []); process.exit(0); }
assert.equal(lines.length, 4 * choices.length);
function compare(line: Line, want: Planned, what: string) {
	assert.deepEqual([...line.offers].sort(), offers.map(nameOf).sort(), `${what}: offers`);
	// No list here has a pattern that only omp can match.
	assert(!line.unsure, `${what}: up to`);
	assert.deepEqual([line.skills, line.servers], [want.skills.length, want.servers.length], `${what}: ${want.skills} ${want.servers}`);
	assert(line.names.every(name => want.servers.includes(name)), `${what}: ${line.names}, not ${want.servers}`);
	// Kit's estimate of a sphere leaves the agents out, and the count of a bundle has them. Each skill can round up once more.
	const more = line.tokens - want.tokens, rounding = want.skills.length + 3;
	assert(more >= -rounding && more <= rounding + want.agents, `${what}: ${line.tokens} tokens, not ${want.tokens}`);
}
for (const [i, line] of lines.entries()) {
	const rows = choices[i % choices.length];
	compare(line, planned(withEntry([...linked, ...rows.map(row => row.path)])), `${line.kind} with ${rows.map(nameOf)}`);
}
fs.mkdirSync(project);
run([...simul, "plan", "-", `--direct=${crypto.randomUUID()}`, "--yes", "--json", "--view"], { op: "attach-bundle", newProject: true, inProjects: [project], destinations: start.use, without: start.stop });
const written = JSON.parse(fs.readFileSync(file, "utf8")) as Raw;
compare(start, planned(written), `start with ${taps.map(nameOf)}`);

// The entry has the old bundles and the ones that at least two and most of the other projects in the folder have, except
// where a tap changed that. A bundle is the same by any path that leads to it, also by the one before its move.
const bundlesOf = (doc: Raw, key: string) => new Set(((doc.projects as typeof projects | undefined)?.[key]?.bundles ?? [])
	.map(name => canonicalPath(source && same(full(name), at(source)) ? path.join(kit, "bundles/moved") : full(name))));
const beside = new Map<string, Set<string>>();
for (const key of Object.keys(projects)) {
	const [name, ...rest] = key.startsWith(`~/${parent}/`) ? key.slice(parent.length + 3).split("/") : [];
	if (!name || name === "fresh") continue;
	beside.set(name, new Set([...beside.get(name) ?? [], ...rest.length ? [] : bundlesOf(raw, key)]));
}
const wanted = bundlesOf(raw, entry);
for (const row of offers) {
	const id = canonicalPath(row.path), users = [...beside.values()].filter(uses => uses.has(id)).length;
	if ((wanted.has(id) || users > 1 && users * 2 > beside.size) !== taps.includes(row)) wanted.add(id); else wanted.delete(id);
}
assert.deepEqual([...bundlesOf(written, entry)].sort(), [...wanted].sort(), `the entry after ${taps.map(nameOf)}`);
// The write changed no other entry.
for (const doc of [raw, written]) {
	const all = doc.projects as typeof projects | undefined;
	if (all?.[entry]) { delete all[entry].bundles; if (!Object.keys(all[entry]).length) delete all[entry]; }
	if (all && !Object.keys(all).length) delete doc.projects;
}
assert.deepEqual(written, raw);
