#!/bin/sh
# Runs the tests for the setup scripts. Works on macOS and Linux.
#
#   tests/run.sh            every case
#   tests/run.sh firewall   only the cases for scripts/setup/firewall.sh
#   tests/run.sh firewall harden-ssh
#   tests/run.sh common     the cases for loading the shared files: common, questions, keys or gpg
#   tests/run.sh --step network   the cases of one area, which is a job of its own on GitHub
#   tests/run.sh --system debian  only for GitHub: every case, with the results under the name of this system
#   tests/run.sh --file proxmox-setup      the cases of one file in tests/cases
#   tests/run.sh --file proxmox-setup:47   only the block that has this line
#   tests/run.sh --jobs 4         at most this many parts side by side. Without it, one for each processor, and at least 8.
#                                 --step, --file, --jobs and names go together. Several runs can go at the same time
#   tests/run.sh --check-steps    fails when a script or a case is not in exactly one area, the GitHub jobs
#                                 miss an area or a system
#   tests/run.sh --checks         ShellCheck for every script, then --check-steps. It also fails when a case file has a variable with a
#                                 name of one letter or a line that is too long, or when the X-ray file of a script is missing, wrong or
#                                 older than the script. Needs shellcheck
#   tests/run.sh --summary        only for GitHub: one page from the results of all jobs, given in NEEDS
#
# For every case it shows what it tests, what it expects and the result. Then comes the output of a failed one, and at the end a table
# per script. It exits 0 only when every case passed and every part finished. It exits 2 when a name is not a script or has no cases of
# its own, or when a file or line does not exist.
#
# The cases live in tests/cases, one or more files per area. In tests/lib, run.py runs them, pages.py writes the summary pages on GitHub,
# xray.py checks the X-ray files, fakes.sh and tests/fakes make the fake commands, helpers.sh the fake system and the ways to run a
# script, and checks.sh the checks.
# Needs bash, dash, python3, ssh-keygen and sshd; nothing it does touches the real system.
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
exec python3 "$here/lib/run.py" "$@"
