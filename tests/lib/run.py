"""Splits tests/cases.sh into blocks and runs the blocks side by side.

tests/run.sh calls this; see that file for the usage. Every block in cases.sh starts with a
"#@ name ..." line and sets its own fake system up, so a block can run on its own, in any
order. One bash process per part, handed out to a pool of workers, keeps the slowest block
from deciding how long the whole run takes.
"""
import html
import os
import re
import select
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

TESTS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(TESTS)
SRC = os.path.join(ROOT, "scripts", "setup")
MARKER = "# ---- cases ----"
PART_TIMEOUT = 300
GITHUB = "GITHUB_ACTIONS" in os.environ

# The test steps of .github/workflows/tests.yml, run there with "tests/run.sh --step NAME".
# A block belongs to the step of the first script on its "#@" line, so it runs once.
STEPS = {
    "base": "base-system create-user login-messages login-summary shell-profile auto-updates quiet-messages latest-git",
    "network": "harden-ssh add-keys firewall fail2ban tailscale cloudflared remote-desktop",
    "tools": "git node docker vscode",
    "proxmox": "ubuntu-container",
}
STEPS = {step: names.split() for step, names in STEPS.items()}
NO_CASES = {"login-summary"}  # Only installed by login-messages; it has no cases of its own.

# Replaces ok() from cases.sh. It reports each case to run_part as soon as it is done, and
# keeps the check and the output of a failed one in a file of its own.
OK = r"""
ok() {
    if eval "$2"; then pass=$((pass+1)); printf 'pass %s\n' "$1" > "$REC"; return; fi
    bad=$((bad+1)); { printf 'Check: %s\nOutput:\n' "$2"; cat "$T/out"; } > "$REC.$bad" 2>&1
    printf 'fail %s\n' "$1" > "$REC"
}
"""


def clean(text):
    """Test output as lines without control characters or "##[", which GitHub reads as a command."""
    lines = re.split(r"\r\n|\r|\n", text.rstrip())
    return [re.sub(r"[^\t\x20-\x7e\xa0-\uffff]", "?", l).replace("##[", "## [") for l in lines]


def log(level, text, at=None):
    print(f"[{time.strftime('%H:%M:%S', time.localtime(at))}] [{level}] {' '.join(clean(text))}")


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
    for text in wrong:
        log("ERROR", text)
        annotate(text)
    if not wrong:
        log("SUCCESS", f"All {len(scripts)} scripts and {len(blocks)} blocks of cases are in a test step.")
    return 1 if wrong else 0


def run_part(head, blocks, env, rec):
    """Runs blocks in one bash. Returns the cases as dicts, and the output of a part that stopped early."""
    # The named pipe is opened for reading and writing, so neither side ever waits for the other.
    os.mkfifo(rec)
    pipe = os.open(rec, os.O_RDWR | os.O_NONBLOCK)
    body = [f"REC={shlex.quote(rec)}", OK]
    for i, block in enumerate(blocks):
        body += [f'echo "block {i}" > "$REC"'] + block[1]
    with open(rec + ".sh", "w") as f:
        f.write("\n".join(head + body + ['echo end > "$REC"']) + "\n")
    cases, block, bad, buf, finished = [], None, 0, b"", False
    with open(rec + ".log", "wb") as out:
        p = subprocess.Popen(["bash", rec + ".sh"], stdout=out, stderr=out, stdin=subprocess.DEVNULL, env=env)
        last = time.time()
        end = last + PART_TIMEOUT
        while not finished:
            exited = p.poll() is not None
            if not select.select([pipe], [], [], 0.2)[0]:
                if exited or time.time() > end:
                    break
                continue
            buf += os.read(pipe, 65536)
            *lines, buf = buf.split(b"\n")
            for line in lines:
                kind, _, name = line.decode(errors="replace").partition(" ")
                now = time.time()
                if kind == "block":
                    block = blocks[int(name)]
                elif kind == "end":
                    finished = True
                else:
                    # A block for several scripts names the script first, as in "docker --help".
                    script = name.split(" ")[0]
                    case = dict(block=block, script=script if script in block[0] else (block[0] or ["(none)"])[0],
                                name=name, ok=kind == "pass", took=now - last, at=now, detail="")
                    if kind == "fail":
                        bad += 1
                        case["detail"] = open(f"{rec}.{bad}", errors="replace").read()
                    cases.append(case)
                last = now
        if not finished:
            p.kill()
        p.wait()
    os.close(pipe)
    if finished:
        return cases, None
    why = f"timed out after {PART_TIMEOUT}s" if time.time() > end else f"exit code {p.returncode}"
    where = f"at tests/cases.sh:{block[2]}" if block else "before its first case"
    return cases, (f"A part stopped early {where}, {why}", open(rec + ".log", errors="replace").read(), block)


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
            log("SUCCESS" if c["ok"] else "ERROR", f"{name} | {c['name']} ({c['took']:.1f}s)", c["at"])
            if not c["ok"]:
                print("\n".join("    | " + l for l in clean(c["detail"])))
                annotate(f"{name} | {c['name']}", c["detail"], c["block"][2])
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
    # Setting a part up costs about a second, so there are as many parts as workers and no more.
    # The blocks go round-robin, which spreads the slow ones (the Proxmox container) over the parts.
    # The cases mostly wait (sleeps, time stamps), so a small machine such as GitHub's still gets 8.
    workers = min(len(picked), max(8, os.cpu_count() or 8))
    parts = [picked[i::workers] for i in range(workers)]
    log("INFO", f"Running {len(picked)} blocks of cases in {workers} parts side by side. Each line shows when its case ended.")
    sys.stdout.flush()
    t = time.time()
    try:
        # The fakes and the host key go in one place that every part links to, so a part sets up fast.
        init = run_part(head, [], dict(env, STORE_INIT="1"), os.path.join(store, "init"))
        if not os.path.isdir(os.path.join(store, "bin")):
            print("\n".join("    | " + l for l in clean(init[1][1] or "Could not build the fake commands")), file=sys.stderr)
            return 2
        with ThreadPoolExecutor(workers) as pool:
            results = list(pool.map(lambda i: run_part(head, parts[i], env, os.path.join(store, f"part{i}")), range(workers)))
    finally:
        shutil.rmtree(store, ignore_errors=True)
    return 1 if show(picked, results, time.time() - t) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
