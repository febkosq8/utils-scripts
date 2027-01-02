#!/bin/bash
# Test cases: base system, users and updates, and the shared files.
# Run them with tests/run.sh --step base, or only those of one script with tests/run.sh NAME.
#
# See the section Tests in AGENTS.md for how to write a case, and tests/lib/checks.sh for an example. A block starts with a "#@ name"
# line that names the scripts it covers. It has a shell and a fake system of its own, so it uses nothing from another block.
# What is above the first block is loaded before each of them.

new_user_keys="$test_folder/root/home/new/.ssh/authorized_keys"
authorized_keys="$test_folder/root/home/me/.ssh/authorized_keys"
bashrc="$test_folder/root/home/me/.bashrc"
apt_update_settings="$test_folder/root/etc/apt/apt.conf.d/52auto-updates"

# ---- Runs of something that is not a script of its own ----

# Usage: run_command RUN COMMAND... Runs a command with the fakes, and keeps the same as run_script.
run_command() {
    start_run "$1" "$1"
    PATH="$command_path" "${@:2}" > "$run_folder/output" 2>&1 </dev/null
    exit_code=$?
    end_run
}

# Usage: run_in_shell RUN SHELL 'COMMANDS'. SHELL is bash or zsh.
run_in_shell() {
    local shell_command=(bash -O expand_aliases)
    [ "$2" != zsh ] || shell_command=(zsh -f)
    run_command "$1" "${shell_command[@]}" -c "$3"
}

# Gives sudo the rules in sudoers.d of the fake system: it lists those of the user and of the group trusted, in the order of the file names.
# Every user is in that group. Such a look does not go to calls, as it changes nothing.
fake_sudo_rules() {
    fake sudo '
        [ "$1 $2 $3" = "-n -l -U" ] || { echo "sudo $*" >> "$TEST_FOLDER/calls"; exit 0; }
        LC_ALL=C
        rules=$(cat "$TEST_FOLDER"/root/etc/sudoers.d/* 2>/dev/null | sed -nE "s/^($4|%trusted) ALL=(\([^)]*\)) /    \2 /p")
        defaults=$(cat "$TEST_FOLDER"/root/etc/sudoers.d/* 2>/dev/null | sed -nE "s/^Defaults(:$4)? //p" | paste -sd , -)
        printf "Matching Defaults entries for %s on proxmox:\n    env_reset, %s\n\n" "$4" "$defaults"
        [ -n "$rules" ] || { echo "User $4 is not allowed to run sudo on proxmox."; exit 1; }
        printf "User %s may run the following commands on proxmox:\n%s\n" "$4" "$rules"'
}

# Every user has full sudo already, with a password.
give_sudo_with_password() {
    fake_sudo_rules
    echo "%trusted ALL=(ALL) ALL" > "$test_folder/root/etc/sudoers.d/50-group"
}

# Usage: give_plugin_packages NAME... Puts the file of a zsh plugin where its package has it, so the script does not download it.
give_plugin_packages() {
    local plugin_name
    for plugin_name in "$@"; do
        mkdir -p "$test_folder/root/usr/share/$plugin_name"
        echo "echo package-$plugin_name" > "$test_folder/root/usr/share/$plugin_name/$plugin_name.zsh"
    done
}

# A git that gives the zsh plugins with the commits that the script wants. flag.wrong-commit gives another one, and with flag.no-network
# the download fails.
fake_plugin_git() {
    sed -n 's/^\([a-z]*\)_commit=/\1 /p' "$test_folder/scripts/shell-profile.sh" > "$test_folder/plugin-commits"
    fake timeout 'shift; exec "$@"'
    fake git '
        echo "git $*" >> "$TEST_FOLDER/calls"
        case "$*" in
            init*) mkdir -p "$3/.git" ;;
            *fetch*)
                [ ! -f "$TEST_FOLDER/flag.no-network" ] || exit 128
                echo "echo github-${2##*/}" > "$2/${2##*/}.zsh"
                ;;
            *rev-parse*)
                [ ! -f "$TEST_FOLDER/flag.wrong-commit" ] || { echo 0123456789; exit 0; }
                sed -n "s/^${2##*-} //p" "$TEST_FOLDER/plugin-commits"
                ;;
        esac'
}

# Usage: load_plugins RUN. Runs the part of zshrc.zsh that loads the plugins. Each plugin prints where it came from.
load_plugins() {
    sed -n '/^# Plugins/,/^unset plugin/p' "$SETUP_FOLDER/zshrc.zsh" |
        sed "s#/usr/share#$test_folder/root/usr/share#g" > "$test_folder/plugin-lines"
    HOME="$test_folder/root/home/me" run_in_shell "$1" zsh ". '$test_folder/plugin-lines'"
}

# ---- More that a check can look at ----

# Usage: count_lines FILE TEXT. The number of lines with TEXT in it.
count_lines() {
    grep -cF -e "$2" "$1"
}

# ---- All setup scripts ----

# Usage: check_help SCRIPT...
check_help() {
    local script
    reset_system
    test_case "--help changes nothing: $1 to ${*: -1}"
    for script in "$@"; do
        run_script "$script" "$script.sh" --help
        check "$script" "$script.sh: exit code 0" has_exit_code 0
        check "$script" "$script.sh: a usage line" shows "^Usage: $script.sh "
        check "$script" "$script.sh: no system command is called" not called_like .
    done
    check none "no state file for root" not test -e "$state_folder"
    check none "no state file in the folder of XDG_STATE_HOME" not test -e "$test_folder/xdg"
}

# Usage: check_no_state_file SCRIPT...
check_no_state_file() {
    local script
    reset_system
    test_case "--no-state-file in a failed run: $1 to ${*: -1}"
    for script in "$@"; do
        run_script "$script" "$script.sh" --no-state-file --wrong
        check "$script" "$script.sh: exit code 1" has_exit_code 1
        check "$script" "$script.sh: only the wrong option is refused" shows "Unknown option: '--wrong"
        check "$script" "$script.sh: the failure is the last line" \
            last_line_shows "\[ERROR\] \[core\] Failed after '$time_spent', exit code '1'\.$"
    done
    check none "no state file for root" not test -e "$state_folder"
    check none "no state file in the folder of XDG_STATE_HOME" not test -e "$test_folder/xdg"
}

# Usage: list_options FILE. The options in the usage text of a script.
list_options() {
    sed -n "/^usage='/,/'\$/p" "$1" | grep -oE -e '--[a-z0-9-]+' | sort -u
}

# Usage: check_container_options SCRIPT... An option that the Proxmox script does not have needs a reason here.
check_container_options() {
    local script option missing_options
    list_options "$SETUP_FOLDER/proxmox/proxmox-container.sh" > "$test_folder/container-options"
    test_case "options of the setup scripts are in the container script: $1 to ${*: -1}"
    check none "the container script has over 60 options" test "$(wc -l < "$test_folder/container-options")" -gt 60
    for script in "$@"; do
        list_options "$SETUP_FOLDER/$script.sh" > "$test_folder/script-options"
        check none "$script.sh: its options are found" test -s "$test_folder/script-options"
        missing_options=
        for option in $(grep -vxFf "$test_folder/container-options" "$test_folder/script-options"); do
            case $option in
                --add-user-public-ssh-keys) ;;  # A new container has no user with keys.
                --node-skip-global-packages) ;;  # A new container has no global packages.
                --git-gpg-signing-key|--git-delete-gpg-key) ;;  # A new container has no GPG key. --git-add-private-gpg-key brings one.
                --ssh-reset-config) ;;  # A new container has the default SSH settings file.
                --full-name) ;;  # It takes the Git name.
                --only-public-ssh-keys) ;;  # The list of keys to tick does it.
                --default-zsh) ;;  # --zsh does it.
                --bash-clear-old-settings|--zsh-clear-old-settings) ;;  # A new container has no settings of your own.
                --no-fail2ban-never-ban-tailscale) ;;  # It is off in a new container.
                --uninstall|--delete-data) ;;  # A new container has nothing to uninstall.
                --tailscale-sign-in-later) ;;  # The to-do script does the sign-in.
                --vscode-tunnel-sign-in-later) ;;  # The to-do script does the sign-in.
                *) missing_options="$missing_options $option" ;;
            esac
        done
        check none "$script.sh: every option is there or has a reason" equals "" "$missing_options"
    done
}

# ---- SSH keys ----

# Usage: make_key NAME [TYPE [COMMENT]]. Makes the private key $test_folder/NAME without a passphrase, and NAME.pub.
make_key() {
    local size=()
    [ "${2-}" != rsa ] || size=(-b 2048)
    rm -f "$test_folder/$1" "$test_folder/$1.pub"
    ssh-keygen -q -t "${2-ed25519}" "${size[@]}" -N '' -C "${3-mine}" -f "$test_folder/$1"
}

# Usage: plain_key NAME. The type and the text of a public key, without its comment.
plain_key() {
    cut -d" " -f1,2 "$test_folder/$1.pub"
}

# Usage: key_text NAME. Only the text of it.
key_text() {
    cut -d" " -f2 "$test_folder/$1.pub"
}

# Makes the keys key-1 to key-4, and $own_line, a line of your own that limits key-2.
make_source_keys() {
    local key_number
    for key_number in 1 2 3 4; do make_key "key-$key_number"; done
    own_line="from=\"10.0.0.1\" $(plain_key key-2) mine"
}

# The addresses that the scripts read keys from in these cases, as they stand above a key.
febkosq8_source=https://github.com/febkosq8/utils-scripts/releases/latest/download/ssh-keys.pub
github_source=https://github.com/octocat.keys
web_source=https://keys.example/k

# Usage: key_block SOURCE LINE [SOURCE LINE]... The block of these scripts in authorized_keys, with these keys in it. For a block of
# add-keys.sh, put keys_writer=add-keys.sh in front.
key_block() {
    echo "# fus: SSH keys - start"
    echo "# Managed by fus: https://github.com/febkosq8/utils-scripts @ v$(version_of "${keys_writer:-create-user.sh}")"
    echo "# Manual changes between the start and end line will be lost at the next sync run."
    echo "# Last sync: $script_time"
    while [ $# -gt 0 ]; do
        printf '# Source: %s\n%s\n' "$1" "$2"
        shift 2
    done
    echo "# fus: SSH keys - end"
}

# Usage: listed_key KEY_NUMBER. The line of this key at each source.
listed_key() {
    echo "$(plain_key "key-$1") listed"
}

# Usage: list_keys SOURCE_FILE KEY_NUMBER... SOURCE_FILE is keys for this repository, github or web.
list_keys() {
    local source_file=$1 key_number
    shift
    for key_number in "$@"; do listed_key "$key_number"; done > "$test_folder/$source_file"
}

# Usage: add_keys_from RUN SOURCE KEY_NUMBER... The source now lists these keys, and its script runs. SOURCE is as for list_keys.
add_keys_from() {
    local run_name=$1 source_file=$2
    shift 2
    list_keys "$source_file" "$@"
    case $source_file in
        keys) run_script "$run_name" add-keys.sh ;;
        github) run_script "$run_name" create-user.sh --user me --github-user octocat --add-github-user-public-ssh-keys ;;
        web) run_script "$run_name" create-user.sh --user me --add-url-public-ssh-keys "$web_source" ;;
    esac
    check "$run_name" "$source_file with key $*: exit code 0" has_exit_code 0
}

# Usage: check_shared_key SOURCE OTHER_SOURCE. Both list key 1, and then the first one drops it.
check_shared_key() {
    reset_system
    test_case "a key that two sources list stays when one drops it: $1, then $2"
    echo "$own_line" > "$authorized_keys"
    add_keys_from added "$1" 1 2
    add_keys_from added-by-other "$2" 1 2 3
    check added-by-other "key 1 is in the file once" equals 1 "$(count_lines "$authorized_keys" "$(key_text key-1)")"
    add_keys_from dropped "$1" 4
    check dropped "key 1 is still there" file_has "$authorized_keys" "$(key_text key-1)"
    check dropped "key 3 is still there" file_has "$authorized_keys" "$(key_text key-3)"
    check dropped "your own line is still the first one" equals "$own_line" "$(head -1 "$authorized_keys")"
    check dropped "key 2 is only on your own line" equals 1 "$(count_lines "$authorized_keys" "$(key_text key-2)")"
}

# Usage: check_limited_rerun SOURCE. A plain key in the block stays next to a limited line of your own, but no plain one is added
# next to it.
check_limited_rerun() {
    reset_system
    test_case "limits on your own lines are neither lifted nor cost a login: reruns of $1"
    : > "$authorized_keys"
    add_keys_from without-limit "$1" 1 2
    echo "$own_line" >> "$authorized_keys"
    cp "$authorized_keys" "$test_folder/keys-before"
    add_keys_from with-limit "$1" 1 2
    check with-limit "a rerun leaves the file as it was" cmp "$test_folder/keys-before" "$authorized_keys"
    echo "$own_line" > "$authorized_keys"
    add_keys_from only-limited "$1" 1 2
    check only-limited "only the other key is added" equals 1 "$(count_lines "$authorized_keys" "$(key_text key-2)")"
}

#@ common questions firewall
reset_system
test_case "common: shared files are shown while they load"
run_script all-files firewall.sh

# Usage: list_load_lines FILE. Only a full UTC time in front of a line is taken off, so another one makes the check fail.
list_load_lines() {
    grep -E "\[core\] (Loading|[0-9]+ of|Loaded) " "$1" | sed -E "s/^\[$time_pattern\] //; s/$time_spent/TIME/"
}

load_lines=$(list_load_lines "$runs/all-files/output")
check all-files "exit code 0" has_exit_code 0
check all-files "the number of files, each file with its version, and the time it took, all with the full UTC time" \
    equals "[INFO] [core] Loading '2' shared files from GitHub.
[INFO] [core] 1 of 2: common.sh $(version_of shared/common.sh)
[INFO] [core] 2 of 2: questions.sh $(version_of shared/questions.sh)
[SUCCESS] [core] Loaded '2' files in 'TIME'." "$load_lines"
check all-files "the same lines in the state file" equals "$load_lines" "$(list_load_lines "$runs/all-files/state_file")"

# One full run shows that the script stops. The other downloads only need the function that loads the files.
reset_system
test_case "common: a file that does not arrive whole stops the script"
touch "$test_folder/flag.no-download.questions.sh"
run_script failed-download firewall.sh
check failed-download "exit code 1" has_exit_code 1
check failed-download "1 error that names the file" shows_times 1 "\[ERROR\] .*questions\.sh"
check failed-download "no line that says the files are loaded" not shows "Loaded "
check failed-download "no system command is called" not called_like .
# Cut off at the last line, so what did arrive is a complete script without an error in it, and in the middle.
run_function each-file firewall.sh '
    load_with() {
        rm -f "$TEST_FOLDER"/flag.*
        echo "$2" > "$TEST_FOLDER/flag.$1"
        (load_shared common.sh questions.sh) || echo "$1 $3: exit code $?"
    }
    for file_name in common.sh questions.sh; do
        line_count=$(wc -l < "$TEST_FOLDER/scripts/shared/$file_name")
        load_with "no-download.$file_name" "" ""
        load_with "cut-download.$file_name" $((line_count - 1)) "at the end"
        load_with "cut-download.$file_name" $((line_count / 2)) "in the middle"
    done'
for file_name in common.sh questions.sh; do
    check each-file "$file_name: a failed download stops it" shows "^no-download.$file_name : exit code 1$"
    check each-file "$file_name: without its last line it stops" shows "^cut-download.$file_name at the end: exit code 1$"
    check each-file "$file_name: without its second half it stops" shows "^cut-download.$file_name in the middle: exit code 1$"
    check each-file "$file_name: 1 error each time" shows_times 3 "\[ERROR\] .*'$file_name'"
done
check each-file "the files are never called loaded" not shows "Loaded "

#@ common keys create-user
reset_system
test_case "a pasted private key is shown nowhere"
make_key pasted-key
pasted_key=$(cat "$test_folder/pasted-key")
run_script quoted create-user.sh --user me --add-private-ssh-key "$pasted_key"
check quoted "in quotes: exit code 1" has_exit_code 1
check quoted "in quotes: an error" shows "ERROR"
check quoted "in quotes: the state file has a mask in its place" \
    state_file_has "^Args: --user me --add-private-ssh-key \[not a file\]$"
run_script with-equals-sign create-user.sh --user me "--add-private-ssh-key=$(sed -n 2p "$test_folder/pasted-key")"
check with-equals-sign "behind an equals sign: exit code 1" has_exit_code 1
# As the user name, and as an option of its own.
run_script wrong-option create-user.sh --user "$pasted_key" "$pasted_key"
check wrong-option "in the wrong option: exit code 1" has_exit_code 1
check wrong-option "in the wrong option: the state file has a mask in its place" \
    state_file_has "^Args: --user \[has a control character\] \[has a control character\]$"
run_script state-folder create-user.sh --user me --state-dir "$(sed 1d "$test_folder/pasted-key")"
check state-folder "as the state folder: exit code 1" has_exit_code 1
touch "$test_folder/flag.no-download.keys.sh"
run_script no-keys-file create-user.sh --user me --add-private-ssh-key "$pasted_key"
check no-keys-file "keys.sh does not load: exit code 1" has_exit_code 1
check no-keys-file "keys.sh does not load: an error" shows "ERROR"

# Without quotes, a key is many values. The options that go to the state file are all that differs, so these need no full run.
run_function forms create-user.sh '
    state_start() { printf "<%s> " "$@"; echo; }
    key_file=$TEST_FOLDER/pasted-key
    one_line=$(sed -n 2p "$key_file")
    start_masked --user me --add-private-ssh-key "$one_line"
    start_masked --user me --add-private-ssh-key $(cat "$key_file")
    start_masked --user me --add-private-ssh-key $(sed 1d "$key_file")
    start_masked --user me "--add-private-ssh-key=$one_line"
    start_masked --user me --add-private-ssh-key=$(cat "$key_file")
    check_private_key "$one_line"'
check forms "exit code 0" has_exit_code 0
masked_options="<--user> <me> <--add-private-ssh-key> <[not a file]>"
masked_options_with_equals_sign="<--user> <me> <--add-private-ssh-key=[not a file]>"
check forms "one line of it, no quotes, an equals sign: a mask in place of every value, and an error without the key" \
    equals "$masked_options
$masked_options
$masked_options
$masked_options_with_equals_sign
$masked_options_with_equals_sign <[not a file]>
There is no such private key file. Give the full path of the file, not the key itself." \
    "$(sed -E 's/( <\[not a file\]>)+/ <[not a file]>/; s/ $//' "$runs/forms/output")"
check none "no line of the key is in the output or a state file" shown_nowhere "$test_folder/pasted-key" "$runs" "$state_folder"

reset_system
test_case "--no-state-file after a pasted private key"
run_script without-quotes create-user.sh --user me --add-private-ssh-key $pasted_key --no-state-file
check without-quotes "exit code 1" has_exit_code 1
check without-quotes "it says that there is no state file" shows "^State file : <none>$"
check none "no line of the key is in the output" shown_nowhere "$test_folder/pasted-key" "$runs"
check none "there is no state file" not test -e "$state_folder"

#@ common create-user
# Two full runs show that such an option stops the script. The other characters only need the function that looks for them.
reset_system
test_case "a control character in an option is refused"
run_script user create-user.sh --user $'BAD\302\233x'
run_script state-folder create-user.sh --state-dir $'BAD\e[31m'
for run_name in user state-folder; do
    check "$run_name" "$run_name: exit code 1" has_exit_code 1
    check "$run_name" "$run_name: the error says why" shows "ERROR.*control character"
    check "$run_name" "$run_name: the value is not on the screen" not shows BAD
    check "$run_name" "$run_name: no system command is called" not called_like .
done
check none "the value is in no state file" not grep -r BAD "$state_folder"
run_function characters shared/common.sh '
    look_at() { if has_control "$2"; then echo "$1: refused"; else echo "$1: fine"; fi; }
    look_at escape "$(printf "BAD\033[31m")"
    look_at "carriage return" "$(printf "BAD\r")"
    look_at tab "$(printf "BAD\tx")"
    look_at "two bytes" "$(printf "BAD\302\233x")"
    look_at accents "$(printf "\303\251\303\233")"'
check characters "an escape, a carriage return, a tab and a character of two bytes are refused, and letters with accents are not" \
    equals "escape: refused
carriage return: refused
tab: refused
two bytes: refused
accents: fine" "$(cat "$runs/characters/output")"

#@ create-user
reset_system
fake_sudo_rules
sudo_rule="$test_folder/root/etc/sudoers.d/90-new"
mkdir -p "$test_folder/root/home/new"
test_case "create user"
run_script first create-user.sh --user new --add-user-public-ssh-keys ubuntu --add-febkosq8-public-ssh-keys --passwordless-sudo
check first "exit code 0" has_exit_code 0
check first "2 keys in the key file" equals 2 "$(grep -c "^ssh-" "$new_user_keys")"
check first "a sudo rule without a password" file_has "$sudo_rule" "NOPASSWD: ALL"
check first "the sudo rule has our header" has_header "$sudo_rule" "sudo rule for new"
check first "the key step runs as the new user" called_like "runuser -u new"
check first "without --full-name, the name of the account stays" not called_like "^usermod -c"

test_case "again: no double keys, sudo without a password stays"
run_script again create-user.sh --user new --add-user-public-ssh-keys ubuntu --defaults
check again "exit code 0" has_exit_code 0
check again "still 2 keys" equals 2 "$(grep -c "^ssh-" "$new_user_keys")"
check again "the sudo rule still asks for no password" file_has "$sudo_rule" "NOPASSWD: ALL"
check again "one line says that it stays" shows_times 1 "without a password now, and that stays"
answer_script only-enter create-user.sh '||' --user new
check only-enter "questions with only Enter: exit code 0" has_exit_code 0
check only-enter "without a private key on this machine, one line says so" \
    shows_times 1 "INFO.*No private SSH key to copy to 'new': the users on .* have none\. .*--add-private-ssh-key"
check only-enter "questions with only Enter: yes is the default" shows "use sudo without a password? (Y/n)"
check only-enter "questions with only Enter: the rule stays" file_has "$sudo_rule" "NOPASSWD: ALL"

test_case "sudo without a password goes only with a clear no"
fake passwd 'echo "$2 L x"'
run_script both create-user.sh --user new --passwordless-sudo --no-passwordless-sudo
check both "both options: exit code 1" has_exit_code 1
check both "both options: an error" shows "ERROR.*cannot be used together"
run_script option create-user.sh --user new --no-passwordless-sudo
check option "the option: exit code 0" has_exit_code 0
check option "the option: the rule asks for a password" not file_has "$sudo_rule" NOPASSWD
check option "the option: it says so" shows "SUCCESS.*Sudo asks 'new' for a password again"
check option "the option: a warning, as the user has no password" shows "WARN.*has no password, so sudo will not work yet"
fake passwd 'echo "$2 P x"'
rm -f "$sudo_rule"
echo "new ALL=(ALL:ALL) NOPASSWD: ALL" > "$sudo_rule"
answer_script answer create-user.sh '||n' --user new
check answer "the answer no: exit code 0" has_exit_code 0
check answer "the answer no: the rule asks for a password" not file_has "$sudo_rule" NOPASSWD

#@ create-user
# In the order of the names, 90-admin comes before the file of the image, and 90-new after it.
reset_system
fake_sudo_rules
rules_folder="$test_folder/root/etc/sudoers.d"
image_rules="$rules_folder/90-cloud-init-users"
printf '%s ALL=(ALL) NOPASSWD: ALL\n' new admin > "$image_rules"
cp "$image_rules" "$test_folder/image-rules-before"
test_case "sudo without a password from a cloud image: a first run keeps it"
run_script image create-user.sh --user new --defaults
check image "exit code 0" has_exit_code 0
check image "one line says that it stays" shows_times 1 "without a password now, and that stays"
check image "the rule of the script asks for no password" file_has "$rules_folder/90-new" "NOPASSWD: ALL"
rm -f "$rules_folder/90-new"
answer_script image-questions create-user.sh '||' --user new
check image-questions "questions: yes is the default" shows "use sudo without a password? (Y/n)"

test_case "sudo without a password from a cloud image: a clear no is only called done when it is"
fake passwd 'echo "$2 L x"'
run_script image-no create-user.sh --user new --no-passwordless-sudo
check image-no "a rule that comes last: it says that sudo asks again" shows "SUCCESS.*Sudo asks 'new' for a password again"
check image-no "a rule that comes last: a warning, as the user has no password" shows "WARN.*has no password, so sudo will not work"
run_script image-wins create-user.sh --user admin --no-passwordless-sudo
check image-wins "the image's rule comes last: exit code 0" has_exit_code 0
check image-wins "the image's rule comes last: a warning" shows_times 1 "WARN.*'admin' can still use sudo without a password"
check image-wins "the image's rule comes last: no line that says sudo asks again" not shows "for a password again"
check image-wins "the image's rule comes last: no warning that sudo will not work" not shows "sudo will not work"
check none "the file of the image is unchanged" cmp "$test_folder/image-rules-before" "$image_rules"
run_script again create-user.sh --user new --defaults
check again "a second run after a no: sudo still asks" not file_has "$rules_folder/90-new" NOPASSWD

test_case "sudo without a password: a yes is only called done when it is"
echo "%trusted ALL=(ALL) ALL" > "$rules_folder/95-later"
run_script later-rule create-user.sh --user new --passwordless-sudo
check later-rule "a later rule asks: exit code 0" has_exit_code 0
check later-rule "a later rule asks: a warning" shows_times 1 "WARN.*Sudo still asks 'new' for a password"
check later-rule "a later rule asks: no claim that it works" not shows "SUCCESS.*can use sudo without a password"
check later-rule "a later rule asks: a warning, as the user has no password" shows "WARN.*has no password, so sudo will not work"

# Each rule is the only one, so this needs only the function. Without a rule, sudo itself fails.
test_case "sudo without a password: only a rule for every command counts"
rm -f "$rules_folder"/*
run_function rules create-user.sh '
    look_at() {
        [ -z "$2" ] || echo "$2" > "$TEST_FOLDER/root/etc/sudoers.d/50-rule"
        if sudo_is_free "${3-new}"; then echo "$1: free"; else echo "$1: asks"; fi
    }
    look_at "no rule" ""
    look_at group "%trusted ALL=(ALL : ALL) NOPASSWD: ALL"
    look_at "more tags" "new ALL=(root) SETENV: NOPASSWD: ALL"
    look_at "an option before the tag" "new ALL=(ALL : ALL) CWD=* NOPASSWD: ALL"
    look_at "a Defaults line" "Defaults:new !authenticate
new ALL=(ALL : ALL) ALL"
    look_at "a Defaults line, undone" "Defaults !authenticate
Defaults:new authenticate
new ALL=(ALL : ALL) ALL"
    look_at "new user" "%trusted ALL=(ALL) NOPASSWD: ALL" nobody2
    look_at "with a password" "%trusted ALL=(ALL : ALL) ALL"
    look_at "one command" "new ALL=(ALL) NOPASSWD: /usr/bin/apt"
    look_at "one command, and all with a password" "new ALL=(ALL) NOPASSWD: /usr/bin/apt, PASSWD: ALL"
    look_at "not as root" "new ALL=(ubuntu) NOPASSWD: ALL"'
check rules "a group, more tags, an option and a Defaults line count, one command, another user and a new user do not" \
    equals "no rule: asks
group: free
more tags: free
an option before the tag: free
a Defaults line: free
a Defaults line, undone: asks
new user: asks
with a password: asks
one command: asks
one command, and all with a password: asks
not as root: asks" "$(cat "$runs/rules/output")"
own_fakes
rm -f "$test_folder/bin/sudo"
run_script no-sudo create-user.sh --user new --defaults
check no-sudo "without sudo: exit code 0" has_exit_code 0
check no-sudo "without sudo: no error on the screen" not shows "sudo: .*not found\|ERROR"
check no-sudo "without sudo: a user who was there gets no rule" not test -e "$rules_folder/90-new"

#@ create-user
reset_system
root_keys="$test_folder/root/home/root/.ssh/authorized_keys"
mkdir -p "${root_keys%/*}"
command_key="no-pty,command=\"echo 'Please log in as ubuntu'\" $public_key"
test_case "keys that only run a command are not copied"
echo "$command_key" > "$root_keys"
# Some systems ignore this file, so its key must not be copied to one that every system reads.
make_key old-key
cp "$test_folder/old-key.pub" "${root_keys}2"
run_script no-key-left create-user.sh --user new --add-user-public-ssh-keys root
check no-key-left "no other key: exit code 1" has_exit_code 1
check no-key-left "no other key: an error" \
    shows "ERROR.*'root' has no SSH key that opens a login.*command, has an end date or is of the old type ssh-dss"
check no-key-left "no other key: no system command is called" not called_like .
answer_script not-offered create-user.sh '||' --user me
check not-offered "no other key: root is not offered, so ubuntu is the only one" shows "Lets in whoever logs in as 'ubuntu'"
make_key second-key
cat "$test_folder/second-key.pub" >> "$root_keys"
run_script copied create-user.sh --user new --add-user-public-ssh-keys root
check copied "a normal key too: exit code 0" has_exit_code 0
check copied "a normal key too: it is the only one that is copied, without the one in authorized_keys2" \
    equals "$(key_block "User root" "$(cat "$test_folder/second-key.pub")")" "$(cat "$new_user_keys")"
check copied "a warning about the 1 other key" \
    shows "WARN.*Left out '1' keys of 'root' that only run a command, have an end date or are of the old type ssh-dss"
printf '# only a comment\n%s\n' "$command_key" > "$new_user_keys"
run_script no-login-key create-user.sh --user new
check no-login-key "a user with only such a key gets the warning" shows "WARN.*'new' has no SSH key that opens a login yet"
# This key is the one in $command_key, which is not a login.
run_function root-note create-user.sh 'private_keys_check "$TEST_FOLDER/hostkey"; private_keys_check "$TEST_FOLDER/second-key"'
check root-note "only the key that opens a login has the warning about root" \
    equals "$test_folder/second-key" "$(sed -n "s/.*WARN.* '\(.*\)' can log in to .* as root.*/\1/p" "$runs/root-note/output")"

#@ create-user
reset_system
own_fakes
fake getent '
    case $* in
        passwd) printf "%s\n" root:x:0:0 www-data:x:33:33 nobody:x:65534:65534 me:x:1000:1000 ;;
        group) printf "%s\n" sudo:x:27: me:x:1000: ;;
        *) echo "$2:x:1000:1000::$TEST_FOLDER/root/home/$2:/bin/sh" ;;
    esac'
test_case "create user refuses names of the system"
run_script system-user create-user.sh --user www-data
check system-user "exit code 1" has_exit_code 1
check system-user "an error" shows "ERROR.*The system itself uses the name 'www-data'"
check system-user "no system command is called" not called_like .
run_function names create-user.sh 'for name in sudo nobody me new; do echo "$name: <$(check_new_user "$name")>"; done'
check names "a system group and nobody are refused, a person and a new name are not" \
    equals "sudo: <The system itself uses the name 'sudo'. Choose another.>
nobody: <The system itself uses the name 'nobody'. Choose another.>
me: <>
new: <>" "$(cat "$runs/names/output")"

#@ base-system
# One tool is not in the package source of any of these systems. The fakes also print what they got, for the state file.
fake_package_manager() {
    fake "$1" "
        echo \"$1 \$*\" >> \"\$TEST_FOLDER/calls\"
        echo \"$1 said \$*\"
        case \"\$*\" in *' htop') exit 1 ;; esac"
}

# Usage: check_tools RUN DNS_PACKAGE.
check_tools() {
    local installed_tools
    installed_tools=$(grep -Eo " (unzip|jq|rsync|tmux|$2)$" "$runs/$1/calls" | tr -d "\n")
    check "$1" "exit code 0" has_exit_code 0
    check "$1" "one warning" shows_times 1 "\[WARN\].*Could not install"
    check "$1" "the warning names htop" shows "\[WARN\].*Could not install 'htop'\."
    check "$1" "the other five tools are installed" equals " unzip jq rsync tmux $2" "$installed_tools"
    check "$1" "the time zone is still set" called_like "set-timezone Europe/London"
}

reset_system
test_case "base system with apt, one tool missing"
fake_package_manager apt-get
run_script apt base-system.sh --timezone Europe/London
check_tools apt bind9-dnsutils
check apt "a full upgrade runs" called_like "full-upgrade"
check apt "time sync is on" called_like "set-ntp true"

test_case "state: command and its output copied"
for file_name in output state_file; do
    check apt "$file_name: the text of apt-get is right below the command" \
        equals "[RUN] [base-system] env DEBIAN_FRONTEND=noninteractive LC_ALL=C apt-get update
apt-get said update" "$(grep -B1 "^apt-get said update$" "$runs/apt/$file_name" | sed "s/^\[[^]]*UTC\] //")"
done
check apt "the text of an install is in the state file" state_file_has "^apt-get said .* install -y "

for package_manager in "dnf fedora bind-utils" "pacman arch bind"; do
    read -r tool_name system_id dns_package <<< "$package_manager"
    use_system "$system_id" "$tool_name"
    test_case "base system with $tool_name, one tool missing"
    fake_package_manager "$tool_name"
    run_script "$tool_name" base-system.sh --timezone Europe/London
    check_tools "$tool_name" "$dns_package"
    check "$tool_name" "no EPEL is added" not called_like epel-release
done

# Rocky Linux has htop only in EPEL.
use_system rocky dnf
echo 'VERSION_ID="10.1"' >> "$test_folder/root/etc/os-release"
test_case "base system with EPEL for htop"
run_script with-epel base-system.sh --defaults
check with-epel "exit code 0" has_exit_code 0
check with-epel "EPEL comes before htop" called_before "dnf install -y epel-release" "dnf install -y htop"
check with-epel "no warning about a tool" not shows "Could not install"
fake dnf '
    echo "dnf $*" >> "$TEST_FOLDER/calls"
    case "$*" in *epel-release*|*" htop") exit 1 ;; esac'
run_script no-epel base-system.sh --defaults
check no-epel "EPEL cannot be added: exit code 0" has_exit_code 0
check no-epel "a warning says so" shows "WARN.*Could not add EPEL\. Going on without it\.$"
check no-epel "the tools after htop are installed" called "dnf install -y tmux"

#@ base-system common
# Vim is there already, and htop can only come with an update of another package.
reset_system
test_case "base system with --no-system-update and apt"
fake dpkg-query '[ "${@: -1}" != vim ] || echo "ii "'
fake apt-get '
    echo "apt-get $*" >> "$TEST_FOLDER/calls"
    case "$*" in
        "-s install htop") printf "%s\n" "Inst libc6 [2.36-1] (2.36-9 Debian:12 [amd64])" "Inst htop (3.2-1 Debian:12 [amd64])" ;;
        "-s install "*) echo "Inst $3 (1.0-1 Debian:12 [amd64])" ;;
    esac'
run_script no-update-apt base-system.sh --defaults --no-system-update
check no-update-apt "exit code 0" has_exit_code 0
check no-update-apt "it says that the update is skipped" shows_times 1 "INFO.*The system update is skipped, because of --no-system-update"
check no-update-apt "nothing is upgraded" not called_like "upgrade"
check no-update-apt "a tool that is there is left alone" not called_like "install.* vim"
check no-update-apt "a missing tool is installed" called_like "install -y jq$"
check no-update-apt "htop is not installed" not called_like "install -y htop$"
check no-update-apt "one line says why" shows_times 1 "WARN.*Not installed: 'htop'\. That would update or remove 'libc6'"

use_system fedora dnf
test_case "base system with --no-system-update and dnf"
fake rpm '[ "$2" = vim-enhanced ]'
fake dnf '
    echo "dnf $*" >> "$TEST_FOLDER/calls"
    case "$*" in
        *"--assumeno htop") printf "%s\n" "Installing:" " htop x86_64 3.4" "   replacing oldtop x86_64 1" \
            "Upgrading:" " glibc x86_64 2.42" "   replacing glibc x86_64 2.41" "" "Transaction Summary:" " Installing: 1 package" ;;
        *--assumeno*) printf "%s\n" "Installing:" " $3 x86_64 1.0" "Transaction Summary:" " Installing: 1 package" ;;
    esac'
run_script no-update-dnf base-system.sh --defaults --no-system-update
check no-update-dnf "exit code 0" has_exit_code 0
check no-update-dnf "nothing is upgraded" not called_like "dnf upgrade"
check no-update-dnf "a tool that is there is left alone" not called_like "vim-enhanced"
check no-update-dnf "a missing tool is installed" called "dnf install -y jq"
check no-update-dnf "htop is not installed" not called "dnf install -y htop"
check no-update-dnf "one line says why" shows_times 1 "WARN.*Not installed: 'htop'\. That would update or remove 'glibc oldtop'"

use_system arch pacman
test_case "base system with --no-system-update and pacman"
fake pacman 'echo "pacman $*" >> "$TEST_FOLDER/calls"; [ "$*" = "-Q vim" ]'
run_script no-update-pacman base-system.sh --defaults --no-system-update
check no-update-pacman "exit code 0" has_exit_code 0
check no-update-pacman "nothing is installed or updated" not called_like "pacman -S"
check no-update-pacman "a line says that a tool is missing" shows "WARN.*Not installed: 'jq'\. Arch supports a new package only"
run_function update-variable shared/common.sh 'FEBKOSQ8_NO_SYSTEM_UPDATE=1; . "$TEST_FOLDER/scripts/shared/common.sh"
    install_packages vim && echo "vim is fine"; install_packages jq || echo "jq is left out"'
check update-variable "a step that only gets the variable does the same" shows "^jq is left out$"
check update-variable "an installed package is no error" shows "^vim is fine$"

#@ login-messages
reset_system
ssh_folder="$test_folder/root/etc/ssh"
echo old > "$ssh_folder/sshrc"
echo mine > "$ssh_folder/login-banner.txt"
test_case "login messages"
run_script first login-messages.sh
check first "exit code 0" has_exit_code 0
check first "the old sshrc has a backup" equals old "$(cat "$ssh_folder"/sshrc.*.bak)"
check first "the edited banner has a backup" equals mine "$(cat "$ssh_folder"/login-banner.txt.*.bak)"
check first "SSH shows the login banner" grep -rq "^Banner .*login-banner.txt$" "$ssh_folder/sshd_config.d"
check first "sshrc has our header" has_header "$ssh_folder/sshrc" "login summary"
check first "the SSH settings have our header" has_header "$ssh_folder/sshd_config.d/10-login-messages.conf" "login messages"

test_case "again: no second backup"
make_older "$ssh_folder/sshrc" "$test_folder/sshrc-before"
run_script again login-messages.sh
check again "exit code 0" has_exit_code 0
check again "still 1 backup of each file" equals 2 "$(ls "$ssh_folder"/*.bak | grep -c .)"
check again "only the time of the last sync is new in sshrc" only_time_moved "$ssh_folder/sshrc" "$test_folder/sshrc-before"

test_case "login messages: SSH refuses the new settings"
echo 'PrintLastLog no' > "$ssh_folder/sshd_config.d/10-login-messages.conf"
fake sshd 'exit 1'
run_script refused login-messages.sh
check refused "exit code 1" has_exit_code 1
check refused "your own file is back" equals 'PrintLastLog no' "$(cat "$ssh_folder/sshd_config.d/10-login-messages.conf")"

#@ login-messages
reset_system
test_case "login summary keeps X11 forwarding working"
fake xauth 'echo "xauth $*: $(cat)" >> "$TEST_FOLDER/calls"'
send_key="echo 'MIT-MAGIC-COOKIE-1 abc' | dash '$SETUP_FOLDER/login-summary.sh'"
run_command local-display env DISPLAY=localhost:10.0 SSH_CONNECTION=x sh -c "$send_key"
run_command other-display env DISPLAY=192.0.2.5:10.0 SSH_CONNECTION=x sh -c "$send_key"
check local-display "a local display: its key reaches xauth" called "xauth -q -: add unix:10.0 MIT-MAGIC-COOKIE-1 abc"
check local-display "a local display: nothing is printed" not shows ""
check other-display "another address: its key reaches xauth" called "xauth -q -: add 192.0.2.5:10.0 MIT-MAGIC-COOKIE-1 abc"
check other-display "another address: nothing is printed" not shows ""

#@ login-messages
# The log files have one ban and one update error from the last 24 hours, next to older and harmless lines.
reset_system
log_folder="$test_folder/root/var/log"
mkdir -p "$log_folder/unattended-upgrades"
cat > "$log_folder/fail2ban.log" <<'EOF'
2026-12-23 01:00:00,1 fail2ban.actions [1]: NOTICE [sshd] Ban 192.0.2.1
2026-12-25 01:00:00,1 fail2ban.actions [1]: NOTICE [sshd] Ban 192.0.2.2
2026-12-25 01:00:00,2 fail2ban.actions [1]: NOTICE [sshd] Restore Ban 192.0.2.3
EOF
cat > "$log_folder/unattended-upgrades/unattended-upgrades.log" <<'EOF'
2026-12-25 01:00:00,1 INFO Packages that will be upgraded: libgpg-error0
2026-12-25 01:00:00,1 ERROR Installing the upgrades failed!
EOF
summary_copy="$test_folder/scripts/summary-of-test-logs.sh"
sed "s#/var/log/#$log_folder/#g" "$test_folder/scripts/login-summary.sh" > "$summary_copy"
fake date 'echo "2026-12-24 12:00:00"'
for command_name in df free who uptime journalctl; do fake "$command_name" :; done
fake fail2ban-client '[ -n "${WITH_SUDO-}" ] && echo 192.0.2.2'
fake sudo '
    [ -f "$TEST_FOLDER/flag.sudo" ] || exit 1
    shift
    export WITH_SUDO=1
    "$@"'

# Usage: show_summary RUN.
show_summary() {
    TERM=dumb LOGIN_SUMMARY_FORCE=1 answer_script "$1" "${summary_copy##*/}" ''
}

test_case "login summary: log files, and logs it cannot read"
fake id 'case $1 in -u) echo 1000 ;; -un) echo me ;; *) echo me adm ;; esac'
show_summary log-group
fake id 'case $1 in -u) echo 1000 ;; *) echo me ;; esac'
show_summary no-rights
touch "$test_folder/flag.sudo"
echo "alias ssh-review='x'" > "$test_folder/root/home/me/.bashrc"
SHELL=/bin/bash show_summary with-sudo
SHELL=/bin/zsh show_summary other-shell
check with-sudo "with the short commands, the row names one" shows "(run: fail2ban-review)"
for run_name in log-group other-shell; do
    check "$run_name" "$run_name: without them, the row names a command that is there" shows "(run: sudo less .*/fail2ban\.log)"
done
for run_name in log-group with-sudo; do
    check "$run_name" "$run_name: 1 ban" shows "ALERT Fail2Ban  *1 ban"
    check "$run_name" "$run_name: 1 update error" shows "ALERT Upgrades  *1 warn"
done
check log-group "log-group: the number of banned addresses is unknown without root" shows "SSH Jail Entries *unknown"
check with-sudo "with-sudo: the number of banned addresses" shows "SSH Jail Entries *1$"
check no-rights "no-rights: 4 lines say that a log cannot be read" shows_times 4 "UNKNOWN .* cannot read the log"
check no-rights "no-rights: it never says OK" not shows " OK "
rm "$summary_copy"

#@ shell-profile
reset_system
log_folder="$test_folder/root/var/log"
mkdir -p "$log_folder/unattended-upgrades"
echo '2026-12-25 01:00:00,1 fail2ban.actions [1]: NOTICE [sshd] Ban 192.0.2.2' > "$log_folder/fail2ban.log"
echo '2026-12-25 01:00:00,1 ERROR Installing the upgrades failed!' > "$log_folder/unattended-upgrades/unattended-upgrades.log"
fake date 'echo "2026-12-24 12:00:00"'
fake journalctl :
fake sudo '[ ! -f "$TEST_FOLDER/flag.no-sudo" ] || exit 1; "$@"'
test_case "review commands read the log files"
for shell_name in bash zsh; do
    sed -n '/^alias ssh-review/,/^}/p' "$SETUP_FOLDER/${shell_name}rc.$shell_name" |
        sed "s#/var/log/#$log_folder/#g" > "$test_folder/review-commands"
    rm -f "$test_folder/flag.no-sudo"
    run_in_shell "$shell_name" "$shell_name" '
        . "$TEST_FOLDER/review-commands"
        for log_name in ssh fail2ban ufw upgrade; do eval "$log_name-review"; done'
    check "$shell_name" "$shell_name: 2 logs have something" shows_times 2 "review entries found"
    check "$shell_name" "$shell_name: the ban is shown" shows "Ban 192.0.2.2"
    check "$shell_name" "$shell_name: the update error is shown" shows "ERROR Installing"

    touch "$test_folder/flag.no-sudo"
    run_in_shell "$shell_name-without-sudo" "$shell_name" '. "$TEST_FOLDER/review-commands"; eval fail2ban-review'
    check "$shell_name-without-sudo" "$shell_name without sudo: exit code 1" has_exit_code 1
    check "$shell_name-without-sudo" "$shell_name without sudo: an error" shows "Could not read"
    check "$shell_name-without-sudo" "$shell_name without sudo: not an empty result" not shows "entries found"
done

#@ quiet-messages
reset_system
printf 'session optional pam_motd.so motd=x\n# pam_motd.so\n' > "$test_folder/root/etc/pam.d/sshd"
test_case "quiet, twice"
run_script first quiet-messages.sh
run_script again quiet-messages.sh
check again "exit code 0" has_exit_code 0
check again "the welcome text line has our mark in front, once" \
    equals "# fus: session optional pam_motd.so motd=x" "$(head -1 "$test_folder/root/etc/pam.d/sshd")"

use_system arch pacman
echo '#%PAM' > "$test_folder/root/etc/pam.d/sshd"
echo 'session optional pam_motd.so' > "$test_folder/root/etc/pam.d/system-login"
test_case "quiet on Arch"
run_script arch quiet-messages.sh
check arch "exit code 0" has_exit_code 0
check arch "the welcome text of Arch is off" \
    equals "# fus: session optional pam_motd.so" "$(cat "$test_folder/root/etc/pam.d/system-login")"
check arch "it says that there is no package news" shows "no package news"

#@ auto-updates
reset_system
systemd_folder="$test_folder/root/etc/systemd/system"
timers="apt-daily.timer apt-daily-upgrade.timer"
fake systemctl '
    echo "systemctl $*" >> "$TEST_FOLDER/calls"
    [ "$1" != start ] || ls "$TEST_FOLDER/root/var/lib/systemd/timers" >> "$TEST_FOLDER/calls"'
test_case "updates"
run_script default auto-updates.sh
check default "exit code 0" has_exit_code 0
check default "both timers start with a new stamp, so no update starts now" \
    equals "systemctl stop $timers
systemctl daemon-reload
systemctl enable --quiet $timers
systemctl start $timers
stamp-apt-daily-upgrade.timer
stamp-apt-daily.timer" "$(grep -A5 "^systemctl stop" "$runs/default/calls")"
for timer_name in $timers; do
    check default "$timer_name catches up after a missed time" \
        file_has "$systemd_folder/$timer_name.d/override.conf" "^Persistent=true$"
    check default "the file for $timer_name has our header" \
        has_header "$systemd_folder/$timer_name.d/override.conf" "time of automatic updates"
done
check default "the apt settings have our header" has_header "$apt_update_settings" "automatic updates" //
check default "the updates run at 03:00" file_has "$systemd_folder/apt-daily-upgrade.timer.d/override.conf" "03:00"
check default "it restarts when an update needs it" file_has "$apt_update_settings" 'Automatic-Reboot "true"'
check default "it restarts 20 minutes after the update" file_has "$apt_update_settings" 'Automatic-Reboot-Time "+20"'
check default "apt fills in the name of the system" file_has "$apt_update_settings" "{distro_id}:"
check default "the output says when it restarts" \
    shows "restarts '20' min after the update has finished, only when an update needs it\."
check default "the output says how to stop a restart" shows "sudo shutdown -c"

test_case "updates without a restart"
answer_script no-restart auto-updates.sh '' --auto-updates-no-reboot
check no-restart "exit code 0" has_exit_code 0
check no-restart "automatic restart is off" file_has "$apt_update_settings" 'Automatic-Reboot "false"'
check no-restart "one line says that the option answered the question" \
    shows_times 1 "Restart if an update needs it: 'no', from --auto-updates-no-reboot\. Not asked\."
answer_function from-option shared/questions.sh '' '
    from_flag "On a terminal" --auto-updates-no-reboot no
    defaults=1
    from_flag "With --defaults" --auto-updates-no-reboot no'
check from-option "with --defaults there is no such line" \
    equals "On a terminal" "$(sed -n "s/.*\[INFO\] \[function\] \(.*\): 'no', from .*/\1/p" "$runs/from-option/output")"

# Four full runs show that a bad value and each pair of options stops the script. The other values only need the functions for them.
test_case "updates: bad restart options"
run_script bad-minutes auto-updates.sh --auto-updates-reboot-after 0
run_script minutes-and-never auto-updates.sh --auto-updates-reboot-after 5 --auto-updates-no-reboot
run_script time-and-never auto-updates.sh --auto-updates-reboot-at 04:00 --auto-updates-no-reboot
run_script time-and-minutes auto-updates.sh --auto-updates-reboot-at 04:00 --auto-updates-reboot-after 5
check bad-minutes "bad-minutes: an error that names the value" shows "ERROR.*Not a number of minutes: '0'"
for run_name in minutes-and-never time-and-never time-and-minutes; do
    check "$run_name" "$run_name: an error" shows "ERROR.*Use only one of them"
done
for run_name in bad-minutes minutes-and-never time-and-never time-and-minutes; do
    check "$run_name" "$run_name: exit code 1" has_exit_code 1
    check "$run_name" "$run_name: nothing is installed" not called_like apt-get
done
run_function bad-values auto-updates.sh '
    for minutes in 1441 2.5 x; do check_minutes "$minutes"; done
    for time in 24:00 3:45 +20; do check_time "$time"; done'
for minutes in 1441 2.5 x; do
    check bad-values "$minutes minutes is refused" shows "^Not a number of minutes: '$minutes'"
done
for restart_time in 24:00 3:45 +20; do
    check bad-values "$restart_time is refused as a time" shows "^Not a time: '$restart_time'"
done

#@ auto-updates
reset_system
test_case "ask: updates and the restart"
fake apt-config 'cat "$TEST_FOLDER/root/etc/apt/apt.conf.d/52auto-updates" 2>/dev/null || :'
TERM=dumb answer_script minutes auto-updates.sh 'y|1|0|45'
check minutes "minutes: exit code 0" has_exit_code 0
check minutes "minutes: the list has a header" shows_times 1 "^ *When$"
check minutes "minutes: an error for 0" shows_times 1 "Not a number of minutes: '0'"
check minutes "minutes: a restart after 45 minutes" file_has "$apt_update_settings" 'Automatic-Reboot-Time "+45"'

TERM=dumb answer_script only-enter auto-updates.sh '||'
check only-enter "only Enter: exit code 0" has_exit_code 0
check only-enter "only Enter: it stays 45 minutes" file_has "$apt_update_settings" 'Automatic-Reboot-Time "+45"'

TERM=dumb answer_script clock-time auto-updates.sh 'y|2|25:00|04:10'
check clock-time "a time: exit code 0" has_exit_code 0
check clock-time "a time: an error for 25:00" shows_times 1 "Not a time: '25:00'"
check clock-time "a time: a restart at 04:10" file_has "$apt_update_settings" 'Automatic-Reboot-Time "04:10"'

answer_script never auto-updates.sh n
check never "no: exit code 0" has_exit_code 0
check never "no: automatic restart is off" file_has "$apt_update_settings" 'Automatic-Reboot "false"'
check never "no: it does not ask when" not shows "When to restart"

test_case "ask: updates, going back changes an answer"
TERM=dumb answer_script back auto-updates.sh 'y|2|$|1|50'
check back "exit code 0" has_exit_code 0
check back "minutes count, not the time" file_has "$apt_update_settings" 'Automatic-Reboot-Time "+50"'

#@ auto-updates
reset_system
# Apt refuses the new settings, also when they are in their place already.
fake apt-config '[ "$1" != -c ] && ! grep -qs Remove-Unused "$TEST_FOLDER/root/etc/apt/apt.conf.d/52auto-updates"'
test_case "updates: apt refuses the new settings"
run_script refused-new auto-updates.sh --defaults
check refused-new "no file before: exit code 1" has_exit_code 1
check refused-new "no file before: an error says that none was made" shows "ERROR.*Apt did not accept.*was not made"
check refused-new "no file before: there is none now" not test -e "$apt_update_settings"
echo '// fus: automatic updates' > "$apt_update_settings"
run_script refused-rerun auto-updates.sh --defaults
check refused-rerun "a rerun: exit code 1" has_exit_code 1
check refused-rerun "a rerun: an error says that the old file stays" shows "ERROR.*Apt did not accept.*is as it was before"
check refused-rerun "a rerun: it does" equals '// fus: automatic updates' "$(cat "$apt_update_settings")"

test_case "updates: a settings file of your own gets a copy"
fake apt-config ':'
echo '// mine' > "$apt_update_settings"
run_script own-settings auto-updates.sh --defaults
check own-settings "exit code 0" has_exit_code 0
check own-settings "the copy has your text" equals '// mine' "$(cat "$apt_update_settings".*_UTC.bak)"

#@ auto-updates
use_system debian
test_case "updates on Debian"
run_script debian auto-updates.sh
check debian "exit code 0" has_exit_code 0
check debian "its own updates are named the way it needs" \
    file_has "$apt_update_settings" "origin=Debian,codename=\${distro_codename}-updates"

use_system kali
test_case "updates on Kali"
run_script kali auto-updates.sh
check kali "exit code 0" has_exit_code 0
check kali "its own updates are named the way it needs" file_has "$apt_update_settings" "origin=Kali"

#@ auto-updates
use_system fedora dnf
dnf_settings="$test_folder/root/etc/dnf/automatic.conf"
mkdir "$test_folder/root/etc/dnf"
echo mine > "$dnf_settings"
test_case "updates on Fedora"
run_script default auto-updates.sh
check default "exit code 0" has_exit_code 0
check default "it restarts 20 minutes after the update" file_has "$dnf_settings" "^reboot_command = shutdown -r +20$"

run_script other-minutes auto-updates.sh --auto-updates-reboot-after 60
check other-minutes "with an option: exit code 0" has_exit_code 0
check other-minutes "with an option: it restarts 60 minutes after the update" \
    file_has "$dnf_settings" "^reboot_command = shutdown -r +60$"
check other-minutes "with an option: the output says so" shows "restarts '60' min after the update has finished"
check other-minutes "it restarts only when an update needs it" file_has "$dnf_settings" "^reboot = when-needed$"
check other-minutes "dnf installs the updates" file_has "$dnf_settings" "^apply_updates = yes$"
check other-minutes "dnf does not wait by itself" file_has "$dnf_settings" "^random_sleep = 0$"
check other-minutes "two runs leave one copy of the old settings" equals mine "$(cat "$dnf_settings".*.bak)"
check other-minutes "the updates run at 03:00" \
    file_has "$test_folder/root/etc/systemd/system/dnf5-automatic.timer.d/override.conf" "03:00"
check other-minutes "the timer is on" called "systemctl enable --quiet dnf5-automatic.timer"
check other-minutes "the timer has a stamp" test -f "$test_folder/root/var/lib/systemd/timers/stamp-dnf5-automatic.timer"

test_case "updates on Fedora: --no-system-update leaves an installed package alone"
fake rpm 'case $1 in -q|-qf) exit 0 ;; esac; exit 1'
FEBKOSQ8_NO_SYSTEM_UPDATE=1 run_script no-update auto-updates.sh
check no-update "exit code 0" has_exit_code 0
check no-update "dnf installs nothing" not called_like "^dnf install"

test_case "updates on Fedora: settings of an earlier version get no copy"
echo '# Written by auto-updates.sh. Running it again replaces this file.' > "$dnf_settings"
run_script earlier-version auto-updates.sh
check earlier-version "exit code 0" has_exit_code 0
check earlier-version "the only copy is the one of before" equals mine "$(cat "$dnf_settings".*.bak)"
check earlier-version "the file has our marks" has_marks "$dnf_settings" "automatic updates"
echo '# mine' | cat "$dnf_settings" - | sed '/^\[emitters\]$/,/^emit_via/d' > "$test_folder/own-line"
cp "$test_folder/own-line" "$dnf_settings"
run_script own-line auto-updates.sh
check own-line "a line below our end line stays, with no empty line more" cmp "$test_folder/own-line" "$dnf_settings"

#@ auto-updates
use_system arch pacman
arch_service="$test_folder/root/etc/systemd/system/auto-updates.service"
arch_timer="$test_folder/root/etc/systemd/system/auto-updates.timer"
test_case "updates on Arch"
run_script default auto-updates.sh
check default "default: exit code 0" has_exit_code 0
check default "default: it restarts after 20 minutes" file_has "$arch_service" "pacman -Syu --noconfirm.*shutdown -r +20'$"

run_script never auto-updates.sh --auto-updates-no-reboot
check never "without a restart: exit code 0" has_exit_code 0
check never "without a restart: only the update" file_has "$arch_service" "^ExecStart=/usr/bin/pacman -Syu --noconfirm$"
run_script still-never auto-updates.sh --defaults
check still-never "a rerun with --defaults: still only the update" \
    file_has "$arch_service" "^ExecStart=/usr/bin/pacman -Syu --noconfirm$"

run_script clock-time auto-updates.sh --auto-updates-reboot-at 03:45
check clock-time "a time: exit code 0" has_exit_code 0
check clock-time "a time: it restarts at 03:45" \
    file_has "$arch_service" "^ExecStart=/bin/sh -c .*pacman -Syu --noconfirm.*shutdown -r 03:45'$"
check clock-time "1 warning about steps by hand" shows_times 1 "WARN.*step by hand"
check clock-time "the updates run at 03:00" file_has "$arch_timer" "03:00"
check clock-time "the timer catches up after a missed time" file_has "$arch_timer" "^Persistent=true$"
check clock-time "the service has our header" has_header "$arch_service" "automatic updates"
check clock-time "the timer has our header" has_header "$arch_timer" "time of automatic updates"
check clock-time "the timer is on" called "systemctl enable --quiet auto-updates.timer"
check clock-time "the timer has a stamp" test -f "$test_folder/root/var/lib/systemd/timers/stamp-auto-updates.timer"

#@ latest-git
reset_system
test_case "latest git"
run_script ubuntu latest-git.sh
check ubuntu "exit code 0" has_exit_code 0
check ubuntu "a package source is added" called_like "^add-apt-repository "

use_system rocky dnf
test_case "latest git on Rocky"
run_script rocky latest-git.sh
check rocky "exit code 0" has_exit_code 0
check rocky "dnf updates Git" called "dnf upgrade -y git"
check rocky "it says that Git can be older" shows_times 1 "can be behind"

use_system arch pacman
test_case "latest git on Arch"
run_script arch latest-git.sh
check arch "exit code 0" has_exit_code 0
check arch "pacman updates the whole system" called "pacman -Syu --needed --noconfirm git"

#@ latest-git
backports_source="$test_folder/root/etc/apt/sources.list.d/debian-backports.sources"

# A Debian where apt finds Git in the backports only with flag.backports.
use_debian() {
    use_system debian
    echo VERSION_CODENAME=trixie >> "$test_folder/root/etc/os-release"
    mkdir -p "$test_folder/root/etc/apt/sources.list.d"
    fake apt-cache '
        [ "$1" != madison ] || [ ! -f "$TEST_FOLDER/flag.backports" ] ||
            echo " git | 1:2 | http://deb.debian.org/debian trixie-backports/main amd64 Packages"'
}

use_debian
test_case "latest git on Debian, the backports have it"
touch "$test_folder/flag.backports"
run_script in-backports latest-git.sh
check in-backports "exit code 0" has_exit_code 0
check in-backports "the backports source is there" file_has "$backports_source" "^Suites: trixie-backports$"
check in-backports "the source has our header" has_header "$backports_source" "Debian backports package source"
check in-backports "Git comes from the backports" called_like "^apt-get .*install -y -t trixie-backports git$"

use_debian
test_case "latest git on Debian, the source is from an earlier version"
printf '%s\n' '# Written by latest-git.sh from https://github.com/febkosq8/utils-scripts' 'Types: deb' > "$backports_source"
fake apt-cache '[ "$1" != policy ] || echo " release o=Debian Backports,n=trixie-backports"'
run_script old-source latest-git.sh
check old-source "exit code 0" has_exit_code 0
check old-source "the source has the new header, and stays without Git in it" \
    has_header "$backports_source" "Debian backports package source"
check old-source "the old mark is gone" not file_has "$backports_source" "Written by"

use_debian
test_case "latest git on Debian, the backports do not have it"
run_script not-in-backports latest-git.sh
check not-in-backports "exit code 0" has_exit_code 0
check not-in-backports "the backports source is gone again" not test -e "$backports_source"
check not-in-backports "the normal Git is installed" called_like "^apt-get .*install -y git$"

#@ shell-profile
reset_system
cat > "$bashrc" <<'EOF'
mine1

# <--Febkosq8 .bashrc - start-->
old
# <--Febkosq8 .bashrc - end-->
mine2
EOF
test_case "shell profile"
run_script first shell-profile.sh
check first "exit code 0" has_exit_code 0
check first "your own line above the block stays" file_has "$bashrc" "^mine1$"
check first "your own line below the block stays" file_has "$bashrc" "^mine2$"
check first "the old text of the block is gone" not file_has "$bashrc" "^old$"
check first "the block has our marks, once" has_marks "$bashrc" ".bashrc settings"
check first "the marks of an earlier version are gone" not file_has "$bashrc" "<--Febkosq8"
check first "the version of the script is behind the link" file_has "$bashrc" "/utils-scripts @ v$(version_of shell-profile.sh)$"
make_older "$bashrc" "$test_folder/bashrc-before"
run_script again shell-profile.sh
check again "a second run: exit code 0" has_exit_code 0
check again "a second run changes only the version and the time of the last sync" only_time_moved "$bashrc" "$test_folder/bashrc-before"
check again "a second run saves no copy" not shows " saved as "

reset_system
printf '# <--Febkosq8 .bashrc - start-->\nkeep me\n' > "$bashrc"
test_case "broken block refused"
run_script no-end-line shell-profile.sh
check no-end-line "exit code 1" has_exit_code 1
check no-end-line "the line below the start line stays" file_has "$bashrc" "keep me"

#@ shell-profile
use_system rocky dnf
fake id 'case "$*" in -u) echo 1000 ;; -un) echo me ;; esac'
fake sudo '
    echo "sudo $*" >> "$TEST_FOLDER/calls"
    case "$*" in *zsh-*) exit 1 ;; esac'
fake_plugin_git
plugins_folder="$test_folder/root/home/me/.local/share/febkosq8-utils-scripts/zsh-plugins"
suggestions_folder="$plugins_folder/zsh-autosuggestions"
highlighting_folder="$plugins_folder/zsh-syntax-highlighting"
umask 000  # The files must not get this.
test_case "zsh plugins without a package come from GitHub"
run_script no-package shell-profile.sh --zsh
check no-package "exit code 0" has_exit_code 0
check no-package "zsh is installed alone" called "sudo dnf install -y zsh"
check no-package "no warning about a plugin" not shows "WARN.*zsh-"
check no-package "the history of Git is not kept" not test -e "$suggestions_folder/.git"
check no-package "only the user can write in the folder" equals 0755 "$(file_mode "$suggestions_folder")"
check no-package "only the user can write to a file" equals 0644 "$(file_mode "$suggestions_folder/zsh-autosuggestions.zsh")"
load_plugins from-github
check from-github "zsh loads each one once, colors last" equals "github-zsh-autosuggestions
github-zsh-syntax-highlighting" "$(cat "$runs/from-github/output")"

test_case "zsh plugins from GitHub: a rerun and a new version"
run_script same-version shell-profile.sh --zsh
check same-version "a rerun downloads nothing" not called_like "^git .* fetch "
echo old > "$suggestions_folder/commit"
touch "$suggestions_folder/old-file"
run_script new-version shell-profile.sh --zsh
check new-version "only the old one is downloaded" equals 1 "$(grep -c "^git .* fetch " "$runs/new-version/calls")"
check new-version "the old files are gone" not test -e "$suggestions_folder/old-file"

test_case "zsh plugins from GitHub: a fault is only a warning"
echo old > "$suggestions_folder/commit"
rm -r "$highlighting_folder"
touch "$test_folder/flag.wrong-commit"
run_script wrong-commit shell-profile.sh --zsh
check wrong-commit "another commit: exit code 0" has_exit_code 0
check wrong-commit "another commit: a warning says so" shows "WARN.*'zsh-syntax-highlighting'.*is not commit"
check wrong-commit "another commit: nothing is installed" not test -e "$highlighting_folder"
check wrong-commit "another commit: the old version stays" file_has "$suggestions_folder/commit" "^old$"
touch "$test_folder/flag.no-network"
rm "$test_folder/root/home/me/.zshrc"
run_script no-network shell-profile.sh --zsh
check no-network "no network: exit code 0" has_exit_code 0
check no-network "no network: a warning says so" shows "WARN.*'zsh-syntax-highlighting'.*the download failed"
check no-network "no network: the zsh settings are there" test -s "$test_folder/root/home/me/.zshrc"
mkdir "$test_folder/tools-without-git"
cp -P "$STORE/tools"/* "$test_folder/tools-without-git/"
rm "$test_folder/tools-without-git/git" "$test_folder/bin/git"
command_path=$test_folder/bin:$STORE/bin:$test_folder/tools-without-git
run_script no-git shell-profile.sh --zsh
check no-git "no Git: exit code 0" has_exit_code 0
check no-git "no Git: a warning says so" shows "WARN.*'zsh-syntax-highlighting'.*git is not installed"

test_case "zsh plugins: a package wins over the copy from GitHub"
give_plugin_packages zsh-autosuggestions
load_plugins both-places
check both-places "zsh loads only the package" equals package-zsh-autosuggestions "$(cat "$runs/both-places/output")"
run_script new-package shell-profile.sh --zsh
check new-package "exit code 0" has_exit_code 0
check new-package "the copy is gone" not test -e "$suggestions_folder"

#@ shell-profile
use_system rocky dnf
fake id 'case "$*" in -u) echo 1000 ;; -un) echo me ;; esac'
fake sudo '
    echo "sudo $*" >> "$TEST_FOLDER/calls"
    case "$*" in *autosuggestions*) exit 1 ;; esac'
fake_plugin_git
give_plugin_packages zsh-syntax-highlighting
test_case "zsh plugins: only the one without a package comes from GitHub"
run_script one-package shell-profile.sh --zsh
check one-package "exit code 0" has_exit_code 0
check one-package "no warning about a plugin" not shows "WARN.*zsh-"
check one-package "the other package is installed" called "sudo dnf install -y zsh-syntax-highlighting"
check one-package "one download" equals 1 "$(grep -c "^git .* fetch " "$runs/one-package/calls")"
check one-package "it is the one without a package" called_like "^git .* fetch .*/zsh-autosuggestions "

#@ shell-profile
# Runs only the aup function, loaded twice over an old alias, in Bash and zsh. Each system has one package command.
real_xargs=$(command -v xargs)
apt_command='sudo env DEBIAN_FRONTEND=noninteractive apt -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold'

# Usage: use_package_command NAME.
use_package_command() {
    local command_name
    reset_system
    fake id 'echo 501'
    fake xargs "exec $real_xargs"' "$@"'
    fake snap :
    fake sudo '
        echo "sudo $*" >> "$TEST_FOLDER/calls"
        export WITH_SUDO=1
        exec "$@"'
    for command_name in flatpak "$1"; do
        fake "$command_name" '
            [ -n "${WITH_SUDO-}" ] || echo "${0##*/} $*" >> "$TEST_FOLDER/calls"
            [ "$1" != -Qdtq ] || printf "old1\nold2\n"'
    done
    touch "$test_folder/root/run/reboot-required"
}

# Usage: check_aup EXIT_CODE CALLS. After CALLS come the ones for snap and flatpak.
check_aup() {
    local shell_name
    for shell_name in bash zsh; do
        sed -n '/^unalias aup/,/^}/p' "$SETUP_FOLDER/${shell_name}rc.$shell_name" |
            sed "s#/var/run/#$test_folder/root/run/#" > "$test_folder/aup-function"
        run_in_shell "$shell_name" "$shell_name" \
            'alias aup=false; . "$TEST_FOLDER/aup-function"; . "$TEST_FOLDER/aup-function"; aup'
        check "$shell_name" "$shell_name: exit code $1" has_exit_code "$1"
        check "$shell_name" "$shell_name: exactly these commands, then snap and flatpak" \
            equals "$2
sudo snap refresh
flatpak update -y --noninteractive
flatpak uninstall --unused -y --noninteractive" "$(cat "$runs/$shell_name/calls")"
        check "$shell_name" "$shell_name: a line about the restart" shows "A restart is needed"
    done
}

use_package_command apt
test_case "aup with apt"
check_aup 0 "$apt_command update
$apt_command full-upgrade
$apt_command autoremove
$apt_command autoclean"

use_package_command dnf
test_case "aup with dnf"
check_aup 0 "sudo dnf upgrade --refresh -y
sudo dnf autoremove -y
sudo dnf clean packages"

use_package_command pacman
test_case "aup with pacman"
check_aup 0 "sudo pacman -Syu --noconfirm
pacman -Qdtq
sudo pacman -Rs --noconfirm old1 old2"

use_package_command brew
test_case "aup with brew"
check_aup 0 "brew update
brew upgrade
brew autoremove
brew cleanup"

use_package_command apt
fake apt 'exit 1'
test_case "aup leaves out the clean-up when the update fails"
check_aup 1 "$apt_command update"
for shell_name in bash zsh; do
    check "$shell_name" "$shell_name: it names what failed" shows "Failed: 'package update'$"
done

#@ common firewall
# Links planted in the user's folder must not lead anywhere, so all that writes there must run as that user.
reset_system
user_state_folder="$test_folder/root/home/me/.local/state/febkosq8-utils-scripts"
mkdir -p "$user_state_folder"
echo keep > "$test_folder/victim"
seconds_now=$(date +%s)
for seconds_later in 0 1 2; do
    plant_link "$user_state_folder/$(state_stamp_at $((seconds_now + seconds_later)))-firewall.log"
done
test_case "state: a sudo run writes as the user who called sudo"
SUDO_USER=me run_script with-sudo firewall.sh
state_file=$(sed -n 's/^State file : //p' "$runs/with-sudo/output")
check with-sudo "exit code 0" has_exit_code 0
check with-sudo "the state file is in the home folder of me" equals "$user_state_folder" "$(dirname "$state_file")"
check with-sudo "it is not one of the planted links" not test -L "$state_file"
check with-sudo "it has mode 0600" equals 0600 "$(file_mode "$state_file")"
check with-sudo "it has debug lines" state_file_has "\[DEBUG\] \[firewall\]"
check with-sudo "it is complete" state_file_has "^Exit code: 0$"
check with-sudo "there is none in the folder of root" not test -e "$state_folder"
check with-sudo "the file behind the links is unchanged" equals keep "$(cat "$test_folder/victim")"
check with-sudo "the folder, the file and the copy are made as me" equals "mkdir sh tee" \
    "$(sed -n 's/^setpriv --reuid 1 --regid 1 --init-groups -- \([a-z]*\) .*/\1/p' "$runs/with-sudo/calls" | sort -u | paste -sd " " -)"

#@ common firewall
# A fake ls gives the owner of every folder, as a test in a container runs as root: a user, and then root, safe and open to everyone.
reset_system
given_folder="$test_folder/given-state-folder"
rm -rf "$given_folder"
mkdir "$given_folder"

# Usage: owns_all USER_ID MODE.
owns_all() {
    fake ls "
        case \$1 in
            -nd) echo '$2 2 $1 $1 0 x' ;;
            *) exec \"\$STORE/tools/ls\" \"\$@\" ;;
        esac"
}

test_case "--state-dir: root writes nothing in a folder of someone else"
owns_all 1000 drwxr-xr-x
run_script of-a-user firewall.sh --state-dir "$given_folder"
check of-a-user "a folder of a user: exit code 0" has_exit_code 0
check of-a-user "a folder of a user: written as that user" \
    equals "mkdir sh tee" "$(sed -n 's/^setpriv .* -- \([a-z]*\).*/\1/p' "$runs/of-a-user/calls" | sort -u | paste -sd " " -)"
owns_all 0 drwxr-xr-x
run_script of-root firewall.sh --state-dir "$given_folder"
check of-root "a folder only root can change: exit code 0" has_exit_code 0
check of-root "a folder only root can change: written as root" not called_like setpriv
check of-root "a folder only root can change: UFW is called" called_like "^ufw "
owns_all 0 drwxrwxrwx
run_script open-to-all firewall.sh --state-dir "$given_folder"
check open-to-all "a folder others can change: exit code 1" has_exit_code 1
check open-to-all "a folder others can change: the reason" \
    shows "\[ERROR\] \[core\] Root does not write state files to .*Other users can change "
check open-to-all "a folder others can change: nothing is written as another user" not called_like setpriv
check open-to-all "a folder others can change: UFW is not called" not called_like "^ufw "

#@ common
# The list is locked as long as flag.locked has a line, and each try takes one away.
reset_system
fake apt-get '
    echo "apt-get $*" >> "$TEST_FOLDER/calls"
    echo "apt-get said $*"
    [ "$1" = update ] || exit 0
    if [ -s "$TEST_FOLDER/flag.locked" ]; then
        sed 1d "$TEST_FOLDER/flag.locked" > "$TEST_FOLDER/fewer"
        cat "$TEST_FOLDER/fewer" > "$TEST_FOLDER/flag.locked"
        echo "E: Could not get lock /var/lib/apt/lists/lock. It is held by process 7 (apt-get)" >&2
        exit 100
    fi
    [ ! -f "$TEST_FOLDER/flag.no-network" ] || { echo "E: Some index files failed to download" >&2; exit 100; }'
install_one='verbose=1; sleep() { :; }; install_packages one; echo "The script goes on."'

test_case "packages: another program holds the lock of the list"
printf '%s\n' 1 2 3 4 5 > "$test_folder/flag.locked"
run_function short-lock shared/common.sh "$install_one"
check short-lock "exit code 0" has_exit_code 0
check short-lock "the list is updated with the sixth try, and then the package is installed" \
    equals "6 apt-get update,1 apt-get -o DPkg::Lock::Timeout=120 install -y one" \
    "$(uniq -c "$runs/short-lock/calls" | sed 's/^ *//' | paste -sd , -)"
check short-lock "one line says that it waits" shows_times 1 "INFO.*Another program uses apt now"
check short-lock "the errors of the tries are debug lines" shows_times 5 "DEBUG.*Could not get lock"
printf '%s\n' 1 2 3 4 5 6 7 > "$test_folder/flag.locked"
run_function long-lock shared/common.sh "$install_one"
check long-lock "a lock that stays: exit code 1" has_exit_code 1
check long-lock "a lock that stays: an error after 6 tries" shows "ERROR.*still uses apt after '6' tries"
check long-lock "a lock that stays: nothing is installed" not called_like install

test_case "packages: any other error stops at once"
: > "$test_folder/flag.locked"
touch "$test_folder/flag.no-network"
run_function no-network shared/common.sh "$install_one"
check no-network "the exit code of apt" has_exit_code 100
check no-network "one try, and nothing is installed" equals "apt-get update" "$(cat "$runs/no-network/calls")"
check no-network "the error of apt is shown" shows "^E: Some index files failed to download$"

#@ common
reset_system
fake false 'exit 1'
test_case "run: shows a command and changes nothing about it"
# As in the scripts, set -e is on. The values of true try to fake a log line and to change the terminal.
run_function commands shared/common.sh '
    echo from-stdin | run cat
    run sh -c "exit 7" || echo "or $?"
    if ! run false; then echo not; fi
    run printf "%s|" "it'\''s" "a b" "" "\$HOME" 2>"$TEST_FOLDER/error-output" >&2
    run true "$(printf "a\n[now] [ERROR] [x] fake")" "$(printf "\033[2J")"
    (run sh -c "exit 5"; echo went-on) || echo "sub $?"
    run sh -c "exit 6"
    echo went-on'
sed -i.bak 's/^\[[^]]*UTC\] //' "$runs/commands/output" "$test_folder/error-output"
check commands "exit code 6, of the last command, as set -e stops there" has_exit_code 6
check commands "each command is shown right before its output, with quotes where needed, and its exit code counts" \
    equals "$(cat <<'EOT'
[RUN] [function] cat
from-stdin
[RUN] [function] sh -c 'exit 7'
or 7
[RUN] [function] false
not
[RUN] [function] true '<textWithLineBreaks>' '<textWithLineBreaks>'
[RUN] [function] sh -c 'exit 5'
went-on
[RUN] [function] sh -c 'exit 6'
EOT
)" "$(cat "$runs/commands/output")"
check none "with its output sent elsewhere, the line about a command goes there too" \
    equals "[RUN] [function] printf '%s|' 'it'\\''s' 'a b' '' '\$HOME'
it's|a b||\$HOME|" "$(cat "$test_folder/error-output")"

#@ common questions keys
# One awk reads the shared files, then all scripts. Only say_as is there twice on purpose: common.sh has the one with color.
reset_system
test_case "common: one loader block in all 19 scripts, and no copies of shared functions"
loader_report=$(cd "$SETUP_FOLDER" && awk '
    function end_of_file() {
        if (loader != "") {
            loader_count++
            if (first_loader == "") first_loader = loader
            else if (loader != first_loader) print "another loader block in " file
        }
        loader = ""
    }
    FNR == 1 { end_of_file(); file = FILENAME }
    /^# <--Febkosq8 loader - start-->$/ { in_loader = 1 }
    in_loader { loader = loader $0 "\n" }
    /^# <--Febkosq8 loader - end-->$/ { in_loader = 0 }
    /^[a-z_0-9]+\(\)/ {
        name = $0
        sub(/\(.*/, "", name)
        if (name in shared && name != "say_as") print "another " name " in " file
        if (file ~ /^shared/) shared[name] = 1
    }
    END { end_of_file(); print loader_count + 0 " scripts with a loader block" }' shared/*.sh ./*.sh proxmox/*.sh)
check none "19 scripts have the same block, and no function of a shared file is written a second time" \
    equals "19 scripts with a loader block" "$loader_report"

#@ auto-updates base-system cloudflared create-user docker fail2ban firewall git harden-ssh
first_scripts="auto-updates base-system cloudflared create-user docker fail2ban firewall git harden-ssh"
check_help $first_scripts
check_no_state_file $first_scripts
check_container_options $first_scripts

#@ latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale proxmox-container vscode-tunnel
last_scripts="latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale proxmox-container vscode-tunnel"
check_help $last_scripts
check_no_state_file $last_scripts
# Without remote-desktop: a container has no desktop.
check_container_options latest-git login-messages node quiet-messages shell-profile tailscale vscode-tunnel

#@ create-user
# The account keeps what usermod sets. The old name has a room and a phone number behind it.
reset_system
echo 'Old Name,Room 1,123' > "$test_folder/account-text"
fake getent '
    account_text=$(cat "$TEST_FOLDER/account-text")
    case $* in
        passwd) echo "me:x:1000:1000:$account_text:$TEST_FOLDER/root/home/me:/bin/sh" ;;
        "passwd "*) echo "$2:x:1000:1000:$account_text:$TEST_FOLDER/root/home/$2:/bin/sh" ;;
        *) echo "$2:x:9:" ;;
    esac'
fake usermod '
    echo "usermod $*" >> "$TEST_FOLDER/calls"
    [ "$1" != -c ] || printf "%s\n" "$2" > "$TEST_FOLDER/account-text"'
test_case "full name of the account"
run_script first create-user.sh --user me --full-name 'José Ünal 李'
check first "exit code 0" has_exit_code 0
check first "the name is set, and what is behind it stays" called "usermod -c José Ünal 李,Room 1,123 me"
run_script again create-user.sh --user me --full-name 'José Ünal 李'
check again "again: exit code 0" has_exit_code 0
check again "again: the name is not set a second time" not called_like "^usermod -c"
check again "again: it says so" shows "is 'José Ünal 李' already"

# Two full runs show that nothing changes after a bad name. The other names only need the function that looks at them.
test_case "full name of the account: bad names"
run_script colon create-user.sh --user new --full-name 'a:b'
run_script empty create-user.sh --user new --full-name ''
for run_name in colon empty; do
    check "$run_name" "$run_name: exit code 1" has_exit_code 1
    check "$run_name" "$run_name: an error" shows ERROR
    check "$run_name" "$run_name: the account is not changed" not called_like "^user\(add\|mod\)"
done
run_function bad-names shared/questions.sh '
    check_full_name "a,b"
    check_full_name "one=two"
    check_full_name "$(printf "a\nb")"
    check_full_name "$(printf "a\tb")"'
check bad-names "a comma is refused" shows "^Not a full name that an account can hold: 'a,b'"
check bad-names "an equals sign is refused" shows "^Not a full name that an account can hold: 'one=two'"
check bad-names "a line break and a tab are refused" shows_times 2 "^A full name cannot have line breaks or other control characters\."

#@ base-system
reset_system
own_fakes
rm -f "$test_folder/bin"/*
test_case "no real system command can be reached"
for command_name in apt apt-get dnf pacman ufw systemctl sudo sshd useradd usermod passwd docker curl install; do
    check none "$command_name is not found once the fakes are gone" equals "" "$(PATH="$command_path" type -P "$command_name")"
done

#@ create-user
# An account named for Git must never let its owner log in.
reset_system
test_case "GitHub user: create-user.sh needs both the account and the switch"
run_script only-account create-user.sh --user me --github-user octocat
run_script only-switch create-user.sh --user me --add-github-user-public-ssh-keys
check only-account "only the account: an error that names the switch" \
    shows_times 1 "ERROR.*needs --add-github-user-public-ssh-keys"
check only-switch "only the switch: an error that names the account" shows_times 1 "ERROR.*needs an account.*--github-user"
for run_name in only-account only-switch; do
    check "$run_name" "$run_name: exit code 1" has_exit_code 1
    check "$run_name" "$run_name: nothing is read or changed" not called_like .
done

#@ create-user proxmox-container
reset_system
use_proxmox
echo "$public_key" > "$test_folder/github"
echo '{"login":"octocat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$test_folder/flag.profile"
test_case "GitHub user: the name alone never adds a login key to a container"
run_script only-account proxmox-container.sh --defaults --user me --skip harden-ssh --github-user octocat
check only-account "exit code 0" has_exit_code 0
check only-account "the keys of the account are not read" not called_like "octocat\.keys"
check only-account "create-user.sh gets no login key" not called_like "create-user\.sh .*-keys"
check only-account "the container is made without a login key" not called_like "pct create .*--ssh-public-keys"
check only-account "Git gets the name and email of the account" \
    called_like "git\.sh --defaults --git-name The Octocat --git-email o@b\.c$"
run_script only-switch proxmox-container.sh --defaults --user me --add-github-user-public-ssh-keys
check only-switch "only the switch: exit code 1" has_exit_code 1
check only-switch "only the switch: an error that names the account" shows_times 1 "ERROR.*--github-user"

#@ create-user
reset_system
mkdir -p "$test_folder/root/home/new/.ssh"
echo "ssh-ed25519 AAAAold old" > "$new_user_keys"
chmod 666 "$new_user_keys"
give_sudo_with_password
watch_root
test_case "create user keeps the keys that were there"
run_script copied create-user.sh --user new --add-user-public-ssh-keys ubuntu
check copied "exit code 0" has_exit_code 0
check copied "3 keys in the file" equals 3 "$(grep -c "^ssh-" "$new_user_keys")"
check copied "the old key is one of them" file_has "$new_user_keys" "^ssh-ed25519 AAAAold old$"

test_case "create user: file modes"
check none "0700 for the .ssh folder" equals 0700 "$(file_mode "$test_folder/root/home/new/.ssh")"
check none "0600 for the key file" equals 0600 "$(file_mode "$new_user_keys")"
check none "0440 for the sudo rule" equals 0440 "$(file_mode "$test_folder/root/etc/sudoers.d/90-new")"

test_case "create user: file owners"
check copied "root itself touches nothing in the home folder" not test -s "$test_folder/root-writes"
check copied "the .ssh folder is made as the new user" called_like "^runuser -u new -- .*/new/.ssh$"
check copied "the key file is written as the new user" called_like "^runuser -u new -- .*/authorized_keys 600$"
check copied "root owns the sudo rule" called_like "^install -m 440 -o root -g root .*/90-new$"

#@ create-user
reset_system
test_case "create user: bad sudo rule not installed"
fake visudo 'exit 1'
give_sudo_with_password
run_script bad-rule create-user.sh --user new
check bad-rule "exit code 1" has_exit_code 1
check bad-rule "no sudo rule file after visudo rejects it" not test -e "$test_folder/root/etc/sudoers.d/90-new"

reset_system
test_case "create user refuses root"
run_script root create-user.sh --user root
check root "exit code 1" has_exit_code 1
check root "no system command is called" not called_like .

#@ create-user
# The first and the third row are ticked: the keys of another user, and those from an address.
reset_system
make_key web-key
cp "$test_folder/web-key.pub" "$test_folder/web"
source_rows=$' \e[B\e[B '
cp "$authorized_keys" "$test_folder/keys-before"
untick_new_keys=$'\e[B \e[B '
# ubuntu has the key of me too. Without a tick, that one stays on the line of me.
test_case "ask: create user, one user to copy from, and both new keys unticked"
answer_script rows create-user.sh "$source_rows|http://keys.example/k|https://keys.example/k| |$untick_new_keys||" --user me
check rows "exit code 0" has_exit_code 0
check rows "it says that me has keys already" shows "User 'me' has SSH keys already"
check rows "the row names the only other user with a key" shows "\[ \] user  *Lets in whoever logs in as 'ubuntu'"
check rows "it does not ask which user" shows "Copy the SSH keys of: ubuntu. There is no other choice"
check rows "the key of that user starts ticked" shows "\[x\] ssh-rsa  *AAAAother  *x  *User ubuntu$"
check rows "an error for the http address" shows "ERROR.*must start with https"
check rows "no key goes, so there is no question about that" not shows "Remove th"
check rows "it says that nothing changes" shows_times 1 "The SSH keys of 'me' stay as they are"
check rows "the key file stays as it is" cmp "$test_folder/keys-before" "$authorized_keys"
check rows "with only Enter a user without sudo gets none" not test -e "$test_folder/root/etc/sudoers.d/90-me"

#@ create-user
# me has three keys on lines of your own, and the web page has the first two.
reset_system
make_key first-key
make_key second-key
make_key third-key
cat "$test_folder/first-key.pub" "$test_folder/second-key.pub" > "$test_folder/web"
for key_name in first-key second-key third-key; do echo "$(plain_key "$key_name") laptop"; done > "$authorized_keys"
cp "$authorized_keys" "$test_folder/keys-before"
only_address=$'\e[B\e[B '
untick_second=$'\e[B '
test_case "ask: create user, a tick for each key that its source manages from now on"
answer_script one-moved create-user.sh "$only_address|https://keys.example/k|$untick_second||" --user me
check one-moved "exit code 0" has_exit_code 0
check one-moved "the list has only the keys that the source has too" \
    equals 2 "$(grep -m 1 -A4 "==> Your own SSH keys that their source manages" "$runs/one-moved/output" | grep -c "\[x\] .* keys.example")"
check one-moved "the first key is in the block, and the others stay as they are" equals "$(plain_key second-key) laptop
$(plain_key third-key) laptop
$(key_block "$web_source" "$(cat "$test_folder/first-key.pub")")" "$(cat "$authorized_keys")"
check one-moved "no key goes, so there is no question about that" not shows "Remove th"

test_case "ask: create user, a moved key that is then unticked still needs a yes to go"
cp "$test_folder/keys-before" "$authorized_keys"
# The third key is the first row of the last list, and the first key the second one.
answer_script moved-off create-user.sh "$only_address|https://keys.example/k||$untick_second|n||" --user me
check moved-off "exit code 0" has_exit_code 0
check moved-off "one question about that key" shows_times 1 "Remove this SSH key of 'me'? .*(y/N)"
check moved-off "after a no, both keys are in the block" equals "$(plain_key third-key) laptop
$(key_block "$web_source" "$(cat "$test_folder/first-key.pub")" "$web_source" "$(cat "$test_folder/second-key.pub")")" \
    "$(cat "$authorized_keys")"

#@ create-user
# GitHub gives its keys without a comment. The second one is not in the file yet.
reset_system
make_key first-key
make_key second-key
{ plain_key first-key; plain_key second-key; } > "$test_folder/github"
echo "$(plain_key first-key) café laptop" > "$authorized_keys"
expected_keys=$(key_block "$github_source" "$(plain_key first-key) café laptop" "$github_source" "$(plain_key second-key)")
test_case "create user: a key that its source gives without a comment keeps the one in the file"
for run_name in moved rerun; do
    run_script "$run_name" create-user.sh --user me --github-user octocat --add-github-user-public-ssh-keys
    check "$run_name" "$run_name: exit code 0" has_exit_code 0
    check "$run_name" "$run_name: the comment is in the block" equals "$expected_keys" "$(cat "$authorized_keys")"
done

#@ keys common
reset_system
mkdir "$test_folder/temporary"
test_case "keys: a signal leaves no temporary folder behind"
fake curl 'kill -TERM $$'
fake ssh-keygen 'kill -TERM "$PPID"'
for key_command in "github_profile octocat" "keys_fetch https://keys.example/me example" \
    "public_keys_read_file '$test_folder/hostkey.pub'" "find_problem public_keys_read_file '$test_folder/hostkey.pub'"; do
    run_name=${key_command%%[ ]*}
    TMPDIR=$test_folder/temporary run_function "$run_name" create-user.sh "trap state_end 0; trap_signals; $key_command"
    [ "$run_name" = find_problem ] || check "$run_name" "$run_name: the signal ends it" has_exit_code 143
    check "$run_name" "$run_name: the folder is gone" equals '' "$(ls -A "$test_folder/temporary")"
done

#@ create-user keys
# me has a line with a limit, and a GitHub block of an older version with a key that is still on GitHub and one that is not.
# The web page has the first one too, and one with a comment that tries to change the terminal.
reset_system
make_key kept-key
make_key dropped-key
make_key web-key ed25519 $'at \e[31mwork'
make_key limited-key
limited_line="from=\"192.0.2.1\" $(plain_key limited-key)"
{
    echo "$limited_line"
    echo "# <--Febkosq8 GitHub keys - start-->"
    echo "$(plain_key kept-key) github.com/octocat"
    echo "$(plain_key dropped-key) github.com/octocat"
    echo "# <--Febkosq8 GitHub keys - end-->"
} > "$authorized_keys"
plain_key kept-key > "$test_folder/github"
cat "$test_folder/kept-key.pub" "$test_folder/web-key.pub" > "$test_folder/web"
expected_keys="$limited_line
$(key_block "$web_source" "$(plain_key kept-key) mine" "$web_source" "$(plain_key web-key) at [31mwork")"
# Usage: short_key NAME. The key as the table shows it.
short_key() {
    local key_data
    key_data=$(key_text "$1")
    echo "${key_data:0:15}...${key_data: -15}"
}

test_case "ask: create user, one list of all SSH keys to tick"
# Up goes to the last row, the key that is no longer on GitHub. The first answer about removing it is no.
untick_last=$'\e[A '
PTY_COLUMNS=80 answer_script table create-user.sh $'\e[B\e[B ||https://keys.example/k|'"$untick_last|n|$untick_last|y|" --user me
check table "exit code 0" has_exit_code 0
check table "a source that is in the file starts ticked" shows "\[x\] github  *All keys of a GitHub profile"
check table "its account is the default" shows "GitHub name or address \[octocat\]: "
check table "one line about the key that GitHub no longer has" shows_times 1 "SSH keys that their source no longer has: '1'"
check table "all rows start ticked and fit 80 columns, and the limited one has a mark" \
    equals "        Type          Public key                         Comment   Source
  > [x] ssh-ed25519*  $(short_key limited-key)  <none>    In file
    [x] ssh-ed25519   $(short_key kept-key)  mine      keys.example
    [x] ssh-ed25519   $(short_key web-key)  at [3...  keys.example
    [x] ssh-ed25519   $(short_key dropped-key)  <none>    Gone: GitHub" \
    "$(grep -m 1 -A5 "==> SSH keys that can log in as 'me'" "$runs/table/output" | tail -n +2 | sed "s/$escape\[[0-9;?]*[a-zA-Z]//g")"
check table "a line explains the mark" shows "A type with a \* is of a line that starts with options"
check table "the key that would go is shown" shows "^  ssh-ed25519  $(short_key dropped-key)  <none>   GitHub$"
check table "no goes back to the list, so the question comes twice" shows_times 2 "Remove this SSH key of 'me'? .*(y/N)"
check table "the ticked keys are written" equals "$expected_keys" "$(cat "$authorized_keys")"

test_case "ask: create user, a rerun with only Enter"
answer_script rerun create-user.sh '||||' --user me
check rerun "exit code 0" has_exit_code 0
check rerun "the web address is the default" shows "\[https://keys.example/k\]: "
check rerun "one line says that nothing changes" shows_times 1 "The SSH keys of 'me' stay as they are"
check rerun "nothing goes, so there is no question about that" not shows "Remove th"
check rerun "the key file is the same" equals "$expected_keys" "$(cat "$authorized_keys")"

test_case "ask: create user, a limited line and a key of a source unticked"
answer_script unticked create-user.sh "|| $untick_last|y|" --user me
check unticked "exit code 0" has_exit_code 0
check unticked "one question for both" shows_times 1 "Remove these '2' SSH keys of 'me'? .*(y/N)"
check unticked "one key can still log in, so there is no warning" not shows "locked out"
one_key=$(key_block "$web_source" "$(plain_key kept-key) mine")
check unticked "only the other key is left" equals "$one_key" "$(cat "$authorized_keys")"

test_case "ask: create user, a rerun keeps an unticked key out, and no key at all gives a warning"
# As in a file of an older version, both blocks have a key that is no longer at either source.
{
    echo "# <--Febkosq8 URL keys - start-->"
    echo "$(plain_key kept-key) https://keys.example/k"
    echo "$(plain_key dropped-key) https://keys.example/k"
    echo "# <--Febkosq8 URL keys - end-->"
    echo "# <--Febkosq8 GitHub keys - start-->"
    echo "$(plain_key dropped-key) github.com/octocat"
    echo "# <--Febkosq8 GitHub keys - end-->"
} > "$authorized_keys"
answer_script kept-out create-user.sh '|||c|n||' --user me
check kept-out "exit code 0" has_exit_code 0
check kept-out "one line about the key without a tick" shows_times 1 "SSH keys that start without a tick: '1'"
check kept-out "it has no tick" shows "    \[ \] ssh-ed25519  $(short_key web-key)  "
check kept-out "a warning before the last key goes" shows_times 1 "WARN.*'me' may be locked out"
check kept-out "after a no and Enter, the key of the address stays, and the one that both sources dropped is a line of your own" \
    equals "$one_key
$(plain_key dropped-key)" "$(cat "$authorized_keys")"

#@ create-user
# The answers: only keys from an address, that address, no first key, and yes to removing it. Then twice back, the first key again, no
# second key, and only Enter.
reset_system
make_key first-key
make_key second-key
make_key web-key
cp "$test_folder/web-key.pub" "$test_folder/web"
{ plain_key first-key; plain_key second-key; } > "$authorized_keys"
only_address=$'\e[B\e[B '
other_key=$' \e[B '
test_case "ask: create user, going back asks again before another key is removed"
answer_script back create-user.sh "$only_address|https://keys.example/k| |y|\$|\$|$other_key||||" --user me
check back "exit code 0" has_exit_code 0
check back "the first key stays" file_has "$authorized_keys" "$(plain_key first-key)"
check back "the yes for the first key does not remove the second one" file_has "$authorized_keys" "$(plain_key second-key)"
check back "the key of the address is added" file_has "$authorized_keys" "$(plain_key web-key)"

#@ create-user
# usermod runs after the keys were shown, and here it adds a key to the file. That file is behind a link.
reset_system
make_key late-key
make_key github-key
cp "$test_folder/github-key.pub" "$test_folder/github"
linked_file=$test_folder/root/home/me/linked-keys
mv "$authorized_keys" "$linked_file"
ln -s "$linked_file" "$authorized_keys"
fake usermod '
    [ -f "$TEST_FOLDER/flag.late-key" ] || cat "$TEST_FOLDER/late-key.pub" >> "$TEST_FOLDER/root/home/me/linked-keys"
    touch "$TEST_FOLDER/flag.late-key"'
test_case "create user: SSH keys that change during the run are shown again and stay"
run_script changed create-user.sh --user me --github-user octocat --add-github-user-public-ssh-keys
check changed "exit code 0" has_exit_code 0
check changed "one warning" shows_times 1 "WARN.*The SSH keys of 'me' changed in the meantime"
check changed "the table comes again" shows_times 2 "SSH keys that 'me' has after this"
check changed "the new key stays, and the chosen one is added" equals "$public_key
$(cat "$test_folder/late-key.pub")
$(key_block "$github_source" "$(cat "$test_folder/github-key.pub")")" "$(cat "$linked_file")"
check changed "the link stays a link" test -L "$authorized_keys"

#@ shell-profile
reset_system
test_case "ask: shell, going back changes an answer"
answer_script back shell-profile.sh 'y|$|n'
check back "exit code 0" has_exit_code 0
check back "there are no Zsh settings" not test -e "$test_folder/root/home/me/.zshrc"

#@ shell-profile
reset_system
give_plugin_packages zsh-autosuggestions zsh-syntax-highlighting
test_case "ask: shell"
answer_script first shell-profile.sh 'y|y'
check first "exit code 0" has_exit_code 0
check first "the Zsh settings are there" test -s "$test_folder/root/home/me/.zshrc"
check first "the default shell is changed" called_like "usermod -s"

fake getent 'echo "$2:x:1:1::$TEST_FOLDER/root/home/$2:/bin/zsh"'
answer_script again shell-profile.sh ''
check again "a rerun: exit code 0" has_exit_code 0
check again "a rerun: yes is the default for zsh" shows "as you type (Y/n): "
check again "a rerun: it says that zsh is the default shell" shows "zsh is your default shell already"
check again "a rerun: the default shell is not changed again" not called_like "usermod -s"

#@ shell-profile
reset_system
give_plugin_packages zsh-autosuggestions zsh-syntax-highlighting
zshrc="$test_folder/root/home/me/.zshrc"
printf '%s\n' '# my own settings' 'alias mine=ls' '. "$NVM_DIR/nvm.sh"' > "$zshrc"
cp "$zshrc" "$test_folder/zshrc-before"

test_case "shell profile: your own lines in .zshrc stay by default"
run_script no-questions shell-profile.sh --zsh --defaults
check no-questions "--defaults keeps them" file_has "$zshrc" "^alias mine=ls$"
cp "$test_folder/zshrc-before" "$zshrc"
# Enter keeps them, and the second one is for the default shell.
answer_script kept shell-profile.sh '|' --zsh
check kept "exit code 0" has_exit_code 0
check kept "the question has the count, without comments" shows "Keep your own '2' lines in .*(Y/n): "
check kept "they are still there" file_has "$zshrc" "^alias mine=ls$"
answer_script not-again shell-profile.sh '' --zsh
check not-again "with our block there, it does not ask again" not shows "Keep your own"

test_case "shell profile: a no clears .zshrc and saves a copy"
rm "$zshrc".*.bak
cp "$test_folder/zshrc-before" "$zshrc"
answer_script cleared shell-profile.sh 'n|' --zsh
check cleared "exit code 0" has_exit_code 0
check cleared "your lines are gone" not file_has "$zshrc" "alias mine\|my own settings"
check cleared "our settings are there" has_marks "$zshrc" ".zshrc settings"
check cleared "nvm still loads, from the node block" has_marks "$zshrc" "node settings"
check cleared "the copy is the old file" cmp "$test_folder/zshrc-before" "$zshrc".*_UTC.bak

default_bashrc="$test_folder/root/etc/skel/.bashrc"
mkdir -p "${default_bashrc%/*}"
printf '%s\n' '# from the system' 'alias system=ls' > "$default_bashrc"

test_case "shell profile: the default .bashrc of the system is not your own"
rm "$zshrc"
cp "$default_bashrc" "$bashrc"
# The answers are for zsh and nothing else.
answer_script only-default shell-profile.sh 'n'
check only-default "exit code 0" has_exit_code 0
check only-default "there is no question about it" not shows "Keep your own"

test_case "shell profile: your own lines in .bashrc stay after an Enter, and go after a no"
cp "$default_bashrc" "$test_folder/bashrc-before"
printf '%s\n' 'alias mine=ls' '. "$NVM_DIR/nvm.sh"' >> "$test_folder/bashrc-before"
cp "$test_folder/bashrc-before" "$bashrc"
answer_script bash-kept shell-profile.sh '|n'
check bash-kept "exit code 0" has_exit_code 0
check bash-kept "the question counts only your own lines" shows "Keep your own '2' lines in '.*\.bashrc'.*(Y/n): "
check bash-kept "they are still there" file_has "$bashrc" "^alias mine=ls$"
cp "$test_folder/bashrc-before" "$bashrc"
answer_script bash-cleared shell-profile.sh 'n|n'
check bash-cleared "exit code 0" has_exit_code 0
check bash-cleared "your lines are gone" not file_has "$bashrc" "alias mine"
check bash-cleared "the lines of the system are there" file_has "$bashrc" "^alias system=ls$"
check bash-cleared "our settings are there" has_marks "$bashrc" ".bashrc settings"
check bash-cleared "nvm still loads, from the node block" has_marks "$bashrc" "node settings"
check bash-cleared "the copy is the old file" cmp "$test_folder/bashrc-before" "$bashrc".*_UTC.bak
rm "$bashrc".*_UTC.bak
cp "$test_folder/bashrc-before" "$bashrc"
run_script bash-option shell-profile.sh --defaults --bash-clear-old-settings
check bash-option "the option clears it too" not file_has "$bashrc" "alias mine"

#@ shell-profile
reset_system
give_plugin_packages zsh-autosuggestions zsh-syntax-highlighting
zshrc="$test_folder/root/home/me/.zshrc"
echo '. "$NVM_DIR/nvm.sh"' > "$zshrc"
run_script before shell-profile.sh --zsh --defaults --zsh-clear-old-settings
test_case "shell profile: a no to zsh can take our settings out of .zshrc"
plugins_folder="$test_folder/root/home/me/.local/share/febkosq8-utils-scripts/zsh-plugins"
mkdir -p "$plugins_folder"
cp "$zshrc" "$test_folder/zshrc-before"
answer_script zsh-stays shell-profile.sh 'n|'
check zsh-stays "Enter leaves them" cmp "$test_folder/zshrc-before" "$zshrc"
answer_script zsh-goes shell-profile.sh 'n|y'
check zsh-goes "exit code 0" has_exit_code 0
check zsh-goes "the default is no" shows "Take our settings out of '.*\.zshrc'? (y/N): "
check zsh-goes "our settings are gone" not file_has "$zshrc" ".zshrc settings"
check zsh-goes "the node block stays" has_marks "$zshrc" "node settings"
check zsh-goes "the plugins from GitHub are gone" not test -e "$plugins_folder"
cp "$test_folder/zshrc-before" "$zshrc"

test_case "shell profile --uninstall"
echo 'alias later=ls' >> "$zshrc"
echo mine > "$bashrc"
run_script installed shell-profile.sh --defaults
run_script removed shell-profile.sh --uninstall
check installed "our settings were in .bashrc" shows "Updated '.*\.bashrc'"
check removed "exit code 0" has_exit_code 0
check removed ".bashrc has only your own line" equals mine "$(cat "$bashrc")"
check removed ".zshrc has no settings of ours" not file_has "$zshrc" ".zshrc settings"
check removed "the node block is not part of it" has_marks "$zshrc" "node settings"
check removed "your own line in .zshrc stays" file_has "$zshrc" "^alias later=ls$"

#@ shell-profile
# A block made by hand, with lines that ours does not have.
reset_system
give_plugin_packages zsh-autosuggestions zsh-syntax-highlighting
zshrc="$test_folder/root/home/me/.zshrc"
mkdir -p "$test_folder"/root/home/me/{.nvm,.local/share/pnpm/bin}
echo 'nvm() { echo nvm-works; }' > "$test_folder/root/home/me/.nvm/nvm.sh"
fake_folder=$test_folder/root/home/me/.local/share/pnpm/bin
fake pnpm 'echo pnpm-works'
fake_folder=$test_folder/bin
for shell_name in bash zsh; do
    cat > "$test_folder/root/home/me/.${shell_name}rc" <<EOF
# <--Febkosq8 .${shell_name}rc - start-->
export NVM_DIR="\$HOME/.nvm"
. "\$NVM_DIR/nvm.sh"
export PATH="\$HOME/.local/share/pnpm/bin:\$PATH"
export PNPM_HOME="\$HOME/.local/share/pnpm"
# <--Febkosq8 .${shell_name}rc - end-->
EOF
done
cp "$bashrc" "$test_folder/bashrc-by-hand"
test_case "shell profile: a block made by hand that loads nvm and pnpm"
run_script by-hand shell-profile.sh --defaults
check by-hand "exit code 0" has_exit_code 0
check by-hand "the old .bashrc is saved" cmp "$test_folder/bashrc-by-hand" "$bashrc".*_UTC.bak
check by-hand "the block in .zshrc is new too" file_has "$zshrc" "^aup() {"
for shell_name in bash zsh; do
    HOME="$test_folder/root/home/me" run_in_shell "$shell_name" "$shell_name" ". ~/.${shell_name}rc; nvm; pnpm"
    check "$shell_name" "$shell_name: a new shell still has nvm" shows "^nvm-works$"
    check "$shell_name" "$shell_name: a new shell still has pnpm" shows "^pnpm-works$"
done
cp "$bashrc" "$test_folder/bashrc-after-first"
run_script by-hand-again shell-profile.sh --defaults
check by-hand-again "a second run changes nothing" cmp "$test_folder/bashrc-after-first" "$bashrc"
check by-hand-again "it saves no copy" not shows " saved as "

rm "$zshrc"
run_script new-zsh shell-profile.sh --zsh
check new-zsh "a new .zshrc loads nvm when .bashrc does" has_marks "$zshrc" "node settings"

reset_system
test_case "shell profile: a new user gets no node block, no copy and no zsh"
run_script new-user shell-profile.sh --defaults
check new-user "exit code 0" has_exit_code 0
check new-user "only the .bashrc block" equals 1 "$(grep -c "^# fus: .* settings - start$" "$bashrc")"
check new-user "only .bashrc is made" equals .bashrc "$(ls -A "$test_folder/root/home/me" | grep -v "^\.ssh$")"

#@ common questions
# The \2 leaves out the Enter behind the letter. The others have one, which must not answer the question after it.
reset_system
test_case "ask: a yes/no question takes the letter without Enter"
answer_function one-key shared/questions.sh $'n\2||yes|web|N|' '
    ask_yes "Only a letter?" y
    letter_answer=$answer
    ask_yes "Only Enter?" y
    enter_answer=$answer
    ask_yes "A letter and Enter?" n
    word_answer=$answer
    ask "Host name" unseen check_anything
    host_answer=$answer
    ask_yes "A capital letter?" y
    capital_answer=$answer
    choose Disk b "$(printf "a\nb")"
    echo "got $letter_answer $enter_answer $word_answer $host_answer $capital_answer $answer"'
check one-key "exit code 0" has_exit_code 0
check one-key "each question gets its own answer, and Enter alone takes the default" shows "got 0 1 1 web 0 b$"
check one-key "the letter shows behind the question" shows "==> Only a letter? (Y/n): n$"
check one-key "of a whole word, only the first letter shows" shows "==> A letter and Enter? (y/N): y$"
check one-key "the terminal has its old settings" shows "^TTY SAME"

test_case "ask: a question keeps the exit trap of the script"
exit_trap='trap "state_rc=\$?; echo own trap ran; state_end \"\$state_rc\"" 0; trap_signals'
answer_function after-question shared/questions.sh $'y\2' "$exit_trap; ask_yes 'Go on?' y"
check after-question "it runs after the question" shows "^own trap ran"
answer_function in-question shared/questions.sh $'\x03\2' "$exit_trap; ask_yes 'Go on?' y"
check in-question "Ctrl-C in the question: exit code 130" has_exit_code 130
check in-question "Ctrl-C in the question: it runs too" shows "own trap ran"
check in-question "Ctrl-C in the question: the terminal has its old settings" shows "^TTY SAME"

#@ common questions
# Linux hands over all keys from before a typed question in one read, and macOS does not. So dd is a function here, which gives the text
# in $typed_text once, and then what $later_text has.
reset_system
test_case "ask: keys typed before a question never stop the script"
answer_function early-keys shared/questions.sh '' '
    back_key=1
    dd() {
        if mkdir "$TEST_FOLDER/first-read" 2>/dev/null; then printf "$typed_text"; else printf "$later_text"; fi
    }
    show_answer() {
        typed_text=$2 later_text=${3-}
        rm -rf "$TEST_FOLDER/first-read"
        ask_open
        if ask_read; then echo "$1: <$answer>"; else echo "$1: end of the input"; fi
    }
    show_answer "One Enter" "\n"
    show_answer "Two Enters" "\n\n"
    show_answer "Five Enters" "\n\n\n\n\n"
    show_answer "Text and two Enters" "web\n\n"
    show_answer "Two lines" "web\nmail\n"
    show_answer "Enter and half a line" "\nmail"
    show_answer "Two parts" "we" "b\n"
    show_answer "Back" "\$"
    show_answer "Back and Enter" "\$\n"
    show_answer "Ctrl-A" "\001\n"
    show_answer "Key after an Enter" "\n-----BEGIN KEY-----\nSECRETPART\n"
    show_answer "Nothing" ""'
check early-keys "exit code 0" has_exit_code 0
check early-keys "the first line is the answer, and only a read with nothing is the end of the input" \
    equals "One Enter: <>
Two Enters: <>
Five Enters: <>
Text and two Enters: <web>
Two lines: <web>
Enter and half a line: <>
Two parts: <web>
Back: <\$>
Back and Enter: <\$>
Ctrl-A: <$(printf '\001')>
Key after an Enter: <-----BEGIN KEY----->
Nothing: end of the input" "$(grep -E '^[A-Z][A-Za-z -]*: (<|end)' "$runs/early-keys/output")"
check early-keys "the terminal has its old settings" shows "^TTY SAME"

#@ common questions
# The list is redrawn after each key, so the last 8 lines up to its help are the table as it ends up.
reset_system
test_case "table: a long value stays in its column"
PTY_COLUMNS=60 answer_function narrow shared/questions.sh $'\e[B ' '
    row_format="%s\t%s\t%s\n"
    table_rows "Setting|Now|What it does" "$(
        printf "$row_format" Host "192.0.2.10, 192.0.2.140, 192.0.2.77" "Never banned"
        printf "$row_format" Email 12345678+octocat@users.noreply.github.com "Public. Links commits to you"
    )"
    tick Cells Host "$table_body" check_anything "$table_head" "" Email'
last_table=$(sed "s/$escape[^A-Zhl]*[A-Zhl]//g" "$runs/narrow/output" | grep -B7 "\[Enter\] Accept$" | tail -8)
check narrow "exit code 0" has_exit_code 0
check narrow "the value goes on below itself, with one address on each line" \
    equals "           Setting  Now                    What it does
    [on]   Host     192.0.2.10,            Never banned
                    192.0.2.140,
                    192.0.2.77" "$(head -4 <<< "$last_table")"
check narrow "the help is below the rows" \
    equals "keep uses the value shown. edit asks for another one.
[Up/Down] Move   [Space] Switch   [Enter] Accept" "$(tail -2 <<< "$last_table")"
check narrow "a redraw takes out all 8 lines of the table and the help" shows "$escape\[8A"

test_case "table: a list in groups, and the part of it that fits in a low window"
run_function groups shared/questions.sh '
    tick_list=$(printf "%s\tSystem\tSet up\t\tHelp of %s\n" one one two two three three
        printf "%s\tApps\tNot set up\t\tHelp of %s\n" four four five five)
    tick_on=" two " tick_blocked=five tick_width=40 tick_at=4
    for tick_max in 0 6; do echo "At most $tick_max:"; tick_rows; done'
check groups "a high window has all of it, a low one the rows around the pointer" equals "At most 0:
  System
    [ ] one                  Set up
    [x] two                  Set up
    [ ] three                Set up

  Apps
  > [ ] four                 Not set up
        Help of four
    [-] five                 Not set up
At most 6:
    ... more above
    [ ] three                Set up
  Apps
  > [ ] four                 Not set up
        Help of four
    [-] five                 Not set up" "$(cat "$runs/groups/output")"

#@ create-user
reset_system
make_key github-key
mkdir -p "$test_folder/root/home/new/.ssh"
printf '%s\n\n# mine\n' "$public_key" > "$new_user_keys"
{
    cat "$test_folder/github-key.pub"
    echo "$public_key"
    echo "command=\"x\" $public_key"
    echo "ssh-ed25519 AAAAbad x"
} > "$test_folder/github"
github_address=https://github.com/some-name.keys
expected_keys="
# mine
$(key_block "$github_address" "$(cat "$test_folder/github-key.pub")" "$github_address" "$public_key")"
test_case "GitHub keys: block, own key moved into it, bad lines dropped, rerun the same"
run_script first create-user.sh --user new --github-user @some-name --add-github-user-public-ssh-keys
check first "exit code 0" has_exit_code 0
check first "your other lines, and a block with the new key and your own one" equals "$expected_keys" "$(cat "$new_user_keys")"
check first "one line about the 1 key that moved" shows_times 1 "INFO.*SSH keys that move from a line of your own .*: '1'\."
check first "no key is lost, so there is no warning about that" not shows "WARN.*loses"
check first "mode 0600" equals 0600 "$(file_mode "$new_user_keys")"
check first "it says that 2 lines are left out" shows "Left out '2' lines"
github_key=$(key_text github-key)
check first "the start and the end of the key are shown" shows "  ${github_key:0:15}\.\.\.${github_key: -15}  mine .* GitHub$"
check first "with options there is no question" not shows "Use these"
run_script again create-user.sh --user new --github-user github.com/some-name.keys --add-github-user-public-ssh-keys
check again "a rerun: exit code 0" has_exit_code 0
check again "a rerun: the same file" equals "$expected_keys" "$(cat "$new_user_keys")"

test_case "GitHub keys: a bad answer keeps the old keys"
echo '<html>junk</html>' > "$test_folder/github"
run_script not-keys create-user.sh --user new --github-user some-name --add-github-user-public-ssh-keys
check not-keys "no keys: exit code 1" has_exit_code 1
check not-keys "no keys: a message that says so" shows "not keys"
check not-keys "no keys: the key file is unchanged" equals "$expected_keys" "$(cat "$new_user_keys")"
printf 404 > "$test_folder/flag.github-keys-status"
run_function no-account create-user.sh '
    github_fetch some-name
    echo "Problem: $problem Keys: <$github_keys>"'
check no-account "no such account: a message that says so, and no keys" \
    shows "^Problem: GitHub has no account called 'some-name'\. Keys: <>$"

#@ create-user
reset_system
make_key first-key
make_key second-key
mkdir -p "$test_folder/root/home/new/.ssh"
echo "$public_key" > "$new_user_keys"
key_address=https://keys.example/k
test_case "address keys: own block, own key moved into it, rerun the same"
# A file from a Windows editor: a byte order mark right before the first key, and carriage returns.
{
    printf '\357\273\277'
    sed $'s/$/\r/' "$test_folder/first-key.pub"
    printf '# keys\r\n'
} > "$test_folder/web"
run_script windows-file create-user.sh --user new --add-url-public-ssh-keys "$key_address"
check windows-file "a Windows file: exit code 0" has_exit_code 0
check windows-file "a Windows file: its key is added once" equals 1 "$(count_lines "$new_user_keys" "$(key_text first-key)")"

# The key in the address block is now on GitHub too, and stays where it is. The address also has a new one.
both_sources="--github-user some-name --add-github-user-public-ssh-keys --add-url-public-ssh-keys $key_address"
cp "$test_folder/first-key.pub" "$test_folder/github"
cat "$test_folder/first-key.pub" "$test_folder/hostkey.pub" "$test_folder/second-key.pub" > "$test_folder/web"
expected_keys=$(key_block "$key_address" "$(cat "$test_folder/first-key.pub")" "$key_address" "$public_key" \
    "$key_address" "$(cat "$test_folder/second-key.pub")")
run_script both create-user.sh --user new $both_sources
check both "GitHub too: exit code 0" has_exit_code 0
check both "GitHub too: each key is there once" \
    equals "$expected_keys" "$(cat "$new_user_keys")"
check both "GitHub too: one line about the 1 key that is left out" shows_times 1 "INFO.*Left out '1' SSH keys"
run_script again create-user.sh --user new $both_sources
check again "a rerun: exit code 0" has_exit_code 0
check again "a rerun: the same file" equals "$expected_keys" "$(cat "$new_user_keys")"

test_case "address keys: a private key is refused and shown nowhere"
cat "$test_folder/first-key.pub" "$test_folder/second-key" > "$test_folder/web"
run_script private-key create-user.sh --user new --add-url-public-ssh-keys "$key_address"
check private-key "exit code 1" has_exit_code 1
check private-key "an error about a private key" shows "ERROR.*private key"
check private-key "the key file is unchanged" equals "$expected_keys" "$(cat "$new_user_keys")"
check none "the private key is not in the output or a state file" shown_nowhere "$test_folder/second-key" "$runs" "$state_folder"

#@ keys create-user
reset_system
make_key first-key ed25519 "me at work"
make_key second-key
test_case "public keys from a file: cleaned and tested like keys from the web"
{
    printf '\357\273\277'
    sed $'s/$/\r/' "$test_folder/first-key.pub"
    printf '# keys\r\nssh-ed25519 AAAAbad x\r\n'
    echo "from=\"10.0.0.1\" $(cat "$test_folder/second-key.pub")"
} > "$test_folder/windows-file.pub"
echo "from=\"10.0.0.1\" $public_key" > "$test_folder/only-options"
echo '# nothing' > "$test_folder/only-comments"
run_function read-file create-user.sh '
    public_keys_read_file "$TEST_FOLDER/windows-file.pub"
    keys_show
    echo "Keys: <$fetched> Number: <$fetched_count> Problem: <$problem>"'
check read-file "only the whole plain key is left, without the mark and the carriage return, and with its own comment" \
    shows "^Keys: <$(plain_key first-key) me at work> Number: <1> Problem: <>$"
check read-file "a warning about the 2 other lines" shows "WARN.*Left out '2' lines from '$test_folder/windows-file.pub'"
run_function bad-files create-user.sh '
    for file_name in only-options only-comments second-key missing; do
        public_keys_read_file "$TEST_FOLDER/$file_name"
        echo "$file_name: <$fetched> $problem"
    done'
check bad-files "only a key with options" shows "^only-options: <> .* has no plain SSH public keys"
check bad-files "only comments" shows "^only-comments: <> .* has no SSH public keys"
check bad-files "a private key" shows "^second-key: <> There is a private key in"
check bad-files "no such file" shows "^missing: <> .* does not exist"

test_case "keys of a GitHub account: Enter takes the default only the first time"
echo '<html>junk</html>' > "$test_folder/github"
make_key root/home/me/.ssh/id_ed25519
fake timeout 'shift; exec "$@"'
fake ssh 'cat "$TEST_FOLDER/reply" >&2; exit 255'
echo "Hi octocat! You've successfully authenticated, but GitHub does not provide shell access." > "$test_folder/reply"
answer_function default-name create-user.sh '||' 'ask_github_keys; echo "Account: <$github>"'
check default-name "exit code 0" has_exit_code 0
check default-name "the account that GitHub knows the SSH key of is the default" shows "GitHub name or address \[octocat\]"
check default-name "after an error, an empty answer means none" shows "GitHub name or address\. Leave empty for none"
check default-name "no account is chosen" shows "^Account: <>$"
echo "ssh: connect to host github.com port 22: Network is unreachable" > "$test_folder/reply"
answer_function no-network create-user.sh '' 'ask_github_keys; echo "Account: <$github>"'
check no-network "without a network: exit code 0" has_exit_code 0
check no-network "without a network: one line says so, and there is no default" \
    shows "GitHub gave no user name .*: '1' no answer from GitHub\."
check no-network "without a network: Enter takes none" shows "^Account: <>$"

#@ create-user add-keys
make_source_keys
check_shared_key github web
check_shared_key web keys

#@ create-user add-keys
reset_system
make_source_keys
give_sudo_with_password
from_github="--github-user octocat --add-github-user-public-ssh-keys"
from_address="--add-url-public-ssh-keys $web_source"
from_user="--add-user-public-ssh-keys ubuntu"

test_case "all four sources in one run: one block, with the source above each key"
list_keys keys 1
list_keys web 1 2
list_keys github 1 2 3
listed_key 4 > "$test_folder/root/home/ubuntu/.ssh/authorized_keys"
hand_made=$'# by hand\n\nssh-rsa   AAAAown  own'
echo "$hand_made" > "$authorized_keys"
run_script fresh create-user.sh --user me --add-febkosq8-public-ssh-keys $from_address $from_github $from_user
check fresh "exit code 0" has_exit_code 0
all_keys=$(key_block "$febkosq8_source" "$(listed_key 1)" "$web_source" "$(listed_key 2)" \
    "$github_source" "$(listed_key 3)" "User ubuntu" "$(listed_key 4)")
check fresh "the whole file" equals "$hand_made
$all_keys" "$(cat "$authorized_keys")"
check fresh "one line about the 2 keys that more sources have" shows_times 1 "INFO.*Left out '2' SSH keys"

test_case "one source again: the others keep their keys, and a line below the block stays there"
echo "ssh-rsa AAAAlate late" >> "$authorized_keys"
make_older "$authorized_keys" "$test_folder/keys-older"
run_script no-source create-user.sh --user me --defaults
check no-source "without a source, only the time of the last sync is new" only_time_moved "$authorized_keys" "$test_folder/keys-older"
run_script one-again create-user.sh --user me $from_github
check one-again "exit code 0" has_exit_code 0
check one-again "the file is the same" equals "$hand_made
$all_keys
ssh-rsa AAAAlate late" "$(cat "$authorized_keys")"

test_case "with --only-public-ssh-keys, only the keys in that file come from the sources"
# Key 2 is not in the list, so it stays on the line of your own, and key 3 moves.
list_keys listed 1 3 4
{ listed_key 2; listed_key 3; } > "$authorized_keys"
run_script only-listed create-user.sh --user me --add-febkosq8-public-ssh-keys $from_github --only-public-ssh-keys "$test_folder/listed"
check only-listed "the block has keys 1 and 3" \
    equals "$(listed_key 2)
$(key_block "$febkosq8_source" "$(listed_key 1)" "$github_source" "$(listed_key 3)")" "$(cat "$authorized_keys")"
check only-listed "a warning about the key that no source has" shows "WARN.*that no chosen source has: '1'"

test_case "a key that one chosen source drops stays when another has it"
list_keys keys 1
list_keys web 2 3
list_keys github 2 3
: > "$authorized_keys"
run_script all-sources create-user.sh --user me --add-febkosq8-public-ssh-keys $from_address $from_github
check all-sources "the address comes before GitHub" \
    equals "$(key_block "$febkosq8_source" "$(listed_key 1)" "$web_source" "$(listed_key 2)" "$web_source" "$(listed_key 3)")" \
    "$(cat "$authorized_keys")"
list_keys keys 4
list_keys web 3
list_keys github 1 2
run_script all-dropped create-user.sh --user me --add-febkosq8-public-ssh-keys $from_address $from_github
check all-dropped "exit code 0" has_exit_code 0
for key_number in 1 2 3 4; do
    check all-dropped "key $key_number is there once" equals 1 "$(count_lines "$authorized_keys" "$(key_text "key-$key_number")")"
done
check all-dropped "no warning about removed keys" not shows "WARN.*loses"

test_case "a key that the only chosen source drops goes, with a warning"
list_keys web 4
run_script one-source create-user.sh --user me $from_address
check one-source "exit code 0" has_exit_code 0
check one-source "key 3 is gone" equals 0 "$(count_lines "$authorized_keys" "$(key_text key-3)")"
check one-source "a warning about the 1 key" shows "WARN.*SSH keys that 'me' loses.*: '1'\."

#@ create-user add-keys
# Both scripts, one after the other, from the same file. Key 1 is at two sources.
reset_system
make_source_keys
give_sudo_with_password
list_keys keys 1 2
list_keys github 1 3
listed_key 4 > "$test_folder/root/home/ubuntu/.ssh/authorized_keys"
create_options="--user me --github-user octocat --add-github-user-public-ssh-keys --add-user-public-ssh-keys ubuntu"
expected_keys="$public_key
$(key_block "$febkosq8_source" "$(listed_key 1)" "$febkosq8_source" "$(listed_key 2)" \
    "$github_source" "$(listed_key 3)" "User ubuntu" "$(listed_key 4)")"

# Usage: check_same_file RUN. Each script writes its own version.
check_same_file() {
    check "$1" "exit code 0" has_exit_code 0
    check "$1" "the file is as expected" \
        equals "$(without_version <(echo "$expected_keys"))" "$(without_version "$authorized_keys")"
}

test_case "create-user, then add-keys, twice: the same file"
# Each script moves the key of its own source from your line into the block.
{ echo "$public_key"; listed_key 2; listed_key 3; } > "$authorized_keys"
run_script create-first create-user.sh $create_options
run_script add-second add-keys.sh
check add-second "it says that 1 key moved" shows_times 1 "Finished: keys added: 0, moved into the block: 1, already there: 1\."
check_same_file add-second
run_script create-third create-user.sh $create_options
check_same_file create-third
run_script add-fourth add-keys.sh
check_same_file add-fourth

test_case "add-keys, then create-user, twice: the same file"
echo "$public_key" > "$authorized_keys"
run_script add-first add-keys.sh
run_script create-second create-user.sh $create_options
check_same_file create-second
run_script add-third add-keys.sh
check_same_file add-third
run_script create-fourth create-user.sh $create_options
check_same_file create-fourth

#@ create-user add-keys
# A file of older versions: a block of add-keys.sh, one of GitHub and one of an address, with doubles, lines of your own around them, a key
# with a limit in the first block, and one without a source that was typed into the GitHub block.
reset_system
make_source_keys
give_sudo_with_password
make_key hand-key
list_keys keys 1 2
listed_key 4 > "$test_folder/web"
hand_line="$(plain_key hand-key) my laptop"
{
    echo "$public_key"
    echo "# <-- BEGIN 2 keys from https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/ssh/ssh-keys.pub -->"
    listed_key 1
    listed_key 2
    echo "$own_line"
    echo "# <-- END keys from https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/ssh/ssh-keys.pub | Last sync: x -->"
    echo "# between"
    echo "# <--Febkosq8 GitHub keys - start-->"
    echo "$(plain_key key-1) github.com/octocat"
    echo "$(plain_key key-3) github.com/octocat"
    echo "$hand_line"
    echo "# <--Febkosq8 GitHub keys - end-->"
    echo "# <--Febkosq8 URL keys - start-->"
    echo "$(plain_key key-3) $web_source"
    echo "$(plain_key key-4) $web_source"
    echo "# <--Febkosq8 URL keys - end-->"
    echo "# last"
} > "$test_folder/old-file"

# Usage: expected_file SOURCE LINE... The new file, with these keys behind those of the first block.
expected_file() {
    echo "$public_key"
    key_block "$febkosq8_source" "$(listed_key 1)" "$febkosq8_source" "$(listed_key 2)" "$febkosq8_source" "$own_line" "$@"
    printf '%s\n' "# between" "$hand_line" "# last"
}

test_case "the blocks of older versions become one: add-keys"
cp "$test_folder/old-file" "$authorized_keys"
run_script add-keys add-keys.sh
check add-keys "exit code 0" has_exit_code 0
check add-keys "each key once with its source, and your own lines outside" \
    equals "$(keys_writer=add-keys.sh expected_file "$web_source" "$(plain_key key-3)" "$web_source" "$(plain_key key-4)")" \
    "$(cat "$authorized_keys")"

test_case "the blocks of older versions become one: create-user"
listed_key 4 > "$test_folder/root/home/ubuntu/.ssh/authorized_keys"
cp "$test_folder/old-file" "$authorized_keys"
run_script create-user create-user.sh --user me --add-user-public-ssh-keys ubuntu
check create-user "exit code 0" has_exit_code 0
check create-user "the same file" \
    equals "$(expected_file "$web_source" "$(plain_key key-3)" "$web_source" "$(plain_key key-4)")" "$(cat "$authorized_keys")"
check create-user "no key is lost, so there is no warning about that" not shows "WARN.*loses"

#@ create-user add-keys
make_source_keys
check_limited_rerun github
check_limited_rerun keys

reset_system
test_case "limits on your own lines are neither lifted nor cost a login: copied keys"
echo "$own_line" > "$authorized_keys"
printf '%s other\n' "$(plain_key key-2)" "$(plain_key key-3)" > "$test_folder/root/home/ubuntu/.ssh/authorized_keys"
run_script copied create-user.sh --user me --add-user-public-ssh-keys ubuntu
check copied "exit code 0" has_exit_code 0
check copied "the key you have limited is left out, and the other one is added" \
    equals "$own_line
$(key_block "User ubuntu" "$(plain_key key-3) other")" "$(cat "$authorized_keys")"
check copied "a warning about the 1 key" shows "WARN.*Left out '1' "

#@ create-user add-keys
# With a start or end line missing or doubled, it is not clear which lines are your own, so both scripts must refuse.
make_source_keys
start_mark="# fus: SSH keys - start"
end_mark="# fus: SSH keys - end"
old_start_mark="# <--Febkosq8 GitHub keys - start-->"

for unclear_marks in "$start_mark" "$end_mark" "$start_mark"$'\n'"$start_mark"$'\n'"$end_mark" "$old_start_mark"$'\n'"$end_mark"; do
    reset_system
    test_case "a file with only these marks is refused: ${unclear_marks//$'\n'/, }"
    printf '%s\n' "$unclear_marks" "$own_line" > "$authorized_keys"
    cp "$authorized_keys" "$test_folder/keys-before"
    run_script create-user create-user.sh --user me --add-user-public-ssh-keys ubuntu
    check create-user "create-user.sh: exit code 1" has_exit_code 1
    check create-user "create-user.sh: 1 error" shows_times 1 "ERROR.*do not match up"
    check create-user "create-user.sh: the key file is unchanged" cmp "$test_folder/keys-before" "$authorized_keys"
    run_script add-keys add-keys.sh
    check add-keys "add-keys.sh: exit code 1" has_exit_code 1
    check add-keys "add-keys.sh: 1 error" shows_times 1 "ERROR.*do not match up"
    check add-keys "add-keys.sh: the key file is unchanged" cmp "$test_folder/keys-before" "$authorized_keys"
done

# SSH uses the first line that has the key. One block for all keys would put the line from GitHub before the one with command= here.
for other_options in '' 'from="10.0.0.1" '; do
    reset_system
    test_case "a key with command= and again with '$other_options': the line that counts stays the first one"
    {
        printf '%s\n' "# <-- BEGIN 1 keys from x -->" "$(plain_key key-1)" "# <-- END keys from x -->"
        echo "command=\"backup\" $(plain_key key-2)"
        printf '%s\n' "$old_start_mark" "$other_options$(plain_key key-2) github.com/octocat" "# <--Febkosq8 GitHub keys - end-->"
    } > "$authorized_keys"
    cp "$authorized_keys" "$test_folder/keys-before"
    list_keys keys 1
    run_script limit-create-user create-user.sh --user me --add-febkosq8-public-ssh-keys
    run_script limit-add-keys add-keys.sh
    for run_name in limit-create-user limit-add-keys; do
        check "$run_name" "$run_name: exit code 1" has_exit_code 1
        check "$run_name" "$run_name: an error that names the line" shows_times 1 "ERROR.*in line '4' .* Keep only one line"
    done
    check none "the key file is unchanged" cmp "$test_folder/keys-before" "$authorized_keys"
done

reset_system
test_case "a key with from= first: the order of its other lines stays too"
{
    echo "from=\"192.0.2.1\" $(plain_key key-2)"
    printf '%s\n' "# <-- BEGIN 1 keys from x -->" "$(plain_key key-1)" "# <-- END keys from x -->"
    echo "command=\"backup\" $(plain_key key-2)"
    printf '%s\n' "$old_start_mark" "$(plain_key key-2) github.com/octocat" "# <--Febkosq8 GitHub keys - end-->"
} > "$authorized_keys"
cp "$authorized_keys" "$test_folder/keys-before"
list_keys keys 1
run_script limit-create-user create-user.sh --user me --add-febkosq8-public-ssh-keys
check limit-create-user "create-user.sh: an error that names the line" shows_times 1 "ERROR.*in line '1' .* Keep only one line"
run_script limit-add-keys add-keys.sh
check limit-add-keys "add-keys.sh: an error that names the line" shows_times 1 "ERROR.*in line '1' .* Keep only one line"
check none "the key file is unchanged" cmp "$test_folder/keys-before" "$authorized_keys"

reset_system
test_case "a limited line in the block stays, with your own line without limits below it"
{
    key_block "https://github.com/octocat.keys" "command=\"backup\" $(plain_key key-1)" "User ubuntu" "no-pty $(plain_key key-2)"
    printf '%s\n' "$(plain_key key-1)" "$(plain_key key-2)"
} > "$authorized_keys"
cp "$authorized_keys" "$test_folder/keys-before"
echo "no-pty $(plain_key key-2)" > "$test_folder/root/home/ubuntu/.ssh/authorized_keys"
list_keys keys 1
run_script limit-create-user create-user.sh --user me --add-febkosq8-public-ssh-keys --add-user-public-ssh-keys ubuntu
check limit-create-user "create-user.sh: exit code 0" has_exit_code 0
check none "create-user.sh: the key file is unchanged" cmp "$test_folder/keys-before" "$authorized_keys"
run_script limit-add-keys add-keys.sh
check limit-add-keys "add-keys.sh: exit code 0" has_exit_code 0
check none "add-keys.sh: only the version in the key file is new" \
    equals "$(without_version "$test_folder/keys-before")" "$(without_version "$authorized_keys")"

reset_system
test_case "a copied line with other limits is left out"
{
    key_block "$febkosq8_source" "$(listed_key 1)"
    echo "command=\"backup\" $(plain_key key-2)"
} > "$authorized_keys"
cp "$authorized_keys" "$test_folder/keys-before"
echo "from=\"10.0.0.1\" $(plain_key key-2)" > "$test_folder/root/home/ubuntu/.ssh/authorized_keys"
run_script copied create-user.sh --user me --add-user-public-ssh-keys ubuntu
check copied "exit code 0" has_exit_code 0
check copied "a warning about the 1 key" shows "WARN.*Left out '1' "
check none "the key file is unchanged" cmp "$test_folder/keys-before" "$authorized_keys"

# The marks of an old block in a file from Windows.
reset_system
test_case "an old block with carriage returns is taken over"
printf '%s\r\n' "# <-- BEGIN 1 keys from x -->" "$(plain_key key-1)" "# <-- END keys from x -->" > "$authorized_keys"
list_keys keys 1
run_script windows-block add-keys.sh
check windows-block "exit code 0" has_exit_code 0
check windows-block "one new block" \
    equals "$(keys_writer=add-keys.sh key_block "$febkosq8_source" "$(listed_key 1)")" "$(cat "$authorized_keys")"

#@ create-user
# This key can log in as root here.
reset_system
make_key private-key
make_key other-key
private_key="$test_folder/private-key"
ssh_folder="$test_folder/root/home/me/.ssh"
chmod 644 "$private_key"
mkdir -p "$test_folder/root/home/root/.ssh"
cp "$private_key.pub" "$test_folder/root/home/root/.ssh/authorized_keys"
cp "$authorized_keys" "$test_folder/keys-before"
test_case "private key: copied with the right modes, not a login key"
run_script first create-user.sh --user me --add-private-ssh-key "$private_key" --verbose
check first "exit code 0" has_exit_code 0
check first "the key is in id_ed25519" cmp "$private_key" "$ssh_folder/id_ed25519"
check first "its public part is next to it" cmp "$private_key.pub" "$ssh_folder/id_ed25519.pub"
check first "mode 0700 for the folder" equals 0700 "$(file_mode "$ssh_folder")"
check first "mode 0600 for the key" equals 0600 "$(file_mode "$ssh_folder/id_ed25519")"
check first "mode 0644 for the public part" equals 0644 "$(file_mode "$ssh_folder/id_ed25519.pub")"
check first "the login keys are unchanged" cmp "$test_folder/keys-before" "$authorized_keys"
check first "one warning that the key can log in as root" \
    shows_times 1 "WARN.*$private_key' can log in to this machine ('proxmox') as root"

test_case "private key: a rerun changes nothing"
touch -t 202001010000 "$ssh_folder"/id_*
files_before=$(ls -l "$ssh_folder")
run_script again create-user.sh --user me --add-private-ssh-key "$private_key" --verbose
check again "exit code 0" has_exit_code 0
check again "the files and their times are the same" equals "$files_before" "$(ls -l "$ssh_folder")"

test_case "private key: another key is kept, a public key is refused"
fake_sudo_rules
run_script other-key create-user.sh --user me --add-private-ssh-key "$test_folder/other-key" --passwordless-sudo
check other-key "another key under that name: exit code 1" has_exit_code 1
check other-key "another key under that name: 1 error" shows_times 1 "ERROR.*not the same key"
check other-key "another key under that name: the old one stays" cmp "$private_key" "$ssh_folder/id_ed25519"
check other-key "another key under that name: no system command is called" not called_like .
check other-key "another key under that name: no sudo rule is made" not test -e "$test_folder/root/etc/sudoers.d/90-me"
run_function public-key create-user.sh 'private_keys_check "$TEST_FOLDER/other-key.pub"; echo "Problem: $problem"'
check public-key "a public key is refused" shows "^Problem: '$test_folder/other-key.pub' is a public key\."
check none "no line of the key is in the output or a state file" shown_nowhere "$private_key" "$runs" "$state_folder"

#@ create-user
# One run with a private key, an address with a ? in it and a typed password. The address is shown as it was given.
reset_system
make_key private-key
printf '%s\n' "$public_key" > "$test_folder/web"
fake passwd '
    case $1 in
        -S) echo "$2 L x" ;;
        *)
            stty -echo
            printf "New password: "
            read -r typed_password
            stty echo
            echo
            [ "$typed_password" = pw-S3CRET ] && echo "passwd $1" >> "$TEST_FOLDER/calls"
            ;;
    esac'
test_case "secrets: never in a shown command or a state file"
give_sudo_with_password
answer_script secrets create-user.sh '||pw-S3CRET' --user me --add-private-ssh-key "$test_folder/private-key" \
    --add-url-public-ssh-keys 'https://keys.example/k?a=1' --verbose
check secrets "exit code 0" has_exit_code 0
check secrets "the answer from the option has the full address" \
    shows "SSH keys from a web page: 'https://keys.example/k?a=1', from --add-url-public-ssh-keys. Not asked"
check secrets "the shown command has the full address" shows "\[RUN\] \[create-user\] curl .*https://keys.example/k?a=1"
check secrets "the command for the password is shown" shows "\[RUN\] \[create-user\] passwd me"
check secrets "the typed password arrives" called "passwd me"
check secrets "writing the private key is shown" shows "\[RUN\].*Writing the file '.*/id_ed25519' as user"
check secrets "the typed password is not on the screen" not shows pw-S3CRET
check secrets "the typed password is in no state file" not grep -r pw-S3CRET "$state_folder"
check none "no line of the private key is in the output or a state file" \
    shown_nowhere "$test_folder/private-key" "$runs" "$state_folder"

#@ common tailscale
# No script takes a Tailscale key, but someone can try.
reset_system
test_case "secrets: a Tailscale key is not on the screen"
run_script tailscale-key tailscale.sh --tailscale-auth-key tskey-auth-S3CRET
check tailscale-key "exit code 1" has_exit_code 1
check tailscale-key "the key is not on the screen" not shows S3CRET

#@ create-user
# Root has its own login key and an RSA key. The user me has two of one type, and the first has the .pub file of the second.
reset_system
ssh_folder="$test_folder/root/home/me/.ssh"
root_ssh_folder="$test_folder/root/home/root/.ssh"
mkdir -p "$root_ssh_folder"
make_key root/home/root/.ssh/own ed25519 own
make_key root/home/root/.ssh/work rsa $'wo\e[31mrk'
make_key root/home/me/.ssh/one ed25519 one
make_key root/home/me/.ssh/two ed25519 two
make_key ec-key ecdsa
echo text > "$test_folder/not-a-key"
key_of_one=$(key_text root/home/me/.ssh/one)
short_key_of_one="${key_of_one:0:15}\.\.\.${key_of_one: -15}"
cp "$ssh_folder/two.pub" "$ssh_folder/one.pub"
echo "from=\"10.0.0.1\" $(cat "$root_ssh_folder/own.pub")" > "$root_ssh_folder/authorized_keys"
grep -hv -e ----- "$root_ssh_folder/own" "$root_ssh_folder/work" "$ssh_folder/one" "$ssh_folder/two" "$test_folder/ec-key" \
    > "$test_folder/private-lines"

# The terminal is wide enough for long paths.
test_case "private key list: shown by public key"
PTY_COLUMNS=400 TERM=dumb answer_function numbered-list create-user.sh 'y|' 'ask_private_keys me; echo "Chosen: <$private_keys>"'
check numbered-list "exit code 0" has_exit_code 0
check numbered-list "a header" shows "^        Key   File  *Public key$"
check numbered-list "root's login key has a note and starts unticked" \
    shows "^ 1) \[ \] key1  $root_ssh_folder/own (can log in as root)  ssh-ed25519 "
check numbered-list "a key is shown with its own public key, not the one of its .pub file" \
    shows " key3  $ssh_folder/one  *ssh-ed25519 $short_key_of_one"
check numbered-list "with only Enter no key is chosen" shows "^Chosen: <>$"

# First own and one, which have the same type. Then own, work and the row for a file, with one that is no key and one that is. The user
# ubuntu gets the keys and has one already, which is not in the list.
test_case "private key list: chosen and copied"
new_key_folder="$test_folder/root/home/ubuntu/.ssh"
make_key root/home/ubuntu/.ssh/has-already
same_type_rows=$' \e[B\e[B '
other_rows=$' \e[B \e[B\e[B\e[B '
PTY_COLUMNS=400 answer_script arrow-keys create-user.sh \
    "|y|$same_type_rows|$other_rows|$test_folder/not-a-key|$test_folder/ec-key|" --user ubuntu
check arrow-keys "exit code 0" has_exit_code 0
check arrow-keys "the user's own key is not in the list" not shows "\] key[0-9].*/has-already"
check arrow-keys "root's login key starts unticked" shows "> \[ \] key1 "
# The list goes 8 lines up: the header, four keys, one for the file and two of help.
check arrow-keys "the list is redrawn in full" shows "$escape\[8A$escape\[8M        Key   File  *Public key$"
check arrow-keys "a key is shown with its own public key, not the one of its .pub file" shows "\[ \] key3 .*$short_key_of_one"
check arrow-keys "a comment cannot change the terminal" shows "\[ \] key2 .*  ssh-rsa AAAA.\{11\}\.\.\..\{15\} wo\[31mrk$"
check arrow-keys "two of one type are asked again" \
    shows "ERROR.*$root_ssh_folder/own' and '$ssh_folder/one' have the same type"
check arrow-keys "a file that is no key is asked again" shows "ERROR.*$test_folder/not-a-key' is not a private SSH key"
check arrow-keys "one warning for root's login key" \
    shows_times 1 "WARN.*$root_ssh_folder/own' can log in to this machine ('proxmox') as root"
check arrow-keys "the first key is copied" cmp "$root_ssh_folder/own" "$new_key_folder/id_ed25519"
check arrow-keys "the second key is copied" cmp "$root_ssh_folder/work" "$new_key_folder/id_rsa"
check arrow-keys "the key of the file is copied" cmp "$test_folder/ec-key" "$new_key_folder/id_ecdsa"
for key_name in id_ed25519 id_rsa id_ecdsa; do
    check arrow-keys "mode 0600 for $key_name" equals 0600 "$(file_mode "$new_key_folder/$key_name")"
done
check none "no line of a private key is in the output or a state file" \
    shown_nowhere "$test_folder/private-lines" "$runs" "$state_folder"

test_case "private key list: not asked when the user has every key already"
rm -r "$ssh_folder" "$root_ssh_folder"
answer_script own-keys-only create-user.sh '|' --user ubuntu
check own-keys-only "exit code 0" has_exit_code 0
check own-keys-only "no question" not shows "==> Copy private SSH keys\|==> Private SSH key file"
check own-keys-only "one line says why, and names the option" shows_times 1 \
    "INFO.*No private SSH key to copy to 'ubuntu': the only ones .* 'ubuntu' has already\. .*--add-private-ssh-key <pathToPrivateKey>"

#@ create-user proxmox-container
# That create-user.sh allows root's own login key with a warning is in the case "private key: copied with the right modes".
reset_system
use_proxmox
make_key login-key
make_key ec-key ecdsa
mkdir -p "$test_folder/root/home/root/.ssh"
cp "$test_folder/login-key.pub" "$test_folder/root/home/root/.ssh/authorized_keys"
test_case "private key: root's own login key is allowed with a warning, the option can repeat"
run_script two-keys proxmox-container.sh --defaults $required_options \
    --add-private-ssh-key "$test_folder/login-key" --add-private-ssh-key "$test_folder/ec-key"
check two-keys "exit code 0" has_exit_code 0
check two-keys "one warning for root's login key" \
    shows_times 1 "WARN.*$test_folder/login-key' can log in to this machine ('proxmox') as root"
check two-keys "create-user.sh gets both keys" \
    called_like "create-user\.sh .*--add-private-ssh-key [^ ]*/id_ecdsa --add-private-ssh-key [^ ]*/id_ed25519"
check two-keys "the copies are removed" called_like "rm -rf .*setup-key"
check two-keys "both paths are in the note" equals "<$test_folder/login-key>
<$test_folder/ec-key>" "$(note_options two-keys | grep -A1 -xF -e "<--add-private-ssh-key>" | grep -F "<$test_folder/")"

#@ create-user proxmox-container
reset_system
use_proxmox
make_key first-key
make_key second-key
same_type="--add-private-ssh-key $test_folder/first-key --add-private-ssh-key $test_folder/second-key"
test_case "private key: two of one type are refused"
run_script create-user create-user.sh --user me $same_type
run_script container proxmox-container.sh --defaults $required_options $same_type
for run_name in create-user container; do
    check "$run_name" "$run_name: exit code 1" has_exit_code 1
    check "$run_name" "$run_name: one error that names both files" \
        shows_times 1 "ERROR.*$test_folder/first-key' and '$test_folder/second-key' have the same type"
    check "$run_name" "$run_name: nothing is made" not called_like "pct create\|usermod\|useradd\|adduser"
done

#@ shell-profile node
reset_system
fake_nvm
give_plugin_packages zsh-autosuggestions zsh-syntax-highlighting
zshrc="$test_folder/root/home/me/.zshrc"
printf 'mine1\n\n\nmine2\n\n' > "$bashrc"
run_script first-profile shell-profile.sh --zsh
run_script first-node node.sh --node-version 24
echo mine3 >> "$bashrc"
cp "$bashrc" "$test_folder/bashrc-before"
cp "$zshrc" "$test_folder/zshrc-before"
test_case "both blocks: a rerun changes no byte"
run_script second-profile shell-profile.sh --zsh
run_script second-node node.sh --node-version 24
check second-profile "shell-profile.sh: exit code 0" has_exit_code 0
check second-node "node.sh: exit code 0" has_exit_code 0
check none "the Bash file has 2 blocks" equals 2 "$(grep -c "^# fus: .* settings - start$" "$bashrc")"
check none "the Bash file is the same" cmp "$test_folder/bashrc-before" "$bashrc"
check none "the Zsh file is the same" cmp "$test_folder/zshrc-before" "$zshrc"
