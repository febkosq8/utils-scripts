"""Starts a command as the sudo of Ubuntu 26.04 (sudo-rs 0.2.13) does when its input is a pipe. Usage: like-sudo.py COMMAND [OPTIONS...]
The command starts in the background of the terminal. When it stops, as it wants the terminal, it gets that. Then only the command itself
is woken, and not the programs that it started, which stopped with it."""
import os, signal, sys
command = os.fork()
if command == 0:
    os.setpgid(0, 0)
    os.execvp(sys.argv[1], sys.argv[1:])
signal.signal(signal.SIGTTOU, signal.SIG_IGN)  # So that this program can hand over the terminal from the background too.
terminal = os.open("/dev/tty", os.O_RDWR)
while True:
    status = os.waitpid(command, os.WUNTRACED)[1]
    if not os.WIFSTOPPED(status):
        break
    os.tcsetpgrp(terminal, command)
    os.kill(command, signal.SIGCONT)
os.tcsetpgrp(terminal, os.getpgrp())
sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 128 + os.WTERMSIG(status))
