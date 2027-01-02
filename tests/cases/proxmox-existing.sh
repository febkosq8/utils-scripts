#!/bin/bash
# Test cases: the Proxmox container script with the ID of a container that is there already. Run them with
# tests/run.sh --file proxmox-existing, or all of the area with tests/run.sh --step proxmox.
#
# See the section Tests in AGENTS.md for how to write a case, and tests/lib/checks.sh for an example. A block starts with a "#@ name" line
# that names the scripts it covers. It has a shell and a fake system of its own, so it uses nothing from another block.
# What is above the first block is loaded before each of them.

# Container 104 is here, 105 is a VM, and 106 is a container on another node. The commands for container 104 really run, on this fake
# system, and a stand-in for setup-machine.sh asks one question on the terminal.
use_existing_container() {
    local guests=$test_folder/root/etc/pve
    use_proxmox
    mkdir -p "$guests"/{lxc,qemu-server} "$guests"/nodes/other/lxc
    printf 'hostname: web\nostype: debian\n[old]\nhostname: old\n' > "$guests/lxc/104.conf"
    echo 'name: desktop' > "$guests/qemu-server/105.conf"
    echo 'hostname: far' > "$guests/nodes/other/lxc/106.conf"
    echo running > "$test_folder/flag.container-state"
    fake pct '
        echo "pct $*" >> "$TEST_FOLDER/calls"
        case $1 in
            status) echo "status: $(cat "$TEST_FOLDER/flag.container-state")" ;;
            start) echo running > "$TEST_FOLDER/flag.container-state" ;;
            exec) shift 3; exec "$@" ;;
        esac'
    fake pvesm 'echo "pvesm $*" >> "$TEST_FOLDER/calls"; . "$STORE/bin-proxmox/pvesm.fake"'
    fake curl '
        case "$*" in
            *"/releases/latest/download/setup-machine.sh -o "*) cat "$TEST_FOLDER/flag.setup-machine" > "${@: -1}" ;;
            *) . "$STORE/bin/curl.fake" ;;
        esac'
    cat > "$test_folder/flag.setup-machine" <<'EOF'
echo "setup-machine.sh $*" >> "$TEST_FOLDER/calls"
if [ -t 0 ] && [ -t 1 ]; then
    printf 'Question from inside: '
    read -r reply
    echo "Reply inside: $reply"
fi
exit "$(cat "$TEST_FOLDER/flag.setup-exit-code" 2>/dev/null || echo 0)"
EOF
}

# ---- What a check can look at. All of these are about the run of the check ----

# The only pct commands of the run look at the container or run something in it, and nothing offers to remove it.
container_is_left_alone() {
    not grep -Ev '^pct (status|exec) 104( |$)' <(grep '^pct ' "$run_folder/calls") && not shows "pct destroy"
}

# The same, but it was started, once.
container_is_only_started() {
    equals "pct start 104" "$(grep '^pct ' "$run_folder/calls" | grep -Ev '^pct (status|exec) 104( |$)')" && not shows "pct destroy"
}

#@ proxmox-container
reset_system
use_existing_container
existing_question="==> Container '104' ('web') already exists\. Set it up again? (y/N): "

test_case "existing container: found by the ID question"
answer_script typed-id proxmox-container.sh '105|106|104|n|104|y|hello' --user me --verbose
check typed-id "exit code 0" has_exit_code 0
check typed-id "a VM is refused, and the error says what to do" \
    shows "ERROR.*ID '105' is the VM 'desktop'.*inside it: https://.*/releases/latest/download/setup-machine\.sh$"
check typed-id "a container on another node is refused, and the error names the node" \
    shows "ERROR.*Container '106' ('far') is on the node 'other'\."
check typed-id "the question names the container, and a no asks for the ID again" shows_times 2 "$existing_question"
check typed-id "the script inside gets the user and --verbose" called "setup-machine.sh --user me --verbose"
check typed-id "the script inside can ask on the terminal" shows "^Reply inside: hello$"
check typed-id "the command is shown" shows "\[RUN\].*In container '104', as 'root': curl .*/setup-machine\.sh .* --user me --verbose$"
check typed-id "it says where the state files are, and how to read the newest one from the host" \
    shows "State files of the setup, inside the container: /.*run on host 'proxmox': pct exec 104 -- sh -c .*/\*_UTC-setup-machine\.log"
check typed-id "no question about a new container" not shows "==> Host name"
check typed-id "the container is left alone" container_is_left_alone
check typed-id "no note and no to-do script" test ! -e "$test_folder/note" -a ! -e "$state_folder/to-do-104.sh"

test_case "existing container: --id, and a no"
answer_script said-no proxmox-container.sh 'n' --id 104
check said-no "exit code 1" has_exit_code 1
check said-no "it says so" shows "WARN.*You stopped this .* Nothing was changed\.$"
check said-no "no look at templates and storages" not called_like "^pveam\|^pvesm"
check said-no "nothing runs in the container" not called_like "^pct exec"
check said-no "the container is left alone" container_is_left_alone

test_case "existing container: Ctrl-C at the question and in the script inside"
answer_script stopped-early proxmox-container.sh $'\x03' --id 104
answer_script stopped-inside proxmox-container.sh $'y|\x03' --id 104
check stopped-early "exit code 130 at the question" has_exit_code 130
check stopped-early "it says that nothing was changed" shows "Ctrl-C.* Nothing was changed\.$"
check stopped-early "the container is left alone after the question" container_is_left_alone
check stopped-inside "exit code 130 in the script inside" has_exit_code 130
check stopped-inside "the script inside was running" called_like "^setup-machine\.sh"
check stopped-inside "the container is left alone after the script inside" container_is_left_alone
check stopped-inside "the terminal has its old settings" shows "^TTY SAME"

#@ proxmox-container
reset_system
use_existing_container
mkdir -p "$state_folder"
echo old > "$state_folder/to-do-104.sh"

test_case "existing container: --setup-again without questions"
echo 3 > "$test_folder/flag.setup-exit-code"
run_script no-questions proxmox-container.sh --defaults --setup-again --id 104 --user me --no-system-update --no-state-file
run_script failed-inside proxmox-container.sh --defaults --setup-again --id 104 --user me
check failed-inside "a failed setup: it also says where the state files are" shows_times 1 "State files of the setup, inside the container"
check no-questions "without state files it does not" not shows "State files of the setup"
check no-questions "the exit code of the script inside" has_exit_code 3
check no-questions "the error names the container and the code" shows "ERROR.*container '104' ('web') ended with exit code '3'"
check no-questions "the script inside gets all that is passed on" \
    called "setup-machine.sh --user me --no-system-update --defaults --no-state-file"
check no-questions "no look at templates and storages" not called_like "^pveam\|^pvesm"
check no-questions "one line about the old to-do script" shows_times 1 "to-do-104\.sh' belongs to the first setup"
check no-questions "the old to-do script stays" file_has "$state_folder/to-do-104.sh" "^old$"
check no-questions "the container is left alone" container_is_left_alone

test_case "existing container: options that do not fit"
run_script new-only proxmox-container.sh --defaults --setup-again --id 104 --hostname a --docker --skip firewall --skip fail2ban
run_script no-flag proxmox-container.sh --defaults --id 104
run_script free-id proxmox-container.sh --defaults --setup-again --id 100
run_script no-id proxmox-container.sh --defaults --setup-again
check new-only "exit code 1 with options for a new container" has_exit_code 1
check new-only "the error names each of them once" shows "ERROR.*only for a new container: --hostname, --docker, --skip\. "
check no-flag "exit code 1 without --setup-again" has_exit_code 1
check no-flag "the error names the option" shows "ERROR.*'104' ('web') already exists\. .*add --setup-again\."
check free-id "exit code 1 with a free ID" has_exit_code 1
check free-id "the error says that there is no such container" shows "ERROR.*There is no container '100' to set up again\."
check no-id "exit code 1 without an ID" has_exit_code 1
check no-id "the error names --id" shows "ERROR.*--id <containerId>"
for refused_run in new-only no-flag free-id no-id; do
    check "$refused_run" "$refused_run: no pct command runs" not called_like "^pct "
done

test_case "existing container: it is stopped"
rm "$test_folder/flag.setup-exit-code"
echo stopped > "$test_folder/flag.container-state"
run_script stopped-no-questions proxmox-container.sh --defaults --setup-again --id 104
answer_script stopped-no proxmox-container.sh '' --setup-again --id 104
answer_script stopped-yes proxmox-container.sh 'y|hello' --setup-again --id 104
check stopped-no-questions "exit code 1 without questions" has_exit_code 1
check stopped-no-questions "an error that says it is stopped" shows "ERROR.*'104' ('web') is stopped\. Nothing was changed\."
check stopped-no-questions "the command to start it" shows "^pct start 104$"
check stopped-no-questions "without questions it is left alone" container_is_left_alone
check stopped-no "exit code 1 after Enter, as no is the default" has_exit_code 1
check stopped-no "after a no it is left alone" container_is_left_alone
check stopped-yes "exit code 0 after a yes" has_exit_code 0
check stopped-yes "after a yes it is started, and nothing else" container_is_only_started
check stopped-yes "then the script inside runs" called_like "^setup-machine\.sh"

test_case "existing container: a free ID that is taken during the run"
# Container 100 comes up at the pveam command that is named in the file.
fake pveam '
    [ "$1" != "$(cat "$TEST_FOLDER/flag.taken-at")" ] || echo "hostname: late" > "$TEST_FOLDER/root/etc/pve/lxc/100.conf"
    . "$STORE/bin-proxmox/pveam.fake"'
echo update > "$test_folder/flag.taken-at"
answer_script taken-early proxmox-container.sh '' --user me --id 100
rm "$test_folder/root/etc/pve/lxc/100.conf"
echo download > "$test_folder/flag.taken-at"
run_script taken-late proxmox-container.sh --defaults --user me --id 100 --skip harden-ssh
check taken-early "no question is asked" not shows "==> "
check taken-late "it was taken after the download began" called_like "^pveam download"
for taken_run in taken-early taken-late; do
    check "$taken_run" "$taken_run: exit code 1" has_exit_code 1
    check "$taken_run" "$taken_run: the error says so" shows "ERROR.*ID '100' was taken in the meantime\. Nothing was created\."
    check "$taken_run" "$taken_run: no pct command runs" not called_like "^pct "
    check "$taken_run" "$taken_run: nothing offers to remove it" not shows "pct destroy"
done
