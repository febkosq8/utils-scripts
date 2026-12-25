"""Pipes a script into dash inside a real terminal, as curl | sh does, and types one answer per question.
Usage: ptyrun.py SCRIPT OUTPUT_FILE ANSWERS_SEPARATED_BY_| [OPTIONS...]"""
import os, pty, select, sys, time
script, out, answers, opts = sys.argv[1], sys.argv[2], sys.argv[3].split("|"), sys.argv[4:]
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", "-c", 'cat "$0" | dash -s -- "$@"', script, *opts])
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
    if last.endswith(b": ") and not last.endswith(b" : ") and not last.startswith(b"[") and answers:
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
