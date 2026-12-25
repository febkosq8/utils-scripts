"""Pipes a script into dash inside a real terminal, as curl | sh does, and types one answer per question.
Usage: ptyrun.py SCRIPT OUTPUT_FILE ANSWERS_SEPARATED_BY_| [OPTIONS...]
A checkbox list is a question too: its answer is the raw keys, and Enter is added as for the others.
The output ends with TTY SAME when the terminal has the settings it had before the script."""
import fcntl, os, pty, select, signal, struct, sys, termios, time
script, out, answers, opts = sys.argv[1], sys.argv[2], sys.argv[3].split("|"), sys.argv[4:]
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 100, 0, 0))
    os.environ.setdefault("TERM", "xterm")
    # A test started in the background ignores Ctrl-C, and a shell cannot undo that.
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    # The system sets pendin by itself, so it does not count.
    run = ('trap : INT; look() { stty -a | sed "s/-*pendin//"; }; a=$(look); cat "$0" | dash -s -- "$@"; rc=$?; '
           '[ "$a" != "$(look)" ] || echo TTY SAME; exit $rc')
    os.execvp("bash", ["bash", "-c", run, script, *opts])
buf, seen, end = b"", 0, time.time() + 60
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
    last = buf[seen:].split(b"\n")[-1]
    asked = last.endswith(b": ") and not last.endswith(b" : ") and not last.startswith(b"[")
    if (asked or b"[Enter] Accept\r\n" in buf[seen:]) and answers:
        if b"\nState file : " not in buf:
            os.kill(pid, 9)
            buf += b"\nQUESTION BEFORE THE START BLOCK\n"
            break
        seen = len(buf)
        os.write(fd, answers.pop(0).encode() + b"\n")
else:
    os.kill(pid, 9)
    buf += b"\nTIMEOUT\n"
open(out, "wb").write(buf)
os.close(fd)  # Without this, macOS can wait forever for unread output.
status = os.waitpid(pid, 0)[1]
if answers and answers != [""]:
    print("unused answers:", answers)
sys.exit(os.waitstatus_to_exitcode(status) if hasattr(os, "waitstatus_to_exitcode") else status >> 8)
