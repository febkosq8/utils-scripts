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
    list_options "$SETUP_FOLDER/proxmox/ubuntu-container.sh" > "$test_folder/container-options"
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
                --git-gpg-signing-key) ;;  # A new container has no GPG key. --git-add-private-gpg-key brings one.
                --ssh-reset-config) ;;  # A new container has the default SSH settings file.
                --full-name) ;;  # It takes the Git name.
                --default-zsh) ;;  # --zsh does it.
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

# Usage: add_keys_from RUN SOURCE KEY_NUMBER... The source now lists these keys, and its block in $authorized_keys is made again.
# GitHub and URL are blocks of create-user.sh, and that needs only its function. Repository is the block of add-keys.sh.
add_keys_from() {
    local run_name=$1 source_name=$2 key_number
    shift 2
    for key_number in "$@"; do echo "$(plain_key "key-$key_number") listed"; done > "$test_folder/keys"
    if [ "$source_name" = Repository ]; then
        run_script "$run_name" add-keys.sh
    else
        run_function "$run_name" create-user.sh '
            keys_file=$HOME/.ssh/authorized_keys
            work_dir=$(mktemp -d)
            trap "rm -rf \"\$work_dir\"" 0
            keys_block '"$source_name"' "$(cat "$TEST_FOLDER/keys")" "$keys_file"'
    fi
    check "$run_name" "$source_name with key $*: exit code 0" has_exit_code 0
}

# Usage: check_shared_key SOURCE OTHER_SOURCE. Both list key 1, and then the first one drops it.
check_shared_key() {
    reset_system
    test_case "a key that two sources list stays when one drops it: $1, then $2"
    echo "$own_line" > "$authorized_keys"
    add_keys_from added "$1" 1 2
    add_keys_from added-by-other "$2" 1 2 3
    check added-by-other "key 1 is in both blocks" equals 2 "$(count_lines "$authorized_keys" "$(key_text key-1)")"
    add_keys_from dropped "$1" 4
    check dropped "key 1 is still there" file_has "$authorized_keys" "$(key_text key-1)"
    check dropped "key 3 is still there" file_has "$authorized_keys" "$(key_text key-3)"
    check dropped "your own line is still the first one" equals "$own_line" "$(head -1 "$authorized_keys")"
    check dropped "key 2 is only on your own line" equals 1 "$(count_lines "$authorized_keys" "$(key_text key-2)")"
}

# The key file without the time of the last sync.
keys_without_time() {
    sed 's/Last sync.*//' "$authorized_keys"
}

# Usage: check_limited_rerun SOURCE. A plain key in the block stays next to a limited line of your own, but no plain one is added
# next to it.
check_limited_rerun() {
    local keys_before
    reset_system
    test_case "limits on your own lines are neither lifted nor cost a login: reruns of $1"
    : > "$authorized_keys"
    add_keys_from without-limit "$1" 1 2
    echo "$own_line" >> "$authorized_keys"
    keys_before=$(keys_without_time)
    add_keys_from with-limit "$1" 1 2
    check with-limit "the first rerun leaves the file as it was" equals "$keys_before" "$(keys_without_time)"
    add_keys_from with-limit-again "$1" 1 2
    check with-limit-again "the second rerun too" equals "$keys_before" "$(keys_without_time)"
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
check first "2 keys in the key file" equals 2 "$(grep -c . "$new_user_keys")"
check first "a sudo rule without a password" file_has "$sudo_rule" "NOPASSWD: ALL"
check first "the sudo rule says where it comes from" \
    file_has "$sudo_rule" "^# Written by create-user.sh from https://github.com/febkosq8/utils-scripts$"
check first "the key step runs as the new user" called_like "runuser -u new"
check first "without --full-name, the name of the account stays" not called_like "^usermod -c"

test_case "again: no double keys, sudo without a password stays"
run_script again create-user.sh --user new --add-user-public-ssh-keys ubuntu --defaults
check again "exit code 0" has_exit_code 0
check again "still 2 keys" equals 2 "$(grep -c . "$new_user_keys")"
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
answer_script answer create-user.sh '|n' --user new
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
    equals "$(cat "$test_folder/second-key.pub")" "$(cat "$new_user_keys")"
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
done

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
for file_name in sshrc sshd_config.d/10-login-messages.conf; do
    check first "$file_name says where it comes from" \
        file_has "$ssh_folder/$file_name" "^# Written by login-messages.sh from https://github.com/febkosq8/utils-scripts$"
done

test_case "again: no second backup"
run_script again login-messages.sh
check again "exit code 0" has_exit_code 0
check again "still 1 backup of each file" equals 2 "$(ls "$ssh_folder"/*.bak | grep -c .)"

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
show_summary with-sudo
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
check again "the welcome text line has one # in front" \
    equals "#session optional pam_motd.so motd=x" "$(head -1 "$test_folder/root/etc/pam.d/sshd")"

use_system arch pacman
echo '#%PAM' > "$test_folder/root/etc/pam.d/sshd"
echo 'session optional pam_motd.so' > "$test_folder/root/etc/pam.d/system-login"
test_case "quiet on Arch"
run_script arch quiet-messages.sh
check arch "exit code 0" has_exit_code 0
check arch "the welcome text of Arch is off" \
    equals "#session optional pam_motd.so" "$(cat "$test_folder/root/etc/pam.d/system-login")"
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
    check default "the file for $timer_name says where it comes from" file_has "$systemd_folder/$timer_name.d/override.conf" \
        "^# Written by auto-updates.sh from https://github.com/febkosq8/utils-scripts$"
done
check default "the apt settings say where they come from" \
    file_has "$apt_update_settings" "^// Written by auto-updates.sh from https://github.com/febkosq8/utils-scripts$"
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
fake apt-config 'cat "$TEST_FOLDER/root/etc/apt/apt.conf.d/52auto-updates" 2>/dev/null'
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

test_case "updates on Fedora: settings of an earlier version get no copy"
echo '# Written by auto-updates.sh. Running it again replaces this file.' > "$dnf_settings"
run_script earlier-version auto-updates.sh
check earlier-version "exit code 0" has_exit_code 0
check earlier-version "the only copy is the one of before" equals mine "$(cat "$dnf_settings".*.bak)"
check earlier-version "the file says where it comes from" \
    file_has "$dnf_settings" "^# Written by auto-updates.sh from https://github.com/febkosq8/utils-scripts$"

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
for settings_file in "$arch_service" "$arch_timer"; do
    check clock-time "${settings_file##*/} says where it comes from" \
        file_has "$settings_file" "^# Written by auto-updates.sh from https://github.com/febkosq8/utils-scripts$"
done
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
check in-backports "the source says where it comes from" \
    file_has "$backports_source" "^# Written by latest-git.sh from https://github.com/febkosq8/utils-scripts$"
check in-backports "Git comes from the backports" called_like "^apt-get .*install -y -t trixie-backports git$"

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
check first "1 start line" equals 1 "$(grep -c "^# <--Febkosq8 .bashrc - start-->$" "$bashrc")"
check first "1 end line" equals 1 "$(grep -c "^# <--Febkosq8 .bashrc - end-->$" "$bashrc")"
cp "$bashrc" "$test_folder/bashrc-before"
run_script again shell-profile.sh
check again "a second run: exit code 0" has_exit_code 0
check again "a second run changes nothing" cmp "$test_folder/bashrc-before" "$bashrc"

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
    case "$*" in *autosuggestions*) exit 1 ;; esac'
test_case "zsh without its plugins"
run_script plugins-fail shell-profile.sh --zsh
check plugins-fail "exit code 0" has_exit_code 0
check plugins-fail "a warning that says so" shows "WARN.*Trying zsh alone"
check plugins-fail "zsh is installed alone" called "sudo dnf install -y zsh"
check plugins-fail "the zsh settings are there" test -s "$test_folder/root/home/me/.zshrc"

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
    plant_link "$user_state_folder/firewall-$(state_stamp_at $((seconds_now + seconds_later))).log"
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
# The first folder belongs to the user of this test. A fake ls makes root the owner of the others: safe, and open to everyone.
reset_system
given_folder="$test_folder/given-state-folder"
rm -rf "$given_folder"
mkdir "$given_folder"

# Usage: root_owns_all MODE.
root_owns_all() {
    fake ls "
        case \$1 in
            -nd) echo '$1 2 0 0 0 x' ;;
            *) exec \"\$STORE/tools/ls\" \"\$@\" ;;
        esac"
}

test_case "--state-dir: root writes nothing in a folder of someone else"
run_script of-a-user firewall.sh --state-dir "$given_folder"
check of-a-user "a folder of a user: exit code 0" has_exit_code 0
check of-a-user "a folder of a user: written as that user" \
    equals "mkdir sh tee" "$(sed -n 's/^setpriv .* -- \([a-z]*\).*/\1/p' "$runs/of-a-user/calls" | sort -u | paste -sd " " -)"
root_owns_all drwxr-xr-x
run_script of-root firewall.sh --state-dir "$given_folder"
check of-root "a folder only root can change: exit code 0" has_exit_code 0
check of-root "a folder only root can change: written as root" not called_like setpriv
check of-root "a folder only root can change: UFW is called" called_like "^ufw "
root_owns_all drwxrwxrwx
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

#@ latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale ubuntu-container vscode-tunnel
last_scripts="latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale ubuntu-container vscode-tunnel"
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

#@ create-user ubuntu-container
reset_system
use_proxmox
echo "$public_key" > "$test_folder/github"
echo '{"login":"octocat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$test_folder/flag.profile"
test_case "GitHub user: the name alone never adds a login key to a container"
run_script only-account ubuntu-container.sh --defaults --user me --skip harden-ssh --github-user octocat
check only-account "exit code 0" has_exit_code 0
check only-account "the keys of the account are not read" not called_like "octocat\.keys"
check only-account "create-user.sh gets no login key" not called_like "create-user\.sh .*-keys"
check only-account "the container is made without a login key" not called_like "pct create .*--ssh-public-keys"
check only-account "Git gets the name and email of the account" \
    called_like "git\.sh --defaults --git-name The Octocat --git-email o@b\.c$"
run_script only-switch ubuntu-container.sh --defaults --user me --add-github-user-public-ssh-keys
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
check copied "3 keys in the file" equals 3 "$(grep -c . "$new_user_keys")"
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
test_case "ask: create user, one user to copy from, and no is the default"
answer_script rows create-user.sh "$source_rows|http://keys.example/k|https://keys.example/k||||" --user me
check rows "exit code 0" has_exit_code 0
check rows "it says that me has keys already" shows "User 'me' has SSH keys already"
check rows "the row names the only other user with a key" shows "\[ \] user  *Lets in whoever logs in as 'ubuntu'"
check rows "it does not ask which user" shows "Copy the SSH keys of: ubuntu. There is no other choice"
check rows "the key of that user is added" file_has "$authorized_keys" AAAAother
check rows "an error for the http address" shows "ERROR.*must start with https"
check rows "a question before the key of the address is added" shows "Add this SSH key from 'https://keys.example/k'? (y/N)"
check rows "with only Enter that key is not added" not file_has "$authorized_keys" "$(key_text web-key)"
check rows "with only Enter a user without sudo gets none" not test -e "$test_folder/root/etc/sudoers.d/90-me"

#@ shell-profile
reset_system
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
# A block made by hand, with lines that ours does not have.
reset_system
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
check new-zsh "a new .zshrc loads nvm when .bashrc does" file_has "$zshrc" "^# <--Febkosq8 node - start-->$"

reset_system
test_case "shell profile: a new user gets no node block, no copy and no zsh"
run_script new-user shell-profile.sh --defaults
check new-user "exit code 0" has_exit_code 0
check new-user "only the .bashrc block" equals 1 "$(grep -c "Febkosq8 .* - start-->$" "$bashrc")"
check new-user "only .bashrc is made" equals .bashrc "$(ls -A "$test_folder/root/home/me" | grep -v "^\.ssh$")"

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
expected_keys="$public_key

# mine
# <--Febkosq8 GitHub keys - start-->
$(plain_key github-key) github.com/some-name
# <--Febkosq8 GitHub keys - end-->"
test_case "GitHub keys: block, own lines kept, bad lines dropped, rerun the same"
run_script first create-user.sh --user new --github-user @some-name --add-github-user-public-ssh-keys
check first "exit code 0" has_exit_code 0
check first "your own lines, and a block with the 1 new key" equals "$expected_keys" "$(cat "$new_user_keys")"
check first "mode 0600" equals 0600 "$(file_mode "$new_user_keys")"
check first "it says that 2 lines are left out" shows "Left out '2' lines"
check first "the fingerprint of the key is shown" shows "$(ssh-keygen -lf "$test_folder/github-key.pub" | cut -d" " -f2)"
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
test_case "address keys: own block, own line only once, rerun the same"
# A file from a Windows editor: a byte order mark right before the first key, and carriage returns.
{
    printf '\357\273\277'
    sed $'s/$/\r/' "$test_folder/first-key.pub"
    printf '# keys\r\n'
} > "$test_folder/web"
run_script windows-file create-user.sh --user new --add-url-public-ssh-keys "$key_address"
check windows-file "a Windows file: exit code 0" has_exit_code 0
check windows-file "a Windows file: its key is added once" equals 1 "$(count_lines "$new_user_keys" "$(key_text first-key)")"

# The key in the address block is now on GitHub too, so it stands in both blocks. The address also has a new one.
both_sources="--github-user some-name --add-github-user-public-ssh-keys --add-url-public-ssh-keys $key_address"
cp "$test_folder/first-key.pub" "$test_folder/github"
cat "$test_folder/first-key.pub" "$test_folder/hostkey.pub" "$test_folder/second-key.pub" > "$test_folder/web"
expected_keys="$public_key
# <--Febkosq8 URL keys - start-->
$(plain_key first-key) $key_address
$(plain_key second-key) $key_address
# <--Febkosq8 URL keys - end-->
# <--Febkosq8 GitHub keys - start-->
$(plain_key first-key) github.com/some-name
# <--Febkosq8 GitHub keys - end-->"
run_script both create-user.sh --user new $both_sources
check both "GitHub too: exit code 0" has_exit_code 0
check both "GitHub too: each new key is in the block of its source, and your own only once" \
    equals "$expected_keys" "$(cat "$new_user_keys")"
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
echo "$public_key" > "$test_folder/github"
answer_function default-name create-user.sh '|n|' '
    ask_keys github_fetch "GitHub name or address" check_github octocat
    echo "Account: <$github>"'
check default-name "exit code 0" has_exit_code 0
check default-name "the first question has the default" shows "GitHub name or address \[octocat\]"
check default-name "its keys are offered" shows "Add this SSH key from 'github.com/octocat'?"
check default-name "after a no, an empty answer means none" shows "GitHub name or address\. Leave empty for none"
check default-name "no account is chosen" shows "^Account: <>$"

#@ create-user add-keys
make_source_keys
check_shared_key GitHub URL
check_shared_key URL GitHub
check_shared_key URL Repository
check_shared_key Repository URL

#@ create-user add-keys
make_source_keys
check_limited_rerun GitHub
check_limited_rerun URL
check_limited_rerun Repository

# An older add-keys.sh pulled lines with options into its block.
test_case "limits on your own lines are neither lifted nor cost a login: a limited line in an old block"
awk -v own_line="$own_line" '
    $0 == own_line { next }
    { print }
    /^# <-- BEGIN/ { print own_line }' "$authorized_keys" > "$test_folder/old-block"
cp "$test_folder/old-block" "$authorized_keys"
add_keys_from old-block Repository 1 2
check old-block "the limited line moves below the block" \
    equals "$own_line" "$(sed -n '/^# <-- END/,$p' "$authorized_keys" | tail -1)"
check old-block "the plain key in the block stays too" equals 2 "$(count_lines "$authorized_keys" "$(key_text key-2)")"

reset_system
test_case "limits on your own lines are neither lifted nor cost a login: copied keys"
echo "$own_line" > "$authorized_keys"
printf '%s other\n' "$(plain_key key-2)" "$(plain_key key-3)" > "$test_folder/root/home/ubuntu/.ssh/authorized_keys"
run_script copied create-user.sh --user me --add-user-public-ssh-keys ubuntu
check copied "exit code 0" has_exit_code 0
check copied "the key you have limited is left out, and the other one is added" \
    equals "$own_line
$(plain_key key-3) other" "$(cat "$authorized_keys")"
check copied "a warning about the 1 key" shows "WARN.*Left out '1' "

#@ create-user add-keys
# With a start or end line of another block missing or doubled, it is not clear which lines are your own, so all four ways to add keys
# must refuse: from GitHub, an address, another user and this repository.
make_source_keys
plain_key key-1 > "$test_folder/keys"

# Usage: write_unclear_block TITLE MARK... MARK is start or end.
write_unclear_block() {
    local title=$1 mark
    shift
    for mark in "$@"; do echo "# <--Febkosq8 $title keys - $mark-->"; done > "$authorized_keys"
    echo "$own_line" >> "$authorized_keys"
    cp "$authorized_keys" "$test_folder/keys-before"
}

for unclear_block in "GitHub start" "URL end" "URL start start end" "GitHub start end end"; do
    reset_system
    test_case "a block with only these lines is refused: $unclear_block"
    write_unclear_block $unclear_block
    run_function web-sources create-user.sh '
        keys_file=$HOME/.ssh/authorized_keys
        work_dir=$(mktemp -d)
        trap "rm -rf \"\$work_dir\"" 0
        for title in GitHub URL; do
            (keys_block "$title" "$(cat "$TEST_FOLDER/keys")" "$keys_file") || echo "$title: exit code $?"
        done'
    check web-sources "GitHub is refused" shows "^GitHub: exit code 1$"
    check web-sources "an address is refused" shows "^URL: exit code 1$"
    check web-sources "1 error for each" shows_times 2 "ERROR.*do not match up"
    check web-sources "the key file is unchanged" cmp "$test_folder/keys-before" "$authorized_keys"
    run_script repository add-keys.sh
    check repository "add-keys.sh: exit code 1" has_exit_code 1
    check repository "add-keys.sh: 1 error" shows_times 1 "ERROR.*do not match up"
    check repository "add-keys.sh: the key file is unchanged" cmp "$test_folder/keys-before" "$authorized_keys"
done

# A full run for one of these blocks, as the keys of another user are copied outside of a function.
reset_system
test_case "a block that is not clear stops create-user.sh"
write_unclear_block GitHub start
run_script other-user create-user.sh --user me --add-user-public-ssh-keys ubuntu
check other-user "exit code 1" has_exit_code 1
check other-user "1 error" shows_times 1 "ERROR.*do not match up"
check other-user "the key file is unchanged" cmp "$test_folder/keys-before" "$authorized_keys"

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
short_key_of_one="${key_of_one:0:20}\.\.\.${key_of_one:52}"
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
check arrow-keys "a comment cannot change the terminal" shows "\[ \] key2 .*  ssh-rsa AAAA.\{16\}\.\.\..\{16\} wo\[31mrk$"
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

#@ create-user ubuntu-container
# That create-user.sh allows root's own login key with a warning is in the case "private key: copied with the right modes".
reset_system
use_proxmox
make_key login-key
make_key ec-key ecdsa
mkdir -p "$test_folder/root/home/root/.ssh"
cp "$test_folder/login-key.pub" "$test_folder/root/home/root/.ssh/authorized_keys"
test_case "private key: root's own login key is allowed with a warning, the option can repeat"
run_script two-keys ubuntu-container.sh --defaults $required_options \
    --add-private-ssh-key "$test_folder/login-key" --add-private-ssh-key "$test_folder/ec-key"
check two-keys "exit code 0" has_exit_code 0
check two-keys "one warning for root's login key" \
    shows_times 1 "WARN.*$test_folder/login-key' can log in to this machine ('proxmox') as root"
check two-keys "create-user.sh gets both keys" \
    called_like "create-user\.sh .*--add-private-ssh-key [^ ]*/id_ecdsa --add-private-ssh-key [^ ]*/id_ed25519"
check two-keys "the copies are removed" called_like "rm -rf .*setup-key"
check two-keys "both paths are in the note" equals "<$test_folder/login-key>
<$test_folder/ec-key>" "$(note_options two-keys | grep -A1 -xF -e "<--add-private-ssh-key>" | grep -F "<$test_folder/")"

#@ create-user ubuntu-container
reset_system
use_proxmox
make_key first-key
make_key second-key
same_type="--add-private-ssh-key $test_folder/first-key --add-private-ssh-key $test_folder/second-key"
test_case "private key: two of one type are refused"
run_script create-user create-user.sh --user me $same_type
run_script container ubuntu-container.sh --defaults $required_options $same_type
for run_name in create-user container; do
    check "$run_name" "$run_name: exit code 1" has_exit_code 1
    check "$run_name" "$run_name: one error that names both files" \
        shows_times 1 "ERROR.*$test_folder/first-key' and '$test_folder/second-key' have the same type"
    check "$run_name" "$run_name: nothing is made" not called_like "pct create\|usermod\|useradd\|adduser"
done

#@ shell-profile node
reset_system
fake_nvm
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
check none "the Bash file has 2 blocks" equals 2 "$(grep -c "Febkosq8 .* - start-->$" "$bashrc")"
check none "the Bash file is the same" cmp "$test_folder/bashrc-before" "$bashrc"
check none "the Zsh file is the same" cmp "$test_folder/zshrc-before" "$zshrc"
