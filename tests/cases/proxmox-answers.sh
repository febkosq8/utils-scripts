#!/bin/bash
# Test cases: the answers of the last run as the defaults for a new container. Run them with tests/run.sh --file proxmox-answers.
#
# See the section Tests in AGENTS.md for how to write a case, and tests/lib/checks.sh for an example. A block starts with a "#@ name" line
# that names the scripts it covers. It has a shell and a fake system of its own, so it uses nothing from another block.
# What is above the first block is loaded before each of them.

answers_file=$state_folder/proxmox-container-answers.txt
arrow_down=$'\e[B'
skipped_steps="--skip firewall --skip fail2ban --skip shell-profile --skip login-messages --skip quiet-messages --skip auto-updates"

# Usage: join_answers ANSWER... Prints the answers the way answer_script wants them, with | between them.
join_answers() {
    local IFS='|'
    printf '%s' "$*"
}

# Usage: save_answers LINE... Makes the file of a last run. A LINE is the name, a tab and the answer.
save_answers() {
    mkdir -p "$state_folder"
    printf '%s\n' '25-Dec-2026 17:05:04 UTC' "$@" > "$answers_file"
}

offers_answers() {
    grep -Eq "Use your answers from the last run on '$time_pattern' as the defaults\? \(Y/n\)" "$run_folder/output"
}

#@ proxmox-container
reset_system
use_proxmox
some_options="--system ubuntu-24.04 --template-storage local --storage local-lvm --cores 1 --swap 0 --timezone Europe/London $skipped_steps"

# All that is risky, secret or only for one container is in these answers.
first_answers=(
    102 web2 20 1024 "$arrow_down"            # Container ID, host name, disk, memory, bridge
    y 30 y 02:00:00:00:00:10                  # VLAN, MAC address
    192.0.2.6/24 192.0.2.1 y n                # Address, gateway, privileged, start on boot
    '' me "$arrow_down$arrow_down$arrow_down "  # No GitHub profile, user, scripts: Docker too
    ' ' "$test_folder/hostkey.pub" '' y       # Public keys from a file, all of them, sudo without a password
    " $arrow_down $arrow_down $arrow_down$arrow_down "  # SSH: root and password login, edit the port, block forwarding
    "$arrow_down" 2222 '' ''                  # Another port, Docker without sudo, create the container
)
answer_script first-run proxmox-container.sh "$(join_answers "${first_answers[@]}")" $some_options
cp "$answers_file" "$test_folder/first-answers"

test_case "saved answers: the file has nothing secret, risky or only for this container"
check first-run "exit code 0" has_exit_code 0
check first-run "root and password login were on" called_like "harden-ssh.sh .*--ssh-allow-root-login --ssh-allow-password-login"
check first-run "the first lines are our header and the full time in UTC" \
    equals "# fus: answers of the last run of proxmox-container
# Managed by fus: https://github.com/febkosq8/utils-scripts @ v$(version_of proxmox-container.sh)
$script_time" "$(head -3 "$test_folder/first-answers")"
check first-run "exactly these answers are in it" equals "disk 20
memory 1024
bridge vmbr1
vlan-use y
vlan 30
start-on-boot n
user me
scripts harden-ssh docker|harden-ssh git tailscale docker node cloudflared vscode-tunnel
settings-harden-ssh Block | Login Block X11" "$(tail -n +4 "$test_folder/first-answers" | tr '\t' ' ' | sed 's/ *$//')"
check none "only root can read it" equals 0600 "$(file_mode "$answers_file")"

test_case "saved answers: used"
used_answers=(
    '' '' '' '' '' ''             # Use the answers. Container ID, host name, disk, memory, bridge
    '' '' '' '' '' ''             # VLAN and its tag, no MAC address, DHCP, not privileged, start on boot
    '' '' '' ' ' "$test_folder/hostkey.pub" '' n  # No GitHub profile, user, scripts, public keys, all of them, sudo
    '' '' ''                      # SSH settings, Docker, create the container
)
answer_script used proxmox-container.sh "$(join_answers "${used_answers[@]}")" $some_options
check used "exit code 0" has_exit_code 0
check used "the question comes first" offers_answers
check used "disk and memory are the ones of the last run" called_like "^pct create .*--memory 1024 .*--rootfs local-lvm:20 "
check used "bridge and VLAN too, with DHCP and no MAC address" called_like "^pct create .*--net0 name=eth0,bridge=vmbr1,ip=dhcp,tag=30 "
check used "it is not privileged and does not start on boot" called_like "^pct create .*--unprivileged 1 .*--onboot 0"
check used "the ID and the host name are new" not called_like "^pct create 102 \|--hostname web2"
check used "the forwarding is the one of the last run, but the SSH port is the one of this host" \
    called_like "harden-ssh.sh .*--ssh-port 22 .*--ssh-block-forwarding"
check used "root and password login are off" not called_like "--ssh-allow"
check used "Docker runs" called_like "docker.sh"

test_case "saved answers: refused"
cp "$answers_file" "$test_folder/answers-before"
answer_script refused proxmox-container.sh $'n|||\x03' $some_options
check refused "the disk has the normal default" shows "==> Disk size in GB \[15\]: "
check refused "a run that stops before the end leaves the file as it was" cmp "$test_folder/answers-before" "$answers_file"

#@ proxmox-container
reset_system
use_proxmox
more_options="--id 100 --hostname web --system ubuntu-24.04 --template-storage local --storage local-lvm --cores 1 --memory 512 --swap 0
    --vlan 1 --mac-address 02:00:00:00:00:10 --ip dhcp --start-on-boot --timezone Europe/London --git-name A --git-email a@b.c
    --no-passwordless-sudo --no-git-use-github-ssh $skipped_steps"
save_answers $'disk\tabc' $'bridge\tvmbr9' $'settings-harden-ssh\tRoot Password SSH|Root Password SSH Login Block X11' $'id\t103' \
    $'ssh-port\t2222'
cp "$answers_file" "$test_folder/answers-before"

test_case "saved answers: values that do not fit, and a login that someone wrote into the file"
# Use the answers, disk, bridge, not privileged, scripts, no GPG key, SSH settings, and then no.
answer_script no-fit proxmox-container.sh '|||||||n' $required_options $more_options
check no-fit "one line for the disk" shows_times 1 "INFO.*does not fit anymore.*'abc'"
check no-fit "one line for the bridge" shows_times 1 "INFO.*does not fit anymore.*'vmbr9' is not in the list\.$"
check no-fit "the disk has the normal default" shows "==> Disk size in GB \[15\]: "
check no-fit "the bridge has the normal default" shows "^  Network  *vmbr0, "
check no-fit "root login stays off" shows "^  Root login  *no$"
check no-fit "password login stays off" shows "^  Password login  *no$"
check no-fit "an SSH port that an earlier version saved is not used" shows "^  SSH port  *22$"
check no-fit "after a no at the end the file is as it was" cmp "$test_folder/answers-before" "$answers_file"

test_case "saved answers: with --no-system-update, Arch is not in the list of systems, also when it was the last answer"
save_answers $'system\tarchlinux'
# Use the answers, system, disk, bridge, not privileged, scripts, no GPG key, SSH settings, and then no.
answer_script no-arch proxmox-container.sh '||||||||n' $required_options ${more_options/--system ubuntu-24.04/} --no-system-update
check no-arch "one line says why" shows_times 1 "INFO.*Arch Linux is not offered, as a new container of it needs a full update"
check no-arch "the list has no Arch" not shows "^ *>* *archlinux "
check no-arch "the summary has the normal default" shows "^  Template  *local:vztmpl/ubuntu-24.04-"

test_case "saved answers: --defaults does not read or write them"
save_answers $'memory\t4096'
cp "$answers_file" "$test_folder/answers-before"
run_script with-defaults proxmox-container.sh --defaults $required_options
check with-defaults "exit code 0" has_exit_code 0
check with-defaults "the memory has the normal default" called_like "^pct create .*--memory 2048 "
check with-defaults "the file is as it was" cmp "$test_folder/answers-before" "$answers_file"
