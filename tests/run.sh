#!/bin/sh
# Runs the tests for the setup scripts. Works on macOS and Linux.
#
#   tests/run.sh            every case
#   tests/run.sh firewall   only the cases for scripts/setup/firewall.sh
#   tests/run.sh firewall harden-ssh
#   tests/run.sh common     the cases for loading the shared files: common, questions or keys
#   tests/run.sh --step network   the cases of one test step on GitHub
#   tests/run.sh --check-steps    fails when a script or a case is in no test step, or a case has no Expected text
#
# For every case it shows what it tests, what it expects and the result. Then comes the output of a
# failed one, and at the end a table per script. It exits 0 only when every case passed and every part finished. It exits 2 when a name is not a
# script or has no cases of its own.
#
# The cases live in tests/cases.sh and the runner in tests/lib/run.py. Needs bash, dash,
# python3, ssh-keygen and sshd; nothing it does touches the real system.
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
exec python3 "$here/lib/run.py" "$@"
