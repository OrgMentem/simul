import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";

const chez = Bun.which("chezmoi"), stow = Bun.which("stow") ?? process.env.SIMUL_KIT_TEST_STOW;

test("a standalone project does not bypass the ownership check for an unenrolled chezmoi source", () => {
	const f = fixture();
	try {
		fs.mkdirSync(f.rel("data", "chezmoi", "exact_owned"), { recursive: true });
		const destination = f.rel("owned", "clients"), bytes = read(f.policy);
		const request = { op: "new-sphere", name: "clients", destination, createFolder: true };
		const refused = f.cli(["plan", "-"], request);
		expect(refused.status).toBe(1);
		expect(refused.reply?.refused).toBe(`Kit stopped the projects folder setup at ${destination}. A local chezmoi source may manage this path. Choose an existing projects folder, or check ownership with your trusted chezmoi setup.`);
		expect(refused.reply?.chezmoiCheckPath).toBe(destination);
		expect(fs.existsSync(destination)).toBe(false);
		expect(read(f.policy)).toBe(bytes);
		fs.mkdirSync(destination, { recursive: true });
		f.apply(f.plan(request));
		expect(JSON.parse(read(f.policy)).spheres).toContainEqual(expect.objectContaining({ name: "clients" }));
	} finally { f.close(); }
});

test.skipIf(!chez)("standalone setup honors the enrolled chezmoi owner of an exact parent", () => {
	const f = fixture();
	try {
		const dest = f.rel("owned"), src = f.rel("source"), target = path.join(dest, "managed");
		fs.mkdirSync(path.join(target, "children"), { recursive: true });
		fs.mkdirSync(path.join(src, "managed", "exact_children"), { recursive: true });
		const config = { binary: chez, source: src, destination: dest, config: write(f.rel("chez-conf/config.toml"), ""),
			state: f.rel("state.db"), cache: f.rel("chez-cache") };
		f.ok(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target, source: path.join(src, "managed"), config });
		const folder = path.join(target, "children", "project");
		f.refuse(["plan", "-"], /chezmoi has an exact parent/, { op: "new-sphere", name: "clients", destination: folder, createFolder: true });
		expect(fs.existsSync(folder)).toBe(false);
	} finally { f.close(); }
});

test.skipIf(!chez)("chezmoi checks last-write state, edits only the owner source and recovers a partial deployment", () => {
	const f = fixture();
	try {
		const src = f.rel("chez-source"), dest = f.rel("owned"), configDir = f.rel("chez-conf");
		fs.mkdirSync(dest);
		const config = { binary: chez, source: src, destination: dest, config: write(path.join(configDir, "config.toml"), ""), state: f.rel("state.db"), cache: f.rel("chez-cache") };
		const cmd = (args: string[]) => {
			const result = Bun.spawnSync([chez!, "-S", src, "-D", dest, "-c", config.config, "--persistent-state", config.state,
				"--cache", config.cache, "--refresh-externals=never", "--no-tty", ...args], { env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
			if (!result.success) throw new Error(result.stderr.toString());
		};
		const target = path.join(dest, "a"), owner = path.join(src, "a");
		const source = skill(owner, "item");
		const file = path.join(target, "skills/item/SKILL.md");
		write(path.join(src, "a/skills/item/special.tmpl"), "{{ .chezmoi.os }}\n");
		cmd(["apply", "--error-on-conflict", target]);
		json(f.policy, { version: 2, owner: "tools", lists: {}, spheres: [{ ...f.spheres[0], bundles: [target] }] });
		f.ok(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target, source: owner, config });
		const request = { op: "edit", path: file, fields: { description: "Kit value" } };
		const p = f.plan(request);
		expect(f.cli(["apply", p.id, p.effect, "--yes"], undefined, "effect:0").crash).toBe("SIGKILL");
		expect(read(source)).toContain("Kit value");
		expect(read(file)).not.toContain("Kit value");
		f.ok(["recover", p.id, "--yes"]);
		expect(read(file)).toContain("Kit value");
		f.undo(p);
		expect(read(source)).toContain("A short description");
		expect(read(file)).toContain("A short description");
		write(file, read(file).replace("A short description", "Hand edit"));
		f.refuse(["plan", "-"], /recorded last write/, request);
		expect(read(file)).toContain("Hand edit");
		expect(read(source)).not.toContain("Hand edit");
	} finally { f.close(); }
});

test.skipIf(!chez)("chezmoi moves a managed tree and Undo restores its owner manifest", () => {
	const f = fixture();
	try {
		const src = f.rel("chez-source"), dest = f.rel("owned");
		fs.mkdirSync(dest);
		const config = { binary: chez, source: src, destination: dest, config: write(f.rel("chez-conf/config.toml"), ""), state: f.rel("state.db"), cache: f.rel("chez-cache") };
		const fromBundle = path.join(dest, "a"), toBundle = path.join(dest, "b");
		const source = skill(path.join(src, "a"), "item"), target = path.join(fromBundle, "skills/item/SKILL.md");
		fs.mkdirSync(path.join(src, "b/skills"), { recursive: true });
		const init = Bun.spawnSync([chez!, "-S", src, "-D", dest, "-c", config.config, "--persistent-state", config.state, "--cache", config.cache,
			"--refresh-externals=never", "--no-tty", "apply", "--error-on-conflict"], { env: f.env });
		if (!init.success) throw new Error(init.stderr.toString());
		json(f.policy, { version: 2, owner: "tools", lists: {}, spheres: [{ ...f.spheres[0], bundles: [fromBundle] }, { ...f.spheres[1], bundles: [toBundle] }] });
		for (const [name, target] of [["a", fromBundle], ["b", toBundle]])
			f.ok(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target, source: path.join(src, name), config });
		const p = f.plan({ op: "move", path: target, destination: toBundle });
		const add = p.steps.findIndex(s => s.type === "chez-add");
		expect(f.cli(["apply", p.id, p.effect, "--yes"], undefined, `effect:${add}`).crash).toBe("SIGKILL");
		f.ok(["recover", p.id, "--yes"]);
		expect(fs.existsSync(source)).toBe(false);
		expect(read(source.replace("/a/", "/b/"))).toContain("name: item");
		f.undo(p);
		expect(read(source)).toContain("name: item");
		expect(read(target)).toContain("name: item");
		expect(fs.existsSync(source.replace("/a/", "/b/"))).toBe(false);
	} finally { f.close(); }
});

test.skipIf(!chez)("hand-kept policy requires the exact enrollment; a chezmoi template hands off", () => {
	const f = fixture();
	try {
		const dest = f.rel("config"), src = f.rel("chez-source");
		const file = write(path.join(f.a, "rules", "item.md"), "---\nalwaysApply: true\n---\nFixture rule.\n");
		fs.mkdirSync(path.join(f.env.PI_CODING_AGENT_DIR, "extensions"));
		fs.symlinkSync(path.resolve(import.meta.dir, "../extension/simul-spheres.ts"), path.join(f.env.PI_CODING_AGENT_DIR, "extensions/simul-spheres.ts"));
		const config = { binary: chez, source: src, destination: dest, config: write(f.rel("chez-conf/config.toml"), ""), state: f.rel("state.db"), cache: f.rel("chez-cache") };
		const source = json(path.join(src, "simul/spheres.json"), { version: 2, owner: "hand", spheres: f.spheres, lists: {} });
		const init = Bun.spawnSync([chez!, "-S", src, "-D", dest, "-c", config.config, "--persistent-state", config.state, "--cache", config.cache,
			"--refresh-externals=never", "--no-tty", "apply", "--error-on-conflict"], { env: f.env });
		if (!init.success) throw new Error(init.stderr.toString());
		const request = { op: "new-list", path: file, list: "test", spheres: ["a"] };
		f.refuse(["plan", "-"], /exact owner enrollment/, request);
		fs.renameSync(source, `${source}.tmpl`);
		f.refuse(["consent", "grant", "-", "--yes"], /special entry/, { kind: "chezmoi", target: f.policy, source: `${source}.tmpl`, exact: true, config });
		const handoff = f.cli(["plan", "-"], request);
		expect(handoff.reply).toMatchObject({ actions: expect.arrayContaining(["Copy edit"]), manualEdit: { target: f.policy,
			reach: { list: "test", item: "rule:item" }, edits: expect.arrayContaining([expect.objectContaining({ member: "rule:item" })]) } });
		expect(JSON.parse(read(f.policy)).lists).toEqual({});
		fs.renameSync(`${source}.tmpl`, source);
		f.ok(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target: f.policy, source, exact: true, config });
		const p = f.plan(request); f.apply(p);
		expect(JSON.parse(read(source)).lists.test.items).toEqual([]);
		expect(JSON.parse(read(source)).editors.simul.rule_items.test).toEqual(["rule:item"]);
		expect(read(f.policy)).toBe(read(source));
		f.undo(p);
		expect(JSON.parse(read(f.policy)).lists).toEqual({});
		expect(JSON.parse(read(source)).editors).toBeUndefined();
	} finally { f.close(); }
});

test.skipIf(!chez)("A new linked sphere discloses and deploys the exact enrolled owner", () => {
	const f = fixture();
	let tmpAlias: string | undefined;
	try {
		const src = f.rel("chez-source"), dest = f.rel("config");
		const config = { binary: chez, source: src, destination: dest, config: write(f.rel("chez-conf/config.toml"), ""),
			state: f.rel("state.db"), cache: f.rel("chez-cache") };
		const original = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], deny: ["Block"] }, f.spheres[1]],
			lists: { Block: { items: ["skill:sample"] } } };
		const source = json(path.join(src, "simul/spheres.json"), original);
		const initial = read(source);
		const init = Bun.spawnSync([chez!, "-S", src, "-D", dest, "-c", config.config, "--persistent-state", config.state, "--cache", config.cache,
			"--refresh-externals=never", "--no-tty", "apply", "--error-on-conflict"], { env: f.env });
		if (!init.success) throw new Error(init.stderr.toString());
		const alias = f.rel("config-alias");
		fs.symlinkSync(dest, alias);
		f.env.XDG_CONFIG_HOME = alias;
		f.ok(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target: f.policy, source, exact: true, config });
		const request = { op: "new-sphere", name: "clients", destination: f.rel("clients"), template: "a" };
		const disclosure = {
			proposal: { ownerWarnings: [expect.stringContaining(src)] },
			steps: expect.arrayContaining([expect.objectContaining({ type: "deploy", command: expect.arrayContaining(["apply", f.policy]) })]),
		};
		if (process.platform === "darwin") {
			tmpAlias = fs.mkdtempSync("/tmp/simul-policy-alias-");
			const short = path.join(tmpAlias, "cfg"), long = `/private${short}`;
			fs.symlinkSync(dest, short);
			const saved = f.rel("state/simul/kit-consent.json");
			for (const [grant, configured] of [[short, long], [long, short]]) {
				f.env.XDG_CONFIG_HOME = configured;
				const target = path.join(grant, "simul/spheres.json");
				const response = f.ok(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target, source, exact: true, config });
				expect(response).toMatchObject({ target: f.policy });
				const old = JSON.parse(read(saved));
				// Older versions compared this spelling instead of the deployed target.
				old.grants[0].enrollment.target = target;
				json(saved, old);
				expect(f.plan(request)).toMatchObject(disclosure);
			}
		}
		f.env.XDG_CONFIG_HOME = alias;
		const draft = f.plan(request);
		expect(draft).toMatchObject(disclosure);
		expect(read(f.policy)).toBe(initial);
		f.apply(draft);
		expect(read(f.policy)).toBe(read(source));
		expect(JSON.parse(read(source)).spheres.at(-1)).toMatchObject({ name: "clients", deny: ["Block"], bundles: [f.rel("ap/.agents"), f.a] });
		f.undo(draft);
		expect(read(f.policy)).toBe(initial);
		expect(read(source)).toBe(initial);
		const standalone = f.plan({ ...request, createFolder: true });
		f.ok(["apply", standalone.id, standalone.effect, "--yes"]);
		const deployed = read(f.policy);
		write(f.policy, `${deployed}\n`);
		f.refuse(["undo", standalone.id, "--yes"], /recorded last write/);
		expect(fs.statSync(request.destination).isDirectory()).toBe(true);
		expect(read(f.policy)).toBe(`${deployed}\n`);
		expect(read(source)).toBe(deployed);
		write(f.policy, deployed);
		f.undo(standalone);
		expect(fs.existsSync(request.destination)).toBe(false);
		expect(read(f.policy)).toBe(initial);
		for (const point of ["pending", "prepared:0", "receipt:0", "effect:1", "done"]) {
			const started = f.plan({ ...request, createFolder: true });
			f.ok(["apply", started.id, started.effect, "--yes"]);
			const bytes = read(source), inode = fs.statSync(request.destination).ino;
			expect(f.cli(["undo", started.id, "--yes"], undefined, "receipt:1").crash).toBe("SIGKILL");
			const undo = f.ok(["recover", started.id]).undo!;
			write(f.policy, `${bytes}\n`);
			expect(f.cli(["recover", undo, "finish", "--yes"]).status).toBe(1);
			expect(f.ok(["recover", undo]).actions).toContain("put-back");
			expect(f.cli(["recover", undo, "put-back", "--yes"], undefined, point).crash).toBe("SIGKILL");
			f.ok(["recover", undo, "finish", "--yes"]);
			expect(read(source)).toBe(bytes);
			expect(read(f.policy)).toBe(`${bytes}\n`);
			expect(fs.statSync(request.destination).ino).toBe(inode);
			write(f.policy, bytes);
			f.undo(started);
		}
	} finally {
		if (tmpAlias) fs.rmSync(tmpAlias, { recursive: true, force: true });
		f.close();
	}
}, 20_000);

test("An exact Stow policy grant uses the real directory and keeps the deployed leaf link", () => {
	const f = fixture();
	try {
		const directory = f.rel("stow"), packageName = "policy";
		const source = write(path.join(directory, packageName, "simul/spheres.json"), read(f.policy));
		fs.unlinkSync(f.policy);
		fs.symlinkSync(source, f.policy);
		const alias = f.rel("stow-target");
		fs.symlinkSync(f.env.XDG_CONFIG_HOME, alias);
		f.env.XDG_CONFIG_HOME = alias;
		const target = path.join(alias, "simul/spheres.json");
		const config = { binary: stow ?? "/usr/bin/false", directory, target: alias, package: packageName };
		f.ok(["consent", "grant", "-", "--yes"], { kind: "stow", target, source, config, exact: true });
		const request = { op: "new-sphere", name: "clients", destination: f.rel("clients"), template: "a" };
		const before = read(source);
		const first = f.plan(request);
		expect(first.warnings).toContain("Stow package: policy. Kit writes the package source.");
		const consentFile = f.rel("state/simul/kit-consent.json");
		const saved = JSON.parse(read(consentFile));
		saved.grants[0].enrollment.target = target;
		saved.grants[0].enrollment.config.target = alias;
		json(consentFile, saved);
		const legacy = f.plan(request);
		f.apply(legacy);
		expect(fs.readlinkSync(f.policy)).toBe(source);
		expect(JSON.parse(read(source)).editors.simul.based_on.clients.sphere).toBe("a");
		f.undo(legacy);
		expect(read(source)).toBe(before);
		expect(fs.readlinkSync(f.policy)).toBe(source);
	} finally { f.close(); }
});

test("Stow folded and split links survive an edit and Undo", () => {
	const f = fixture();
	try {
		const directory = f.rel("stow"), target = f.rel("stowed"), pkg = "my-kit", packageRoot = path.join(directory, pkg);
		const sources = [skill(path.join(packageRoot, "folded"), "item"), skill(path.join(packageRoot, "split"), "item")];
		const folded = path.join(target, "folded"), split = path.join(target, "split");
		fs.mkdirSync(path.join(split, "skills/item"), { recursive: true });
		const files = [path.join(folded, "skills/item/SKILL.md"), path.join(split, "skills/item/SKILL.md")];
		fs.symlinkSync(path.join(packageRoot, "folded"), folded);
		fs.symlinkSync(sources[1], files[1]);
		const config = { binary: stow ?? "/usr/bin/false", directory, target, package: pkg };
		json(f.policy, { version: 2, owner: "tools", lists: {}, spheres: [{ ...f.spheres[0], bundles: [folded, split] }] });
		for (const [i, folder] of [folded, split].entries()) {
			f.ok(["consent", "grant", "-", "--yes"], { kind: "stow", target: folder, source: path.join(packageRoot, path.basename(folder)), config });
			const p = f.plan({ op: "edit", path: files[i], fields: { description: "Edited through Stow" } });
			f.apply(p);
			expect(read(sources[i])).toContain("Edited through Stow");
			expect(fs.lstatSync(i ? files[i] : folded).isSymbolicLink()).toBe(true);
			f.undo(p);
			expect(read(sources[i])).toContain("A short description");
			const remove = f.plan({ op: "remove", path: files[i] });
			f.apply(remove);
			expect(fs.lstatSync(folder).isSymbolicLink()).toBe(i === 0);
			expect(fs.existsSync(files[i])).toBe(false);
			f.undo(remove);
			expect(read(files[i])).toContain("A short description");
		}
	} finally { f.close(); }
});

test("An outside Git repository keeps its index and HEAD unchanged", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "item");
		const git = (args: string[]) => {
			const result = Bun.spawnSync(["git", "-C", f.a, ...args], { env: f.env });
			if (!result.success) throw new Error(result.stderr.toString());
			return result.stdout.toString();
		};
		git(["init", "-q"]); git(["add", "."]);
		git(["-c", "user.name=Kit Test", "-c", "user.email=kit@example.invalid", "commit", "-qm", "fixture"]);
		const head = git(["rev-parse", "HEAD"]), index = fs.readFileSync(path.join(f.a, ".git/index"));
		const p = f.plan({ op: "edit", path: file, fields: { description: "Pending edit" } });
		expect(p.warnings.join(" ")).toContain("leaves changes uncommitted");
		f.apply(p);
		expect(git(["rev-parse", "HEAD"])).toBe(head);
		expect(fs.readFileSync(path.join(f.a, ".git/index"))).toEqual(index);
		expect(git(["diff", "--", file])).toContain("Pending edit");
	} finally { f.close(); }
});

test.skipIf(!stow)("Stow projects one new MCP file into a split folder", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const directory = f.rel("stow"), target = f.rel("stowed"), pkg = "my-kit", packageRoot = path.join(directory, pkg);
		const owner = path.join(packageRoot, "split"), dest = path.join(target, "split");
		write(path.join(owner, "keep"), "keep");
		fs.mkdirSync(dest, { recursive: true });
		const config = { binary: stow, directory, target, package: pkg };
		const init = Bun.spawnSync([stow!, "--dir", directory, "--target", target, pkg], { env: f.env });
		if (!init.success) throw new Error(init.stderr.toString());
		json(f.policy, { version: 2, owner: "tools", lists: {}, spheres: [{ ...f.spheres[0], bundles: [f.a, dest] }] });
		const file = json(path.join(f.a, "mcp.json"), { mcpServers: { item: { command: "true" } } });
		f.ok(["consent", "grant", "-", "--yes"], { kind: "stow", target: dest, source: owner, config });
		const p = f.plan({ op: "move", path: file, name: "item", destination: dest });
		f.apply(p);
		const deployed = path.join(dest, "mcp.json");
		expect(fs.lstatSync(deployed).isSymbolicLink()).toBe(true);
		expect(JSON.parse(read(path.join(owner, "mcp.json"))).mcpServers.item.command).toBe("true");
		f.undo(p);
		expect(fs.existsSync(deployed)).toBe(false);
		expect(fs.existsSync(path.join(owner, "mcp.json"))).toBe(false);
		expect(read(path.join(dest, "keep"))).toBe("keep");
		const bundle = path.join(dest, "new-bundle"), created = f.plan({ op: "new-bundle", destination: bundle, spheres: ["a"] });
		f.apply(created);
		expect(fs.lstatSync(bundle).isSymbolicLink()).toBe(true);
		expect(fs.statSync(path.join(owner, "new-bundle")).isDirectory()).toBe(true);
		f.undo(created);
		expect(fs.existsSync(bundle)).toBe(false);
	} finally { f.close(); }
});

test.skipIf(!chez)("chezmoi adds only a new private MCP file in a managed folder", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const dest = f.rel("owned"), src = f.rel("chez-source");
		const owner = path.join(src, "bundle"), bundle = path.join(dest, "bundle");
		fs.mkdirSync(dest);
		write(path.join(owner, "keep"), "keep");
		const config = { binary: chez, source: src, destination: dest, config: write(f.rel("chez-conf/config.toml"), ""), state: f.rel("state.db"), cache: f.rel("chez-cache") };
		const init = Bun.spawnSync([chez!, "-S", src, "-D", dest, "-c", config.config, "--persistent-state", config.state, "--cache", config.cache,
			"--refresh-externals=never", "--no-tty", "apply", "--error-on-conflict"], { env: f.env });
		if (!init.success) throw new Error(init.stderr.toString());
		json(f.policy, { version: 2, owner: "tools", lists: {}, spheres: [{ ...f.spheres[0], bundles: [f.a, bundle] }] });
		const file = json(path.join(f.a, "mcp.json"), { mcpServers: { item: { command: "true" } } });
		f.ok(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target: bundle, source: owner, config });
		const p = f.plan({ op: "move", path: file, name: "item", destination: bundle });
		f.apply(p);
		const deployed = path.join(bundle, "mcp.json"), added = path.join(owner, "private_mcp.json");
		expect(read(added)).toBe(read(deployed));
		expect(fs.statSync(deployed).mode & 0o777).toBe(0o600);
		f.undo(p);
		expect(fs.existsSync(added)).toBe(false);
		expect(fs.existsSync(deployed)).toBe(false);
		expect(read(path.join(bundle, "keep"))).toBe("keep");
		const dir = path.join(bundle, "new-bundle"), created = f.plan({ op: "new-bundle", destination: dir, spheres: ["a"] });
		f.apply(created);
		expect(fs.statSync(path.join(owner, "private_new-bundle")).isDirectory()).toBe(true);
		f.undo(created);
		expect(fs.existsSync(dir)).toBe(false);
		expect(fs.existsSync(path.join(owner, "private_new-bundle"))).toBe(false);
	} finally { f.close(); }
});

test.skipIf(!chez)("Plain consent can prove a folder unmanaged without giving chezmoi write authority", () => {
	const f = fixture();
	try {
		const src = f.rel("data/chezmoi"), dest = f.root;
		skill(path.join(src, "b"), "owned");
		const config = { binary: chez, source: src, destination: dest, config: write(f.rel("chez-conf/config.toml"), ""), state: f.rel("state.db"), cache: f.rel("chez-cache") };
		const file = skill(f.a, "plain"), request = { op: "edit", path: file, fields: { description: "Proved unmanaged" } };
		f.grant(f.a);
		f.refuse(["plan", "-"], /Kit stopped the change.*may manage this path.*simul kit --help/, request);
		f.refuse(["consent", "grant", "-", "--yes"], /matching chezmoi source entry.*choose an unmanaged folder/, { target: f.b, config });
		const badConfig = { ...config, config: write(f.rel("chez-conf/invalid.toml"), "[invalid\n") };
		f.refuse(["consent", "grant", "-", "--yes"], /could not check chezmoi ownership.*Check your trusted chezmoi setup/, { target: f.a, config: badConfig });
		f.refuse(["plan", "-"], /may manage this path/, request);
		f.ok(["consent", "grant", "-", "--yes"], { target: f.a, config });
		const p = f.plan(request);
		const source = write(path.join(src, "a/skills/plain/SKILL.md.tmpl"), "Managed template\n");
		f.refuse(["plan", "-"], /chezmoi reports managed entries here/, request);
		f.refuse(["apply", p.id, p.effect, "--yes"], /chezmoi reports managed entries here/);
		expect(read(file)).toContain("A short description");
		expect(read(source)).toBe("Managed template\n");
		fs.rmSync(path.join(src, "a"), { recursive: true });
		f.apply(p);
		expect(read(file)).toContain("Proved unmanaged");
		expect(fs.existsSync(path.join(src, "a"))).toBe(false);
	} finally { f.close(); }
});

test.skipIf(!chez)("trusted plain consent refuses paths below an exact chezmoi directory", () => {
	const f = fixture();
	try {
		const src = f.rel("data/chezmoi"), target = f.rel("owned", "bundle"), file = skill(target, "local");
		const config = { binary: chez, source: src, destination: f.root, config: write(f.rel("chez-conf/config.toml"), ""),
			state: f.rel("state.db"), cache: f.rel("chez-cache") };
		fs.mkdirSync(src, { recursive: true });
		json(f.policy, { version: 2, owner: "tools", lists: {}, spheres: [{ ...f.spheres[0], bundles: [target] }] });
		f.ok(["consent", "grant", "-", "--yes"], { target, config });
		write(path.join(src, "exact_owned", "keep"), "Managed\n");
		f.refuse(["consent", "grant", "-", "--yes"], /exact parent.*can remove extra files/, { target, config });
		f.refuse(["plan", "-"], /exact parent.*can remove extra files/, { op: "edit", path: file, fields: { description: "Must stay local" } });
		const destination = path.join(target, "new");
		f.refuse(["plan", "-"], /exact parent.*can remove extra files/, { op: "new-sphere", name: "clients", destination, createFolder: true });
		expect(fs.existsSync(destination)).toBe(false);
		expect(read(file)).toContain("A short description");
		fs.rmSync(path.join(src, "exact_owned"), { recursive: true });
		write(path.join(src, ".chezmoiroot"), "home\n");
		write(path.join(src, "home", "exact_owned", "keep"), "Managed under the active source root\n");
		f.refuse(["plan", "-"], /exact parent.*can remove extra files/, { op: "new-sphere", name: "clients", destination, createFolder: true });
		expect(fs.existsSync(destination)).toBe(false);
		fs.renameSync(path.join(src, "home", "exact_owned"), path.join(src, "home", "owned"));
		write(path.join(src, "home", ".chezmoiignore"), "owned\n");
		const ignored = skill(path.join(src, "home", "owned", "bundle"), "local", "Ignored source");
		f.ok(["consent", "grant", "-", "--yes"], { target, config });
		const edit = f.plan({ op: "edit", path: file, fields: { description: "Local edit" } });
		f.apply(edit);
		expect(read(file)).toContain("Local edit");
		expect(read(ignored)).toContain("Ignored source");
	} finally { f.close(); }
});

test.skipIf(!stow)("Replace in a split Stow folder publishes only the approved links", () => {
	const f = fixture();
	try {
		const directory = f.rel("stow"), target = f.rel("stowed"), pkg = "my-kit";
		const owner = path.join(directory, pkg, "split"), dest = path.join(target, "split");
		const original = skill(owner, "item", "Owned original");
		const originalDir = path.dirname(original), liveDir = path.join(dest, "skills/item");
		const ownedExtra = write(path.join(originalDir, "old.txt"), "old");
		const sibling = write(path.join(owner, "sibling.txt"), "outside the item");
		fs.mkdirSync(liveDir, { recursive: true });
		const manual = write(path.join(liveDir, "manual.txt"), "leave me");
		const config = { binary: stow, directory, target, package: pkg };
		const started = Bun.spawnSync([stow!, "--dir", directory, "--target", target, pkg], { env: f.env });
		if (!started.success) throw new Error(started.stderr.toString());
		json(f.policy, { version: 2, owner: "tools", lists: {}, spheres: [{ ...f.spheres[0], bundles: [dest] }] });
		f.ok(["consent", "grant", "-", "--yes"], { kind: "stow", target: dest, source: owner, config });
		const replacement = skill(f.shelf, "item", "Shelf replacement");
		write(path.join(path.dirname(replacement), "new.txt"), "new");
		const request = { op: "replace", path: replacement, destination: dest };
		const p = f.plan(request);
		f.apply(p);
		expect(read(path.join(liveDir, "SKILL.md"))).toContain("Shelf replacement");
		expect(read(path.join(liveDir, "new.txt"))).toBe("new");
		expect(fs.lstatSync(path.join(liveDir, "new.txt")).isSymbolicLink()).toBe(true);
		expect(fs.existsSync(path.join(liveDir, "old.txt"))).toBe(false);
		expect(read(replacement)).toContain("Owned original");
		expect(read(manual)).toBe("leave me");
		expect(fs.realpathSync(path.join(dest, "sibling.txt"))).toBe(sibling);
		f.undo(p);
		expect(read(ownedExtra)).toBe("old");
		expect(read(path.join(liveDir, "old.txt"))).toBe("old");
		expect(fs.existsSync(path.join(liveDir, "new.txt"))).toBe(false);
		expect(read(replacement)).toContain("Shelf replacement");

		const stale = f.plan(request);
		const unrelated = write(path.join(owner, "unapproved.txt"), "not part of Replace");
		f.refuse(["plan", "-"], /outside the approved links.*unapproved/, request);
		f.refuse(["apply", stale.id, stale.effect, "--yes"], /outside the approved links.*unapproved/);
		expect(read(path.join(liveDir, "SKILL.md"))).toContain("Owned original");
		expect(read(replacement)).toContain("Shelf replacement");
		expect(fs.existsSync(path.join(dest, "unapproved.txt"))).toBe(false);
		fs.unlinkSync(unrelated);

		const interrupted = f.plan(request);
		const check = interrupted.steps.findIndex(step => step.type === "stow-check");
		expect(f.cli(["apply", interrupted.id, interrupted.effect, "--yes"], undefined, `intent:${check}`).crash).toBe("SIGKILL");
		write(unrelated, "changed after preflight");
		f.refuse(["recover", interrupted.id, "finish", "--yes"], /outside the approved links.*unapproved/);
		expect(fs.existsSync(path.join(liveDir, "new.txt"))).toBe(false);
		f.ok(["recover", interrupted.id, "put-back", "--yes"]);
		expect(read(path.join(liveDir, "SKILL.md"))).toContain("Owned original");
		expect(read(replacement)).toContain("Shelf replacement");
		expect(read(unrelated)).toBe("changed after preflight");
		expect(fs.existsSync(path.join(dest, "unapproved.txt"))).toBe(false);
	} finally { f.close(); }
});
