// Screenshot data only. The capture script copies this over read-cli.ts in a scratch plugin.
import fs from 'node:fs';

type FixtureFile = [string, string, string?];
type Skill = { id: string; name: string; path: string; files: FixtureFile[] };
type Repo = { id: string; name: string; remote: string; branch: string; tag: string; generations: { commit: string; skills: Skill[] }[] };
type Lock = { source: string; sourceUrl?: string; commit?: string };
type Fixture = {
    spheres: string[];
    sources: Repo[];
    attached: { source: string; generation: number; skills: string[]; spheres: string[]; tracking?: string; pending?: boolean }[];
    installs: { file: string; scope: string; onDisk: string[]; lock: { skills: Record<string, Lock> } }[];
    localBundles: { name: string; kind: string; spheres?: string[]; skills?: string[]; rules?: string[]; servers?: string[] }[];
};
const data: Fixture = JSON.parse(fs.readFileSync(new URL('../../kit-source-fixture.json', import.meta.url), 'utf8'));
const home = process.env.HOME!;
const path = (id: string) => `${home}/kit/sources/${id}`;
const repo = (id: string) => data.sources.find((row) => row.id === id)!;
const mode = (file: FixtureFile) => file[2] || '100644';
const script = (file: FixtureFile) => mode(file) === '100755' || file[0].startsWith('scripts/');
const skillRows = (skills: Skill[]) => skills.map((skill) => ({ ...skill,
    files: skill.files.map((file) => ({ path: file[0], mode: mode(file), script: script(file) })),
}));
const stateFile = `${home}/source-shot-state.json`;
const edits: { kilnRead?: boolean; review?: { id: string; additions: string[] } } =
    fs.existsSync(stateFile) ? JSON.parse(fs.readFileSync(stateFile, 'utf8')) : {};
const save = () => fs.writeFileSync(stateFile, JSON.stringify(edits));
const sources = data.attached.map((seed) => {
    const row = repo(seed.source), gen = row.generations[seed.generation - 1];
    return { id: row.id, bundle: path(row.id), generation: path(row.id), name: row.name, remote: row.remote,
        spheres: seed.spheres, attached: seed.spheres, commit: gen.commit, skills: skillRows(gen.skills.filter((s) => seed.skills.includes(s.id))),
        ref: { kind: seed.tracking === 'tag' ? 'tag' : 'branch', name: seed.tracking === 'tag' ? row.tag : row.branch },
        setting: 'text', login: false, ...(seed.pending ? { pending: { commit: row.generations[1].commit, changes: 5, conflicts: 1 } } : {}),
        ...(row.id === 'kiln' ? { log: { at: Date.now() - (2 * 24 + 1) * 3600000, files: 3, unread: !edits.kilnRead } } : {}),
    };
});
const skill = 'pr-review';
const clash = { kind: 'clash', bundle: path('papertrail'), sphere: 'acme', urgency: 'review', name: skill,
    winner: `${home}/kit/global`, other: path('papertrail'), message: `acme loads ${skill} from Global`,
    action: { verb: 'clash', request: { id: 'papertrail', sphere: 'acme', name: skill, winner: path('papertrail') }, label: 'Use this bundle' } };
const notices = [clash, { kind: 'archived', bundle: path('kiln'), sphere: null, urgency: 'warning',
    message: 'Repository archived', action: { verb: 'open', request: { id: 'kiln' }, label: 'Source details' } },
    { kind: 'renamed', bundle: path('papertrail'), sphere: null, urgency: 'review',
        message: 'pr-review renamed to diff-review upstream', action: { verb: 'follow', request: { id: 'papertrail' }, label: 'Follow rename' } }];
const installs = data.installs.flatMap((scan) => scan.onDisk.map((name) => {
    const lock = scan.lock.skills[name];
    const file = scan.file.replace(/^~\//, `${home}/`);
    const scope = scan.scope.toLowerCase();
    const root = scope === 'global' ? home : file.slice(0, file.lastIndexOf('/'));
    return { lock: file, name, scope, remote: lock.sourceUrl || lock.source, spheres: [],
        commit: lock.commit, path: `${root}/.agents/skills/${name}`, problem: lock.commit ? undefined : 'Commit unknown' };
}));

function scan() {
    const columns = data.spheres.map((name) => ({ name, project: `${home}/${name}`, checked: true,
        bundles: [] as string[], cells: {} as Record<string, { state: string; tokens: number }> }));
    const bundles: { path: string; kind: string; exists: boolean }[] = [];
    const items: { name: string; kind: string; path: string; bundle: string; mtime?: number }[] = [];
    function bundle(base: string, kind: string, spheres: string[] | undefined, rows: string[][]) {
        for (const col of columns) if (spheres?.includes(col.name)) col.bundles.push(base);
        bundles.push({ path: base, kind, exists: true });
        for (const [name, itemKind, file] of rows) {
            items.push({ name, kind: itemKind, path: `${base}/${file}`, bundle: base, mtime: kind === 'learned' ? 1 : undefined });
            for (const col of columns) if (kind !== 'shelf' && (!spheres || spheres.includes(col.name))) {
                col.cells[String(items.length)] = { state: 'open', tokens: 320 + name.length * 37 };
            }
        }
    }
    for (const row of data.localBundles) {
        const base = row.kind === 'sphere' ? `${home}/${row.name}/.agents` : `${home}/kit/${row.name.toLowerCase()}`;
        bundle(base, row.kind, row.spheres, [
            ...(row.skills || []).map((n: string) => [n, 'skill', `skills/${n}/SKILL.md`]),
            ...(row.rules || []).map((n: string) => [n, 'rule', `rules/${n}.md`]),
            ...(row.servers || []).map((n: string) => [n, 'mcp', 'mcp.json']),
        ]);
        // Give the fixture the same group order as variant A.
        if (row.name === 'acme') for (const source of sources) {
            bundle(source.bundle, 'sphere', source.spheres, source.skills.map((s) => [s.name, 'skill', `skills/${s.name}/SKILL.md`]));
        }
    }
    return { home, columns, bundles, items, notices: [], omp: { status: 'ready', version: '19.6.1' }, sourceSupport: true };
}

function resolve(input: string) {
    const page = input.match(/^https:\/\/skills\.sh\/([^/]+\/[^/]+)\/(.+)$/);
    const row = data.sources.find((r) => r.name === (page ? page[1] : input) || r.remote === input)!;
    const gen = row.generations[0];
    return { candidate: row.id, name: row.name, remote: row.remote, ref: { kind: 'branch', name: row.branch },
        commit: gen.commit, skills: skillRows(gen.skills), selected: page && gen.skills.find((s) => s.name === page[2])?.path };
}

function draft(op: string, source: object, surprises?: string[]) {
    return { draft: { id: op, op, phase: 'planned', effect: op, source, surprises } };
}

function update(req: { id: string; choices?: Record<string, string>; additions?: string[] }, from: typeof sources[number]) {
    const next = repo(req.id).generations[1];
    const additions = req.additions ?? (edits.review?.id === req.id ? edits.review.additions : []);
    edits.review = { id: req.id, additions };
    save();
    const conflict = 'release-notes/SKILL.md';
    const choice = req.choices?.[conflict];
    const available = skillRows(next.skills.filter((s) => s.name === 'changelog-lint'));
    const renames = [{ from: 'pr-review', to: 'diff-review', fromPath: 'skills/pr-review', toPath: 'skills/diff-review' }];
    const files = [
        { skill: 'release-notes', path: 'SKILL.md', key: conflict, status: 'changed', conflict: true, script: false,
            mine: `${home}/review/before/SKILL.md`, theirs: `${home}/review/after/SKILL.md` },
        { skill: 'release-notes', path: 'scripts/collect.sh', key: 'release/collect', status: 'changed', script: true,
            beforeMode: '100644', mode: '100755', mine: `${home}/review/before/collect.sh`, theirs: `${home}/review/after/collect.sh` },
        { skill: 'release-notes', path: 'scripts/format.mjs', key: 'release/format', status: 'added', script: true },
        { skill: 'diff-review', path: 'SKILL.md', key: 'review/skill', status: 'added', script: false },
        { skill: 'issue-labels', path: 'SKILL.md', key: 'labels/skill', status: 'removed', script: false },
    ];
    if (additions.includes('skills/changelog-lint')) files.push({ skill: 'changelog-lint', path: 'SKILL.md', key: 'triage/skill', status: 'added', script: false });
    const skills = skillRows(next.skills.filter((s) => s.name !== 'changelog-lint' || additions.includes(s.path)));
    return draft('source-update', { ...from, before: from.commit, commit: next.commit, files, skills, renames,
        available, additions, unresolved: choice === 'mine' || choice === 'theirs' ? 0 : 1 });
}

function run(args: string[]) {
    if (args[0] === 'scan') return args.includes('--refresh') ? { unchanged: true, sourceSupport: true } : scan();
    if (args[0] !== 'source') return {};
    const req = JSON.parse(fs.readFileSync(0, 'utf8'));
    const source = sources.find((row) => row.id === req.id)!;
    switch (args[1]) {
        case 'list': return { sources, notices, imports: installs, spheres: data.spheres };
        case 'resolve': return resolve(req.input);
        case 'add':
        case 'adopt': {
            const item = args[1] === 'adopt' ? installs.find((r) => r.lock === req.lock && r.name === req.name) : undefined;
            const r = resolve(item ? item.remote : repo(req.candidate).name);
            const skills = r.skills.filter((s) => item ? s.name === item.name : req.skills.includes(s.path));
            const surprises: string[] = [];
            for (const skill of skills) for (const file of skill.files) {
                if (file.script) surprises.push(`${skill.name} has a script: ${file.path}`);
            }
            return draft(`source-${args[1]}`, { ...r, id: r.candidate, bundle: path(r.candidate), spheres: req.spheres,
                skills, files: [], unresolved: 0, original: item?.path }, surprises);
        }
        case 'remove': return draft('source-remove', { ...source, files: [], unresolved: 0 },
            source.bundle === clash.bundle ? [`${clash.sphere}: ${clash.name} loads from global instead`, 'Local changes in release-notes/SKILL.md'] : []);
        case 'follow':
        case 'review': return update(req, source);
        case 'clash': return draft('source-clash', { ...source, spheres: [req.sphere], files: [], unresolved: 0 });
        case 'open': if (req.id === 'kiln') { edits.kilnRead = true; save(); } return { source };
        case 'helpers': return { helpers: ['osxkeychain', '!gh auth git-credential'], approve: 'fixture' };
        case 'configure': return { source };
        case 'close':
            if (req.draft === 'source-update') { delete edits.review; save(); }
            return { closed: true };
        default: throw new Error(`Unexpected screenshot request: ${args.join(' ')}`);
    }
}
try { console.log(JSON.stringify({ version: 1, ...run(process.argv.slice(2)) })); }
catch (error) { console.log(JSON.stringify({ version: 1, refused: String(error) })); process.exitCode = 1; }
