#!/bin/bash
# Test cases: setting up a machine, new or set up already. Run them with tests/run.sh --step setup or tests/run.sh setup-machine.
#
# See the section Tests in AGENTS.md for how to write a case, and tests/lib/checks.sh for an example. A block starts with a "#@ name" line
# that names the scripts it covers. It has a shell and a fake system of its own, so it uses nothing from another block.
# What is above the first block is loaded before each of them.

all_steps=$(sed -n "s/^all_steps='\(.*\)'$/\1/p" "$SETUP_FOLDER/setup-machine.sh")
home_folder=$test_folder/root/home/me

# Usage: fake_users [USER...]. The machine has root and these normal users.
fake_users() {
    printf '%s\n' "root:x:0:0::$test_folder/root/home/root:/bin/sh" > "$test_folder/users"
    for user_name in "$@"; do
        echo "$user_name:x:1000:1000::$test_folder/root/home/$user_name:/bin/bash" >> "$test_folder/users"
    done
    fake getent '
        [ "$1" = passwd ] || { echo "${2:-sudo}:x:9:"; exit; }
        [ $# -gt 1 ] || { cat "$TEST_FOLDER/users"; exit; }
        # The owner of the test folder, for --state-dir.
        case $2 in [0-9]*) echo "me:x:$2:$2::/:/bin/sh"; exit ;; esac
        grep "^$2:" "$TEST_FOLDER/users"'
}

# Usage: fake_step STEP [COMMANDS]. The download of STEP is then the real script with another main. That one writes down its options and
# what it got from the environment, and then runs COMMANDS.
fake_step() {
    {
        sed '$d' "$SETUP_FOLDER/$1.sh"
        echo "main() {"
        echo "    echo \"$1 options: \$*\" >> '$test_folder/calls'"
        echo "    echo \"$1 got: \${SUDO_USER-no caller} \${NVM_DIR-no nvm} \$HOME\" >> '$test_folder/calls'"
        echo "    echo \"$1 is in a run of: \${FEBKOSQ8_SETUP_STEPS-}\" >> '$test_folder/calls'"
        echo "    ${2:-:}"
        echo "}"
        echo 'main "$@"'
    } > "$test_folder/steps/$1.sh"
}

# The address of each step gives what fake_step made. With flag.no-download.STEP.sh the download fails.
fake_all_steps() {
    mkdir -p "$test_folder/steps"
    # The sh of macOS is an old bash that cannot read every script. The other tests use dash too.
    fake sh 'exec dash "$@"'
    for step_name in $all_steps; do fake_step "$step_name"; done
    fake curl '
        case "$*" in */common.sh*|*/questions.sh*|*/keys.sh*|*/gpg.sh*) . "$STORE/bin/curl.fake"; exit ;; esac
        while [ "$1" != -o ]; do shift; done
        [ ! -f "$TEST_FOLDER/flag.no-download.${3##*/}" ] || { echo "curl: (22) error: 404" >&2; exit 22; }
        cat "$TEST_FOLDER/steps/${3##*/}" > "$2"'
}

# Usage: steps_run RUN. The steps that ran, in order, on one line.
steps_run() {
    sed -n 's/ options: .*//p' "$runs/$1/calls" | paste -sd ' ' -
}

# Usage: options_of RUN STEP. The options that a step got.
options_of() {
    sed -n "s/^$2 options: //p" "$runs/$1/calls"
}

# Usage: check_step_options STEP... Gives each real script the options that setup-machine.sh has for it, and behind those one that it must
# refuse. A script stops at the first option that it does not know, so that must be the last one.
check_step_options() {
    local step_name wrong_option step_options
    reset_system
    fake_users me
    fake_all_steps
    fake xfce4-session ':'
    test_case "setup-machine: these scripts know the options they get: $*"
    run_script options setup-machine.sh --defaults --verbose --state-dir "$test_folder/logs" --user me \
        --steps "$(printf '%s\n' "$*" | tr ' ' ,)"
    check options "all of them run" has_exit_code 0
    for step_name in "$@"; do
        read -r -a step_options <<< "$(options_of options "$step_name")"
        # One that does not get --defaults must be one that refuses it.
        case " ${step_options[*]} " in *' --defaults '*) wrong_option=--no-such-option ;; *) wrong_option=--defaults ;; esac
        run_script "real-$step_name" "$step_name.sh" "${step_options[@]}" "$wrong_option"
        check "real-$step_name" "$step_name refuses only $wrong_option" shows "Unknown option: '$wrong_option'"
    done
}

# Usage: find_steps RUN. Prints what the table would show, as STEP: FOUND, NOTE, and which steps start ticked.
find_steps() {
    run_function "$1" setup-machine.sh "
        user=me user_home='$home_folder' user_shell=/bin/sh
        look_around
        printf '%s' \"\$rows\" | awk -F '\t' '{ print \$1 \": \" \$2 (\$3 == \"\" ? \"\" : \", \" \$3) }'
        echo \"Ticked: \$ticked\""
}

# The machine has all tools of base-system. The fakes that every case has are curl and sudo.
fake_tools() {
    local tool_name
    for tool_name in vim wget gpg ping htop unzip jq rsync tmux dig; do fake "$tool_name" ':'; done
}

# The last thing that a run did to the rows that scroll was to take all of them.
whole_screen_scrolls() {
    equals "[r" "$(tr '\033' '\n' < "$run_folder/output.raw" | grep -Eo '^\[([0-9]+;[0-9]+)?r' | tail -1)"
}

#@ setup-machine
reset_system
fake_users me
own_fakes
rm "$test_folder"/bin/{sshd,ufw,docker,cloudflared,fail2ban-client}
test_case "setup-machine: on a bare machine without an SSH server only base-system starts ticked"
find_steps bare
check bare "each step is not found, with the reason why it is not ticked" equals \
"base-system: Not set up, Missing: vim, wget, gpg, ...
create-user: Set up, not by our script, Makes or changes a user
latest-git: Not set up
git: Not set up
tailscale: Not set up
harden-ssh: Not set up, Needs an SSH server
firewall: Not set up, Needs an SSH server
fail2ban: Not set up, Needs an SSH server
shell-profile: Not set up
node: Not set up
docker: Not set up
cloudflared: Not set up
login-messages: Not set up, Needs an SSH server
vscode-tunnel: Not set up
remote-desktop: Not set up, Needs a desktop
quiet-messages: Not set up
auto-updates: Not set up
Ticked: base-system" "$(cat "$runs/bare/output")"

test_case "setup-machine: base-system is not set up when a tool is missing"
fake_tools
rm "$test_folder"/bin/{htop,jq}
find_steps two-missing
check two-missing "the note names both" shows '^base-system: Not set up, Missing: htop, jq$'
check two-missing "it starts ticked all the same" shows '^Ticked: base-system$'

#@ setup-machine
reset_system
fake_users me
etc_folder=$test_folder/root/etc
mkdir -p "$etc_folder/apt/sources.list.d" "$home_folder/.local/bin"
touch "$etc_folder/sudoers.d/90-me" "$etc_folder/ssh/sshd_config.d/00-harden-ssh.conf" "$etc_folder/fail2ban/jail.d/zz-sshd.local" \
    "$etc_folder/ssh/sshd_config.d/10-login-messages.conf" "$etc_folder/apt/apt.conf.d/52auto-updates" "$home_folder/.local/bin/code"
echo '# Written by latest-git.sh' > "$etc_folder/apt/sources.list.d/debian-backports.sources"
echo '# fus: network forwarding for Tailscale' > "$etc_folder/sysctl.d/99-tailscale.conf"
echo '# Written by cloudflared.sh from here' > "$etc_folder/apt/sources.list.d/cloudflared.list"
echo '#session optional pam_motd.so' > "$etc_folder/pam.d/sshd"
printf '%s\n' '# <--Febkosq8 .bashrc - start-->' '# fus: node settings - start' > "$home_folder/.bashrc"
HOME=$home_folder git config --global user.name me
# As the real one, Git stops in a folder that the user cannot read, such as /root. Here that is every folder but the home folder.
real_git=$(command -v git)
fake git '
    [ "$PWD" = "'"$home_folder"'" ] || { echo "fatal: error reading .git" >&2; exit 128; }
    exec '"$real_git"' "$@"'
touch "$test_folder/flag.firewall-on"
printf "ufw %s comment 'fus: %s'\n" 'allow 22/tcp' 'SSH over eth0' 'allow 3389/tcp' 'Remote Desktop over eth0' \
    > "$test_folder/flag.firewall-rules"
test_case "setup-machine: every step that our scripts set up is found and starts ticked"
fake_tools
fake xfce4-session ':'
find_steps ours
check ours "the marks of our scripts are found" equals \
"base-system: Set up, Updates all packages
create-user: Set up by our script
latest-git: Set up by our script
git: Set up
tailscale: Set up by our script
harden-ssh: Set up by our script, Ends root, password login
firewall: Set up by our script
fail2ban: Set up by our script
shell-profile: Set up
node: Set up by our script
docker: Set up
cloudflared: Set up by our script
login-messages: Set up by our script
vscode-tunnel: Set up by our script
remote-desktop: Set up by our script
quiet-messages: Set up
auto-updates: Set up by our script
Ticked: $all_steps" "$(cat "$runs/ours/output")"

test_case "setup-machine: a firewall that is off is not ticked, also when our script made its rules"
rm "$test_folder/flag.firewall-on"
find_steps firewall-off
check firewall-off "the row says why" shows '^firewall: Set up by our script, UFW is off$'
check firewall-off "the firewall has no tick" not shows '^Ticked: .* firewall '

#@ setup-machine
reset_system
fake_users me
etc_folder=$test_folder/root/etc
printf 'Port 2222\nBanner /etc/issue.net\n' >> "$etc_folder/ssh/sshd_config"
touch "$etc_folder/fail2ban/jail.local" "$test_folder/flag.firewall-on"
echo 'ufw allow 2222/tcp' > "$test_folder/flag.firewall-rules"
fake apt-config "echo 'APT::Periodic::Unattended-Upgrade \"1\";'"
fake tailscale ':'
fake xrdp ':'
fake xfce4-session ':'
fake node ':'
test_case "setup-machine: what was set up by hand is found and starts ticked, but not Node.js from elsewhere"
find_steps by-hand
check by-hand "SSH with an own port" shows '^harden-ssh: Set up, not by our script'
check by-hand "an own firewall rule" shows '^firewall: Set up, not by our script$'
check by-hand "own Fail2Ban settings" shows '^fail2ban: Set up, not by our script$'
check by-hand "an own banner" shows '^login-messages: Set up, not by our script$'
check by-hand "updates of the system itself" shows '^auto-updates: Set up, not by our script$'
check by-hand "Node.js without nvm" shows '^node: Set up, not by our script, Node.js is from elsewhere$'
check by-hand "create-user and node have no tick" shows \
    '^Ticked: base-system tailscale harden-ssh firewall fail2ban docker cloudflared login-messages remote-desktop auto-updates$'

#@ setup-machine
reset_system
fake_users me
fake_all_steps
fake xfce4-session ':'
mkdir "$test_folder/temporary"
test_case "setup-machine: --defaults runs the steps in a fixed order, as root or as the user"
TMPDIR=$test_folder/temporary NVM_DIR=/root/.nvm SUDO_USER=me run_script every-step setup-machine.sh --defaults --verbose \
    --state-dir "$test_folder/logs" --steps "auto-updates,$(printf '%s\n' "$all_steps" | sed 's/ auto-updates$//; s/ /,/g')"
check every-step "exit code 0" has_exit_code 0
check every-step "every step runs once, in our order" equals "$all_steps" "$(steps_run every-step)"
check every-step "a root step keeps the sudo caller" called_like '^firewall got: me '
check every-step "a user step gets nothing from root" called "git got: no caller no nvm $home_folder"
check every-step "a user step gets no state folder of root" not called_like '^git options: .*--state-dir'
check every-step "a root step gets the state folder" called_like '^firewall options: .*--state-dir'
check every-step "the sign-in of the tunnel waits" called_like '^vscode-tunnel options: .*--vscode-tunnel-sign-in-later'
check every-step "a warning that SSH logins with a password end" shows 'WARN.*turns root login and password login off'
check every-step "a line about tmux and the way back" shows "WARN.*tmux attach"
check every-step "a root step knows all steps of the run" called "firewall is in a run of: $all_steps"
check every-step "a user step knows them too" called "git is in a run of: $all_steps"
check every-step "at the end it says once how to test SSH, and then to log in again" equals \
"Keep this session open. Test from a new terminal: ssh -p 22 me@<address>
Log out and in again, or open a new SSH session, to use the new settings." \
    "$(sed -n 's/.*\[WARN\].* \(Keep this session\)/\1/p; s/.*\[WARN\].* \(Log out and in\)/\1/p' "$runs/every-step/output")"
check every-step "no top of the screen without a terminal" not shows "^Host 'proxmox'"
check every-step "no temporary file stays" equals '' "$(ls "$test_folder/temporary")"

# In three blocks, as those run side by side. Together they are every step.
#@ setup-machine
# shellcheck disable=SC2046 # One word for each step.
check_step_options $(printf '%s\n' $all_steps | awk 'NR % 3 == 0')

#@ setup-machine
# shellcheck disable=SC2046 # One word for each step.
check_step_options $(printf '%s\n' $all_steps | awk 'NR % 3 == 1')

#@ setup-machine
# shellcheck disable=SC2046 # One word for each step.
check_step_options $(printf '%s\n' $all_steps | awk 'NR % 3 == 2')

#@ setup-machine
reset_system
fake_users me
fake_all_steps
fake_step git 'echo "git update variable: $FEBKOSQ8_NO_SYSTEM_UPDATE" >> "'"$test_folder"'/calls"; exit 7'
touch "$test_folder/flag.no-download.tailscale.sh"
sed -i.whole '$d' "$test_folder/steps/docker.sh"
test_case "setup-machine: a step that fails or cannot be downloaded does not stop the others"
SUDO_USER=me run_script failures setup-machine.sh --defaults --no-system-update --no-state-file --steps git,tailscale,docker,cloudflared
check failures "exit code 1" has_exit_code 1
check failures "only whole scripts run, and the last one too" equals 'git cloudflared' "$(steps_run failures)"
check failures "the table has the failed step" shows "^git  *Failed  *[0-9ms ]*  Exit code '7'$"
check failures "the table has the step without a download" shows '^tailscale  *Failed .*No download$'
check failures "the table has the step that went well" shows '^cloudflared  *Done '
check failures "a command for only the failed steps" shows \
    'setup-machine.sh | sudo sh -s -- --steps git,tailscale,docker --user me --no-system-update --defaults --no-state-file$'
check failures "a step that runs as the user gets --no-system-update as a variable" called "git update variable: 1"
check failures "no step that needs it worked, so nothing about the session" not shows "Keep this session open\|Log out and in again"
check failures "the steps leave no state file either" equals '--defaults --no-state-file' "$(options_of failures git)"

#@ setup-machine
reset_system
fake_users me ubuntu
fake_all_steps
arrow_down=$'\e[B'
test_case "setup-machine: the questions choose the user and the steps, and lead back to the table"
# The second user. Then only base-system, back to the table, and latest-git with it. The three programs that lost their tick stay.
# The last Enter is for Quit.
answer_script asked setup-machine.sh "2|c |\$|$arrow_down$arrow_down |||||" --no-system-update
check asked "exit code 0" has_exit_code 0
check asked "the top of the screen has the name and version" shows "^Machine setup $(version_of setup-machine.sh)$"
check asked "the line below it has the machine and the user" shows "^Host 'proxmox'  /  <none>  /  User 'me'$"
check asked "that is not in the state file" not state_file_has "^Host 'proxmox'"
check asked "the ticked steps run" equals 'base-system latest-git' "$(steps_run asked)"
check asked "base-system gets no --defaults, but --no-system-update" equals '--no-system-update' "$(options_of asked base-system)"
check asked "latest-git does not have that option" equals '' "$(options_of asked latest-git)"
check asked "the review page says that the update is skipped" shows "^  Skip  *system update  *Installed packages keep their version"
check asked "it says that latest-git still updates Git" shows "^  Take care  *latest-git  *It still updates Git"
check asked "nothing says that all is updated" not shows "Updates all packages\|Updates the system"

#@ setup-machine
# The fakes have Fail2Ban, Docker and cloudflared.
reset_system
fake_users me
fake_all_steps
fake_step cloudflared 'exit 3'
test_case "setup-machine: a program that lost its tick is uninstalled after a yes"
answer_script unticked setup-machine.sh 'c |n|y|y|y|' --no-state-file
check unticked "exit code 1, as one failed" has_exit_code 1
check unticked "the default is no" shows "'docker' is set up here but not ticked. Uninstall it? .*(y/N): "
check unticked "the ticked step runs first, and the one with a no does not run" \
    equals 'base-system docker cloudflared' "$(steps_run unticked)"
check unticked "a ticked step is not uninstalled" equals '--no-state-file' "$(options_of unticked base-system)"
check unticked "the script of the program removes it" equals '--uninstall --no-state-file' "$(options_of unticked docker)"
check unticked "the table says what was done" shows '^uninstall docker  *Done '
check unticked "the command for the rest uninstalls too" shows 'sh -s -- --uninstall cloudflared --user me --no-state-file$'

#@ setup-machine
reset_system
fake_users me
fake_all_steps
own_fakes
fake sh 'exec dash "$@"'
fake_step docker "rm '$test_folder/bin/docker'"
fake_step cloudflared 'exit 3'
arrow_down=$'\e[B'
arrow_right=$'\e[C'
test_case "setup-machine: back to the menu after a run"
# Docker and cloudflared go. In the menu all ticks are cleared again, and nothing more is uninstalled.
answer_script back-failed setup-machine.sh "c|n|y|y|y|$arrow_down|c|n|n" --no-state-file
check back-failed "exit code 1 of the run, as cloudflared failed" has_exit_code 1
check back-failed "Docker is set up in the first list" shows '^    \[x\] docker  *Set up$'
check back-failed "it is not in the second one" shows '^    \[ \] docker  *Not set up$'
check back-failed "nothing runs twice" equals 'docker cloudflared' "$(steps_run back-failed)"
answer_script back-canceled setup-machine.sh "c |n|n|y|$arrow_down||$arrow_right" --no-state-file
check back-canceled "exit code 0 of the run, also after Cancel" has_exit_code 0
check back-canceled "Cancel runs nothing" equals 'base-system' "$(steps_run back-canceled)"
check back-canceled "the user is the same one" shows "INFO.*User for the steps without root: 'me', the same as before\.$"
# A machine with only root, where create-user adds a user. In the menu, node is then for that user.
fake_users
fake_step create-user "echo 'new:x:1000:1000::$home_folder:/bin/bash' >> '$test_folder/users'"
to_node=$arrow_down$arrow_down$arrow_down$arrow_down$arrow_down$arrow_down$arrow_down$arrow_down$arrow_down
answer_script back-new-user setup-machine.sh "c$arrow_down |n|n|y|$arrow_down|c$to_node |n|n|y|" --no-state-file
check back-new-user "both steps run" equals 'create-user node' "$(steps_run back-new-user)"
check back-new-user "the menu says who the user is now" shows "INFO.*User for the steps without root: 'new', the only normal user\.$"
check back-new-user "the step runs as that user" shows "RUN.*As user 'new': sh node\.sh"

#@ setup-machine
reset_system
fake_users me
fake_all_steps
fake_step docker 'exit 4'
mkdir -p "$test_folder/root/var/lib/docker"
test_case "setup-machine: the data of Docker has its own question, right after the yes"
# Fail2Ban stays and Docker goes. Then comes its data, before the question about cloudflared.
answer_script data-kept setup-machine.sh 'c|n|y||n|y|' --no-state-file
check data-kept "the default is to keep it" shows "Keep the images, containers and volumes of Docker and its containerd?.*(Y/n): "
check data-kept "Enter keeps it" equals '--uninstall --no-state-file' "$(options_of data-kept docker)"
check data-kept "the review page names no data" not shows '^  Delete'
answer_script data-deleted setup-machine.sh 'c|n|y|n|n|y|' --no-state-file
check data-deleted "the review page has the uninstall" shows '^  Uninstall  *docker  *All containers stop$'
# The path of the test folder is long, so the first cell can go on below itself.
check data-deleted "the review page has the data" shows '^  Delete.*  docker  */'
check data-deleted "after a no the script of Docker deletes it" \
    equals '--uninstall --delete-data --no-state-file' "$(options_of data-deleted docker)"
check data-deleted "the command for the rest deletes it too" \
    shows 'sh -s -- --uninstall docker --delete-data docker --user me --no-state-file$'

test_case "setup-machine: --delete-data"
run_script data-option setup-machine.sh --defaults --no-state-file --uninstall docker,node --delete-data node
check data-option "the step in it gets the option" \
    equals '--defaults --uninstall --delete-data --no-state-file' "$(options_of data-option node)"
check data-option "the other one does not" equals '--defaults --uninstall --no-state-file' "$(options_of data-option docker)"
run_script data-alone setup-machine.sh --defaults --uninstall node --delete-data docker
check data-alone "exit code 1" has_exit_code 1
check data-alone "an error when Docker is not uninstalled" shows "ERROR.*'docker' is in --delete-data, so it must be in --uninstall too"
run_script no-data setup-machine.sh --defaults --uninstall fail2ban --delete-data fail2ban
check no-data "an error for a step without data" shows "ERROR.*The step 'fail2ban' has no data to delete"

#@ setup-machine
reset_system
fake_users me
fake_all_steps
echo 'Banner /etc/issue.net' >> "$test_folder/root/etc/ssh/sshd_config"
fake apt-config "echo 'APT::Periodic::Unattended-Upgrade \"1\";'"
echo '#session optional pam_motd.so' > "$test_folder/root/etc/pam.d/sshd"
test_case "setup-machine: settings that our script did not make are not offered to uninstall"
# No to Fail2Ban, Docker and cloudflared. Then only quiet-messages comes, as that leaves no mark.
answer_script not-ours setup-machine.sh 'c|n|n|n|y|y|' --no-state-file
check not-ours "exit code 0" has_exit_code 0
check not-ours "only quiet-messages is uninstalled" equals 'quiet-messages' "$(steps_run not-ours)"
check not-ours "no question about the banner or the updates" not shows "'\(login-messages\|auto-updates\)' is set up here but"

#@ setup-machine
reset_system
fake_users me
fake_all_steps
test_case "setup-machine: nothing ticked and nothing uninstalled"
answer_script nothing setup-machine.sh 'c|n|n|n' --no-state-file
check nothing "exit code 0" has_exit_code 0
check nothing "it says that there is nothing to do" shows 'INFO.*there is nothing to do'
check nothing "no step runs" equals '' "$(steps_run nothing)"

test_case "setup-machine: --uninstall"
run_script given setup-machine.sh --defaults --no-state-file --uninstall docker,node
check given "exit code 0" has_exit_code 0
check given "only these run, in our order" equals 'node docker' "$(steps_run given)"
check given "the one of the user runs as the user" called "node got: no caller no nvm $home_folder"
check given "it gets the option" equals '--defaults --uninstall --no-state-file' "$(options_of given node)"
run_script cannot setup-machine.sh --defaults --uninstall harden-ssh
check cannot "an error for a step that cannot be uninstalled" shows "ERROR.*The step 'harden-ssh' cannot be uninstalled"
run_script both setup-machine.sh --defaults --steps node --uninstall node
check both "an error for a step in both options" shows "ERROR.*'node' is in --steps and in --uninstall"

#@ setup-machine
# An arrow up from the first row goes to the last one, so the third is on remote-desktop. GNOME 49 is no desktop that xRDP can open.
reset_system
fake_users me
fake_all_steps
fake gnome-session ':'
fake gnome-shell 'echo "GNOME Shell 49.1"'
fake xrdp ':'
to_remote_desktop=$'\e[A\e[A\e[A'
without_remote_desktop=${all_steps/ remote-desktop/}
test_case "setup-machine: remote-desktop cannot be ticked without a desktop"
answer_script no-desktop setup-machine.sh "a$to_remote_desktop |y|"
check no-desktop "exit code 0" has_exit_code 0
check no-desktop "the row is off limits" shows '^  > \[-\] remote-desktop  *Set up, not by our script$'
check no-desktop "the line below it says why" shows '^        Opens the desktop from another computer (Needs a desktop)$'
check no-desktop "the review page warns about the login" shows '^  Take care  *harden-ssh  *It turns root login and password login off'
check no-desktop "Select all and Space leave it out" equals "$without_remote_desktop" "$(steps_run no-desktop)"
TERM=dumb answer_script numbers setup-machine.sh 'none|15||n|n|n' --no-state-file
check numbers "its number does nothing, so nothing is ticked" shows 'INFO.*No step is ticked'
run_script no-questions setup-machine.sh --defaults
check no-questions "--defaults leaves it out" not called_like '^remote-desktop options'
run_script given setup-machine.sh --defaults --steps docker,remote-desktop
check given "--steps: exit code 1" has_exit_code 1
check given "--steps: the reason of remote-desktop.sh" \
    shows "ERROR.*'remote-desktop' cannot run here: no desktop was found that xRDP can open\. Install xfce or kde first"
check given "--steps: no step runs" equals '' "$(steps_run given)"

test_case "setup-machine: remote-desktop can be ticked with a desktop"
fake xfce4-session ':'
answer_script with-desktop setup-machine.sh "c$to_remote_desktop |n|n|n|y|" --no-state-file
check with-desktop "exit code 0" has_exit_code 0
check with-desktop "it runs" equals remote-desktop "$(steps_run with-desktop)"

#@ setup-machine
reset_system
fake_users me ubuntu
fake_all_steps
test_case "setup-machine: Ctrl-C in a step stops all of it"
fake_step latest-git "printf '==> Ready: '; read -r reply </dev/tty"
SUDO_USER=me answer_script stopped setup-machine.sh $'|\x03' --steps base-system,latest-git,docker
check stopped "exit code 130" has_exit_code 130
check stopped "the step after it does not run" equals 'base-system latest-git' "$(steps_run stopped)"
check stopped "the table says which one was stopped" shows '^latest-git  *Stopped'
check stopped "the table says which one did not run" shows '^docker  *Not run'
check stopped "a line says where it stopped" shows 'You stopped this with Ctrl-C .*step 2 of 3 (latest-git)'
check stopped "a command for the steps that are left" shows '--steps latest-git,docker'
check stopped "the status line was there" screen_drew " Step 2 of 3: Latest-git \\($time_spent\\) \\| Total $time_spent"
check stopped "the whole screen scrolls again" whole_screen_scrolls

test_case "setup-machine: no as the last answer changes nothing"
# The y inside another word is no answer.
answer_script refused setup-machine.sh 'maybe|n' --steps docker
check refused "exit code 1" has_exit_code 1
check refused "the state file has the answer" state_file_has "Answer to \"Run '1' step now?\": n (default: y)$"
check refused "the last line says that nothing was changed" shows 'You stopped this .*Nothing was changed\.$'
check refused "no step runs" equals '' "$(steps_run refused)"
check refused "the status line was there" screen_drew " Questions \\($time_spent\\) \\| Total $time_spent"
check refused "the whole screen scrolls again" whole_screen_scrolls

test_case "setup-machine: Ctrl-C at the yes/no question puts the terminal back"
answer_script stopped-at-question setup-machine.sh $'\x03' --steps docker
check stopped-at-question "exit code 130" has_exit_code 130
check stopped-at-question "a line says Ctrl-C" shows 'You stopped this with Ctrl-C .*Nothing was changed\.$'
check stopped-at-question "the terminal has its old settings" shows "^TTY SAME"
check stopped-at-question "the whole screen scrolls again" whole_screen_scrolls

#@ setup-machine
# A list of 35 rows fits on the 40 rows of the terminal with its question, its keys and the status line. One of 36 would need the last row.
reset_system
fake_users me
fake_all_steps
fake_step docker "load_shared common.sh questions.sh
    state_start --no-state-file
    defaults=0
    ask 'Name' '' check_anything
    echo \"docker answer: \$answer\" >> '$test_folder/calls'
    choose 'Short list' 1 \"\$(awk 'BEGIN { while (++row <= 35) print row }')\"
    choose 'Long list' 1 \"\$(awk 'BEGIN { while (++row <= 36) print row }')\""
test_case "setup-machine: the status line stays while a step asks, and the step keeps off its row"
# The \1 is a pause, until the status line is drawn again.
answer_script step-asks setup-machine.sh $'|we\1b|\1|2' --steps docker --user me
drawing=$'\e[^=]*'" Step 1 of 1: Docker \\($time_spent\\) \\| Total $time_spent"$'\e8'
check step-asks "exit code 0" has_exit_code 0
check step-asks "it is drawn in the middle of an answer" screen_drew "Name.*: .*we$drawing.*b"
check step-asks "that answer arrives whole" called "docker answer: web"
check step-asks "a list that fits above it works with the arrow keys" not shows "Short list. Number from"
check step-asks "a list that would need its row gets numbers" shows "Long list. Number from 1 to '36' \[1\]: 2$"
check step-asks "the whole screen scrolls again" whole_screen_scrolls
check step-asks "the terminal has its old settings" shows "^TTY SAME"
check step-asks "it is not in the state file" not state_file_has " Step 1 of 1: Docker (\| Questions ("

#@ setup-machine
reset_system
fake_users me ubuntu
fake_all_steps
test_case "setup-machine: a wrong option stops it before any step runs"
run_script unknown-step setup-machine.sh --defaults --steps docker,no-such-step
check unknown-step "exit code 1" has_exit_code 1
check unknown-step "an error that names the step" shows "ERROR.*There is no step 'no-such-step'"
check unknown-step "no step runs" equals '' "$(steps_run unknown-step)"
run_script unknown-user setup-machine.sh --defaults --user nobody-here
check unknown-user "an error for a user who does not exist" shows "ERROR.*User 'nobody-here' does not exist"
run_script two-users setup-machine.sh --defaults
check two-users "an error when the user is not clear" shows 'ERROR.*more than one normal user: me ubuntu\. .*--user'
check two-users "no step runs then" equals '' "$(steps_run two-users)"

test_case "setup-machine: --help shows the options"
run_script help setup-machine.sh --help
check help "exit code 0" has_exit_code 0
check help "the options are there" shows '^Usage: setup-machine.sh .*--steps <stepName>,<stepName>.*--user <userName>'

test_case "setup-machine: it does not run on a Proxmox host"
fake pveversion ':'
run_script proxmox-host setup-machine.sh --defaults --user me
check proxmox-host "exit code 1" has_exit_code 1
check proxmox-host "an error that says so" shows 'ERROR.*this is a Proxmox host'
check proxmox-host "no step runs" equals '' "$(steps_run proxmox-host)"
