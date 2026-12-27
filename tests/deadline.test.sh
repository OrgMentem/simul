#!/bin/bash
# lib/deadline.luau: the real wrapper, run as Tern runs a command (kill only
# the direct child at the limit, then wait for both pipes to close).
set -u
cd "$(dirname "$0")/.."
[ -x /usr/bin/perl ] || { echo "skipped: no /usr/bin/perl"; exit 0; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/deadline-test.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
printf 'print(require("./lib/deadline").WRAPPER)\n' >"$tmp/print.luau"
cp -R lib "$tmp/lib"
(cd "$tmp" && luau print.luau) >"$tmp/wrapper.pl" || exit 1

cat >"$tmp/lua.luau" <<'LUA'
local Deadline = require("./lib/deadline")
local seen
local function api(found, answer)
	return { runtime = { os = "macos" }, fs = { exists = function() return found end }, process = { run = function(argv, opts, done)
		seen = { argv = argv, opts = opts }
		done(answer)
	end } }
end
local got
local argv = { "/bin/true", "a b" }
Deadline.run(api(true, { status = Deadline.TIMED_OUT, timed_out = false }), argv, { timeout_ms = 1000, stdin = "x" }, function(r) got = r end)
assert(got.timed_out and got.status == -1, "the reserved status is Tern's timeout")
assert(seen.argv[1] == "/usr/bin/perl" and seen.argv[4] == "1000" and seen.argv[5] == "/bin/true" and seen.argv[6] == "a b")
assert(seen.opts.timeout_ms == 1000 + Deadline.MARGIN_MS and seen.opts.stdin == "x")
assert(#argv == 2, "the caller's argv is left alone")
LUA
cp "$tmp/lua.luau" "$tmp/run.luau"
(cd "$tmp" && luau run.luau) || { echo "FAIL Deadline.run"; exit 1; }
cat >"$tmp/plain.luau" <<'LUA'
local Deadline = require("./lib/deadline")
local argv, opts = { "/bin/true" }, { timeout_ms = 1000 }
local same = false
Deadline.run({ runtime = { os = "windows" }, fs = { exists = function() return true end }, process = { run = function(a, o)
	same = a == argv and o == opts
end } }, argv, opts, function() end)
assert(same, "without the wrapper the command runs as it is")
LUA
(cd "$tmp" && luau plain.luau) || { echo "FAIL Deadline.run without Perl"; exit 1; }

/usr/bin/python3 - "$tmp" <<'PY'
import os, signal, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor

tmp = sys.argv[1]
wrapper = open(os.path.join(tmp, "wrapper.pl")).read()
fails = 0


def check(name, ok, why=""):
    global fails
    print(("ok " if ok else "FAIL ") + name + ("" if ok else " " + str(why)))
    fails += 0 if ok else 1


# Tern's `process.run`: its limit kills the direct child only, and the answer
# waits for both pipes. Generous limits: the machine may be loaded.
def start(argv, limit_ms, env=None, perl=()):
    return subprocess.Popen(["/usr/bin/perl", *perl, "-e", wrapper, str(limit_ms), *argv], env={**os.environ, **(env or {})},
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def run(argv, limit_ms=20000, stdin=None, env=None, perl=()):
    began = time.monotonic()
    child = start(argv, limit_ms, env, perl)
    try:
        out, err = child.communicate(stdin, timeout=limit_ms / 1000 + 20)
    except subprocess.TimeoutExpired:
        child.kill()
        return None, b"", b"", time.monotonic() - began
    return child.returncode, out, err, time.monotonic() - began


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


def gone(pid):
    for _ in range(100):
        if not alive(pid):
            return True
        time.sleep(0.05)
    return False


def pids(name):
    with open(os.path.join(tmp, name)) as f:
        return [int(word) for word in f.read().split()]


def sh(script, *args):
    return ["/bin/sh", "-c", script, "sh", *args]


status, out, err, _ = run(sh("echo out; echo err >&2; exit 7"))
check("output, stderr and status", (status, out, err) == (7, b"out\n", b"err\n"), (status, out, err))

data = bytes(range(256)) * 4096
with open(os.path.join(tmp, "data"), "wb") as f:
    f.write(data)
status, out, err, _ = run(sh('cat "$1"; cat "$1" >&2', os.path.join(tmp, "data")))
check("1 MiB of binary output on both streams", status == 0 and out == data and err == data, (status, len(out), len(err)))

status, out, _, _ = run(["/bin/cat"], stdin=data)
check("stdin goes to the command", status == 0 and out == data, (status, len(out)))

status, _, _, _ = run(sh("kill -USR1 $$"))
check("death by a signal is 128 and its number", status == 128 + signal.SIGUSR1, status)

odd = os.path.join(tmp, "a b $x")
with open(odd, "w") as f:
    f.write("#!/bin/sh\nprintf '%s|' \"$@\"\n")
os.chmod(odd, 0o755)
status, out, _, _ = run([odd])
check("one word with a space and a dollar is a program, not a shell line", (status, out) == (0, b"|"), (status, out))
status, out, _, _ = run([odd, "c d", "$HOME"])
check("arguments arrive as they are", out == b"c d|$HOME|", out)

status, _, err, _ = run([os.path.join(tmp, "absent")])
check("an absent program is status 127", status == 127 and b"absent" in err, (status, err))

# The script waits for a child of its own that holds both pipes.
status, out, _, took = run(sh('trap \'echo trapped; exit 1\' TERM; sleep 60 & echo "$$ $!" >"$1"; wait', os.path.join(tmp, "hung")), 1000)
check("a hung grandchild: the reserved status at the limit", status == 211 and took < 15, (status, took))
check("the script's trap ran and its words arrived", out == b"trapped\n", out)
check("a hung grandchild: nothing is left", all(gone(p) for p in pids("hung")))

# A transcript listing waits for a pipeline whose reader blocks on a file.
# A FIFO with no writer keeps it blocked without a timing race.
entry = os.path.join(tmp, "session.jsonl")
os.mkfifo(entry)
listing = sh('head -n 1 "$1" | awk \'{ print $0 }\'', entry)
status, _, _, _ = run(listing, 1000)
check("a blocked listing pipeline reaches its deadline", status == 211, status)
os.unlink(entry)
with open(entry, "wb") as f:
    f.write(b'{"type":"session"}\n')
status, out, _, _ = run(listing)
check("a later listing can read the transcript", (status, out) == (0, b'{"type":"session"}\n'), (status, out))

status, _, _, took = run(sh('trap "" TERM; sleep 60 & echo "$$ $!" >"$1"; wait; sleep 60', os.path.join(tmp, "deaf")), 500)
check("a command that ignores TERM is killed", status == 211 and took < 15 and all(gone(p) for p in pids("deaf")), (status, took))

status, out, _, took = run(sh('sleep 60 & echo "$!" >"$1"; echo done', os.path.join(tmp, "left")), 30000)
left = pids("left")[0]
check("a background child on the pipes does not delay the answer", (status, out) == (0, b"done\n") and took < 15, (status, out, took))
check("and it is not stopped", alive(left))
if alive(left):
    os.kill(left, signal.SIGKILL)  # the test's own

# The wrapper is told to stop: its command goes with it.
child = subprocess.Popen(["/usr/bin/perl", "-e", wrapper, "30000", *sh('sleep 60 & echo "$$ $!"; wait')],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
group = [int(word) for word in child.stdout.readline().split()]
child.terminate()
child.communicate(timeout=20)
check("TERM to the wrapper stops the group", child.returncode == 143 and all(gone(p) for p in group), child.returncode)

# A reader that goes away must not leave the command or the wrapper running.
child = subprocess.Popen(["/usr/bin/perl", "-e", wrapper, "30000", "/usr/bin/yes"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
child.stdout.read(10)
child.stdout.close()
try:
    child.wait(timeout=20)
except subprocess.TimeoutExpired:
    child.kill()
check("a closed reader ends the command", child.returncode == 128 + signal.SIGPIPE, child.returncode)

# A reader that is late: the command has exited, and part of its output waits.
def late(wait):
    child = start(["/usr/bin/head", "-c", "100000", "/dev/zero"], 1500)
    time.sleep(wait)
    out, _ = child.communicate(timeout=20)
    return child.returncode, len(out)


# The Mac sleeps (here: the test's own wrapper is stopped) past the limit.
def stalled():
    """Two stalls that together pass Tern's margin: the wrapper still ends the
    command before Tern's own limit (3 s after the command's)."""
    mark = os.path.join(tmp, "stalled")
    began = time.monotonic()
    child = start(sh("echo $$ > %s; exec sleep 25" % mark), 3000)
    time.sleep(0.5)
    for _ in range(2):
        child.send_signal(signal.SIGSTOP)
        time.sleep(1.7)
        child.send_signal(signal.SIGCONT)
        time.sleep(0.1)
    child.communicate(timeout=20)
    took = time.monotonic() - began
    try:
        os.kill(int(open(mark).read()), 0)
        left = True
    except ProcessLookupError:
        left = False
    return child.returncode, took < 6, left


# They mostly wait, so they wait together.
with ThreadPoolExecutor() as pool:
    soon, never, woke = pool.submit(late, 2), pool.submit(late, 4), pool.submit(stalled)
got = soon.result()
check("output read just after the limit is all there, or a timeout", got[0] == 211 or got == (0, 100000), got)
got = never.result()
check("output that could not be passed on is a timeout, not success", got[0] == 211 or got == (0, 100000), got)
got = woke.result()
check("a stalled wrapper still answers before Tern's limit and leaves nothing", got == (211, True, False), got)

# The user's Perl settings. A library that does not load stands for one built
# for another Perl.
broken = os.path.join(tmp, "broken")
os.makedirs(os.path.join(broken, "Time"))
with open(os.path.join(broken, "Time", "HiRes.pm"), "w") as f:
    f.write('die "mismatched\\n";\n')
status, out, _, _ = run(sh('printf "%s|" "$PERL5LIB"; sleep 20'), 1000, env={"PERL5LIB": broken})
check("PERL5LIB stays the command's and the limit still holds", (status, out) == (211, broken.encode() + b"|"), (status, out))
status, out, err, _ = run(["/bin/cat", "-", os.path.join(tmp, "data")], stdin=b"\xff\xfe", env={"PERL_UNICODE": "SDA"})
check("PERL_UNICODE does not change the bytes", (status, out) == (0, b"\xff\xfe" + data), (status, len(out), err))
status, out, err, _ = run(sh("echo out; exit 7"), perl=("-I", broken))
check("without Time::HiRes the command runs as it is", (status, out) == (7, b"out\n"), (status, out, err))

sys.exit(1 if fails else 0)
PY
