"""Splits tests/cases.sh into blocks and runs the blocks side by side.

tests/run.sh calls this; see that file for the usage. Every block in cases.sh starts with a
"#@ name ..." line and sets its own fake system up, so a block can run on its own, in any
order. Each part is one bash process that takes the next block when it is done with one, so
no part sits idle while another still has several slow blocks.
"""
import html
import os
import re
import select
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from collections import deque
from concurrent.futures import ThreadPoolExecutor

TESTS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(TESTS)
SRC = os.path.join(ROOT, "scripts", "setup")
MARKER = "# ---- cases ----"
MAC = sys.platform == "darwin"
# Seconds one script may run, before its part counts as stuck. The slowest take about 10 on a busy Mac.
RUN_TIMEOUT = 60
GITHUB = "GITHUB_ACTIONS" in os.environ

# The test steps of .github/workflows/tests.yml, run there with "tests/run.sh --step NAME".
# A block belongs to the step of the first script on its "#@" line, so it runs once.
# common, questions and keys are the files in scripts/setup/shared.
STEPS = {
    "base": "common questions keys base-system create-user login-messages login-summary shell-profile auto-updates quiet-messages latest-git",
    "network": "harden-ssh add-keys firewall fail2ban tailscale cloudflared remote-desktop",
    "tools": "git node docker vscode",
    "proxmox": "ubuntu-container",
}
STEPS = {step: names.split() for step, names in STEPS.items()}
NO_CASES = {"login-summary"}  # Only installed by login-messages; it has no cases of its own.

# Replaces expect() and ok() from cases.sh. They report each case to run_part as soon as it is done, and
# keep the check and the output of a failed one in a file of its own. unmet() prints the first part of
# a check that is not true. It only tries a piece of the check that is complete, so not one cut in a quote.
OK = r"""
expect() { printf 'expect %s\n' "$1" > "$REC"; }
unmet() {
    local rest=$1 whole= last=
    while :; do
        whole+=${rest%%" && "*}; last+=${rest%%" && "*}
        if bash -n -c "$whole" 2>/dev/null; then
            eval "$whole" >/dev/null 2>&1 || { printf '%s\n' "$last"; return; }
            last=
        else last+=" && "; fi
        case $rest in *" && "*) rest=${rest#*" && "}; whole+=" && ";; *) return;; esac
    done
}
ok() {
    if eval "$2"; then pass=$((pass+1)); printf 'pass %s\n' "$1" > "$REC"; return; fi
    bad=$((bad+1)); { printf 'Not met: %s\nOutput:\n' "$(unmet "$2")"; cat "$T/out"; } > "$REC.$bad" 2>&1
    printf 'fail %s\n' "$1" > "$REC"
}
"""


def clean(text):
    """Test output as lines without control characters or "##[", which GitHub reads as a command."""
    text = re.sub(r"/[^\s\"'<>]*/utils-scripts-tests-[^/]+/T\.\w+", "TEMP", text)  # A part's temp folder.
    lines = re.split(r"\r\n|\r|\n", text.rstrip())
    return [re.sub(r"[^\t\x20-\x7e\xa0-\uffff]", "?", l).replace("##[", "## [") for l in lines]


MONTHS = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()  # The month from strftime depends on the language.


def log(level, text, at=None):
    t = time.gmtime(at)
    print(f"[{t.tm_mday:02}-{MONTHS[t.tm_mon - 1]}-{time.strftime('%Y %H:%M:%S', t)} UTC] [{level}] {' '.join(clean(text))}")


def annotate(title, text="", line=1):
    """Shows an error at the top of the run's page on GitHub."""
    if GITHUB:
        body = "\n".join(clean(title + "\n" + text)).replace("%", "%25").replace("\n", "%0A")
        print(f"::error file=tests/cases.sh,line={line}::{body}")


def read_cases():
    """Returns the shared head of cases.sh and its blocks as (names, lines, line number)."""
    lines = open(os.path.join(TESTS, "cases.sh")).read().splitlines()
    cut = lines.index(MARKER)
    head, blocks = lines[: cut + 1], []
    for number, line in enumerate(lines[cut + 1 :], cut + 2):
        if line.startswith("#@"):
            blocks.append((line[2:].split(), [], number))
        elif line.strip() and blocks:
            blocks[-1][1].append(line)
    return head, blocks


def known_scripts():
    """Every script name, without the .sh: the names a block may be tagged with."""
    names = set()
    for folder, _, files in os.walk(os.path.join(ROOT, "scripts")):
        names.update(f[:-3] for f in files if f.endswith(".sh"))
    return names


def check_steps():
    """Fails when a script, a block or a step would be left out on GitHub."""
    blocks, scripts = read_cases()[1], known_scripts()
    stepped = {n for names in STEPS.values() for n in names}
    tagged = {n for b in blocks for n in b[0]}
    workflow = open(os.path.join(ROOT, ".github", "workflows", "tests.yml")).read()
    run = re.findall(r"^ +run: bash tests/run\.sh --step (\S+)$", workflow, re.M)
    wrong = [f"{n}.sh is in no test step. Add it to STEPS in tests/lib/run.py." for n in sorted(scripts - stepped)]
    wrong += [f"{n}.sh has no test cases in tests/cases.sh." for n in sorted(scripts - tagged - NO_CASES)]
    wrong += [f"The cases at tests/cases.sh:{b[2]} are in no test step." for b in blocks if not b[0] or b[0][0] not in stepped]
    wrong += [f"Step {s} is not in tests.yml exactly once." for s in STEPS if run.count(s) != 1]
    for b in blocks:
        for expected, name in re.findall(r'(?:expect "([^"]*)"; )?\bok "([^"]*)"', "\n".join(b[1])):
            if not expected.strip():
                wrong.append(f"The case \"{name}\" at tests/cases.sh:{b[2]} has no Expected text. Put expect \"...\"; before its ok.")
    for text in wrong:
        log("ERROR", text)
        annotate(text)
    if not wrong:
        log("SUCCESS", f"All {len(scripts)} scripts and {len(blocks)} blocks of cases are in a test step, and every case says what it expects.")
    return 1 if wrong else 0


def running(pid):
    """Lists pid and all programs below it, as text and as pids."""
    pids, lines = [pid], []
    for parent in pids:  # The list grows while it is read, so this reaches every level.
        found = subprocess.run(["pgrep", "-lf", "-P", str(parent)], capture_output=True, text=True, errors="replace").stdout
        for line in found.splitlines():
            if line.split(" ")[0].isdigit():
                pids.append(int(line.split(" ")[0]))
                lines.append(f"{line} (parent {parent})")
    try:
        ps = ["ps", "-o", "pid,ppid,stat,etime,command", "-p", ",".join(map(str, pids))]
        lines = subprocess.run(ps, capture_output=True, text=True, errors="replace", check=True).stdout.splitlines()
    except (OSError, subprocess.CalledProcessError):
        pass  # A sandbox can forbid ps. The lines from pgrep then have to do, without state and age.
    return "\n".join(["Still running:"] + lines), pids


def stop(pid):
    """Stops a part and everything it started."""
    for n in running(pid)[1]:
        try:
            os.kill(n, signal.SIGKILL)
        except ProcessLookupError:
            pass


def work(head, queue, env, rec, again):
    """Runs a part. On a Mac, a block that got stuck on a named pipe runs once more, in a new part.

    macOS sometimes never tells a program that a named pipe was closed: about 1 in 4000 pipes on a busy
    Mac, also without any of the scripts. The scripts copy their output through such pipes with tee, so
    that tee, and the script that waits for it, then wait forever. Plain pipes do not have this fault.
    """
    cases, stopped = run_part(head, queue, env, rec)
    if stopped and MAC and stopped[2] and stopped[2][2] not in again and "tee -a " in stopped[1].partition("\n\n")[0]:
        again.add(stopped[2][2])
        log("WARN", f"{stopped[0]}. A tee waits for a pipe that macOS did not close, so this block runs again.")
        print("\n".join("    | " + l for l in clean(stopped[1])))
        queue.appendleft(stopped[2])
        more, stopped = work(head, queue, env, rec + "-again", again)
        cases = [c for c in cases if c["block"][2] not in {m["block"][2] for m in more}] + more
    return cases, stopped


def next_case(block, done):
    """The name of the first case of a block that has not ended, as written in cases.sh."""
    names = re.findall(r"""\bok (?:"([^"]*)"|'([^']*)')""", "\n".join(block[1]))
    names = [(a or b).split("$")[0] for a, b in names]
    return next((n for n in names if not any(c.startswith(n) for c in done)), names[-1] if names else "?")


def run_part(head, queue, env, rec):
    """Runs blocks from the queue in one bash. Returns the cases as dicts, and the output of a part that stopped early."""
    # The named pipes are opened for reading and writing, so neither side ever waits for the other.
    os.mkfifo(rec)
    os.mkfifo(rec + ".next")
    pipe = os.open(rec, os.O_RDWR | os.O_NONBLOCK)
    order = os.open(rec + ".next", os.O_RDWR)
    # Each block is a file of its own. Bash asks for one, reads its name, and runs it.
    body = [f"REC={shlex.quote(rec)}", OK, 'while echo next > "$REC"; IFS= read -r part_block < "$REC.next"; [ -n "$part_block" ]; do',
            '    . "$part_block"', "done", 'echo end > "$REC"']
    with open(rec + ".sh", "w") as f:
        f.write("\n".join(head + body) + "\n")
    cases, block, bad, buf, finished, still, script_run, looked, before, expected = [], None, 0, b"", False, "", "", 0, None, ""
    with open(rec + ".log", "wb") as out:
        p = subprocess.Popen(["bash", rec + ".sh"], stdout=out, stderr=out, stdin=subprocess.DEVNULL, env=env)
        last = heard = time.time()
        while not finished:
            exited = p.poll() is not None
            if not select.select([pipe], [], [], 0.2)[0]:
                if exited:
                    break
                now = time.time()
                # On a Mac, look every 4 seconds for the stuck tee that work() tells about: the same programs as
                # last time, and the newest is a tee.
                if MAC and now - max(heard, looked) > 4:
                    looked = now
                    text, pids = running(p.pid)
                    if pids == before and text.splitlines()[-1].find("tee -a ") >= 0:
                        still = text
                        break
                    before = pids
                if now - heard > RUN_TIMEOUT:
                    still = running(p.pid)[0]
                    break
                continue
            buf += os.read(pipe, 65536)
            *lines, buf = buf.split(b"\n")
            for line in lines:
                kind, _, name = line.decode(errors="replace").partition(" ")
                now = heard = time.time()
                if kind == "run":
                    script_run = name
                    continue
                if kind == "expect":
                    expected = name
                    continue
                if kind == "next":
                    block = queue.popleft() if queue else None
                    path = ""
                    if block:
                        path = f"{rec}.block{block[2]}"
                        with open(path, "w") as f:
                            f.write("\n".join(block[1]) + "\n")
                    os.write(order, path.encode() + b"\n")
                elif kind == "end":
                    finished = True
                else:
                    # A block for several scripts names the script first, as in "docker --help".
                    script = name.split(" ")[0]
                    case = dict(block=block, script=script if script in block[0] else (block[0] or ["(none)"])[0],
                                name=name, expected=expected or "no text given", ok=kind == "pass", took=now - last, at=now, detail="")
                    expected = ""
                    if kind == "fail":
                        bad += 1
                        case["detail"] = open(f"{rec}.{bad}", errors="replace").read()
                    cases.append(case)
                last = now
        if not finished:
            stop(p.pid)
        p.wait()
    os.close(pipe)
    os.close(order)
    if finished:
        return cases, None
    why = f"stuck for {time.time() - heard:.0f}s in: {script_run}" if still else f"exit code {p.returncode}"
    where = "before its first case"
    if block:
        where = f"at tests/cases.sh:{block[2]}, in the case \"{next_case(block, [c['name'] for c in cases if c['block'] is block])}\""
    return cases, (f"A part stopped early {where}, {why}", still + "\n\n" + open(rec + ".log", errors="replace").read(), block)


def show(blocks, results, seconds):
    """Prints every case by script, then the table. Returns the number of things that failed."""
    cases = [c for r in results for c in r[0]]
    stops = [r[1] for r in results if r[1]]
    order = {b[2]: i for i, b in enumerate(blocks)}
    cases.sort(key=lambda c: order[c["block"][2]])
    names = [n for step in STEPS.values() for n in step]
    names = [n for n in names + sorted({c["script"] for c in cases} - set(names)) if any(c["script"] == n for c in cases)]
    rows = []
    for name in names:
        mine = [c for c in cases if c["script"] == name]
        bad = sum(not c["ok"] for c in mine)
        rows.append((name, len(mine) - bad, bad, sum(c["took"] for c in mine)))
        title = f"{name}: {len(mine) - bad} passed, {bad} failed"
        # GitHub folds a group shut, so a script with a failed case is not put in one.
        if GITHUB and not bad:
            print(f"::group::{title}")
        else:
            log("ERROR" if bad else "INFO", title)
        for c in mine:
            # Some names end with a list of what went wrong, which is empty in a passed case.
            log("INFO", f"{name} | Testing: {re.sub(r'([.] (Missing|Not refused))?: ?$', '', c['name'])}", c["at"])
            log("INFO", f"{name} | Expected: {c['expected']}", c["at"])
            log("SUCCESS" if c["ok"] else "ERROR", f"{name} | Result: {'passed' if c['ok'] else 'failed'} ({c['took']:.1f}s)", c["at"])
            if not c["ok"]:
                print("\n".join("    | " + l for l in clean(c["detail"])))
                annotate(f"{name} | {c['name']}", f"Expected: {c['expected']}\n{c['detail']}", c["block"][2])
        if GITHUB and not bad:
            print("::endgroup::")
    for text, output, block in stops:
        log("ERROR", text)
        print("\n".join("    | " + l for l in clean(output)))
        annotate(text, output, block[2] if block else 1)
    ran = {c["block"][2] for c in cases}
    empty = [b for b in blocks if b[2] not in ran]
    for b in empty:
        log("ERROR", f"No case ran from the block at tests/cases.sh:{b[2]} ({' '.join(b[0])})")
    if empty and not stops:
        annotate(f"{len(empty)} blocks ran no case", line=empty[0][2])

    good, bad = sum(r[1] for r in rows), sum(r[2] for r in rows)
    rows.append(("Total", good, bad, sum(r[3] for r in rows)))
    print(f"\n{'Script':<18}{'Passed':>8}{'Failed':>8}{'Time':>9}")
    for r in rows:
        print(f"{r[0]:<18}{r[1]:>8}{r[2]:>8}{r[3]:>8.1f}s")
    print()
    failed = bad + len(stops) + len(empty)
    log("ERROR" if failed else "SUCCESS",
        f"{good} passed, {bad} failed, {len(results) - len(stops)}/{len(results)} parts finished, {seconds:.0f}s")
    if GITHUB and os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
            f.write("| Script | Passed | Failed | Time |\n| --- | ---: | ---: | ---: |\n")
            f.writelines(f"| {r[0]} | {r[1]} | {r[2]} | {r[3]:.1f}s |\n" for r in rows)
            wrong = [f"{c['script']} | {c['name']}" for c in cases if not c["ok"]] + [s[0] for s in stops]
            wrong += [f"No case ran from tests/cases.sh:{b[2]}" for b in empty]
            f.writelines(f"\n<pre>Failed: {html.escape(' '.join(clean(w)))}</pre>\n" for w in wrong)
            f.write("\n")
    return failed


def main(wanted):
    if wanted == ["--check-steps"]:
        return check_steps()
    head, blocks = read_cases()
    scripts = known_scripts()

    if wanted[:1] == ["--step"]:
        if len(wanted) != 2 or wanted[1] not in STEPS:
            print(f"--step needs one of: {', '.join(STEPS)}", file=sys.stderr)
            return 2
        picked = [b for b in blocks if b[0] and b[0][0] in STEPS[wanted[1]]]
        wanted = []
    else:
        picked = blocks

    unknown = [n for n in wanted if n not in scripts]
    if unknown:
        print(f"No such setup script: {', '.join(unknown)}", file=sys.stderr)
        print(f"Known scripts: {', '.join(sorted(scripts))}", file=sys.stderr)
        return 2
    if wanted:
        picked = [b for b in blocks if set(b[0]) & set(wanted)]
        covered = {n for b in picked for n in b[0]}
        missing = [n for n in wanted if n not in covered]
        if missing:
            print(f"No test cases for: {', '.join(missing)}", file=sys.stderr)
            return 2
    if not picked:
        print("No test cases found in cases.sh", file=sys.stderr)
        return 2

    store = tempfile.mkdtemp(prefix="utils-scripts-tests-")
    env = dict(os.environ, SRC=SRC, TESTS_LIB=os.path.join(TESTS, "lib"), STORE=store)
    # The cases mostly wait (sleeps, time stamps), so a small machine such as GitHub's still gets 8.
    workers = min(len(picked), max(8, os.cpu_count() or 8))
    # The slow blocks go first, so none starts when the rest is done. Those are the ones that run many
    # scripts, and the Proxmox container, which has many steps.
    def weight(block):
        text = "\n".join(block[1])
        slow = re.findall(r"^source_keys|(?:run|typed) ubuntu-container\.sh", text, re.M)
        return len(re.findall(r"\b(?:run|typed)\b", text)) + 6 * len(slow)
    queue = deque(sorted(picked, key=weight, reverse=True))
    log("INFO", f"Running {len(picked)} blocks of cases in {workers} parts side by side. Each line shows when its case ended.")
    sys.stdout.flush()
    t = time.time()
    try:
        # The fakes and the host key go in one place that every part links to, so a part sets up fast.
        init = run_part(head, deque(), dict(env, STORE_INIT="1"), os.path.join(store, "init"))
        if not os.path.isdir(os.path.join(store, "bin")):
            print("\n".join("    | " + l for l in clean(init[1][1] or "Could not build the fake commands")), file=sys.stderr)
            return 2
        again = set()
        with ThreadPoolExecutor(workers) as pool:
            results = list(pool.map(lambda i: work(head, queue, env, os.path.join(store, f"part{i}"), again), range(workers)))
    finally:
        shutil.rmtree(store, ignore_errors=True)
    return 1 if show(picked, results, time.time() - t) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
