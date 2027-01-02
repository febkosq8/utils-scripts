"""Writes the summary pages that GitHub shows for a test run. run.py calls this.

GitHub allows 1 MB per page, so output is cut and only the first failed cases show theirs.
"""
import os
import re
import time

PASSED, FAILED, MISSING = "✅", "❌", "⚠️"
MONTHS = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()  # The month from strftime depends on the language.
MOST_FAILED = 20  # Failed cases that show their output, and names an area passes on to the last job.


def utc(at=None):
    t = time.gmtime(at)
    return f"{t.tm_mday:02}-{MONTHS[t.tm_mon - 1]}-{time.strftime('%Y %H:%M:%S', t)} UTC"


def clean(text):
    """Test output as lines without control characters or "##[", which GitHub reads as a command."""
    text = re.sub(r"/[^\s\"'<>]*/utils-scripts-tests-[^/]+/test\.\w+", "TEMP", text)  # A part's temp folder.
    lines = re.split(r"\r\n|\r|\n", text.rstrip())
    return [re.sub(r"[^\t\x20-\x7e\xa0-\uffff]", "?", l).replace("##[", "## [") for l in lines]


def plain(text):
    """Any text as one line that Markdown shows as it is, also in a table."""
    return re.sub(r"[\\`*_\[\]<>|~&$]", lambda m: f"&#{ord(m[0])};", " ".join(" ".join(clean(text)).split())[:500])


def block(text):
    """The end of an output, in a code block that the output itself cannot close."""
    lines = clean(text)
    left_out = len(lines) - 60
    lines = [l[:300] for l in lines[-60:]]
    if left_out > 0:
        lines.insert(0, f"({left_out} earlier lines are only in the log)")
    fence = "`" * max(3, 1 + max(map(len, re.findall(r"`+", "\n".join(lines))), default=0))
    return f"{fence}text\n" + "\n".join(lines) + f"\n{fence}\n"


def link(text, kind, path=""):
    """A link into the repository at the tested commit, or only the text when this is not GitHub."""
    server, repo, sha = (os.environ.get("GITHUB_" + n) for n in ("SERVER_URL", "REPOSITORY", "SHA"))
    return f"[{plain(text)}]({server}/{repo}/{kind}/{sha}{path})" if server and repo and sha else plain(text)


def seconds_text(seconds):
    return "&lt;1s" if seconds < 1 else f"{seconds:.0f}s"


def table(heads, rows):
    """A Markdown table. Passed, Failed and Time are numbers, so they go to the right."""
    lines = [heads, ["---:" if h in ("Passed", "Failed", "Time") else "---" for h in heads], *rows]
    return "".join("| " + " | ".join(map(str, l)) + " |\n" for l in lines)


def total_row(good, bad, seconds):
    return ["", "**Total**", f"**{good}**", f"**{bad}**", f"**{seconds_text(seconds)}**"]


def folded(title, text):
    return f"\n<details><summary>{title}</summary>\n\n{text}\n</details>\n"


def case_name(case):
    """The name of a case with its script in front, unless the name starts with it already."""
    return case["name"] if case["name"].startswith(case["script"]) else f"{case['script']}: {case['name']}"


def write(text):
    """Adds text to the summary page of this job."""
    if "GITHUB_ACTIONS" in os.environ and os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
            f.write(text + "\n")


def head(ok, title, good, bad, seconds):
    bad = f"**{bad} failed**" if bad else "0 failed"
    return f"## {PASSED if ok else FAILED} {title}\n\n**{good} passed**, {bad}, {seconds_text(seconds)}. Started {utc(time.time() - seconds)}.\n"


def area(title, scripts, rows, cases, stops, empty, seconds):
    """The page of an area. rows are (script, passed, failed, seconds) and scripts gives the file of each."""
    failed = [c for c in cases if not c["ok"]]
    page = head(not (failed or stops or empty), title, len(cases) - len(failed), len(failed), seconds)
    for c in failed[:MOST_FAILED]:
        unmet, _, output = c["detail"].partition("\nOutput:\n")
        page += (f"\n### {FAILED} {plain(case_name(c))}\n\n- **Testing:** {plain(c['name'])}\n"
                 f"- **Expected:** {plain(c['expected'])}\n- **Not met:** {plain(unmet.removeprefix('Not met: '))}\n\n"
                 + block(output or "(no output)"))
    if failed[MOST_FAILED:]:
        page += "\n### More failed cases\n\n" + "".join(f"- {plain(case_name(c))}\n" for c in failed[MOST_FAILED:])
    for text, output, _ in stops[:MOST_FAILED]:
        page += f"\n### {FAILED} {plain(text)}\n\n" + block(output.strip() or "(no output)")
    if empty:
        page += f"\n### {FAILED} No case ran from these blocks\n\n"
        page += "".join(f"- {b.file}:{b.line} ({plain(' '.join(b.scripts))})\n" for b in empty)

    page += "\n" + table(["", "Script", "Passed", "Failed", "Time"],
                         [[FAILED if r[2] else PASSED, link(r[0], "blob", "/" + scripts[r[0]]) if r[0] in scripts else plain(r[0]),
                           r[1], r[2], seconds_text(r[3])] for r in rows]
                         + [total_row(len(cases) - len(failed), len(failed), sum(r[3] for r in rows))])
    page += "\nCases run side by side, so their times add up to more than the run took.\n"
    for name, good, bad, _ in rows:
        count = f"{good + bad} case{'s' if good + bad > 1 else ''}" + (f", {bad} failed" if bad else "")
        page += folded(f"{plain(name)}, {count}", table(["", "Testing", "Expected"], [
            [PASSED if c["ok"] else FAILED, plain(c["name"]), plain(c["expected"])] for c in cases if c["script"] == name]))
    write(page)


def checks(files, findings, wrong, fine, seconds):
    """The page of Checks. findings are (file, output of ShellCheck), wrong is what is not right with the areas and the X-ray files."""
    page = head(not (findings or wrong), "Checks", f"{len(files) - len(findings)} files", len(findings), seconds)
    for path, output in findings:
        page += f"\n### {FAILED} {link(path, 'blob', '/' + path)}\n\n" + block(output)
    if wrong:
        page += f"\n### {FAILED} Areas, cases and X-ray files\n\n" + "".join(f"- {plain(w)}\n" for w in wrong)
    else:
        page += f"\n{PASSED} {fine}\n"
    bad = [path for path, _ in findings]
    page += folded(f"ShellCheck, {len(files)} files", table(["", "File"], [
        [FAILED if f in bad else PASSED, link(f, "blob", "/" + f)] for f in files]))
    write(page)


def summary(ok, headline, checks_result, areas):
    """The page of the last job. areas are (title, numbers) of the areas and systems, without numbers when one gave no result."""
    given = [n for _, n in areas if n]
    branch = os.environ.get("GITHUB_HEAD_REF") or os.environ.get("GITHUB_REF_NAME") or "unknown"
    commit = link((os.environ.get("GITHUB_SHA") or "unknown")[:7], "commit")
    page = f"## {PASSED if ok else FAILED} {headline}\n\nCommit {commit}, branch {plain(branch)}, {utc()}\n\n"
    page += table(["", "Area", "Passed", "Failed", "Time"],
                  [[{"success": PASSED, "failure": FAILED}.get(checks_result, MISSING), "Checks", "", "", ""]]
                  + [[PASSED if n["ok"] else FAILED, t, n["passed"], n["failed"], seconds_text(n["seconds"])] if n
                     else [MISSING, f"{t}: no result", "", "", ""] for t, n in areas]
                  + [total_row(*(sum(n[k] for n in given) for k in ("passed", "failed", "seconds")))])
    if any(n["names"] for n in given):
        page += "\n### Failed\n\n"
        for title, n in areas:
            page += "".join(f"- {title}: {plain(name)}\n" for name in (n or {"names": []})["names"])
            if n and n["failed"] > len(n["names"]) > 0:
                page += f"- {title}: more, see the summary of this job\n"
    if not ok:
        page += "\nThe output is in the summary of the job that failed. A job without a result only has a log.\n"
    write(page)
