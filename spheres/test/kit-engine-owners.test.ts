import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { ignored } from "../src/kit/engine/plan";

const chez = Bun.which("chezmoi"), stow = Bun.which("stow") ?? process.env.SIMUL_KIT_TEST_STOW;
const isolatedChez = process.platform === "darwin" && Boolean(chez) && fs.existsSync("/usr/bin/sandbox-exec");

test.if(isolatedChez)("a standalone project cannot write below an unenrolled exact chezmoi directory", () => {
	const f = fixture();
	try {
		fs.mkdirSync(f.rel("data", "chezmoi", "exact_owned"), { recursive: true });
		const destination = f.rel("owned", "clients"), bytes = read(f.policy);
		const request = { op: "new-sphere", name: "clients", destination, createFolder: true };
		const refused = f.cli(["plan", "-"], request);
		expect(refused.status).toBe(1);
		expect(refused.reply?.refused).toContain(`chezmoi owns ${f.rel("owned")}`);
		expect(refused.reply?.chezmoiOwner).toEqual({ status: "managed", path: f.rel("owned") });
		expect(fs.existsSync(destination)).toBe(false);
		expect(read(f.policy)).toBe(bytes);
		fs.mkdirSync(destination, { recursive: true });
		f.apply(f.plan(request));
		expect(JSON.parse(read(f.policy)).spheres).toContainEqual(expect.objectContaining({ name: "clients" }));
	} finally { f.close(); }
});

test.if(isolatedChez)("plain consent protects a managed file and permits a nearby unmanaged edit", () => {
	const f = fixture();
	try {
		const managed = skill(f.a, "managed"), plain = skill(f.a, "plain");
		const source = write(f.rel("data/chezmoi/a/skills/managed/SKILL.md"), read(managed));
		const old = read(managed);
		const edit = { op: "edit", fields: { description: "Kit value" } };
		f.grant(f.a);
		const refused = f.cli(["plan", "-"], { ...edit, path: managed });
		expect(refused.status).toBe(1);
		expect(refused.reply?.chezmoiOwner).toEqual({ status: "managed", path: managed, source });
		expect(read(managed)).toBe(old);
		expect(read(source)).toBe(old);
		f.apply(f.plan({ ...edit, path: plain }));
		expect(read(plain)).toContain("Kit value");
	} finally { f.close(); }
});

test.if(isolatedChez)("an unrelated template does not block an unmanaged file edit", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "plain"), marker = f.rel("unrelated-template-ran");
		write(f.rel("data/chezmoi/unrelated.txt.tmpl"), `{{ output "/usr/bin/touch" ${JSON.stringify(marker)} }}\n`);
		f.grant(f.a);
		f.apply(f.plan({ op: "edit", path: file, fields: { description: "Kit value" } }));
		expect(read(file)).toContain("Kit value");
		expect(fs.existsSync(marker)).toBe(false);
	} finally { f.close(); }
});

test.if(isolatedChez)("a consent grant survives a restart that renumbers the disk", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "plain");
		f.grant(f.a);
		const consentFile = f.rel("state/simul/kit-consent.json");
		const saved = JSON.parse(read(consentFile));
		// macOS numbers devices at mount time. Inode and birth time stay the same across a restart.
		for (const anchor of saved.grants[0].anchors) anchor.dev = String(BigInt(anchor.dev) + 1n);
		json(consentFile, saved);
		f.apply(f.plan({ op: "edit", path: file, fields: { description: "Kit value" } }));
		expect(read(file)).toContain("Kit value");
		saved.grants[0].anchors.at(-1).ino = String(BigInt(saved.grants[0].anchors.at(-1).ino) + 1n);
		json(consentFile, saved);
		const refused = f.cli(["plan", "-"], { op: "edit", path: file, fields: { description: "Other value" } });
		expect(refused.status).toBe(1);
		expect(refused.reply?.refused).toContain(`An enrolled path changed identity: ${f.a}`);
	} finally { f.close(); }
});

test.if(isolatedChez)("Apply and Finish each check whether a plain path became managed", () => {
	const f = fixture();
	try {
		const applyFile = skill(f.a, "apply"), finishFile = skill(f.a, "finish");
		const old = read(applyFile), finishOld = read(finishFile);
		f.grant(f.a);
		const edit = { op: "edit", fields: { description: "Kit value" } };
		const draft = f.plan({ ...edit, path: applyFile }), finish = f.plan({ ...edit, path: finishFile });
		expect(f.cli(["apply", finish.id, finish.effect, "--yes"], undefined, "pending").crash).toBe("SIGKILL");
		const source = write(f.rel("data/chezmoi/a/skills/apply/SKILL.md"), old);
		const stopped = f.cli(["apply", draft.id, draft.effect, "--yes"]);
		expect(stopped.status).toBe(1);
		expect(stopped.reply).toMatchObject({ phase: "planned", chezmoiOwner: { status: "managed", path: applyFile, source } });
		const finishSource = write(f.rel("data/chezmoi/a/skills/finish/SKILL.md"), finishOld);
		const recovery = f.cli(["recover", finish.id, "finish", "--yes"]);
		expect(recovery.status).toBe(1);
		expect(recovery.reply).toMatchObject({ phase: "pending", chezmoiOwner: { status: "managed", path: finishFile, source: finishSource } });
		expect(read(applyFile)).toBe(old);
		expect(read(finishFile)).toBe(finishOld);
	} finally { f.close(); }
});

test.if(isolatedChez)("move checks an undeployed destination using the configured roots and template environment", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "incoming"), target = f.rel("b", "skills", "incoming");
		const source = f.rel("custom", "repo");
		write(f.rel("custom/.chezmoiroot"), "repo\n");
		write(path.join(source, ".chezmoiignore"), '{{ if ne (env "KIT_FIXTURE_OWN_MOVES") "yes" }}\n**\n{{ end }}\n');
		write(path.join(source, "skills/incoming/SKILL.md"), read(file));
		write(f.rel("config-dirs/chezmoi/chezmoi.toml"), `sourceDir = ${JSON.stringify(f.rel("custom"))}\ndestDir = ${JSON.stringify(f.b)}\n`);
		Object.assign(f.env, { KIT_FIXTURE_OWN_MOVES: "yes" });
		f.grant(f.a);
		f.grant(f.b);
		const stopped = f.cli(["plan", "-"], { op: "move", path: file, destination: f.b });
		expect(stopped.status).toBe(1);
		expect(stopped.reply?.chezmoiOwner).toEqual({ status: "managed", path: target });
		expect(fs.existsSync(target)).toBe(false);
		expect(read(file)).toContain("name: incoming");
	} finally { f.close(); }
});

test.if(isolatedChez)("Preview and Apply protect a missing folder matched by a literal chezmoi remove rule", () => {
	const f = fixture();
	try {
		fs.mkdirSync(f.rel("work"));
		const destination = f.rel("work", "doomed");
		const request = { op: "new-sphere", name: "doomed", destination, createFolder: true };
		const draft = f.plan(request), before = read(f.policy);
		write(f.rel("data/chezmoi/.chezmoiremove"), "work/doomed # remove this folder\nelsewhere/*\n");
		for (const attempt of [f.cli(["plan", "-"], request), f.cli(["apply", draft.id, draft.effect, "--yes"])]) {
			expect(attempt.status).toBe(1);
			expect(attempt.reply?.chezmoiOwner).toEqual({ status: "managed", path: destination });
		}
		expect(fs.existsSync(destination)).toBe(false);
		expect(read(f.policy)).toBe(before);
		const allowed = f.rel("work", "allowed");
		const allowedDraft = f.plan({ ...request, name: "allowed", destination: allowed });
		f.ok(["apply", allowedDraft.id, allowedDraft.effect, "--yes"]);
		expect(fs.statSync(allowed).isDirectory()).toBe(true);
	} finally { f.close(); }
});

test.if(isolatedChez)("move protects a missing descendant matched by a chezmoi remove rule", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "incoming"), target = f.rel("b", "skills", "incoming", "SKILL.md");
		write(f.rel("data/chezmoi/.chezmoiremove"), "b/skills/incoming/SKILL.md\n");
		f.grant(f.a);
		f.grant(f.b);
		const stopped = f.cli(["plan", "-"], { op: "move", path: file, destination: f.b });
		expect(stopped.status).toBe(1);
		expect(stopped.reply?.chezmoiOwner).toEqual({ status: "managed", path: target });
		expect(fs.existsSync(target)).toBe(false);
		expect(read(file)).toContain("name: incoming");
	} finally { f.close(); }
});

test.if(isolatedChez)("a nested remove template only blocks prospective changes in its destination tree", () => {
	const f = fixture();
	try {
		fs.mkdirSync(f.rel(".workspace"));
		write(f.rel("data/chezmoi/private_dot_workspace/.chezmoiremove.tmpl"), '{{ print "doomed" }}\n');
		const destination = f.rel(".workspace", "doomed");
		const request = { op: "new-sphere", name: "doomed", destination, createFolder: true };
		const stopped = f.cli(["plan", "-"], request);
		expect(stopped.status).toBe(1);
		expect(stopped.reply?.chezmoiOwner).toEqual({ status: "unknown", path: destination, cause: "rule" });
		expect(fs.existsSync(destination)).toBe(false);
		const allowed = f.rel("unrelated");
		const allowedDraft = f.plan({ ...request, name: "unrelated", destination: allowed });
		f.ok(["apply", allowedDraft.id, allowedDraft.effect, "--yes"]);
		expect(fs.statSync(allowed).isDirectory()).toBe(true);
	} finally { f.close(); }
});

test.if(isolatedChez)("an incomplete chezmoi listing cannot authorize an edit", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "item"), old = read(file);
		// chezmoi managed stops on this unrelated entry: it exits zero before 2.75.1, and fails since.
		fs.mkdirSync(f.rel("0-bad-entry"));
		write(f.rel("data/chezmoi/create_0-bad-entry"), "Cannot create this over a directory.\n");
		const source = write(f.rel("data/chezmoi/a/skills/item/SKILL.md"), old);
		f.grant(f.a);
		const stopped = f.cli(["plan", "-"], { op: "edit", path: file, fields: { description: "Kit value" } });
		expect(stopped.status).toBe(1);
		expect(stopped.reply?.chezmoiOwner).toEqual({ status: "managed", path: file, source });
		expect(stopped.reply?.refused).not.toContain("bad-entry");
		expect(read(file)).toBe(old);
	} finally { f.close(); }
});

test.if(isolatedChez)("an entry chezmoi cannot build does not block an unmanaged edit, but a source it cannot read does", () => {
	const f = fixture();
	try {
		fs.mkdirSync(f.rel("0-bad-entry"));
		write(f.rel("data/chezmoi/create_0-bad-entry"), "Cannot create this over a directory.\n");
		const file = skill(f.a, "plain");
		f.grant(f.a);
		f.apply(f.plan({ op: "edit", path: file, fields: { description: "Kit value" } }));
		expect(read(file)).toContain("Kit value");
		const old = read(file);
		write(f.rel("data/chezmoi/.chezmoiignore"), "{{ unknownFunction }}\n");
		const stopped = f.cli(["plan", "-"], { op: "edit", path: file, fields: { description: "Other value" } });
		expect(stopped.status).toBe(1);
		expect(stopped.reply?.chezmoiOwner).toEqual({ status: "unknown", path: file, cause: "error" });
		expect(read(file)).toBe(old);
	} finally { f.close(); }
});

test.if(isolatedChez)("a new path is refused by its source entry when the chezmoi listing stops early", () => {
	const f = fixture();
	try {
		fs.mkdirSync(f.rel("0-bad-entry"));
		write(f.rel("data/chezmoi/create_0-bad-entry"), "Cannot create this over a directory.\n");
		const file = skill(f.a, "incoming"), target = f.rel("b", "skills", "incoming");
		// chezmoi lists nothing here, so only the source names show the owner.
		fs.mkdirSync(f.rel("b", "skills"));
		write(f.rel("data/chezmoi/b/skills/incoming/private_SKILL.md.tmpl"), read(file));
		f.grant(f.a);
		f.grant(f.b);
		const stopped = f.cli(["plan", "-"], { op: "move", path: file, destination: f.b });
		expect(stopped.status).toBe(1);
		expect(stopped.reply?.chezmoiOwner).toEqual({ status: "managed", path: target });
		expect(fs.existsSync(target)).toBe(false);
	} finally { f.close(); }
});

test.if(isolatedChez)("suffixes, externals and destination links still show the owner of a new path", () => {
	const f = fixture();
	try {
		fs.mkdirSync(f.rel("0-bad-entry"));
		write(f.rel("data/chezmoi/create_0-bad-entry"), "Cannot create this over a directory.\n");
		write(f.rel("config/chezmoi/chezmoi.toml"), 'encryption = "age"\n[age]\nsuffix = "-cipher"\n');
		const file = skill(f.a, "incoming"), target = f.rel("b", "skills", "incoming"), src = f.rel("data/chezmoi");
		fs.mkdirSync(f.rel("b", "skills"));
		fs.symlinkSync(f.b, f.rel("z-alias"));
		f.grant(f.a);
		f.grant(f.b);
		const move = { op: "move", path: file, destination: f.b };
		const owners: [string, string, string][] = [
			["b/skills/encrypted_incoming.literal.tmpl.age", "x\n", target],
			["b/skills/encrypted_incoming-cipher", "x\n", target],
			["b/skills/modify_incoming.py", "x\n", target],
			["b/skills/modify_incoming.PY", "x\n", target],
			[".chezmoiexternal.toml", '["label"]\ntype = "file"\nurl = "https://example.invalid/x"\ntargetPath = "b/skills/incoming"\n', target],
			[".chezmoiexternal.jsonc", '{ // An external\n"b/skills/incoming": { "type": "file", "url": "https://example.invalid/x" } }\n', target],
			[".chezmoiexternal.json", '{ "label": { "type": "file", "url": "https://example.invalid/x", "TargetPath": "b/skills/incoming" } }\n', target],
			["z-alias/skills/incoming/SKILL.md", "x\n", f.rel("z-alias", "skills", "incoming")],
		];
		for (const [name, text, owner] of owners) {
			const entry = write(path.join(src, name), text);
			expect([name, f.cli(["plan", "-"], move).reply?.chezmoiOwner]).toEqual([name, { status: "managed", path: owner }]);
			fs.rmSync(entry);
		}
		write(path.join(src, ".chezmoiremove"), '# chezmoi:template:left-delimiter=[[ right-delimiter=]]\n[[ "b/skills/incoming" ]]\n');
		expect(f.cli(["plan", "-"], move).reply?.chezmoiOwner).toMatchObject({ status: "unknown", cause: "rule" });
		expect(fs.existsSync(target)).toBe(false);
	} finally { f.close(); }
}, 120_000);

test.if(isolatedChez)("a source entry that reaches an existing file through a destination link refuses", () => {
	const f = fixture();
	try {
		fs.mkdirSync(f.rel("0-bad-entry"));
		write(f.rel("data/chezmoi/create_0-bad-entry"), "Cannot create this over a directory.\n");
		const file = skill(f.a, "item"), old = read(file);
		fs.symlinkSync(f.a, f.rel("z-alias"));
		const source = write(f.rel("data/chezmoi/z-alias/skills/item/SKILL.md"), old);
		f.grant(f.a);
		const stopped = f.cli(["plan", "-"], { op: "edit", path: file, fields: { description: "Kit value" } });
		expect(stopped.reply?.chezmoiOwner).toEqual({ status: "managed", path: f.rel("z-alias", "skills", "item", "SKILL.md"), source });
		expect(read(file)).toBe(old);
	} finally { f.close(); }
});

test.if(isolatedChez)("a configured chezmoi source folder that does not exist does not block an edit", () => {
	const f = fixture();
	try {
		write(f.rel("config/chezmoi/chezmoi.toml"), `sourceDir = ${JSON.stringify(f.rel("missing-source"))}\n`);
		const file = skill(f.a, "item");
		f.grant(f.a);
		f.apply(f.plan({ op: "edit", path: file, fields: { description: "Kit value" } }));
		expect(read(file)).toContain("Kit value");
	} finally { f.close(); }
});

test.if(isolatedChez)("a broken source link and a process template do not hide the owner of a path", () => {
	const f = fixture();
	try {
		const src = f.rel("data/chezmoi"), marker = f.rel("template-ran");
		// chezmoi status would render this template before it answers.
		write(path.join(src, "unrelated.txt.tmpl"), `{{ output "/usr/bin/touch" ${JSON.stringify(marker)} }}\n`);
		// chezmoi execute-template stops at a broken link, even in an ignored source folder.
		fs.mkdirSync(path.join(src, ".bundles"), { recursive: true });
		fs.symlinkSync(f.rel("gone", "SKILL.md"), path.join(src, ".bundles", "SKILL.md"));
		const managed = skill(f.a, "managed"), incoming = skill(f.a, "incoming");
		const source = write(path.join(src, "a/skills/managed/SKILL.md"), read(managed));
		f.grant(f.a);
		f.grant(f.b);
		const edit = f.cli(["plan", "-"], { op: "edit", path: managed, fields: { description: "Kit value" } });
		expect(edit.reply?.chezmoiOwner).toEqual({ status: "managed", path: managed, source });
		const move = f.plan({ op: "move", path: incoming, destination: f.b });
		expect(move.phase).toBe("planned");
		expect(fs.existsSync(marker)).toBe(false);
	} finally { f.close(); }
});

test.if(isolatedChez)("a chezmoi link into a source folder that chezmoi ignores takes new items there", () => {
	const f = fixture();
	try {
		const src = f.rel("data/chezmoi"), held = f.rel("data/chezmoi/.agent-bundles/b/skills");
		fs.mkdirSync(held, { recursive: true });
		fs.mkdirSync(path.join(src, ".git"));
		// chezmoi manages the link itself. The folder that it reaches is not source state.
		write(path.join(src, "b", "symlink_skills"), held);
		fs.symlinkSync(held, f.rel("b", "skills"));
		const file = skill(f.a, "incoming"), old = read(file);
		f.grant(f.a);
		const move = { op: "move", path: file, destination: f.b };
		expect(f.cli(["plan", "-"], move).reply?.consentTarget).toBe(held);
		f.grant(held);
		const p = f.plan(move);
		f.apply(p);
		expect(read(path.join(held, "incoming", "SKILL.md"))).toBe(old);
		expect(read(f.rel("b", "skills", "incoming", "SKILL.md"))).toBe(old);
		expect(fs.lstatSync(f.rel("b", "skills")).isSymbolicLink()).toBe(true);
		f.undo(p);
		expect(fs.existsSync(path.join(held, "incoming"))).toBe(false);
		expect(read(file)).toBe(old);
	} finally { f.close(); }
}, 120_000);

test.if(isolatedChez)("Kit edits an MCP file through a chezmoi link and does not move an item that is a link", () => {
	const f = fixture();
	try {
		const src = f.rel("data/chezmoi"), held = f.rel("data/chezmoi/.agent-bundles/a");
		const mcp = json(path.join(held, "mcp.json"), { mcpServers: { item: { command: "true" }, kept: { command: "true" } } });
		write(path.join(src, "a", "symlink_mcp.json"), mcp);
		fs.symlinkSync(mcp, path.join(f.a, "mcp.json"));
		const linked = skill(f.rel("elsewhere"), "linked");
		fs.mkdirSync(path.join(f.a, "skills"), { recursive: true });
		fs.symlinkSync(path.dirname(linked), path.join(f.a, "skills", "linked"));
		for (const folder of [f.a, held, f.rel("elsewhere"), f.b]) f.grant(folder);
		f.apply(f.plan({ op: "remove", path: path.join(f.a, "mcp.json"), name: "item" }));
		expect(Object.keys(JSON.parse(read(mcp)).mcpServers)).toEqual(["kept"]);
		expect(fs.lstatSync(path.join(f.a, "mcp.json")).isSymbolicLink()).toBe(true);
		f.refuse(["plan", "-"], /is a link\. Change the folder that it reaches instead/,
			{ op: "move", path: path.join(f.a, "skills", "linked", "SKILL.md"), destination: f.b });
		expect(fs.existsSync(linked)).toBe(true);
	} finally { f.close(); }
}, 120_000);

test.if(isolatedChez)("an MCP file behind a templated chezmoi link takes edit, remove and move, each with Undo", () => {
	const f = fixture();
	try {
		// The layout of a bundle whose skills already live in `.agent-bundles`: a private
		// mcp.json reached through a `symlink_mcp.json.tmpl` that names `.chezmoi.sourceDir`.
		const src = f.rel("data/chezmoi"), held = path.join(src, ".agent-bundles/a/mcp.json");
		fs.mkdirSync(path.join(src, ".git"), { recursive: true });
		json(held, { mcpServers: { mail: { command: "true", timeout: 30 }, item: { type: "http", url: "https://example.invalid/mcp", enabled: false } } });
		fs.chmodSync(held, 0o600);
		write(path.join(src, "a", "symlink_mcp.json.tmpl"), "{{ .chezmoi.sourceDir }}/.agent-bundles/a/mcp.json\n");
		const link = path.join(f.a, "mcp.json");
		fs.symlinkSync(held, link);
		const old = read(held), servers = () => Object.keys(JSON.parse(read(held)).mcpServers);
		const chezmoi = (...args: string[]) => Bun.spawnSync([chez!, ...args], { env: f.env, stdout: "pipe", stderr: "pipe" });
		const clean = () => {
			expect(fs.lstatSync(link).isSymbolicLink()).toBe(true);
			expect(fs.statSync(held).mode & 0o777).toBe(0o600);
			// A later `chezmoi apply` changes nothing: chezmoi owns the link, not the file it reaches.
			const verify = chezmoi("verify", "--no-tty");
			expect(verify.stderr.toString()).toBe("");
			expect(verify.exitCode).toBe(0);
		};
		clean();
		f.grant(f.a);
		const edit = { op: "edit", path: link, name: "item", fields: { url: "https://example.invalid/other" } };
		expect(f.cli(["plan", "-"], edit).reply?.consentTarget).toBe(path.dirname(held));
		f.grant(path.dirname(held));
		f.grant(f.b);
		const edited = f.plan(edit);
		f.apply(edited);
		expect(JSON.parse(read(held)).mcpServers.item.url).toBe("https://example.invalid/other");
		clean();
		f.undo(edited);
		expect(read(held)).toBe(old);
		const removed = f.plan({ op: "remove", path: link, name: "item" });
		f.apply(removed);
		expect(servers()).toEqual(["mail"]);
		expect(JSON.parse(read(path.join(f.shelf, "mcp.json"))).mcpServers.item.url).toBe("https://example.invalid/mcp");
		clean();
		f.undo(removed);
		expect(read(held)).toBe(old);
		const moved = f.plan({ op: "move", path: link, name: "item", destination: f.b });
		f.apply(moved);
		expect(servers()).toEqual(["mail"]);
		expect(Object.keys(JSON.parse(read(path.join(f.b, "mcp.json"))).mcpServers)).toEqual(["item"]);
		clean();
		f.undo(moved);
		expect(read(held)).toBe(old);
		expect(fs.existsSync(path.join(f.b, "mcp.json"))).toBe(false);
		clean();
	} finally { f.close(); }
}, 120_000);

test.if(isolatedChez)("only a deployed chezmoi link into a dot folder of its source opens the folder behind it", () => {
	const f = fixture();
	try {
		const src = f.rel("data/chezmoi"), file = skill(f.a, "incoming");
		const move = { op: "move", path: file, destination: f.b };
		f.grant(f.a);
		// A link that chezmoi does not manage, into source state and into another home folder. Kit refuses before it asks for a folder.
		for (const held of [path.join(src, "b-skills"), path.join(src, ".agent-bundles/b/skills"), f.rel("elsewhere/skills")]) {
			fs.mkdirSync(held, { recursive: true });
			fs.symlinkSync(held, f.rel("b", "skills"));
			f.refuse(["plan", "-"], /symbolic link changes the write path/, move);
			f.grant(held);
			f.refuse(["plan", "-"], /symbolic link changes the write path/, move);
			expect(fs.readdirSync(held)).toEqual([]);
			fs.unlinkSync(f.rel("b", "skills"));
		}
		// chezmoi manages this link, but it reaches source state.
		write(path.join(src, "b", "symlink_skills"), path.join(src, "b-skills"));
		fs.symlinkSync(path.join(src, "b-skills"), f.rel("b", "skills"));
		f.refuse(["plan", "-"], /symbolic link changes the write path/, move);
		expect(fs.readdirSync(path.join(src, "b-skills"))).toEqual([]);
	} finally { f.close(); }
}, 120_000);

test.if(isolatedChez)("Apply refuses when chezmoi now declares another target for the link", () => {
	const f = fixture();
	try {
		const src = f.rel("data/chezmoi"), held = f.rel("data/chezmoi/.agent-bundles/b/skills");
		fs.mkdirSync(held, { recursive: true });
		write(path.join(src, "b", "symlink_skills"), held);
		fs.symlinkSync(held, f.rel("b", "skills"));
		const file = skill(f.a, "incoming"), old = read(file);
		f.grant(f.a);
		f.grant(held);
		const p = f.plan({ op: "move", path: file, destination: f.b });
		write(path.join(src, "b", "symlink_skills"), f.rel("data/chezmoi/.agent-bundles/other"));
		f.refuse(["apply", p.id, p.effect, "--yes"], /symbolic link changes the write path/);
		expect(fs.existsSync(path.join(held, "incoming"))).toBe(false);
		expect(read(file)).toBe(old);
	} finally { f.close(); }
});

test.if(isolatedChez)("a folder that chezmoi creates only for an external does not own the chezmoi source", () => {
	const f = fixture();
	try {
		// chezmoi lists data as a folder with no source of its own, above its source folder.
		const src = f.rel("data/chezmoi"), held = f.rel("data/chezmoi/.agent-bundles/b/skills");
		write(path.join(src, ".chezmoiexternal.toml"), '["data/ext"]\ntype = "file"\nurl = "https://example.invalid/x"\n');
		fs.mkdirSync(held, { recursive: true });
		write(path.join(src, "b", "symlink_skills"), held);
		fs.symlinkSync(held, f.rel("b", "skills"));
		const file = skill(f.a, "incoming");
		f.grant(f.a);
		f.grant(held);
		expect(f.plan({ op: "move", path: file, destination: f.b }).phase).toBe("planned");
	} finally { f.close(); }
});

test.if(isolatedChez)("an owner check that runs out of time says so", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "item"), old = read(file);
		fs.mkdirSync(f.rel("data/chezmoi"), { recursive: true });
		f.grant(f.a);
		Object.assign(f.env, { SIMUL_KIT_TEST_DISCOVERY_MS: "1" });
		const stopped = f.cli(["plan", "-"], { op: "edit", path: file, fields: { description: "Kit value" } });
		expect(stopped.reply?.chezmoiOwner).toEqual({ status: "unknown", path: file, cause: "timeout" });
		expect(read(file)).toBe(old);
	} finally { f.close(); }
});

test.if(isolatedChez)("Kit refuses when an ignore template needs to start a process", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "item"), marker = f.rel("owner-check-escaped");
		write(f.rel("data/chezmoi/.chezmoiignore"), `{{ output "/usr/bin/touch" ${JSON.stringify(marker)} }}\n`);
		write(f.rel("data/chezmoi/a/skills/item/SKILL.md"), read(file));
		f.grant(f.a);
		const stopped = f.cli(["plan", "-"], { op: "edit", path: file, fields: { description: "Kit value" } });
		expect(stopped.status).toBe(1);
		expect(stopped.reply?.chezmoiOwner).toEqual({ status: "unknown", path: file, cause: "needs-program" });
		expect(stopped.reply?.refused).not.toContain(marker);
		expect(fs.existsSync(marker)).toBe(false);
	} finally { f.close(); }
});

test("the automatic owner check fails closed if the configured chezmoi executable is unavailable", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "item"), old = read(file);
		write(f.rel("config/chezmoi/chezmoi.toml"), "");
		fs.mkdirSync(f.rel("empty-bin"));
		Object.assign(f.env, { PATH: f.rel("empty-bin") });
		f.grant(f.a);
		const stopped = f.cli(["plan", "-"], { op: "edit", path: file, fields: { description: "Kit value" } });
		expect(stopped.status).toBe(1);
		expect(stopped.reply?.chezmoiOwner).toEqual({ status: "unknown", path: file, cause: "no-chezmoi" });
		expect(read(file)).toBe(old);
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

/** A policy deployed by chezmoi from `chez-source`, read through a linked config folder, with its exact owner enrolled. */
function linkedSphere() {
	const f = fixture();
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
		return { f, src, dest, config, source, initial, alias, request };
	} catch (error) {
		f.close();
		throw error;
	}
}

test.skipIf(!chez)("A new linked sphere discloses and deploys the exact enrolled owner", () => {
	const { f, src, dest, config, source, initial, alias, request } = linkedSphere();
	let tmpAlias: string | undefined;
	try {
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
	} finally {
		if (tmpAlias) fs.rmSync(tmpAlias, { recursive: true, force: true });
		f.close();
	}
});

test.if(isolatedChez)("Put back closes a linked sphere Undo when chezmoi owns its staged policy copy", () => {
	const { f, source, src, dest, request } = linkedSphere();
	try {
		const started = f.plan({ ...request, createFolder: true });
		f.ok(["apply", started.id, started.effect, "--yes"]);
		const bytes = read(source), inode = fs.statSync(request.destination).ino;
		expect(f.cli(["undo", started.id, "--yes"], undefined, "staged:1").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", started.id]).undo!;
		const temp = path.join(path.dirname(source), `.kit-write-${undo}-1`), copy = read(temp);
		// The enrolled source is also the host's chezmoi source. Its other entries are not enrolled.
		write(path.join(dest, "chezmoi/chezmoi.toml"), `sourceDir = ${JSON.stringify(src)}\ndestDir = ${JSON.stringify(dest)}\n`);
		const done = f.ok(["recover", started.id, "put-back", "--yes"]);
		expect(done).toMatchObject({ phase: "done", undo: null, kept: [temp], actions: [] });
		expect(f.ok(["recover", undo])).toMatchObject({ phase: "done", kept: [temp], actions: [] });
		expect(read(temp)).toBe(copy);
		expect([read(source), read(f.policy)]).toEqual([bytes, bytes]);
		expect(fs.statSync(request.destination).ino).toBe(inode);
	} finally { f.close(); }
});

test.skipIf(!chez)("A new linked sphere with its own folder refuses Undo after a later write to the deployed policy", () => {
	const { f, source, initial, request } = linkedSphere();
	try {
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
	} finally {
		f.close();
	}
});

test.skipIf(!chez)("A change refuses to deploy over edits that wait in the chezmoi source", () => {
	const { f, source, initial, request } = linkedSphere();
	try {
		const waiting = `${initial}\n`;
		write(source, waiting);
		f.refuse(["plan", "-"], /has pending edits/, request);
		expect(read(source)).toBe(waiting);
		expect(read(f.policy)).toBe(initial);
	} finally { f.close(); }
});

// One test per crash point: each case starts eleven processes, so one loop over all points outgrew its time under load.
for (const point of ["pending", "prepared:0", "receipt:0", "effect:1", "done"]) {
	test.skipIf(!chez)(`A new linked sphere Undo stopped in put-back at ${point} keeps a later policy write and the folder`, () => {
		const { f, source, request } = linkedSphere();
		try {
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
		} finally {
			f.close();
		}
	});
}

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
		const check = f.cli(["plan", "-"], request);
		if (isolatedChez) expect(check.reply?.phase).toBe("planned");
		else expect(check.reply?.chezmoiOwner).toEqual({ status: "unknown", path: file, cause: "no-sandbox" });
		f.refuse(["consent", "grant", "-", "--yes"], /matching chezmoi source entry.*choose an unmanaged folder/, { target: f.b, config });
		const badConfig = { ...config, config: write(f.rel("chez-conf/invalid.toml"), "[invalid\n") };
		f.refuse(["consent", "grant", "-", "--yes"], /could not check chezmoi ownership.*Check your trusted chezmoi setup/, { target: f.a, config: badConfig });
		write(path.join(src, "a/skills/plain/SKILL.md"), read(file));
		const denied = f.cli(["plan", "-"], request);
		expect(denied.reply?.chezmoiOwner).toEqual(isolatedChez ? { status: "managed", path: file, source: path.join(src, "a/skills/plain/SKILL.md") }
			: { status: "unknown", path: file, cause: "no-sandbox" });
		fs.rmSync(path.join(src, "a"), { recursive: true });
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

test("reading ignore rules starts no program that the repository's config names", () => {
	const f = fixture();
	try {
		const repo = f.rel("repo"), ran = f.rel("ran"), hook = f.rel("watch");
		write(hook, `#!/bin/sh\ntouch '${ran}'\n`);
		fs.chmodSync(hook, 0o755);
		write(path.join(repo, ".gitignore"), "hidden\n");
		for (const args of [["init", "-q"], ["config", "core.fsmonitor", hook]]) Bun.spawnSync(["git", ...args], { cwd: repo, env: f.env });
		expect(ignored(path.join(repo, "bundle/hidden"), path.join(repo, "bundle"))).toBe(true);
		expect(fs.existsSync(ran)).toBe(false);
	} finally { f.close(); }
});
