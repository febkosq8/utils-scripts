"""Pipes a script into dash inside a real terminal, as curl | sh does, and types one answer per question.
Usage: ptyrun.py SCRIPT OUTPUT_FILE ANSWERS_SEPARATED_BY_| [OPTIONS...]
A checkbox list is a question too: its answer is the raw keys, and Enter is added as for the others. No Enter comes after an answer
that is only a $, or after a $ at the end of the keys for a list, as that goes back at once.
A \\2 at the end of an answer also leaves out the Enter, for a yes/no question that must take the letter alone.
A \\1 in an answer is a pause, until the status line has been drawn twice more.
With LIKE_SUDO=1 the script starts in the background, see like-sudo.py. Only for Linux, as the scripts cannot see that on macOS.
A run that hangs, asks before the start block or leaves answers over prints a line with TEST FAULT, which makes run.py fail the case.
The output ends with TTY SAME when the terminal has the settings it had before the script, or else with a TTY CHANGED line for
each setting that differs. With neither, the end of the output did not arrive. The output has no status line and no
spinner in it, as those come at any moment. OUTPUT_FILE.raw has everything."""
import fcntl, os, pty, re, select, signal, struct, sys, termios, time
script, out, answers, opts = sys.argv[1], sys.argv[2], sys.argv[3].split("|"), sys.argv[4:]
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 40, int(os.environ.get("PTY_COLUMNS", 100)), 0, 0))
    os.environ.setdefault("TERM", "xterm")
    os.environ["PYTHON"] = sys.executable
    # A test started in the background ignores Ctrl-C, and a shell cannot undo that.
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    # One setting per line, such as eol=<undef> or -echo. The system sets pendin by itself, so it does not count.
    run_and_compare = r'''
        trap : INT
        list_settings() { stty -a | sed "s/ = /=/g" | tr -s " ;\t" "\n" | grep -vx -e "-*pendin"; }
        settings_before=$(list_settings)
        if [ -z "${LIKE_SUDO:-}" ]; then
            cat "$0" | dash -s -- "$@"
        else
            cat "$0" | "$PYTHON" "$TESTS_FOLDER/lib/like-sudo.py" dash -s -- "$@"
        fi
        exit_code=$?
        settings_after=$(list_settings)
        [ "$settings_before" != "$settings_after" ] || echo TTY SAME
        grep -vxFe "$settings_after" <<< "$settings_before" | sed "s/^/TTY CHANGED, before: /"
        grep -vxFe "$settings_before" <<< "$settings_after" | sed "s/^/TTY CHANGED, after: /"
        exit $exit_code'''
    os.execvp("bash", ["bash", "-c", run_and_compare, script, *opts])
# What questions.sh writes for the status line: the line itself, the start, and the end or a repair.
status = re.compile(rb"\x1b7\x1b\[\d+;1H\x1b\[2K(?:[^\x1b]|\x1b\[[\d;]*m)*\x1b8|\x1bD\x1b7\x1b\[1;\d+r\x1b8\x1b\[A|\x1b7\x1b\[r\x1b8(?:\x1b\[J)?")
# What busy_start in questions.sh draws, and how it clears that.
busy = re.compile(rb"\r\x1b\[K(?:(?:\x1b\[\d+m)?[|/\\-](?:\x1b\[0m)? [^\r\n\x1b]*)?")
def clean(text):
    return busy.sub(b"", status.sub(b"", text))
# A question with a size draws its line again after each key. That is not a new question.
again = re.compile(rb"\r\x1b\[K(?:\x1b\[\d+m)*==>[^\n]*\n?")
# Only the time without anything new counts, so a slow computer does not fail a script that goes on. A status line or a spinner is not
# new, as it also turns when the script is stuck.
QUIET_LIMIT = 90
PAUSE_LIMIT = 30  # For a pause while there is no status line.
def report_fault(text):
    print(f"TEST FAULT: {os.path.basename(script)} on a terminal: {text}", flush=True)
buf, seen, last_news = b"", 0, time.time()
while time.time() - last_news < QUIET_LIMIT:
    if not select.select([fd], [], [], 0.5)[0]:
        continue
    try:
        data = os.read(fd, 4096)
    except OSError:
        break
    if not data:
        break
    buf += data
    if clean(data):
        last_news = time.time()
    # A question ends with ": " and no new line. A half-read line of the start block ends with " : ".
    new = clean(again.sub(b"", buf[seen:]))
    last = new.split(b"\n")[-1]
    asked = last.endswith(b": ") and not last.endswith(b" : ") and not last.startswith(b"[")
    # A list has its title, and then its keys below the rows. A redraw has no title, so it is not a new question.
    if (asked or re.search(rb"==>.*\n.*\[Enter\] Accept", new, re.S)) and answers:
        if b"\nState file : " not in buf:
            os.kill(pid, 9)
            buf += b"\nQUESTION BEFORE THE START BLOCK\n"
            report_fault("a question comes before the start block")
            break
        seen = len(buf)
        answer = answers.pop(0)
        answer += "" if answer == "$" or answer.endswith("\2") or answer.endswith("$") and not asked else "\n"
        answer = answer.replace("\2", "")
        for number, part in enumerate(answer.split("\1")):
            # A Ctrl-C drops what was not read yet, so this reads during the pause. Only the status line clears a whole row.
            pause_end, drawings_wanted = time.time() + PAUSE_LIMIT, buf.count(b"\x1b[2K") + 2
            while number and buf.count(b"\x1b[2K") < drawings_wanted and time.time() < pause_end:
                if select.select([fd], [], [], 0.05)[0]:
                    buf += os.read(fd, 4096)
            os.write(fd, part.encode())
else:
    os.kill(pid, 9)
    buf += b"\nTIMEOUT\n"
    report_fault(f"nothing new came for {QUIET_LIMIT} seconds, so it was stopped. Its output ends with:\n"
                 + clean(buf)[-2000:].decode(errors="replace"))
open(out + ".raw", "wb").write(buf)
open(out, "wb").write(clean(buf))
os.close(fd)  # Without this, macOS can wait forever for unread output.
ended = os.waitpid(pid, 0)[1]
if answers and answers != [""]:
    report_fault(f"it did not ask for these answers: {answers}")
sys.exit(os.waitstatus_to_exitcode(ended) if hasattr(os, "waitstatus_to_exitcode") else ended >> 8)
