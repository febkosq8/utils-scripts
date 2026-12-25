"""Splits tests/cases.sh into blocks and runs the blocks side by side.

tests/run.sh calls this; see that file for the usage. Every block in cases.sh starts with a
"#@ name ..." line and sets its own fake system up, so a block can run on its own, in any
order. One bash process per block, handed out to a pool of workers, keeps the slowest block
from deciding how long the whole run takes.
"""
import os
import re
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


def read_cases():
    """Returns the shared head of cases.sh and its blocks as (names, lines) pairs."""
    lines = open(os.path.join(TESTS, "cases.sh")).read().splitlines()
    cut = lines.index(MARKER)
    head, blocks = lines[: cut + 1], []
    for line in lines[cut + 1 :]:
        if line.startswith("#@"):
            blocks.append((line[2:].split(), []))
        elif line.strip() and blocks:
            blocks[-1][1].append(line)
    return head, blocks


def known_scripts():
    """Every setup script name, without the .sh, as the names a block may be tagged with."""
    names = set()
    for folder, _, files in os.walk(SRC):
        names.update(f[:-3] for f in files if f.endswith(".sh"))
    return names


def run_part(head, body, env):
    with tempfile.NamedTemporaryFile("w", suffix=".sh", delete=False) as f:
        f.write("\n".join(head + body + ['echo "RESULT $pass $bad"']) + "\n")
    try:
        r = subprocess.run(
            ["bash", f.name], capture_output=True, text=True,
            stdin=subprocess.DEVNULL, timeout=PART_TIMEOUT, env=env,
        )
        return r.stdout + r.stderr
    except subprocess.TimeoutExpired:
        return "FAIL: a part timed out\n"
    finally:
        os.unlink(f.name)


def main(wanted):
    head, blocks = read_cases()
    scripts = known_scripts()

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
    else:
        picked = blocks
    if not picked:
        print("No test cases found in cases.sh", file=sys.stderr)
        return 2

    store = tempfile.mkdtemp(prefix="utils-scripts-tests-")
    env = dict(os.environ, SRC=SRC, TESTS_LIB=os.path.join(TESTS, "lib"), STORE=store)
    # Setting a part up costs about a second, so there are as many parts as workers and no more.
    # The blocks go round-robin, which spreads the slow ones (the Proxmox container) over the parts.
    workers = min(len(picked), max(2, os.cpu_count() or 4))
    parts = [[l for b in picked[i::workers] for l in b[1]] for i in range(workers)]
    t = time.time()
    # The fakes and the host key go in one place that every part links to, so a part sets up fast.
    init = run_part(head, [], dict(env, STORE_INIT="1"))
    if not os.path.isdir(os.path.join(store, "bin")):
        print(init or "Could not build the fake commands", file=sys.stderr)
        shutil.rmtree(store, ignore_errors=True)
        return 2
    good = bad = done = 0
    try:
        pool = ThreadPoolExecutor(workers)
        for out in pool.map(lambda body: run_part(head, body, env), parts):
            m = re.search(r"RESULT (\d+) (\d+)", out)
            if m:
                good += int(m[1])
                bad += int(m[2])
                done += 1
            print(re.sub(r"RESULT .*\n", "", out), end="", flush=True)
        pool.shutdown()
    finally:
        shutil.rmtree(store, ignore_errors=True)
    print(f"{good} passed, {bad} failed, {done}/{len(parts)} parts finished, {time.time() - t:.0f}s")
    return 1 if bad or done < len(parts) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
