#!/bin/bash
# Test cases: the Proxmox container script, what it shows and leaves: its stages, status line, blocks, to-do script and note. Run them
# with tests/run.sh --step proxmox, or only those of one script with tests/run.sh NAME.
#
# See the section Tests in AGENTS.md for how to write a case, and tests/lib/checks.sh for an example. A block starts with a "#@ name" line
# that names the scripts it covers. It has a shell and a fake system of its own, so it uses nothing from another block.
# What is above the first block is loaded before each of them.
#
# A full run of the script takes nearly all of the time here, so one run serves several cases.

todo_script=$state_folder/to-do-100.sh

# Usage: make_todo_starter INPUT. The to-do script is no script of this repository, so this makes to-do-100.sh, which starts it, for
# run_script and answer_script. Remove it with rm "$todo_starter".
todo_starter=$test_folder/scripts/to-do-100.sh
make_todo_starter() {
    echo "exec dash '$todo_script' < $1" > "$todo_starter"
}

# Usage: slow_state_copy_from TEXT. From the first command with TEXT on, makes the copy of lines with TEXT, and of empty lines, to the
# screen and the state file late. So a line that takes another way can overtake them. Each late line is counted in slow-lines.
slow_state_copy_from() {
    : > "$test_folder/slow-lines"
    fake tee '
        while IFS= read -r line; do
            case $line in *"[RUN]"*'"$1"'*) started=1 ;; esac
            case ${started-}$line in
                1|1*'"$1"'*)
                    echo x >> "$TEST_FOLDER/slow-lines"
                    '"$real_sleep"' 0.5
                    ;;
            esac
            printf "%s\n" "$line"
        done | "$STORE/tools/tee" "$@"'
}

# ---- What a check can look at. All of these are about the run of the check ----

# Usage: has_note_row_like PATTERN. The table in the note has a row that matches, for grep.
has_note_row_like() {
    note_rows "${run_folder##*/}" | grep -q -e "$1"
}

# Usage: has_note_option WORD. The command in the note has this option or value.
has_note_option() {
    note_options "${run_folder##*/}" | grep -qxF -e "<$1>"
}

note_fits() {
    local size
    size=$(wc -m < "$run_folder/note")
    echo "The note has $size characters."
    [ "$size" -le 8192 ]
}

# Usage: screen_drew PATTERN. For grep -E, with the status line and all codes.
screen_drew() {
    grep -Eq -e "$1" "$run_folder/output.raw"
}

# Usage: has_empty_line_before PATTERN FILE. FILE has lines that match, and each one has an empty line before it. For awk.
has_empty_line_before() {
    PATTERN=$1 awk '
        $0 ~ ENVIRON["PATTERN"] { found = 1; if (previous != "") { print "No empty line before: " $0; wrong = 1 } }
        { previous = $0 }
        END { exit !found || wrong }' "$2"
}

# Usage: has_empty_line_after PATTERN FILE.
has_empty_line_after() {
    PATTERN=$1 awk '
        matched && $0 != "" { print "No empty line before: " $0; wrong = 1 }
        { matched = ($0 ~ ENVIRON["PATTERN"]); if (matched) found = 1 }
        END { exit !found || wrong }' "$2"
}

has_no_two_empty_lines() {
    cat -s "$1" | cmp -s - "$1"
}

# ---- The status line ----

# A real step takes seconds. The fake Firewall step ends at once, on a busy computer before its status line is drawn, so it lasts until
# the loop of the status line has drawn it and sleeps. The first of the two sleeps can be a late one of the loop before.
use_slow_firewall_step() {
    : > "$test_folder/naps"
    fake sleep 'echo x >> "$TEST_FOLDER/naps"; exec '"$real_sleep"' 0.25'
    fake pct '
        case "$*" in
            "exec "*"/firewall.sh "*)
                naps=$(wc -l < "$TEST_FOLDER/naps")
                tries=0
                while [ "$(wc -l < "$TEST_FOLDER/naps")" -lt $((naps + 2)) ] && [ $tries -lt 200 ]; do
                    tries=$((tries + 1))
                    '"$real_sleep"' 0.05
                done
                ;;
        esac
        . "$STORE/bin-proxmox/pct.fake"'
}

# Usage: check_status_line RUN. The checks of a run on a terminal of 40 rows and 100 columns, right after it. The output is what scrolls,
# so without the status line.
check_status_line() {
    local screen=$runs/$1/output state=$runs/$1/state_file bar="($escape\\[1;97;44m)?" naps_at_end
    local later_step='Step ([2-9]|[0-9][0-9]) of |Stage [0-9] of 7: .* finished[.]'
    naps_at_end=$(wc -l < "$test_folder/naps")
    local last_row="$escape\\[40;1H$escape\\[2K$bar" row_end=" *($escape\\[0m)?${escape}8"
    check "$1" "the status line is on the last row, with the stage, the step and both times" screen_drew \
        "$last_row Stage 5 of 7: Network and security \\($time_spent\\) \\| Step 2 of 3: Firewall \\| Total $time_spent$row_end"
    check "$1" "the status line is there from stage 1 on" \
        screen_drew "$escape\\[2K$bar Stage 1 of 7: Checks \\($time_spent\\) \\| Total"
    check "$1" "no stage or step line on the screen" not shows "=== Stage\|Step [0-9] of\|Stage [0-9] of 7: .*\(finished\||\)"
    check "$1" "the screen has the result of a step" shows "'Firewall' failed after '\|'Firewall' finished in '"

    check "$1" "the state file has the title of a stage" state_file_has "=== Stage 5 of 7: .*Total time: "
    check "$1" "the state file has the line of a step" state_file_has "Step 2 of 3: Firewall\. Total time: "
    check "$1" "the state file has the end of a stage" state_file_has "Stage 4 of 7: .*s) finished\."
    check "$1" "the state file has no codes" not state_file_has "$escape"

    check "$1" "an empty line before each stage" has_empty_line_before "=== Stage" "$state"
    check "$1" "an empty line before each step but the first, and before the end of a stage" \
        has_empty_line_before "$later_step" "$state"
    check "$1" "an empty line for each stage on the screen" \
        test "$(grep -c '^$' "$screen")" -ge "$(grep -c "=== Stage" "$state")"
    check "$1" "an empty line after the step on the screen" has_empty_line_after "Firewall. f[a-z]* " "$screen"
    check "$1" "an empty line after the step in the state file" has_empty_line_after "Firewall. f[a-z]* " "$state"
    check "$1" "an empty line after the checks on the screen" has_empty_line_after "checks passed[.]" "$screen"
    check "$1" "an empty line after the checks in the state file" has_empty_line_after "checks passed[.]" "$state"
    check "$1" "never two empty lines on the screen" has_no_two_empty_lines "$screen"
    check "$1" "never two empty lines in the state file" has_no_two_empty_lines "$state"

    check "$1" "the whole screen scrolls again at the end" \
        equals "[r" "$(tr '\033' '\n' < "$screen.raw" | grep -E "^\[([0-9]+;[0-9]+)?r" | tail -1 | cut -c1-2)"
    # A loop that is left would sleep again in this time.
    "$real_sleep" 0.6
    check "$1" "the loop of the status line has ended" equals "$naps_at_end" "$(wc -l < "$test_folder/naps")"
}

#@ ubuntu-container
# A run with only what is needed. A note that cannot be written must not change anything else, and neither must a strict umask.
reset_system
use_proxmox
touch "$test_folder/flag.no-note"
umask 077
run_script defaults ubuntu-container.sh --defaults $required_options
umask 022

test_case "note: failed write only warns"
check defaults "exit code 0" has_exit_code 0
check defaults "a warning about the note of container 100" shows "\[WARN\].*Could not write the note of container .100."
check defaults "the container is ready at 10.0.0.5" shows "is ready at .10.0.0.5."

test_case "container defaults"
check defaults "the template is downloaded" called_like "pveam download local ubuntu-24.04"
check defaults "the container is made from the newest long-term Ubuntu, with the default options" called_like \
    "pct create 100 local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst .*--rootfs local-lvm:15 .*ip=dhcp .*--unprivileged 1 \
--features nesting=1 --onboot 1 --ssh-public-keys"
check defaults "the host name is ubuntu- and 8 random letters or digits" \
    called_like "pct create 100 .*--hostname ubuntu-[a-z0-9]\{8\} "
check defaults "the container starts" called_like "pct start 100"
check defaults "umask 0022 for every create and exec" \
    equals $'create 0022\nexec 0022' "$(grep -E "^(create|exec) " "$test_folder/umasks" | sort -u)"

test_case "container steps in order"
check defaults "the 9 default steps run once each, in the fixed order" equals "base-system.sh
create-user.sh
harden-ssh.sh
firewall.sh
fail2ban.sh
shell-profile.sh
login-messages.sh
quiet-messages.sh
auto-updates.sh" "$(grep -Eo "setup/[a-z0-9/-]+\.sh" "$runs/defaults/calls" | sed "s#^setup/##")"

test_case "container: a full update is the last install step"
last_script_line=$(grep -n "setup/.*\.sh" "$runs/defaults/calls" | tail -1 | cut -d: -f1)
update_line=$(grep -n "DEBIAN_FRONTEND=noninteractive sh -c for part in update full-upgrade autoremove" "$runs/defaults/calls" |
    cut -d: -f1)
check defaults "it comes after the last script and asks nothing" test "$update_line" -gt "$last_script_line"
check defaults "it keeps changed settings files" called_like "apt-get -y .*--force-confdef .*--force-confold"

test_case "container: the wrap-up without a restart and without a to-do script"
check defaults "it is the last step, and the total stays the same" equals "Step 4 of 5: Full-update
Step 5 of 5: Wrap-up" "$(grep -Eo "Step [4-9] of [0-9]: (Full|Wrap)[^.]*" "$runs/defaults/output")"
check defaults "one line says what was removed" shows_times 1 "INFO.*Removed from container '100': the list of script versions\.$"
check defaults "one line says that no restart is needed" shows_times 1 "INFO.*Container '100' needs no restart\.$"
check defaults "no restart" not shows "pct reboot"
check defaults "one end line" shows_times 1 "SUCCESS.*'Wrap-up' finished in '[0-9ms ]*'\.$"

test_case "container step options"
check defaults "base-system gets the time zone" called_like "base-system.sh --defaults --timezone Europe/London"
check defaults "create-user gets the user, the keys of root and sudo without a password" \
    called_like "create-user.sh --defaults --user me --add-user-public-ssh-keys root --passwordless-sudo$"
check defaults "harden-ssh gets the port and the user" called_like "harden-ssh.sh --defaults --ssh-port 22 --user me"
check defaults "a step of the user runs as me in the home folder of me" called_like "runuser -u me -- env HOME=/home/me"

test_case "container: newest test run passed"
check defaults "a success line" shows "\[SUCCESS\].*The tests passed for the newest commit on main, 'abc1234'\.$"
check defaults "no row in the summary" not shows "^  Script tests"

#@ ubuntu-container
# An update that needs a restart, and two things that only the user can do.
reset_system
use_proxmox
touch "$test_folder/flag.restart-needed"
run_script setup ubuntu-container.sh --defaults $required_options --no-passwordless-sudo --tailscale \
    --tailscale-routes 192.0.2.0/24 --tailscale-exit-node --tailscale-accept-routes

test_case "container temp sudo only around the user step"
check setup "sudo without a password is on only during the shell-profile step" equals $'step\non\nstep\noff\nstep' "$(awk '
    /NOPASSWD/ { print "on" }
    /rm -f .*99-ubuntu-container-setup/ { print "off" }
    /setup\/(fail2ban|shell-profile|login-messages)\.sh/ { print "step" }' "$runs/setup/calls")"
check setup "the output has the SSH command" shows "ssh -p 22 me@10.0.0.5"

test_case "container: restart after the full update"
check setup "one restart" equals 1 "$(grep -c "^pct reboot 100$" "$runs/setup/calls")"
check setup "the wrap-up is the last step, and the total stays the same" equals "Step 4 of 5: Full-update
Step 5 of 5: Wrap-up" "$(grep -Eo "Step [4-9] of [0-9]: (Full|Wrap)[^.]*" "$runs/setup/output")"
check setup "in it: the clean-up, the restart, the to-do script, one end line" equals "Removed from container
pct reboot 100
restarted in
to-do-100.sh
'Wrap-up' finished in" "$(sed -n '/Step 5 of 5: Wrap-up/,/Stage 7 of 7: .* finished/p' "$runs/setup/output" |
    grep -Eo "Removed from container|pct reboot 100|restarted in|to-do-100\.sh|'Wrap-up' finished in")"
check setup "the note has the restart as done" has_note_row_like "^Steps done: .*, full-update, restart$"
check setup "the note still has the versions of the scripts" \
    has_note_row_like "^<a .*>auto-updates.sh</a>: @$(version_of auto-updates.sh)$"
check setup "nothing asks for another restart" not shows "to restart container"

test_case "container to-do script: made by the setup"
check setup "exit code 0" has_exit_code 0
check setup "only root can use the script" equals 0700 "$(file_mode "$todo_script")"
check setup "one plain line runs it" shows "^sh $todo_script$"
check setup "the state file has that line too" state_file_has "^sh $todo_script$"
check setup "the setup itself does not sign in" not called_like "tailscale up"
check setup "the setup itself asks for no password" not called_like "-- passwd"
# Only the start of each line, as the block is as wide as its title and the texts are long.
check setup "one block names the host, has the command, and then says what that does" equals "=== Run this on host 'proxmo

$(echo "sh $todo_script" | cut -c1-28)

It will:
  1. Sign you in to Tailscal
  2. Ask you for a new passw
============================" \
    "$(sed -n "/^=== Run this on host 'proxmox' to finish the setup ===$/,/^==*$/p" "$runs/setup/output" | cut -c1-28)"

test_case "container to-do script: another container"
make_todo_starter /dev/null
cp "$test_folder/flag.hostname" "$test_folder/real-hostname"
echo other > "$test_folder/flag.hostname"
run_script other-container to-do-100.sh
check other-container "exit code 1" has_exit_code 1
check other-container "an error with the other name" shows "ERROR.*now called 'other'"
check other-container "nothing runs in the container" not called_like "pct exec"
mv "$test_folder/real-hostname" "$test_folder/flag.hostname"

test_case "container to-do script: a sign-in that fails"
touch "$test_folder/flag.no-sign-in"
run_script failed-sign-in to-do-100.sh
check failed-sign-in "exit code 1" has_exit_code 1
check failed-sign-in "it goes on with the password" called "pct exec 100 -- passwd me"
check failed-sign-in "it says what is left" shows "^Still left: Tailscale sign-in$"
check failed-sign-in "it shows the command to run again" shows "^sh $todo_script$"
check failed-sign-in "the script is still there" test -f "$todo_script"
check failed-sign-in "never two empty lines" has_no_two_empty_lines "$runs/failed-sign-in/output"
check failed-sign-in "it starts with its name, like every script" shows "^Script     : to-do-100\.sh$"
check failed-sign-in "it has the version of the setup" shows "^Version    : $(version_of ubuntu-container.sh)$"
check failed-sign-in "it has a state file of its own" shows "^State file : $state_folder/to-do-100-.*\.log$"
check failed-sign-in "each item has a title" shows "^=== To do 1 of 2: Tailscale sign-in ===$"
check failed-sign-in "a command is shown before it runs" shows "\[RUN\] \[to-do-100\] pct exec 100 -- passwd me$"
check failed-sign-in "a line when it connects to the container" shows "Connecting to container '100' (.*"
check failed-sign-in "a line when it is back on the host" shows "Back on host 'proxmox'\.$"
check failed-sign-in "the last line says that it failed" shows "Failed after .*"

test_case "container to-do script: the rest, the second time"
rm "$test_folder/flag.no-sign-in"
run_script second-time to-do-100.sh
sign_in="pct exec 100 -- tailscale up"
check second-time "exit code 0" has_exit_code 0
check second-time "automatic updates of Tailscale after the sign-in" \
    called_before "$sign_in" "pct exec 100 -- tailscale set --auto-update=true"
check second-time "the routes of others after the sign-in" \
    called_before "$sign_in" "pct exec 100 -- tailscale set --accept-routes=true"
check second-time "the shared network after the sign-in" \
    called_before "$sign_in" "pct exec 100 -- tailscale set --advertise-routes=192.0.2.0/24"
check second-time "the exit node after the sign-in" \
    called_before "$sign_in" "pct exec 100 -- tailscale set --advertise-exit-node=true"
check second-time "no new password" not called "pct exec 100 -- passwd me"
check second-time "the address to approve the networks" shows "^https://login.tailscale.com/admin/machines$"
check second-time "the script is gone" test ! -e "$todo_script"
rm "$todo_starter"

#@ ubuntu-container
# The sign-in for the VS Code Tunnel is all that is left.
reset_system
use_proxmox
run_script tunnel-setup ubuntu-container.sh --defaults $required_options --vscode-tunnel
make_todo_starter /dev/null
cp -p "$todo_script" "$test_folder/tunnel-to-do"
session_folder=$test_folder/root/run/user/1000
as_user="pct exec 100 -- runuser -u me -- env HOME=/home/me XDG_RUNTIME_DIR=$session_folder"
as_user="$as_user DBUS_SESSION_BUS_ADDRESS=unix:path=$session_folder/bus VSCODE_CLI_USE_FILE_KEYCHAIN=1"
tunnel_sign_in="$as_user /home/me/.local/bin/code tunnel user login"
tunnel_start="$as_user /home/me/.local/bin/code tunnel service install --name $(cat "$test_folder/flag.hostname")"

test_case "container to-do script: a VS Code Tunnel that does not start"
touch "$test_folder/flag.no-tunnel"
run_script tunnel-failed to-do-100.sh
check tunnel-setup "the list has the tunnel" shows "Sign you in with GitHub or Microsoft for the VS Code Tunnel, and start it"
check tunnel-setup "the setup itself does not sign in" not called_like "code tunnel"
check tunnel-failed "exit code 1" has_exit_code 1
check tunnel-failed "as the user, the start comes after the sign-in" called_before "$tunnel_sign_in" "$tunnel_start"
check tunnel-failed "it says what is left" shows "^Still left: VS Code Tunnel sign-in$"

test_case "container to-do script: the VS Code Tunnel, the second time"
rm "$test_folder/flag.no-tunnel"
run_script tunnel-second-time to-do-100.sh
check tunnel-second-time "exit code 0" has_exit_code 0
check tunnel-second-time "no second sign-in" not called "$tunnel_sign_in"
check tunnel-second-time "the tunnel starts" called "$tunnel_start"
check tunnel-second-time "the script is gone" test ! -e "$todo_script"

test_case "container to-do script: the VS Code Tunnel already runs"
cp -p "$test_folder/tunnel-to-do" "$todo_script"
run_script tunnel-runs to-do-100.sh
check tunnel-runs "exit code 0" has_exit_code 0
check tunnel-runs "it says so" shows "The tunnel already runs\.$"
check tunnel-runs "it does not start again" not called "$tunnel_start"
rm "$todo_starter"

#@ ubuntu-container
# Two steps are skipped, and the restart after the update fails. Nothing is left for a to-do script.
reset_system
use_proxmox
touch "$test_folder/flag.restart-needed" "$test_folder/flag.no-restart" "$test_folder/flag.no-zone"
run_script failed-restart ubuntu-container.sh --defaults $required_options --skip firewall --skip shell-profile

test_case "container: a time zone that only the host knows"
check failed-restart "base-system does not get it" called_like "base-system.sh --defaults$"
check failed-restart "one line says so" shows_times 1 "WARN.*does not know the time zone 'Europe/London'"
check failed-restart "the note does not have it" has_note_row "Time zone: unchanged"

test_case "container stages"
check failed-restart "all stages and steps in order, with only the steps that run in the count" equals "1 of 7: Checks
2 of 7: Questions
There is nothing to ask in this run.
3 of 7: Create the container
1 of 5: Template
2 of 5: Container 100
3 of 5: Container start
4 of 5: Network
5 of 5: Curl install
4 of 7: System and user
1 of 2: Base-system
2 of 2: Create-user
5 of 7: Network and security
1 of 2: Harden-ssh
2 of 2: Fail2ban
6 of 7: Tools
This stage has nothing to run.
7 of 7: Finish
1 of 5: Login-messages
2 of 5: Quiet-messages
3 of 5: Auto-updates
4 of 5: Full-update
5 of 5: Wrap-up" "$(sed -En "
    s/^=== Stage (.*) ===   Total time: $time_spent$/\1/p
    s/.*Step ([0-9] of [0-9]: [^.]*)\. Total time: $time_spent\.$/\1/p
    s/.*(This stage has nothing to run\.|There is nothing to ask in this run\.)$/\1/p" "$runs/failed-restart/output")"
check failed-restart "an end line for the 6 stages that ran something" equals 6 \
    "$(grep -Ec "Stage [1-7] of 7: .* \($time_spent\) finished\. Total time: $time_spent\.$" "$runs/failed-restart/output")"
check failed-restart "a table with 7 times and the total, right before the ready block" equals 8 \
    "$(grep -B12 "is ready at" "$runs/failed-restart/output" | grep -Ec "^  ([1-7] [A-Z][a-z ]*|Total) +$time_spent$")"

test_case "container: a restart that fails"
check failed-restart "exit code 0" has_exit_code 0
check failed-restart "a warning" shows_times 1 "WARN.*restart of container '100' did not work"
check failed-restart "the end line of the wrap-up says it too" \
    shows_times 1 "INFO.*'Wrap-up' finished in '[0-9ms ]*', but without the restart\.$"
check failed-restart "the note does not have the restart as done" has_note_row_like "^Steps done: .*, full-update$"
check failed-restart "the container is ready all the same" shows_times 1 "is ready at '10.0.0.5'"
check failed-restart "a block for the restart" shows_times 1 "^=== Run this on host 'proxmox' to restart container '100' ===$"
check failed-restart "the block has the command" shows_times 1 "^pct reboot 100$"
check failed-restart "no to-do script" test ! -e "$todo_script"

#@ ubuntu-container
# On a terminal with color. The setup leaves a password to choose, which passwd must read from the terminal.
reset_system
use_proxmox
use_slow_firewall_step
NO_COLOR= answer_script colored ubuntu-container.sh '' --defaults $required_options --no-passwordless-sudo

test_case "container status line, after a good run"
check colored "exit code 0" has_exit_code 0
check_status_line colored

test_case "color: Proxmox and the steps in the container"
status_bars=$(tr '\033' '\n' < "$runs/colored/output.raw" | grep '^\[1;97;44m')
check colored "the status line is a colored bar over 99 of the 100 columns" \
    equals "" "$(echo "$status_bars" | grep -Ev "^.{9} Stage .{92}$")"
check colored "a level has its color" shows "$escape\[34m\[INFO\]$escape\[0m \[ubuntu-container\]"
check colored "the steps are told that there is color" called_like "FEBKOSQ8_COLOR=1 sh -c"

test_case "color: action blocks and the to-do script"
check colored "the title of the block is yellow and bold" \
    shows "^$escape\[1m$escape\[33m=== Run this on host .proxmox. to finish the setup ===$escape\[0m$"
check colored "the command is cyan and bold from the first column" shows "^$escape\[1m$escape\[36msh $todo_script$escape\[0m$"
check colored "the state file has the block" state_file_has "^=== Run this on host "
make_todo_starter /dev/tty
rm -f "$test_folder/flag.on-terminal"
NO_COLOR= answer_script to-do to-do-100.sh ''
rm "$todo_starter"
check to-do "exit code 0" has_exit_code 0
check to-do "the title of the last block is green and bold" shows "^$escape\[1m$escape\[32m=== All is done for container .100. ==="
check to-do "passwd gets the terminal itself" file_has "$test_folder/flag.on-terminal" "^passwd me$"
check to-do "the state file has the block" state_file_has "^=== Do this now: choose a password for .me. ===$"
check to-do "the state file has no codes" not state_file_has "$escape"

#@ ubuntu-container
# The Firewall step fails: on a terminal without color, and then without a terminal.
reset_system
use_proxmox
use_slow_firewall_step
touch "$test_folder/flag.fail.firewall.sh"
start_time=$(date +%s)
answer_script on-terminal ubuntu-container.sh '' --defaults $required_options

test_case "container status line, after a failed step"
check on-terminal "exit code 1" has_exit_code 1
check_status_line on-terminal

test_case "color: none with NO_COLOR"
check on-terminal "no color on the screen" not shows "$escape\[[0-9]*m"
check on-terminal "the steps are not told about color" not called_like FEBKOSQ8_COLOR

test_case "container failed step: no state file in the container"
search_time=$(sed -n "s/.* find .*\/febkosq8-utils-scripts -name firewall-\*_UTC.log -newermt @\([0-9]*\)$/\1/p" \
    "$runs/on-terminal/calls")
check on-terminal "only a state file of this run counts" test "${search_time:-0}" -ge "$start_time"
check on-terminal "the error says that there is none" shows "It left no state file in the container\."

# Errors and debug lines take other ways to the state file. They must not overtake the command before an error, or the empty line after
# it. So the copies of these are slow here.
rm "$test_folder/bin/sleep" "$test_folder/bin/pct" "$test_folder/bin/pct.fake" "$test_folder/flag.versions"
slow_state_copy_from firewall.sh
touch "$test_folder/flag.step-state-file" "$test_folder/flag.no-version.harden-ssh.sh"
run_script slow-copy ubuntu-container.sh --defaults $required_options

test_case "container: an error stays behind the lines before it"
error_order='
    /\[RUN\].*firewall\.sh/ { command = NR }
    error && NR == error + 1 { empty_after = ($0 == "") }
    /\[ERROR\].*Firewall. failed/ { error = NR; command_first = command }
    END { exit !(command_first && empty_after) }'
check slow-copy "exit code 1" has_exit_code 1
check slow-copy "the copies were slow" test -s "$test_folder/slow-lines"
check slow-copy "on the screen: the command, its error, an empty line" awk "$error_order" "$runs/slow-copy/output"
check slow-copy "in the state file: the command, its error, an empty line" awk "$error_order" "$runs/slow-copy/state_file"

test_case "container failed step stops, named in the note"
check slow-copy "the output shows how to remove the container" shows "^pct destroy 100 --force$"
check slow-copy "fail2ban does not run" not called_like fail2ban.sh
check slow-copy "the error names the state file of the step" \
    shows "Its state file in the container is '.*/firewall-25-Dec-2026_12-00-00_UTC\.log'\."
check slow-copy "the last line has the stage and the step" equals \
    "exit code '1', in stage 5 of 7 (Network and security), step 2 of 3: Firewall." \
    "$(tail -1 "$runs/slow-copy/output" | sed "s/.*, exit/exit/")"
check slow-copy "the title of the note is the host name" file_has "$runs/slow-copy/note" \
    "^<h4><i class=\"fa fa-cube\"></i> $(cat "$test_folder/flag.hostname")</h4>$"
check slow-copy "the note says where it stopped" file_has "$runs/slow-copy/note" "critical\"></i> Setup stopped at Firewall</p>"
check slow-copy "the note says that SSH may not work yet" has_note_row_like "^SSH: .*(may not work yet)$"
check slow-copy "the note has the 3 steps done" has_note_row "Steps done: base-system, create-user, harden-ssh"
check slow-copy "the note has no skipped steps" has_note_row "Steps skipped: &lt;none&gt;"
check slow-copy "the note has the versions of the 4 scripts that started, or unknown" equals \
    "base-system.sh: @$(version_of base-system.sh)
create-user.sh: @$(version_of create-user.sh)
harden-ssh.sh: unknown
firewall.sh: @$(version_of firewall.sh)" "$(note_rows slow-copy | sed -nE 's/^<a [^>]*>([a-z-]+\.sh)<\/a>: /\1: /p')"

#@ ubuntu-container
# Proxmox makes no container here, so the run ends right after the summary.
reset_system
use_proxmox
touch "$test_folder/flag.no-create"
test_run_answer in_progress null > "$test_folder/flag.newest-test-run"
run_script no-container ubuntu-container.sh --defaults $required_options

test_case "note: none when Proxmox made no container"
check no-container "exit code 1" has_exit_code 1
check no-container "making the container is tried" called_like "pct create"
check no-container "no note is written" not called_like "description"

test_case "container: newest test run still running or not known"
check no-container "running: a warning, and the setup goes on" \
    shows "\[WARN\].*still running for the newest commit on main, 'abc1234'\.$"
check no-container "running: a row in the summary" shows "^  Script tests  *still running for commit 'abc1234'$"

# What an answer counts as only needs the function that reads it. $tests_shown is the text of the row in the summary.
test_run_answer completed '"failure"' '\u001b[31mbad' > "$test_folder/flag.newest-test-run"
run_function odd-commit ubuntu-container.sh 'verbose=1; tests_check; echo "row: $tests_shown"'
check odd-commit "a commit that is no commit: an info line" shows "\[INFO\].*It is not known if"
check odd-commit "a commit that is no commit: the row says not known" shows "^row: not known$"
check odd-commit "text from outside is not shown" not shows "31mbad"

rm "$test_folder/flag.newest-test-run"
printf 403 > "$test_folder/flag.newest-test-run-status"
run_function no-answer ubuntu-container.sh 'tests_check; echo "row: $tests_shown"'
check no-answer "no answer: an info line" shows "\[INFO\].*It is not known if"
check no-answer "no answer: the row says not known" shows "^row: not known$"

#@ ubuntu-container
# With --ignore-failed-tests the setup goes on: see the note with everything on.
reset_system
use_proxmox
test_case "container: newest test run failed"
test_run_answer completed '"failure"' > "$test_folder/flag.newest-test-run"
failed_tests="\[WARN\].*The tests failed for the newest commit on main, 'abc1234'\. \
Details: https://github.com/febkosq8/utils-scripts/actions/runs/123$"
run_script no-questions ubuntu-container.sh --defaults $required_options
check no-questions "without questions: exit code 1" has_exit_code 1
check no-questions "without questions: the error names the option" shows "\[ERROR\].*add --ignore-failed-tests\.$"
check no-questions "without questions: no container is made" not called_like "pct create"

answer_script enter ubuntu-container.sh '' $required_options
check enter "Enter is a no: exit code 1" has_exit_code 1
check enter "Enter is a no: a warning with the web address of the test run" shows "$failed_tests"
check enter "Enter is a no: the last line says that nothing was created" \
    shows "\[WARN\] \[core\] You stopped this after .*Nothing was created\.$"
check enter "Enter is a no: that is not an error" not shows ERROR
check enter "Enter is a no: stage 2 does not start" not shows "Stage 2"
check enter "Enter is a no: no container is made" not called_like "pct create"

test_run_answer completed '"cancelled"' > "$test_folder/flag.newest-test-run"
answer_function yes ubuntu-container.sh y 'ignore_tests=0; tests_check; echo "The setup goes on."'
check yes "cancelled tests: the question" \
    shows "Continue anyway, although the tests were cancelled for commit 'abc1234'? (y/N): "
check yes "yes goes on" shows "^The setup goes on\.$"

#@ ubuntu-container
# Every step and extra, with most options, and tests that failed. There is no key file, as the long test paths would count.
reset_system
use_proxmox
echo "$public_key" > "$test_folder/github"
echo "$public_key" > "$test_folder/web"
test_run_answer completed '"failure"' > "$test_folder/flag.newest-test-run"
all_options="--defaults --user me --ignore-failed-tests --dns 1.1.1.1
    --github-user octocat --add-github-user-public-ssh-keys --add-febkosq8-public-ssh-keys
    --ssh-max-login-tries 5 --ssh-allow-x11-forwarding
    --firewall-allow-ports 80,51820/udp --firewall-interface eth0 --firewall-forward-tailscale
    --fail2ban-never-ban 10.0.0.0/8 --fail2ban-never-ban fd00::1 --fail2ban-ban-after-failed-logins 5 --fail2ban-ban-duration 7d
    --tailscale --tailscale-routes 192.0.2.0/24 --tailscale-exit-node --tailscale-accept-routes
    --auto-updates-reboot-at 04:30 --docker --docker-without-sudo --pnpm --pm2 --node-version lts/* --cloudflared --zsh
    --vscode-tunnel --git-name A --git-email a@b.c --git-use-github-ssh"
set -f
run_script everything ubuntu-container.sh $all_options --add-url-public-ssh-keys https://keys.example/k
set +f

test_case "container options for the steps: passed on and shown"
check everything "exit code 0" has_exit_code 0
check everything "pct create gets the DNS server" called_like "pct create .* --nameserver 1.1.1.1"
check everything "harden-ssh gets its options" \
    called_like "harden-ssh.sh --defaults --ssh-port 22 --user me --ssh-max-login-tries 5 --ssh-allow-x11-forwarding$"
check everything "tailscale gets its options" called_like "tailscale.sh --defaults --tailscale-routes 192.0.2.0/24 \
--tailscale-exit-node --tailscale-accept-routes --tailscale-sign-in-later$"
check everything "firewall gets its options" called_like \
    "firewall.sh --defaults --firewall-allow-ports 80,51820/udp --firewall-interface eth0 --firewall-forward-tailscale$"
check everything "fail2ban gets its options" called_like "fail2ban.sh --defaults --fail2ban-ban-after-failed-logins 5 \
--fail2ban-ban-duration 7d --fail2ban-never-ban 10.0.0.0/8 --fail2ban-never-ban fd00::1$"
check everything "auto-updates gets its options" called_like "auto-updates.sh --defaults --auto-updates-reboot-at 04:30$"
check everything "docker gets its options" called_like "docker.sh --defaults --user me$"
check everything "node gets its options" called_like "node.sh --defaults --node-version lts/[*] --pnpm --pm2$"
check everything "git gets its options" called_like "git.sh --defaults --git-name A --git-email a@b.c --git-use-github-ssh$"
for setting in 'DNS server:1.1.1.1' 'Extra ports:80, 51820/udp' 'Never banned:10.0.0.0/8, fd00::1' 'Login tries:5' \
    'Update restart:at 04:30, only when an update needs it' 'X11 forwarding:yes' 'SSH allowed on:eth0' \
    'Main network:open to Tailscale devices' 'Ban after:5 failed logins' 'Ban time:7d' 'Shared networks:192.0.2.0/24' \
    'Docker no sudo:me' 'Node.js version:lts/*' 'GitHub over SSH:yes'; do
    setting_name=${setting%%:*}
    setting_value=${setting#*:}
    check everything "the note has '$setting_name'" has_note_row "$setting_name: $setting_value"
    check everything "the summary has '$setting_name'" \
        grep -qxF "$(printf '  %-16s %s' "$setting_name" "$setting_value")" "$runs/everything/output"
done
note_options everything > "$runs/everything/note-options"
for option in --dns --firewall-allow-ports --firewall-interface --firewall-forward-tailscale --fail2ban-never-ban \
    --fail2ban-ban-after-failed-logins --fail2ban-ban-duration --ssh-max-login-tries --ssh-allow-x11-forwarding --tailscale-routes \
    --auto-updates-reboot-at --docker-without-sudo --node-version --vscode-tunnel --git-use-github-ssh; do
    check everything "the command in the note has $option" grep -qxF -e "<$option>" "$runs/everything/note-options"
done

test_case "container: newest test run failed, and --ignore-failed-tests"
check everything "a warning with the web address of the test run" shows "\[WARN\].*The tests failed for the newest commit on main, \
'abc1234'\. Details: https://github.com/febkosq8/utils-scripts/actions/runs/123$"
check everything "a row in the summary" shows "^  Script tests  *failed for commit 'abc1234'$"
check everything "the container is made" called_like "pct create"
check everything "the note does not have the option" not file_has "$runs/everything/note" ignore-failed

# A very long address leaves no room for the links.
set -f
run_script long-address ubuntu-container.sh $all_options \
    --add-url-public-ssh-keys "https://keys.example/$(printf '%0600d' 0)"
set +f
test_case "note: fits with everything on"
linked_script='/blob/main/scripts/setup/[a-z0-9-]*\.sh">[a-z0-9-]*\.sh</a></td><td>@[0-9.]*</td>'
check everything "at most the 8192 characters of Proxmox" note_fits
check everything "a link for each of the 16 scripts" equals 16 "$(grep -c "$linked_script" "$runs/everything/note")"
check long-address "a long address: exit code 0" has_exit_code 0
check long-address "a long address: at most 8192 characters too" note_fits
check long-address "a long address: no links" not file_has "$runs/long-address/note" "$linked_script"
check long-address "a long address: the scripts are there without a link" \
    file_has "$runs/long-address/note" "<td>ubuntu-container.sh @$(version_of ubuntu-container.sh)</td>"

#@ ubuntu-container
# Names with odd characters, and both login flags.
reset_system
use_proxmox
mkdir "$test_folder/key folder"
key_file="$test_folder/key folder/it's.pub"
# As a program on Windows saves it: a byte order mark, and a carriage return at the end.
printf '\357\273\277%s\r\n' "$(cat "$test_folder/hostkey.pub")" > "$key_file"
run_script odd-names ubuntu-container.sh --defaults --user me --add-file-public-ssh-keys "$key_file" \
    --git-name "O'Neil \`B\` \$X 5%41" --git-email a@b.c --docker --pm2 --skip fail2ban --ssh-port 2222 --passwordless-sudo \
    --ssh-allow-root-login --ssh-allow-password-login --auto-updates-reboot-after 30 --state-dir "$test_folder/state <&s"

test_case "note: script, result and details"
title="<h4><i class=\"fa fa-cube\"></i> $(cat "$test_folder/flag.hostname")</h4>"
first_note=$runs/odd-names/note-first
last_note=$runs/odd-names/note
check odd-names "exit code 0" has_exit_code 0
check odd-names "the first note has the host name as the title" file_has "$first_note" "^$title$"
check odd-names "the first note says that the setup is running" file_has "$first_note" "warning\"></i> Setup is running</p>"
check odd-names "the first note has no SSH command yet" file_has "$first_note" "<td>not ready yet</td>"
check odd-names "the first note does not say how long it took" not file_has "$first_note" "Setup took"
check odd-names "the last note has the host name as the title" file_has "$last_note" "^$title$"
check odd-names "the last note has no status" not file_has "$last_note" "Setup is \|Setup stopped "
check odd-names "the last note has no line about a fixed address" not file_has "$last_note" "fixed address"
check odd-names "the last note links the script, with its version" file_has "$last_note" \
    "<a href=\"https://github.com/febkosq8/utils-scripts\">ubuntu-container.sh</a> $(version_of ubuntu-container.sh)</div>$"
check odd-names "the last note has no key" not file_has "$last_note" AAAA

# Usage: script_link PATH. PATH is the one below scripts/setup.
script_link() {
    echo "<a href=\"https://github.com/febkosq8/utils-scripts/blob/main/scripts/setup/$1\">${1##*/}</a>"
}
wanted_metadata=$(
    echo "Main script: $(script_link proxmox/ubuntu-container.sh) @$(version_of ubuntu-container.sh)"
    echo "Run started: TIME"
    echo "Setup took: TIME"
    for script in base-system create-user latest-git git harden-ssh firewall shell-profile docker node login-messages quiet-messages \
        auto-updates; do
        echo "$(script_link $script.sh): @$(version_of $script.sh)"
    done
    printf 'Shared files: %s @%s, %s @%s, %s @%s, %s @%s\n' $(
        for shared_file in common questions keys gpg; do
            script_link shared/$shared_file.sh | sed 's/<a href/<a_href/'
            version_of shared/$shared_file.sh
        done
    ) | sed 's/<a_href/<a href/g'
)
check odd-names "the version of each script that ran, and of the shared files" equals "$wanted_metadata" "$(
    note_rows odd-names | sed -n '/^Main script:/,/^Shared files:/p' |
        sed -E "s/^Run started: $time_pattern$/Run started: TIME/; s/^Setup took: $time_spent$/Setup took: TIME/"
)"
check odd-names "the system and the user" has_note_row "System: Ubuntu 24.04, user me"
check odd-names "the SSH command" has_note_row "SSH: <code>ssh -p 2222 me@10.0.0.5</code> (from DHCP, can change)"
check odd-names "the skipped step" has_note_row "Steps skipped: fail2ban"
check odd-names "the extras" has_note_row "Extras: git, zsh, docker, node, pnpm, pm2"
check odd-names "the steps done" has_note_row "Steps done: base-system, create-user, latest-git, git, harden-ssh, firewall, \
shell-profile, docker, node, login-messages, quiet-messages, auto-updates, full-update"
check odd-names "not privileged" has_note_row "Privileged: no"
check odd-names "sudo without a password" has_note_row "Sudo: no password needed"
check odd-names "the command for a shell" has_note_row_like "pct enter 100"
check odd-names "the state file on the host" \
    has_note_row_like "^On the host: <samp>$test_folder/state &lt;&amp;s/ubuntu-container-"
check odd-names "the state files in the container" has_note_row_like "^In the container: .*<br><samp>/home/me/.local/state/"
check odd-names "no temporary sudo rule" not called_like NOPASSWD

test_case "note: command has every option, no ID, no random host name"
check odd-names "exactly the options of this run" equals "<--defaults>
<--user> <me>
<--ubuntu> <24.04>
<--template-storage> <local>
<--storage> <local-lvm>
<--disk> <15>
<--cores> <2>
<--memory> <2048>
<--swap> <1024>
<--bridge> <vmbr0>
<--ip> <dhcp>
<--start-on-boot>
<--add-file-public-ssh-keys> <$key_file>
<--passwordless-sudo>
<--timezone> <Europe/London>
<--ssh-port> <2222>
<--ssh-allow-root-login>
<--ssh-allow-password-login>
<--skip> <fail2ban>
<--auto-updates-reboot-after> <30>
<--docker>
<--docker-without-sudo>
<--node>
<--pnpm>
<--pm2>
<--zsh>
<--git>
<--git-name> <O'Neil \`B\` \$X 5%41>
<--git-email> <a@b.c>
<--no-git-use-github-ssh>
<--state-dir> <$test_folder/state <&s>" \
    "$(note_options odd-names | awk 'NR > 1 { printf "%s", (/^<--/ ? "\n" : " ") } { printf "%s", $0 }')"
check odd-names "without the option, the container gets no MAC address from the script" not called_like "hwaddr="
check odd-names "without the option, the summary says that Proxmox makes the MAC address" shows "^  MAC address  *Proxmox makes one$"

test_case "container: a key file from Windows"
check odd-names "the container gets the clean key" cmp "$test_folder/hostkey.pub" "$test_folder/container-keys"

test_case "container login flags: passed on and shown"
check odd-names "harden-ssh gets both flags" \
    called_like "harden-ssh.sh --defaults --ssh-port 2222 --user me --ssh-allow-root-login --ssh-allow-password-login --state-dir "
check odd-names "the note has the root login" has_note_row "Root login: with a key or a password"
check odd-names "the note has the password login" has_note_row "Password login: yes"
check odd-names "the to-do list has a password for me" \
    shows "^  1\. Ask you for a new password for .me.\. It is needed for .password logins.$"
check odd-names "the to-do list has a password for root" shows "^  2\. Ask you for a new password for root\. "

test_case "container restart options: the minutes are passed on and shown"
minutes_text="30 minutes after the update, only when an update needs it"
check odd-names "auto-updates gets the minutes" \
    called_like "auto-updates.sh --defaults --auto-updates-reboot-after 30 --state-dir "
check odd-names "the note has the minutes" has_note_row "Update restart: $minutes_text"
check odd-names "the summary has the minutes" shows "Update restart  *$minutes_text$"

#@ ubuntu-container
# What cannot work is refused before anything is made. One full run for each way to refuse, and the functions for the rest.
reset_system
use_proxmox
test_case "container options: refused when they cannot work"
# Usage: check_refused RUN "ERROR" OPTION...
check_refused() {
    run_script "$1" ubuntu-container.sh --defaults $required_options "${@:3}"
    check "$1" "${*:3}: exit code 1" has_exit_code 1
    check "$1" "${*:3}: an error" shows "ERROR.*$2"
    check "$1" "${*:3}: no container is made" not called_like "pct create"
}
check_refused without-docker "--docker-without-sudo needs Docker" --docker-without-sudo
check_refused bad-dns-server "Not a valid DNS server: 'abc'" --dns abc
check_refused group-mac-address "MAC address '03:00:00:00:00:10' is for a group of devices" --mac-address 03:00:00:00:00:10
check_refused time-and-minutes "cannot be used together" --auto-updates-reboot-at 04:30 --auto-updates-reboot-after 30
check_refused minutes-and-none "cannot be used together" --auto-updates-reboot-after 30 --auto-updates-no-reboot
check_refused time-and-none "cannot be used together" --auto-updates-reboot-at 04:30 --auto-updates-no-reboot

# Every setting of an option is empty, but for the ones that a line sets.
run_function without-script ubuntu-container.sh '
    picks_offered= skip= git=0 tailscale=0 docker=0 node=0 cloudflared=0 vscode_tunnel=0 zsh= docker_no_sudo= github_ssh=
    node_version= ssh_port= allow_root= allow_password= max_tries= block_forwarding= allow_x11= open_ports= interfaces= forward=
    never_ban= ban_after= ban_time= routes= exit_node= accept_routes= reboot_at= reboot_after= no_reboot=
    (node_version=24; check_picks "")
    (github_ssh=1; check_picks "")
    (routes=192.0.2.0/24; check_picks "")
    (open_ports=80 skip=firewall; check_picks "")
    (never_ban=1.2.3.4 skip=fail2ban; check_picks "")
    (reboot_at=04:30 skip=auto-updates; check_picks "")
    (allow_password=1 skip=harden-ssh; check_picks "")
    (ssh_port=2222 skip=harden-ssh; check_picks "")'
check without-script "a Node.js version without Node.js" shows "^--node-version needs Node.js\. The option is --node\.$"
check without-script "GitHub over SSH without Git" shows "^--git-use-github-ssh needs Git\. The option is --git\.$"
check without-script "routes without Tailscale" shows "^--tailscale-routes needs Tailscale\. The option is --tailscale\.$"
check without-script "ports without the firewall" shows "^--firewall-allow-ports needs the firewall step\.$"
check without-script "addresses without Fail2Ban" shows "^--fail2ban-never-ban needs the fail2ban step\.$"
check without-script "a time without automatic updates" shows "^--auto-updates-reboot-at needs the auto-updates step\.$"
check without-script "password logins without harden-ssh" shows "^--ssh-allow-password-login needs the harden-ssh step\.$"
check without-script "an SSH port without harden-ssh" shows "^--ssh-port needs the harden-ssh step\.$"

run_function bad-values ubuntu-container.sh '
    (check_ports 80,0)
    (check_addresses abc)
    (check_time 25:00)
    (check_minutes 0)
    (check_version abc)
    (check_interfaces tailscale0)
    (check_new_user sudo)
    (host_timezone=Etc/Host; check_timezone Etc/Host; check_timezone Etc/Other)
    skip= key_file= github= url= add_febkosq8_ssh_keys=1 allow_root=1
    (check_sources "")'
check bad-values "a port that is 0" shows "^Not a port: '0'"
check bad-values "an address that is a word" shows "^Not an address or range: 'abc'"
check bad-values "a time after midnight" shows "^Not a time: '25:00'"
check bad-values "no minutes" shows "^Not a number of minutes: '0'"
check bad-values "a Node.js version that is a word" shows "^Not a Node.js version: 'abc'"
check bad-values "a firewall that closes SSH on the main network" shows "^SSH must stay open on the main network"
check bad-values "a user name of the system" shows "^The system itself uses the name 'sudo'"
check bad-values "a time zone that is not in the list" shows "Etc/Other"
check bad-values "the zone of the host is fine without being in the list" not shows "Etc/Host"
check bad-values "root logins when root gets no key" shows "^With --ssh-allow-root-login, root needs an SSH key"

test_case "container MAC address: refused values"
run_function mac-values ubuntu-container.sh '
    for mac_address in 02:00:00:00:00 02:00:00:00:00:0g 020000000010 00-00-00-00-00-00 0b:00:00:00:00:10 0a-00-00-00-00-1f; do
        echo "$mac_address: $(check_mac_address "$mac_address")"
    done
    echo "stored: $(mac_form 0a-00-00-00-00-1f)"'
check mac-values "five pairs" shows "^02:00:00:00:00: Not a MAC address: '02:00:00:00:00'\. Use six pairs"
check mac-values "a letter after F" shows "^02:00:00:00:00:0g: Not a MAC address: "
check mac-values "nothing between the pairs" shows "^020000000010: Not a MAC address: "
check mac-values "only zeros" shows "^00-00-00-00-00-00: .* has only zeros"
check mac-values "one for a group of devices" shows "^0b:00:00:00:00:10: .* is for a group of devices"
check mac-values "small letters with hyphens are fine" shows "^0a-00-00-00-00-1f: $"
check mac-values "that one becomes the form of Proxmox" shows "^stored: 0A:00:00:00:00:1F$"

test_case "container MAC address: one that another guest has"
guest_folder=$test_folder/root/etc/pve
mkdir -p "$guest_folder/lxc" "$guest_folder/nodes/other-host/qemu-server"
cat > "$guest_folder/lxc/105.conf" <<'EOF'
hostname: web
net0: name=eth0,bridge=vmbr0,hwaddr=02:00:00:00:00:21,ip=dhcp
[snapshot]
net0: name=eth0,bridge=vmbr0,hwaddr=02:00:00:00:00:22,ip=dhcp
EOF
cat > "$guest_folder/nodes/other-host/qemu-server/206.conf" <<'EOF'
net1: e1000=02:00:00:00:00:2A,bridge=vmbr0
EOF
check_refused used-mac-address "MAC address '02:00:00:00:00:21' is already used by container '105' ('web')\." \
    --mac-address 02:00:00:00:00:21
run_function used-by ubuntu-container.sh '
    for mac_address in 02:00:00:00:00:22 02-00-00-00-00-2a; do
        echo "$mac_address: $(check_mac_address "$mac_address")"
    done'
check used-by "one that is only in a snapshot is free" shows "^02:00:00:00:00:22: $"
check used-by "a VM on another host of the cluster counts, also with small letters and hyphens" \
    shows "^02-00-00-00-00-2a: .*'02:00:00:00:00:2A' is already used by VM '206' on host 'other-host'\."
