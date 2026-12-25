import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { read } from "./kit-engine-fixture";
import { kitSourceCli, sourceFixture, upstreamPath, write, type SourceDraft } from "./kit-source-fixture";
import { HANG_MS } from "./scratch";

const loginTest = "Use my Git login calls the credential helper only for the approved HTTPS host";

/**
 * An upstream behind loopback HTTPS hosts that ask for a login, and a credential helper approved for the first
 * host. The helper records each host it serves. Each part of the login test starts here, so one test runs only
 * a few Kit fetches.
 */
function loginHost() {
	const f = sourceFixture();
	const servers: { stop: (closeActiveConnections: boolean) => void }[] = [];
	const close = () => {
		for (const server of servers) server.stop(true);
		f.close();
	};
	try {
		const remote = f.remote();
		const crt = f.rel("loopback.crt"), key = f.rel("loopback.key");
		const config = write(f.rel("openssl.cnf"), `[req]
distinguished_name = subject
x509_extensions = extensions
prompt = no
[subject]
CN = 127.0.0.1
[extensions]
subjectAltName = IP:127.0.0.1
basicConstraints = critical,CA:TRUE
keyUsage = critical,digitalSignature,keyEncipherment,keyCertSign
extendedKeyUsage = serverAuth
`);
		const cert = Bun.spawnSync(["openssl", "req", "-newkey", "rsa:2048", "-nodes", "-x509", "-days", "1",
			"-config", config, "-keyout", key, "-out", crt], { env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
		if (!cert.success) throw new Error(cert.stderr.toString());
		const credential = `Basic ${Buffer.from("fixture-user:fixture-pass").toString("base64")}`;
		function serve() {
			const seen: { authenticated: boolean; path: string }[] = [];
			const server = Bun.serve({ hostname: "127.0.0.1", port: 0, tls: { cert: Bun.file(crt), key: Bun.file(key) },
				async fetch(request) {
					const url = new URL(request.url), authenticated = request.headers.get("authorization") === credential;
					seen.push({ authenticated, path: url.pathname });
					if (!authenticated) return new Response(null, { status: 401, headers: { "WWW-Authenticate": 'Basic realm="Kit fixture"' } });
					const body = request.method === "POST" ? new Uint8Array(await request.arrayBuffer()) : undefined;
					const p = Bun.spawnSync(["git", "http-backend"], {
						env: { ...f.env, GIT_PROJECT_ROOT: f.root, GIT_HTTP_EXPORT_ALL: "1", PATH_INFO: url.pathname,
							REQUEST_METHOD: request.method, QUERY_STRING: url.search.slice(1),
							CONTENT_TYPE: request.headers.get("content-type") ?? "", CONTENT_LENGTH: String(body?.length ?? 0),
							HTTP_GIT_PROTOCOL: request.headers.get("git-protocol") ?? "" },
						stdin: body ?? "ignore", stdout: "pipe", stderr: "pipe",
					});
					const end = p.stdout.indexOf("\r\n\r\n");
					if (!p.success || end < 0) return new Response(p.stderr.toString(), { status: 500 });
					const headers = new Headers();
					for (const line of p.stdout.subarray(0, end).toString().split("\r\n")) {
						const colon = line.indexOf(":");
						if (colon !== -1) headers.append(line.slice(0, colon), line.slice(colon + 1).trim());
					}
					return new Response(p.stdout.subarray(end + 4), { status: Number(headers.get("Status")?.slice(0, 3) ?? 200), headers });
				},
			});
			servers.push(server);
			f.gitConfig(`http.${server.url.origin}.sslCAInfo`, crt);
			return { url: new URL(`/${remote.bare.split("/").at(-1)}`, server.url), seen };
		}
		const approved = serve();
		const marker = f.rel("helper-hosts");
		const helper = write(f.rel("credential-fixture"), `#!/bin/sh
case "$1" in
  get)
    while IFS= read -r line; do
      case "$line" in host=*) printf '%s\\n' "\${line#host=}" >> '${marker}';; esac
    done
    cat "$HOME/kit-login"
    ;;
esac
`);
		fs.chmodSync(helper, 0o755);
		// A helper such as gh or store finds its login in the home folder.
		write(f.rel("kit-login"), "username=fixture-user\npassword=fixture-pass\n");
		f.gitConfig(`credential.${approved.url.origin}.helper`, helper);
		async function source(verb: "helpers" | "resolve" | "add" | "check", request: object, env: Record<string, string> = f.env) {
			const p = Bun.spawn([process.execPath, kitSourceCli, "source", verb, "-", "--json"], {
				cwd: f.aProject, env, stdin: Buffer.from(JSON.stringify(request)),
				stdout: "pipe", stderr: "pipe", signal: AbortSignal.timeout(HANG_MS),
			});
			const [status, stdout, stderr] = await Promise.all([p.exited, new Response(p.stdout).text(), new Response(p.stderr).text()]);
			return { status, stdout, stderr };
		}
		/** The request fields of a confirmed consent sheet for this address. */
		async function consent(input: string, env?: Record<string, string>) {
			const listed = await source("helpers", { input }, env);
			if (listed.status !== 0) throw new Error(JSON.stringify(listed));
			const { helpers, approve } = JSON.parse(listed.stdout) as { helpers: string[]; approve: string };
			return { listed: helpers, request: { input, login: true, helpers: approve } };
		}
		return { f, remote, serve, approved, marker, helper, source, consent, close };
	} catch (error) {
		close();
		throw error;
	}
}

test(`${loginTest} (resolve)`, async () => {
	const h = loginHost();
	try {
		const { remote, approved, marker, source, consent } = h, other = h.serve();
		const withoutLogin = await source("resolve", { input: approved.url.href, login: false });
		expect(withoutLogin.status).not.toBe(0);
		expect(approved.seen).toContainEqual({ authenticated: false, path: `${approved.url.pathname}/info/refs` });
		expect(fs.existsSync(marker)).toBe(false);
		const withLogin = await source("resolve", (await consent(approved.url.href)).request);
		if (withLogin.status !== 0) throw new Error(JSON.stringify({ withLogin, seen: approved.seen }));
		expect(JSON.parse(withLogin.stdout).commit).toBe(remote.initial);
		expect(approved.seen).toContainEqual({ authenticated: true, path: `${approved.url.pathname}/info/refs` });
		const hosts = read(marker).trim().split("\n");
		expect([...new Set(hosts)]).toEqual([approved.url.host]);
		// Git itself keeps the empty home: a .netrc of the user's home signs in nowhere.
		write(h.f.rel(".netrc"), "machine 127.0.0.1 login fixture-user password fixture-pass\n");
		const unapproved = await source("resolve", (await consent(other.url.href)).request);
		expect(unapproved.status).not.toBe(0);
		expect(other.seen).toContainEqual({ authenticated: false, path: `${other.url.pathname}/info/refs` });
		expect(other.seen.some(request => request.authenticated)).toBe(false);
		expect(read(marker).trim().split("\n")).toEqual(hosts);
	} finally { h.close(); }
}, HANG_MS);

test(`${loginTest} (check)`, async () => {
	const h = loginHost();
	try {
		const { f, remote, approved, marker, source, consent } = h;
		const resolved = await source("resolve", (await consent(approved.url.href)).request);
		if (resolved.status !== 0) throw new Error(JSON.stringify({ resolved, seen: approved.seen }));
		const add = await source("add", { candidate: JSON.parse(resolved.stdout).candidate, skills: [upstreamPath], spheres: ["a"] });
		if (add.status !== 0) throw new Error(JSON.stringify(add));
		const { draft } = JSON.parse(add.stdout) as { draft: SourceDraft };
		f.apply(draft);
		const id = draft.source.id;
		const commit = remote.markdown();
		fs.rmSync(marker);
		f.source("configure", { id, login: false });
		const refused = await source("check", { id });
		if (refused.status !== 0) throw new Error(JSON.stringify(refused));
		expect(f.current(id).commit).toBe(remote.initial);
		expect(fs.existsSync(marker)).toBe(false);
		f.useLogin(id);
		const update = await source("check", { id });
		if (update.status !== 0) throw new Error(JSON.stringify(update));
		expect(f.current(id).commit).toBe(commit);
		expect([...new Set(read(marker).trim().split("\n"))]).toEqual([approved.url.host]);
		// A helper that the user did not see: Kit runs none until the user approves the new list.
		f.gitConfig(`credential.${approved.url.origin}.helper`, "!false");
		remote.markdown("A later commit.");
		fs.rmSync(marker);
		const changed = await source("check", { id });
		if (changed.status !== 0) throw new Error(JSON.stringify(changed));
		expect(f.current(id).health?.kind).toBe("login-changed");
		expect(f.current(id).pending).toBeUndefined();
		expect(f.current(id).commit).toBe(commit);
		expect(fs.existsSync(marker)).toBe(false);
		f.useLogin(id);
		expect(f.current(id).health).toBeUndefined();
	} finally { h.close(); }
}, HANG_MS);

test("Use my Git login lists a helper of the system config and runs it only after the user approves it", async () => {
	const h = loginHost();
	try {
		const { f, remote, source, consent } = h, system = h.serve(), ran = f.rel("system-ran");
		const snippet = `!f() { echo "$1" >> '${ran}'; test "$1" = get && cat "$HOME/kit-login"; }; f`;
		const file = f.rel("system-gitconfig");
		// The reset drops a helper that Apple Git reads from its own share folder, so no test asks the Keychain.
		f.git(f.root, "config", "--file", file, "--add", "credential.helper", "");
		f.git(f.root, "config", "--file", file, "--add", `credential.${system.url.origin}.helper`, snippet);
		const env = { ...f.env, GIT_CONFIG_NOSYSTEM: "0", GIT_CONFIG_SYSTEM: file };
		const { listed, request } = await consent(system.url.href, env);
		expect(listed).toEqual([snippet]);
		const unseen = await source("resolve", { ...request, helpers: "0".repeat(64) }, env);
		expect(unseen.status).not.toBe(0);
		expect((await source("resolve", { input: system.url.href }, env)).status).not.toBe(0);
		expect(fs.existsSync(ran)).toBe(false);
		const resolved = await source("resolve", request, env);
		if (resolved.status !== 0) throw new Error(JSON.stringify({ resolved, seen: system.seen }));
		expect(JSON.parse(resolved.stdout).commit).toBe(remote.initial);
		expect(read(ran)).toContain("get");
	} finally { h.close(); }
}, HANG_MS);

/** Each form that gitcredentials(7) allows, in a home folder whose name the shell would split or expand. */
test("Use my Git login runs each helper form in the user's home folder, in Git's order", async () => {
	const h = loginHost();
	try {
		const { f, remote } = h, server = h.serve(), origin = server.url.origin;
		const home = f.rel("it's a $HOME folder"), log = path.join(home, "log"), trusted = f.rel("forms-exec");
		fs.mkdirSync(home);
		fs.mkdirSync(trusted);
		const systemExec = f.git(f.root, "--exec-path");
		for (const name of ["git-remote-http", "git-remote-https", "git-upload-pack"]) {
			const real = path.join(systemExec, name);
			if (fs.existsSync(real)) fs.symlinkSync(real, path.join(trusted, name));
		}
		write(path.join(home, "kit-login"), "username=fixture-user\npassword=fixture-pass\n");
		const script = `#!/bin/sh
for op; do :; done
echo "\${0##*/} $1 $op \${XDG_CONFIG_HOME-none}" >> "$HOME/log"
test "$op" = get && test "$1" = --answer && cat "$HOME/kit-login"
exit 0
`;
		for (const file of [path.join(trusted, "git-credential-kit-form"), f.rel("absolute-helper")]) {
			write(file, script);
			fs.chmodSync(file, 0o755);
		}
		const config = path.join(home, ".gitconfig");
		const add = (key: string, value: string) => f.git(f.root, "config", "--file", config, "--add", key, value);
		// Not spawnSync: this process serves the fetch.
		async function run(input: string, env: Record<string, string> = {}) {
			const p = Bun.spawn([process.execPath, "-e", `
			import { fetchSource, loginConsent } from ${JSON.stringify(path.join(import.meta.dir, "../src/kit/source-git.ts"))};
			const [repo, remote, installed] = process.argv.slice(1);
			const { helpers, approve } = loginConsent(remote);
			console.log(JSON.stringify({ helpers, commit: fetchSource(repo, remote, undefined, approve, undefined, installed).commit }));
		`, f.rel(`cache-${input}`), server.url.href, trusted], {
				cwd: f.aProject, env: { ...f.env, HOME: home, SIMUL_KIT_TEST_GIT_CONFIG: config, XDG_CONFIG_HOME: "", ...env }, stdin: "ignore", stdout: "pipe", stderr: "pipe",
				signal: AbortSignal.timeout(HANG_MS),
			});
			const [status, stdout, stderr] = await Promise.all([p.exited, new Response(p.stdout).text(), new Response(p.stderr).text()]);
			if (status !== 0) throw new Error(stderr);
			return JSON.parse(stdout) as { helpers: string[]; commit: string };
		}
		const snippet = `!f() { echo "snippet $1 \${XDG_CONFIG_HOME-none}" >> "$HOME/log"; }; f`;
		const absolute = `${f.rel("absolute-helper")} --answer`;
		// Kit trusts the loopback certificate only from a file inside the home folder.
		const crt = path.join(home, "loopback.crt");
		fs.copyFileSync(f.rel("loopback.crt"), crt);
		add(`http.${origin}.sslCAInfo`, crt);
		add("credential.helper", "!echo dropped >> \"$HOME/log\"");
		add("credential.helper", "");
		add(`credential.${origin}${server.url.pathname}.helper`, snippet);
		add("credential.https://elsewhere.invalid.helper", "!echo elsewhere >> \"$HOME/log\"");
		add("credential.helper", "kit-form --quiet");
		add(`credential.${origin}.helper`, absolute);
		const first = await run("none");
		// Git keeps the file's order, and `--add` puts the plain helper in the first [credential] section.
		expect(first).toEqual({ helpers: ["kit-form --quiet", snippet, absolute], commit: remote.initial });
		const asked = read(log).split("\n").filter(line => line.includes("get "));
		expect(asked.slice(0, 3)).toEqual(["git-credential-kit-form --quiet get none", "snippet get none", "absolute-helper --answer get none"]);
		expect(read(log)).not.toMatch(/dropped|elsewhere/);
		// The user's own XDG_CONFIG_HOME goes to the helper, quoted like the home folder.
		const xdg = path.join(home, "x d'g");
		fs.mkdirSync(path.join(xdg, "git"), { recursive: true });
		fs.rmSync(log);
		await run("xdg", { XDG_CONFIG_HOME: xdg });
		expect(read(log)).toContain(`absolute-helper --answer get ${xdg}\n`);
	} finally { h.close(); }
}, HANG_MS);

test(`${loginTest} (named helper)`, async () => {
	const h = loginHost();
	try {
		const { f, remote, marker, helper } = h;
		const named = h.serve(), trusted = f.rel("fixture-git-exec");
		const systemExec = f.git(f.root, "--exec-path");
		fs.mkdirSync(trusted);
		for (const name of ["git-remote-http", "git-remote-https", "git-upload-pack"]) {
			const real = path.join(systemExec, name);
			if (fs.existsSync(real)) fs.symlinkSync(real, path.join(trusted, name));
		}
		const namedHelper = path.join(trusted, "git-credential-kit-fixture");
		fs.copyFileSync(helper, namedHelper);
		fs.chmodSync(namedHelper, 0o755);
		f.gitConfig(`credential.${named.url.origin}.helper`, "kit-fixture");
		const git = path.join(import.meta.dir, "../src/kit/source-git.ts");
		const p = Bun.spawn([process.execPath, "-e", `
			import { fetchSource, loginConsent } from ${JSON.stringify(git)};
			const [repo, remote, installed] = process.argv.slice(1);
			console.log(fetchSource(repo, remote, undefined, loginConsent(remote).approve, undefined, installed).commit);
		`, f.rel("named-cache"), named.url.href, trusted], {
			cwd: f.aProject, env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe", signal: AbortSignal.timeout(HANG_MS),
		});
		const [namedStatus, namedCommit, namedError] = await Promise.all([p.exited, new Response(p.stdout).text(), new Response(p.stderr).text()]);
		if (namedStatus !== 0) throw new Error(namedError);
		expect(namedCommit.trim()).toBe(remote.initial);
		expect(named.seen).toContainEqual({ authenticated: true, path: `${named.url.pathname}/git-upload-pack` });
		expect([...new Set(read(marker).trim().split("\n"))]).toEqual([named.url.host]);
	} finally { h.close(); }
}, HANG_MS);

test("Kit refuses static HTTP before it starts downloading loose Git objects", async () => {
	const f = sourceFixture();
	const requests: string[] = [];
	const server = Bun.serve({ hostname: "127.0.0.1", port: 0, fetch(request) {
		const url = new URL(request.url);
		requests.push(url.pathname);
		if (url.pathname === "/static.git/info/refs") return new Response(Bun.file(f.rel("upstream.git/info/refs")), { headers: { "Content-Type": "text/plain" } });
		return new Response(null, { status: 404 });
	} });
	try {
		const remote = f.remote();
		f.git(remote.bare, "update-server-info");
		const p = Bun.spawn([process.execPath, kitSourceCli, "source", "resolve", "-", "--json"], {
			cwd: f.aProject, env: f.env,
			stdin: Buffer.from(JSON.stringify({ input: new URL("/static.git#refs/heads/main", server.url).href })),
			stdout: "pipe", stderr: "pipe", signal: AbortSignal.timeout(HANG_MS),
		});
		const [status, stdout] = await Promise.all([p.exited, new Response(p.stdout).text()]);
		expect(status).toBe(1);
		expect(JSON.parse(stdout).refused).toContain("fetch exceeds Kit's size or time limit");
		expect(requests).toContain("/static.git/info/refs");
		expect(requests.some(file => file.startsWith("/static.git/objects/"))).toBe(false);
	} finally { server.stop(true); f.close(); }
}, HANG_MS);
