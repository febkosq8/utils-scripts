#!/bin/bash
# The fake system commands. tests/lib/run.py loads this file first, then helpers.sh and checks.sh.
#
# A script under test reaches only the fakes and the few real programs in $real_tools, so nothing touches the real system.
# The longer fakes are files in tests/fakes, and the short ones are lines in build_store. A fake reads its flags, and writes what it
# was called with, in $TEST_FOLDER. That is the folder of the part that runs it, so one copy of a fake works for every part.
#
# STORE, SETUP_FOLDER (scripts/setup) and TESTS_FOLDER come from run.py.

: "${STORE:?STORE is not set: run the tests with tests/run.sh}"

# Tools sit in different places and take different flags on macOS and Linux, so look them up once.
case $(uname -s) in Darwin) is_bsd=1 ;; *) is_bsd=0 ;; esac
real_sed=$(command -v sed)
real_install=$(command -v install)
real_sleep=$(command -v sleep)
real_python=$(command -v python3)
real_sshd=
for sshd_path in /usr/sbin/sshd /usr/libexec/sshd /usr/bin/sshd "$(command -v sshd)"; do
    [ -x "$sshd_path" ] && { real_sshd=$sshd_path; break; }
done
[ -n "$real_sshd" ] || { echo "FAIL: no sshd found (install openssh-server)"; exit 1; }

# The only real commands a script under test can reach, linked by name into $STORE/tools. Never put /usr/bin on $command_path: a
# case that removes a fake, such as apt-get, would run the real one on Linux.
real_tools='awk basename bash cat chmod cmp cp cut dash date dd dirname env find git grep gzip head ln ls mkdir mkfifo mktemp mv
    od paste readlink rm sed sh sha256sum sleep sort ssh-keygen stty tail tar tee touch tr true uname wc zsh'

# Usage: fake NAME 'COMMANDS'. Makes a fake command in $fake_folder.
# macOS scans each NEW program file on its first run, a tenth of a second each and one at a time for the whole computer. So all
# fakes are links to one program, $STORE/fake, which reads the commands of the fake from NAME.fake next to it. Links share the file,
# so this unlinks before it writes.
fake() {
    rm -f "$fake_folder/$1" "$fake_folder/$1.fake"
    printf '%s\n' "$2" > "$fake_folder/$1.fake"
    ln "$STORE/fake" "$fake_folder/$1"
}

# Usage: fake_from_file NAME. The same with the commands in tests/fakes/NAME.
fake_from_file() {
    fake "$1" "$(cat "$TESTS_FOLDER/fakes/$1")"
}

# Builds $STORE, which every part uses. run.py starts one bash for this, before the parts, with BUILD_STORE set.
build_store() {
    mkdir -p "$STORE/tools" "$STORE/bin" "$STORE/bin-proxmox" "$STORE/bin-node"
    for tool in $real_tools; do
        tool_path=$(type -P "$tool") || { echo "FAIL: $tool is missing. Install it to run the tests."; exit 1; }
        ln -s "$tool_path" "$STORE/tools/$tool"
    done
    ssh-keygen -q -t ed25519 -N '' -f "$STORE/hostkey"
    printf '#!/bin/bash\n. "$0.fake"\n' > "$STORE/fake"
    chmod +x "$STORE/fake"

    fake_folder=$STORE/bin
    fake_from_file curl
    fake_from_file ip
    # These only write down that they were called. Not tailscale: firewall.sh looks for that command, so a case that needs it makes
    # its own.
    for command_name in apt-get useradd usermod fail2ban-client apt-config sysctl sudo docker cloudflared debconf-set-selections \
        add-apt-repository pro; do
        fake "$command_name" "echo \"$command_name \$*\" >> \"\$TEST_FOLDER/calls\""
    done
    fake visudo ':'
    fake passwd 'echo "$2 P x"'
    fake systemd-detect-virt 'exit 1'
    fake id 'case "$*" in -u) echo 0 ;; -un) echo me ;; "-gn "*) echo grp ;; *) [ "$1" != nobody2 ] ;; esac'
    fake getent '
        if [ "$*" = passwd ]; then
            for user in root me ubuntu; do echo "$user:x:1000:1000::$TEST_FOLDER/root/home/$user:/bin/sh"; done
        elif [ "$1" = passwd ]; then
            echo "$2:x:1:1::$TEST_FOLDER/root/home/$2:/bin/sh"
        else
            echo "${2:-sudo}:x:9:"
        fi'
    # The real sshd, which only checks the settings file of the test.
    fake sshd "exec $real_sshd"' "$@" -f "$TEST_FOLDER/root/etc/ssh/sshd_config"'
    # The real install, without an owner, as the tests often do not run as root, and the fake users do not exist.
    fake install '
        arguments=()
        while [ $# -gt 0 ]; do
            case $1 in -o|-g) shift 2 ;; -D) shift ;; *) arguments+=("$1"); shift ;; esac
        done
        exec '"$real_install"' "${arguments[@]}"'
    fake systemctl '
        echo "systemctl $*" >> "$TEST_FOLDER/calls"
        case "$*" in
            "is-enabled --quiet ssh.socket"|"is-active --quiet ssh.socket") [ -f "$TEST_FOLDER/flag.ssh-socket" ] ;;
            "show -p MainPID ssh.service") echo MainPID=77 ;;
        esac'
    fake uname 'case $* in -n) echo proxmox ;; *) exec '"$STORE"'/tools/uname "$@" ;; esac'
    # SSH listens on the port that is asked for, as in "sport = :22".
    fake ss '
        [ ! -f "$TEST_FOLDER/flag.ssh-port-closed" ] || exit 0
        case $2 in "sport = :"*) ;; *) echo LISTEN; exit ;; esac
        for address in 0.0.0.0 "[::]"; do echo "LISTEN 0 128 $address:${2#*:} $address:* users:((\"sshd\",pid=77,fd=3))"; done'
    # A short real sleep, not ":": the scripts wait a second for a free state-file name, and a no-op sleep turns that wait into a
    # spin that starts a "date" process per round.
    fake sleep 'exec '"$real_sleep"' 0.25'
    # Runs the command, except for a script that comes in through stdin, such as add-keys.sh. AS_USER is for watch_root.
    fake runuser '
        echo "runuser $(printf %s "$*" | tr "\n" " ")" >> "$TEST_FOLDER/calls"
        while [ "$1" != -- ]; do shift; done
        shift
        export AS_USER=1
        case "$*" in *" sh") cat >/dev/null ;; *) exec "$@" ;; esac'
    fake setpriv '
        echo "setpriv $*" >> "$TEST_FOLDER/calls"
        while [ "$1" != -- ]; do shift; done
        shift
        exec "$@"'
    fake timedatectl '
        echo "timedatectl $*" >> "$TEST_FOLDER/calls"
        case "$1" in list-timezones) echo Europe/London ;; show) echo no ;; esac'
    # On a system in another language, UFW answers in English only with LC_ALL=C.
    fake ufw '
        echo "ufw $*" >> "$TEST_FOLDER/calls"
        [ "$*" != "show added" ] || cat "$TEST_FOLDER/flag.firewall-rules" 2>/dev/null
        [ "$1" = status ] && [ -f "$TEST_FOLDER/flag.firewall-on" ] || exit 0
        if [ "${LC_ALL-}" = C ]; then
            printf "Status: active\nDefault: deny (incoming), allow (outgoing)\n"
        else
            printf "Status: Aktiv\nVoreinstellung: deny (eingehend), allow (abgehend)\n"
        fi'
    # BSD sed needs an empty suffix after -i. GNU sed takes "-i" on its own, so it needs no fake.
    [ "$is_bsd" = 0 ] ||
        fake sed 'if [ "$1" = -i ]; then shift; exec '"$real_sed"' -i "" "$@"; else exec '"$real_sed"' "$@"; fi'
    # BSD mktemp does not look at TMPDIR. A case that gives a folder of its own there would then find it empty, whatever a script leaves.
    [ "$is_bsd" = 0 ] ||
        fake mktemp '
            case "$*" in ""|-d) set -- "$@" "${TMPDIR:-/tmp}/tmp.XXXXXXXXXX" ;; esac
            exec "$STORE/tools/mktemp" "$@"'

    # The Proxmox fakes replace some of the ones above, so they live in their own folder. See use_proxmox.
    fake_folder=$STORE/bin-proxmox
    fake_from_file pct
    fake pveam '
        case $1 in
            available)
                # An Ubuntu that is too old, one for another processor and a system that no script knows come in no list.
                printf "system %s.tar.zst\n" alpine-3.23-default_20260116_amd64 archlinux-base_20260420-1_amd64 \
                    debian-13-standard_13.6-1_amd64 debian-13-standard_13.6-1_arm64 fedora-43-default_20260115_amd64 \
                    fedora-44-default_20260713_amd64 rockylinux-10-default_20251001_amd64 ubuntu-18.04-standard_18.04.1-1_amd64 \
                    ubuntu-24.04-standard_24.04-2_amd64 ubuntu-24.10-standard_24.10-1_amd64
                ;;
            list) cat "$TEST_FOLDER/flag.templates.$2" 2>/dev/null ;;
            *) echo "pveam $*" >> "$TEST_FOLDER/calls" ;;
        esac'
    fake pvesm '
        case "$*" in
            *vztmpl)
                printf "Name Type Status Total Used Available %%\nlocal dir active 104857600 52428800 52428800 50.00%%\n"
                [ ! -f "$TEST_FOLDER/flag.usb-storage" ] || echo "usb dir active 0 0 N/A"
                ;;
            *rootdir) printf "Name Type Status\nlocal dir active\nlocal-lvm lvmthin active\n" ;;
        esac'
    fake pvesh 'case "$*" in *"--vmid 101"*) exit 1 ;; *--vmid*) : ;; *) echo 100 ;; esac'
    fake timeout 'shift; exec "$@"'
    fake timedatectl 'case "$1" in list-timezones) echo Europe/London ;; show) echo Europe/London ;; esac'

    # See fake_nvm.
    fake_folder=$STORE/bin-node
    fake node 'echo v24.0.0'
    fake npm 'echo "npm $*" >> "$TEST_FOLDER/calls"'
}
[ -z "${BUILD_STORE-}" ] || { build_store; exit 0; }

# A case removes a shared fake with this and then rm "$test_folder/bin/NAME". It puts them all in the folder of the case. That takes
# about a tenth of a second on a Mac, so reset_system does not do it.
own_fakes() {
    ln "$STORE/bin"/* "$test_folder/bin"/
    command_path=$test_folder/bin:$STORE/tools
}

# Puts the Proxmox fakes in place, before the shared ones.
use_proxmox() {
    command_path=$test_folder/bin:$STORE/bin-proxmox:$STORE/bin:$STORE/tools
}

# Usage: use_system ID [TOOL]. Turns the fake system into another one, with TOOL (dnf or pacman) in place of apt.
use_system() {
    reset_system
    echo "ID=$1" > "$test_folder/root/etc/os-release"
    [ $# -gt 1 ] || return 0
    own_fakes
    rm "$test_folder"/bin/{apt-get,pro}
    fake "$2" "echo \"$2 \$*\" >> \"\$TEST_FOLDER/calls\""
}

# Usage: fake_installed COMMAND PACKAGE... These packages are installed, and COMMAND is there until the package manager removes something.
# Call it after use_system for another system than Ubuntu.
fake_installed() {
    local command_name=$1 manager_name
    shift
    printf '%s\n' "$@" > "$test_folder/flag.packages"
    [ "$command_path" = "$test_folder/bin:$STORE/tools" ] || own_fakes
    fake "$command_name" "echo \"$command_name \$*\" >> \"\$TEST_FOLDER/calls\""
    fake dpkg-query 'grep -qxF -e "${@: -1}" "$TEST_FOLDER/flag.packages" && echo "ii "'
    fake rpm 'grep -qxF -e "$2" "$TEST_FOLDER/flag.packages"'
    for manager_name in apt-get dnf pacman; do
        [ -f "$test_folder/bin/$manager_name" ] || continue
        fake "$manager_name" "
            [ \"\$1\" != -Q ] || exec grep -qxF -e \"\$2\" \"\$TEST_FOLDER/flag.packages\"
            echo \"$manager_name \$*\" >> \"\$TEST_FOLDER/calls\"
            rm -f \"\$TEST_FOLDER/bin/$command_name\""
    done
}

# Writes to root-writes what root does itself, without runuser, to a file in the home folder of me or new. install also goes to calls.
watch_root() {
    rm -f "$test_folder/root-writes"
    for command_name in cat chmod cmp cp mkdir mv install; do
        source_folder=tools
        [ "$command_name" != install ] || source_folder=bin
        fake "$command_name" "
            [ $command_name != install ] || echo \"install \$*\" >> \"\$TEST_FOLDER/calls\"
            case \"\${AS_USER-}:\$*\" in
                :*/root/home/me/*|:*/root/home/new/*) echo \"$command_name \$*\" >> \"\$TEST_FOLDER/root-writes\" ;;
            esac
            exec \"\$STORE/$source_folder/$command_name\" \"\$@\""
    done
}

# The fake nvm updates npm only when the new node comes first in PATH, as the real one looks for it there. flag.npm-fails makes it fail.
fake_nvm() {
    mkdir -p "$test_folder/root/home/me/.nvm" "$test_folder/bin-node"
    cat > "$test_folder/root/home/me/.nvm/nvm.sh" <<'EOF'
nvm() {
    echo "nvm $*" >> "$TEST_FOLDER/calls"
    case $1 in
        which) echo "$TEST_FOLDER/bin-node/node" ;;
        install-latest-npm) [ ! -f "$TEST_FOLDER/flag.npm-fails" ] && [ "$(command -v node)" = "$TEST_FOLDER/bin-node/node" ] ;;
    esac
}
EOF
    ln -f "$STORE/bin-node"/* "$test_folder/bin-node"/
}

# Puts a gpg of our own in place, see tests/fakes/gpg, and makes key files for it: one with a password, one without, one with two
# names, and a public key.
fake_gpg() {
    fake gpg-agent ':'
    fake gpg-connect-agent ':'
    fake gpgconf 'echo "gpgconf $*" >> "$TEST_FOLDER/calls"'
    fake_from_file gpg
    echo 'sec AAAA000000000001 protected-private-key Fake User <fake@example.com>' > "$test_folder/gpg-locked"
    echo 'sec AAAA000000000002 private-key Plain User <plain@example.com>' > "$test_folder/gpg-plain"
    echo 'sec AAAA000000000002 private-key Plain User <plain@example.com>|Plain User <two@example.com>' > "$test_folder/gpg-two"
    echo 'pub AAAA000000000003 x Fake User <fake@example.com>' > "$test_folder/gpg-public"
}
