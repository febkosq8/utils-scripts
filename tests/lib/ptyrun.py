"""Pipes a script into dash inside a real terminal, as curl | sh does, and types one answer per question.
Usage: ptyrun.py SCRIPT OUTPUT_FILE ANSWERS_SEPARATED_BY_| [OPTIONS...]
A checkbox list is a question too: its answer is the raw keys, and Enter is added as for the others, but not after a $.
A \\1 in an answer is a pause of over a second.
The output ends with TTY SAME when the terminal has the settings it had before the script. It has no status line in it, as that
comes at any moment. OUTPUT_FILE.raw has everything."""
import fcntl, os, pty, re, select, signal, struct, sys, termios, time
script, out, answers, opts = sys.argv[1], sys.argv[2], sys.argv[3].split("|"), sys.argv[4:]
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 40, int(os.environ.get("PTY_COLUMNS", 100)), 0, 0))
    os.environ.setdefault("TERM", "xterm")
    # A test started in the background ignores Ctrl-C, and a shell cannot undo that.
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    # The system sets pendin by itself, so it does not count.
    run = ('trap : INT; look() { stty -a | sed "s/-*pendin//"; }; a=$(look); cat "$0" | dash -s -- "$@"; rc=$?; '
           '[ "$a" != "$(look)" ] || echo TTY SAME; exit $rc')
    os.execvp("bash", ["bash", "-c", run, script, *opts])
# What ubuntu-container.sh writes for its status line: the line itself, the start and the end.
status = re.compile(rb"\x1b7\x1b\[\d+;1H\x1b\[2K[^\x1b]*\x1b8|\x1bD\x1b7\x1b\[1;\d+r\x1b8\x1b\[A|\x1b7\x1b\[r\x1b8\x1b\[J")
buf, seen, end = b"", 0, time.time() + 120
while time.time() < end:
    if not select.select([fd], [], [], 0.5)[0]:
        continue
    try:
        data = os.read(fd, 4096)
    except OSError:
        break
    if not data:
        break
    buf += data
    # A question ends with ": " and no new line. A half-read line of the start block ends with " : ".
    new = status.sub(b"", buf[seen:])
    last = new.split(b"\n")[-1]
    asked = last.endswith(b": ") and not last.endswith(b" : ") and not last.startswith(b"[")
    # A list has its title, and then its keys below the rows. A redraw has no title, so it is not a new question.
    if (asked or re.search(rb"==>.*\n.*\[Enter\] Accept", new, re.S)) and answers:
        if b"\nState file : " not in buf:
            os.kill(pid, 9)
            buf += b"\nQUESTION BEFORE THE START BLOCK\n"
            break
        seen = len(buf)
        answer = answers.pop(0)
        # In a list with arrow keys, $ goes back at once. An Enter would then answer the question before.
        answer += "" if answer.endswith("$") and not asked else "\n"
        for number, part in enumerate(answer.split("\1")):
            time.sleep(1.3 if number else 0)
            os.write(fd, part.encode())
else:
    os.kill(pid, 9)
    buf += b"\nTIMEOUT\n"
open(out + ".raw", "wb").write(buf)
open(out, "wb").write(status.sub(b"", buf))
os.close(fd)  # Without this, macOS can wait forever for unread output.
ended = os.waitpid(pid, 0)[1]
if answers and answers != [""]:
    print("unused answers:", answers)
sys.exit(os.waitstatus_to_exitcode(ended) if hasattr(os, "waitstatus_to_exitcode") else ended >> 8)
