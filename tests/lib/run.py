"""Runs the blocks of cases in tests/cases side by side.

tests/run.sh calls this; see that file for the usage. Every block starts with a "#@ name ..." line
and sets its own fake system up, so a block can run on its own, in any order. Each part is one bash
process that takes the next block when it is done with one, so no part sits idle while another still
has several slow blocks. The part loads fakes.sh, helpers.sh and checks.sh from this folder once.
What a file in tests/cases has above its first block is loaded before each of its blocks.
"""
import glob
import json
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
from collections import deque, namedtuple
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True  # Keeps a __pycache__ folder out of the repository.
import pages
import xray
from pages import clean

TESTS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(TESTS)
SETUP_FOLDER = os.path.join(ROOT, "scripts", "setup")
MAC = sys.platform == "darwin"
# Seconds one script may run, before its part counts as stuck. The container script with every step takes over 300 on a Mac with a load of
# 100. On GitHub a job ends after 10 minutes, and this must come first. ptyrun.py gives up long before that when nothing new comes, so a
# question that never comes shows the output of that case.
RUN_TIMEOUT = 600 if MAC else 300
LONGEST_LINE = 140  # A bit over the 130 of AGENTS.md, so a line that is hard to break is fine.
# A variable with a name of one letter. It stands where a command can start, so "a=b" or "read a gateway" inside a text is none.
SHORT_NAME = re.compile(r"(?:^|[;&|({]|\b(?:do|then|else|while|until|local|export)) *"
                        r"(?:([A-Za-z])=|(?:for|read|read -r) ([A-Za-z])(?: in\b| *$|;))")
# The copies to the state file: without color, and with it.
TEE = re.compile(r"\btee (-a |/dev/fd/)")
GITHUB = "GITHUB_ACTIONS" in os.environ

# The areas of the tests. Each is a job in .github/workflows/tests.yml, with the title below as its name,
# and runs there with "tests/run.sh --step NAME". Its cases are in tests/cases/NAME.sh, or in NAME-PART.sh when they are in several
# files. STEPS has the scripts of each area. A block is in a file of the area of the first script on its "#@" line, so it runs once.
# common, questions, keys and gpg are the files in scripts/setup/shared.
TITLES = {
    "base": "Ubuntu: Base system, users and updates",
    "network": "Ubuntu: SSH, firewall and remote access",
    "tools": "Ubuntu: Developer tools",
    "proxmox": "Ubuntu: Proxmox container",
    "setup": "Ubuntu: Machine setup",
}
STEPS = {
    "base": "common questions keys base-system create-user login-messages login-summary shell-profile auto-updates quiet-messages latest-git",
    "network": "harden-ssh add-keys firewall fail2ban tailscale cloudflared remote-desktop",
    "tools": "gpg git node docker vscode-tunnel",
    "proxmox": "proxmox-container",
    "setup": "setup-machine",
}
STEPS = {step: names.split() for step, names in STEPS.items()}
NO_CASES = {"login-summary"}  # Only installed by login-messages; it has no cases of its own.
# The systems that run every case on GitHub, each in a container job with "tests/run.sh --system NAME".
SYSTEMS = {
    "debian": "Debian 13",
    "fedora": "Fedora 45",
    "rocky": "Rocky Linux 10",
    "arch": "Arch Linux",
}
JOBS = {"areas": TITLES, "systems": SYSTEMS}  # The jobs in tests.yml that run cases.

# A block of cases: the scripts on its "#@" line, its lines, the area, where it starts, and what its file has above the first block.
Block = namedtuple("Block", "scripts lines area file line head")


def place(block):
    """Where a block is, such as tests/cases/base.sh:12. No two blocks have the same one."""
    return f"{block.file}:{block.line}"


def log(level, text, at=None):
    print(f"[{pages.utc(at)}] [{level}] {' '.join(clean(text))}")


def annotate(title, text="", block=None):
    """Shows an error at the top of the run's page on GitHub, with a link to the block it is about."""
    if GITHUB:
        body = "\n".join(clean(title + "\n" + text)).replace("%", "%25").replace("\n", "%0A")
        where = f"file={block.file},line={block.line}" if block else "file=tests/run.sh,line=1"
        print(f"::error {where}::{body}")


def case_files():
    folder = os.path.join(TESTS, "cases")
    return [os.path.join(folder, name) for name in sorted(os.listdir(folder)) if name.endswith(".sh")]


def read_blocks():
    blocks = []
    for path in case_files():
        area, head, lines_of_block = os.path.basename(path)[:-3].split("-")[0], [], None
        for number, line in enumerate(open(path).read().splitlines(), 1):
            if line.startswith("#@"):
                lines_of_block = []
                blocks.append(Block(line[2:].split(), lines_of_block, area, os.path.relpath(path, ROOT), number, head))
            else:
                (head if lines_of_block is None else lines_of_block).append(line)
    return blocks


def known_scripts():
    """The file of every script by its name without the .sh, the name a block may be tagged with."""
    names = {}
    for folder, _, files in os.walk(os.path.join(ROOT, "scripts")):
        names.update({f[:-3]: os.path.relpath(os.path.join(folder, f), ROOT) for f in files if f.endswith(".sh")})
    return names


def summary():
    """The last job on GitHub: one page about all jobs. NEEDS has their results and outputs, as JSON."""
    needs = json.loads(os.environ.get("NEEDS") or "{}")
    results = {job: needs.get(job, {}).get("result", "missing") for job in ["checks", *JOBS, *needs]}
    areas = []
    for job, titles in JOBS.items():
        for name, title in titles.items():
            text = needs.get(job, {}).get("outputs", {}).get(name)
            areas.append((title, json.loads(text) if text else None))
    given = [n for _, n in areas if n]
    good, bad = sum(n["passed"] for n in given), sum(n["failed"] for n in given)
    failed = [t for t, n in areas if n and n["failed"]]
    halted = [t for t, n in areas if n and not n["ok"] and not n["failed"]]
    silent = [t for t, n in areas if not n]
    wrong = [f"{bad} of {good + bad} tests failed in {', '.join(failed)}"] if failed else []
    wrong += [f"Not every test ran in {', '.join(halted)}"] if halted else []
    wrong += [f"No result from {', '.join(silent)}"] if silent else []
    # A failed area or system ends its job with a failure too, so that is only news when all of them are fine.
    names = {"areas": "an area job", "systems": "a system job"}
    jobs = [f"{names.get(job, job.capitalize())} ended with: {result}" for job, result in results.items()
            if result != "success" and not (job in JOBS and wrong)]
    wrong = wrong + jobs if wrong else [f"All {good} tests passed, but {' and '.join(jobs)}"] if jobs else []
    print(f"{'Area':<42}{'Passed':>8}{'Failed':>8}{'Time':>8}")
    for title, n in areas:
        print(f"{title:<42}" + (f"{n['passed']:>8}{n['failed']:>8}{n['seconds']:>7}s" if n else "  no result"))
    print()
    for text in wrong or [f"All {good} tests passed"]:
        log("ERROR" if wrong else "SUCCESS", text)
    pages.summary(not wrong, ". ".join(wrong) or f"All {good} tests passed", results["checks"], areas)
    return 1 if wrong else 0


def shellcheck(path):
    """What ShellCheck finds in a script, or nothing.

    The setup scripts and the files in scripts/setup/shared are POSIX sh, so they are checked as sh. On its
    own, a script cannot tell which names come from the shared files, so it turns the check for unknown names
    (SC2154) off. The second check does that one, with the files the script loads behind it. work_dir is only
    needed by scripts that call update_block.
    """
    def check(*args, text=None):
        p = subprocess.run(["shellcheck", *args], input=text, cwd=ROOT, capture_output=True, text=True, errors="replace")
        return p.stdout + p.stderr or f"shellcheck ended with exit code {p.returncode}" if p.returncode else ""
    found = check("-S", "warning", "-s", "sh", path)
    text = open(os.path.join(ROOT, path)).read()
    shared = " ".join(re.findall(r"^ *load_shared (.*\.sh)$", text, re.M)).split()
    if found or not shared:
        return found
    text += "".join(open(os.path.join(SETUP_FOLDER, "shared", name)).read() for name in shared) + "work_dir=\n"
    text = re.sub(r"^# shellcheck disable=SC2034,SC2154.*", "", text, flags=re.M)
    return check("-i", "SC2154", "-s", "sh", "-", text=text).replace("In - line", f"In {path} with its shared files, line")


def checks():
    """The job Checks on GitHub: ShellCheck, the style of the tests, the X-ray files, then check_steps."""
    if not shutil.which("shellcheck"):
        print("--checks needs shellcheck", file=sys.stderr)
        return 2
    t, findings, files = time.time(), [], sorted(known_scripts().values())
    print("::group::ShellCheck" if GITHUB else "ShellCheck")
    for path in files:
        found = shellcheck(path)
        log("ERROR" if found else "SUCCESS", path)
        if found:
            findings.append((path, found))
            print("\n".join("    | " + l for l in clean(found)))
    if GITHUB:
        print("::endgroup::")
    log("ERROR" if findings else "SUCCESS", f"ShellCheck: {len(files) - len(findings)} files passed, {len(findings)} failed")
    xray_faults, xray_fine = xray.find_faults(ROOT)
    faults = style_faults() + xray_faults
    for text in faults:
        log("ERROR", text)
        annotate(text)
    if not xray_faults:
        log("SUCCESS", xray_fine)
    wrong, fine = check_steps()
    wrong = faults + wrong
    pages.checks(files, findings, wrong, f"{fine} {xray_fine}", time.time() - t)
    return 1 if findings or wrong else 0


def style_faults():
    """Finds variables with a name of one letter and long lines in the cases, see the section Tests in AGENTS.md."""
    faults = []
    for path in case_files():
        for number, line in enumerate(open(path).read().splitlines(), 1):
            at = f"{os.path.relpath(path, ROOT)}:{number}"
            if len(line) > LONGEST_LINE:
                faults.append(f"{at} has {len(line)} characters. The most is {LONGEST_LINE}.")
            name = SHORT_NAME.search(line)
            if name and not line.lstrip().startswith("#"):
                faults.append(f"{at} has a variable with a name of one letter: {name[1] or name[2]}")
    return faults


def check_steps():
    """Finds scripts, blocks and areas that would be left out on GitHub, or would run twice.

    Returns what is wrong, and the text for when nothing is."""
    blocks, scripts = read_blocks(), set(known_scripts())
    stepped = [n for names in STEPS.values() for n in names]
    tagged = {n for b in blocks for n in b.scripts}
    workflow = open(os.path.join(ROOT, ".github", "workflows", "tests.yml")).read()
    run = re.findall(r'^ +- area: (.+)\n +name: "(.+)"$', workflow, re.M)  # In YAML, a name with a colon needs the quotes.
    jobs = re.findall(r"^  ([\w-]+):$", workflow.partition("\njobs:\n")[2], re.M)
    needs = re.findall(r"^    needs: \[(.*)\]$", workflow.partition("\n  summary:\n")[2], re.M)
    wrong = [f"{n}.sh is in {stepped.count(n)} areas instead of 1. See STEPS in tests/lib/run.py."
             for n in sorted(scripts | set(stepped)) if stepped.count(n) != 1]
    wrong += [f"{n}.sh has no test cases in tests/cases." for n in sorted(scripts - tagged - NO_CASES)]
    wrong += [f"The block at {place(b)} is in the wrong file: its first script is not in the area {b.area}. See STEPS in tests/lib/run.py."
              for b in blocks if not b.scripts or b.scripts[0] not in STEPS.get(b.area, [])]
    if sorted(run) != sorted(TITLES.items()) or set(TITLES) != set(STEPS):
        wrong.append("The areas in tests.yml are not the ones in TITLES and STEPS in tests/lib/run.py, each once and with its title.")
    if sorted(re.findall(r"^ +- system: (.+)\n +name: (.+)$", workflow, re.M)) != sorted(SYSTEMS.items()):
        wrong.append("The systems in tests.yml are not the ones in SYSTEMS in tests/lib/run.py, each once and with its title.")
    wrong += [f"The job {job} in tests.yml does not pass on the numbers of {name}." for job, titles in JOBS.items() for name in titles
              if f"\n      {name}: ${{{{ steps.test.outputs.{name} }}}}\n" not in workflow]
    if len(needs) != 1 or sorted(needs[0].split(", ")) != sorted(set(jobs) - {"summary"}):
        wrong.append("The job summary in tests.yml does not need every other job.")
    for text in wrong:
        log("ERROR", text)
        annotate(text)
    fine = f"All {len(scripts)} scripts and {len(blocks)} blocks of cases are in one area each."
    if not wrong:
        log("SUCCESS", fine)
    return wrong, fine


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


def written_size(programs):
    """How much the scripts in a list of programs have written so far: the calls of the fakes and the state files."""
    size = 0
    for folder in set(re.findall(r"/\S*?/test\.\w{6}(?=/)", programs)):
        for path in glob.glob(f"{folder}/calls") + glob.glob(f"{folder}/root/home/*/.local/state/*/*.log"):
            try:
                size += os.path.getsize(path)
            except OSError:
                pass  # The case is over, or it gave the file another name.
    return size


def stop(pid):
    """Stops a part and everything it started."""
    for n in running(pid)[1]:
        try:
            os.kill(n, signal.SIGKILL)
        except ProcessLookupError:
            pass


def work(queue, env, rec, again):
    """Runs a part. On a Mac, a block that got stuck on a named pipe runs once more, in a new part.

    macOS sometimes never tells a program that a named pipe was closed: about 1 in 4000 pipes on a busy
    Mac, also without any of the scripts. The scripts copy their output through such pipes with tee, so
    that tee, and the script that waits for it, then wait forever. Plain pipes do not have this fault.
    """
    cases, stopped = run_part(queue, env, rec)
    if stopped and MAC and stopped[2] and place(stopped[2]) not in again and TEE.search(stopped[1].partition("\n\n")[0]):
        again.add(place(stopped[2]))
        log("WARN", f"{stopped[0]}. A tee waits for a pipe that macOS did not close, so this block runs again.")
        print("\n".join("    | " + l for l in clean(stopped[1])))
        # Another part may take the block first, so its cases so far go now. Else they would count twice.
        cases = [c for c in cases if place(c["block"]) != place(stopped[2])]
        queue.appendleft(stopped[2])
        more, stopped = work(queue, env, rec + "-again", again)
        cases += more
    return cases, stopped


def next_case(block, done):
    """The name of the first case of a block that has not ended, as written in its file."""
    names = [name.split("$")[0] for name in re.findall(r'\btest_case "([^"]*)"', "\n".join(block.lines))]
    return next((n for n in names if not any(c.startswith(n) for c in done)), names[-1] if names else "?")


def case_result(block, name, expected, ok, took, detail=""):
    # A block for several scripts names the script first, as in "docker --help".
    script = name.split(" ")[0]
    return dict(block=block, script=script if script in block.scripts else (block.scripts or ["(none)"])[0], name=name,
                expected=expected or "no text given", ok=ok, took=took, at=time.time(), detail=detail)


def new_faults(log_file):
    """What went wrong in a case that no check looks at, from the lines that the log of its part got since the last call.

    That is an error of bash itself, such as "base.sh: line 5: no_such_helper: command not found", or a line of ptyrun.py. The output of
    the scripts under test is not in this log. Bash also gives a line number when a signal ends a program, which is no fault."""
    text = log_file.read()
    return text if re.search(r"^TEST FAULT: |: line \d+: (?! *\d+ )", text, re.M) else ""


def run_part(queue, env, rec):
    """Runs blocks from the queue in one bash. Returns the cases as dicts, and the output of a part that stopped early."""
    # The named pipes are opened for reading and writing, so neither side ever waits for the other.
    os.mkfifo(rec)
    os.mkfifo(rec + ".next")
    pipe = os.open(rec, os.O_RDWR | os.O_NONBLOCK)
    order = os.open(rec + ".next", os.O_RDWR)
    # Each block is a file of its own. Bash asks for one, reads its name, and runs it. See run_blocks in checks.sh.
    with open(rec + ".sh", "w") as f:
        f.write(f"REPORT_PIPE={shlex.quote(rec)}\n")
        f.writelines(f'. "$TESTS_FOLDER/lib/{name}.sh"\n' for name in ("fakes", "helpers", "checks"))
        f.write("run_blocks\n")
    cases, block, buf, finished, still, script_run, looked, before, same, expected = [], None, b"", False, "", "", 0, None, 0, ""
    current_case, block_done = "", True
    last_tee_pids, looks_with_same_tees, size = None, 0, 0
    with open(rec + ".log", "wb") as out, open(rec + ".log", errors="replace") as log_file:
        p = subprocess.Popen(["bash", rec + ".sh"], stdout=out, stderr=out, stdin=subprocess.DEVNULL, env=env)
        last = heard = time.time()
        while not finished:
            exited = p.poll() is not None
            if not select.select([pipe], [], [], 0.2)[0]:
                if exited:
                    break
                now = time.time()
                # On a Mac, look every 4 seconds for the stuck tee that work() tells about: the same programs as
                # the last 3 times, and the newest is a tee. Fewer looks also hit slow scripts on a busy Mac, as
                # pgrep misses programs that end at once.
                if MAC and now - max(heard, looked) > 4:
                    looked = now
                    text, pids = running(p.pid)
                    # A slow script still writes something, and a stuck one does not.
                    size_before, size = size, written_size(text)
                    same = same + 1 if pids == before and size == size_before else 0
                    # A status line starts a new program every second, so the programs then never stay the same. The same tees for
                    # half a minute count too, but not while a dd waits for an answer.
                    program_lines = text.splitlines()
                    tee_pids = {line.split()[0] for line in program_lines if TEE.search(line)}
                    waiting = tee_pids and tee_pids == last_tee_pids and size == size_before and " dd bs=" not in text
                    looks_with_same_tees = looks_with_same_tees + 1 if waiting else 0
                    if same >= 3 and TEE.search(program_lines[-1]) or looks_with_same_tees >= 7:
                        still = text
                        break
                    before, last_tee_pids = pids, tee_pids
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
                if kind == "case":
                    current_case = name
                    last = now
                    continue
                if kind == "block-done":
                    block_done = True
                    continue
                if kind == "next":
                    if not block_done:
                        name = current_case or next_case(block, [c["name"] for c in cases if c["block"] is block])
                        log_text = open(rec + ".log", errors="replace").read()
                        cases.append(case_result(block, name, "the whole block runs", False, now - last,
                                                 "Not met: the block ended before this case did\nOutput:\n" + log_text[-5000:]))
                    faults = new_faults(log_file)
                    if faults and block:
                        cases.append(case_result(block, "after the last case", "no error", False, now - last,
                                                 "Not met: no error\n" + faults))
                    current_case, expected, block_done = "", "", not queue
                    block = queue.popleft() if queue else None
                    path = ""
                    if block:
                        path = f"{rec}.block-{os.path.basename(block.file)}-{block.line}"
                        with open(path, "w") as f:
                            f.write("\n".join(block.head + block.lines) + "\n")
                    os.write(order, path.encode() + b"\n")
                elif kind == "end":
                    finished = True
                else:
                    detail = ""
                    if kind == "fail":
                        path, _, name = name.partition(" ")
                        detail = open(path, errors="replace").read()
                    faults = new_faults(log_file)
                    if faults:
                        detail = f"Not met: the case has no error of its own\n{faults}\n{detail}"
                    cases.append(case_result(block, name, expected, kind == "pass" and not faults, now - last, detail))
                    expected = current_case = ""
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
        name = current_case or next_case(block, [c["name"] for c in cases if c["block"] is block])
        where = f"at {place(block)}, in the case \"{name}\""
    return cases, (f"A part stopped early {where}, {why}", still + "\n\n" + open(rec + ".log", errors="replace").read(), block)


def show(blocks, results, seconds, step):
    """Prints every case by script, then the table. Returns the number of things that failed."""
    cases = [c for r in results for c in r[0]]
    stops = [r[1] for r in results if r[1]]
    order = {place(b): i for i, b in enumerate(blocks)}
    cases.sort(key=lambda c: order[place(c["block"])])
    for c in cases:  # Some names end with a list of what went wrong, which is empty in a passed case.
        c["name"] = re.sub(r"([.] (Missing|Not refused))?: ?$", "", c["name"])
    names = [n for listed in STEPS.values() for n in listed]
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
            log("INFO", f"{name} | Testing: {c['name']}", c["at"])
            log("INFO", f"{name} | Expected: {c['expected']}", c["at"])
            log("SUCCESS" if c["ok"] else "ERROR", f"{name} | Result: {'passed' if c['ok'] else 'failed'} ({c['took']:.1f}s)", c["at"])
            if not c["ok"]:
                print("\n".join("    | " + l for l in clean(c["detail"])))
                annotate(f"{name} | {c['name']}", f"Expected: {c['expected']}\n{c['detail']}", c["block"])
        if GITHUB and not bad:
            print("::endgroup::")
    for text, output, block in stops:
        log("ERROR", text)
        print("\n".join("    | " + l for l in clean(output)))
        annotate(text, output, block)
    ran = {place(c["block"]) for c in cases}
    empty = [b for b in blocks if place(b) not in ran]
    for b in empty:
        log("ERROR", f"No case ran from the block at {place(b)} ({' '.join(b.scripts)})")
    if empty and not stops:
        annotate(f"{len(empty)} blocks ran no case", block=empty[0])

    good, bad = sum(r[1] for r in rows), sum(r[2] for r in rows)
    print(f"\n{'Script':<26}{'Passed':>8}{'Failed':>8}{'Time':>9}")
    for r in rows + [("Total", good, bad, sum(r[3] for r in rows))]:
        print(f"{r[0]:<26}{r[1]:>8}{r[2]:>8}{r[3]:>8.1f}s")
    print()
    failed = bad + len(stops) + len(empty)
    log("ERROR" if failed else "SUCCESS",
        f"{good} passed, {bad} failed, {len(results) - len(stops)}/{len(results)} parts finished, {seconds:.0f}s")
    pages.area({**TITLES, **SYSTEMS}.get(step, "Tests"), known_scripts(), rows, cases, stops, empty, seconds)
    if GITHUB and step and os.environ.get("GITHUB_OUTPUT"):
        names = [pages.case_name(c)[:300] for c in cases if not c["ok"]][:pages.MOST_FAILED]
        with open(os.environ["GITHUB_OUTPUT"], "a") as f:
            f.write(f"{step}={json.dumps(dict(ok=not failed, passed=good, failed=bad, seconds=round(seconds), names=names))}\n")
    return failed


def blocks_of_file(blocks, value):
    """The blocks of --file NAME or NAME:LINE, and what is wrong with the value, or nothing. A path from the output works too."""
    name, _, line = value.partition(":")
    name = os.path.basename(name).removesuffix(".sh")
    paths = {os.path.basename(path)[:-3]: path for path in case_files()}
    if name not in paths:
        return [], f"No such file with cases: '{name}'. --file needs one of: {', '.join(paths)}"
    file = os.path.relpath(paths[name], ROOT)
    blocks = [b for b in blocks if b.file == file]
    if line or value.endswith(":"):
        length = len(open(paths[name]).read().splitlines())
        if not re.fullmatch("[0-9]+", line) or not 1 <= int(line) <= length:
            return [], f"No line '{line}' in {file}, which has {length} lines"
        blocks = [b for b in blocks if b.line <= int(line)][-1:]
        if not blocks:
            return [], f"Line {line} of {file} is in no block that this run has"
    return blocks, ""


def main(wanted):
    if wanted == ["--check-steps"]:
        return 1 if check_steps()[0] else 0
    if wanted == ["--checks"]:
        return checks()
    if wanted == ["--summary"]:
        return summary()
    picked = read_blocks()
    scripts, step, most_parts = known_scripts(), None, None

    options, wanted = wanted, []
    while options:
        option = options.pop(0)
        value = options.pop(0) if option in ("--step", "--system", "--file", "--jobs") and options else ""
        if option == "--step":
            if value not in STEPS:
                print(f"--step needs one of: {', '.join(STEPS)}", file=sys.stderr)
                return 2
            step = value
            picked = [b for b in picked if b.area == step]
        elif option == "--system":
            if value not in SYSTEMS:
                print(f"--system needs one of: {', '.join(SYSTEMS)}", file=sys.stderr)
                return 2
            step = value  # Only the name for the results. Every case runs.
        elif option == "--file":
            picked, problem = blocks_of_file(picked, value)
            if problem:
                print(problem, file=sys.stderr)
                return 2
        elif option == "--jobs":
            if not re.fullmatch(r"[1-9][0-9]{0,3}", value):
                print(f"--jobs needs a number from 1, not '{value}'", file=sys.stderr)
                return 2
            most_parts = int(value)
        else:
            wanted.append(option)

    unknown = [n for n in wanted if n not in scripts]
    if unknown:
        print(f"No such setup script: {', '.join(unknown)}", file=sys.stderr)
        print(f"Known scripts: {', '.join(sorted(scripts))}", file=sys.stderr)
        return 2
    if wanted:
        picked = [b for b in picked if set(b.scripts) & set(wanted)]
        covered = {n for b in picked for n in b.scripts}
        missing = [n for n in wanted if n not in covered]
        if missing:
            print(f"No test cases for: {', '.join(missing)}", file=sys.stderr)
            return 2
    if not picked:
        print("No test cases found in tests/cases", file=sys.stderr)
        return 2

    store = tempfile.mkdtemp(prefix="utils-scripts-tests-")
    env = dict(os.environ, SETUP_FOLDER=SETUP_FOLDER, TESTS_FOLDER=TESTS, STORE=store)
    # The cases mostly wait (sleeps, time stamps), so a small machine such as GitHub's still gets 8.
    workers = min(len(picked), most_parts or max(8, os.cpu_count() or 8))
    # The slow blocks go first, so none starts when the rest is done. Those are the ones that run many
    # scripts, and the Proxmox container, which has many steps.
    def weight(block):
        text = "\n".join(block.lines)
        runs = re.findall(r"\b(?:run_script|answer_script) .*", text)
        slow = [run for run in runs if "proxmox-container.sh" in run]
        return len(runs) + 6 * len(slow) + 40 * ("make_source_keys" in text)
    queue = deque(sorted(picked, key=weight, reverse=True))
    log("INFO", f"Running {len(picked)} blocks of cases in {workers} parts side by side. Each line shows when its case ended.")
    sys.stdout.flush()
    t = time.time()
    try:
        # The fakes and the host key go in one place that every part links to, so a part sets up fast.
        init = run_part(deque(), dict(env, BUILD_STORE="1"), os.path.join(store, "init"))
        if not os.path.isdir(os.path.join(store, "bin")):
            print("\n".join("    | " + l for l in clean(init[1][1] or "Could not build the fake commands")), file=sys.stderr)
            return 2
        again = set()
        with ThreadPoolExecutor(workers) as pool:
            results = list(pool.map(lambda i: work(queue, env, os.path.join(store, f"part{i}"), again), range(workers)))
    finally:
        shutil.rmtree(store, ignore_errors=True)
    return 1 if show(picked, results, time.time() - t, step) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
