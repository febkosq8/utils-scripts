#!/bin/bash
# Test cases: developer tools on a machine that has them already, also when they were set up by hand. What is there now stays.
# See tools.sh for the other cases of these scripts.

home_folder=$test_folder/root/home/me
# The computer that runs the tests can have these for its own Node.js.
unset NVM_DIR PNPM_HOME XDG_CONFIG_HOME

# Usage: git_setting NAME. Prints the values of a Git setting of the user, one per line.
git_setting() {
    HOME=$home_folder git config --global --get-all "$1"
}

# Usage: set_git NAME VALUE. Sets it the way the user would by hand.
set_git() {
    HOME=$home_folder git config --global --add "$1" "$2"
}

#@ node
reset_system
fake_nvm
mkdir -p "$home_folder/.nvm/alias"
echo 22 > "$home_folder/.nvm/alias/default"
test_case "node: --defaults keeps the default version"
run_script number node.sh --defaults
check number "exit code 0" has_exit_code 0
check number "the version of now is installed" called "nvm install 22"
check number "the newest long-term version is not" not called_like "nvm install lts"
run_script given node.sh --defaults --node-version 24
check given "an option wins" called "nvm install 24"

# nvm also takes a name of its own as the default.
echo stable > "$home_folder/.nvm/alias/default"
cat >> "$home_folder/.nvm/nvm.sh" <<'EOF'
eval "fake_$(declare -f nvm)"
nvm() { if [ "$*" = "version default" ]; then echo v23.1.0; else fake_nvm "$@"; fi; }
EOF
run_script name node.sh --defaults
check name "a default with a name: exit code 0" has_exit_code 0
check name "the version behind the name stays" called "nvm install v23.1.0"
check name "a warning says so" shows "WARN.*has the name 'stable'.*uses 'v23\.1\.0' as the default"

#@ node
reset_system
fake_nvm
mv "$home_folder/.nvm" "$test_folder/nvm-elsewhere"
fake node 'echo v18.1.0'
test_case "node: Node.js from another source"
answer_script enter node.sh ''
check enter "a warning names it" shows "WARN.*version 'v18\.1\.0' in '$test_folder/bin/node'"
check enter "Enter installs no second one" not called_like "^nvm\|^npm"
check enter "the last line says that the user stopped it" shows "WARN.*You stopped this"
NVM_DIR=$test_folder/nvm-elsewhere answer_script other-folder node.sh ''
check other-folder "an nvm in another folder is named" shows "WARN.*nvm in '$test_folder/nvm-elsewhere'"

mv "$test_folder/nvm-elsewhere" "$home_folder/.nvm"
run_script next-to-nvm node.sh --defaults
check next-to-nvm "next to our own nvm: exit code 0" has_exit_code 0
check next-to-nvm "it gets a warning too" shows "WARN.*There is also a Node\.js.*'v18\.1\.0'"

#@ node
reset_system
fake_nvm
pnpm_program=$home_folder/.local/share/pnpm/pnpm
mkdir -p "${pnpm_program%/*}"
echo own > "$pnpm_program"
test_case "node: pnpm from its own installer"
# The answers: the version, no PM2, and it is not uninstalled. Nothing asks about pnpm.
answer_script own-pnpm node.sh '||'
check own-pnpm "exit code 0" has_exit_code 0
check own-pnpm "it is named" shows "INFO.*its own installer is here: '$pnpm_program'"
check own-pnpm "npm installs no second one" not called_like "npm install.*pnpm"
check own-pnpm "it is unchanged" equals own "$(cat "$pnpm_program")"

#@ git
reset_system
set_git pull.rebase true
set_git url.git@github.com:.insteadOf gh:
test_case "git: settings made by hand stay"
run_script by-hand git.sh --git-name A --git-email a@b.c --git-use-github-ssh
check by-hand "exit code 0" has_exit_code 0
check by-hand "pull still rebases" equals true "$(git_setting pull.rebase)"
check by-hand "the short form stays, and the two web addresses are added" \
    equals "gh:
https://github.com/
http://github.com/" "$(git_setting url.git@github.com:.insteadOf)"

reset_system
test_case "git: a new machine gets the usual settings"
run_script new git.sh --git-name A --git-email a@b.c
check new "pull merges" equals false "$(git_setting pull.rebase)"

#@ git gpg
reset_system
fake_gpg
set_git user.name A
set_git user.email a@b.c
set_git commit.gpgsign true
set_git user.signingkey gone@example.com
set_git gpg.program /opt/own-gpg
test_case "git: a key that cannot sign is kept with Enter"
answer_script broken-key git.sh '|||'
check broken-key "exit code 0" has_exit_code 0
check broken-key "a warning says that it cannot sign" shows "WARN.*that cannot work"
check broken-key "Keep is the default" shows "Keep (default)  *The key that Git signs with now: 'gone@example\.com'"
check broken-key "the key stays" equals gone@example.com "$(git_setting user.signingkey)"
check broken-key "signing stays on" equals true "$(git_setting commit.gpgsign)"

run_script new-key git.sh --defaults --git-add-private-gpg-key "$test_folder/gpg-plain"
check new-key "a new key: exit code 0" has_exit_code 0
check new-key "the new key signs" equals AAAA000000000002 "$(git_setting user.signingkey)"
check new-key "the program that signs stays" equals /opt/own-gpg "$(git_setting gpg.program)"

#@ vscode-tunnel
reset_system
fake id 'case "$*" in -u) echo 1000 ;; -un) echo me ;; esac'
fake systemctl 'exit 1'
name_file=$home_folder/.vscode/cli/code_tunnel.json
mkdir -p "${name_file%/*}"
# The script stops at the download, as there is no answer for it here. The name is known before that.
test_case "vscode-tunnel: a stopped tunnel keeps its name"
printf '{"name":"old-name","id":"abc","cluster":"euw"}' > "$name_file"
run_script stopped-tunnel vscode-tunnel.sh --verbose
check stopped-tunnel "the name of now is used" shows "Name of the tunnel: 'old-name', from the tunnel of now"
printf '{"name":"bad name; $(x)","id":"abc","cluster":"euw"}' > "$name_file"
run_script bad-name vscode-tunnel.sh --verbose
check bad-name "a name that cannot be right is not used" shows "Name of the tunnel: 'proxmox', from the host name"

#@ vscode-tunnel
reset_system
test_case "on_terminal: the terminal for the command, and its exit code"
answer_function on-terminal shared/common.sh '' '
    on_terminal sh -c "[ -t 0 ] && [ -t 1 ] && [ -t 2 ] && echo has-terminal; exit 5" </dev/null >"$TEST_FOLDER/copy" 2>&1 ||
        echo "exit code $?"'
check on-terminal "the command has the terminal" shows "^has-terminal"
check on-terminal "its exit code comes back" shows "^exit code 5"
check none "what it prints is not in the copy of the output" not file_has "$test_folder/copy" has-terminal
