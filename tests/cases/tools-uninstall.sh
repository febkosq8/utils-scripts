#!/bin/bash
# Test cases: --uninstall of the developer tools. What the scripts made goes, and what is the user's own stays.
# See tools.sh for the other cases of these scripts.

home_folder=$test_folder/root/home/me
etc_folder=$test_folder/root/etc
# The computer that runs the tests can have these for its own Node.js.
unset NVM_DIR PNPM_HOME XDG_CONFIG_HOME

#@ docker
reset_system
fake_installed docker docker-ce containerd.io
mkdir -p "$etc_folder/apt/sources.list.d" "$test_folder/root/var/lib/docker"
touch "$etc_folder/apt/sources.list.d/docker.list" "$etc_folder/apt/sources.list.d/mine.list"
test_case "docker --uninstall"
run_script removed docker.sh --uninstall
check removed "exit code 0" has_exit_code 0
check removed "only the packages that are there go" called "apt-get -o DPkg::Lock::Timeout=120 remove -y docker-ce containerd.io"
check removed "the service stops first" called_before "systemctl disable --now docker.service" \
    "apt-get -o DPkg::Lock::Timeout=120 remove -y docker-ce containerd.io"
check removed "its package source goes, and yours stays" equals mine.list "$(ls "$etc_folder/apt/sources.list.d")"
check removed "the data stays" test -d "$test_folder/root/var/lib/docker"
check removed "a line says where the data is" shows "INFO.*volumes are still in"

test_case "docker --uninstall: a Docker that is from no package"
fake_installed docker other-package
run_script from-elsewhere docker.sh --uninstall --delete-data
check from-elsewhere "exit code 1" has_exit_code 1
check from-elsewhere "an error says that it is still here" shows "ERROR.*'Docker' is still here"
check from-elsewhere "no package goes" not called_like "^apt-get"
check from-elsewhere "its data stays too" test -d "$test_folder/root/var/lib/docker"

#@ docker
reset_system
docker_data=$test_folder/root/var/lib/docker
test_case "docker --uninstall: the data goes only when you say so"
fake_installed docker docker-ce
mkdir -p "$docker_data/volumes"
answer_script kept docker.sh '|' --uninstall
check kept "exit code 0" has_exit_code 0
check kept "the default is to keep it" shows "Keep the images, containers and volumes of Docker and its containerd?.*(Y/n): "
check kept "it is still there" test -d "$docker_data/volumes"
fake_installed docker docker-ce
answer_script deleted docker.sh 'n' --uninstall
check deleted "exit code 0" has_exit_code 0
check deleted "after a no it is gone" not test -e "$docker_data"
mkdir -p "$docker_data/volumes"
run_script with-option docker.sh --uninstall --delete-data
check with-option "exit code 0" has_exit_code 0
check with-option "with the option it is gone" not test -e "$docker_data"

test_case "docker --delete-data: a link stays, and it needs --uninstall"
mkdir -p "$test_folder/other-disk/volumes"
ln -s "$test_folder/other-disk" "$docker_data"
run_script linked docker.sh --uninstall --delete-data
check linked "exit code 0" has_exit_code 0
check linked "a warning says that it stays" shows "WARN.*stays, as it is a link"
check linked "the link and its data are there" test -d "$docker_data/volumes"
run_script without-uninstall docker.sh --delete-data
check without-uninstall "exit code 1" has_exit_code 1
check without-uninstall "an error says what it needs" shows "ERROR.*--delete-data needs --uninstall"

#@ node
reset_system
fake_nvm
sudo_line='sudo systemctl disable --now pm2-me.service'
touch "$etc_folder/systemd/system/pm2-me.service"
cat > "$home_folder/.bashrc" <<'EOF'
mine1

export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"  # This loads nvm
[ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"  # This loads nvm bash_completion
mine2
EOF
cp "$home_folder/.bashrc" "$test_folder/bashrc-by-hand"
echo mine3 > "$home_folder/.zshrc"
run_script installed node.sh --defaults --node-version 24
test_case "node --uninstall"
check installed "the block was in both files" grep -q 'node settings - start' "$home_folder/.bashrc" "$home_folder/.zshrc"
run_script removed node.sh --uninstall
check removed "exit code 0" has_exit_code 0
check removed "nvm is gone" not test -e "$home_folder/.nvm"
check removed ".bashrc has only your own lines" equals $'mine1\n\nmine2' "$(cat "$home_folder/.bashrc")"
check removed ".zshrc has only your own lines" equals mine3 "$(cat "$home_folder/.zshrc")"
check removed "the old .bashrc is saved" test -e "$(echo "$home_folder"/.bashrc.*_UTC.bak)"
check removed "PM2 does not start at boot anymore" called "$sudo_line"
run_script removed-again node.sh --uninstall
check removed-again "a second run: exit code 0" has_exit_code 0
check removed-again "a second run saves no copy" not shows " saved as "

test_case "node --uninstall: the packages of pnpm go only when you say so"
pnpm_folder=$home_folder/.local/share/pnpm
mkdir -p "$pnpm_folder/global"
answer_script kept node.sh '' --uninstall
check kept "exit code 0" has_exit_code 0
check kept "the default is to keep them" shows "Keep the packages of pnpm.*(Y/n): "
check kept "they are still there" test -d "$pnpm_folder/global"
answer_script deleted node.sh 'n' --uninstall
check deleted "after a no they are gone" not test -e "$pnpm_folder"
mkdir -p "$pnpm_folder"
run_script with-option node.sh --uninstall --delete-data
check with-option "with the option they are gone" not test -e "$pnpm_folder"
run_script without-uninstall node.sh --delete-data
check without-uninstall "the option needs --uninstall" shows "ERROR.*--delete-data needs --uninstall"

#@ vscode-tunnel
reset_system
fake id 'case "$*" in -u) echo 1000 ;; -un) echo me ;; esac'
fake uname 'case $* in -n) echo proxmox ;; -m) echo x86_64 ;; esac'
service_file=$home_folder/.config/systemd/user/code-tunnel.service
program_file=$home_folder/.local/bin/code
mkdir -p "${service_file%/*}" "${program_file%/*}"
touch "$service_file"
printf '%s\n' '#!/bin/sh' 'echo "code $*" >> "$TEST_FOLDER/calls"' > "$program_file"
chmod +x "$program_file"
mkdir -p "$home_folder/.vscode/cli" "$home_folder/.vscode/extensions"
test_case "vscode-tunnel --uninstall"
answer_script removed vscode-tunnel.sh 'n' --uninstall
check removed "exit code 0" has_exit_code 0
check removed "the tunnel stops, and then it signs out" called_before \
    "systemctl --user disable --now code-tunnel.service" "code tunnel user logout"
check removed "the service is gone" not test -e "$service_file"
check removed "the program is gone" not test -e "$program_file"
check removed "after a no its settings are gone" not test -e "$home_folder/.vscode/cli"
check removed "the files of the editor stay" test -d "$home_folder/.vscode/extensions"

test_case "vscode-tunnel --uninstall: the folder of VSCODE_CLI_DATA_DIR"
data_folder=$test_folder/tunnel-data
mkdir -p "$data_folder/servers" "$home_folder/.vscode/cli"
touch "$data_folder/code_tunnel.json" "$data_folder/my-notes.txt"
VSCODE_CLI_DATA_DIR=$data_folder run_script other-files vscode-tunnel.sh --uninstall --delete-data
check other-files "with a file of your own in it, a warning names that" shows "WARN.*stays.*'my-notes.txt'"
check other-files "and all of it stays" test -e "$data_folder/code_tunnel.json"
rm "$data_folder/my-notes.txt"
ln -s "$data_folder" "$test_folder/tunnel-link"
VSCODE_CLI_DATA_DIR=$test_folder/tunnel-link/ run_script data-link vscode-tunnel.sh --uninstall --delete-data
check data-link "a link and its folder stay" test -e "$test_folder/tunnel-link/code_tunnel.json"
VSCODE_CLI_DATA_DIR=$data_folder answer_script data-deleted vscode-tunnel.sh 'n' --uninstall
check data-deleted "the question names it" shows "Keep the settings of VS Code Tunnel in '$data_folder'"
check data-deleted "after a no it is gone" not test -e "$data_folder"
check data-deleted "the usual folder stays" test -d "$home_folder/.vscode/cli"
