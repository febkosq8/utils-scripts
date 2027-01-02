#!/bin/bash
# Test cases: the Proxmox container script, its run, steps and options. Run them with tests/run.sh --step proxmox, or only those of one
# script with tests/run.sh NAME.
#
# See the section Tests in AGENTS.md for how to write a case, and tests/lib/checks.sh for an example. A block starts with a "#@ name" line
# that names the scripts it covers. It has a shell and a fake system of its own, so it uses nothing from another block.
# What is above the first block is loaded before each of them.
#
# A full run takes far longer than anything else here. So a run stops early where the checks allow it: flag.no-create stops it after the
# summary, and flag.fail.SCRIPT at that step.

# An answer to every question about the container itself, for a run on a terminal that is about other questions.
container_options="--id 100 --hostname a --system ubuntu-24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512
    --swap 0 --bridge vmbr0 --vlan 1 --mac-address 02:00:00:00:00:10 --ip dhcp --privileged --start-on-boot --passwordless-sudo
    --timezone Europe/London"
# Leaves out the steps that have settings, except auto-updates.
skip_options="--skip shell-profile --skip firewall --skip fail2ban --skip harden-ssh"

# Usage: check RUN "TEXT" has_note_options "<--OPTION> <VALUE>". The command in the note has these options, one right after the other.
has_note_options() {
    note_options "${run_folder##*/}" | paste -sd " " - | grep -qF -e "$1"
}

# Usage: check RUN "TEXT" run_shows_nowhere FILE. No line of FILE is in the output, the calls, the note or the state file of the run.
run_shows_nowhere() {
    [ -f "$run_folder/state_file" ] && shown_nowhere "$1" "$run_folder" "$state_folder"
}

#@ proxmox-container
reset_system
use_proxmox
run_script extras proxmox-container.sh --defaults $required_options --docker --tailscale --pnpm --zsh --cloudflared --vscode-tunnel \
    --git-name 'José Ünal' --git-email a@b.c --add-febkosq8-public-ssh-keys --passwordless-sudo --skip firewall --skip fail2ban
keys_address=github.com/febkosq8/utils-scripts/blob/main/scripts/ssh/ssh-keys.pub
keys_link="<a href=\"https://$keys_address\">$keys_address</a>"
steps_from_latest_git=$(grep -Eo "download/[a-z-]+\.sh" "$runs/extras/calls" | grep -A1 latest-git)

test_case "container extras"
check extras "exit code 0" has_exit_code 0
check extras "the container gets the settings for Docker" called_like "nesting=1,keyctl=1"
check extras "the container gets the network device for Tailscale" called_like "pct set 100 --dev0 /dev/net/tun"
check extras "Tailscale leaves the sign-in for later" called_like "tailscale.sh --defaults --tailscale-sign-in-later$"
check extras "Node.js comes with pnpm" called_like "node.sh --defaults --pnpm$"
check extras "zsh becomes the shell" called_like "shell-profile.sh --defaults --default-zsh"
check extras "Cloudflared is installed" called_like cloudflared.sh
check extras "VS Code Tunnel leaves the sign-in for later" called_like "vscode-tunnel.sh --vscode-tunnel-sign-in-later$"
check extras "the newest Git comes right before the Git settings" \
    equals $'download/latest-git.sh\ndownload/git.sh' "$steps_from_latest_git"
check extras "the user gets the keys of Febkosq8 and sudo without a password" \
    called_like "create-user.sh .* --add-febkosq8-public-ssh-keys --passwordless-sudo --only-public-ssh-keys "
check extras "the command in the note has the option for these keys" has_note_options "<--add-febkosq8-public-ssh-keys>"
check extras "the note has the key file as text, and a link to the keys of Febkosq8" \
    has_note_row "Public SSH keys: $test_folder/hostkey.pub, $keys_link"
check extras "the summary has the same text" shows "^  Public SSH keys  *$test_folder/hostkey.pub, $keys_address$"
check extras "skipped steps do not run" not called_like "firewall.sh\|fail2ban.sh"
check extras "there is no temporary sudo rule" not called_like "sudoers.d/99-"

test_case "container: full name from Git"
check extras "the account gets the Git name as its full name, also with accents" \
    called_like "create-user.sh .*--user me --full-name José Ünal --"
check extras "Git gets it too, and no GitHub over SSH without a private key" \
    called_like "git.sh --defaults --git-name José Ünal --git-email a@b.c$"

#@ proxmox-container
# The host has one address on the bridge and one on its default route.
reset_system
use_proxmox
fake ip '
    case "$*" in
        "route show default") echo "default via 192.0.2.1 dev eno1.5@eno1 proto static" ;;
        "-br -4 addr show dev vmbr0") echo "vmbr0 UP 192.0.2.10/24 " ;;
        "-br -4 addr show dev eno1.5") echo "eno1.5@eno1 UP 192.0.2.10/24 192.0.2.140/28 " ;;
        *) exec "$STORE/bin/ip" "$@" ;;
    esac'
never_ban_all="--fail2ban-never-ban 192.0.2.10 --fail2ban-never-ban 192.0.2.140 --fail2ban-never-ban 192.0.2.99"

test_case "container: on by default"
run_script on proxmox-container.sh --defaults $required_options $docker_node_git_options \
    --add-private-ssh-key "$test_folder/hostkey" --fail2ban-never-ban 192.0.2.99 --fail2ban-never-ban 192.0.2.10
check on "exit code 0" has_exit_code 0
check on "sudo without a password" called_like "create-user.sh .* --passwordless-sudo"
check on "Docker without sudo" called_like "docker.sh --defaults --user me$"
check on "pnpm" called_like "node.sh --defaults --pnpm$"
check on "zsh" called_like "shell-profile.sh --defaults --default-zsh$"
check on "GitHub over SSH, as a private key is copied" called_like "git.sh .* --git-use-github-ssh$"
check on "the restart after updates has the default of its script" called_like "auto-updates.sh --defaults$"
check on "no ban for the 2 addresses of the host and the given one, each once" called_like "fail2ban.sh --defaults $never_ban_all$"
check on "the note says which addresses are of the host" \
    has_note_row "Never banned: 192.0.2.10, 192.0.2.140 (this Proxmox host), 192.0.2.99"
check on "the command in the note has the given address" has_note_options "<--fail2ban-never-ban> <192.0.2.99> <--docker>"
check on "the command in the note has no address of this host" not has_note_options "192.0.2.10"
check on "the command in the note has no other address of this host" not has_note_options "192.0.2.140"

test_case "container: each default can be turned off"
run_script off proxmox-container.sh --defaults $required_options --docker --node --git-name 'Unal, José' --git-email a@b.c \
    --add-private-ssh-key "$test_folder/hostkey" --no-passwordless-sudo --no-docker-without-sudo --no-pnpm --no-zsh \
    --no-git-use-github-ssh --no-fail2ban-never-ban-host
check off "exit code 0" has_exit_code 0
check off "sudo asks for a password" not called_like --passwordless-sudo
check off "Docker needs sudo" called_like "docker.sh --defaults$"
check off "no pnpm" called_like "node.sh --defaults$"
check off "no zsh" called_like "shell-profile.sh --defaults$"
check off "no GitHub over SSH" called_like "git.sh --defaults --git-name Unal, José --git-email a@b.c$"
check off "Fail2Ban can ban the host" called_like "fail2ban.sh --defaults$"
for name in passwordless-sudo docker-without-sudo pnpm zsh git-use-github-ssh fail2ban-never-ban-host; do
    check off "the command in the note has --no-$name" has_note_options "<--no-$name>"
done

test_case "container: a Git name with a comma is no full name"
check off "the account gets no full name" not called_like --full-name
check off "one info line says so" shows_times 1 "INFO.*'me' gets no full name.*'Unal, José'"

test_case "container: an option and its --no- option together are refused"
# Only main reads the options, so this runs it for each pair, without the parts around it.
run_function both proxmox-container.sh '
    load_shared() { :; }
    start_masked() { mask_on=0; }
    stage_start() { :; }
    machine_root() { machine_ok=0; }
    machine_end() { systems=ubuntu-24.04; }
    back_run() { echo "Not refused."; }
    create_container() { :; }
    for name in passwordless-sudo docker-without-sudo pnpm zsh git git-use-github-ssh; do
        (main --defaults --user me --no-$name --$name) || echo "Exit code $? for $name"
    done
    (main --defaults --user me --no-git --git-name A) || echo "Exit code $? for a Git name"'
check both "a Git name turns Git on too" shows "ERROR.*--git-name and --no-git cannot be used together"
for name in passwordless-sudo docker-without-sudo pnpm zsh git git-use-github-ssh; do
    check both "$name: an error about both options" shows "ERROR.*--$name and --no-$name cannot be used together"
    check both "$name: exit code 1" shows "^Exit code 1 for $name$"
done
check both "none of them gets to the questions" not shows "Not refused"

#@ proxmox-container
reset_system
run_function inside-ubuntu proxmox-container.sh 'unset -f pct pveam pvesm pvesh; main --defaults --user me'
use_proxmox
key_option="--add-file-public-ssh-keys $test_folder/hostkey.pub"
for options in "--defaults --user me" "--defaults --user me $key_option --id 101" "--user me $key_option --cores badinput"; do
    test_case "container refuses: $options"
    run_name=${options##* --}
    run_script "${run_name%% *}" proxmox-container.sh $options
    check "${run_name%% *}" "exit code 1" has_exit_code 1
    check "${run_name%% *}" "no container is made" not called_like "pct create"
done
check inside-ubuntu "somewhere else than on Proxmox, the error names the right place and script" \
    shows "ERROR.*This script must run on the Proxmox host\. Inside a container, VM or other machine, run setup-machine\.sh instead\."

#@ proxmox-container
reset_system
use_proxmox
debian_options="--system debian-13 --skip harden-ssh --skip firewall --skip fail2ban --skip shell-profile"

test_case "container: Debian"
run_script debian proxmox-container.sh --defaults --user me $debian_options
check debian "exit code 0" has_exit_code 0
check debian "the template is the one for amd64" called_like "^pveam download local debian-13-standard_13.6-1_amd64.tar.zst$"
check debian "Proxmox gets the type of the system, and the host name starts with the system" \
    called_like "^pct create .*--hostname debian-[a-z0-9]\{8\} --ostype debian "
check debian "the full update uses apt" called_like "part in update full-upgrade autoremove"
check debian "it asks for a restart after the full update" called_like "touch /var/run/reboot-required$"
check debian "the note has the name of the system" has_note_row "System: Debian 13, user me"

test_case "container: --no-system-update"
run_script no-update proxmox-container.sh --defaults --user me $debian_options --no-system-update
run_script no-update-arch proxmox-container.sh --defaults --user me --system archlinux --no-system-update
check no-update "exit code 0" has_exit_code 0
check no-update "there is no full update" not called_like "full-upgrade"
check no-update "base-system gets the option" called_like "base-system.sh --defaults --no-system-update"
check no-update "every command in the container gets the variable" equals "$(grep -c "LANG=C.UTF-8 " "$runs/no-update/calls")" \
    "$(grep -c "LANG=C.UTF-8 FEBKOSQ8_NO_SYSTEM_UPDATE=1 " "$runs/no-update/calls")"
check no-update "the summary says so" shows "^  System update  *skipped in this setup, but auto-updates installs updates every day$"
check no-update "the command in the note has it" has_note_options "<--no-system-update>"
check no-update-arch "not with a new Arch container: exit code 1" has_exit_code 1
check no-update-arch "the error says why" shows "ERROR.*Arch Linux container needs a full update"

#@ proxmox-container
reset_system
use_proxmox
rocky_options="--system rockylinux-10 --skip harden-ssh --skip firewall --skip fail2ban --skip shell-profile"

test_case "container: Rocky Linux, with dnf"
run_script rocky proxmox-container.sh --defaults --user me $rocky_options
check rocky "exit code 0" has_exit_code 0
check rocky "Proxmox gets centos as the type" called_like "^pct create .*--hostname rockylinux-[a-z0-9]\{8\} --ostype centos "
check rocky "the SSH server that the template lacks is installed" called_like "dnf install -y /usr/bin/curl openssh-server tar$"
check rocky "the SSH server is started" called_like "systemctl enable --now sshd$"
check rocky "the full update uses dnf" called_like "dnf upgrade --refresh -y$"
check rocky "nothing uses apt" not called_like "apt-get"
check rocky "the note has the name of the system" has_note_row "System: Rocky Linux 10, user me"

#@ proxmox-container
# The hostname command of Arch has no -I, so the host looks up the address.
reset_system
use_proxmox
fake lxc-info 'echo 4242'
fake nsenter 'echo "2: eth0    inet 192.0.2.11/24 brd 192.0.2.255 scope global eth0"'
fake pct '
    case "$*" in *" hostname -I") exit 1 ;; esac
    . "$STORE/bin-proxmox/pct.fake"'
arch_options="--system archlinux --auto-updates-reboot-at 03:45 --skip harden-ssh --skip firewall --skip fail2ban --skip shell-profile"

test_case "container: Arch Linux, with pacman"
run_script arch proxmox-container.sh --defaults --user me $arch_options
key_line=$(grep -n "pacman-key --init && pacman-key --populate archlinux" "$runs/arch/calls" | cut -d: -f1)
package_line=$(grep -n "pacman -Su .*openssh$" "$runs/arch/calls" | cut -d: -f1)
check arch "exit code 0" has_exit_code 0
check arch "Proxmox gets the type of the system" called_like "^pct create .*--hostname archlinux-[a-z0-9]\{8\} --ostype archlinux "
check arch "the package keys come before the first packages" test "$key_line" -lt "$package_line"
check arch "the full update uses pacman" called_like "pacman -Syu --noconfirm$"
check arch "one line says that the restart time does nothing" \
    shows_times 1 "INFO.*never restart a container\. --auto-updates-reboot-at does nothing\."
check arch "automatic updates get no restart" called_like "auto-updates.sh --defaults --auto-updates-no-reboot$"
check arch "the address comes from the host" shows "is ready at '192.0.2.11'"
setting_line=$(grep -n "pacman.conf DisableSandboxFilesystem$" "$runs/arch/calls" | cut -d: -f1)
check arch "without Landlock, the pacman setting comes before the package keys" test "$setting_line" -lt "$key_line"

test_case "container: Arch Linux, pacman without Landlock"
kernel_folder=$test_folder/root/sys/kernel/security
pacman_settings=$test_folder/root/etc/pacman.conf
mkdir -p "$kernel_folder"
# The command for the container runs here, on the file of the test.
change_settings='
    run_in_container() { "$@"; }
    allow_pacman_downloads'
echo lockdown,capability,yama,apparmor > "$kernel_folder/lsm"
printf '%s\n' '[options]' '#DisableSandboxFilesystem' '#DisableSandboxSyscalls' '[core]' > "$pacman_settings"
run_function comment proxmox-container.sh "$change_settings"
check comment "one line says why" shows_times 1 "INFO.*does not have Landlock on"
check comment "only that setting is on" equals "[options]
DisableSandboxFilesystem
#DisableSandboxSyscalls
[core]" "$(cat "$pacman_settings")"
run_function again proxmox-container.sh "$change_settings"
check again "again: it is there once" equals 1 "$(grep -c "^DisableSandboxFilesystem$" "$pacman_settings")"

printf '%s\n' '[options]' '[core]' > "$pacman_settings"
run_function no-comment proxmox-container.sh "$change_settings"
check no-comment "without the comment, it goes below [options]" equals "[options]
DisableSandboxFilesystem
[core]" "$(cat "$pacman_settings")"

echo lockdown,capability,landlock,yama,apparmor > "$kernel_folder/lsm"
printf '%s\n' '[options]' '#DisableSandboxFilesystem' > "$pacman_settings"
run_function with-landlock proxmox-container.sh "$change_settings"
check with-landlock "with Landlock, the file stays as it is" file_has "$pacman_settings" "^#DisableSandboxFilesystem$"

#@ proxmox-container
reset_system
use_proxmox
test_case "container temp sudo removed on failure"
touch "$test_folder/flag.fail.shell-profile.sh"
run_script failed-step proxmox-container.sh --defaults $required_options --no-passwordless-sudo
check failed-step "exit code 1" has_exit_code 1
check failed-step "the temporary sudo rule is removed" called_like "rm -f .*99-proxmox-container-setup"
check failed-step "the account is made" called_like "create-user.sh .*--user me"
check failed-step "without Git, it gets no full name" not called_like --full-name

#@ proxmox-container
reset_system
use_proxmox
test_case "container no network"
fake sleep :
touch "$test_folder/flag.no-network"
run_script no-network proxmox-container.sh --defaults $required_options
check no-network "exit code 1" has_exit_code 1
check no-network "a message about no working network" shows "no working network"
check no-network "no setup step runs" not called_like base-system

#@ proxmox-container
reset_system
use_proxmox
test_case "container: --no-state-file goes to every step"
run_script no-file proxmox-container.sh --defaults $required_options $docker_node_git_options --no-passwordless-sudo --no-state-file
check no-file "exit code 0" has_exit_code 0
check no-file "10 root steps and 3 user steps run" equals 13 "$(grep -c "download/.*\.sh" "$runs/no-file/calls")"
check no-file "all 13 get the option" equals 13 "$(grep -c "download/.*\.sh .*--no-state-file$" "$runs/no-file/calls")"
check no-file "the command in the note has it" has_note_options "<--no-state-file>"
check no-file "the note names no log file on the host" has_note_row "On the host: <samp>&lt;none&gt;</samp>"
check no-file "the note names no log file in the container" has_note_row "In the container: <samp>&lt;none&gt;</samp>"
check no-file "the to-do list has a plain command" shows "^pct exec 100 -- passwd me$"
check no-file "there is no to-do script" not shows "to-do-100"
check no-file "nothing is left in the state folder of root" not test -e "$state_folder"
check no-file "nothing is left in the state folder of the user" not test -e "$test_folder/xdg"

#@ proxmox-container
# The profile hides the email, and its bio has text that looks like a name.
reset_system
use_proxmox
echo "$public_key" > "$test_folder/github"
cat > "$test_folder/flag.profile" <<'EOF'
{
  "login": "octocat",
  "id": 583231,
  "bio": "\"name\": \"Fake\", ",
  "name": "The Octocat",
  "email": null
}
EOF
noreply_email=583231+octocat@users.noreply.github.com
state_option="--state-dir $test_folder/root/state folder"
run_script github proxmox-container.sh --defaults --user me --github-user https://github.com/octocat/ \
    --add-github-user-public-ssh-keys --docker --node --state-dir "$test_folder/root/state folder"

test_case "container GitHub keys: passed on, read once, in the note"
check github "exit code 0" has_exit_code 0
check github "the container gets the key from GitHub" \
    equals "$(cut -d" " -f1,2 <<< "$public_key")" "$(cut -d" " -f1,2 "$test_folder/container-keys")"
check github "the keys are read once" equals 1 "$(grep -c "^https://github.com/octocat.keys$" "$runs/github/calls")"
check github "the user gets the keys of root" called_like \
    "create-user.sh --defaults --user me --full-name The Octocat --add-user-public-ssh-keys root --passwordless-sudo $state_option$"
check github "harden-ssh runs" called_like harden-ssh.sh
check github "the command in the note has the account name" \
    has_note_options "<--github-user> <octocat> <--add-github-user-public-ssh-keys>"

test_case "Git from GitHub: name, and noreply for a hidden email"
check github "Git gets both" called_like "git.sh --defaults --git-name The Octocat --git-email $noreply_email$"
check github "the summary shows both" shows "^  Git  *The Octocat <$noreply_email>$"
check github "the note shows both" has_note_row "Git: The Octocat &lt;$noreply_email&gt;"
check github "the command in the note has both" has_note_options "<--git-name> <The Octocat> <--git-email> <$noreply_email>"

test_case "root steps get --state-dir, user steps do not"
user_steps=$(grep -E "download/(shell-profile|git|node)\.sh" "$runs/github/calls")
check github "all 10 root steps get it" equals 10 "$(grep -c "download/.*$state_option" "$runs/github/calls")"
check github "3 user steps run" equals 3 "$(grep -c . <<< "$user_steps")"
check github "none of them gets it" equals 0 "$(grep -c state-dir <<< "$user_steps")"

#@ proxmox-container
reset_system
use_proxmox
test_case "Git from GitHub: a typed or given name and email win"
echo "$public_key" > "$test_folder/github"
echo '{"login":"octocat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$test_folder/flag.profile"
github_options="--user me --github-user octocat --add-github-user-public-ssh-keys --git"
# The last answer is a no to making the container.
answer_script typed proxmox-container.sh $'|| \e[B |Al|\e[B|al@b.c|n' $github_options $container_options $skip_options \
    --skip auto-updates
check typed "there is one table with settings" shows "Git settings (1 of 1)"
check typed "it shows the name from GitHub" shows "^  > \[keep\] Name  *The Octocat  *Public name"
check typed "it shows the email from GitHub" shows "\[keep\] Email  *o@b.c  *Public\."
check typed "the summary has what was typed" shows "^  Git  *Al <al@b.c>"

touch "$test_folder/flag.no-create"
run_script name-given proxmox-container.sh --defaults $github_options --git-name Al
check name-given "only a name given: the email comes from GitHub" shows "^  Git  *Al <o@b.c>$"
run_script both-given proxmox-container.sh --defaults $github_options --git-name Al --git-email al@b.c
check both-given "both given: the summary has them" shows "^  Git  *Al <al@b.c>$"
check both-given "both given: the profile is not read" not called_like api.github.com

#@ proxmox-container git
# The keys of a GitHub account can log in, but the account can be someone else's. Root's Git settings have its name.
reset_system
use_proxmox
echo "$public_key" > "$test_folder/github"
echo '{"login":"octocat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$test_folder/flag.profile"
root_home=$test_folder/root/home/root
mkdir -p "$root_home"
HOME=$root_home git config --global github.user octocat
login_options="--user me $container_options $skip_options --skip auto-updates"
# Usage: setup_steps RUN. Prints the scripts that ran in the container, in order.
setup_steps() {
    grep -Eo "download/[a-z-]+\.sh" "$runs/$1/calls"
}

test_case "container: the command in the note makes the same container again"
# No import, the scripts as they are, the source github, its name, all its keys, a yes to the container.
answer_script without-git proxmox-container.sh $'n||\e[B |octocat||y' $login_options
check without-git "exit code 0" has_exit_code 0
check without-git "the found name is the default" shows "GitHub name or address \[octocat\]: "
check without-git "the note says that Git is off" has_note_options "<--no-git>"
own_options=()
while IFS= read -r option; do
    option=${option#<}
    own_options+=("${option%>}")
done < <(note_options without-git)
run_script again proxmox-container.sh "${own_options[@]}"
check again "exit code 0" has_exit_code 0
check again "the same steps run" equals "$(setup_steps without-git)" "$(setup_steps again)"

test_case "container: login keys of a GitHub account do not give Git its name"
# The same, with Git. Enter is a no to the name and email, so Ctrl-C comes at the name for Git.
# Without the answers of the run before, as those would be offered first.
rm "$state_folder/proxmox-container-answers.txt"
answer_script colleague proxmox-container.sh $'n||\e[B |octocat||||\x03' $login_options --git
check colleague "exit code 130" has_exit_code 130
check colleague "the name and email need a yes" shows "Use the name and email of 'github.com/octocat' for your Git commits? (y/N): "
check colleague "after the no, the name is not used" not shows "The Octocat"

test_case "container: an unticked SSH key does not come in"
for key_name in github-left-out febkosq8-key febkosq8-left-out; do
    ssh-keygen -q -t ed25519 -N '' -C mine -f "$test_folder/$key_name"
done
{ echo "$public_key"; cat "$test_folder/github-left-out.pub"; } > "$test_folder/github"
cat "$test_folder/febkosq8-key.pub" "$test_folder/febkosq8-left-out.pub" > "$test_folder/keys"
# The sources github and febkosq8. Then the second and the last key lose their tick.
answer_script unticked proxmox-container.sh $'n||\e[B \e[B\e[B |octocat|\e[B \e[A\e[A |y' $login_options
check unticked "exit code 0" has_exit_code 0
check unticked "root gets the ticked key of GitHub only" \
    equals "$(cut -d ' ' -f 2 "$test_folder/hostkey.pub")" "$(cut -d ' ' -f 2 "$test_folder/container-keys")"
check unticked "create-user.sh gets a list with exactly the ticked keys" \
    equals "$(cat "$test_folder/hostkey.pub" "$test_folder/febkosq8-key.pub" | cut -d ' ' -f 2)" \
    "$(cut -d ' ' -f 2 "$test_folder/container-user-keys")"
check unticked "create-user.sh has to use that list" called_like "create-user.sh .*--add-febkosq8-public-ssh-keys .*--only-public-ssh-keys "
check unticked "the note says that its command adds the others too" grep -q "You left out some SSH keys here" "$test_folder/note"

#@ proxmox-container
reset_system
use_proxmox
test_case "Git from GitHub: a failed read only warns"
echo "$public_key" > "$test_folder/github"
run_script refused-read proxmox-container.sh --defaults --user me --github-user octocat --add-github-user-public-ssh-keys
check refused-read "exit code 0" has_exit_code 0
check refused-read "one warning about the refused read" shows_times 1 "WARN.*'octocat' was not read.*403"
check refused-read "Git is not set up" not called_like "git.sh"
check refused-read "the summary says so" shows "^  Git  *not set up$"
# What makes an answer unusable only needs the function that reads it.
echo '{"login":"octocat","name":"The Octocat"}' > "$test_folder/flag.profile"
run_function no-id proxmox-container.sh 'github_profile octocat; echo "problem: $problem name: $profile_name email: $profile_email"'
check no-id "an answer without an ID gives a problem, and no name or email" \
    shows "^problem: GitHub gave no usable name and email for 'octocat'\. name:  email: $"

#@ proxmox-container
reset_system
use_proxmox
private_key=$test_folder/root/private-key
ssh-keygen -q -t ed25519 -N '' -C mine -f "$private_key"

test_case "private key: given in place of its file, it is shown nowhere"
run_script whole-key proxmox-container.sh --defaults $required_options --add-private-ssh-key "$(cat "$private_key")"
run_script one-line proxmox-container.sh --defaults $required_options --add-private-ssh-key "$(sed -n 2p "$private_key")"
run_script no-quotes proxmox-container.sh --defaults $required_options --add-private-ssh-key $(sed 1d "$private_key")
run_script equals-sign proxmox-container.sh --defaults $required_options --add-private-ssh-key=$(cat "$private_key")
for run_name in whole-key one-line no-quotes equals-sign; do
    check $run_name "$run_name: exit code 1" has_exit_code 1
    check $run_name "$run_name: no line of the key is shown or written down" run_shows_nowhere "$private_key"
done

test_case "private key: handed over in a private folder, removed when a step fails"
touch "$test_folder/flag.fail.create-user.sh"
run_script failed-step proxmox-container.sh --defaults $required_options --add-private-ssh-key "$private_key" --verbose
key_steps=$(awk '
    /mkdir -m 700 .*setup-key/ { print "folder" }
    /pct push .*\/id_ed25519 .*--perms 0600/ { print "key" }
    /create-user.sh .*--add-private-ssh-key .*setup-key\/id_ed25519/ { print "step" }
    /rm -rf .*setup-key/ { print "removed" }' "$runs/failed-step/calls")
check failed-step "exit code 1" has_exit_code 1
check failed-step "the key goes into a folder only root can enter, which is removed after the failed step" \
    equals $'folder\nkey\nstep\nremoved' "$key_steps"
check failed-step "the command in the note has the path of the key" has_note_options "<--add-private-ssh-key> <$private_key>"
check failed-step "no line of the key is shown or written down" run_shows_nowhere "$private_key"

#@ proxmox-container git
reset_system
use_proxmox
fake_gpg
echo SECRETPART > "$test_folder/root/secret"
git_options="--git-name A --git-email a@b.c"
# Usage: gpg_key_steps RUN. Prints what happened to the key in the container, in order.
gpg_key_steps() {
    awk '
        /mkdir -m 700 .*setup-gpg-key/ { print "folder" }
        /pct push .*setup-gpg-key\/key --perms 0600/ { print "key" }
        /chown -R me: .*setup-gpg-key/ { print "owner" }
        /git.sh .*--git-add-private-gpg-key [^ ]*setup-gpg-key\/key/ { print "step" }
        /rm -rf .*setup-gpg-key/ { print "removed" }' "$runs/$1/calls"
}

test_case "container GPG key: a public key is refused"
run_script public-key proxmox-container.sh --defaults $required_options $git_options \
    --git-add-private-gpg-key "$test_folder/gpg-public"
check public-key "exit code 1" has_exit_code 1
check public-key "no container is made" not called_like "pct create"

test_case "container GPG key: one from a keyring is handed over and removed"
PATH="$command_path" GNUPGHOME="$test_folder/root/home/root/.gnupg" gpg --batch --import "$test_folder/gpg-plain"
TERM=dumb answer_script keyring proxmox-container.sh '||y|1|y' $required_options $git_options --no-git-use-github-ssh \
    $container_options $skip_options --auto-updates-no-reboot
check keyring "exit code 0" has_exit_code 0
check keyring "git.sh gets the key from a folder that is removed after it" \
    equals $'folder\nkey\nowner\nstep\nremoved' "$(gpg_key_steps keyring)"
check keyring "without harden-ssh, the SSH command at the end has port 22" shows "^ssh -p 22 me@10.0.0.5$"
check keyring "a warning that the key has no password" shows "WARN.*AAAA000000000002.*has no password"
check keyring "the summary has the ID and name of the key" shows "^  GPG key  *AAAA000000000002, Plain User"
check keyring "the note says that its command leaves the key out" \
    file_has "$runs/keyring/note" "leaves it out. Add <code>--git-add-private-gpg-key"
check keyring "the key itself is shown nowhere" run_shows_nowhere "$test_folder/root/secret"

test_case "container GPG key: a file is handed over, and removed when git.sh fails"
touch "$test_folder/flag.fail.git.sh"
run_script file proxmox-container.sh --defaults $required_options $git_options --git-add-private-gpg-key "$test_folder/gpg-locked"
check file "exit code 1" has_exit_code 1
check file "git.sh gets the key from a folder that is removed after it failed" \
    equals $'folder\nkey\nowner\nstep\nremoved' "$(gpg_key_steps file)"
check file "one warning about root in the container, and the password of the key" shows_times 1 \
    "WARN.*Anyone with root in the container gets the file of GPG key .AAAA000000000001.*still protects it"
check file "the summary has the ID and name of the key" shows "^  GPG key  *AAAA000000000001, Fake User <fake@example.com>$"
check file "the note has them too" has_note_row "GPG key: AAAA000000000001, Fake User &lt;fake@example.com&gt;"
check file "the command in the note has the path of the key" has_note_options "<--git-add-private-gpg-key> <$test_folder/gpg-locked>"
check file "the key itself is shown nowhere" run_shows_nowhere "$test_folder/root/secret"

#@ proxmox-container git
reset_system
use_proxmox
fake_gpg
echo SECRETPART > "$test_folder/root/secret"
root_keyring=$test_folder/root/home/root/.gnupg
user_keyring=$test_folder/root/home/me/.gnupg
PATH="$command_path" GNUPGHOME="$root_keyring" gpg --batch --import "$test_folder/gpg-plain"
PATH="$command_path" GNUPGHOME="$user_keyring" gpg --batch --import "$test_folder/gpg-locked"
PATH="$command_path" GNUPGHOME="$user_keyring" gpg --batch --import "$test_folder/gpg-public"
temporary_folder=$test_folder/root/temporary
mkdir "$temporary_folder"

test_case "container GPG key: chosen from the keyrings of the host"
# Ctrl-C comes at the question after the choice.
TMPDIR=$temporary_folder TERM=dumb answer_script stopped proxmox-container.sh $'||y|1|\x03' $required_options --git-name A \
    --git-email a@b.c --no-git-use-github-ssh $container_options $skip_options --auto-updates-no-reboot
check stopped "exit code 130" has_exit_code 130
check stopped "a table with the keys" shows "User  *ID  *Password  *Expires  *Name$"
check stopped "the key of root" shows "1) root (default)  *AAAA000000000002  no  *01-Jan-2030 00:00:00 UTC  Plain User"
check stopped "the key of me, with a password" shows "2) me  *AAAA000000000001  yes "
check stopped "a row for a file" shows "3) File  *<none>  *<none>  *<none>  *<none>$"
check stopped "no public key" not shows AAAA000000000003
check stopped "the copy of the key was made and is removed" state_file_has "Removing the copy of the GPG key in"
check stopped "no copy of the key is left" equals "" "$(find "$temporary_folder" -name key)"
check stopped "the key itself is shown nowhere" run_shows_nowhere "$test_folder/root/secret"

test_case "container GPG key: a wrong password and a public key are asked again"
touch "$test_folder/flag.wrong-password"
TMPDIR=$temporary_folder TERM=dumb answer_function asked-again proxmox-container.sh \
    "y|2|3|$test_folder/gpg-public|$test_folder/gpg-locked" '
    gpg_dir= gpg_stop= gpg_copied= gpg_id= gpg_file= back=
    ask_gpg_key
    echo "Chosen: $gpg_id from $gpg_file"'
check asked-again "exit code 0" has_exit_code 0
check asked-again "an error about the password" \
    shows "ERROR.*Could not get key .AAAA000000000001. from the keyring of .me.\. Was the password right?"
check asked-again "an error about the public key" shows "ERROR.*gpg-public' is a public GPG key"
check asked-again "the private key file is taken" shows "^Chosen: AAAA000000000001 from $test_folder/gpg-locked$"
check asked-again "the key itself is not shown" not shows SECRETPART

#@ proxmox-container git
# Name and email for Git: from GitHub, with the email of the GPG key when they differ.
reset_system
use_proxmox
fake_gpg
echo '{"login":"OctoCat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$test_folder/flag.profile"
echo '{"login":"Wrong-Cat","id":1,"name":"Wrong Cat","email":null}' > "$test_folder/flag.profile.wrong-cat"
PATH="$command_path" GNUPGHOME="$test_folder/root/home/root/.gnupg" gpg --batch --import "$test_folder/gpg-two"
import_options="$container_options $skip_options --skip auto-updates"
# Usage: after_first_profile RUN. Prints the output after the question about the first profile.
after_first_profile() {
    sed '1,/Use GitHub profile/d' "$runs/$1/output"
}

test_case "container: a GitHub profile that gets a no leaves nothing"
answer_script refused proxmox-container.sh $'y|wrong-cat|n||me||\x03' $import_options
check refused "exit code 130" has_exit_code 130
check refused "the question has the name of the profile" shows "==> Use GitHub profile 'Wrong-Cat' (Wrong Cat)? (Y/n): "
check refused "no default for the user name" shows "User to create inside the container: "
check refused "Git is not ticked" shows "\[ \] git "
check refused "no account in the list of SSH keys" shows "\[ \] github  *All keys of a GitHub profile"
check refused "nothing after the question has its name" equals 0 "$(after_first_profile refused | grep -ci wrong)"

test_case "container: import from GitHub and the GPG key"
answer_script import proxmox-container.sh $'y|octocatt|wrong-cat|n|https://github.com/octocat|||||y||\e[B |\e[B||' $import_options
check import "exit code 0" has_exit_code 0
check import "the import is off by default" shows "Import from your GitHub profile? (y/N): "
check import "an unknown user is asked again" shows "No GitHub user 'octocatt'\.$"
check import "a profile without an email shows the noreply address" \
    shows "Found GitHub profile 'Wrong-Cat'\. Name: 'Wrong Cat', email: '1+Wrong-Cat@users.noreply.github.com'\.$"
check import "nothing after the no has the name of that profile" equals 0 "$(after_first_profile import | grep -ci wrong)"
check import "the note does not have it either" equals 0 "$(grep -ci wrong "$runs/import/note")"
check import "the next profile is shown" shows "Found GitHub profile 'OctoCat'\. Name: 'The Octocat', email: 'o@b.c'\.$"
check import "its question has the name" shows "==> Use GitHub profile 'OctoCat' (The Octocat)? (Y/n): "
check import "the profile is read once" equals 1 "$(grep -c "api.github.com/users/octocat$" "$runs/import/calls")"
check import "the user name comes from it" shows "User to create inside the container \[octocat\]: "
check import "Git is ticked" shows "\[x\] git "
check import "its SSH keys are not ticked" shows "\[ \] github  *All keys of 'github.com/OctoCat' can log in"
check import "its SSH keys are not read" not called_like "octocat.keys"
check import "the question for the GPG key has the one of root" \
    shows "GPG key to copy to the container: AAAA000000000002 of root$"
check import "an info line says that the email of the key is used" shows "INFO.*Git uses 'plain@example.com' from the GPG key"
check import "the settings have the name from GitHub" shows "\[keep\] Name  *The Octocat "
check import "the settings have the email of the key" shows "\[keep\] Email  *plain@example.com "
check import "edit shows where each email is from" shows "^    Email                        From$"
check import "the first email of the key is the default" shows "^  > plain@example.com (default)  GPG key$"
check import "the second email of the key" shows "^    two@example.com              GPG key$"
check import "the email of GitHub" shows "^    o@b.c                        GitHub profile$"
check import "a row for another email" shows "^    Other                        <none>$"
check import "the command in the note has the account" has_note_options "<--github-user> <OctoCat>"
check import "the command in the note has the chosen email" has_note_options "<--git-email> <two@example.com>"
check import "the command in the note adds no SSH keys of the account" not has_note_options "add-github"
check import "no error of the shell" not shows "I/O error"

test_case "container: Git name and email from the GPG key"
touch "$test_folder/flag.no-create"
run_script only-key proxmox-container.sh --defaults $required_options --git-add-private-gpg-key "$test_folder/gpg-locked"
check only-key "without GitHub, the key gives both" shows "^  Git  *Fake User <fake@example.com>$"
run_script other-email proxmox-container.sh --defaults $required_options --git-email a@b.c \
    --git-add-private-gpg-key "$test_folder/gpg-locked"
check other-email "a given email that is not in the key gets a warning" shows "WARN.*'a@b.c' is not in the GPG key"

#@ proxmox-container git
# The agent of this fake gpg is a file, which the export makes and gpgconf removes.
reset_system
use_proxmox
fake_gpg
fake gpg-connect-agent '[ ! -f "$TEST_FOLDER/flag.gpg-agent" ] || echo "OK 1"'
fake gpgconf '[ -n "${GNUPGHOME-}" ] || rm -f "$TEST_FOLDER/flag.gpg-agent"'
PATH="$command_path" GNUPGHOME="$test_folder/root/home/me/.gnupg" gpg --batch --import "$test_folder/gpg-locked"
touch "$test_folder/flag.ask-password"
gpg_options="$required_options --git-name A --git-email a@b.c --no-git-use-github-ssh $container_options $skip_options
    --auto-updates-no-reboot"

test_case "container GPG key: Ctrl-C at the password leaves no agent"
TERM=dumb answer_script no-agent proxmox-container.sh $'||y|1|\x03' $gpg_options
check no-agent "exit code 130" has_exit_code 130
check no-agent "gpg asked for the password" shows "Enter passphrase"
check no-agent "the agent that gpg started is stopped" not test -e "$test_folder/flag.gpg-agent"
touch "$test_folder/flag.gpg-agent"
TERM=dumb answer_script agent-before proxmox-container.sh $'||y|1|\x03' $gpg_options
check agent-before "with an agent from before: exit code 130" has_exit_code 130
check agent-before "with an agent from before: gpg asked for the password" shows "Enter passphrase"
check agent-before "an agent from before stays" test -e "$test_folder/flag.gpg-agent"

#@ proxmox-container git
# A key with a line that would answer a question with yes. The terminal shows the first lines of a paste itself.
reset_system
use_proxmox
fake_gpg
PATH="$command_path" GNUPGHOME="$test_folder/root/home/me/.gnupg" gpg --batch --import "$test_folder/gpg-locked"
pasted_key=$'-----BEGIN PRIVATE KEY-----\n\nSECRETPART1\ny\nSECRETPART2'
paste_error="ERROR.*That is a key, not an answer"
# Usage: key_lines_shown RUN. Counts the lines with a part of the key that are not the paste itself.
key_lines_shown() {
    grep -v "^SECRETPART[12]" "$runs/$1/output" | grep -c SECRETPART
}

test_case "pasted key: the container script drops the whole paste"
# At the questions for an SSH key file and a GPG key file, without and with the last line of a key. The row for a file is the second one
# in both lists. The last answer makes no container.
mkdir -p "$test_folder/root/home/me/.ssh"
ssh-keygen -q -t ed25519 -N '' -f "$test_folder/root/home/me/.ssh/offered-key"
TERM=dumb answer_script container proxmox-container.sh \
    "||y|2||$pasted_key||y|2|$pasted_key"$'\n-----END PRIVATE KEY-----'"|$test_folder/gpg-locked|n" \
    $required_options --git-name A --git-email a@b.c --no-git-use-github-ssh $container_options $skip_options --auto-updates-no-reboot
check container "each paste is refused once" shows_times 2 "$paste_error"
check container "the next answers go to the right questions" shows "^  GPG key  *AAAA000000000001, Fake User"
check container "the no at the end counts, so no container is made" not called_like "pct create"
check container "no line of the key is in what the script says" equals 0 "$(key_lines_shown container)"
check container "no line of the key is in the state file" equals 0 "$(grep -c SECRETPART "$runs/container/state_file")"
check container "the terminal is as before" shows "TTY SAME"

test_case "pasted key: git.sh drops the whole paste"
rm -r "$test_folder/root/home/me/.gnupg"
TERM=dumb answer_script git git.sh "|2|$pasted_key|$test_folder/gpg-plain|A B|2|a@b.c|y"
check git "exit code 0" has_exit_code 0
check git "the paste is refused once" shows_times 1 "$paste_error"
check git "no line of the key is in what the script says" equals 0 "$(key_lines_shown git)"
check git "no line of the key is in the state file" equals 0 "$(grep -c SECRETPART "$runs/git/state_file")"
check git "the terminal is as before" shows "TTY SAME"
