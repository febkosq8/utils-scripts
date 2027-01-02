#!/bin/bash
# Test cases: developer tools. Run them with tests/run.sh --step tools, or only those of one script with tests/run.sh NAME.
#
# See the section Tests in AGENTS.md for how to write a case, and tests/lib/checks.sh for an example. A block starts with a "#@ name" line
# that names the scripts it covers. It has a shell and a fake system of its own, so it uses nothing from another block.
# What is above the first block is loaded before each of them.

home_folder=$test_folder/root/home/me
# The computer that runs the tests can have these for its own Node.js.
unset NVM_DIR PNPM_HOME XDG_CONFIG_HOME
arrow_down=$'\e[B'
arrow_up=$'\e[A'

# Usage: git_setting NAME. Prints the values of a Git setting of the user, one per line.
git_setting() {
    HOME=$home_folder git config --global --get-all "$1"
}

# Usage: count_calls RUN PATTERN. How many calls of a run match, for grep.
count_calls() {
    grep -c -e "$2" "$runs/$1/calls"
}

# Usage: count_exact_lines FILE LINE. How many lines of a file are exactly LINE.
count_exact_lines() {
    grep -cxF -e "$2" "$1"
}

# Succeeds when an import of the run is without --batch, as gpg could then ask for the password of the key.
imports_without_batch() {
    grep "^gpg .*--import" "$run_folder/calls" | grep -v -e --batch
}

# The fake nvm with global packages: good, @me/tool, pm2 and bad are the same as in the fake registry (bad fails to install), changed
# is not, gone is not there, linked is a link and other an alias. root/registry stands for the npm registry.
fake_node_packages() {
    fake_nvm
    installed=$test_folder/root/lib/node_modules
    registry=$test_folder/root/registry
    : > "$test_folder/list"
    for package in good @me/tool pm2 bad changed gone; do
        mkdir -p "$installed/$package/node_modules" "$registry/$package/package/lib"
        echo "$package" > "$registry/$package/package/package.json"
        echo code > "$registry/$package/package/lib/a b.js"
        cp -R "$registry/$package/package"/* "$installed/$package/"
        echo built > "$installed/$package/extra"
        echo "$installed/$package:$package@1.0.0" >> "$test_folder/list"
    done
    echo mine > "$installed/changed/lib/a b.js"
    rm -r "$registry/gone"
    ln -s "$installed/good" "$installed/linked"
    {
        echo "$test_folder/root/lib:lib@:$test_folder/root/lib"
        echo "$installed/npm:npm@11.0.0"
        echo "$installed/corepack:corepack@1.0.0"
        echo "$installed/linked:linked@1.0.0:$installed/good"
        echo "$installed/other:other@npm:good@1.0.0"
    } >> "$test_folder/list"
    fake_folder=$test_folder/bin-node
    fake npm '
        echo "npm $*" >> "$TEST_FOLDER/calls"
        case $1 in
            ls) cat "$TEST_FOLDER/list" ;;
            pack) tar -czf p.tgz -C "$TEST_FOLDER/root/registry/${2%@*}" package ;;
            install)
                [ "$3" != @me/tool@latest ] || echo "npm warn Run \`npm install -g --allow-scripts=helper\` to allow" >&2
                [ "$3" != bad@latest ] ;;
        esac'
    fake pnpm 'echo "pnpm $*" >> "$TEST_FOLDER/calls"; [ "$1" != ls ] || echo /x/node_modules/y'
    fake_folder=$test_folder/bin
}

#@ git
reset_system
test_case "git both addresses, no repeats"
run_script first git.sh --git-name 'A B' --git-email a@b.c --git-use-github-ssh
run_script rerun git.sh --git-name 'A B' --git-email a@b.c --git-use-github-ssh
check rerun "exit code 0" has_exit_code 0
git_setting url.git@github.com:.insteadOf > "$test_folder/address-rules"
check rerun "2 GitHub address rules in the Git settings after two runs" equals 2 "$(grep -c . "$test_folder/address-rules")"

#@ gpg git
reset_system
fake_gpg
locked_key_options=(--git-name A --git-email a@b.c --git-add-private-gpg-key "$test_folder/gpg-locked")
test_case "git: GPG key from a file, with a password"
run_script first git.sh "${locked_key_options[@]}"
check first "exit code 0" has_exit_code 0
check first "Git signs with the ID of the key" equals AAAA000000000001 "$(git_setting user.signingkey)"
check first "Git signs each commit" equals true "$(git_setting commit.gpgsign)"
check first "the output says that the key has a password" shows "The key has a password"
check first "the key is imported" called "gpg --batch --import -- $test_folder/gpg-locked"
check first "gpg can never ask" not imports_without_batch

run_script rerun git.sh "${locked_key_options[@]}"
check rerun "exit code 0 when the key is there already" has_exit_code 0
check rerun "Git still signs with the same key" equals AAAA000000000001 "$(git_setting user.signingkey)"
check rerun "Git still signs each commit" equals true "$(git_setting commit.gpgsign)"
check rerun "the output says again that the key has a password" shows "The key has a password"
check rerun "gpg can never ask in the rerun" not imports_without_batch

test_case "git: a GPG key that cannot be used is refused"
run_script public-key git.sh --git-name A --git-email a@b.c --git-add-private-gpg-key "$test_folder/gpg-public"
check public-key "a public key: exit code 1" has_exit_code 1
check public-key "an error says that it is a public key" shows "ERROR.*is a public GPG key"
check public-key "it is not imported" not called_like "^gpg --batch --import --"
check public-key "Git keeps the key it had" equals AAAA000000000001 "$(git_setting user.signingkey)"

run_script both-options git.sh --git-name A --git-email a@b.c --git-add-private-gpg-key "$test_folder/gpg-plain" \
    --git-gpg-signing-key AAAA000000000002
check both-options "both key options: exit code 1" has_exit_code 1
check both-options "an error says that they cannot be used together" shows "ERROR.*cannot be used together"
check both-options "no key is imported" not called_like "^gpg --batch --import --"
check both-options "Git keeps the key it had, not the one of the options" equals AAAA000000000001 "$(git_setting user.signingkey)"

# The pasted key is not quoted, so each word of it is an option of its own.
run_script pasted-key git.sh --git-name A --git-email a@b.c \
    --git-add-private-gpg-key -----BEGIN PGP PRIVATE KEY BLOCK----- SECRETPART
check pasted-key "a pasted key: exit code 1" has_exit_code 1
check pasted-key "an error says that it is not a file" shows "ERROR.*is not a file"
check pasted-key "it is not imported either" not called_like "^gpg --batch --import --"
check pasted-key "Git keeps the key it had after a pasted key" equals AAAA000000000001 "$(git_setting user.signingkey)"
check pasted-key "there are state files to look at" test -d "$state_folder"
check pasted-key "no run shows or logs a line of a key" not grep -r SECRETPART "$runs" "$state_folder"

# How the script stops for a wrong file is in the run with the public key. These only look at what is wrong.
cat "$test_folder/gpg-locked" "$test_folder/gpg-plain" > "$test_folder/gpg-two-keys"
echo text > "$test_folder/gpg-no-key"
run_function wrong-files git.sh '
    for file_name in gpg-two-keys gpg-no-key gpg-not-there; do
        echo "$file_name: $(check_gpg_file "$TEST_FOLDER/$file_name")"
    done'
check wrong-files "a file with two keys" shows "^gpg-two-keys: .*more than one private GPG key"
check wrong-files "a file without a key" shows "^gpg-no-key: .*no GPG key that gpg can read"
check wrong-files "a file that is not there" shows "^gpg-not-there: There is no such private GPG key"

# The lines are as the real gpg prints them: field 2 is the validity, 12 what the key can do, and 15 a # for a private part that is not
# here. Capitals in field 12 are what the whole key can do now.
run_function key-states git.sh '
    # Usage: list_key NAME VALIDITY CAPABILITIES PRIVATE_PART.
    list_key() {
        echo "sec:$2:255:22:$1:1700000000:1893456000::u:::$3:::$4::ed25519:::0:"
        echo "fpr:::::::::0123456789ABCDEF01234567$1:"
        echo "grp:::::::::G$1:"
    }
    list_subkey() {
        echo "ssb:$1:255:22:SUBKEY:1700000000:1893456000:::::s:::$2::ed25519::"
        echo "grp:::::::::GSUBKEY:"
    }
    show_problem() {
        echo "$1: $(signing_problem "$(gpg_rows)")."
    }
    list_key GOOD u scSC + | show_problem good
    list_key EXPIRED e sc + | show_problem expired
    list_key REVOKED r sc + | show_problem revoked
    list_key CERTIFY u cC + | show_problem certify
    list_key AWAY u scSC "#" | show_problem away
    { list_key OFFLINE u cSC "#"; list_subkey u +; } | show_problem subkey
    { list_key OFFLINE u cC "#"; list_subkey e +; } | show_problem expired-subkey'
check key-states "a key that can sign has no problem" shows "^good: \.$"
check key-states "an expired key" shows "^expired: GPG key 'EXPIRED' is expired, so it cannot sign"
check key-states "a revoked key" shows "^revoked: GPG key 'REVOKED' is revoked, so it cannot sign"
check key-states "a key that is not for signing" shows "^certify: GPG key 'CERTIFY' has no part that can sign now"
check key-states "a key without its private part" shows "^away: The private part of GPG key 'AWAY' that signs is not on this system"
check key-states "a subkey can sign without the private part of the main key" shows "^subkey: \.$"
check key-states "a subkey that has expired cannot" shows "^expired-subkey: GPG key 'OFFLINE' has no part that can sign now"

#@ git
# With the real gpg, in the temp folder only.
if ! type -P gpg >/dev/null; then
    test_case "git: real GPG signing was NOT tried, as gpg is not on this computer"
    check none "nothing here. On GitHub, where gpg is there, a throwaway key signs a commit" true
else
    reset_system
    for program in gpg gpg-agent gpgconf gpg-connect-agent; do
        ln -s "$(type -P "$program")" "$test_folder/bin/$program"
    done
    throwaway_keyring=$test_folder/root/keyring
    mkdir -m 700 "$throwaway_keyring"

    # Usage: make_gpg_key PASSWORD NAME. Makes a key and writes it to root/NAME.asc.
    make_gpg_key() {
        throwaway_gpg "$1" --quick-gen-key "Fake $2 <$2@example.com>" ed25519 sign never &&
            throwaway_gpg "$1" --armor --output "$test_folder/root/$2.asc" --export-secret-keys "$2@example.com"
    }
    throwaway_gpg() {
        GNUPGHOME=$throwaway_keyring gpg --batch --pinentry-mode loopback --passphrase "$1" "${@:2}"
    }
    user_gpg() {
        env -u GNUPGHOME HOME="$home_folder" gpg --batch "$@"
    }
    # Usage: signs PASSWORD. Signs a text with the key that Git signs with now, and checks the signature.
    signs() {
        echo text | user_gpg --pinentry-mode loopback --passphrase "$1" -u "$(git_setting user.signingkey)" -s | user_gpg --verify
    }
    commit_is_signed() {
        (
            export HOME="$home_folder"
            unset GNUPGHOME
            git init -q "$test_folder/root/repository" &&
                cd "$test_folder/root/repository" &&
                git commit -q --allow-empty -m text &&
                git verify-commit HEAD
        )
    }
    # Usage: logged COMMAND... The agent that gpg starts can keep the output open, so it goes to a file and not to the check.
    logged() {
        "$@" > "$test_folder/gpg-log" 2>&1 || { cat "$test_folder/gpg-log"; return 1; }
    }

    test_case "git: real GPG signing"
    check none "a throwaway key with a password is made" logged make_gpg_key not-a-secret locked
    run_script locked git.sh --git-name A --git-email a@b.c --git-add-private-gpg-key "$test_folder/root/locked.asc"
    check locked "a key with a password: exit code 0" has_exit_code 0
    check locked "the output says that it has a password" shows_times 1 "has a password"
    check locked "it signs" logged signs not-a-secret

    check none "a throwaway key without a password is made" logged make_gpg_key "" plain
    run_script plain git.sh --git-name A --git-email a@b.c --git-add-private-gpg-key "$test_folder/root/plain.asc"
    check plain "a key without a password: exit code 0" has_exit_code 0
    check plain "the output says nothing about a password" shows_times 0 "has a password"
    check plain "it signs too" logged signs ""

    GNUPGHOME=$throwaway_keyring gpg --batch --armor --export plain@example.com > "$test_folder/root/public.asc"
    run_script public git.sh --git-name A --git-email a@b.c --git-add-private-gpg-key "$test_folder/root/public.asc"
    check public "a public key: exit code 1" has_exit_code 1
    check public "the output says that it is a public key" shows "is a public GPG key"

    # With another time, gpg makes a key that ended long ago.
    make_expired_key() {
        throwaway_gpg "" --faked-system-time 1577836800 --quick-gen-key "Fake expired <expired@example.com>" ed25519 sign 1d &&
            throwaway_gpg "" --armor --output "$test_folder/root/expired.asc" --export-secret-keys expired@example.com &&
            user_gpg --import "$test_folder/root/expired.asc"
    }
    check none "a throwaway key that has expired is in the keyring" logged make_expired_key
    run_script expired git.sh --git-name A --git-email a@b.c --git-gpg-signing-key expired@example.com
    check expired "a key that has expired: exit code 1" has_exit_code 1
    check expired "the output says that it has expired" shows "is expired, so it cannot sign"

    check plain "Git makes a commit whose signature is good" logged commit_is_signed
    for keyring in "$throwaway_keyring" "$home_folder/.gnupg"; do
        GNUPGHOME=$keyring gpgconf --kill gpg-agent
    done
fi

#@ docker
reset_system
test_case "docker"
run_script with-user docker.sh --user me
check with-user "exit code 0" has_exit_code 0
check with-user "the user me joins the docker group" called "usermod -aG docker me"

#@ vscode-tunnel
# A normal user with a D-Bus session, whose tunnel does not run yet.
reset_system
fake id 'case "$*" in -u) echo 1000 ;; -un) echo me ;; esac'
fake uname 'case $* in -n) echo proxmox.example ;; -m) echo x86_64 ;; esac'
fake dpkg ':'
fake systemctl '
    echo "systemctl $*" >> "$TEST_FOLDER/calls"
    case $* in *" is-active "*) [ -f "$TEST_FOLDER/flag.tunnel-runs" ] ;; esac'
mkdir -p "$test_folder/root/run/user/1000"
touch "$test_folder/root/run/user/1000/bus"

# The program in Microsoft's archive. It writes down its calls, and is signed in after a login.
mkdir -p "$test_folder/tunnel-program"
printf '%s\n' '#!/bin/sh' \
    'echo "code $*" >> "$TEST_FOLDER/calls"' \
    'case $* in' \
    '    --version) echo "code 1.2.3" ;;' \
    '    "tunnel user show") [ -f "$TEST_FOLDER/flag.tunnel-signed-in" ] ;;' \
    '    "tunnel user login") touch "$TEST_FOLDER/flag.tunnel-signed-in" ;;' \
    'esac' > "$test_folder/tunnel-program/code"
tar -czf "$test_folder/flag.tunnel-archive" -C "$test_folder/tunnel-program" code
archive_checksum=$(sha256sum "$test_folder/flag.tunnel-archive" | cut -d ' ' -f 1)
wrong_checksum=$(printf '%064d' 0)
installed_program=$home_folder/.local/bin/code

# Usage: write_tunnel_release CHECKSUM. Microsoft's answer about the newest program.
write_tunnel_release() {
    printf '{"url":"https://vscode.example/code.tar.gz","productVersion":"1.2.3","sha256hash":"%s"}' "$1" \
        > "$test_folder/flag.tunnel-release"
}

test_case "vscode-tunnel: a wrong checksum"
write_tunnel_release "$wrong_checksum"
run_script wrong-checksum vscode-tunnel.sh
check wrong-checksum "exit code 1" has_exit_code 1
check wrong-checksum "an error about the checksum" shows "ERROR.*does not match Microsoft's SHA-256 checksum"
check wrong-checksum "nothing is installed" not test -e "$installed_program"

test_case "vscode-tunnel: sign in later"
write_tunnel_release "$archive_checksum"
answer_script later vscode-tunnel.sh '' --vscode-tunnel-sign-in-later
check later "exit code 0" has_exit_code 0
check later "the program for this processor" \
    called "https://update.code.visualstudio.com/api/update/cli-alpine-x64/stable/latest"
check later "the program is installed for the user" test -x "$installed_program"
check later "the user's services start with the computer" called "sudo loginctl enable-linger me"
check later "no sign-in" not called "code tunnel user login"
check later "no service" not called_like "code tunnel service install"
check later "the output has the command to sign in" shows "$installed_program tunnel user login"
check later "the output has the command for the service" shows "$installed_program tunnel service install --name proxmox"

test_case "vscode-tunnel: sign in now"
answer_script now vscode-tunnel.sh ''
check now "exit code 0" has_exit_code 0
check now "the service comes after the sign-in, with the host name" \
    called_before "code tunnel user login" "code tunnel service install --name proxmox"
check now "the licence is never accepted for the user" not called_like "accept-server-license-terms"
check now "the output has the address of the tunnel" shows "https://vscode.dev/tunnel/proxmox$"

test_case "vscode-tunnel: already running"
touch "$test_folder/flag.tunnel-runs"
answer_script running vscode-tunnel.sh ''
check running "exit code 0" has_exit_code 0
check running "the output says so" shows "The tunnel of 'me' already runs, so nothing was changed\.$"
check running "nothing is downloaded" not called_like "update.code.visualstudio.com"
check running "the program is not called" not called_like "^code "

#@ node
reset_system
fake_node_packages
echo mine > "$home_folder/.bashrc"
: > "$home_folder/.zshrc"
mkdir -p "$test_folder/lib/node_modules/pnpm"
printf 'native\0program\n' > "$test_folder/lib/node_modules/pnpm/pnpm"
test_case "node: newest npm, pnpm and PM2, in order"
run_script with-extras node.sh --defaults --node-version 24 --pnpm --pm2
check with-extras "exit code 0" has_exit_code 0
check with-extras "Node.js, npm, pnpm, PM2 and then the other packages are installed in that order" \
    equals "nvm install 24
nvm install-latest-npm
npm install -g --allow-scripts=pnpm pnpm@latest
npm install -g pm2@latest
npm install -g good@latest
npm install -g @me/tool@latest
npm install -g bad@latest" "$(grep -E "^(nvm|npm) install" "$runs/with-extras/calls")"
check with-extras "each has a line for its version, except the one that fails" \
    equals "Node.js
npm
pnpm
pm2
good
@me/tool" "$(sed -n "s/.*\[SUCCESS\].* \(.*\) is now version 'v24\.0\.0'\.$/\1/p" "$runs/with-extras/output" | tr -d "'")"
check with-extras "no warning about npm" not shows "Could not update npm"
check with-extras "no warning about pnpm, as its native program is there" not shows "runs through Node\.js"
check with-extras "a blocked install script gives one warning" shows_times 1 "WARN.*npm blocked an install script"
check with-extras "it has the command to finish that package" \
    shows "'@me/tool' may not work.*: npm install -g --allow-scripts='helper' '@me/tool@latest'$"
check with-extras "libatomic is not installed" not called_like libatomic
cp "$home_folder/.bashrc" "$test_folder/bashrc-after-first"

test_case "node: global packages come along, also when npm cannot be updated"
: > "$test_folder/flag.npm-fails"
run_script npm-fails node.sh --defaults --node-version 24
check npm-fails "exit code 0" has_exit_code 0
check npm-fails "an npm that cannot be updated only gives a warning" shows "WARN.*Could not update npm"
check npm-fails "8 packages are checked" shows "Checking '8' global packages with npm"
check npm-fails "only the 4 that match the registry are installed, in their newest versions" \
    equals "npm install -g good@latest
npm install -g @me/tool@latest
npm install -g pm2@latest
npm install -g bad@latest" "$(grep "^npm install" "$runs/npm-fails/calls")"
check npm-fails "one that fails gives a warning" shows "WARN.*Could not install 'bad'"
check npm-fails "the other 4 are named in a warning" \
    shows "WARN.*do not match the npm registry: 'changed', 'gone', 'linked', 'other'\. Add them again yourself"
check npm-fails "a link and an alias are not looked up in the registry" not called_like "^npm pack linked\|^npm pack other"
check npm-fails "pnpm updates its own packages" called "pnpm update --global --latest"
check npm-fails "PM2 is set to start at boot again, once" equals 1 "$(count_calls npm-fails "^sudo .*/pm2 startup")"
check npm-fails "the PM2 steps are shown" shows "pm2 kill$"

test_case "node block, twice"
check npm-fails "a second run changes nothing in .bashrc" cmp "$test_folder/bashrc-after-first" "$home_folder/.bashrc"
check npm-fails "the block is in .bashrc once" has_marks "$home_folder/.bashrc" "node settings"
check npm-fails "the block is in .zshrc once" has_marks "$home_folder/.zshrc" "node settings"
check npm-fails "your own line stays" file_has "$home_folder/.bashrc" "^mine$"

#@ node
reset_system
fake_node_packages
test_case "node: global packages can stay behind"
# The other answers: no pnpm, no update of PM2, and it is not uninstalled.
answer_script answer-no node.sh 'n|||' --node-version 24
check answer-no "the answer no: exit code 0" has_exit_code 0
check answer-no "the table has a header" shows "^  Package  *Version now"
check answer-no "the table has a row for a package" shows "^  @me/tool  *1\.0\.0"
check answer-no "the question has the count" shows "Bring your '4' global packages along, in their newest versions? (Y/n): "
check answer-no "npm installs nothing" not called_like "npm install"
check answer-no "pnpm is not called" not called_like pnpm
check answer-no "PM2 stays by default" shows "Uninstall PM2?.*(y/N): "
check answer-no "nothing is uninstalled" not called_like "npm uninstall"

test_case "ask: node, going back changes an answer"
answer_script back node.sh 'n|y|$|n||' --node-version 24
check back "exit code 0" has_exit_code 0
check back "pnpm is not called" not called_like pnpm

run_script skip-option node.sh --defaults --node-skip-global-packages --pm2
check skip-option "the option to skip them: exit code 0" has_exit_code 0
check skip-option "npm is not asked for a list or a package" not called_like "npm ls\|npm pack"
check skip-option "only PM2 is installed, once" equals 1 "$(count_calls skip-option "npm install")"

#@ node
reset_system
fake_node_packages
mkdir -p "$home_folder/.nvm/alias"
echo 22 > "$home_folder/.nvm/alias/default"
test_case "ask: node, a rerun and answers that are known"
answer_script rerun node.sh '|||'
check rerun "exit code 0" has_exit_code 0
check rerun "Enter keeps the Node.js version of the earlier run" called "nvm install 22"
check rerun "PM2 comes along by default" shows "Update PM2 too?.*(Y/n): "
check rerun "PM2 is installed once" equals 1 "$(count_calls rerun "npm install -g pm2@latest")"

#@ node
reset_system
fake_node_packages
echo "$installed/pnpm:pnpm@1.0.0" >> "$test_folder/list"
fake id 'case "$*" in -u) echo 1000 ;; -un) echo me ;; esac'
pm2_service_file=$test_folder/root/etc/systemd/system/pm2-me.service
touch "$pm2_service_file"
test_case "ask: node, pnpm and PM2 are uninstalled after a yes"
# The answers: the packages come along, but not pnpm and PM2, and both go.
answer_script removed node.sh '|n|y|n|y' --node-version 24
check removed "exit code 0" has_exit_code 0
check removed "pnpm goes" called "npm uninstall -g pnpm"
check removed "PM2 goes" called "npm uninstall -g pm2"
check removed "PM2 does not start at boot anymore" called "sudo systemctl disable --now pm2-me.service"
check removed "they do not come back" not called_like "npm install.*pnpm\|npm install.*pm2\|pm2 startup"
check removed "another package still comes along" called "npm install -g good@latest"

#@ node
reset_system
fake_node_packages
echo "$installed/pnpm:pnpm@1.0.0" > "$test_folder/list"
mkdir -p "$test_folder/lib/node_modules/pnpm"
echo 'exec node pnpm.mjs' > "$test_folder/lib/node_modules/pnpm/pnpm"
test_case "node: pnpm comes along, but still runs through Node.js"
run_script through-node node.sh --defaults
check through-node "exit code 0" has_exit_code 0
check through-node "pnpm is not compared with the registry" not called_like "^npm pack"
check through-node "only pnpm is installed, once, and only its script is allowed" \
    equals "npm install -g --allow-scripts=pnpm pnpm@latest" "$(grep "^npm install" "$runs/through-node/calls")"
check through-node "a warning has the command to finish it" \
    shows "WARN.*still runs through Node\.js.*: npm install -g --allow-scripts=pnpm pnpm@latest$"

#@ node
# As on a new Debian: Node.js only starts once libatomic is there. The script runs as a normal user.
reset_system
fake_nvm
fake id 'case "$*" in -u) echo 1000 ;; -un) echo me ;; esac'
fake_folder=$test_folder/bin-node
fake node '
    if [ -f "$TEST_FOLDER/flag.node-broken" ]; then echo "node: broken" >&2; exit 1; fi
    if grep -q "install -y libatomic1$" "$TEST_FOLDER/calls"; then echo v26.15.1; exit; fi
    echo "node: error while loading shared libraries: libatomic.so.1: cannot open shared object file" >&2
    exit 127'
fake_folder=$test_folder/bin
test_case "node: libatomic is installed when Node.js cannot start without it"
run_script without-libatomic node.sh --defaults --node-version 26 --pnpm
check without-libatomic "exit code 0" has_exit_code 0
check without-libatomic "it is installed with sudo" called_like "^sudo .*apt-get .*install -y libatomic1$"
check without-libatomic "the version is known" shows "SUCCESS.*Node\.js is now version 'v26\.15\.1'"
check without-libatomic "pnpm is installed after it" called "npm install -g --allow-scripts=pnpm pnpm@latest"

fake sudo 'exit 1'
run_script no-sudo node.sh --defaults --node-version 26
check no-sudo "without sudo: exit code 1" has_exit_code 1
check no-sudo "an error has the command" shows "ERROR.*Run this as root, .*: apt-get install libatomic1$"
check no-sudo "no line has an empty version" not shows "is now version"

touch "$test_folder/flag.node-broken"
run_script broken node.sh --defaults --node-version 26
check broken "another fault: exit code 1" has_exit_code 1
check broken "an error has the reason" shows "ERROR.*does not start: 'node: broken'$"
check broken "npm is not updated" not called_like "install-latest-npm"

#@ git
reset_system
test_case "ERROR on stderr, the rest on stdout"
report_run git.sh --git-name A
PATH="$command_path" HOME="$home_folder" dash "$test_folder/scripts/git.sh" --git-name A \
    > "$test_folder/normal-output" 2> "$test_folder/error-output" < /dev/null
check none "the ERROR line is on the error output" file_has "$test_folder/error-output" "\[ERROR\] \[git\] Give your email"
check none "no ERROR line is on the normal output" not file_has "$test_folder/normal-output" "\[ERROR\]"
check none "the INFO lines are on the normal output" file_has "$test_folder/normal-output" "\[INFO\] \[core\] State file"
check none "no INFO line is on the error output" not file_has "$test_folder/error-output" "\[INFO\]"

#@ git
# Without a full run, and with a clock of its own: each call of state_stamp is one second later. So the names are the same each time,
# and no run has to wait for real seconds.
reset_system
mkdir "$test_folder/state-files"
state_with_clock='
    load_lines= shared_files=
    state_stamp() {
        echo tick >> "$clock_file"
        echo "25-Dec-2026_12-00-0$(grep -c . "$clock_file")_UTC"
    }'
test_case "state: three at once get 3 files, 1 footer each, all 0600"
run_function at-once git.sh "$state_with_clock"'
    for number in 1 2 3; do
        (
            clock_file=$TEST_FOLDER/state-files/clock-$number
            state_start --state-dir "$TEST_FOLDER/state-files"
            exit 0
        ) &
    done
    wait'
check at-once "3 state files, with the first 3 names" \
    equals "25-Dec-2026_12-00-01_UTC-git.log
25-Dec-2026_12-00-02_UTC-git.log
25-Dec-2026_12-00-03_UTC-git.log" "$(ls "$test_folder/state-files" | grep "\.log$")"
for state_file in "$test_folder/state-files"/*-git.log; do
    check at-once "1 exit code line in ${state_file##*/}" equals 1 "$(grep -c "^Exit code: " "$state_file")"
    check at-once "mode 0600 for ${state_file##*/}" equals 0600 "$(file_mode "$state_file")"
done

test_case "state: a name that is taken by a link is left alone, and the next one is used"
mkdir "$test_folder/state-files-with-link"
echo keep > "$test_folder/victim"
plant_link "$test_folder/state-files-with-link/25-Dec-2026_12-00-01_UTC-git.log"
run_function name-taken git.sh "$state_with_clock"'
    clock_file=$TEST_FOLDER/state-files-with-link/clock
    state_start --state-dir "$TEST_FOLDER/state-files-with-link"'
free_name=$test_folder/state-files-with-link/25-Dec-2026_12-00-02_UTC-git.log
check name-taken "exit code 0" has_exit_code 0
check name-taken "the file behind the link is unchanged" equals keep "$(cat "$test_folder/victim")"
check name-taken "the next name is used" test -f "$free_name"
check name-taken "it is a real file and no link" not test -L "$free_name"

#@ git
reset_system
fake id 'case "$*" in -u) echo 1000 ;; -un) echo me ;; esac'
printf '{"login":"octocat","id":583231,"name":"The Octocat","email":null}' > "$test_folder/flag.profile"
test_case "git: name and email from the GitHub user"
run_script web-address git.sh --defaults --github-user https://github.com/octocat
check web-address "exit code 0" has_exit_code 0
check web-address "Git gets the public name" equals "The Octocat" "$(git_setting user.name)"
check web-address "Git gets the noreply address" equals 583231+octocat@users.noreply.github.com "$(git_setting user.email)"
user_state_folder=$test_folder/xdg/febkosq8-utils-scripts
count_after_first=$(count_state_files "$user_state_folder" git)

run_script with-name git.sh --defaults --github-user octocat --git-name 'Given Name'
check with-name "with a name: exit code 0" has_exit_code 0
check with-name "a given name wins" equals "Given Name" "$(git_setting user.name)"

rm "$test_folder/flag.profile"
run_script not-read git.sh --defaults --github-user octocat
check not-read "GitHub cannot be read: exit code 1" has_exit_code 1
check not-read "an error that names the user" shows "ERROR.*'octocat' was not read"
check not-read "the old name stays" equals "Given Name" "$(git_setting user.name)"

test_case "state: user run goes to XDG_STATE_HOME"
check web-address "exit code 0 for a normal user" has_exit_code 0
check web-address "1 state file in the state folder of the user" equals 1 "$count_after_first"
check web-address "the folder has mode 0700" equals 0700 "$(file_mode "$user_state_folder")"
check web-address "none in the folder of root" not test -e "$state_folder"

#@ git
reset_system
printf '{"login":"octocat","id":583231,"name":"The Octocat","email":"octocat@example.com"}' > "$test_folder/flag.profile"
test_case "ask: git, a rerun and answers that are known"
answer_script with-user git.sh '|y' --github-user octocat
check with-user "exit code 0" has_exit_code 0
check with-user "the profile is told" shows "INFO.* GitHub profile to import: 'octocat', from --github-user\. Not asked\."
check with-user "the name is told" shows "INFO.* Name for your commits: 'The Octocat', from --github-user\. Not asked\."
check with-user "the email is told" shows "INFO.* Email for your commits: 'octocat@example.com', from --github-user\. Not asked\."
check with-user "the name and the email are not asked" not shows "==> .*for your commits"

answer_script rerun git.sh '|||'
check rerun "the rerun: exit code 0" has_exit_code 0
check rerun "the name of the first run is the default" shows "for your commits \[The Octocat\]: "
check rerun "SSH for GitHub stays by default" shows "Keep using SSH for every GitHub address?.*(Y/n): "

test_case "git: a no stops SSH for GitHub addresses"
HOME=$home_folder git config --global --add url.git@github.com:.insteadOf gh:
answer_script no-ssh git.sh '|||n'
check no-ssh "exit code 0" has_exit_code 0
check no-ssh "only your own short form stays" equals gh: \
    "$(HOME=$home_folder git config --global --get-all url.git@github.com:.insteadOf)"

#@ docker
reset_system
fake getent '
    case "$*" in
        "group docker") echo docker:x:9:root,me,ubuntu ;;
        passwd) for user in root me ubuntu; do echo "$user:x:1000:1000::/home/$user:/bin/sh"; done ;;
        *) echo "$2:x:1:1::$TEST_FOLDER/root/home/$2:/bin/sh" ;;
    esac'
fake gpasswd 'echo "gpasswd $*" >> "$TEST_FOLDER/calls"'
test_case "ask: docker, a user who has it already"
answer_script kept docker.sh ''
check kept "Enter: exit code 0" has_exit_code 0
check kept "Enter changes nobody" not called_like "usermod\|gpasswd"
# The second row is me. Space takes the tick away.
answer_script not-sure docker.sh "$arrow_down |"
check not-sure "it asks first" shows "User 'me' can run Docker without sudo now. Take that away?.*(y/N): "
check not-sure "Enter takes it from nobody" not called_like gpasswd
answer_script removed docker.sh "$arrow_down |y"
check removed "after a yes: exit code 0" has_exit_code 0
check removed "after a yes, only this user leaves the group" equals "gpasswd -d me docker" "$(grep gpasswd "$runs/removed/calls")"
run_script defaults docker.sh --defaults
check defaults "--defaults changes nobody" not called_like "usermod\|gpasswd"

#@ git gpg
# The answers: no GitHub profile, the key from a file, a public key, a private key, the name, another email, two emails of which the
# first is wrong, and yes to SSH.
reset_system
fake_gpg
test_case "ask: git"
git_answers="|$arrow_down|$test_folder/gpg-public|$test_folder/gpg-plain|A B|$arrow_down|not-an-email|a@b.c|y"
answer_script typed git.sh "$git_answers" --no-state-file
check typed "exit code 0" has_exit_code 0
check typed "the Git name is as typed" equals "A B" "$(git_setting user.name)"
check typed "a public GPG key is asked again" shows "is a public GPG key"

test_case "git: GPG key from a file, without a password"
check typed "Git signs with the ID of the key" equals AAAA000000000002 "$(git_setting user.signingkey)"
check typed "the output has the name and the end time of the key" \
    shows "of 'Plain User <plain@example.com>' is in your keyring.*'01-Jan-2030 00:00:00 UTC'"
check typed "the output says nothing about a password" not shows "has a password"
check typed "gpg can never ask" not imports_without_batch
check typed "no line of the key is shown" not shows SECRETPART

# The answers: the key, the name, the email and SSH for GitHub, which is on already.
test_case "ask: git, when Git signs already"
answer_script kept git.sh "|||" --no-state-file
check kept "exit code 0" has_exit_code 0
check kept "Enter keeps the key" equals AAAA000000000002 "$(git_setting user.signingkey)"
check kept "Enter keeps signing on" equals true "$(git_setting commit.gpgsign)"
answer_script back git.sh '|C D|$|E F||' --no-state-file
check back "going back: exit code 0" has_exit_code 0
check back "going back: the new name counts" equals "E F" "$(git_setting user.name)"
HOME=$home_folder git config --global user.signingkey gone@example.com
run_script defaults git.sh --defaults --no-state-file
check defaults "a key that is gone, without questions: exit code 0" has_exit_code 0
check defaults "a warning says that it cannot sign" shows "WARN.*that cannot work. Signing key 'gone@example.com' is not on this system"
check defaults "the key stays, as no option or answer changes it" equals gone@example.com "$(git_setting user.signingkey)"
check defaults "signing stays on" equals true "$(git_setting commit.gpgsign)"
HOME=$home_folder git config --global user.signingkey AAAA000000000002
# The second answer is for the key, which stays by default.
answer_script stopped git.sh "$arrow_up||||" --no-state-file
check stopped "<none>: exit code 0" has_exit_code 0
check stopped "<none> turns signing off" equals false "$(git_setting commit.gpgsign)"
check stopped "the output says so" shows "Git no longer signs your commits"
check stopped "it asks if the key must go" shows "Also delete GPG key 'AAAA000000000002' of 'Plain User.*(y/N): "
check stopped "Enter keeps the key" not called_like "--delete-secret"

test_case "ask: git, the GitHub user in the Git settings is the default"
HOME=$home_folder git config --global --unset user.name
HOME=$home_folder git config --global github.user octocat
answer_script github-user git.sh "n|||A B||" --no-state-file
check github-user "exit code 0" has_exit_code 0
check github-user "the output has the GitHub user" shows "Found GitHub user 'octocat' in your Git settings"
check github-user "the import is the default" shows "Import from your GitHub profile? (Y/n)"
HOME=$home_folder git config --global --unset github.user
HOME=$home_folder git config --global --unset user.name
cp "$test_folder/hostkey" "$home_folder/.ssh/id_ed25519"
fake timeout 'shift; exec "$@"'
fake ssh 'echo "Hi octocat! No shell access." >&2; exit 1'
answer_script from-ssh-key git.sh "n|||A B||" --no-state-file
check from-ssh-key "without it, the account of an SSH key: exit code 0" has_exit_code 0
check from-ssh-key "without it, the account of an SSH key is the default" shows "Found GitHub user 'octocat', as GitHub knows an SSH key"

# The answers: the key, the name, the email and SSH for GitHub.
test_case "ask: git, when Git signs with an SSH key already"
signing_key_file=$home_folder/signing.pub
HOME=$home_folder git config --global gpg.format ssh
HOME=$home_folder git config --global user.signingkey "$signing_key_file"
HOME=$home_folder git config --global commit.gpgsign true
answer_script ssh-kept git.sh "|||" --no-state-file
check ssh-kept "exit code 0" has_exit_code 0
check ssh-kept "Keep is the default" shows "Keep (default)  *The 'ssh' key that Git signs with now"
check ssh-kept "Enter keeps the format" equals ssh "$(git_setting gpg.format)"
check ssh-kept "Enter keeps the key" equals "$signing_key_file" "$(git_setting user.signingkey)"
check ssh-kept "Enter keeps signing on" equals true "$(git_setting commit.gpgsign)"

test_case "git: a GPG key that is not used anymore is deleted after a yes"
HOME=$home_folder git config --global gpg.format openpgp
HOME=$home_folder git config --global user.signingkey plain@example.com
answer_script deleted git.sh "$arrow_up|y|||" --no-state-file
check deleted "exit code 0" has_exit_code 0
check deleted "the key goes, by its fingerprint" \
    called "gpg --batch --yes --delete-secret-and-public-key FFFFFFFFFFFFFFFFFFFFFFFFAAAA000000000002"
check deleted "Git does not name it anymore" equals "" "$(git_setting user.signingkey)"
check deleted "signing is off" equals false "$(git_setting commit.gpgsign)"

test_case "git: --git-delete-gpg-key"
run_script imported git.sh --defaults --no-state-file --git-add-private-gpg-key "$test_folder/gpg-plain"
run_script also-signs git.sh --defaults --no-state-file --git-delete-gpg-key AAAA000000000002 --git-gpg-signing-key AAAA000000000002
check also-signs "not the key that signs too" shows "ERROR.*is the one to delete and the one that signs"
run_script with-option git.sh --defaults --no-state-file --git-delete-gpg-key AAAA000000000002
check with-option "exit code 0" has_exit_code 0
check with-option "the key goes" called_like "--delete-secret-and-public-key"
check with-option "signing is off" equals false "$(git_setting commit.gpgsign)"
run_script gone git.sh --defaults --no-state-file --git-delete-gpg-key AAAA000000000002
check gone "an error when it is not there" shows "ERROR.*There is no private GPG key 'AAAA000000000002'"

test_case "--no-state-file with questions"
check typed "no state folder of root" not test -e "$state_folder"
check typed "no state folder of the user" not test -e "$test_folder/xdg"

#@ docker
reset_system
test_case "ask: docker, users from a list"
answer_script enter docker.sh ''
check enter "Enter: exit code 0" has_exit_code 0
check enter "nobody gets into the docker group" not called_like usermod

answer_script arrows docker.sh "$arrow_down "
check arrows "an arrow down and Space: exit code 0" has_exit_code 0
check arrows "they tick the second entry" called "usermod -aG docker me"
check arrows "the terminal has its old settings" shows "^TTY SAME"

TERM=dumb answer_script number docker.sh '9|2|'
check number "a simple terminal: exit code 0" has_exit_code 0
check number "9 is an error" shows "ERROR.*9"
check number "2 ticks the second entry" called "usermod -aG docker me"

test_case "ask: one entry from a list, and from a table"

# A table has a header, and rows with a text of their own. No full run is needed for it. choose_rows alone is a list that is wide
# enough, or not, for the mark of the default.
ask_tables='
    choose Disk b "$(printf "a\tone   1 GB\nb\ttwo   22 GB\nother\tAnother disk")" "NAME  SIZE"
    echo "got $answer"
    tick_at=0 tick_width=23 tick_side=6 tick_max=0 choose_default=2
    choose_rows
    tick_width=9999 list_head=
    choose_rows
    for round in 1 2; do
        tick Disks "" "$(printf "a  1 GB\nb  22 GB")" check_anything "NAME  SIZE"
        echo "ticked $round: $answer"
    done'
answer_function table shared/questions.sh $'\e[A|A|a\e[BC ' "$ask_tables"
check table "an arrow up and Enter choose the first row" shows "^got a$"
check table "A ticks all rows" shows "ticked 1: a b$"
check table "C clears them, and the cursor stays on the second row, which Space ticks" shows "ticked 2: b$"
check table "the help below a list to choose from" shows "^\[Up/Down\] Move   \[Enter\] Accept$"
check table "the help below a list to tick, first line" shows "^\[Up/Down\] Move   \[Space\] Select   \[Enter\] Accept$"
check table "the help below a list to tick, second line" shows "^\[A\] Select all   \[C\] Clear all selection$"
check table "the header and the rows are lined up, with the mark of the default behind the first column" \
    equals "    NAME           SIZE
    one            1 GB
  > two (default)  22 GB
    Another disk
[Up/Down] Move   [Enter] Accept" "$(grep -A4 "^    NAME           SIZE$" "$runs/table/output" | head -5)"
check table "after a key, all 5 lines are drawn again" shows "$escape\[5A$escape\[5M    NAME           SIZE$"

TERM=dumb answer_function numbered-table shared/questions.sh '|all||all|none|2|' "$ask_tables"
check numbered-table "the header and the default in a list with numbers" \
    equals "     NAME           SIZE
  1) one            1 GB
  2) two (default)  22 GB" "$(grep -A2 "^     NAME           SIZE$" "$runs/numbered-table/output" | head -3)"
check numbered-table "Enter takes the default. Its mark goes on the next line to fit, and behind the row without a header" \
    equals "got b
     NAME       SIZE
  1) one        1 GB
  2) two        22 GB
     (default)
  3) Another disk
  1) one   1 GB
  2) two   22 GB (default)
  3) Another disk" "$(grep -A8 "^got b$" "$runs/numbered-table/output")"
check numbered-table "the word all ticks all rows" shows "ticked 1: a b$"
check numbered-table "the word none clears them, and a number ticks one" shows "ticked 2: b$"
