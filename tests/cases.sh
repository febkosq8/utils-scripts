#!/bin/bash
# Test cases for the setup scripts.
#
# Every case runs a copy of a real script inside a temp folder, with fake system commands
# on PATH, so nothing touches the real system. Run them with tests/run.sh, which splits
# this file into parts and runs the parts side by side.
#
# A case block starts with a "#@ name" line naming the scripts it covers. tests/run.sh uses
# those names for "tests/run.sh NAME" and may run each block in its own part, so a block
# must stand on its own: start it with "reset" and keep everything it needs inside it.
#
# SRC (the scripts folder) and TESTS_LIB (this folder's lib) come from tests/run.sh.

: "${SRC:=$(CDPATH='' cd -- "$(dirname -- "$0")/../scripts/setup" && pwd -P)}"
: "${TESTS_LIB:=$(CDPATH='' cd -- "$(dirname -- "$0")/lib" && pwd -P)}"
: "${STORE:?STORE is not set: run the tests with tests/run.sh}"

# Tools sit in different places and take different flags on macOS and Linux, so look them up once.
case $(uname -s) in Darwin) bsd=1 ;; *) bsd=0 ;; esac
SED=$(command -v sed); INSTALL=$(command -v install); BASH=$(command -v bash); SLEEP=$(command -v sleep)
SSHD=
for p in /usr/sbin/sshd /usr/libexec/sshd /usr/bin/sshd; do [ -x "$p" ] && { SSHD=$p; break; }; done
[ -n "$SSHD" ] || SSHD=$(command -v sshd)
[ -n "$SSHD" ] || { echo "FAIL: no sshd found (install openssh-server)"; exit 1; }
# File mode as four digits, such as 0700 or 1777. BSD stat and GNU stat use different flags.
mode() { if [ "$bsd" = 1 ]; then stat -f %Mp%Lp "$1"; else stat -c %04a "$1"; fi; }
# A time stamp in the state-file form, for a time given in seconds since the epoch.
stamp_at() { if [ "$bsd" = 1 ]; then LC_ALL=C date -u -r "$1" +%d-%b-%Y_%H-%M-%S_UTC; else LC_ALL=C date -u -d "@$1" +%d-%b-%Y_%H-%M-%S_UTC; fi; }

# A fake command writes $TD, the temp folder of the part that runs it, so one copy of the file
# works for every part. The shared ones are in $STORE, which is on the PATH of every script.
# macOS scans each NEW program file on its first run, a tenth of a second each and one at a time
# for the whole computer. So all fakes are links to one program, $STORE/fake, which reads the
# commands of the fake from NAME.fake next to it. Links share the file, so fake() unlinks before it writes.
BIN=$STORE/bin
fake() { rm -f "$BIN/$1" "$BIN/$1.fake"; printf '%s\n' "$2" > "$BIN/$1.fake"; ln "$STORE/fake" "$BIN/$1"; }

# The only real commands a script under test can reach, linked by name into $STORE/tools. Never put
# /usr/bin on TESTPATH: a case that removes a fake, such as apt-get, would run the real one on Linux.
TOOLS='awk basename bash cat chmod cmp cp cut dash date dd dirname env find git grep gzip head ln ls mkdir mkfifo mktemp mv od paste readlink rm sed sh sha256sum sleep sort ssh-keygen stty tail tar tee touch tr true uname wc zsh'

# Usage: runs_answer STATUS CONCLUSION [COMMIT]. What GitHub says about the newest test run. CONCLUSION is JSON, so with its quotes.
runs_answer() { printf '{\n "total_count": 2, "workflow_runs": [ {\n "id": 123, "name": "Tests", "node_id": "x", "head_sha": "%s", "display_title": "a, \\"status\\": \\"queued\\", b",\n "status": "%s", "conclusion": %s, "actor": { "login": "a", "id": 9, "status": "queued" } } ] }\n' "${3-abc1234567890123456789012345678901234567}" "$1" "$2"; }

# Builds $STORE. tests/run.sh calls this once, before the parts, with STORE_INIT set.
store_build() {
    mkdir -p "$STORE/tools"
    for c in $TOOLS; do
        p=$(type -P "$c") || { echo "FAIL: $c is missing. Install it to run the tests."; exit 1; }
        ln -s "$p" "$STORE/tools/$c"
    done
    mkdir -p "$STORE/bin" "$STORE/bin-pve" "$STORE/nodebin"
    ssh-keygen -q -t ed25519 -N '' -f "$STORE/hostkey"
    printf '#!/bin/bash\n. "$0.fake"\n' > "$STORE/fake"; chmod +x "$STORE/fake"
    BIN=$STORE/bin
    # The newest test run passed, unless a case has another answer in flag.runs.
    runs_answer completed '"success"' > "$STORE/runs"
    fake id 'case "$*" in -u) echo 0;; -un) echo me;; "-gn "*) echo grp;; *) [ "$1" != nobody2 ];; esac'
    fake getent 'if [ "$*" = passwd ]; then for u in root me ubuntu; do echo "$u:x:1000:1000::$TD/root/home/$u:/bin/sh"; done; elif [ "$1" = passwd ]; then echo "$2:x:1:1::$TD/root/home/$2:/bin/sh"; else echo "${2:-sudo}:x:9:"; fi'
    fake sshd "exec $SSHD"' "$@" -f "$TD/root/etc/ssh/sshd_config"'
    fake install 'a=(); while [ $# -gt 0 ]; do case $1 in -o|-g) shift 2;; -D) shift;; *) a+=("$1"); shift;; esac; done; exec '"$INSTALL"' "${a[@]}"'
    fake systemctl 'echo "systemctl $*" >> "$TD/calls"; case "$*" in "is-enabled --quiet ssh.socket") [ -f "$TD/flag.socket" ];; esac'
    fake uname 'case $* in -n) echo proxmox;; *) exec '"$STORE"'/tools/uname "$@";; esac'
    fake ss '[ -f "$TD/flag.dead" ] || echo LISTEN'
    # A short real sleep, not ":": the scripts wait a second for a free state-file name, and a
    # no-op sleep turns that wait into a spin that starts a "date" process per round.
    fake sleep 'exec '"$SLEEP"' 0.25'
    fake ip 'case "$*" in "route show default") echo "default via 1.1.1.1 dev eth0@if5 proto dhcp";; "-br addr show") printf "lo UNKNOWN 127.0.0.1/8\neth0@if5 UP 10.0.0.5/24\neth1 UP 10.0.1.5/24\n"; [ ! -f "$TD/flag.ts" ] || echo "tailscale0 UNKNOWN 100.64.0.1/32";; "-br -4 addr show dev vmbr1") echo "vmbr1 UP 192.0.2.5/24";; *"type bridge") printf "3: vmbr0: <UP> mtu\n4: vmbr1: <UP> mtu\n9: fwbr100i0: <UP> mtu\n";; *tailscale0) [ -f "$TD/flag.ts" ];; *nope*) exit 1;; esac'
    # Runs the command, except for a script that comes in through stdin, such as add-keys.sh. AS_USER is for the spies below.
    fake runuser 'echo "runuser $(printf %s "$*" | tr "\n" " ")" >> "$TD/calls"; while [ "$1" != -- ]; do shift; done; shift; export AS_USER=1; case "$*" in *" sh") cat >/dev/null;; *) exec "$@";; esac'
    fake setpriv 'echo "setpriv $*" >> "$TD/calls"; while [ "$1" != -- ]; do shift; done; shift; exec "$@"'
    fake visudo ':'; fake passwd 'echo "$2 P x"'
    fake pro 'echo "pro $*" >> "$TD/calls"'
    fake timedatectl 'echo "timedatectl $*" >> "$TD/calls"; case "$1" in list-timezones) echo Europe/London;; show) echo no;; esac'
    fake systemd-detect-virt 'exit 1'
    # The shared files come from this part's copies. With flag.nofile.NAME the download fails, and with
    # flag.cut.NAME only the first lines arrive, as many as the flag says.
    fake curl 'o=; while [ $# -gt 0 ]; do case $1 in -o) o=$2; shift 2;; http*) u=$1; shift;; *) shift;; esac; done; f='"$SRC"'/${u##*/}; [ -f "$f" ] || f=/dev/null; case $u in https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/shared/*) f=${u##*/}; if [ -f "$TD/flag.nofile.$f" ]; then echo "curl: (22) The requested URL returned error: 404" >&2; exit 22; elif [ -f "$TD/flag.cut.$f" ]; then head -n "$(cat "$TD/flag.cut.$f")" "$TD/scripts/shared/$f" > "$o"; else cat "$TD/scripts/shared/$f" > "$o"; fi;; */ssh/add-keys.sh) echo x > "$o";; */ssh/ssh-keys.pub) cat "$TD/keys" > "$o";; https://github.com/*.keys) echo "$u" >> "$TD/calls"; cat "$TD/github" > "$o"; cat "$TD/flag.http" 2>/dev/null || printf 200;; https://api.github.com/repos/*) f="$TD/flag.runs"; [ -f "$f" ] || f="$STORE/runs"; cat "$f" > "$o"; cat "$TD/flag.runs.http" 2>/dev/null || printf 200;; https://api.github.com/*) echo "$u" >> "$TD/calls"; if [ "${u##*/}" = octocatt ]; then printf 404; elif [ -f "$TD/flag.profile.${u##*/}" ]; then cat "$TD/flag.profile.${u##*/}" > "$o"; printf 200; elif [ -f "$TD/flag.profile" ]; then cat "$TD/flag.profile" > "$o"; printf 200; else printf 403; fi;; https://keys.example/*) echo "$u" >> "$TD/calls"; cat "$TD/web" > "$o"; printf 200;; *) cat "$f" > "$o";; esac'
    # BSD sed needs an empty suffix after -i; GNU sed takes "-i" on its own, so it needs no fake.
    [ "$bsd" = 1 ] && fake sed 'if [ "$1" = -i ]; then shift; exec '"$SED"' -i "" "$@"; else exec '"$SED"' "$@"; fi'
    # Not tailscale: firewall.sh looks for that command, so a case that needs it makes its own.
    for c in apt-get useradd usermod ufw fail2ban-client apt-config sysctl sudo docker cloudflared debconf-set-selections add-apt-repository; do fake $c "echo \"$c \$*\" >> \$TD/calls"; done
    fake ufw 'echo "ufw $*" >> "$TD/calls"; [ "$*" != "show added" ] || cat "$TD/flag.added" 2>/dev/null; [ "$1" != status ] || [ ! -f "$TD/flag.ufwon" ] || echo "Default: deny (incoming), allow (outgoing)"; true'
    # The Proxmox fakes replace some of the ones above, so they live in their own folder.
    BIN=$STORE/bin-pve
    # Notes go to $TD/note-first and $TD/note, not to calls: other cases look for step names there.
    fake pct 'if [ "$1 $3" = "set --description" ]; then echo "pct set $2 --description" >> "$TD/calls"; [ ! -f "$TD/flag.nonote" ] || exit 1; [ -f "$TD/note-first" ] || printf "%s\n" "$4" > "$TD/note-first"; printf "%s\n" "$4" > "$TD/note"; exit; fi; echo "pct $*" >> "$TD/calls"; echo "$1 $(umask)" >> "$TD/umasks"; for last; do :; done; [ "$1" != create ] || cp "$last" "$TD/ctkeys" 2>/dev/null; [ "$1" != create ] || [ ! -f "$TD/flag.nocreate" ] || exit 1; case $1 in create) h=${*#*--hostname }; echo "${h%% *}" > "$TD/flag.hostname";; config) echo "hostname: $(cat "$TD/flag.hostname")";; list) printf "VMID       Status     Lock         Name\n1010       running                 name1\n";; status) echo "status: running";; reboot) [ ! -f "$TD/flag.noreboot" ] || exit 1; rm -f "$TD/flag.reboot";; esac; [ "$1" = exec ] || exit 0; [ ! -t 0 ] || [ ! -t 1 ] || echo "$4 $5" >> "$TD/flag.tty"; shift 3; [ "$1" != env ] || shift 8; case $1 in FEBKOSQ8_COLOR=*) shift;; esac; case $1 in tailscale) case $2 in status) [ -f "$TD/flag.signed" ];; up) [ ! -f "$TD/flag.nosign" ] && : > "$TD/flag.signed";; esac;; passwd) if [ "$2" = -S ]; then [ ! -f "$TD/flag.pw.$3" ] || echo "$3 P x"; else : > "$TD/flag.pw.$2"; fi;; find) [ ! -f "$TD/flag.steplog" ] || echo "$2/firewall-25-Dec-2026_12-00-00_UTC.log";; getent) if [ "$2" = passwd ]; then echo "$3:x:1000:1000::/home/$3:/bin/bash"; else [ ! -f "$TD/flag.nonet" ]; fi;; hostname) echo 10.0.0.5;; test) [ -f "$TD/flag.reboot" ];; *) case $last in */.febkosq8-script-versions) cat "$TD/flag.versions";; esac; for a; do case $a in https://*) a=${a##*/}; [ -f "$TD/flag.noversion.$a" ] || sed -n "s/^version=.\(.*\).$/$a \1/p" "$TD/scripts/$a" >> "$TD/flag.versions"; [ ! -f "$TD/flag.fail.$a" ] || exit 1;; esac; done;; esac'
    fake pveam 'case $1 in available) printf "system ubuntu-24.04-standard_24.04-2_amd64.tar.zst\nsystem ubuntu-24.10-standard_24.10-1_amd64.tar.zst\n";; list) cat "$TD/flag.on.$2" 2>/dev/null;; *) echo "pveam $*" >> "$TD/calls";; esac'
    fake pvesm 'case "$*" in *vztmpl) printf "Name Type Status Total Used Available %%\nlocal dir active 104857600 52428800 52428800 50.00%%\n"; [ ! -f "$TD/flag.usb" ] || echo "usb dir active 0 0 N/A";; *rootdir) printf "Name Type Status\nlocal dir active\nlocal-lvm lvmthin active\n";; esac'
    fake timeout 'shift; exec "$@"'
    fake pvesh 'case "$*" in *"--vmid 101"*) exit 1;; *--vmid*) :;; *) echo 100;; esac'
    fake timedatectl 'case "$1" in list-timezones) echo Europe/London;; show) echo Europe/London;; esac'
    BIN=$STORE/nodebin
    fake node 'echo v24.0.0'
    fake npm 'echo "npm $*" >> "$TD/calls"'
}
[ -z "${STORE_INIT-}" ] || { store_build; exit 0; }

T=$(mktemp -d "$STORE/T.XXXXXX"); T=$(cd "$T" && pwd -P); trap 'rm -rf "$T"' EXIT
export TD=$T
pass=0; bad=0
# Usage: expect "TEXT"; ok "NAME" 'CHECK'. TEXT says in plain words what CHECK looks at. The log shows it. Every case needs one.
expect() { :; }
ok() { if eval "$2"; then pass=$((pass+1)); else bad=$((bad+1)); echo "FAIL: $1"; sed 's/^/    /' "$T/out"; fi; }
cp "$STORE/hostkey" "$STORE/hostkey.pub" "$T/"
PUBKEY=$(cat "$T/hostkey.pub")

# The script copies hold this part's own temp path, so they are made once per part, not per case.
# Starting programs is what takes the time in a test run, so the copies run the most used fakes, and
# the clock time in front of each log line, as shell functions. git.sh runs the way it is.
mkdir -p "$T/scripts/shared"
{
    echo 'date() { if [ "$*" = "-u +%d-%b-%Y %H:%M:%S UTC" ]; then echo "25-Dec-2026 12:00:00 UTC"; else command date "$@"; fi; }'
    echo 'as_function() { fake_file=$TD/bin/$1.fake; [ -f "$fake_file" ] || fake_file=$STORE/$2/$1.fake; shift 2; set +eu; . "$fake_file"; }'
    for c in id getent curl ip systemctl $([ "$bsd" = 0 ] || echo sed); do echo "$c() ( as_function $c bin \"\$@\" )"; done
    for c in pct pvesh pvesm pveam; do echo "$c() ( as_function $c bin-pve \"\$@\" )"; done
} > "$T/scripts/functions"
(cd "$SRC" && cp ./*.sh proxmox/*.sh ../ssh/*.sh "$T/scripts/" && cp shared/*.sh "$T/scripts/shared/")
inplace() { if [ "$bsd" = 1 ]; then "$SED" -i '' "$@"; else "$SED" -i "$@"; fi; }
inplace -E "s#(^|[^A-Za-z.])/(etc|run|usr/share|var/lib)/#\1$T/root/\2/#g; s#mkdir -p /run#mkdir -p $T/root/run#" "$T/scripts"/*.sh "$T/scripts/shared"/*.sh
copies=(); for f in "$T/scripts"/*.sh; do [ "${f##*/}" = git.sh ] || copies+=("$f"); done
inplace 's#^set -eu$#set -eu; . "$TD/scripts/functions"#' "${copies[@]}"
BIN=$T/bin

reset() {
    ran=
    F="$T/root/etc/fail2ban/jail.d/zz-sshd.local"  # Set here, as the to-do case uses the name for its own file.
    rm -rf "${T:?}/root" "$T/bin" "$T/xdg" "$T"/flag.* "$T"/note* "$T/umasks"
    mkdir -p "$T/bin" "$T"/root/etc/{ssh/sshd_config.d,apt/apt.conf.d,systemd/system,sudoers.d,fail2ban/jail.d,sysctl.d,pam.d} "$T/root/run" "$T"/root/home/{me,ubuntu}/.ssh
    TESTPATH=$T/bin:$STORE/bin:$STORE/tools
    : > "$T/calls"
    printf 'Include %s/root/etc/ssh/sshd_config.d/*.conf\nHostKey %s\nUsePAM yes\nX11Forwarding yes\n' "$T" "$T/hostkey" > "$T/root/etc/ssh/sshd_config"
    printf 'PasswordAuthentication yes\n' > "$T/root/etc/ssh/sshd_config.d/50-cloud-init.conf"
    echo 'ID=ubuntu' > "$T/root/etc/os-release"
    printf '%s\n' "$PUBKEY" > "$T/root/home/me/.ssh/authorized_keys"
    printf '%s\nssh-rsa AAAAother x\n' "$PUBKEY" > "$T/root/home/ubuntu/.ssh/authorized_keys"
}

# TESTPATH has only the fakes and TOOLS, so a command with no fake is "not found" and never the real one.
# $T/bin has the fakes of the case itself and comes first. To remove a shared fake, a case calls this first:
# it puts them all in $T/bin. That takes about a tenth of a second on a Mac, so reset() does not do it.
own_fakes() { ln "$STORE/bin"/* "$T/bin"/; TESTPATH=$T/bin:$STORE/tools; }
# Writes to $T/byroot what root does itself, without runuser, to a file in the home folder of me or new. install also goes to calls.
spy() { rm -f "$T/byroot"; for c in cat chmod cmp cp mkdir mv install; do p=tools; [ $c != install ] || p=bin; fake $c "[ $c != install ] || echo \"install \$*\" >> \"\$TD/calls\"; case \"\${AS_USER-}:\$*\" in :*/root/home/me/*|:*/root/home/new/*) echo \"$c \$*\" >> \"\$TD/byroot\";; esac; exec \"\$STORE/$p/$c\" \"\$@\""; done; }
# Usage: system ID [TOOL]. Turns the fake system into another one, with TOOL (dnf or pacman) in place of apt.
system() { reset; echo "ID=$1" > "$T/root/etc/os-release"; [ $# -gt 1 ] || return 0; own_fakes; rm "$T"/bin/{apt-get,pro}; fake "$2" "echo \"$2 \$*\" >> \"\$TD/calls\""; }
PYTHON=$(command -v python3)
# Usage: at LINE. The line number of the first call that is exactly LINE.
at() { grep -nxF -- "$1" "$T/calls" | head -1 | cut -d: -f1; }
# A script waits for the next second when its state-file name is taken, so a rerun first puts the
# file of the run before it under another name.
unset SUDO_USER
started() { [ -z "${REC-}" ] || { one_line="$*"; echo "run ${one_line//$'\n'/ }" > "$REC"; }; }  # For the runner, which stops a script that takes too long.
run() { s=$1; shift; aside; started "$s" "$@"; PATH="$TESTPATH" HOME="$T/root/home/me" XDG_STATE_HOME="$T/xdg" dash "$T/scripts/$s" "$@" >"$T/out" 2>&1 </dev/null; rc=$?; }
aside() { [ -z "$ran" ] || for f in "$S/${s%.sh}"-[0-9]*.log; do [ ! -f "$f" ] || mv "$f" "$S/run$ran-${f##*/}"; done; ran=$((ran+1)); }
# Usage: slowtee SECONDS. Makes the copy to the state file start late, as on a busy computer.
slowtee() { fake tee "$SLEEP $1;exec $STORE/tools/tee \"\$@\""; }
# Usage: slowline PATTERN. Makes only the copy of these lines late, so a line that takes another way to the state file can overtake them.
slowline() { fake tee "while IFS= read -r l; do case \$l in $1) $SLEEP 0.5;; esac; printf '%s\n' \"\$l\"; done | $STORE/tools/tee \"\$@\""; }
# Same as run, but inside a real terminal, with one typed answer per question. It fails if a question comes before the start block.
# There is no color, unless NO_COLOR= is in front of it.
typed() { s=$1; a=$2; shift 2; started "$s" "$@"; PATH="$TESTPATH" HOME="$T/root/home/me" XDG_STATE_HOME="$T/xdg" NO_COLOR="${NO_COLOR-1}" "$PYTHON" "$TESTS_LIB/ptyrun.py" "$T/scripts/$s" "$T/out" "$a" "$@"; rc=$?; }

C="$T/root/etc/ssh/sshd_config.d/00-harden-ssh.conf"
K="$T/root/home/new/.ssh/authorized_keys"
B="$T/root/home/me/.bashrc"
S="$T/root/home/root/.local/state/febkosq8-utils-scripts"
NAMEPAT='[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4}_[0-9]{2}-[0-9]{2}-[0-9]{2}_UTC\.log'
TIMEPAT='[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2} UTC'
# How a script prints the time that something took, for grep -E. On a slow computer that is over a minute.
time_spent='([0-9]+m )?[0-9]+s'
# Usage: version_of FILE. A script has its version in a variable, a shared file in a comment.
version_of() { sed -n "s/^version='\(.*\)'$/\1/p; s/^# Version: //p" "$T/scripts/$1"; }
newest() { ls -t "$1/$2"-[0-9]*.log 2>/dev/null | head -1; }  # Usage: newest DIR SCRIPT. The last state file of this script.
logs() { ls "$1" 2>/dev/null | grep -Ec "^$2-$NAMEPAT$"; }
# The fake nvm updates npm only when the new node comes first in PATH, as the real one looks for it there. flag.nonpm makes it fail.
nodefake() { mkdir -p "$T/root/home/me/.nvm" "$T/nodebin"; echo 'nvm() { echo "nvm $*" >> "$TD/calls"; case $1 in which) echo "$TD/nodebin/node";; install-latest-npm) [ ! -f "$TD/flag.nonpm" ] && [ "$(command -v node)" = "$TD/nodebin/node" ];; esac; }' > "$T/root/home/me/.nvm/nvm.sh"; ln -f "$STORE/nodebin"/* "$T/nodebin"/; }
# The same with global packages: good, @me/tool, pm2 and bad are the same as in the fake registry (bad fails to install), changed
# is not, gone is not there, linked is a link and other an alias. The registry is $T/root/reg, the installed ones are in $M.
nodepackages() {
    nodefake; M=$T/root/lib/node_modules; r=$T/root/reg; : > "$T/list"
    for i in good @me/tool pm2 bad changed gone; do
        mkdir -p "$M/$i/node_modules" "$r/$i/package/lib"; echo "$i" > "$r/$i/package/package.json"; echo code > "$r/$i/package/lib/a b.js"
        cp -R "$r/$i/package"/* "$M/$i/"; echo built > "$M/$i/extra"; echo "$M/$i:$i@1.0.0" >> "$T/list"
    done
    echo mine > "$M/changed/lib/a b.js"; rm -r "$r/gone"; ln -s "$M/good" "$M/linked"
    printf '%s\n' "$T/root/lib:lib@:$T/root/lib" "$M/npm:npm@11.0.0" "$M/corepack:corepack@1.0.0" "$M/linked:linked@1.0.0:$M/good" "$M/other:other@npm:good@1.0.0" >> "$T/list"
    BIN=$T/nodebin
    fake npm 'echo "npm $*" >> "$TD/calls"; case $1 in ls) cat "$TD/list";; pack) tar -czf p.tgz -C "$TD/root/reg/${2%@*}" package;; install) [ "$3" != bad@latest ];; esac'
    fake pnpm 'echo "pnpm $*" >> "$TD/calls"; [ "$1" != ls ] || echo /x/node_modules/y'
    BIN=$T/bin
}
# Puts the Proxmox fakes in place, before the shared ones.
pve() { TESTPATH=$T/bin:$STORE/bin-pve:$STORE/bin:$STORE/tools; P="--user me --add-file-public-ssh-keys $T/hostkey.pub"; }
# Runs the command in the container's note with a fake curl and sh, and prints each option on its own line.
note_args() { sed -n '/^```sh$/,/^```$/p' "$T/note" | sed '1d;$d' > "$T/note.sh"; (curl() { :; }; sh() { shift 2; printf '<%s>\n' "$@"; }; . "$T/note.sh"); }
# Puts the note's table rows in $T/rows, as "Name: value".
note_rows() { sed -n 's/<wbr>//g; s#^<tr><td[^>]*>\(.*\)</td><td>\(.*\)</td></tr>$#\1: \2#p' "$T/note" > "$T/rows"; }
G="git.sh --git-name A --git-email a@b.c"
O="--docker --node --git-name A --git-email a@b.c"
# Puts something at the state-file names of the next 6 seconds, so a run has to look for a free one.
block() { now=$(date +%s); for i in 0 1 2 3 4 5; do eval "$1 \"\$T/d/git-$(stamp_at $((now+i))).log\""; done; }
mk_link() { ln -s "$T/victim" "$1"; }
# A fake gpg, with its keyring in the home folder of the user. A key file of it has a line for each key: sec or pub, the ID, what
# gpg writes at the start of its own file, and the name. With flag.badpw, an export fails as after a wrong password.
gpgfake() {
    fake gpg-agent ':'; fake gpg-connect-agent ':'; fake gpgconf 'echo "gpgconf $*" >> "$TD/calls"'
    fake gpg 'H=${GNUPGHOME:-$HOME/.gnupg}; K=$H/private-keys-v1.d; for last; do :; done; echo "gpg $*" >> "$TD/calls"
case " $* " in
    *" --import "*) mkdir -p "$K"; [ "$last" = --import ] || exec <"$last"
        while read -r kind key lock name; do case $kind in sec|pub) echo "$kind $key $name" >> "$H/ring"; [ $kind = pub ] || echo "Key: ($lock SECRETPART" > "$K/G$key.key";; esac; done;;
    *" --export-secret-keys "*) [ ! -f "$TD/flag.badpw" ] || { echo "gpg: Bad passphrase" >&2; exit 2; }
        [ ! -f "$TD/flag.askpw" ] || { : > "$TD/flag.agent"; printf "Enter passphrase: " >/dev/tty; read -r x </dev/tty; }
        while read -r kind key name; do [ "$key" != "$last" ] || { read -r x lock y < "$K/G$key.key"; echo "sec $key ${lock#?} $name"; }; done < "$H/ring";;
    *" --list-"*) n=2; [ -f "$H/ring" ] || exit 2
        while read -r kind key name; do case $*:$kind in *secret*:pub) continue;; *list-keys*) kind=pub;; esac; case $last in --*|"$key") ;; *) continue;; esac; n=0
            printf "%s\n" "$kind:u:255:22:$key:1700000000:1893456000::u:::scSC:::+::ed25519:::0:" "grp:::::::::G$key:"; echo "$name" | tr "|" "\n" | sed "s/.*/uid:u::::1700000000::HASH::&::::::::::0:/"; done < "$H/ring"; exit $n;;
esac'
    echo 'sec AAAA000000000001 protected-private-key Fake User <fake@example.com>' > "$T/gpg-locked"
    echo 'sec AAAA000000000002 private-key Plain User <plain@example.com>' > "$T/gpg-plain"
    echo 'sec AAAA000000000002 private-key Plain User <plain@example.com>|Plain User <two@example.com>' > "$T/gpg-two"
    echo 'pub AAAA000000000003 x Fake User <fake@example.com>' > "$T/gpg-public"
}

# The parts of the cases about keys from several sources. Each adds what went wrong to $b.
# source_keys makes the keys p1 to p4, and $own, a line of your own that limits key 2.
source_keys() {
    reset; b=; A="$T/root/home/me/.ssh/authorized_keys"
    for i in 1 2 3 4; do ssh-keygen -q -t ed25519 -N '' -C x -f "$T/p$i" <<< y >/dev/null; done
    for i in github web keys; do cut -d" " -f1,2 "$T/p1.pub" > "$T/$i"; done
    own="from=\"10.0.0.1\" $(cut -d" " -f1,2 "$T/p2.pub") mine"
}
# Usage: put SOURCE KEY... The source now lists these keys, and its script runs. It ends with the number of lines that hold key 1.
put() { p=$1; shift; for i in "$@"; do cut -d" " -f1,2 "$T/p$i.pub"; done > "$T/$p"; case $p in github) run create-user.sh --user me --github-user some-name --add-github-user-public-ssh-keys;; web) run create-user.sh --user me --add-url-public-ssh-keys https://keys.example/k;; keys) run add-keys.sh;; esac; [ $rc = 0 ] || b="$b $p failed,"; ones=$(grep -cF "$(cut -d" " -f2 "$T/p1.pub")" "$A"); }
# Usage: two_sources SOURCE SOURCE.
two_sources() {
    reset; o="$1 $2"; echo "$own" > "$A"
    put "$1" 1 2; put "$2" 1 2 3; [ "$ones" = 2 ] || b="$b $o: key 1 in $ones blocks,"
    put "$1" 4; [ "$ones" -ge 1 ] && grep -qF "$(cut -d" " -f2 "$T/p3.pub")" "$A" || b="$b $o: key lost,"
    [ "$(head -1 "$A")" = "$own" ] && [ "$(grep -cF "$(cut -d" " -f2 "$T/p2.pub")" "$A")" = 1 ] || b="$b $o: own line changed,"
}
same() { sed 's/Last sync.*//' "$A" > "$T/now"; cmp -s "$T/now" "$T/before" || b="$b $1,"; }
# Usage: limited_rerun SOURCE. A plain key in the block stays next to a limited line of your own, but no plain one is added next to it.
limited_rerun() { reset; : > "$A"; put "$1" 1 2; echo "$own" >> "$A"; sed 's/Last sync.*//' "$A" > "$T/before"; put "$1" 1 2; put "$1" 1 2; same "$1: rerun changed the file"; }
# Usage: unclear_block "NAME LINE...". With a start or end line of another block missing or doubled, it is not clear which lines are your own.
unclear_block() {
    n=${1%% *}; m=${1#* }; { for i in $m; do echo "# <--Febkosq8 $n keys - $i-->"; done; echo "$own"; } > "$A"; cp "$A" "$T/before"
    for s in add-keys.sh "create-user.sh --user me --github-user some-name --add-github-user-public-ssh-keys" "create-user.sh --user me --add-url-public-ssh-keys https://keys.example/k" "create-user.sh --user me --add-user-public-ssh-keys ubuntu"; do
        run $s; [ $rc = 1 ] && [ "$(grep -c "ERROR.*do not match up" "$T/out")" = 1 ] || b="$b $n $m: ${s##* } went on,"; same "$n $m: ${s##* } wrote"; done
}

# ---- cases ----

#@ common firewall
reset; run firewall.sh; L=$(newest "$S" firewall); line="^\[$TIMEPAT\] \[[A-Z]+\] \[core\]"; b=
n=$(grep -Ec "$line [0-9]+ of [0-9]+: " "$T/out"); for i in common questions; do grep -Eq "$line [0-9]+ of $n: $i\.sh $(version_of "shared/$i.sh")$" "$T/out" || b="$b $i.sh"; done
grep -E "$line (Loading|[0-9]+ of|Loaded) " "$T/out" > "$T/a1"
expect "exit code 0, a line with the number of files, one for each file with its version and one with the time it took, all with the full UTC time, and the same lines in the state file"; ok "common: shared files are shown while they load. Missing:$b" '[ $rc = 0 ] && [ -z "$b" ] && grep -q "Loading .$n. shared files from GitHub\.$" "$T/a1" && grep -Eq "\[SUCCESS\] \[core\] Loaded .$n. files in .[0-9]+s.\.$" "$T/a1" && [ "$(wc -l < "$T/a1")" -eq $((n+2)) ] && grep -E "$line (Loading|[0-9]+ of|Loaded) " "$L" | cmp - "$T/a1"'

#@ common questions firewall
# Cut off at the last line, so what did arrive is a complete script without an error in it, and in the middle.
reset; b=; for i in common questions; do
    all=$(wc -l < "$T/scripts/shared/$i.sh")
    for how in nofile $((all-1)) $((all/2)); do
        rm -f "$T"/flag.*; if [ $how = nofile ]; then : > "$T/flag.nofile.$i.sh"; else echo $how > "$T/flag.cut.$i.sh"; fi
        run firewall.sh; [ $rc = 1 ] && [ "$(grep -Ec "\[ERROR\] .*$i\.sh" "$T/out")" = 1 ] && ! grep -q "Loaded " "$T/out" && [ ! -s "$T/calls" ] || b="$b $i.sh $how,"
    done; done
expect "exit code 1, 1 error that names the file, and no system command is called, for a failed download and for a file that is cut off at its end or in the middle"; ok "common: a file that does not arrive whole stops the script:$b" '[ -z "$b" ]'

#@ keys create-user
reset; rm -f "$T/k2" "$T/k2.pub"; ssh-keygen -q -t ed25519 -N '' -C mine -f "$T/k2"; b=
for i in keys.sh ''; do rm -f "$T"/flag.*; [ -z "$i" ] || : > "$T/flag.nofile.$i"; run create-user.sh --user me --add-private-ssh-key "$(cat "$T/k2")"; [ $rc = 1 ] && grep -q "ERROR" "$T/out" && ! grep -rqFf "$T/k2" "$T/out" "$S" || b="$b ${i:-all loaded},"; done
expect "exit code 1, and no line of the pasted key in the output or a state file, when keys.sh fails to download and when all files load"; ok "keys: a pasted private key is shown nowhere:$b" '[ -z "$b" ]'

#@ harden-ssh
reset; run harden-ssh.sh --ssh-port 2222 --user me
expect "exit code 0, port 2222 is in the SSH settings file, and the SSH service restarts"; ok "harden works" '[ $rc = 0 ] && grep -q "^Port 2222" "$C" && grep -q "restart ssh.service" "$T/calls"'
run harden-ssh.sh --ssh-port 2222 --user me --user ubuntu; expect "exit code 0, and only me and ubuntu may log in"; ok "harden again, two users" '[ $rc = 0 ] && grep -q "^AllowUsers me ubuntu$" "$C"'
cp "$C" "$T/before"; touch "$T/flag.dead"; run harden-ssh.sh --ssh-port 3333 --user me
expect "exit code 1, the settings file is as it was before, and the output says the old settings are back"; ok "dead port brings old settings back" '[ $rc = 1 ] && cmp -s "$C" "$T/before" && grep -q "old settings are back" "$T/out"'

#@ harden-ssh
reset; touch "$T/flag.socket"; run harden-ssh.sh --ssh-port 2222 --user me; expect "exit code 0, ssh.service is stopped, and ssh.socket restarts"; ok "socket systems" '[ $rc = 0 ] && grep -q "stop ssh.service" "$T/calls" && grep -q "restart ssh.socket" "$T/calls"'

#@ harden-ssh
reset; echo 'BadOption yes' > "$T/root/etc/ssh/sshd_config.d/60-x.conf"; run harden-ssh.sh --ssh-port 2222 --user me; expect "exit code 1, the new settings file is gone, and SSH does not restart"; ok "invalid config undone" '[ $rc = 1 ] && [ ! -f "$C" ] && ! grep -q restart "$T/calls"'

#@ harden-ssh
reset; echo 'Port 22' >> "$T/root/etc/ssh/sshd_config"; run harden-ssh.sh --ssh-port 2222 --user me; expect "exit code 1, no new settings file, and the output says port 22 is already set"; ok "other Port line refused" '[ $rc = 1 ] && [ ! -f "$C" ] && grep -q "already sets port .22.\." "$T/out"'

#@ harden-ssh
reset; : > "$T/root/home/me/.ssh/authorized_keys"; run harden-ssh.sh --ssh-port 2222 --user me; expect "exit code 1 and no new settings file for a user without an SSH key"; ok "no key refused" '[ $rc = 1 ] && [ ! -f "$C" ]'

#@ harden-ssh
reset; fake ufw 'printf "Status: active\n22/tcp on eth0 ALLOW IN Anywhere\n"'; run harden-ssh.sh --ssh-port 2222 --user me; expect "exit code 1 and no new settings file when the firewall does not allow the new port"; ok "blocked by ufw refused" '[ $rc = 1 ] && [ ! -f "$C" ]'

#@ harden-ssh
for a in '--ssh-port 22 --user root'; do reset; run harden-ssh.sh $a; expect "exit code 1, no new settings file, and no system command is called"; ok "harden refuses: $a" '[ $rc = 1 ] && [ ! -f "$C" ] && [ ! -s "$T/calls" ]'; done

#@ harden-ssh
reset; fake getenforce 'echo Enforcing'; fake semanage 'echo "semanage $*" >> '"$T"'/calls; [ "$2" != -l ] || echo "ssh_port_t   tcp   22"'
run harden-ssh.sh --ssh-port 2222 --user me; expect "exit code 0, and semanage adds TCP port 2222 for SSH"; ok "SELinux port added" '[ $rc = 0 ] && grep -q "semanage port -a -t ssh_port_t -p tcp 2222" "$T/calls"'

#@ firewall
reset; fake tailscale :; run firewall.sh --firewall-forward-tailscale; expect "exit code 0, SSH is allowed on eth0 and on Tailscale, also when Tailscale is installed but its interface is not there yet, and Tailscale is forwarded to eth0"; ok "firewall tailscale, before the sign-in" '[ $rc = 0 ] && grep -q "ufw allow in on eth0 to any port 22 " "$T/calls" && grep -q "ufw allow in on tailscale0" "$T/calls" && grep -q "route allow in on tailscale0 out on eth0" "$T/calls"'

#@ firewall
reset; printf "Added user rules:\nufw allow in on eth1 to any port 2222 proto tcp comment 'fus: SSH over eth1 on port 2222'\nufw allow in on eth0 to any port 22 proto tcp comment 'fus: SSH over eth0 on port 22'\nufw allow 80/tcp comment 'web'\nufw route allow in on tailscale0 out on eth9 comment 'fus: Forward Tailscale to eth9'\n" > "$T/flag.added"; run firewall.sh --firewall-interface eth0
expect "exit code 0, the old eth1 and eth9 rules are deleted, the eth0 and port 80 rules stay, and the new rule comes before the first delete"; ok "firewall removes its old rules only" '[ $rc = 0 ] && ! grep -q "allow in on eth1 .*comment" "$T/calls" && grep -q "^ufw delete allow in on eth1 to any port 2222 proto tcp$" "$T/calls" && grep -q "^ufw route delete allow in on tailscale0 out on eth9$" "$T/calls" && ! grep -q "delete allow in on eth0" "$T/calls" && ! grep -q "delete allow 80" "$T/calls" && [ "$(grep -n "ufw allow in on eth0" "$T/calls" | head -1 | cut -d: -f1)" -lt "$(grep -n "ufw delete" "$T/calls" | cut -d: -f1)" ]'

#@ firewall
reset; printf "ufw allow in on %s to any port 22 proto tcp comment 'fus: SSH over %s on port 22'\n" eth1 eth1 nope0 nope0 > "$T/flag.added"; run firewall.sh --defaults; one=$rc; grep "^ufw .*eth1\|^ufw .*nope0" "$T/calls" > "$T/a1"; : > "$T/calls"; TERM=dumb typed firewall.sh '1|2|||'
expect "exit code 0, with --defaults eth1 of the earlier run stays open and only the rule of an interface that is gone is deleted, and ticking eth0 and unticking eth1 deletes the rule of eth1"; ok "firewall: a rerun keeps the interfaces of the earlier run" '[ $one$rc = 00 ] && [ "$(paste -sd "|" "$T/a1")" = "ufw allow in on eth1 to any port 22 proto tcp comment fus: SSH over eth1 on port 22|ufw delete allow in on nope0 to any port 22 proto tcp" ] && grep -qx "ufw delete allow in on eth1 to any port 22 proto tcp" "$T/calls" && ! grep -q "ufw allow in on eth1" "$T/calls"'

#@ firewall
reset; touch "$T/flag.ts"; printf "ufw allow in on eth1 to any port %s proto tcp comment 'fus: %s'\n" 22 'SSH over eth1 on port 22' 5432 'Extra port 5432/tcp over eth1' > "$T/flag.added"; typed firewall.sh '||'
expect "exit code 0, only Enter keeps SSH and port 5432 on eth1, and opens nothing on eth0 and tailscale0, which the earlier run did not have"; ok "ask: firewall, Enter on a rerun opens nothing new" '[ $rc = 0 ] && [ "$(grep "^ufw .*allow in on" "$T/calls" | paste -sd "|" -)" = "ufw allow in on eth1 to any port 22 proto tcp comment fus: SSH over eth1 on port 22|ufw allow in on eth1 to any port 5432 proto tcp comment fus: Extra port 5432/tcp over eth1" ]'

#@ firewall
# SSH rules made by hand. a: next to our extra port on eth1. b: a list of ports, and a rule for one network only. c: on eth0, with our rules on eth1.
b=; for hand in a b c; do reset; touch "$T/flag.ts"; case $hand in
    a) printf "ufw %s\n" 'limit in on eth1 to any port 22 proto tcp' "allow in on eth1 to any port 5432 proto tcp comment 'fus: Extra port 5432/tcp over eth1'";;
    b) printf "ufw %s\n" "allow in on eth1 to any port 80,20:22 proto tcp comment 'mine'" 'allow in on eth0 from 192.0.2.0/24 to any port 22 proto tcp' 'allow in on eth0 to any port 22 proto udp';;
    c) printf "ufw %s\n" 'allow in on eth0 to any port 22 proto tcp' "allow in on eth1 to any port 22 proto tcp comment 'fus: SSH over eth1 on port 22'" "allow in on eth1 to any port 5432 proto tcp comment 'fus: Extra port 5432/tcp over eth1'";;
esac > "$T/flag.added"; typed firewall.sh '||'; b="$b$hand$rc $(grep -E "^ufw (allow|limit|delete) " "$T/calls" | sed 's/ comment.*//; s/^ufw //' | paste -sd , -)|"; done
expect "exit code 0, only Enter keeps SSH and port 5432 on eth1, opens nothing on eth0 and tailscale0, and deletes no rule, also when eth0 has an SSH rule made by hand"; ok "ask: firewall, Enter with SSH rules made by hand opens nothing new. Got: $b" '[ "$b" = "a0 allow in on eth1 to any port 5432 proto tcp|b0 allow in on eth1 to any port 22 proto tcp|c0 allow in on eth1 to any port 22 proto tcp,allow in on eth1 to any port 5432 proto tcp|" ]'

#@ firewall
reset; { printf "ufw %s comment '%s'\n" 'allow in on eth1 to any port 2222 proto tcp' 'SSH over my own rule' 'allow in on eth1 to any port 2223 proto tcp' 'my fus: SSH over eth1' 'limit in on eth0 to any port 22 proto tcp' 'SSH over eth0 on port 22' 'allow in on eth1 to any port 80 proto tcp' 'web' 'allow in on eth0 to any port 80 proto udp' 'web' 'allow in on eth9 to any port 22 proto tcp' 'fus: SSH over eth9 on port 22'; echo 'ufw allow in on eth0 to any port 443 proto tcp'; } > "$T/flag.added"; run firewall.sh --firewall-interface eth0 --firewall-allow-ports 80,443
expect "exit code 0, rules made by hand are not replaced or deleted, also with a comment like ours or equal to a rule we need, which one line each says. Port 80 is added, as the ones by hand are for another interface or protocol, and only the marked old rule is deleted"; ok "firewall: rules made by hand stay" '[ $rc = 0 ] && [ "$(grep -E "^ufw (allow|delete|limit) " "$T/calls" | paste -sd "|" -)" = "ufw allow in on eth0 to any port 80 proto tcp comment fus: Extra port 80/tcp over eth0|ufw delete allow in on eth9 to any port 22 proto tcp" ] && [ "$(grep -c "INFO.*Your own rule .* It stays as it is" "$T/out")" = 2 ] && grep -q "Your own rule .limit in on eth0 to any port 22 proto tcp. is there" "$T/out"'

#@ firewall
reset; run firewall.sh --firewall-allow-ports 80,443,22,51820/udp,80; one=$rc; grep "Extra port" "$T/calls" > "$T/a1"
sed "s/ comment \(.*\)/ comment '\1'/" "$T/a1" > "$T/flag.added"; : > "$T/calls"; run firewall.sh --firewall-allow-ports 443; one=$one$rc; grep "ufw delete" "$T/calls" > "$T/a2"; b=
: > "$T/calls"; for a in 0 65536 443/tcp 80, 80,,443 "80, 443" 80,abc; do run firewall.sh --firewall-allow-ports "$a"; [ $rc = 1 ] && grep -q "ERROR.*Not a port: " "$T/out" && ! grep -q ufw "$T/calls" || b="$b $a"; done
expect "one rule each for 80, 443 and 51820/udp and none more for the SSH port, a rerun with only 443 deletes the other two, and a list with a bad port changes nothing"; ok "firewall --firewall-allow-ports. Not refused:$b" '[ $one = 00 ] && [ "$(sed "s/ comment.*//" "$T/a1" | paste -sd "|" -)" = "ufw allow in on eth0 to any port 80 proto tcp|ufw allow in on eth0 to any port 443 proto tcp|ufw allow in on eth0 to any port 51820 proto udp" ] && [ "$(paste -sd "|" "$T/a2")" = "ufw delete allow in on eth0 to any port 80 proto tcp|ufw delete allow in on eth0 to any port 51820 proto udp" ] && [ -z "$b" ]'

#@ firewall
reset; fake firewall-cmd ':'; run firewall.sh; expect "exit code 1, the failed check names firewalld, and ufw is never called"; ok "firewalld clash refused" '[ $rc = 1 ] && grep -q "\[ERROR\] \[firewall\] Check failed: firewalld is already running" "$T/out" && ! grep -q ufw "$T/calls"'

#@ firewall
reset; run firewall.sh --verbose; L=$(newest "$S" firewall); sed -E "s/^\[$TIMEPAT\] //" "$T/out" > "$T/now"; sed -E "s/^\[$TIMEPAT\] //" "$L" > "$T/a1"
printf '%s\n' "[DEBUG] [firewall] Check '2' starts: is OpenSSH server installed." '[SUCCESS] [firewall] Check passed: OpenSSH server is installed.' "[DEBUG] [firewall] Check '2' finished in 'Ns'." > "$T/a2"
expect "exit code 0, all 4 checks pass before the first ufw line, and check 2 has its start, result and end in this order, on the screen and in the state file"; ok "machine checks: each one is shown, with start and end" '[ $rc = 0 ] && [ "$(grep -c "Check passed: " "$T/now")" = 4 ] && grep -qx "\[SUCCESS\] \[firewall\] All .4. checks passed\." "$T/now" && for f in now a1; do grep -A2 "Check .2. starts" "$T/$f" | sed -E "s/in (.)[0-9]+s/in \1Ns/" | cmp -s - "$T/a2" || exit 1; done'
run firewall.sh; L=$(newest "$S" firewall); expect "no DEBUG line on the screen, the result is, and the start and end are in the state file"; ok "machine checks: start and end only with --verbose" '! grep -q "DEBUG" "$T/out" && grep -q "Check passed: running as root\." "$T/out" && grep -q "\[DEBUG\] \[firewall\] Check .1. starts: " "$L" && grep -q "\[DEBUG\] \[firewall\] Check .1. finished in " "$L"'

#@ firewall
reset; own_fakes; rm "$T/bin/sshd"; fake firewall-cmd ':'; b=; for a in '' --no-state-file; do run firewall.sh $a; [ $rc = 1 ] && [ "$(sed -nE "s/^\[$TIMEPAT\] //; /Check(ing| )|checks/p" "$T/out" | cut -c1-61 | paste -sd "|" -)" = "[INFO] [firewall] Checking this machine ('proxmox').|[SUCCESS] [firewall] Check passed: running as root.|[ERROR] [firewall] Check failed: OpenSSH server is not instal|[ERROR] [firewall] Check failed: firewalld is already running|[SUCCESS] [firewall] Check passed: 'UFW' is installed.|[ERROR] [firewall] '2' of '4' checks failed. Nothing was chan" ] || b="$b ${a:-default}"; done
expect "exit code 1, all 4 checks are shown in their order with both failures, then the count, with and without a state file, and no system command is called"; ok "machine checks: two failures are both shown:$b" '[ -z "$b" ] && [ ! -s "$T/calls" ]'

#@ fail2ban
reset; run fail2ban.sh --fail2ban-never-ban 192.168.1.0/24 --fail2ban-never-ban fd00::/8; expect "exit code 0, the port is 22, and both given ranges are on the ignore line after the Tailscale range"; ok "fail2ban" '[ $rc = 0 ] && grep -q "^port = 22$" "$F" && grep -q "100.64.0.0/10 192.168.1.0/24 fd00::/8$" "$F"'
b=; for a in abc 01.2.3.4 999.999.999.999/999 10.0.0.0/33 fd00::/129 1::2::3; do run fail2ban.sh --fail2ban-never-ban "$a"; [ $rc = 1 ] && grep -qF "Not an address or range: '$a'." "$T/out" || b="$b $a"; done; expect "exit code 1 and a message that names the address, for each of 6 bad addresses"; ok "fail2ban bad address. Not refused:$b" '[ -z "$b" ]'

#@ fail2ban
reset; run fail2ban.sh --fail2ban-ban-after-failed-logins 5 --fail2ban-ban-duration 7d; one=$rc; grep -E "^(bantime|findtime|maxretry) " "$F" > "$T/a1"; b=
for a in "after-failed-logins 0" "after-failed-logins 2.5" "after-failed-logins x" "duration 1" "duration 0h" "duration 1w"; do run fail2ban.sh --fail2ban-ban-$a; [ $rc = 1 ] && grep -Eq "ERROR.*Not a (number of failed logins|ban time): '${a#* }'\. " "$T/out" || b="$b $a,"; done
expect "the given ban of 7 days after 5 failed logins is in the settings, still counted within 10 minutes, and exit code 1 for each of 6 bad values"; ok "fail2ban ban time and failed logins. Not refused:$b" '[ $one = 0 ] && [ "$(paste -sd "|" "$T/a1")" = "bantime = 7d|findtime = 10m|maxretry = 5" ] && [ -z "$b" ]'

#@ fail2ban
reset; fake fail2ban-client '[ "$1" != -t ]'; run fail2ban.sh; expect "exit code 1, and the settings file is gone after fail2ban rejects it"; ok "fail2ban bad config undone" '[ $rc = 1 ] && [ ! -f "$F" ]'

#@ create-user
reset; mkdir -p "$T/root/home/new"; run create-user.sh --user new --add-user-public-ssh-keys ubuntu --add-febkosq8-public-ssh-keys --passwordless-sudo
expect "exit code 0, 2 keys in the key file, a sudo rule without a password, and the key step runs as the new user"; ok "create user" '[ $rc = 0 ] && [ "$(wc -l < "$K")" -eq 2 ] && grep -q "NOPASSWD: ALL" "$T/root/etc/sudoers.d/90-new" && grep -q "runuser -u new" "$T/calls"'
run create-user.sh --user new --add-user-public-ssh-keys ubuntu; expect "exit code 0, still 2 keys, and the sudo rule now asks for a password"; ok "again: no double keys, sudo asks" '[ $rc = 0 ] && [ "$(wc -l < "$K")" -eq 2 ] && ! grep -q NOPASSWD "$T/root/etc/sudoers.d/90-new"'

#@ base-system
reset; run base-system.sh --timezone Europe/London; expect "exit code 0, a full upgrade runs, time sync is on, and the time zone is Europe/London"; ok "base" '[ $rc = 0 ] && grep -q "full-upgrade" "$T/calls" && grep -q "set-ntp true" "$T/calls" && grep -q "set-timezone Europe/London" "$T/calls"'

#@ base-system
for p in "apt-get bind9-dnsutils" "dnf bind-utils" "pacman bind"; do
    d=${p#* }; p=${p%% *}; reset; own_fakes; rm "$T/bin/apt-get"; fake $p "echo \"$p \$*\" >> $T/calls; case \"\$*\" in *' htop') exit 1;; esac"; run base-system.sh --timezone Europe/London
    expect "exit code 0 when $p has no htop, one WARN line that names htop, the other five tools are installed, and the time zone is still set"; ok "base tools on $p, one missing" '[ $rc = 0 ] && [ "$(grep -c "\[WARN\].*Could not install" "$T/out")" = 1 ] && grep -q "\[WARN\].*Could not install .htop.\." "$T/out" && [ "$(grep -Eo " (unzip|jq|rsync|tmux|$d)$" "$T/calls" | tr -d "\n")" = " unzip jq rsync tmux $d" ] && grep -q "set-timezone Europe/London" "$T/calls"'
done

#@ base-system
for p in dnf pacman; do reset; own_fakes; rm "$T/bin/apt-get"; fake $p "echo \"$p \$*\" >> $T/calls"; run base-system.sh; expect "exit code 0, and $p is called on a system without apt-get"; ok "base on $p" '[ $rc = 0 ] && grep -q "^$p " "$T/calls"'; done

#@ login-messages
reset; echo old > "$T/root/etc/ssh/sshrc"; run login-messages.sh; expect "exit code 0, the old sshrc has a backup, and SSH shows the login banner"; ok "login messages" '[ $rc = 0 ] && ls "$T"/root/etc/ssh/sshrc.*.bak >/dev/null && grep -q "^Banner .*login-banner.txt$" "$T"/root/etc/ssh/sshd_config.d/*'
run login-messages.sh; expect "exit code 0, and still 1 backup of sshrc"; ok "again: no second backup" '[ $rc = 0 ] && [ "$(ls "$T"/root/etc/ssh/sshrc.*.bak | wc -l)" -eq 1 ]'

#@ login-messages
reset; fake xauth 'echo "xauth $*: $(cat)" >> "$TD/calls"'; for d in localhost:10.0 192.0.2.5:10.0; do echo 'MIT-MAGIC-COOKIE-1 abc' | DISPLAY=$d SSH_CONNECTION=x PATH="$TESTPATH" dash "$SRC/login-summary.sh"; done > "$T/out" 2>&1
expect "the X11 key from sshd reaches xauth, for a local and for another address, and nothing is printed"; ok "login summary keeps X11 forwarding working" '[ ! -s "$T/out" ] && [ "$(paste -sd "|" "$T/calls")" = "xauth -q -: add unix:10.0 MIT-MAGIC-COOKIE-1 abc|xauth -q -: add 192.0.2.5:10.0 MIT-MAGIC-COOKIE-1 abc" ]'

#@ login-messages
# Usage: summary NAME. The log files have one ban and one update error from the last 24 hours, next to older and harmless lines.
reset; L="$T/root/var/log"; mkdir -p "$L/unattended-upgrades"; sed "s#/var/log/#$L/#g" "$SRC/login-summary.sh" > "$T/scripts/login-summary.sh"
printf '%s fail2ban.actions [1]: NOTICE [sshd] %s\n' '2026-12-23 01:00:00,1' 'Ban 192.0.2.1' '2026-12-25 01:00:00,1' 'Ban 192.0.2.2' '2026-12-25 01:00:00,2' 'Restore Ban 192.0.2.3' > "$L/fail2ban.log"
printf '%s\n' '2026-12-25 01:00:00,1 INFO Packages that will be upgraded: libgpg-error0' '2026-12-25 01:00:00,1 ERROR Installing the upgrades failed!' > "$L/unattended-upgrades/unattended-upgrades.log"
fake date 'echo "2026-12-24 12:00:00"'; for c in df free who uptime journalctl; do fake $c :; done; fake fail2ban-client '[ -n "${VIA-}" ] && echo 192.0.2.2'; fake sudo '[ -f "$TD/flag.sudo" ] || exit 1; shift; export VIA=1; "$@"'
summary() { TERM=dumb LOGIN_SUMMARY_FORCE=1 typed login-summary.sh ''; tr -d '\r' < "$T/out" > "$T/$1"; }
fake id 'case $1 in -u) echo 1000;; -un) echo me;; *) echo me adm;; esac'; summary a1; fake id 'case $1 in -u) echo 1000;; *) echo me;; esac'; summary a2; touch "$T/flag.sudo"; summary a3
expect "with the adm group and with sudo that needs no password, 1 ban and 1 update error from the log files. The number of banned addresses is unknown without root. A user who can read no log gets 4 lines that say so, and never an OK"; ok "login summary: log files, and logs it cannot read" 'cat "$T"/a[123] > "$T/out"; [ "$(cat "$T"/a[13] | grep -Ec "ALERT (Fail2Ban +1 ban|Upgrades +1 warn)")" = 4 ] && grep -q "SSH Jail Entries *unknown" "$T/a1" && grep -q "SSH Jail Entries *1$" "$T/a3" && [ "$(grep -c "UNKNOWN .* cannot read the log" "$T/a2")" = 4 ] && ! grep -q " OK " "$T/a2"'

#@ shell-profile
b=; reset; L="$T/root/var/log"; mkdir -p "$L/unattended-upgrades"; fake date 'echo "2026-12-24 12:00:00"'; fake sudo '[ ! -f "$TD/flag.nosudo" ] || exit 1; "$@"'; fake journalctl :
echo '2026-12-25 01:00:00,1 fail2ban.actions [1]: NOTICE [sshd] Ban 192.0.2.2' > "$L/fail2ban.log"; echo '2026-12-25 01:00:00,1 ERROR Installing the upgrades failed!' > "$L/unattended-upgrades/unattended-upgrades.log"
for s in "bash -O expand_aliases" "zsh -f"; do
    rm -f "$T/flag.nosudo"; sed -n '/^alias ssh-review/,/^}/p' "$SRC/${s%% *}rc.${s%% *}" | sed "s#/var/log/#$L/#g" > "$T/reviews"
    for i in ssh fail2ban ufw upgrade; do PATH="$TESTPATH" $s -c '. "$TD/reviews"; eval "$1"' x $i-review 2>&1; done > "$T/out"
    [ "$(grep -c "review entries found" "$T/out")" = 2 ] && grep -q "Ban 192.0.2.2" "$T/out" && grep -q "ERROR Installing" "$T/out" || b="$b $s,"
    touch "$T/flag.nosudo"; PATH="$TESTPATH" $s -c '. "$TD/reviews"; eval fail2ban-review' > "$T/out" 2>&1; [ $? = 1 ] && grep -q "Could not read" "$T/out" && ! grep -q "entries found" "$T/out" || b="$b $s without sudo,"
done
expect "in Bash and zsh, the ban and the update error from the log files are shown, and a log that cannot be read is an error and not an empty result"; ok "review commands read the log files:$b" '[ -z "$b" ]'

#@ quiet-messages
reset; printf 'session optional pam_motd.so motd=x\n# pam_motd.so\n' > "$T/root/etc/pam.d/sshd"; run quiet-messages.sh; run quiet-messages.sh; expect "exit code 0, and the welcome text line has one # in front after two runs"; ok "quiet, twice" '[ $rc = 0 ] && [ "$(head -1 "$T/root/etc/pam.d/sshd")" = "#session optional pam_motd.so motd=x" ]'

#@ quiet-messages
system arch pacman; echo '#%PAM' > "$T/root/etc/pam.d/sshd"; echo 'session optional pam_motd.so' > "$T/root/etc/pam.d/system-login"; run quiet-messages.sh; expect "exit code 0, the welcome text of Arch is off, and the output says there is no package news"; ok "quiet on Arch" '[ $rc = 0 ] && [ "$(cat "$T/root/etc/pam.d/system-login")" = "#session optional pam_motd.so" ] && grep -q "no package news" "$T/out"'

#@ auto-updates
reset; fake systemctl 'echo "systemctl $*" >> "$TD/calls"; [ "$1" != start ] || ls "$TD/root/var/lib/systemd/timers" >> "$TD/calls"'; run auto-updates.sh
a='apt-daily.timer apt-daily-upgrade.timer'; printf '%s\n' "systemctl stop $a" "systemctl daemon-reload" "systemctl enable --quiet $a" "systemctl start $a" stamp-apt-daily-upgrade.timer stamp-apt-daily.timer > "$T/want"
expect "exit code 0, a restart 20 minutes after the update, only when an update needs it, how to stop it, the system name is left for apt to fill in, the updates run at 03:00, both timers catch up after a missed time, and they start with a new stamp, so no update starts now"; ok "updates" '[ $rc = 0 ] && grep -A5 "^systemctl stop" "$T/calls" | cmp - "$T/want" && [ "$(cat "$T"/root/etc/systemd/system/*.timer.d/override.conf | grep -c "^Persistent=true$")" = 2 ] && grep -q "Automatic-Reboot \"true\"" "$T/root/etc/apt/apt.conf.d/52auto-updates" && grep -q "Automatic-Reboot-Time \"+20\"" "$T/root/etc/apt/apt.conf.d/52auto-updates" && grep -q "restarts .20. min after the update has finished, only when an update needs it\." "$T/out" && grep -q "sudo shutdown -c" "$T/out" && grep -q "{distro_id}:" "$T/root/etc/apt/apt.conf.d/52auto-updates" && grep -q "03:00" "$T/root/etc/systemd/system/apt-daily-upgrade.timer.d/override.conf"'

#@ auto-updates
reset; D="$T/root/etc/apt/apt.conf.d/52auto-updates"; TERM=dumb typed auto-updates.sh 'y|1|0|45'; b=$rc$(grep -c "Automatic-Reboot-Time \"+45\"" "$D")$(grep -c "Not a number of minutes: '0'" "$T/out")$(tr -d '\r' < "$T/out" | grep -c '^ *When$'); TERM=dumb typed auto-updates.sh '||'; b=$b$rc$(grep -c "Automatic-Reboot-Time \"+45\"" "$D"); TERM=dumb typed auto-updates.sh 'y|2|25:00|04:10'; b=$b$rc$(grep -c "Automatic-Reboot-Time \"04:10\"" "$D")$(grep -c "Not a time: '25:00'" "$T/out"); typed auto-updates.sh n
expect "exit code 0 four times: a restart 45 minutes after the update, picked from a list with a header, after an error for 0, the same again with only Enter, then one at 04:10, after an error for 25:00, and then no restart and no question about when"; ok "ask: updates and the restart" '[ $b$rc = 0111010110 ] && grep -q "Automatic-Reboot \"false\"" "$D" && ! grep -q "When to restart" "$T/out"'

#@ auto-updates
reset; typed auto-updates.sh '' --defaults --auto-updates-no-reboot; b=$rc$(grep -c "Not asked" "$T/out"); typed auto-updates.sh '' --auto-updates-no-reboot; b=$b$rc$(grep -c "Restart if an update needs it: 'no', from --auto-updates-no-reboot\. Not asked\." "$T/out"); run auto-updates.sh --auto-updates-no-reboot; expect "exit code 0, and automatic restart is off in the update settings. On a terminal, one line says that the option answered the question, and with --defaults there is none"; ok "updates without a restart" '[ $b$rc = 00010 ] && grep -q "Automatic-Reboot \"false\"" "$T/root/etc/apt/apt.conf.d/52auto-updates"'
reset; b=; for a in "after 0" "after 1441" "after 2.5" "after x" "at 24:00" "at 3:45" "at +20" "after 5 --auto-updates-no-reboot" "at 04:00 --auto-updates-no-reboot" "at 04:00 --auto-updates-reboot-after 5"; do run auto-updates.sh --auto-updates-reboot-$a; [ $rc = 1 ] && grep -Eq "ERROR.*(Not a number of minutes: |Not a time: |Use only one of them)" "$T/out" && ! grep -q apt-get "$T/calls" || b="$b $a,"; done
expect "exit code 1 and nothing is installed, for each of 4 bad numbers, 3 bad times and 3 pairs of restart options"; ok "updates: bad restart options. Not refused:$b" '[ -z "$b" ]'

#@ auto-updates
system debian; run auto-updates.sh; b=$rc$(grep -c "origin=Debian,codename=\${distro_codename}-updates" "$T/root/etc/apt/apt.conf.d/52auto-updates"); system kali; run auto-updates.sh; expect "exit code 0 on both, and each names its own updates the way it needs"; ok "updates on Debian and Kali" '[ $b$rc = 010 ] && grep -q "origin=Kali" "$T/root/etc/apt/apt.conf.d/52auto-updates"'
system fedora dnf; mkdir "$T/root/etc/dnf"; echo mine > "$T/root/etc/dnf/automatic.conf"; D="$T/root/etc/dnf/automatic.conf"; run auto-updates.sh; b=$rc$(grep -cx "reboot_command = shutdown -r +20" "$D"); run auto-updates.sh --auto-updates-reboot-after 60
expect "exit code 0, dnf installs updates at 03:00 without a wait of its own, restarts 20 minutes after the update, or 60 with the option for that, and two runs leave one copy of the old settings"; ok "updates on Fedora" '[ $b$rc = 010 ] && grep -q "restarts .60. min after the update has finished" "$T/out" && grep -qx "random_sleep = 0" "$D" && grep -qx "apply_updates = yes" "$D" && grep -qx "reboot = when-needed" "$D" && grep -qx "reboot_command = shutdown -r +60" "$D" && [ "$(cat "$D".*.bak)" = mine ] && grep -q "03:00" "$T/root/etc/systemd/system/dnf5-automatic.timer.d/override.conf" && grep -q "^systemctl enable --quiet dnf5-automatic.timer$" "$T/calls" && [ -f "$T/root/var/lib/systemd/timers/stamp-dnf5-automatic.timer" ]'
system arch pacman; run auto-updates.sh --auto-updates-no-reboot; D="$T/root/etc/systemd/system/auto-updates"; b=$rc$(grep -cx "ExecStart=/usr/bin/pacman -Syu --noconfirm" "$D.service"); run auto-updates.sh; b=$b$rc$(grep -c "pacman -Syu --noconfirm.*shutdown -r +20.$" "$D.service"); run auto-updates.sh --auto-updates-reboot-at 03:45
expect "exit code 0, a timer at 03:00 that catches up after a missed time, no restart line with the option for that, else one for 20 minutes, or for 03:45 with the option for that, and 1 warning about steps by hand"; ok "updates on Arch" '[ $b$rc = 01010 ] && grep -q "03:00" "$D.timer" && grep -q "^ExecStart=/bin/sh -c .*pacman -Syu --noconfirm.*shutdown -r 03:45.$" "$D.service" && [ "$(grep -c "WARN.*step by hand" "$T/out")" = 1 ] && grep -q "^systemctl enable --quiet auto-updates.timer$" "$T/calls" && grep -qx "Persistent=true" "$D.timer" && [ -f "$T/root/var/lib/systemd/timers/stamp-auto-updates.timer" ]'

#@ fail2ban
for p in "rocky yes" "rhel no" "fedora none"; do
    has=${p#* }; system "${p% *}" dnf; echo 'VERSION_ID="9.5"' >> "$T/root/etc/os-release"; [ $has != no ] || fake dnf 'echo "dnf $*" >> "$TD/calls"; [ "$*" != "install -y epel-release" ]'
    case $has in yes) e="install -y epel-release|";; no) e="install -y epel-release|install -y https://dl.fedoraproject.org/pub/epel/epel-release-latest-9.noarch.rpm|";; *) e=;; esac
    run fail2ban.sh; expect "exit code 0, and EPEL comes before Fail2Ban on RHEL-like systems, from its web address when there is no package, and not at all on Fedora"; ok "fail2ban and EPEL on ${p% *}" '[ $rc = 0 ] && [ "$(sed -n "s/^dnf //p" "$T/calls" | grep install | paste -sd "|" -)" = "${e}install -y fail2ban-server nftables python3-systemd" ]'
done

#@ firewall
system rocky dnf; echo 'VERSION_ID="9.5"' >> "$T/root/etc/os-release"; rm "$T"/bin/ufw*; run firewall.sh; expect "EPEL is added, and then UFW is installed"; ok "firewall and EPEL" '[ "$(grep "^dnf install" "$T/calls" | paste -sd "|" -)" = "dnf install -y epel-release|dnf install -y ufw" ]'

#@ remote-desktop
system arch pacman; fake xfce4-session :; touch "$T/flag.ufwon"; run remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0; expect "exit code 1, the failed check names the AUR, and nothing is installed"; ok "rdp stops on Arch" '[ $rc = 1 ] && grep -q "Check failed: .*AUR" "$T/out" && ! grep -q "^pacman" "$T/calls"'

#@ remote-desktop
reset; fake gnome-session :; fake gnome-shell 'echo "GNOME Shell 49.1"'; touch "$T/flag.ufwon"; run remote-desktop.sh --user me --remote-desktop-session gnome --remote-desktop-interface eth0; one=$rc$(grep -c "Check failed: no desktop was found that xRDP can open" "$T/out")$(grep -c apt-get "$T/calls")
fake gnome-shell 'echo "GNOME Shell 48.4"'; run remote-desktop.sh --user me --remote-desktop-session gnome --remote-desktop-interface eth0; expect "exit code 1 and nothing installed with GNOME 49, which has no session for xRDP, and exit code 0 with GNOME 48"; ok "rdp and the GNOME version" '[ $one$rc = 1100 ]'

#@ latest-git
reset; run latest-git.sh; expect "exit code 0, and a package source is added"; ok "latest git" '[ $rc = 0 ] && grep -q "^add-apt-repository " "$T/calls"'
for has in yes no; do
  system debian; echo VERSION_CODENAME=trixie >> "$T/root/etc/os-release"; mkdir -p "$T/root/etc/apt/sources.list.d"; fake apt-cache '[ "$1" = madison ] && [ -f "$TD/flag.bpo" ] && echo " git | 1:2 | http://deb.debian.org/debian trixie-backports/main amd64 Packages"; true'
  [ $has = no ] || touch "$T/flag.bpo"; run latest-git.sh; t="exit code 0, and Git comes from the backports source"; [ $has = yes ] || t="exit code 0, the normal Git is installed, and the backports source is gone again"
  expect "$t"; ok "latest git on Debian, backports have it: $has" '[ $rc = 0 ] && if [ $has = yes ]; then grep -q "^Suites: trixie-backports$" "$T/root/etc/apt/sources.list.d/debian-backports.sources" && grep -q "^apt-get .*install -y -t trixie-backports git$" "$T/calls"; else [ ! -e "$T/root/etc/apt/sources.list.d/debian-backports.sources" ] && grep -q "^apt-get .*install -y git$" "$T/calls"; fi'
done
system rocky dnf; run latest-git.sh; b=$rc$(grep -c "^dnf upgrade -y git$" "$T/calls")$(grep -c "can be behind" "$T/out"); system arch pacman; run latest-git.sh; expect "exit code 0 on both, dnf updates Git and says it can be older, and pacman updates the whole system"; ok "latest git on Rocky and Arch" '[ $b$rc = 0110 ] && grep -q "^pacman -Syu --needed --noconfirm git$" "$T/calls"'

#@ shell-profile
reset; printf 'mine1\n\n# <--Febkosq8 .bashrc - start-->\nold\n# <--Febkosq8 .bashrc - end-->\nmine2\n' > "$B"; run shell-profile.sh; cp "$B" "$T/b1"; run shell-profile.sh
expect "exit code 0, a second run changes nothing, your own lines stay, the old block text is gone, and there is 1 start line and 1 end line"; ok "shell profile" '[ $rc = 0 ] && cmp -s "$B" "$T/b1" && grep -q mine1 "$B" && grep -q mine2 "$B" && ! grep -q "^old$" "$B" && [ "$(grep -c "^# <--Febkosq8 .bashrc - start-->$" "$B")" = 1 ] && [ "$(grep -c "^# <--Febkosq8 .bashrc - end-->$" "$B")" = 1 ]'

#@ shell-profile
reset; printf '# <--Febkosq8 .bashrc - start-->\nkeep me\n' > "$B"; run shell-profile.sh; expect "exit code 1, and the line after a start line with no end line stays"; ok "broken block refused" '[ $rc = 1 ] && grep -q "keep me" "$B"'

#@ shell-profile
system rocky dnf; fake sudo 'echo "sudo $*" >> "$TD/calls"; case "$*" in *autosuggestions*) exit 1;; esac'; run shell-profile.sh --zsh; expect "exit code 0, zsh is installed alone after the plugins fail, a warning says so, and the zsh settings are there"; ok "zsh without its plugins" '[ $rc = 0 ] && grep -qx "sudo dnf install -y zsh" "$T/calls" && grep -q "WARN.*Trying zsh alone" "$T/out" && [ -s "$T/root/home/me/.zshrc" ]'

#@ shell-profile
# Runs only the aup function, loaded twice over an old alias, in Bash and zsh. Each system has one package command. With "fail" that command fails.
b=; : > "$T/all"; xargs=$(command -v xargs); a='sudo env DEBIAN_FRONTEND=noninteractive apt -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold'
apps='sudo snap refresh|flatpak update -y --noninteractive|flatpak uninstall --unused -y --noninteractive|'
for s in "bash -O expand_aliases" "zsh -f"; do
    for i in apt dnf pacman brew "apt fail"; do
        reset; c=${i% *}; fake id 'echo 501'; fake xargs "exec $xargs"' "$@"'; fake sudo 'echo "sudo $*" >> "$TD/calls"; export VIA=1; exec "$@"'; fake snap :
        for n in flatpak "$c"; do fake "$n" '[ -n "${VIA-}" ] || echo "${0##*/} $*" >> "$TD/calls"; [ "$1" != -Qdtq ] || printf "old1\nold2\n"'; done
        [ "$i" = "$c" ] || fake "$c" 'exit 1'
        sed -n '/^unalias aup/,/^}/p' "$SRC/${s%% *}rc.${s%% *}" | sed "s#/var/run/#$T/root/run/#" > "$T/aup"; touch "$T/root/run/reboot-required"
        PATH="$TESTPATH" $s -c 'alias aup=false; . "$TD/aup"; . "$TD/aup"; aup' > "$T/out" 2>&1 </dev/null; rc=$?; cat "$T/out" >> "$T/all"
        case $i in
            apt) want="$a update|$a full-upgrade|$a autoremove|$a autoclean|" ;;
            dnf) want='sudo dnf upgrade --refresh -y|sudo dnf autoremove -y|sudo dnf clean packages|' ;;
            pacman) want='sudo pacman -Syu --noconfirm|pacman -Qdtq|sudo pacman -Rs --noconfirm old1 old2|' ;;
            brew) want='brew update|brew upgrade|brew autoremove|brew cleanup|' ;;
            *) want="$a update|" ;;
        esac
        [ "$(tr '\n' '|' < "$T/calls")" = "$want$apps" ] && grep -q "A restart is needed" "$T/out" || b="$b $s: $i,"
        if [ "$i" = "$c" ]; then [ $rc = 0 ]; else [ $rc = 1 ] && grep -q "Failed: 'package update'$" "$T/out"; fi || b="$b $s: $i result,"
    done
done
cp "$T/all" "$T/out"; echo "$b" >> "$T/out"
expect "in Bash and zsh, the exact update and clean-up commands per package manager, then snap and flatpak, and a line about the restart. When the update fails, the clean-up is left out and the exit code is 1"; ok "aup on every system" '[ -z "$b" ]'

#@ git
reset; run git.sh --git-name 'A B' --git-email a@b.c --git-use-github-ssh; run git.sh --git-name 'A B' --git-email a@b.c --git-use-github-ssh
expect "exit code 0, and exactly 2 GitHub address rules in the Git settings after two runs"; ok "git both addresses, no repeats" '[ $rc = 0 ] && [ "$(HOME=$T/root/home/me git config --global --get-all url.git@github.com:.insteadOf | wc -l)" -eq 2 ]'

#@ gpg git
reset; gpgfake; b=; gitconf() { HOME=$T/root/home/me git config --global "$1"; }; X=--git-add-private-gpg-key
for i in 1 2; do run $G $X "$T/gpg-locked"; [ $rc = 0 ] && [ "$(gitconf user.signingkey) $(gitconf commit.gpgsign)" = "AAAA000000000001 true" ] && grep -q "The key has a password" "$T/out" || b="$b with a password, run $i,"; done
run $G $X "$T/gpg-plain"; [ $rc = 0 ] && [ "$(gitconf user.signingkey)" = AAAA000000000002 ] && ! grep -q "has a password" "$T/out" && grep -q "of 'Plain User <plain@example.com>' is in your keyring.*'01-Jan-2030 00:00:00 UTC'" "$T/out" || b="$b without a password,"
! grep "^gpg .*--import" "$T/calls" | grep -qv -e --batch || b="$b gpg could ask,"
cat "$T/gpg-locked" "$T/gpg-plain" > "$T/gpg-two"; echo text > "$T/gpg-none"; : > "$T/calls"
no() { [ $rc = 1 ] && grep -q "ERROR.*$1" "$T/out" && ! grep -q "gpg --batch --import --" "$T/calls" && [ "$(gitconf user.signingkey)" = AAAA000000000002 ] || b="$b $1,"; }
for i in "public:is a public GPG key" "two:more than one private" "none:no GPG key that gpg can read" "gone:no such private GPG key"; do run $G $X "$T/gpg-${i%%:*}"; no "${i#*:}"; done
run $G $X "$T/gpg-plain" --git-gpg-signing-key AAAA000000000001; no "cannot be used together"
run $G $X -----BEGIN PGP PRIVATE KEY BLOCK----- SECRETPART; no "is not a file"
! grep -rq SECRETPART "$T/out" "$S" || b="$b key shown,"
expect "exit code 0 for a key file with and without a password, also when the key is there already: Git signs with its ID, and gpg can never ask. Exit code 1 and no change for a public key, a file with two keys, one with none, no file, a pasted key and both key options. No line of a key is shown or logged"; ok "git: GPG key from a file:$b" '[ -z "$b" ]'

#@ git
# With the real gpg, in the temp folder only.
if ! type -P gpg >/dev/null; then expect "nothing here. On GitHub, where gpg is there, a throwaway key signs a commit"; ok "git: real GPG signing was NOT tried, as gpg is not on this computer" true; else
    reset; b=; for i in gpg gpg-agent gpgconf gpg-connect-agent; do ln -s "$(type -P $i)" "$T/bin/$i"; done; H="$T/root/home/me"; mkdir -m 700 "$T/root/g"
    mygpg() { env -u GNUPGHOME HOME="$H" gpg --batch "$@"; }
    for i in locked: plain:; do i=${i%:}; pw=; [ $i = plain ] || pw=not-a-secret
        GNUPGHOME=$T/root/g gpg --batch --pinentry-mode loopback --passphrase "$pw" --quick-gen-key "Fake $i <$i@example.com>" ed25519 sign never
        GNUPGHOME=$T/root/g gpg --batch --pinentry-mode loopback --passphrase "$pw" --armor --export-secret-keys "$i@example.com" > "$T/root/$i.asc"
        run $G --git-add-private-gpg-key "$T/root/$i.asc"; [ $rc = 0 ] && [ "$(grep -c "has a password" "$T/out")" = "$([ $i = locked ] && echo 1 || echo 0)" ] || b="$b $i: import,"
        id=$(HOME=$H git config --global user.signingkey); echo x | mygpg --pinentry-mode loopback --passphrase "$pw" -u "$id" -s | mygpg --verify || b="$b $i: signing,"
    done > "$T/a1" 2>&1
    GNUPGHOME=$T/root/g gpg --batch --armor --export plain@example.com > "$T/root/public.asc"; run $G --git-add-private-gpg-key "$T/root/public.asc"; [ $rc = 1 ] && grep -q "is a public GPG key" "$T/out" || b="$b public,"
    (export HOME="$H"; unset GNUPGHOME; git init -q "$T/root/repo" && cd "$T/root/repo" && git commit -q --allow-empty -m x && git verify-commit HEAD) >> "$T/a1" 2>&1 || b="$b commit,"
    for i in "$T/root/g" "$H/.gnupg"; do GNUPGHOME=$i gpgconf --kill gpg-agent; done; cat "$T/a1" >> "$T/out"
    expect "exit code 0 for a throwaway key with and without a password, only the first is said to have one, both sign, a public key is refused, and Git makes a commit whose signature is good"; ok "git: real GPG signing:$b" '[ -z "$b" ]'
fi

#@ tailscale
reset; fake tailscale 'echo "tailscale $*" >> "$TD/calls"; [ "$1" != status ]'; run tailscale.sh --tailscale-routes 10.0.0.0/24,fd00::/64 --tailscale-exit-node; expect "exit code 0, Tailscale signs in, both routes are given to it after that, the forwarding settings file is not empty, and the output says to run firewall.sh"; ok "tailscale" '[ $rc = 0 ] && [ "$(at "tailscale up")" -lt "$(at "tailscale set --advertise-routes=10.0.0.0/24,fd00::/64")" ] && [ -s "$T/root/etc/sysctl.d/99-tailscale.conf" ] && grep -q "Run firewall.sh next" "$T/out"'

#@ tailscale
reset; fake tailscale 'echo "tailscale $*" >> "$TD/calls"; [ "$1" != status ]'; run tailscale.sh --defaults --tailscale-sign-in-later --tailscale-routes 10.0.0.0/24 --tailscale-accept-routes
expect "exit code 0, the service starts, Tailscale is only asked for its status, and the output has the command for later with every setting after the sign-in, and no word about firewall.sh"; ok "tailscale --tailscale-sign-in-later" '[ $rc = 0 ] && grep -qx "systemctl enable --now tailscaled" "$T/calls" && [ "$(grep "^tailscale" "$T/calls")" = "tailscale status" ] && grep -qF "sudo sh -c '"'"'tailscale up && tailscale set --accept-dns=true --accept-routes=true --advertise-routes=10.0.0.0/24 && tailscale set --auto-update=true'"'"'" "$T/out" && ! grep -q "firewall.sh" "$T/out"'

#@ docker
reset; run docker.sh --user me; expect "exit code 0, and the user me joins the docker group"; ok "docker" '[ $rc = 0 ] && grep -q "usermod -aG docker me" "$T/calls"'

#@ cloudflared
reset; mkdir -p "$T/root/usr/share/keyrings" "$T/root/etc/apt/sources.list.d"; run cloudflared.sh; expect "exit code 0"; ok "cloudflared" '[ $rc = 0 ]'

#@ vscode
reset; mkdir -p "$T/root/usr/share/keyrings" "$T/root/etc/apt/sources.list.d"; run vscode.sh; expect "exit code 0, and the package source names its signing key"; ok "vscode" '[ $rc = 0 ] && grep -q "Signed-By" "$T/root/etc/apt/sources.list.d/vscode.sources"'
system arch pacman; run vscode.sh; expect "exit code 0, the package of Arch is installed, and the output says it is the open source build"; ok "vscode on Arch" '[ $rc = 0 ] && grep -q "^pacman -S --needed --noconfirm code$" "$T/calls" && grep -q "open source build" "$T/out"'

#@ remote-desktop
reset; fake xfce4-session :; run remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0; expect "exit code 1, the failed check names UFW, and nothing is installed while the firewall is off"; ok "rdp needs firewall" '[ $rc = 1 ] && grep -q "Check failed: UFW must be on" "$T/out" && ! grep -q apt-get "$T/calls"'
fake ufw 'echo "ufw $*" >> '"$T"'/calls; [ "$1" != status ] || echo "Default: deny (incoming), allow (outgoing)"'; run remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0; expect "exit code 0, port 3389 is opened on eth0, and the session file starts Xfce"; ok "rdp" '[ $rc = 0 ] && grep -q "allow in on eth0 to any port 3389" "$T/calls" && grep -q "exec xfce4-session" "$T/root/home/me/.xsession"'

#@ remote-desktop
reset; fake xfce4-session :; touch "$T/flag.ufwon"; spy; D=$T/root/home/me; echo mine > "$D/.xsession"; chmod 700 "$D/.xsession"; run remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0
expect "exit code 0, the old session file is kept as a backup, the new one has mode 0755, and root itself touches neither"; ok "rdp: the session file is written as the user" '[ $rc = 0 ] && [ "$(cat "$D"/.xsession.*.bak)" = mine ] && grep -q "exec xfce4-session" "$D/.xsession" && [ "$(mode "$D/.xsession")" = 0755 ] && [ ! -s "$T/byroot" ]'

#@ remote-desktop
reset; fake xfce4-session :; touch "$T/flag.ufwon"; printf "ufw allow in on eth9 to any port 3389 proto tcp comment 'fus: Remote Desktop over eth9'\nufw allow in on eth0 to any port 3389 proto tcp comment 'fus: Remote Desktop over eth0'\n" > "$T/flag.added"; run remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0; expect "exit code 0, the old eth9 rule is deleted, and the eth0 rule stays"; ok "rdp removes old interface rule" '[ $rc = 0 ] && grep -q "^ufw delete allow in on eth9 to any port 3389 proto tcp$" "$T/calls" && ! grep -q "delete allow in on eth0" "$T/calls"'

#@ node
reset; nodefake; N="$T/root/home/me"; printf 'mine\n' > "$N/.bashrc"; : > "$N/.zshrc"; run node.sh --node-version 24 --pnpm; cp "$N/.bashrc" "$T/b1"; run node.sh --node-version 24 --pnpm
expect "exit code 0, a second run changes nothing, 1 Node block in the Bash and Zsh files, your own line stays, pnpm is installed, and libatomic is not"; ok "node block, twice" '[ $rc = 0 ] && cmp -s "$N/.bashrc" "$T/b1" && [ "$(grep -c "^# <--Febkosq8 node - start-->$" "$N/.bashrc")" = 1 ] && [ "$(grep -c "^# <--Febkosq8 node - end-->$" "$N/.bashrc")" = 1 ] && [ "$(grep -c "^# <--Febkosq8 node - start-->$" "$N/.zshrc")" = 1 ] && grep -q "^mine$" "$N/.bashrc" && grep -q "npm install -g pnpm@latest$" "$T/calls" && ! grep -q "libatomic" "$T/calls"'

#@ node
reset; nodepackages; run node.sh --defaults --node-version 24
expect "exit code 0, only the 4 packages that match the registry are installed, in their newest versions, one that fails gives a warning, the other 4 are named in a warning, pnpm updates its own, PM2 is set to start at boot again, and the PM2 steps are shown"; ok "node: global packages come along" '[ $rc = 0 ] && [ "$(grep "^npm install" "$T/calls" | LC_ALL=C sort | tr "\n" ,)" = "npm install -g @me/tool@latest,npm install -g bad@latest,npm install -g good@latest,npm install -g pm2@latest," ] && grep -q "WARN.*Could not install .bad." "$T/out" && grep -q "WARN.*do not match the npm registry: .changed., .gone., .linked., .other.\. Add them again yourself" "$T/out" && grep -q "Checking .8. global packages with npm" "$T/out" && ! grep -Eq "npm pack (linked|other)" "$T/calls" && grep -q "^pnpm update --global --latest$" "$T/calls" && [ "$(grep -c "^sudo .*/pm2 startup" "$T/calls")" = 1 ] && grep -q "pm2 kill$" "$T/out"'
reset; nodepackages; typed node.sh 'n||' --node-version 24; one=$rc; cp "$T/out" "$T/a1"; cp "$T/calls" "$T/a2"; : > "$T/calls"; run node.sh --defaults --node-skip-global-packages --pm2
expect "a table and the question with the count, and nothing is installed after a no. With the option to skip them npm is not asked for a list, and --pm2 installs PM2 once"; ok "node: global packages can stay behind" '[ $one$rc = 00 ] && grep -Eq "^  Package +Version now" "$T/a1" && grep -Eq "^  @me/tool +1\.0\.0" "$T/a1" && grep -q "Bring your .4. global packages along, in their newest versions? (Y/n): " "$T/a1" && ! grep -Eq "npm install|pnpm" "$T/a2" && ! grep -Eq "npm (ls|pack)" "$T/calls" && [ "$(grep -c "npm install" "$T/calls")" = 1 ]'
reset; nodepackages; run node.sh --defaults --node-version 24 --pnpm --pm2; one=$rc; cp "$T/out" "$T/a1"; cp "$T/calls" "$T/a2"; : > "$T/flag.nonpm"; run node.sh --defaults --node-version 24
expect "exit code 0, Node.js, npm, pnpm, PM2 and then the other packages are installed in that order, each with a line for its version, and an npm that cannot be updated only gives a warning"; ok "node: newest npm, pnpm and PM2, in order" '[ $one$rc = 00 ] && [ "$(grep -E "^(nvm|npm) install" "$T/a2" | tr "\n" ,)" = "nvm install 24,nvm install-latest-npm,npm install -g pnpm@latest,npm install -g pm2@latest,npm install -g good@latest,npm install -g @me/tool@latest,npm install -g bad@latest," ] && [ "$(sed -n "s/.*\[SUCCESS\].* \(.*\) is now version .v24\.0\.0.\.$/\1/p" "$T/a1" | tr -d "\047" | tr "\n" ,)" = "Node.js,npm,pnpm,pm2,good,@me/tool," ] && ! grep -q "Could not update npm" "$T/a1" && grep -q "WARN.*Could not update npm" "$T/out" && grep -q "npm install -g good@latest" "$T/calls"'

#@ ubuntu-container
# A note that cannot be written must not change anything else.
reset; pve; touch "$T/flag.nonote"; umask 077; run ubuntu-container.sh --defaults $P; umask 022
expect "exit code 0, a warning about the note of container 100, and the output says the container is ready at 10.0.0.5"; ok "note: failed write only warns" '[ $rc = 0 ] && grep -q "\[WARN\].*Could not write the note of container .100." "$T/out" && grep -q "is ready at .10.0.0.5." "$T/out"'
expect "exit code 0, umask 0022 for every create and exec, container 100 is made from the newest long-term Ubuntu with the default options and a host name of ubuntu- and 8 random letters or digits, the template is downloaded, and the container starts"; ok "container defaults" '[ $rc = 0 ] && grep -Eq "pct create 100 .*--hostname ubuntu-[a-z0-9]{8} " "$T/calls" && [ "$(grep -E "^(create|exec) " "$T/umasks" | sort -u | tr "\n" " ")" = "create 0022 exec 0022 " ] && grep -q "pct create 100 local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst .*--rootfs local-lvm:15 .*ip=dhcp .*--unprivileged 1 --features nesting=1 --onboot 1 --ssh-public-keys" "$T/calls" && grep -q "pveam download local ubuntu-24.04" "$T/calls" && grep -q "pct start 100" "$T/calls"'
expect "the 9 default steps run once each, from base-system to auto-updates, in the fixed order"; ok "container steps in order" '[ "$(grep -Eo "setup/[a-z0-9/-]+\.sh" "$T/calls" | tr "\n" " ")" = "setup/base-system.sh setup/create-user.sh setup/harden-ssh.sh setup/firewall.sh setup/fail2ban.sh setup/shell-profile.sh setup/login-messages.sh setup/quiet-messages.sh setup/auto-updates.sh " ]'
expect "the full update of the container comes after the last script, keeps changed settings files and asks nothing, and nothing says that a restart is needed"; ok "container: a full update is the last install step" '[ "$(grep -n "DEBIAN_FRONTEND=noninteractive sh -c for part in update full-upgrade autoremove" "$T/calls" | cut -d: -f1)" -gt "$(grep -n "setup/.*\.sh" "$T/calls" | tail -1 | cut -d: -f1)" ] && grep -q "apt-get -y .*--force-confdef .*--force-confold" "$T/calls" && ! grep -q "pct reboot" "$T/out"'
expect "base-system gets the time zone, create-user the user, the keys of root and sudo without a password, harden-ssh the port and user, and user steps run as me in the home folder of me"; ok "container step options" 'grep -q "base-system.sh --defaults --timezone Europe/London" "$T/calls" && grep -q "create-user.sh --defaults --user me --add-user-public-ssh-keys root --passwordless-sudo$" "$T/calls" && grep -q "harden-ssh.sh --defaults --ssh-port 22 --user me" "$T/calls" && grep -q "runuser -u me -- env HOME=/home/me" "$T/calls"'
reset; pve; run ubuntu-container.sh --defaults $P --no-passwordless-sudo
expect "with the option against it, sudo without a password is on only during the shell-profile step, and the output shows the SSH command"; ok "container temp sudo only around the user step" '[ "$(awk "/NOPASSWD/ { print \"on\" } /rm -f .*99-ubuntu-container-setup/ { print \"off\" } /setup\/(fail2ban|shell-profile|login-messages)\.sh/ { print \"step\" }" "$T/calls" | tr "\n" " ")" = "step on step off step " ] && grep -q "ssh -p 22 me@10.0.0.5" "$T/out"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --docker --tailscale --pnpm --zsh --git-name 'A B' --git-email a@b.c --add-febkosq8-public-ssh-keys --passwordless-sudo --skip firewall --skip fail2ban --cloudflared; note_rows; keylink=github.com/febkosq8/utils-scripts/blob/main/scripts/ssh/ssh-keys.pub
expect "exit code 0, the container gets the Docker and Tailscale settings, every chosen extra runs with its options, the newest Git comes right before the Git settings, the note has the key option and a link to the file with the keys of Febkosq8, the key file on the host is plain text, the summary has the same text, and the skipped steps and the temporary sudo rule are absent"; ok "container extras" '[ $rc = 0 ] && grep -q "nesting=1,keyctl=1" "$T/calls" && grep -q "pct set 100 --dev0 /dev/net/tun" "$T/calls" && grep -q "node.sh --defaults --pnpm$" "$T/calls" && grep -q "shell-profile.sh --defaults --default-zsh" "$T/calls" && grep -q "git.sh --defaults --git-name A B --git-email a@b.c" "$T/calls" && grep -q "create-user.sh .* --add-febkosq8-public-ssh-keys --passwordless-sudo$" "$T/calls" && grep -q -e "--add-febkosq8-public-ssh-keys" "$T/note" && grep -qxF "Public SSH keys: $T/hostkey.pub, <a href=\"https://$keylink\">$keylink</a>" "$T/rows" && grep -q "^  Public SSH keys  *$T/hostkey.pub, $keylink$" "$T/out" && ! grep -Eq "firewall.sh|fail2ban.sh|99-ubuntu" "$T/calls" && grep -q "tailscale.sh --defaults --tailscale-sign-in-later$" "$T/calls" && [ "$(grep -Eo "setup/[a-z-]+\.sh" "$T/calls" | grep -A1 latest-git | tr "\n" " ")" = "setup/latest-git.sh setup/git.sh " ] && grep -q cloudflared.sh "$T/calls"'

#@ ubuntu-container
reset; pve; F="$S/to-do-100.sh"; b=; todo() { : > "$T/calls"; PATH="$TESTPATH" dash "$F" > "$T/out" 2>&1 </dev/null; rc=$?; }
touch "$T/flag.reboot"; run ubuntu-container.sh --defaults $P --no-passwordless-sudo --tailscale --tailscale-routes 192.0.2.0/24 --tailscale-exit-node --tailscale-accept-routes; [ $rc = 0 ] && [ "$(mode "$F")" = 0700 ] && grep -qxF "sh $F" "$T/out" && grep -qxF "sh $F" "$(newest "$S" ubuntu-container)" && ! grep -Eq "tailscale up|-- passwd" "$T/calls" || b="$b made,"
[ "$(grep -c "^pct reboot 100$" "$T/calls")" = 1 ] && [ "$(grep -Eo "Step [4-6] of [56]: (Full|Rest|To)[^.]*" "$T/out" | paste -sd "|" -)" = "Step 4 of 5: Full-update|Step 5 of 6: Restart|Step 6 of 6: To-do script" ] && grep -q "'Restart' finished in" "$T/out" && ! grep -q "to restart container" "$T/out" || b="$b restart,"
[ "$(sed -n "/^=== Run this on host 'proxmox' to finish the setup ===$/,/^==*$/p" "$T/out" | cut -c1-28)" = "$(printf '%s\n' "=== Run this on host 'proxmo" '' "$(echo "sh $F" | cut -c1-28)" '' "It will:" "  1. Sign you in to Tailscal" "  2. Ask you for a new passw" "============================")" ] || b="$b block,"
cp "$T/flag.hostname" "$T/name"; echo other > "$T/flag.hostname"; todo; [ $rc = 1 ] && grep -q "ERROR.*now called 'other'" "$T/out" && ! grep -q "pct exec" "$T/calls" || b="$b other container,"
cp "$T/name" "$T/flag.hostname"; touch "$T/flag.nosign"; todo; [ $rc = 1 ] && grep -qx "pct exec 100 -- passwd me" "$T/calls" && grep -qx "Still left: Tailscale sign-in" "$T/out" && grep -qxF "sh $F" "$T/out" && [ -f "$F" ] && cat -s "$T/out" | cmp -s - "$T/out" || b="$b first run,"
for a in "Script     : to-do-100\.sh" "Version    : $(version_of ubuntu-container.sh)" "State file : $S/to-do-100-.*\.log" "=== To do 1 of 2: Tailscale sign-in ===" ".*\[RUN\] \[to-do-100\] pct exec 100 -- passwd me" ".*Connecting to container '100' (.*" ".*Back on host 'proxmox'\." ".*Failed after .*"; do grep -qx "$a" "$T/out" || b="$b no $a,"; done
rm "$T/flag.nosign"; todo; [ $rc = 0 ] && [ "$(at "pct exec 100 -- tailscale up")" -lt "$(at "pct exec 100 -- tailscale set --auto-update=true")" ] && ! grep -qx "pct exec 100 -- passwd me" "$T/calls" && grep -qx "https://login.tailscale.com/admin/machines" "$T/out" && [ ! -e "$F" ] || b="$b second run,"
for a in --accept-routes=true --advertise-routes=192.0.2.0/24 --advertise-exit-node=true; do [ "$(at "pct exec 100 -- tailscale set $a")" -gt "$(at "pct exec 100 -- tailscale up")" ] || b="$b $a,"; done
expect "the setup restarts the container once as a step after the full update, never signs in or asks for a password, and ends with one block that names the host, has one plain line that runs the to-do script, and then lists what that does. That script starts like every script and shows its commands. It does nothing for a container with another name, goes on after a failed sign-in and says what is left, and does only that the second time, sets the shared networks and the exit node after the sign-in, and removes itself"; ok "container to-do script:$b" '[ -z "$b" ]'

#@ ubuntu-container
# First a restart that fails, with nothing else to do. Then on a terminal, with color, and a password that passwd must read from there.
reset; pve; E=$(printf '\033'); F="$S/to-do-100.sh"; touch "$T/flag.reboot" "$T/flag.noreboot"; run ubuntu-container.sh --defaults $P; one=$rc$(grep -Ec "WARN.*restart of container '100' did not work|^=== Run this on host 'proxmox' to restart container '100' ===$|^pct reboot 100$|is ready at '10.0.0.5'" "$T/out"); [ ! -f "$F" ] || one="$one a file"
rm "$T/flag.noreboot"; aside; NO_COLOR= typed ubuntu-container.sh '' --defaults $P --no-passwordless-sudo; one=$one$rc; tr -d '\r' < "$T/out" > "$T/a1"; L=$(newest "$S" ubuntu-container); rm -f "$T/flag.tty"
echo "exec dash '$F' </dev/tty" > "$T/scripts/to-do-100.sh"; NO_COLOR= typed to-do-100.sh ''; one=$one$rc; tr -d '\r' < "$T/out" > "$T/a2"; M=$(newest "$S" to-do-100); rm "$T/scripts/to-do-100.sh"
expect "exit code 0 three times, a failed restart gives a warning and a block with the command for it after the ready block, but no to-do script, the blocks have a colored title and the command has a color of its own from the first column, passwd gets the terminal itself, and both state files have the blocks without color codes"; ok "color: action blocks and the to-do script" '[ "$one" = 0400 ] && grep -q "^$E\[1m$E\[33m=== Run this on host .proxmox. to finish the setup ===$E\[0m$" "$T/a1" && grep -qF "$E[1m$E[36msh $F$E[0m" "$T/a1" && grep -q "^$E\[1m$E\[32m=== All is done for container .100. ===" "$T/a2" && grep -qx "passwd me" "$T/flag.tty" && grep -q "^=== Run this on host " "$L" && grep -q "^=== Do this now: choose a password for .me. ===$" "$M" && ! grep -q "$E" "$L" "$M"'

#@ harden-ssh firewall ubuntu-container
b=; for a in "harden-ssh.sh --ssh-port 2222 --user me" firewall.sh; do reset; run $a; [ $rc = 0 ] && grep -q "WARN.*Keep this session open" "$T/out" || b="$b alone ${a%% *},"; FEBKOSQ8_STEP=1 run $a; [ $rc = 0 ] && ! grep -q "Keep this session open" "$T/out" || b="$b step ${a%% *},"; done
grep -q 'FEBKOSQ8_STEP=1 sh "$f"' "$T/scripts/ubuntu-container.sh" || b="$b not told,"
expect "a script that runs by itself warns to keep the session open, and one that the Proxmox script runs in a new container does not"; ok "warnings for a logged-in user only in a run alone:$b" '[ -z "$b" ]'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --no-passwordless-sudo --skip firewall --skip shell-profile; b=; grep -Eo "^=== Stage .* ===   Total time: $time_spent$|Step [0-9] of [0-9]: [^.]*\. Total time: $time_spent\.$|This stage has nothing to run\.$|There is nothing to ask in this run\.$" "$T/out" | sed "s/^=== Stage \(.*\) ===.*/\1/; s/Step \(.*\)\. Total time.*/\1/" | paste -sd "|" - > "$T/a1"
echo "1 of 7: Checks|2 of 7: Questions|There is nothing to ask in this run.|3 of 7: Create the container|1 of 5: Template|2 of 5: Container 100|3 of 5: Container start|4 of 5: Network|5 of 5: Curl install|4 of 7: System and user|1 of 2: Base-system|2 of 2: Create-user|5 of 7: Network and security|1 of 2: Harden-ssh|2 of 2: Fail2ban|6 of 7: Tools|This stage has nothing to run.|7 of 7: Finish|1 of 5: Login-messages|2 of 5: Quiet-messages|3 of 5: Auto-updates|4 of 5: Full-update|5 of 5: To-do script" > "$T/want"
[ $rc = 0 ] && diff "$T/want" "$T/a1" >> "$T/out" || b="$b stages,"; [ "$(grep -Ec "Stage [1-7] of 7: .* \($time_spent\) finished\. Total time: $time_spent\.$" "$T/out")" = 6 ] || b="$b ends,"; [ "$(grep -B12 "is ready at" "$T/out" | grep -Ec "^  ([1-7] [A-Z][a-z ]*|Total) +$time_spent$")" = 8 ] || b="$b table,"
expect "exit code 0, all 7 stages in order, with a count of only the steps that run when two are skipped, a line for a stage without steps or questions, an end line for the 6 other stages, and a table with 7 times and the total before the ready block, with only the command for the note and the line about state files between them"; ok "container stages:$b" '[ -z "$b" ]'

#@ ubuntu-container
# The status line, in a terminal of 40 rows and 100 columns. $T/out is what scrolls: the output without the status line.
# A real step takes seconds. The fake Firewall step ends at once, on a busy computer before its status line is drawn, so it lasts until
# the loop of the status line has drawn it and sleeps. The first of the two sleeps can be a late one of the loop before.
b=; for f in done failed; do
    reset; pve; fake sleep 'echo x >> "$TD/naps"; exec '"$SLEEP"' 0.25'; : > "$T/naps"
    fake pct 'case "$*" in "exec "*"/firewall.sh "*) naps=$(wc -l < "$TD/naps"); tries=0; while [ "$(wc -l < "$TD/naps")" -lt $((naps+2)) ] && [ $tries -lt 200 ]; do tries=$((tries+1)); '"$SLEEP"' 0.05; done;; esac; . "$STORE/bin-pve/pct.fake"'
    [ $f = done ] || touch "$T/flag.fail.firewall.sh"
    typed ubuntu-container.sh '' --defaults $P; n=$(wc -l < "$T/naps"); L=$(newest "$S" ubuntu-container); E=$(printf '\033')
    [ "$rc" = "$([ $f = done ] && echo 0 || echo 1)" ] || b="$b $f: exit code $rc,"
    grep -Eq "$E\\[40;1H$E\\[2K Stage 5 of 7: Network and security \\($time_spent\\) \\| Step 2 of 3: Firewall \\| Total $time_spent${E}8" "$T/out.raw" && grep -Eq "$E\\[2K Stage 1 of 7: Checks \\($time_spent\\) \\| Total" "$T/out.raw" || b="$b $f: no status line,"
    ! grep -Eq "=== Stage|Step [0-9] of|Stage [0-9] of 7: .*(finished|\\|)" "$T/out" || b="$b $f: stage lines on the screen,"
    grep -q "'Firewall' failed after '\|'Firewall' finished in '" "$T/out" || b="$b $f: no result,"
    # Each stage that started has an empty line before it, on the screen and in the state file. There are never two in a row. So has
    # each step but the first of a stage, the end of a stage, and what comes after the checks and after a failed step.
    [ -z "$(grep -B1 -E "Step ([2-9]|[0-9]{2}) of |Stage [0-9] of 7: .* finished\." "$L" | grep -Ev "^$|^--$|Step ([2-9]|[0-9]{2}) of |Stage [0-9] of 7: .* finished\.")" ] || b="$b $f: step without an empty line,"
    for a in "Firewall. f[a-z]* " "checks passed\."; do for i in "$L" "$T/out"; do tr -d '\r' < "$i" | grep -A1 "$a" | tail -1 | grep -q '^$' || b="$b $f: nothing after $a in ${i##*/},"; done; done
    s=$(grep -c "=== Stage" "$L"); [ "$(grep -B1 "=== Stage" "$L" | grep -c '^$')" = "$s" ] && tr -d '\r' < "$T/out" | cat -s | cmp -s - <(tr -d '\r' < "$T/out") && cat -s "$L" | cmp -s - "$L" && [ "$(tr -d '\r' < "$T/out" | grep -c '^$')" -ge "$s" ] || b="$b $f: empty lines,"
    ! grep -q "$E" "$L" && grep -q "=== Stage 5 of 7: .*Total time: " "$L" && grep -q "Step 2 of 3: Firewall\. Total time: " "$L" && grep -q "Stage 4 of 7: .*s) finished\." "$L" || b="$b $f: state file,"
    [ "$(tr '\033' '\n' < "$T/out.raw" | grep -E "^\[([0-9]+;[0-9]+)?r" | tail -1 | cut -c1-2)" = "[r" ] || b="$b $f: region left,"
    "$SLEEP" 0.6; [ "$(wc -l < "$T/naps")" = "$n" ] || b="$b $f: loop left,"
done
expect "after a good and a failed run: the status line was on the last row from stage 1 on, the scrolled text has the results but no stage or step line, one empty line comes before each stage and after each step, the checks and a failed step, and never two, the state file has all lines and no escape codes, the whole screen scrolls again, and no loop is left"; ok "container status line:$b" '[ -z "$b" ]'

#@ ubuntu-container
# Errors and debug lines take other ways to the state file. They must not overtake the command before an error, or the empty line after it.
reset; pve; slowline "*firewall.sh*|''"; touch "$T/flag.fail.firewall.sh"; run ubuntu-container.sh --defaults $P; b=
for i in "$T/out" "$(newest "$S" ubuntu-container)"; do awk '/\[RUN\].*firewall\.sh/ { run = 1 } error && NR == error + 1 { good = run_first && $0 == "" } /\[ERROR\].*Firewall. failed/ { error = NR; run_first = run } END { exit !good }' "$i" || b="$b ${i##*/},"; done
expect "exit code 1, and on the screen and in the state file the error of the failed step comes after its command, with an empty line right behind it, also when the copies of the command and of empty lines are slow"; ok "container: an error stays behind the lines before it:$b" '[ $rc = 1 ] && [ -z "$b" ]'

#@ ubuntu-container
# The newest test run on GitHub. Usage: tests_say NAME CODE LINE [ROW]. LINE is on the screen, and ROW in the summary, or no row at all.
reset; pve; b=; tests_say() { [ $rc = "$2" ] && grep -q "$3" "$T/out" && if [ -n "${4-}" ]; then grep -q "^  Script tests  *$4$" "$T/out"; else ! grep -q "^  Script tests" "$T/out"; fi || b="$b $1,"; }
run ubuntu-container.sh --defaults $P; tests_say passed 0 "\[SUCCESS\].*The tests passed for the newest commit on main, 'abc1234'\.$"
runs_answer in_progress null > "$T/flag.runs"; run ubuntu-container.sh --defaults $P; tests_say running 0 "\[WARN\].*still running for the newest commit on main, 'abc1234'\.$" "still running for commit 'abc1234'"
runs_answer completed '"failure"' '\u001b[31mbad' > "$T/flag.runs"; run ubuntu-container.sh --defaults $P; tests_say "odd commit" 0 "\[INFO\].*It is not known if" "not known"; ! grep -q "31mbad" "$T/out" "$(newest "$S" ubuntu-container)" || b="$b outside text,"
rm "$T/flag.runs"; printf 403 > "$T/flag.runs.http"; run ubuntu-container.sh --defaults $P; tests_say "no answer" 0 "\[INFO\].*It is not known if" "not known"; rm "$T/flag.runs.http"
expect "exit code 0 each time. A passed run gives a success line and no row in the summary. One that still runs gives a warning, and no answer or one with an odd commit an info line, each with a row in the summary. Text from outside is not shown"; ok "container: newest test run, passed, running and not known:$b" '[ -z "$b" ]'

#@ ubuntu-container
reset; pve; b=; tests_say() { [ $rc = "$2" ] && grep -q "$3" "$T/out" || b="$b $1,"; }; link="\[WARN\].*The tests failed for the newest commit on main, 'abc1234'\. Details: https://github.com/febkosq8/utils-scripts/actions/runs/123$"
runs_answer completed '"failure"' > "$T/flag.runs"
run ubuntu-container.sh --defaults $P; tests_say "no option" 1 "\[ERROR\].*add --ignore-failed-tests\.$"; ! grep -q "pct create" "$T/calls" || b="$b created,"
run ubuntu-container.sh --defaults $P --ignore-failed-tests; tests_say "option" 0 "$link"; grep -q "^  Script tests  *failed for commit 'abc1234'$" "$T/out" && grep -q "pct create" "$T/calls" && ! grep -q "ignore-failed" "$T/note" || b="$b option result,"
: > "$T/calls"; typed ubuntu-container.sh '' $P; tr -d '\r' < "$T/out" > "$T/a1"; mv "$T/a1" "$T/out"; tests_say "Enter is no" 1 "$link"; grep -q "\[WARN\] \[core\] You stopped this after .*Nothing was created\.$" "$T/out" && ! grep -q "ERROR\|Stage 2" "$T/out" && ! grep -q "pct create" "$T/calls" || b="$b no result,"
runs_answer completed '"cancelled"' > "$T/flag.runs"; typed ubuntu-container.sh $'y|\x03' $P; tests_say "yes" 130 "Continue anyway, although the tests were cancelled for commit 'abc1234'? (y/N): "; grep -q "Tick the scripts\|Scripts to run\|Container ID" "$T/out" || b="$b yes goes on,"
expect "a failed run gives a warning with its web address. Without questions the script then stops with exit code 1 before anything is made and names the option, and with the option it goes on, with a row in the summary and without the option in the note. Enter at the question is a no, which ends the run without an error, and yes goes on to the first question, here for a cancelled run"; ok "container: newest test run failed:$b" '[ -z "$b" ]'

#@ ubuntu-container
# What is on by default, and the option that turns each one off. The host has one address on the bridge and one on its default route.
reset; pve; b=; own() { fake ip 'case "$*" in "route show default") echo "default via 192.0.2.1 dev eno1.5@eno1 proto static";; "-br -4 addr show dev vmbr0") echo "vmbr0 UP 192.0.2.10/24 ";; "-br -4 addr show dev eno1.5") echo "eno1.5@eno1 UP 192.0.2.10/24 192.0.2.140/28 ";; *) exec "$STORE/bin/ip" "$@";; esac'; }
own; run ubuntu-container.sh --defaults $P $O --add-private-ssh-key "$T/hostkey" --fail2ban-never-ban 192.0.2.99 --fail2ban-never-ban 192.0.2.10; one=$rc; note_rows; note_args | paste -sd " " - > "$T/a1"
for a in 'create-user.sh .* --passwordless-sudo' 'fail2ban.sh --defaults --fail2ban-never-ban 192.0.2.10 --fail2ban-never-ban 192.0.2.140 --fail2ban-never-ban 192.0.2.99$' 'docker.sh --defaults --user me$' 'node.sh --defaults --pnpm$' 'shell-profile.sh --defaults --default-zsh$' 'git.sh .* --git-use-github-ssh$' 'auto-updates.sh --defaults$'; do grep -q -e "$a" "$T/calls" || b="$b on: $a,"; done
grep -qxF "Never banned: 192.0.2.10, 192.0.2.140 (this Proxmox host), 192.0.2.99" "$T/rows" && grep -q "<--fail2ban-never-ban> <192.0.2.99> <--docker>" "$T/a1" && ! grep -q "192.0.2.1[04]" "$T/a1" || b="$b never-ban rows,"
: > "$T/calls"; run ubuntu-container.sh --defaults $P $O --add-private-ssh-key "$T/hostkey" --no-passwordless-sudo --no-docker-without-sudo --no-pnpm --no-zsh --no-git-use-github-ssh --no-fail2ban-never-ban-host; one=$one$rc; note_args | paste -sd " " - > "$T/a1"
for a in 'fail2ban.sh --defaults$' 'docker.sh --defaults$' 'node.sh --defaults$' 'shell-profile.sh --defaults$' 'git.sh --defaults --git-name A --git-email a@b.c$'; do grep -q -e "$a" "$T/calls" || b="$b off: $a,"; done; ! grep -q -e --passwordless-sudo "$T/calls" || b="$b off: sudo,"
for a in passwordless-sudo docker-without-sudo pnpm zsh git-use-github-ssh fail2ban-never-ban-host; do grep -q -e "<--no-$a>" "$T/a1" || b="$b note: --no-$a,"; done
: > "$T/calls"; run ubuntu-container.sh --defaults $P $O; one=$one$rc; grep -q "git.sh --defaults --git-name A --git-email a@b.c$" "$T/calls" || b="$b GitHub over SSH without a key,"
: > "$T/calls"; for a in passwordless-sudo docker-without-sudo pnpm zsh git-use-github-ssh; do run ubuntu-container.sh --defaults $P $O --no-$a --$a; [ $rc = 1 ] && grep -q "ERROR.*--$a and --no-$a cannot be used together" "$T/out" && ! grep -q "pct create" "$T/calls" || b="$b both: $a,"; done
expect "exit code 0 for the three good runs. By default these are on: sudo without a password, Docker without sudo, pnpm, zsh, GitHub over SSH when a private key is copied, and no ban for the two addresses of the host, with the given ones on top and no repeats. Each has an option that turns it off, which the note repeats, and both together are an error. Without a private key, GitHub over SSH stays off"; ok "container: on by default, and each option to turn it off:$b" '[ $one = 000 ] && [ -z "$b" ]'

#@ ubuntu-container
# The \1 is a pause, so the status line is drawn while the question waits. Each \2 in $T/a1 is one drawing on the last row.
reset; pve; E=$(printf '\033'); typed ubuntu-container.sh $'|we\1b|\1\e[B\e[A\1|||||||y||30||||||\1 \1 |\x03' $P --no-passwordless-sudo; L=$(newest "$S" ubuntu-container)
sed "s/${E}7$E\\[40;1H$E\\[2K Stage 2 of 7: Questions ([0-9m ]*s) | Total [0-9m ]*s${E}8/$(printf '\002')/g" "$T/out.raw" | tr -d '\r' > "$T/a1"; D=$(printf '\002')
expect "exit code 130, the status line is drawn while a plain question, a list and a checkbox list wait, the answer with a pause in it arrives whole, the lists are redrawn right, and in the end the whole screen scrolls again and the terminal has its old settings. No other guest has a VLAN, so no is the default there, and after a yes the tag is typed and cannot be empty"; ok "ask: container, status line below the questions" '[ $rc = 130 ] && grep -q "==> Use a VLAN for the container? (y/N): " "$T/a1" && grep -q "ERROR.*Give a VLAN tag from 1 to 4094\." "$L" && grep -q "INFO.*VLAN of the container: 30$" "$L" &&grep -Eq "^${D}*==> Host name .*: ${D}*we${D}+b" "$T/a1" && grep -q "Answer to \"Host name\": web (default: ubuntu-[a-z0-9]*)$" "$L" && sed -n "/Ubuntu version of the container$/,/Ubuntu version of the container: /p" "$T/a1" | grep -q "^$D" && sed -n "/Public SSH keys that/,\$p" "$T/a1" | grep -q "^$D" && [ "$(grep -c "$E\[[0-9]*A" "$T/a1")" -ge 4 ] && ! grep -q "$E\[J" "$T/out" && [ "$(tr "\033" "\n" < "$T/out.raw" | grep -E "^\[([0-9]+;[0-9]+)?r" | tail -1 | cut -c1-2)" = "[r" ] && grep -q "TTY SAME" "$T/out" && grep -q "You stopped this with Ctrl-C" "$L"'

#@ ubuntu-container
# Color. A step in the container gets the word that this terminal has it.
reset; pve; E=$(printf '\033'); NO_COLOR= typed ubuntu-container.sh '' --defaults $P; one=$rc; L=$(newest "$S" ubuntu-container); cp "$T/calls" "$T/a1"; cp "$T/out" "$T/a2"; : > "$T/calls"
tr '\033' '\n' < "$T/out.raw" | grep '^\[1;97;44m' > "$T/a3"; typed ubuntu-container.sh '' --defaults $P
expect "exit code 0 twice: with color, the steps are told so, the status line is a colored bar over 99 of the 100 columns, and the state file has no codes. With NO_COLOR there is no color and the steps are not told"; ok "color: Proxmox and the steps in the container" '[ $one$rc = 00 ] && grep -q "m Stage 5 of 7: Network and security (.*  $" "$T/a3" && ! grep -Evq "^.{9} Stage .{92}$" "$T/a3" && grep -q "$E\[34m\[INFO\]$E\[0m \[ubuntu-container\]" "$T/a2" && grep -q "FEBKOSQ8_COLOR=1 sh -c" "$T/a1" && ! grep -q "$E" "$L" && ! grep -q "$E\[[0-9]*m" "$T/out" && ! grep -q FEBKOSQ8_COLOR "$T/calls"'

#@ firewall
reset; E=$(printf '\033'); printf '2: eth1 UP 192.0.2.7/24\n' > /dev/null; NO_COLOR= typed firewall.sh $'\e[B |' ; one=$rc; L=$(newest "$S" firewall); cp "$T/out" "$T/a1"; b=
for a in "$E\[2m\[.* UTC\]$E\[0m $E\[34m\[INFO\]$E\[0m \[firewall\] [A-Za-z]" "$E\[32m\[SUCCESS\]$E\[0m \[" "$E\[36m\[RUN\]$E\[0m \[firewall\] ufw" "^$E\[36m  >$E\[0m \[" "\[$E\[36mx$E\[0m\]" "^        $E\[1m$E\[35m[A-Z].*$E\[0m$" "$E\[1m$E\[36m==>$E\[0m $E\[1mNetwork interfaces to allow SSH on$E\[0m$" "$E\[1m$E\[36m==>$E\[0m $E\[1mPorts .*$E\[0m: " "^$E\[2m\[Up/Down\] .* Accept$E\[0m$"; do tr -d '\r' < "$T/a1" | grep -q -e "$a" || b="$b $a,"; done
: > "$T/calls"; typed firewall.sh $'\e[B |'; for a in "==> Network interfaces to allow SSH on$" "==> Ports .*: "; do tr -d '\r' < "$T/out" | grep -q -e "$a" || b="$b plain $a,"; done; ! grep -q "==>" "$L" || b="$b state file,"; sed "s/$E\[[0-9]*m//g" "$T/a1" | grep -c "$E\[[0-9]*A" > "$T/a2"
run firewall.sh --defaults; FEBKOSQ8_COLOR=1 run firewall.sh --defaults
expect "color on a terminal: the time, the levels, the pointer, a tick, the header in a color of its own, the help lines and the arrow in front of a question. Without color the arrow is there too, and never in the state file. There is none in the state file, with NO_COLOR or in a pipe. A script that is told to use color does so in a pipe, and its own state file has none either"; ok "color: on a terminal only, never in the state file:$b" '[ $one$rc = 00 ] && [ -z "$b" ] && ! grep -q "$E" "$L" && grep -q "$E\[34m\[INFO\]" "$T/out" && ! grep -q "$E" "$(newest "$S" firewall)" && [ "$(cat "$T/a2")" -ge 2 ]'

#@ ubuntu-container
for a in "--defaults --user me" "--defaults --user me --add-file-public-ssh-keys $T/hostkey.pub --id 101" "--user me --add-file-public-ssh-keys $T/hostkey.pub --cores badinput"; do reset; pve; run ubuntu-container.sh $a; expect "exit code 1, and no container is made"; ok "container refuses: $a" '[ $rc = 1 ] && ! grep -q "pct create" "$T/calls"'; done

#@ ubuntu-container
reset; pve; touch "$T/flag.fail.shell-profile.sh"; run ubuntu-container.sh --defaults $P --no-passwordless-sudo; expect "exit code 1, and the temporary sudo rule is removed after shell-profile fails"; ok "container temp sudo removed on failure" '[ $rc = 1 ] && grep -q "rm -f .*99-ubuntu-container-setup" "$T/calls"'

#@ ubuntu-container
reset; pve; fake sleep :; touch "$T/flag.nonet"; run ubuntu-container.sh --defaults $P; expect "exit code 1, a message about no working network, and no setup step runs"; ok "container no network" '[ $rc = 1 ] && grep -q "no working network" "$T/out" && ! grep -q base-system "$T/calls"'

#@ firewall
reset; run firewall.sh; L="$S/$(ls "$S" | grep -E "^firewall-$NAMEPAT$")"; expect "exit code 0 and 1 state file, with title, version, repository, options, user, start, end, exit code 0 and run time"; ok "state: one file per run, header and exit code" '[ $rc = 0 ] && [ "$(logs "$S" firewall)" = 1 ] && [ "$(sed -n 1p "$L")" = "Firewall setup" ] && [ "$(sed -n 2p "$L")" = "firewall.sh $(version_of firewall.sh)" ] && [ "$(sed -n 3p "$L")" = "https://github.com/febkosq8/utils-scripts" ] && grep -q "^Args: <none>$" "$L" && grep -q "^User: me$" "$L" && grep -Eq "^Start: $TIMEPAT$" "$L" && grep -q "^Exit code: 0$" "$L" && grep -Eq "^End: $TIMEPAT$" "$L" && grep -q "^Run time: " "$L"'
expect "the state folder has mode 0700 and the file 0600"; ok "state: folder 0700, file 0600" '[ "$(mode "$S")" = 0700 ] && [ "$(mode "$L")" = 0600 ]'
expect "every line on the screen is also in the state file"; ok "state: holds every line shown on screen" '(while IFS= read -r l; do grep -Fqx -- "$l" "$L" || exit 1; done < "$T/out")'
expect "no DEBUG line on the screen, and at least one in the state file"; ok "DEBUG only in the state file without --verbose" '! grep -q "\[DEBUG\]" "$T/out" && grep -q "\[DEBUG\] \[firewall\]" "$L"'

#@ common firewall
# Links planted in the user's folder must not lead anywhere, so all that writes there must run as that user.
reset; U="$T/root/home/me/.local/state/febkosq8-utils-scripts"; mkdir -p "$U"; echo keep > "$T/victim"; now=$(date +%s)
for i in 0 1 2; do mk_link "$U/firewall-$(stamp_at $((now+i))).log"; done; SUDO_USER=me run firewall.sh; L=$(for f in "$U"/firewall-*.log; do [ -L "$f" ] || echo "$f"; done)
expect "exit code 0, a whole state file with mode 0600 in the home folder of me, nothing in root's, the file behind the planted links is unchanged, and the folder, the file and the copy are made as me"; ok "state: a sudo run writes as the user who called sudo" '[ $rc = 0 ] && [ -f "$L" ] && [ ! -L "$L" ] && [ "$(mode "$L")" = 0600 ] && grep -q "^Exit code: 0$" "$L" && grep -q "\[DEBUG\] \[firewall\]" "$L" && [ ! -e "$S" ] && [ "$(cat "$T/victim")" = keep ] && [ "$(sed -n "s/^setpriv --reuid 1 --regid 1 --init-groups -- \([a-z]*\) .*/\1/p" "$T/calls" | sort -u | tr "\n" " ")" = "mkdir sh tee " ]'

#@ common firewall
# The first folder belongs to the user of this test. A fake ls makes root the owner of the others: safe, and open to everyone.
reset; rm -rf "$T/d"; mkdir "$T/d"; run firewall.sh --state-dir "$T/d"; one=$rc; grep -o '^setpriv .* -- [a-z]*' "$T/calls" | sed 's/.* //' | sort -u | paste -sd ' ' - > "$T/a1"
for i in drwxr-xr-x drwxrwxrwx; do : > "$T/calls"; fake ls "case \$1 in -nd) echo '$i 2 0 0 0 x';; *) exec \$STORE/tools/ls \"\$@\";; esac"; run firewall.sh --state-dir "$T/d"; one=$one$rc; echo "$(grep -c setpriv "$T/calls") $(grep -c '^ufw ' "$T/calls" | sed 's/[1-9][0-9]*/some/')" >> "$T/a1"; done
expect "a folder of a user is written as that user, one only root can change as root, and one that others can change is refused with exit code 1 and the reason before UFW is called"; ok "--state-dir: root writes nothing in a folder of someone else" '[ $one = 001 ] && [ "$(paste -sd "|" "$T/a1")" = "mkdir sh tee|0 some|0 0" ] && grep -q "\[ERROR\] \[core\] Root does not write state files to .*Other users can change " "$T/out"'

#@ common create-user
# The key as the value of a wrong option, as an option of its own, and as the state folder.
reset; rm -f "$T/k2" "$T/k2.pub"; ssh-keygen -q -t ed25519 -N '' -C mine -f "$T/k2"; k=$(cat "$T/k2"); run create-user.sh --user "$k"; one=$rc; grep -h '^Args: ' "$S"/create-user-*.log > "$T/a1"; run create-user.sh --user me "$k"; one=$one$rc; cat "$T/out" >> "$T/a1"; run create-user.sh --user me --state-dir "$(sed 1d "$T/k2")"; one=$one$rc
expect "exit code 1 for all three, the first state file has a mask in place of the key, and no line of the key is on the screen or in a state file"; ok "a private key in the wrong option is shown nowhere" '[ $one = 111 ] && [ "$(head -1 "$T/a1")" = "Args: --user [has a control character]" ] && ! grep -rqFf "$T/k2" "$T/out" "$T/a1" "$S"'
b=; for a in $'BAD\e[31m' $'BAD\r' $'BAD\tx' $'BAD\302\233x'; do for i in --user --state-dir; do run create-user.sh $i "$a"; [ $rc = 1 ] && grep -q "ERROR.*control character" "$T/out" && ! grep -rq BAD "$T/out" "$S" || b="$b $i $(printf %q "$a")"; done; done
run create-user.sh --user $'\303\251\303\233' ; grep -q "control character" "$T/out" && b="$b plain letters"
expect "exit code 1 for an escape, a carriage return, a tab and a control character of two bytes, the value is on no screen and in no state file, and letters with accents are not taken for one"; ok "a control character in an option is refused. Wrong:$b" '[ -z "$b" ] && [ ! -s "$T/calls" ]'

#@ common
# The helper alone, with set -e as in the scripts. The last value tries to fake a log line and to change the terminal.
reset; cat > "$T/helper.sh" <<'EOF'
set -eu
utc_time() { echo now; }
say_as() { printf '[%s] [%s] [%s] %s\n' "$(utc_time)" "$2" "$1" "$3"; }
load_t0=0 state_script=x
. "$1"
echo from-stdin | run cat
run sh -c 'exit 7' || echo "or $?"
if ! run false; then echo not; fi
run printf '%s|' "it's" 'a b' '' '$HOME' >&2
run true "$(printf 'a\n[now] [ERROR] [x] fake')" "$(printf '\033[2J')"
(run sh -c 'exit 5'; echo went-on) || echo "sub $?"
run sh -c 'exit 6'
echo went-on
EOF
fake false 'exit 1'; rc=0; PATH="$TESTPATH" dash "$T/helper.sh" "$SRC/shared/common.sh" > "$T/out" 2> "$T/a2" || rc=$?
cat > "$T/want2" <<'EOF'
[now] [RUN] [x] printf '%s|' 'it'\''s' 'a b' '' '$HOME'
it's|a b||$HOME|
EOF
cat > "$T/want" <<'EOF'
[now] [RUN] [x] cat
from-stdin
[now] [RUN] [x] sh -c 'exit 7'
or 7
[now] [RUN] [x] false
not
[now] [RUN] [x] true '<textWithLineBreaks>' '<textWithLineBreaks>'
[now] [RUN] [x] sh -c 'exit 5'
went-on
[now] [RUN] [x] sh -c 'exit 6'
EOF
expect "exit code 6, each command is shown with quotes where needed right before its output, it gets its input, and its exit code works with set -e, if, ! and ||"; ok "run: shows a command and changes nothing about it" '[ $rc = 6 ] && diff "$T/want" "$T/out" && [ "$(cat "$T/a2")" = "$(cat "$T/want2")" ]'

#@ common questions keys
# One awk reads the shared files, then all scripts. It prints the number of scripts with the loader block, then
# each script with another loader block and each function of a shared file that is written again somewhere. Only say_as is
# there twice on purpose: common.sh has the one with color.
reset; read -r n b <<< "$(cd "$SRC" && awk '
    function file_end() { if (c != "") { n++; if (first == "") first = c; else if (c != first) bad = bad " " file }; c = "" }
    FNR == 1 { file_end(); file = FILENAME }
    /^# <--Febkosq8 loader - start-->$/ { x = 1 }
    x { c = c $0 "\n" }
    /^# <--Febkosq8 loader - end-->$/ { x = 0 }
    /^[a-z_0-9]+\(\)/ { name = $0; sub(/\(.*/, "", name); if (name in shared && name != "say_as") bad = bad " " file ":" name; if (file ~ /^shared/) shared[name] = 1 }
    END { file_end(); print n + 0 bad }' shared/*.sh ./*.sh proxmox/*.sh)"
expect "18 scripts have the loader block, all the same, and no function of a shared file is written a second time"; ok "common: one loader block in all 18 scripts, and no copies of shared functions: $b" '[ -z "$b" ] && [ "$n" = 18 ]'

#@ base-system
reset; fake apt-get 'echo "apt-get said $*"'; run base-system.sh --timezone Europe/London; L=$(newest "$S" base-system); expect "exit code 0, the apt-get update text is on the screen and in the state file, right below the command itself, and the install text is in the state file"; ok "state: command and its output copied" '[ $rc = 0 ] && for f in "$T/out" "$L"; do grep -B1 "^apt-get said .* update$" "$f" | head -1 | grep -Eq "\[RUN\] \[base-system\] env DEBIAN_FRONTEND=noninteractive apt-get .* update$" || exit 1; done && grep -q "^apt-get said .* update$" "$T/out" && grep -q "^apt-get said .* update$" "$L" && grep -q "^apt-get said .* install -y " "$L"'

#@ firewall
reset; run firewall.sh --firewall-interface nope; L=$(newest "$S" firewall); expect "exit code 1, 1 state file with exit code 1 and the error about interface nope, and the failure line is in the file and last on the screen"; ok "state: failed run records the code" '[ $rc = 1 ] && [ "$(logs "$S" firewall)" = 1 ] && grep -q "^Exit code: 1$" "$L" && grep -Eq "\[ERROR\] \[firewall\] .*nope" "$L" && grep -Eq "\[ERROR\] \[core\] Failed after .[0-9]+s., exit code .1.\.$" "$L" && tail -1 "$T/out" | grep -Eq "\[ERROR\] \[core\] Failed after .[0-9]+s., exit code .1.\.$"'

#@ git
reset; env -u SUDO_USER PATH="$TESTPATH" HOME="$T/root/home/me" dash "$T/scripts/git.sh" --git-name x >"$T/so" 2>"$T/se" </dev/null; expect "the ERROR line is only on the error output, and the INFO lines are only on the normal output"; ok "ERROR on stderr, the rest on stdout" 'grep -q "\[ERROR\] \[git\] Give your email" "$T/se" && ! grep -q "\[ERROR\]" "$T/so" && grep -q "\[INFO\] \[core\] State file" "$T/so" && ! grep -q "\[INFO\]" "$T/se"'

#@ firewall
reset; mkdir -p "$S"; for i in 0 1 2 3 4 5 6 7 8 9; do : > "$S/firewall-0${i}-Jan-2020_00-00-00_UTC.log"; touch -t 20200101000$i "$S/firewall-0${i}-Jan-2020_00-00-00_UTC.log"; done; touch -t 202001020000 "$S/firewall-00-Jan-2020_00-00-00_UTC.log"; run firewall.sh
expect "exit code 0, 10 state files are left, and the one with the oldest file time is gone"; ok "state: 11th file leaves the 10 newest by time" '[ $rc = 0 ] && [ "$(logs "$S" firewall)" = 10 ] && [ ! -e "$S/firewall-01-Jan-2020_00-00-00_UTC.log" ] && [ -e "$S/firewall-00-Jan-2020_00-00-00_UTC.log" ] && [ -e "$S/firewall-09-Jan-2020_00-00-00_UTC.log" ]'

#@ git
reset; fake id 'case "$*" in -u) echo 1000;; -un) echo me;; *) :;; esac'; run git.sh --git-name 'A B' --git-email a@b.c; expect "exit code 0, 1 state file in the user's state folder with folder mode 0700, and none in the root folder"; ok "state: user run goes to XDG_STATE_HOME" '[ $rc = 0 ] && [ "$(logs "$T/xdg/febkosq8-utils-scripts" git)" = 1 ] && [ ! -e "$S" ] && [ "$(mode "$T/xdg/febkosq8-utils-scripts")" = 0700 ]'

#@ auto-updates base-system cloudflared create-user docker fail2ban firewall git harden-ssh latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale ubuntu-container vscode
reset; b=
for n in auto-updates base-system cloudflared create-user docker fail2ban firewall git harden-ssh latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale ubuntu-container vscode; do
  run $n.sh --help; [ $rc = 0 ] && grep -q "^Usage: $n.sh " "$T/out" || b="$b $n"; done
expect "exit code 0 and a usage line from all 18 scripts, no state file, and no system command is called"; ok "--help on every script changes nothing:$b" '[ -z "$b" ] && [ ! -e "$S" ] && [ ! -e "$T/xdg" ] && [ ! -s "$T/calls" ]'

#@ firewall
reset; run firewall.sh --state-dir "$T/mystate"; expect "exit code 0, 1 state file and nothing else in the given folder with mode 0700, the output shows that path, and nothing is in the default folder"; ok "--state-dir puts the file there" '[ $rc = 0 ] && grep -Eq "^State file : $T/mystate/firewall-$NAMEPAT$" "$T/out" && [ -f "$(sed -n "s/^State file : //p" "$T/out")" ] && [ "$(logs "$T/mystate" firewall)" = 1 ] && [ "$(ls "$T/mystate" | wc -l)" -eq 1 ] && [ ! -e "$S" ] && [ "$(mode "$T/mystate")" = 0700 ] && grep -q "State file: $T/mystate/firewall-" "$T/out"'

#@ firewall
reset; run firewall.sh --no-state-file; expect "exit code 0, the head says <none>, the next line says the run is not saved, the last line has the run time, and there is no state file or folder"; ok "--no-state-file leaves nothing" '[ $rc = 0 ] && grep -A1 -x "State file : <none>" "$T/out" | tail -1 | grep -Eq "^\[$TIMEPAT\] \[INFO\] \[core\] This run is not saved to a local state file\.$" && tail -1 "$T/out" | grep -Eq "\[SUCCESS\] \[core\] Finished in .[0-9]+s.\.$" && [ ! -e "$S" ] && [ ! -e "$T/xdg" ]'
rm -rf "$T/d"; run firewall.sh --no-state-file --state-dir "$T/d"; one=$rc$(grep -c "\[ERROR\]" "$T/out"); : > "$T/calls"; run firewall.sh --state-dir "$T/d" --no-state-file
expect "exit code 1 and one error in both orders, no folder is made, and no system command is called"; ok "--no-state-file with --state-dir is refused" '[ $one$rc = 111 ] && grep -q "\[ERROR\] \[core\] --no-state-file and --state-dir cannot be used together" "$T/out" && [ ! -e "$T/d" ] && [ ! -e "$S" ] && [ ! -s "$T/calls" ]'
run firewall.sh --firewall-allow-ports --no-state-file; expect "exit code 1, and there is a state file, as the text is the value of another option here"; ok "--no-state-file as a value is not the switch" '[ $rc = 1 ] && [ "$(logs "$S" firewall)" = 1 ]'

#@ auto-updates base-system cloudflared create-user docker fail2ban firewall git harden-ssh latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale ubuntu-container vscode
reset; b=
for n in auto-updates base-system cloudflared create-user docker fail2ban firewall git harden-ssh latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale ubuntu-container vscode; do
  run $n.sh --no-state-file --wrong; [ $rc = 1 ] && grep -q "Unknown option: '--wrong" "$T/out" && tail -1 "$T/out" | grep -Eq "\[ERROR\] \[core\] Failed after '[0-9]+s', exit code '1'\.$" || b="$b $n"; done
expect "all 18 scripts take the switch, refuse only the wrong option next to it, end with the failure line, and leave no state file or folder"; ok "--no-state-file on every script, in a failed run:$b" '[ -z "$b" ] && [ ! -e "$S" ] && [ ! -e "$T/xdg" ]'

#@ git
reset; typed git.sh '||A B|a@b.c|y' --no-state-file; expect "exit code 0, the typed Git name is set, and there is no state file or folder"; ok "--no-state-file with questions" '[ $rc = 0 ] && [ "$(HOME=$T/root/home/me git config --global user.name)" = "A B" ] && [ ! -e "$S" ] && [ ! -e "$T/xdg" ]'

#@ create-user
# The account keeps what usermod sets. The old name has a room and a phone number behind it.
reset; b=; echo 'Old Name,Room 1,123' > "$T/gecos"; names() { grep "^usermod -c " "$T/calls" | paste -sd "|" -; }
fake getent 'case $* in passwd) echo "me:x:1000:1000:$(cat "$TD/gecos"):$TD/root/home/me:/bin/sh";; "passwd "*) echo "$2:x:1000:1000:$(cat "$TD/gecos"):$TD/root/home/$2:/bin/sh";; *) echo "$2:x:9:";; esac'
fake usermod 'echo "usermod $*" >> "$TD/calls"; [ "$1" != -c ] || printf "%s\n" "$2" > "$TD/gecos"'
run create-user.sh --user me; [ $rc = 0 ] && [ -z "$(names)" ] || b="$b without the option,"
for i in 1 2; do run create-user.sh --user me --full-name 'José Ünal 李'; [ $rc = 0 ] || b="$b run $i,"; done; [ "$(names)" = "usermod -c José Ünal 李,Room 1,123 me" ] && grep -q "is 'José Ünal 李' already" "$T/out" || b="$b set once,"
: > "$T/calls"; for i in 'a:b' 'a,b' 'a=b' $'a\nb' $'a\tb' ''; do run create-user.sh --user new --full-name "$i"; [ $rc = 1 ] && grep -q "ERROR" "$T/out" && ! grep -Eq "^user(add|mod)" "$T/calls" || b="$b $(printf %q "$i"),"; done
expect "without the option the full name stays. With it, usermod sets the name once in two runs, with accents and other letters, and what is behind the name stays. A colon, comma, equals sign, line break, tab or empty name gives an error before anything changes"; ok "full name of the account:$b" '[ -z "$b" ]'

#@ ubuntu-container
reset; pve; b=; step() { grep -o "create-user.sh .*" "$T/calls"; : > "$T/calls"; }
run ubuntu-container.sh --defaults $P --git-name 'José Ünal' --git-email a@b.c; [ $rc = 0 ] && step | grep -q -e "--user me --full-name José Ünal --" || b="$b name,"
run ubuntu-container.sh --defaults $P --git-name 'Unal, José' --git-email a@b.c; [ $rc = 0 ] && ! grep -q -e --full-name "$T/calls" && grep -q "INFO.*'me' gets no full name.*'Unal, José'" "$T/out" && grep -q "git.sh .*--git-name Unal, José " "$T/calls" || b="$b comma,"
: > "$T/calls"; run ubuntu-container.sh --defaults $P; [ $rc = 0 ] && step | grep -qv -e --full-name || b="$b without Git,"
expect "exit code 0, and the account in the container gets the Git name as its full name, also with accents. A name with a comma gives one info line and only goes to Git. Without Git there is no full name"; ok "container: full name from Git:$b" '[ -z "$b" ]'

#@ create-user
reset; rm -f "$T/k2" "$T/k2.pub"; ssh-keygen -q -t ed25519 -N '' -C mine -f "$T/k2"; run create-user.sh --user me --add-private-ssh-key $(cat "$T/k2") --no-state-file
expect "exit code 1, no line of the key is on the screen, and there is no state file"; ok "--no-state-file after a pasted private key" '[ $rc = 1 ] && grep -qx "State file : <none>" "$T/out" && ! grep -qFf "$T/k2" "$T/out" && [ ! -e "$S" ]'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P $O --no-passwordless-sudo --no-state-file; note_rows
expect "exit code 0, all 10 root steps and 3 user steps get the switch, the command in the note has it, the note names no log files, nothing is left on the host, and the to-do list has a plain command in place of a file"; ok "container: --no-state-file goes to every step" '[ $rc = 0 ] && grep -qx "pct exec 100 -- passwd me" "$T/out" && ! grep -q "to-do-100" "$T/out" && [ "$(grep -c "setup/.*\.sh .*--no-state-file$" "$T/calls")" = 13 ] && [ "$(grep -c "setup/.*\.sh" "$T/calls")" = 13 ] && note_args | grep -qx "<--no-state-file>" && grep -qx "On the host: <samp>&lt;none&gt;</samp>" "$T/rows" && grep -qx "In the container: <samp>&lt;none&gt;</samp>" "$T/rows" && [ ! -e "$S" ] && [ ! -e "$T/xdg" ]'

#@ firewall
reset; : > "$T/notadir"; run firewall.sh --state-dir "$T/notadir/x"; expect "exit code 1, an error that it cannot write there, and ufw is never called"; ok "--state-dir that cannot be written fails" '[ $rc = 1 ] && grep -Eq "\[ERROR\] \[core\] Cannot write state files to " "$T/out" && ! grep -q "ufw " "$T/calls"'

#@ firewall
for m in 1777; do reset; rm -rf "$T/d"; mkdir "$T/d"; chmod $m "$T/d"; run firewall.sh --state-dir "$T/d"
expect "exit code 0, the folder still has mode $m, and the state file has 0600"; ok "C existing folder keeps $m, file 0600" '[ $rc = 0 ] && [ "$(mode "$T/d")" = $m ] && [ "$(mode "$T"/d/firewall-[0-9]*)" = 0600 ]'; done

#@ git
reset; rm -rf "$T/d"; mkdir "$T/d"; own_fakes; rm "$T/bin/sleep"
for i in 1 2 3; do env -u SUDO_USER PATH="$TESTPATH" HOME="$T/root/home/me" dash "$T/scripts/git.sh" --git-name A --git-email a@b.c --state-dir "$T/d" >"$T/o$i" 2>&1 </dev/null & done; wait; cat "$T"/o[123] > "$T/out"
expect "3 state files, each with 1 exit code line and mode 0600"; ok "E three at once: 3 files, 1 footer each, all 0600" '[ "$(logs "$T/d" git)" = 3 ] && [ "$(grep -c "^Exit code: " "$T"/d/git-[0-9]*.log | grep -c ":1$")" = 3 ] && [ "$(for f in "$T"/d/git-[0-9]*.log; do mode "$f"; done | sort -u)" = 0600 ]'

#@ git
k=link; reset; own_fakes; rm "$T/bin/sleep"; rm -rf "$T/d" "$T/missing"; mkdir "$T/d"; echo keep > "$T/victim"; block mk_$k; before=$(ls "$T/d"); run $G --state-dir "$T/d"; new=$(for f in "$T"/d/git-*.log; do [ -L "$f" ] || echo "${f##*/}"; done)
expect "exit code 0, the file behind the link is unchanged, and the state file is a real file with a name that was free"; ok "E name taken by $k: untouched, next second used" '[ $rc = 0 ] && [ "$(cat "$T/victim")" = keep ] && [ ! -e "$T/missing" ] && [ -f "$T/d/$new" ] && [ ! -L "$T/d/$new" ] && ! echo "$before" | grep -Fqx "$new"'

#@ ubuntu-container
reset; pve; printf '%s\n' "$PUBKEY" > "$T/github"; run ubuntu-container.sh --defaults --user me --github-user https://github.com/some-name/ --add-github-user-public-ssh-keys $O --state-dir "$T/c s"
expect "exit code 0, the container gets the GitHub key, GitHub is read once, create-user copies the keys of root, harden-ssh runs, and the note has the account name"; ok "container GitHub keys: passed on, read once, in the note" '[ $rc = 0 ] && [ "$(cut -d" " -f1,2 "$T/ctkeys")" = "$(echo "$PUBKEY" | cut -d" " -f1,2)" ] && [ "$(grep -c "^https://github.com/some-name.keys$" "$T/calls")" = 1 ] && grep -q "create-user.sh --defaults --user me --full-name A --add-user-public-ssh-keys root --passwordless-sudo --state-dir $T/c s$" "$T/calls" && grep -q harden-ssh.sh "$T/calls" && note_args | paste -sd " " - | grep -q "<--github-user> <some-name> <--add-github-user-public-ssh-keys>"'
expect "exit code 0, all 10 root steps get the state folder, and the 3 user steps run without it"; ok "D root steps get --state-dir, user steps do not" '[ $rc = 0 ] && [ "$(grep -c "setup/.*--state-dir $T/c s" "$T/calls")" = 10 ] && [ "$(grep -Ec "setup/(shell-profile|git|node)\.sh" "$T/calls")" = 3 ] && ! grep -E "setup/(shell-profile|git|node)\.sh" "$T/calls" | grep -q state-dir'

#@ base-system
reset; own_fakes; rm -f "$T/bin"/*; : > "$T/out"
for c in apt apt-get dnf pacman ufw systemctl sudo sshd useradd usermod passwd docker curl install; do ! PATH="$TESTPATH" type -P "$c" >> "$T/out"; done
expect "none of 14 system commands, such as apt-get and sudo, is found once the fakes are gone"; ok "no real system command can be reached" '[ ! -s "$T/out" ]'

#@ firewall
reset; run firewall.sh; expect "exit code 0, port 22 is opened on eth0, and there is no rule for Tailscale"; ok "firewall default" '[ $rc = 0 ] && grep -q "ufw allow in on eth0 to any port 22 " "$T/calls" && ! grep -q tailscale0 "$T/calls"'
expect "the first allow rule comes before the firewall is turned on"; ok "ssh allowed before enable" '[ "$(grep -n "ufw allow in" "$T/calls" | head -1 | cut -d: -f1)" -lt "$(grep -n "force enable" "$T/calls" | cut -d: -f1)" ]'
expect "exit code 0, incoming is blocked and outgoing allowed before the firewall turns on, and no other default is set"; ok "firewall blocks incoming, before it turns on" '[ $rc = 0 ] && [ "$(at "ufw default deny incoming")" -lt "$(at "ufw --force enable")" ] && [ "$(at "ufw default allow outgoing")" -lt "$(at "ufw --force enable")" ] && [ "$(grep -c "^ufw default " "$T/calls")" = 2 ]'
expect "the SSH rule for eth0 is for TCP port 22, and the firewall service is enabled"; ok "firewall opens SSH for TCP only, starts at boot" 'grep -qx "ufw allow in on eth0 to any port 22 proto tcp comment fus: SSH over eth0 on port 22" "$T/calls" && grep -qx "systemctl enable --quiet ufw.service" "$T/calls"'

#@ harden-ssh
reset; run harden-ssh.sh --ssh-port 2222 --user me
b=; for l in 'PermitRootLogin no' 'PermitEmptyPasswords no' 'PubkeyAuthentication yes' 'PasswordAuthentication no' 'KbdInteractiveAuthentication no' 'DisableForwarding no' 'X11Forwarding no' 'MaxAuthTries 3' 'AllowUsers me'; do grep -qx "$l" "$C" || b="$b, $l"; done
expect "all 9 login limits are in the settings file, such as no root login and no passwords"; ok "harden sets every option. Missing: ${b#, }" '[ -z "$b" ]'
expect "the real sshd finds no error in the settings"; ok "sshd accepts the file harden writes" '"$STORE/bin/sshd" -t'

#@ harden-ssh
reset; limits() { run harden-ssh.sh --ssh-port 2222 --user me "$@"; echo "$rc $(grep -E "^(DisableForwarding|X11Forwarding|MaxAuthTries) " "$C" | cut -d" " -f2 | paste -sd , -)"; }
{ limits --ssh-max-login-tries 10 --ssh-block-forwarding; limits --ssh-allow-x11-forwarding; limits; for a in "--ssh-max-login-tries 0" "--ssh-max-login-tries 11" "--ssh-block-forwarding --ssh-allow-x11-forwarding"; do limits $a; done; } > "$T/a1"
printf '%s\n' '0 yes,no,10' '0 no,yes,3' '0 no,no,3' '1 no,no,3' '1 no,no,3' '1 no,no,3' > "$T/want"
expect "each flag sets its own value, a rerun without them goes back to the defaults, and 0 tries, 11 tries and both forwarding flags together are refused with the old settings kept"; ok "tries and forwarding flags" 'diff "$T/want" "$T/a1" >> "$T/out" && grep -q "ERROR.*cannot be used with --ssh-allow-x11-forwarding" "$T/out"'

#@ harden-ssh
for l in 'PermitRootLogin yes' 'PasswordAuthentication yes' 'KbdInteractiveAuthentication yes'; do
    reset; echo "$l" > "$T/new"; cat "$T/root/etc/ssh/sshd_config" >> "$T/new"; cp "$T/new" "$T/root/etc/ssh/sshd_config"; run harden-ssh.sh --ssh-port 2222 --user me
    expect "exit code 1, no new settings file, a message that another setting overrides it, and SSH does not restart"; ok "harden refuses an earlier line: $l" '[ $rc = 1 ] && [ ! -f "$C" ] && grep -q "Another SSH setting overrides" "$T/out" && ! grep -q restart "$T/calls"'; done

#@ harden-ssh
# Usage: logins FLAGS... Runs with the flags and prints the three login settings it wrote.
reset; H=$T/root/home/root/.ssh; mkdir -p "$H"; echo "$PUBKEY" > "$H/authorized_keys"
logins() { run harden-ssh.sh --ssh-port 2222 --user me "$@"; echo "$rc $(grep -E "^(PermitRootLogin|PasswordAuthentication|KbdInteractiveAuthentication|AllowUsers) " "$C" | cut -d" " -f2- | paste -sd , -) $(grep -c "WARN.*try passwords" "$T/out")"; }
{ logins; logins --ssh-allow-root-login; logins --ssh-allow-password-login; logins --ssh-allow-root-login --ssh-allow-password-login; logins; } > "$T/a1"
printf '%s\n' '0 no,no,no,me 0' '0 prohibit-password,no,no,root me 0' '0 no,yes,no,me 1' '0 yes,yes,no,root me 1' '0 no,no,no,me 0' > "$T/want"
expect "both logins are off without flags, root alone needs a key, passwords alone leave root out, both flags let root use a password, one warning when passwords are on, and a rerun without flags turns both off"; ok "login flags: none, each alone, both, and off again" 'diff "$T/want" "$T/a1" >> "$T/out"'

#@ harden-ssh
reset; fake passwd 'echo "$2 L x"'; b=; H=$T/root/home/root/.ssh; mkdir -p "$H"; : > "$T/root/home/me/.ssh/authorized_keys"; echo "no-pty,command=\"echo Please log in as ubuntu\" $PUBKEY" > "$H/authorized_keys"
for a in "--user me --ssh-allow-password-login" "--user ubuntu --ssh-allow-root-login" "--user ubuntu --ssh-allow-root-login --ssh-allow-password-login" "--user me"; do run harden-ssh.sh --ssh-port 2222 $a; [ $rc = 1 ] && [ ! -f "$C" ] && grep -q "ERROR.*no SSH key in" "$T/out" || b="$b $a,"; done
fake passwd 'echo "$2 P x"'; run harden-ssh.sh --ssh-port 2222 --user me --ssh-allow-password-login; [ $rc = 0 ] || b="$b password only,"
expect "exit code 1 and no new settings for me or root with neither a key nor a password, also when root has a key that only shows a message. With a password and the flag, me is accepted"; ok "login flags: nobody is locked out:$b" '[ -z "$b" ]'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --dns 1.1.1.1 --firewall-allow-ports 80,51820/udp --fail2ban-never-ban 10.0.0.0/8 --fail2ban-never-ban fd00::1 --fail2ban-ban-after-failed-logins 5 --fail2ban-ban-duration 7d --firewall-interface eth0 --firewall-forward-tailscale --ssh-max-login-tries 5 --ssh-allow-x11-forwarding --tailscale --tailscale-routes 192.0.2.0/24 --auto-updates-reboot-at 04:30 --docker --docker-without-sudo --pnpm --node-version 'lts/*' --git-name A --git-email a@b.c --git-use-github-ssh; note_rows; note_args > "$T/a1"; b=
for a in 'pct create .* --nameserver 1.1.1.1' 'harden-ssh.sh --defaults --ssh-port 22 --user me --ssh-max-login-tries 5 --ssh-allow-x11-forwarding$' 'tailscale.sh --defaults --tailscale-routes 192.0.2.0/24 --tailscale-sign-in-later$' 'firewall.sh --defaults --firewall-allow-ports 80,51820/udp --firewall-interface eth0 --firewall-forward-tailscale$' 'fail2ban.sh --defaults --fail2ban-ban-after-failed-logins 5 --fail2ban-ban-duration 7d --fail2ban-never-ban 10.0.0.0/8 --fail2ban-never-ban fd00::1$' 'auto-updates.sh --defaults --auto-updates-reboot-at 04:30$' 'docker.sh --defaults --user me$' 'node.sh --defaults --node-version lts/[*] --pnpm$' 'git.sh --defaults --git-name A --git-email a@b.c --git-use-github-ssh$'; do grep -q -e "$a" "$T/calls" || b="$b $a,"; done
for a in 'DNS server:1.1.1.1' 'Extra ports:80, 51820/udp' 'Never banned:10.0.0.0/8, fd00::1' 'Update restart:at 04:30, only when an update needs it' 'Login tries:5' 'X11 forwarding:yes' 'SSH allowed on:eth0' 'Main network:open to Tailscale devices' 'Ban after:5 failed logins' 'Ban time:7d' 'Shared networks:192.0.2.0/24' 'Docker no sudo:me' 'Node.js version:lts/*' 'GitHub over SSH:yes'; do grep -qxF "${a%%:*}: ${a#*:}" "$T/rows" && grep -qxF "$(printf '  %-16s %s' "${a%%:*}" "${a#*:}")" "$T/out" || b="$b $a,"; done
for a in --dns --firewall-allow-ports --firewall-interface --firewall-forward-tailscale --fail2ban-never-ban --fail2ban-ban-after-failed-logins --fail2ban-ban-duration --ssh-max-login-tries --ssh-allow-x11-forwarding --tailscale-routes --auto-updates-reboot-at --docker-without-sudo --node-version --git-use-github-ssh; do grep -qxF -e "<$a>" "$T/a1" || b="$b $a,"; done
expect "exit code 0, each step and pct create gets its value, and the summary, the note and its command show them all"; ok "container options for the steps: passed on and shown. Missing:$b" '[ $rc = 0 ] && [ -z "$b" ]'
: > "$T/calls"; b=; for a in --docker-without-sudo "--node-version 24" --git-use-github-ssh "--firewall-allow-ports 80 --skip firewall" "--fail2ban-never-ban 1.2.3.4 --skip fail2ban" "--auto-updates-reboot-at 04:30 --skip auto-updates" "--tailscale-routes 192.0.2.0/24" "--dns abc" "--firewall-allow-ports 80,0" "--fail2ban-never-ban abc" "--auto-updates-reboot-at 25:00" "--auto-updates-reboot-after 0" "--node --node-version abc" "--tailscale --firewall-interface tailscale0"; do run ubuntu-container.sh --defaults $P $a; [ $rc = 1 ] && grep -Eq -e "ERROR.*(${a%% *} needs|Not an? |SSH must stay open)" "$T/out" && ! grep -q "pct create" "$T/calls" || b="$b $a,"; done
expect "exit code 1, an error and no container, for each of 7 options without their step, 6 bad values, and a firewall that would close SSH on the main network"; ok "container options for the steps: refused when they cannot work:$b" '[ -z "$b" ]'
: > "$T/calls"; b=; for a in "--auto-updates-reboot-at 04:30 --auto-updates-reboot-after 30" "--auto-updates-reboot-after 30 --auto-updates-no-reboot" "--auto-updates-reboot-at 04:30 --auto-updates-no-reboot"; do run ubuntu-container.sh --defaults $P $a; [ $rc = 1 ] && grep -q "ERROR.*cannot be used together" "$T/out" && ! grep -q "pct create" "$T/calls" || b="$b $a,"; done
reset; pve; run ubuntu-container.sh --defaults $P --auto-updates-reboot-after 30; note_rows; note_args > "$T/a1"
expect "exit code 1 and no container for two restart options together. Alone, the minutes reach the step, the summary, the note and its command"; ok "container restart options: only one, and the minutes are passed on:$b" '[ -z "$b" ] && [ $rc = 0 ] && grep -q "auto-updates.sh --defaults --auto-updates-reboot-after 30$" "$T/calls" && grep -qxF "Update restart: 30 minutes after the update, only when an update needs it" "$T/rows" && grep -q "Update restart  *30 minutes after the update, only when an update needs it$" "$T/out" && grep -qxF -e "<--auto-updates-reboot-after>" "$T/a1" && grep -qxF "<30>" "$T/a1"'

#@ create-user ubuntu-container
# An account named for Git must never let its owner log in.
reset; pve; echo "$PUBKEY" > "$T/github"; printf '{"login":"octocat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$T/flag.profile"
run ubuntu-container.sh --defaults --user me --skip harden-ssh --github-user octocat; one=$rc; grep -c "octocat.keys\|create-user.sh .*-keys\|pct create .*--ssh-public-keys" "$T/calls" > "$T/a1"; grep -c "git.sh --defaults --git-name The Octocat --git-email o@b.c$" "$T/calls" >> "$T/a1"
run ubuntu-container.sh --defaults --user me --add-github-user-public-ssh-keys; one=$one$rc; grep -c "ERROR.*--github-user" "$T/out" >> "$T/a1"
: > "$T/calls"; for a in "--github-user octocat" --add-github-user-public-ssh-keys; do run create-user.sh --user me $a; one=$one$rc; grep -c "ERROR.*needs.*--\(add-\)*github-user" "$T/out" >> "$T/a1"; done
expect "the container is made with that name in Git and no login key, and exit code 1 for the switch without an account in both scripts, and for create-user with only the account"; ok "GitHub user: the name alone never adds a login key" '[ $one = 0111 ] && [ "$(paste -sd " " "$T/a1")" = "0 1 1 1 1" ] && [ ! -s "$T/calls" ]'

#@ git
reset; printf '{"login":"octocat","id":583231,"name":"The Octocat","email":null}' > "$T/flag.profile"; gitconf() { HOME=$T/root/home/me git config --global "$1"; }
run git.sh --defaults --github-user https://github.com/octocat; one="$rc $(gitconf user.name) $(gitconf user.email)"; run git.sh --defaults --github-user octocat --git-name Al; one="$one, $rc $(gitconf user.name)"
rm "$T/flag.profile"; run git.sh --defaults --github-user octocat; expect "Git gets the public name and the noreply address, a given name wins, and exit code 1 with the old settings kept when GitHub cannot be read"; ok "git: name and email from the GitHub user" '[ "$one, $rc" = "0 The Octocat 583231+octocat@users.noreply.github.com, 0 Al, 1" ] && [ "$(gitconf user.name)" = Al ] && grep -q "ERROR.*.octocat. was not read" "$T/out"'

#@ ubuntu-container
reset; pve; run ubuntu-container.sh --defaults $P --ssh-allow-root-login --ssh-allow-password-login --passwordless-sudo; note_rows; note_args > "$T/a1"; one=$rc
expect "exit code 0, harden-ssh gets both flags, the note and its command show them, and the to-do list has a password for me and for root"; ok "container login flags: passed on and shown" '[ $rc = 0 ] && grep -q "harden-ssh.sh --defaults --ssh-port 22 --user me --ssh-allow-root-login --ssh-allow-password-login$" "$T/calls" && grep -qx "Root login: with a key or a password" "$T/rows" && grep -qx "Password login: yes" "$T/rows" && grep -qx -e "<--ssh-allow-root-login>" "$T/a1" && grep -qx -e "<--ssh-allow-password-login>" "$T/a1" && grep -q "^  1\. Ask you for a new password for .me.\. It is needed for .password logins.$" "$T/out" && grep -q "^  2\. Ask you for a new password for root\. " "$T/out"'
: > "$T/calls"; b=; for a in "$P --ssh-allow-password-login --skip harden-ssh" "$P --ssh-port 2222 --skip harden-ssh" "--user me --add-febkosq8-public-ssh-keys --ssh-allow-root-login" "--user sudo --add-febkosq8-public-ssh-keys"; do run ubuntu-container.sh --defaults $a; [ $rc = 1 ] && grep -Eq "ERROR.*(needs the harden-ssh step|root needs an SSH key|The system itself uses the name)" "$T/out" && ! grep -q "pct create" "$T/calls" || b="$b $a,"; done
expect "exit code 1 and no container, for a flag without the harden-ssh step, for root login when root gets no key, and for a user name of the system"; ok "container login flags: refused when they cannot work:$b" '[ -z "$b" ]'

#@ fail2ban
reset; run fail2ban.sh; b=
for l in 'enabled = true' 'port = 22' 'backend = systemd' 'ignoreip = 127.0.0.1/8 ::1 100.64.0.0/10' 'bantime = 1h' 'findtime = 10m' 'maxretry = 3' 'banaction = nftables-multiport'; do grep -qxF "$l" "$F" || b="$b, $l"; done
expect "all 8 settings are in the file, such as 3 tries in 10 minutes and a ban of 1 hour"; ok "fail2ban sets every option. Missing: ${b#, }" '[ -z "$b" ]'
expect "the fail2ban service is enabled and restarted"; ok "fail2ban starts now and at boot" 'grep -qx "systemctl enable --quiet fail2ban" "$T/calls" && grep -qx "systemctl restart fail2ban" "$T/calls"'

#@ remote-desktop
reset; fake xfce4-session :; touch "$T/flag.ufwon"; run remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0
expect "exit code 0, and the only allow rule is TCP port 3389 on eth0"; ok "rdp opens TCP on one interface only" '[ $rc = 0 ] && [ "$(grep "^ufw .*allow" "$T/calls")" = "ufw allow in on eth0 to any port 3389 proto tcp comment fus: Remote Desktop over eth0" ]'
fake ufw 'echo "ufw $*" >> "$TD/calls"; [ "$1" != status ] || echo "Default: allow (incoming), allow (outgoing)"'; : > "$T/calls"; run remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0
expect "exit code 1, no port is opened, and nothing is installed"; ok "rdp refuses a firewall that allows incoming" '[ $rc = 1 ] && ! grep -Eq "ufw allow|apt-get" "$T/calls"'

#@ create-user
reset; mkdir -p "$T/root/home/new/.ssh"; echo "ssh-ed25519 AAAAold old" > "$K"; chmod 666 "$K"; spy; run create-user.sh --user new --add-user-public-ssh-keys ubuntu
expect "exit code 0, 3 keys in the file, and the old key is one of them"; ok "create user keeps the keys that were there" '[ $rc = 0 ] && [ "$(wc -l < "$K")" -eq 3 ] && grep -qx "ssh-ed25519 AAAAold old" "$K"'
expect "mode 0700 for the .ssh folder, 0600 for the key file and 0440 for the sudo rule"; ok "create user: file modes" '[ "$(mode "$T/root/home/new/.ssh")" = 0700 ] && [ "$(mode "$K")" = 0600 ] && [ "$(mode "$T/root/etc/sudoers.d/90-new")" = 0440 ]'
expect "the .ssh folder and the key file are read and written as the new user and never as root, and root owns the sudo rule"; ok "create user: file owners" '[ ! -s "$T/byroot" ] && grep -q "^runuser -u new -- .*/new/.ssh$" "$T/calls" && grep -q "^runuser -u new -- .*/authorized_keys 600$" "$T/calls" && grep -q "^install -m 440 -o root -g root .*/90-new$" "$T/calls"'

#@ create-user
reset; fake visudo 'exit 1'; run create-user.sh --user new; expect "exit code 1, and no sudo rule file after visudo rejects it"; ok "create user: bad sudo rule not installed" '[ $rc = 1 ] && [ ! -e "$T/root/etc/sudoers.d/90-new" ]'
reset; run create-user.sh --user root; expect "exit code 1, and no system command is called"; ok "create user refuses root" '[ $rc = 1 ] && [ ! -s "$T/calls" ]'

#@ harden-ssh
reset; typed harden-ssh.sh $'99999|2222|| \e[B |15|6||y';expect "an error for port 99999 and for 15 tries, then exit code 0 with port 2222, 6 tries, X11 forwarding and the users me and ubuntu in the settings"; ok "ask: harden, bad port and tries asked again" 'grep -q "ERROR.*Not a number of login tries: .15.\." "$T/out" && grep -q "^MaxAuthTries 6$" "$C" && grep -q "^X11Forwarding yes$" "$C" && grep -q "^DisableForwarding no$" "$C" && grep -q "ERROR.*Not a valid port: .99999.\." "$T/out" && [ $rc = 0 ] && grep -q "^AllowUsers me ubuntu$" "$C" && grep -q "^Port 2222" "$C"'

#@ create-user
reset; mkdir -p "$T/root/home/new"; printf '%s\n' "$PUBKEY" > "$T/web"; typed create-user.sh $'\e[B\e[B |http://keys.example/k|https://keys.example/k|||||' --user new; expect "exit code 0, an error for the http address, a question before the key is added, and with only Enter no key and no sudo without a password"; ok "ask: create user, no is the default" '[ $rc = 0 ] && ! grep -q NOPASSWD "$T/root/etc/sudoers.d/90-new" && grep -q "ERROR.*must start with https" "$T/out" && grep -q "Add this SSH key from .https://keys.example/k.? (y/N)" "$T/out" && [ ! -e "$K" ]'

#@ create-user
reset; typed create-user.sh ' ||' --user me
expect "exit code 0, the list names the only other user with a key, and ticking that row adds that key without asking which user"; ok "ask: create user, one user to copy from" '[ $rc = 0 ] && grep -q "\[ \] user  *Lets in whoever logs in as .ubuntu." "$T/out" && grep -q "Copy the SSH keys of: ubuntu. There is no other choice" "$T/out" && grep -q "User .me. has SSH keys already" "$T/out" && grep -q AAAAother "$T/root/home/me/.ssh/authorized_keys"'

#@ harden-ssh
reset; run harden-ssh.sh --ssh-port 2222 --user me --ssh-max-login-tries 6 --ssh-allow-x11-forwarding; one=$rc; cp "$C" "$T/a1"; : > "$T/root/home/ubuntu/.ssh/authorized_keys"; typed harden-ssh.sh '||||'; one=$one$rc; cp "$C" "$T/a2"; cp "$T/out" "$T/a3"
rm "$C"; echo 'Port 2200' >> "$T/root/etc/ssh/sshd_config"; typed harden-ssh.sh '|' --ssh-allow-x11-forwarding
expect "exit code 0, the option for X11 forwarding also answers the question about blocking it, and only Enter keeps the settings of the earlier run. Root without a key, the only user with a key, and a port that another file sets are told and not asked"; ok "ask: harden, a rerun and answers that are known" '[ $one$rc = 000 ] && cmp "$T/a1" "$T/a2" && grep -q "SSH port to use. Enter keeps the one it uses now \[2222\]: " "$T/a3" && grep -q "Root login stays off" "$T/a3" && ! grep -q "Let root log in" "$T/a3" && grep -q "User .me. may log in, as the only one" "$T/a3" && grep -q "SSH stays on port .2200." "$T/out" && ! grep -q "SSH port to use" "$T/out" && [ "$(grep -Ec "INFO.* (Block forwarding: .no.|X11 forwarding: .yes.), from --ssh-allow-x11-forwarding\. Not asked\." "$T/out")" = 2 ]'

#@ harden-ssh
reset; : > "$T/root/home/ubuntu/.ssh/authorized_keys"; SUDO_USER=ubuntu typed harden-ssh.sh '|| |||'
expect "exit code 0, a warning that ubuntu, who runs this without a key, will not be able to log in, and the only user with a key is asked about and not picked"; ok "ask: harden, the user who runs it would be locked out" '[ $rc = 0 ] && grep -q "WARN.*You run this as .ubuntu., who will not be able to log in over SSH" "$T/out" && grep -q "\[ \] me " "$T/out" && ! grep -q "as the only one" "$T/out" && grep -q "^AllowUsers me$" "$C"'

#@ firewall fail2ban tailscale remote-desktop
reset; b=; touch "$T/flag.ts"; printf "ufw allow in on eth0 to any port %s comment 'fus: Extra port %s over eth0'\n" '80 proto tcp' 80/tcp '51820 proto udp' 51820/udp > "$T/flag.added"; echo "ufw route allow in on tailscale0 out on eth0 comment 'fus: Forward Tailscale to eth0'" >> "$T/flag.added"
typed firewall.sh '||'; [ $rc = 0 ] && grep -q "ufw allow in on eth0 to any port 80 proto tcp" "$T/calls" && grep -q "ufw allow in on eth0 to any port 51820 proto udp" "$T/calls" && grep -q "ufw route allow" "$T/calls" || b="$b firewall,"
: > "$T/calls"; typed firewall.sh '|none|n'; [ $rc = 0 ] && ! grep -Eq "ufw allow .* port (80|51820)|ufw route allow" "$T/calls" || b="$b firewall none,"
rm "$T"/flag.*; fake ip 'case "$*" in "route show default") echo "default via 192.0.2.1 dev eth0";; "-br addr show") echo "eth0 UP 192.0.2.5/24";; *tailscale0) exit 1;; esac'; typed firewall.sh ''; [ $rc = 0 ] && grep -q "SSH is allowed on .eth0., the only network interface" "$T/out" && grep -q "ufw allow in on eth0 to any port 22 " "$T/calls" || b="$b one interface,"
run fail2ban.sh --fail2ban-never-ban 192.0.2.7 --fail2ban-ban-after-failed-logins 5 --fail2ban-ban-duration 2h; cp "$F" "$T/a1"; typed fail2ban.sh '||'; cmp "$F" "$T/a1" || b="$b fail2ban,"; typed fail2ban.sh 'none||'; ! grep -q "192.0.2.7" "$F" && grep -qx "maxretry = 5" "$F" || b="$b fail2ban none,"
fake tailscale 'echo "tailscale $*" >> "$TD/calls"; [ "$1" != debug ] || printf "{\n\t\"RouteAll\": true,\n\t\"AdvertiseRoutes\": [\n\t\t\"192.0.2.0/24\",\n\t\t\"0.0.0.0/0\",\n\t\t\"::/0\"\n\t],\n\t\"Hostname\": \"a\"\n}\n"'
typed tailscale.sh ''; [ $rc = 0 ] && grep -q "shares now \[192.0.2.0/24\]: " "$T/out" && grep -q "advertise-routes=192.0.2.0/24$" "$T/calls" && ! grep -Eq "exit node\?|devices share\?" "$T/out" || b="$b tailscale,"
fake xfce4-session :; fake ufw 'echo "ufw $*" >> "$TD/calls"; case $1 in status) echo "Default: deny (incoming), allow (outgoing)";; show) echo "ufw allow in on eth0 to any port 3389 proto tcp comment '"'fus: Remote Desktop over eth0'"'";; esac'
typed remote-desktop.sh '' --user me; [ $rc = 0 ] && grep -q "Desktop to open: xfce. There is no other choice" "$T/out" && grep -q "allow in on eth0 to any port 3389" "$T/calls" || b="$b remote desktop,"
expect "only Enter keeps the ports, addresses, times, networks and interface of the earlier run, none clears a list, and what is on already or has one answer is not asked"; ok "ask: network scripts, a rerun and answers that are known:$b" '[ -z "$b" ]'

#@ git node docker
reset; b=; printf '{"login":"octocat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$T/flag.profile"
typed git.sh '|y' --github-user octocat; [ $rc = 0 ] && [ "$(grep -Ec "INFO.* (GitHub profile to import: 'octocat'|Name for your commits: 'The Octocat'|Email for your commits: 'o@b.c'), from --github-user\. Not asked\." "$T/out")" = 3 ] && ! grep -q "==> .*for your commits" "$T/out" || b="$b git,"
typed git.sh '||'; [ $rc = 0 ] && grep -q "for your commits \[The Octocat\]: " "$T/out" && grep -q "SSH for every GitHub address already" "$T/out" || b="$b git again,"
fake getent 'case "$*" in "group docker") echo docker:x:9:root,me,ubuntu;; passwd) for u in root me ubuntu; do echo "$u:x:1000:1000::/home/$u:/bin/sh"; done;; *) echo "$2:x:1:1::$TD/root/home/$2:/bin/sh";; esac'; typed docker.sh ''; [ $rc = 0 ] && grep -q "without sudo already: root,me,ubuntu" "$T/out" && grep -q "<none>. There is no other choice" "$T/out" || b="$b docker,"
reset; nodepackages; mkdir -p "$T/root/home/me/.nvm/alias"; echo 22 > "$T/root/home/me/.nvm/alias/default"; typed node.sh '||'; [ $rc = 0 ] && grep -q "^nvm install 22$" "$T/calls" && grep -q "PM2 is one of your global packages" "$T/out" && [ "$(grep -c "npm install -g pm2@latest" "$T/calls")" = 1 ] || b="$b node,"
expect "the name and email of the GitHub option, SSH for GitHub, the users with Docker and a package that comes along are told and not asked, and Enter keeps the Node.js version of the earlier run"; ok "ask: developer tools, a rerun and answers that are known:$b" '[ -z "$b" ]'

#@ firewall
reset; touch "$T/flag.ts"; typed firewall.sh ' |80,abc|80|dawda|y'; expect "an error for a bad port and for a bad yes or no answer, then exit code 0, port 80 is open, no rule for the unticked eth0, and a forward rule"; ok "ask: firewall, unticked with keys" 'grep -q "ERROR.*Not a port: .abc" "$T/out" && grep -q "ufw allow in on tailscale0 to any port 80 proto tcp" "$T/calls" && grep -q "ERROR.*y for yes" "$T/out" && [ $rc = 0 ] && ! grep -q "allow in on eth0 to" "$T/calls" && grep -q "route allow" "$T/calls"'

#@ firewall
reset; typed firewall.sh $'\x03'; expect "exit code 130, a last line that says Ctrl-C and not Failed, the terminal settings are as before, the cursor is visible again, and ufw only showed its rules"; ok "ask: Ctrl-C in a table puts the terminal back" '[ $rc = 130 ] && grep -Eq "\[WARN\] \[core\] You stopped this with Ctrl-C after .[0-9]+s.\.\s*$" "$T/out" && ! grep -q Failed "$T/out" && grep -q "^TTY SAME" "$T/out" && grep -qF "[?25h" "$T/out" && ! grep ufw "$T/calls" | grep -qvx "ufw show added"'
reset; TERM=dumb typed firewall.sh '9|1 2||'; expect "exit code 0, an error for number 9, no rule for eth0, and a rule for eth1"; ok "ask: firewall, numbers on a simple terminal" '[ $rc = 0 ] && grep -q "ERROR.*numbers from 1 to .2." "$T/out" && ! grep -q "allow in on eth0" "$T/calls" && grep -q "allow in on eth1" "$T/calls"'

#@ fail2ban
reset; typed fail2ban.sh $'\x03'; L=$(newest "$S" fail2ban); expect "exit code 130, no settings are written, and the state file has exit code 130 and a last line that says Ctrl-C and not Failed"; ok "ask: Ctrl-C at a question" '[ $rc = 130 ] && [ ! -e "$F" ] && grep -q "^Exit code: 130$" "$L" && grep -Eq "\[WARN\] \[core\] You stopped this with Ctrl-C after .[0-9]+s.\.$" "$L" && ! grep -q Failed "$L" "$T/out"'
reset; typed fail2ban.sh '192.0.2.7|0|5|2h'; expect "exit code 0, an error for 0 failed logins, and the three answers are in the settings"; ok "ask: fail2ban" '[ $rc = 0 ] && grep -q "ERROR.*Not a number of failed logins: .0.\." "$T/out" && grep -q "^ignoreip = .* 192.0.2.7$" "$F" && grep -qx "maxretry = 5" "$F" && grep -qx "bantime = 2h" "$F"'

#@ tailscale
# A slow copy to the state file must not let a question overtake what was printed before it.
reset; slowtee 0.3; fake tailscale 'echo "tailscale $*" >> "$TD/calls"'; typed tailscale.sh '10.0.0.0/33|10.0.0.0/24,fd00::/129|10.0.0.0/24|y|y'; expect "exit code 0, an error for each of the 2 bad ranges, and Tailscale accepts routes"; ok "ask: tailscale, slow copy" '[ $rc = 0 ] && [ "$(grep -Ec "ERROR.*range: .(10.0.0.0/33|fd00::/129).\." "$T/out")" = 2 ] && grep -q "accept-routes=true" "$T/calls"'

#@ shell-profile
reset; typed shell-profile.sh 'y|y'; one=$rc$(grep -c "usermod -s" "$T/calls"); : > "$T/calls"; fake getent 'echo "$2:x:1:1::$TD/root/home/$2:/bin/zsh"'; typed shell-profile.sh ''
expect "exit code 0, the Zsh settings file is not empty, and the default shell is changed. On a rerun, Enter keeps zsh, and the default shell is not asked"; ok "ask: shell" '[ $one$rc = 010 ] && [ -s "$T/root/home/me/.zshrc" ] && grep -q "as you type (Y/n): " "$T/out" && grep -q "zsh is your default shell already" "$T/out" && ! grep -q "usermod -s" "$T/calls"'

#@ git
reset; gpgfake; typed git.sh $'|\e[B|'"$T/gpg-public|$T/gpg-plain|A B|"$'\e[B'"|dwa|a@b.c|y"; expect "exit code 0, and the Git name is A B, as typed. A public GPG key is asked again, and the private one signs"; ok "ask: git" '[ $rc = 0 ] && [ "$(HOME=$T/root/home/me git config --global user.name)" = "A B" ] && grep -q "is a public GPG key" "$T/out" && [ "$(HOME=$T/root/home/me git config --global user.signingkey)" = AAAA000000000002 ]'

#@ docker
reset; Q="User who may run Docker without sudo. This gives them root power"; typed docker.sh ''; one=$rc$(grep -c "usermod" "$T/calls"); grep -q "> <none> (default)  *<none>  *<none>" "$T/out" && grep -q "INFO.*${Q%%. *}: <none>" "$T/out" || one=bad
typed docker.sh $'\e[B\e[B'; one=$one$rc; grep -q "usermod -aG docker me$" "$T/calls" && grep -q "INFO.*${Q%%. *}: me" "$T/out" && grep -q "^TTY SAME" "$T/out" || one=bad; : > "$T/calls"
TERM=dumb typed docker.sh '9|3'; one=$one$rc; grep -q "ERROR.*from 1 to '4', not '9'" "$T/out" && grep -q "usermod -aG docker me$" "$T/calls" || one=bad
# A table: a header, and rows with a text of their own. No script is needed for it, only the shared file.
cat > "$T/scripts/table.sh" <<'EOF'
state_flush() { :; }; state_end() { :; }; debug() { :; }; log() { echo "$*"; }; defaults=0; . "$TD/scripts/shared/questions.sh"
printf '\nState file : none\n'; choose Disk b "$(printf 'a\tone   1 GB\nb\ttwo   22 GB\nother\tAnother disk')" 'NAME  SIZE'; echo "got $answer"
tick_at=0 tick_width=23 tick_side=6 tick_max=0 choose_default=2; choose_rows; tick_width=9999 list_head=; choose_rows
for i in 1 2; do tick Disks '' "$(printf 'a  1 GB\nb  22 GB')" check_anything 'NAME  SIZE'; echo "ticked $i: $answer"; done
EOF
typed table.sh $'\e[A|A|a\e[BC '; tr -d '\r' < "$T/out" > "$T/a1"; TERM=dumb typed table.sh '|all||all|none|2|'; tr -d '\r' < "$T/out" > "$T/a2"; rm "$T/scripts/table.sh"
expect "exit code 0 three times: Enter takes the default, arrow keys and Enter another one, and a simple terminal asks for the number, with an error for number 9. A table shows its header and texts in both kinds of list, is redrawn in full, and gives the value. The default has its mark behind the first column, with the columns lined up, also when it goes on in the next line to fit, and at the end of the row in a list without a header. In a tick list, one key or word ticks all and another clears all, and the cursor stays"; ok "ask: one entry from a list, and from a table" '[ $one = 0000 ] && [ "$(grep -ho "ticked [12]: .*" "$T/a1" "$T/a2" | paste -sd , -)" = "ticked 1: a b,ticked 2: b,ticked 1: a b,ticked 2: b" ] && grep -A1 "^\[Up/Down\] Move   \[Space\] Select   \[Enter\] Accept$" "$T/a1" | grep -q "^\[A\] Select all   \[C\] Clear all selection$" && grep -q "^\[Up/Down\] Move   \[Enter\] Accept$" "$T/a1" && grep -A4 "^    NAME           SIZE$" "$T/a1" | paste -sd "|" - | grep -qF "|    one            1 GB|  > two (default)  22 GB|    Another disk|[Up/Down] Move   [Enter] Accept" && grep -q "$(printf "\033\[5A\033\[5M")    NAME           SIZE$" "$T/a1" && grep -q "^got a$" "$T/a1" && [ "$(grep -A8 "^got b$" "$T/a2" | paste -sd "|" -)" = "got b|     NAME       SIZE|  1) one        1 GB|  2) two        22 GB|     (default)|  3) Another disk|  1) one   1 GB|  2) two   22 GB (default)|  3) Another disk" ] && grep -A3 "^     NAME           SIZE$" "$T/a2" | grep -q "^  2) two (default)  22 GB$"'

#@ common
reset; cat > "$T/scripts/cells.sh" <<'EOF'
state_flush() { :; }; state_end() { :; }; debug() { :; }; defaults=0; . "$TD/scripts/shared/questions.sh"; printf '\nState file : none\n'
table_rows 'Setting|Now|What it does' "$(printf 'Host\t192.0.2.10, 192.0.2.140, 192.0.2.77\tNever banned\nEmail\t12345678+octocat@users.noreply.github.com\tPublic. Links commits to you')"
tick Cells Host "$table_body" check_anything "$table_head" '' Email
EOF
PTY_COLUMNS=60 typed cells.sh $'\e[B '; tr -d '\r' < "$T/out" | sed "s/$(printf '\033')[^A-Zhl]*[A-Zhl]//g" | grep -v TTY | tail -8 > "$T/a1"; rm "$T/scripts/cells.sh"
printf '%s\n' '           Setting  Now                    What it does' '    [on]   Host     192.0.2.10,            Never banned' '                    192.0.2.140,' '                    192.0.2.77' > "$T/want"; printf '%s\n' 'keep uses the value shown. edit asks for another one.' '[Up/Down] Move   [Space] Switch   [Enter] Accept' > "$T/new"
expect "each long value goes on below itself in its own column, with one address on each line, the help lines are below the rows, and a redraw takes out all lines of the table and the help"; ok "table: a long value stays in its column" 'head -4 "$T/a1" | diff "$T/want" - >> "$T/out" && tail -2 "$T/a1" | diff "$T/new" - >> "$T/out" && grep -q "$(printf "\033\[8A")" "$T/out"'

#@ ubuntu-container
reset; pve; touch "$T/flag.usb"; printf "NAME SIZE\nusb:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst 1MB\n" > "$T/flag.on.usb"; echo "local:vztmpl/ubuntu-24.10-standard_24.10-0_amd64.tar.zst 1MB" > "$T/flag.on.local"
# Three guests have a VLAN on the chosen bridge. The other cards must not show: another bridge, a snapshot and no VLAN.
mkdir -p "$T"/root/etc/pve/{lxc,qemu-server} "$T/root/run/qemu-server"; : > "$T/root/run/qemu-server/204.pid"; echo 'Port 2222' >> "$T/root/etc/ssh/sshd_config"
printf 'hostname: na\033[31mme1\nnet0: name=eth0,bridge=vmbr1,ip=dhcp,tag=10\nnet1: name=eth1,bridge=vmbr0,tag=11\n[snap]\nnet0: name=eth0,bridge=vmbr1,tag=12\n' > "$T/root/etc/pve/lxc/1010.conf"
printf 'ipconfig0: ip=192.0.2.60/24,gw=192.0.2.1\nname: name2\nnet0: virtio=02:00:00:00:00:03,bridge=vmbr1,firewall=1,tag=50\n' > "$T/root/etc/pve/qemu-server/203.conf"
printf 'agent: 1\nname: name3\nnet0: virtio=02:00:00:00:00:0A,bridge=vmbr1,tag=50\n' > "$T/root/etc/pve/qemu-server/204.conf"; printf 'name: plain\nnet0: virtio=02:00:00:00:00:05,bridge=vmbr1\n' > "$T/root/etc/pve/qemu-server/205.conf"
fake lxc-info 'echo 4242'; fake nsenter 'echo "2: eth0    inet 192.0.2.11/24 brd 192.0.2.255 scope global eth0"'
# 1010 runs, 203 is off and is the one that changed last, and Proxmox does not name 204.
touch -t 202601010000 "$T"/root/etc/pve/*/*.conf; touch -t 202601020000 "$T/root/etc/pve/qemu-server/203.conf"
fake qm 'if [ "$1" = list ]; then printf "      VMID NAME                 STATUS     MEM(MB)    BOOTDISK(GB) PID\n       203 name2                stopped    2048              32.00 0\n"; exit; fi; for i in "02:00:00:00:00:0b 192.0.2.99" "02:00:00:00:00:0a 192.0.2.61"; do printf "   {\n      \"hardware-address\" : \"%s\",\n      \"ip-addresses\" : [\n         {\n            \"ip-address\" : \"%s\"\n         }\n      ]\n   },\n" $i; done'
typed ubuntu-container.sh "101||web|9|1||badinput|4|||"$'\e[B'"||\$|n|\$|y||192.168.1.9/24|192.168.1.9||dawda||||me|"$'\e[B \e[B\e[B\e[B\e[B\e[B\e[B \e[B\e[B \e[B ||'" |$T/hostkey.pub||n||"$'\e[B\e[B \e[B |\e[B|11|5|||\e[B '"||Alex||a@b.c|||"
expect "exit code 0, and one error for each of the 7 bad answers"; ok "ask: container, bad answers asked again" '[ $rc = 0 ] && [ "$(grep -Ec "\[ERROR\].*(101. is already|cores: .badinput|gateway cannot be the address|not .dawda|needs an SSH key|login tries: .11|needs an email)" "$T/out")" = 7 ]'
tr -d '\r' < "$T/out" > "$T/a1"; printf '%s\n' '    VLAN          Used by           State    IP          Type' '  > 50 (default)  VM 203 name2      Stopped  192.0.2.60  Static' '    10            CT 1010 na31mme1  Running  192.0.2.11  DHCP' '    50            VM 204 name3      Unknown  192.0.2.61  Unknown' '    Other         <none>            <none>   <none>      <none>' > "$T/want"
expect "yes is the default for a VLAN, and after going back to say no there is none, until it is answered again. A table shows the VLAN, state and address of each guest on the bridge, the one that changed last first and picked by Enter, then by VLAN, the log has the VLAN, and the other lists are tables too, with the type of a storage, the guests on a bridge and the SSH port of the host"; ok "ask: container, VLANs, storages, bridges and SSH port of this host" '[ "$(grep -o "==> Use a VLAN for the container? (.*$" "$T/a1" | cut -d" " -f8- | paste -sd , -)" = "(Y/n): ,(Y/n): n,(y/N): y" ] && grep -A5 "==> VLAN of the container$" "$T/a1" | sed -n 2,6p | cmp - "$T/want" && [ "$(grep -o "INFO.*VLAN of the container: .*" "$T/a1" | sed "s/.*: //" | paste -sd , -)" = "<none>,50" ] &&grep -A1 "^    Port   *Used by$" "$T/a1" | grep -q "^  > 22 (default)  Standard port$" && grep -q "^    2222          This machine (.proxmox.)$" "$T/a1" && grep -A1 "^    Storage  *Type  *Free / Total$" "$T/a1" | grep -q "^    local  *dir  *<none>$" && grep -A1 "^    Bridge  *Address  *Used by$" "$T/a1" | grep -q "^  > vmbr0 (default)  *<none>  *1 guest$" && grep -q "^    vmbr1  *192.0.2.5/24  *4 guests$" "$T/a1" && grep -q "Source  *What it adds$" "$T/a1"'
expect "one list of the scripts, then a numbered table for each ticked script that has settings, in order, with what is set now, on for a setting that is on, keep for a value that is used and edit for one that is asked, no option names, and the two values asked right after the SSH table"; ok "ask: container, one settings table per script" '[ "$(sed "s/$(printf "\033")\[?25[hl]//g" "$T/a1" | grep -Eo "^==> (Scripts to run|[A-Z][A-Za-z0-9. ]* settings \([0-9] of [0-9]\)|SSH port|Login tries per)" | cut -c5- | uniq | paste -sd "|" -)" = "Scripts to run|SSH settings (1 of 7)|SSH port|Login tries per|Fail2Ban settings (2 of 7)|Docker settings (3 of 7)|Node.js settings (4 of 7)|Git settings (5 of 7)|Shell settings (6 of 7)|Automatic update settings (7 of 7)" ] && grep -q "^ *Script  *What it does$" "$T/a1" && grep -q "^ *Setting  *Now  *What it does$" "$T/a1" && grep -q "^    \[keep\] Login tries  *3  *Wrong tries" "$T/a1" && grep -q "^  > \[edit\] Login tries  *3  *Wrong tries" "$T/a1" && grep -q "^  > \[on\]   Restart if needed  *On  *If an update needs it" "$T/a1" && grep -q "^    \[keep\] At a set time  *<none>  " "$T/a1" && ! grep -Eq "^ *>? *\[[a-z ]*\] .*--" "$T/a1"'
expect "a table shows which version is long-term and that its template is on usb, an older build does not count as downloaded, the table is in the state file, and usb is used without a question, so nothing is downloaded"; ok "ask: container, table of Ubuntu versions" 'grep -A3 "Ubuntu version of the container$" "$T/a1" | grep -q "^    Version          LTS  Template$" && grep -A1 "^  > 24.04 (default)  Yes  Downloaded on .usb.$" "$T/a1" | grep -q "^    24.10            No   Needs download$" && grep -q "INFO.*The template is already downloaded on .usb.\.$" "$T/a1" && ! grep -q "Storage to download the Ubuntu template to" "$T/a1" && grep -q "^24.04    Yes  Downloaded on .usb.$" "$(newest "$S" ubuntu-container)" && grep -q "Ubuntu version of the container: 24.04$" "$T/a1" && ! grep -q "pveam download" "$T/calls"'
expect "the container is made with the typed answers, only the ticked steps run, in order and with their options, and the password for me is left for the to-do list"; ok "ask: container, numbers and ticks used" 'grep -q "pct create 100 usb:vztmpl/ubuntu-24.04.*--hostname web .*--cores 4 .*--rootfs local:15 --net0 name=eth0,bridge=vmbr1,ip=192.168.1.9/24,gw=192.168.1.1,tag=50 --unprivileged 1" "$T/calls" && [ "$(grep -Eo "setup/[a-z0-9/-]+\.sh" "$T/calls" | sed "s#.*/##" | tr "\n" " ")" = "base-system.sh create-user.sh latest-git.sh git.sh harden-ssh.sh fail2ban.sh shell-profile.sh docker.sh node.sh login-messages.sh quiet-messages.sh auto-updates.sh " ] && grep -q "node.sh --defaults$" "$T/calls" && grep -q "harden-ssh.sh --defaults --ssh-port 2222" "$T/calls" && grep -q "git.sh --defaults --git-name Alex" "$T/calls" && ! grep -q -e "-- passwd" "$T/calls" && grep -q "Ask you for a new password for .me.\." "$T/out"'
# The questions take a while, so a time taken after them would not match the state file's name.
note_args > "$T/a1"; time=$(sed -n 's/^<div>Made \(.*\) by .*/\1/p' "$T/note"); made=$(echo "$time" | tr ' :' '_-')
expect "the command in the note has exactly the options that match the answers, without the fixed address and its gateway, the time in the note is a full UTC time, and a state file with that time exists"; ok "note: every answer is in the command, and the time is the state file's" '[ "$(paste -sd " " "$T/a1")" = "<--defaults> <--user> <me> <--hostname> <web> <--ubuntu> <24.04> <--template-storage> <usb> <--storage> <local> <--disk> <15> <--cores> <4> <--memory> <2048> <--swap> <1024> <--bridge> <vmbr1> <--vlan> <50> <--start-on-boot> <--add-file-public-ssh-keys> <$T/hostkey.pub> <--no-passwordless-sudo> <--timezone> <Europe/London> <--ssh-port> <2222> <--ssh-max-login-tries> <5> <--skip> <firewall> <--docker> <--docker-without-sudo> <--node> <--no-pnpm> <--zsh> <--git> <--git-name> <Alex> <--git-email> <a@b.c> <--no-git-use-github-ssh>" ] && echo "$time" | grep -Eqx "$TIMEPAT" && [ -f "$S/ubuntu-container-$made.log" ]'

#@ create-user
reset; mkdir -p "$T/root/home/new/.ssh"; ssh-keygen -q -t ed25519 -N '' -C x -f "$T/k2" <<< y >/dev/null; printf '%s\n\n# mine\n' "$PUBKEY" > "$K"
{ cat "$T/k2.pub"; echo "$PUBKEY"; echo "command=\"x\" $PUBKEY"; echo 'ssh-ed25519 AAAAbad x'; } > "$T/github"
printf '%s\n\n# mine\n# <--Febkosq8 GitHub keys - start-->\n%s github.com/some-name\n# <--Febkosq8 GitHub keys - end-->\n' "$PUBKEY" "$(cut -d" " -f1,2 "$T/k2.pub")" > "$T/want"
run create-user.sh --user new --github-user @some-name --add-github-user-public-ssh-keys; cp "$K" "$T/k3"; run create-user.sh --user new --github-user github.com/some-name.keys --add-github-user-public-ssh-keys
expect "exit code 0, your own lines and 1 new key in a GitHub block, the same file after a rerun, mode 0600, 2 lines left out, and the key's fingerprint is shown"; ok "GitHub keys: block, own lines kept, bad lines dropped, rerun the same" '[ $rc = 0 ] && cmp "$K" "$T/k3" && cmp "$K" "$T/want" && [ "$(mode "$K")" = 0600 ] && grep -q "Left out .2. lines" "$T/out" && grep -q "$(ssh-keygen -lf "$T/k2.pub" | cut -d" " -f2)" "$T/out"'
echo '<html>junk</html>' > "$T/github"; run create-user.sh --user new --github-user some-name --add-github-user-public-ssh-keys; expect "exit code 1, a message that these are not keys, and the key file is unchanged"; ok "GitHub keys: an answer that is not keys is refused" '[ $rc = 1 ] && grep -q "not keys" "$T/out" && cmp "$K" "$T/k3"'
printf 404 > "$T/flag.http"; run create-user.sh --user new --github-user some-name --add-github-user-public-ssh-keys; expect "exit code 1, a message that there is no such account, and the key file is unchanged"; ok "GitHub keys: no such account keeps the old keys" '[ $rc = 1 ] && grep -q "no account called .some-name." "$T/out" && cmp "$K" "$T/k3"'

#@ create-user
reset; mkdir -p "$T/root/home/new/.ssh"; for i in 2 3; do ssh-keygen -q -t ed25519 -N '' -C x -f "$T/k$i" <<< y >/dev/null; done; echo "$PUBKEY" > "$K"; U=https://keys.example/k
# A file from a Windows editor: a byte order mark right before the first key, and carriage returns.
{ printf '\357\273\277'; sed $'s/$/\r/' "$T/k2.pub"; printf '# keys\r\n'; } > "$T/web"; run create-user.sh --user new --add-url-public-ssh-keys $U; first=$(grep -cF "$(cut -d" " -f2 "$T/k2.pub")" "$K")
# The key in the address block is now on GitHub too, so it stands in both blocks. The address also has a new one.
cat "$T/k2.pub" > "$T/github"; cat "$T/k2.pub" "$T/hostkey.pub" "$T/k3.pub" > "$T/web"; run create-user.sh --user new --github-user some-name --add-github-user-public-ssh-keys --add-url-public-ssh-keys $U; cp "$K" "$T/k4"; run create-user.sh --user new --github-user some-name --add-github-user-public-ssh-keys --add-url-public-ssh-keys $U
expect "exit code 0, the key from a Windows file is added once, a rerun changes nothing, 4 key lines in total, and each new key is in the block of its source"; ok "address keys: own block, own line only once, rerun the same" '[ $rc = 0 ] && [ "$first" = 1 ] && cmp "$K" "$T/k4" && [ "$(grep -c "^ssh-" "$K")" = 4 ] && grep -A2 "URL keys - start" "$K" | grep -qxF "$(cut -d" " -f1,2 "$T/k3.pub") $U" && grep -A1 "GitHub keys - start" "$K" | grep -qF "$(cut -d" " -f2 "$T/k2.pub")"'
cat "$T/k2.pub" "$T/k3" > "$T/web"; run create-user.sh --user new --add-url-public-ssh-keys $U
expect "exit code 1, an error about a private key, the key file is unchanged, and the private key is not in the output or state files"; ok "address keys: a private key is refused and shown nowhere" '[ $rc = 1 ] && grep -q "ERROR.*private key" "$T/out" && cmp "$K" "$T/k4" && ! grep -rqF "$(sed -n 2p "$T/k3")" "$T/out" "$S"'

#@ create-user add-keys
# These two cases run about 40 scripts, so they are split over blocks that can run side by side.
source_keys; two_sources github web; two_sources web github
expect "in both orders, a shared key is in both blocks and stays when one source drops it, and your own limited line is unchanged"; ok "a key that two sources list stays when one drops it (GitHub, address):$b" '[ -z "$b" ]'

#@ create-user add-keys
source_keys; two_sources web keys; two_sources keys web
expect "in both orders, a shared key is in both blocks and stays when one source drops it, and your own limited line is unchanged"; ok "a key that two sources list stays when one drops it (address, add-keys):$b" '[ -z "$b" ]'

#@ create-user add-keys
source_keys; for o in github web; do limited_rerun $o; done
expect "two reruns, with GitHub and with an address, leave the key file as it was next to your own limited line"; ok "limits on your own lines are neither lifted nor cost a login (reruns):$b" '[ -z "$b" ]'

#@ create-user add-keys
source_keys; limited_rerun keys
# An older add-keys.sh pulled lines with options into its block.
awk -v own="$own" '$0 == own { next } { print } /^# <-- BEGIN/ { print own }' "$A" > "$T/new"; cat "$T/new" > "$A"; put keys 1 2; [ "$(sed -n '/^# <-- END/,$p' "$A" | tail -1)" = "$own" ] && [ "$(grep -cF "$(cut -d" " -f2 "$T/p2.pub")" "$A")" = 2 ] || b="$b old block,"
echo "$own" > "$A"; sed 's/ x$/ y/' "$T/p2.pub" "$T/p3.pub" > "$T/root/home/ubuntu/.ssh/authorized_keys"; { echo "$own"; sed 's/ x$/ y/' "$T/p3.pub"; } > "$T/before"
run create-user.sh --user me --add-user-public-ssh-keys ubuntu; same "copied key lifts a limit"; grep -q "WARN.*Left out '1' " "$T/out" || b="$b not said,"
expect "add-keys reruns change nothing, a limited line inside an old block moves below it, and a copied key you have limited is left out with a warning"; ok "limits on your own lines are neither lifted nor cost a login (old block, copied keys):$b" '[ -z "$b" ]'

#@ create-user add-keys
source_keys; for m in "GitHub start" "URL end"; do unclear_block "$m"; done
expect "exit code 1, 1 error that the lines do not match up, and an unchanged key file, for all 4 ways to add keys"; ok "limits on your own lines are neither lifted nor cost a login (a block line missing):$b" '[ -z "$b" ]'

#@ create-user add-keys
source_keys; for m in "URL start start end" "GitHub start end end"; do unclear_block "$m"; done
expect "exit code 1, 1 error that the lines do not match up, and an unchanged key file, for all 4 ways to add keys"; ok "limits on your own lines are neither lifted nor cost a login (a block line doubled):$b" '[ -z "$b" ]'

#@ ubuntu-container
reset; pve; ssh-keygen -q -t ed25519 -N '' -C x -f "$T/k2" <<< y >/dev/null; cat "$T/hostkey.pub" "$T/k2.pub" > "$T/web"; cat "$T/k2.pub" > "$T/github"; U="https://keys.example/k?a=1&b='2'"
run ubuntu-container.sh --defaults $P --github-user some-name --add-github-user-public-ssh-keys --add-url-public-ssh-keys "$U" --ip 192.168.1.50/24 --gateway 192.168.1.1 --vlan 20 --id 120 --privileged --docker --no-start-on-boot; note_rows; note_args > "$T/a1"
expect "exit code 0, and container 120 is made with the given address, gateway and VLAN, privileged, and not started on boot. The command in the note leaves out the address and gateway, and a line above it says so"; ok "container fixed address" '[ $rc = 0 ] && grep -q "pct create 120 .*ip=192.168.1.50/24,gw=192.168.1.1,tag=20 .*--unprivileged 0 --features nesting=1 --onboot 0" "$T/calls" && grep -qx "<--vlan>" "$T/a1" && ! grep -Eqx "<--(ip|gateway)>" "$T/a1" && grep -q "^This container has a fixed address\. " "$T/note"'
expect "exit code 0, the container gets 2 keys with no repeats, the address is read once, create-user copies the keys of root, and the note has the address in the command, and in the details as a link with its quotes escaped"; ok "container address keys: passed on, once each, quoted in the note" '[ $rc = 0 ] && [ "$(wc -l < "$T/ctkeys")" -eq 2 ] && [ "$(grep -cxF "$U" "$T/calls")" = 1 ] && grep -q "create-user.sh --defaults --user me --add-user-public-ssh-keys root --passwordless-sudo$" "$T/calls" && grep -A1 -xF -e "<--add-url-public-ssh-keys>" "$T/a1" | grep -qxF "<$U>" && E="https://keys.example/k?a=1&amp;b=" q=$(printf "\047") && grep -qF "<a href=\"https://github.com/some-name.keys\">github.com/some-name</a> (1), <a href=\"$E&#39;2&#39;\">$E${q}2$q</a> (" "$T/rows"'

#@ ubuntu-container
reset; pve; b=; no="INFO.*No '/bits' given, so this uses '192.0.2.6/24'\.$"
for i in 192.0.2.6/ 192.0.2.6/33 192.0.2.256; do run ubuntu-container.sh --defaults $P --ip $i --gateway 192.0.2.1; [ $rc = 1 ] && grep -qF "Not a valid address: '$i'" "$T/out" || b="$b $i,"; done
run ubuntu-container.sh --defaults $P --ip 192.0.2.6 --gateway 192.0.2.6; [ $rc = 1 ] && grep -q "gateway cannot be the address" "$T/out" || b="$b own gateway,"
typed ubuntu-container.sh '192.0.2.6|$||192.0.2.6|192.0.2.1||||n' $P --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --privileged --start-on-boot --passwordless-sudo --timezone Europe/London --skip harden-ssh --skip shell-profile --skip firewall --skip fail2ban --skip auto-updates
tr -d '\r' < "$T/out" > "$T/a1"; [ "$(grep -c "$no" "$T/a1")" = 1 ] && grep -q "or dhcp \[192.0.2.6/24\]: " "$T/a1" && grep -q "gateway cannot be the address" "$T/a1" && grep -q "192.0.2.6/24, gateway 192.0.2.1$" "$T/a1" || b="$b question,"
! grep -q "pct create" "$T/calls" || b="$b created,"
run ubuntu-container.sh --defaults $P --ip 192.0.2.6 --gateway 192.0.2.1; grep -q "$no" "$T/out" && grep -q "pct create .*ip=192.0.2.6/24,gw=192.0.2.1" "$T/calls" || b="$b option,"
: > "$T/calls"; run ubuntu-container.sh --defaults $P --ip 192.0.2.6/28 --gateway 192.0.2.1; ! grep -q "No '/bits'" "$T/out" && grep -q "pct create .*ip=192.0.2.6/28,gw=192.0.2.1" "$T/calls" || b="$b bits,"
expect "a plain address gets /24 with one line that says so, as an option and as an answer, also after going back to the question. Given bits stay, and bad bits, a bad address and the own address as the gateway are refused"; ok "container plain address gets /24:$b" '[ -z "$b" ]'

#@ ubuntu-container
# Without a VLAN, two containers use .2 and one uses .1. One uses .3 on VLAN 20. The host uses .9, over a VLAN interface on the bridge.
reset; pve; b=; mkdir -p "$T/root/etc/pve/lxc"; n=101
for i in 50/24,gw=192.0.2.1 51/24,gw=192.0.2.2 52/24,gw=192.0.2.2 53/24,gw=192.0.2.3,tag=20; do printf 'net0: name=eth0,bridge=vmbr0,ip=192.0.2.%s,type=veth\n[snap]\nnet0: name=eth0,bridge=vmbr0,ip=192.0.2.60/24,gw=192.0.2.4,tag=30\n' $i > "$T/root/etc/pve/lxc/$n.conf"; n=$((n + 1)); done
fake ip 'case "$*" in "route show default") echo "default via 192.0.2.9 dev lan5 proto static";; "-o link show dev lan5") echo "7: lan5@vmbr0: <UP> mtu 1500";; *) exec "$STORE/bin/ip" "$@";; esac'
# On VLAN 40, 105 has the fixed gateway .3, and 106 and 107 got .5 with DHCP. 108 on VLAN 30 is off, and 109 is on another VLAN.
for i in "105 192.0.2.54/24,gw=192.0.2.3 40" "106 dhcp 40" "107 dhcp 40" "108 dhcp 30" "109 dhcp 50"; do set -- $i; echo "net0: name=eth0,bridge=vmbr0,ip=$2,tag=$3" > "$T/root/etc/pve/lxc/$1.conf"; done
fake lxc-info 'echo "lookup $2" >> "$TD/calls";[ "$2" != 108 ] && echo "$2"'
fake nsenter 'case "$*" in "-t $2 -n ip -o -4 addr show dev eth0 scope global") echo "2: eth0    inet 192.0.2.$2/24 brd 192.0.2.255 scope global dynamic eth0";; "-t $2 -n ip -4 route show default dev eth0") echo "default via 192.0.2.5 proto dhcp src 192.0.2.$2 metric 100";; *) exit 1;; esac'
for i in "192.0.2.6/24||192.0.2.2|Container '102' uses" "192.0.2.6/24|--vlan 20|192.0.2.3|Container '104' uses" "192.0.2.6/24|--vlan 40|192.0.2.5|Container '106' uses" "192.0.2.6/24|--vlan 30|192.0.2.9|The gateway of host 'proxmox' is" "192.0.2.6/24|--gateway 192.0.2.77|192.0.2.77|"; do
    IFS='|' read -r a o w l <<< "$i"; : > "$T/calls"; run ubuntu-container.sh --defaults $P --ip $a $o
    [ $rc = 0 ] && grep -q "pct create .*ip=$a,gw=$w[, ]" "$T/calls" && [ "$(grep -c "INFO.*$l.*'$w'.*uses it too\.$" "$T/out")" = "$([ -z "$l" ]; echo $?)" ] || b="$b $a $o,"
    # The state file tells why, and the screen does not.
    case $o in *' 40') L=$(newest "$S" ubuntu-container); ! grep -q DEBUG "$T/out" || b="$b on screen,"; for i in "network of '$a' is '192.0.2.0' to '192.0.2.255'" "'101', card 'eth0': bridge 'vmbr0', VLAN <none>. Does not count: other VLAN" "'106', looked up: address '192.0.2.106', gateway '192.0.2.5' now" "use gateway '192.0.2.5': '2'" "Chosen as the default gateway: '192.0.2.5'"; do grep -qF "$i" "$L" || b="$b no line $i,"; done;;
        *' 30') grep -q "'108', looked up: it is not running\. Does not count" "$(newest "$S" ubuntu-container)" || b="$b no line for 108,";; esac
done
# The host's own gateway is outside the first two, and is the address of the container in the third.
: > "$T/calls"
for i in "192.0.2.38/28 192.0.2.33" "192.168.1.9/22 192.168.0.1" "192.0.2.9/24 192.0.2.1" "192.0.2.33/28" "192.0.2.6/32"; do
    a=${i% *}; run ubuntu-container.sh --defaults $P --vlan 30 --ip $a; [ $rc = 1 ] && grep -q "ERROR.*needs a gateway.*--gateway <gatewayAddress>" "$T/out" || b="$b $a,"
    if [ "$a" = "$i" ]; then ! grep -q "it may be" "$T/out"; else grep -q "it may be '${i#* }', but that is a guess" "$T/out"; fi || b="$b $a guess,"
done
! grep -q "pct create" "$T/calls" || b="$b created,"
expect "without questions, the gateway that most containers on the same bridge and VLAN use, fixed or with DHCP, or else the one of the host, is used with one line about it, and --gateway wins. A guess is only named in the error, also for /28 and /22, and never is the address of the container"; ok "container gateway, no questions:$b" '[ -z "$b" ]'
# The answer .7 is the default while the address stays, and a new address brings a new default.
: > "$T/calls"; typed ubuntu-container.sh '192.0.2.6/28|192.0.2.7|$|$|192.0.2.38/28|||||n' $P --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 30 --privileged --start-on-boot --passwordless-sudo --timezone Europe/London --skip harden-ssh --skip shell-profile --skip firewall --skip fail2ban --skip auto-updates
tr -d '\r' < "$T/out" > "$T/a1"; [ "$(grep -o "Gateway address \[[0-9.]*\]\|The gateway of host\|Could not read a gateway from the containers on this network, .* This is a guess" "$T/a1" | sed "s/, so.*//" | paste -sd , -)" = "The gateway of host,Gateway address [192.0.2.9],Gateway address [192.0.2.7],Could not read a gateway from the containers on this network,Gateway address [192.0.2.33]" ] && grep -q "192.0.2.38/28, gateway 192.0.2.33$" "$T/a1" && [ "$(grep -c "^lookup" "$T/calls")" = 1 ]
one=$?; expect "a line says where the default is from, also when the only container on this VLAN is off, Enter takes it, a typed gateway is the default after going back, another address brings another default, and the containers are looked up once"; ok "ask: container, default gateway" '[ $one = 0 ]'

#@ ubuntu-container
reset; pve; mkdir "$T/k s"; cp "$T/hostkey.pub" "$T/k s/it's.pub"
run ubuntu-container.sh --defaults --user me --add-file-public-ssh-keys "$T/k s/it's.pub" --git-name "O'Neil \`B\` \$X 5%41" --git-email a@b.c --docker --pm2 --skip fail2ban --ssh-port 2222 --passwordless-sudo --state-dir "$T/c <&s"
note_rows; meta() { sed -n '/^Main script:/,/^Shared files:/p' "$T/rows" | sed -E "s/^Run started: $TIMEPAT$/Run started: TIME/; s/^Setup took: ([0-9]+m )?[0-9]+s$/Setup took: TIME/"; }
link() { echo "<a href=\"https://github.com/febkosq8/utils-scripts/blob/main/scripts/setup/$1\">${1##*/}</a>"; }
{ echo "Main script: $(link proxmox/ubuntu-container.sh) @$(version_of ubuntu-container.sh)"; echo "Run started: TIME"; echo "Setup took: TIME"; for f in base-system create-user latest-git git harden-ssh firewall shell-profile docker node login-messages quiet-messages auto-updates; do echo "$(link $f.sh): @$(version_of $f.sh)"; done; echo "Shared files: $(for f in common questions keys gpg; do echo "$(link shared/$f.sh) @$(version_of shared/$f.sh)"; done | paste -sd , - | sed 's/,/, /g')"; } > "$T/want"
expect "exit code 0, both notes have the host name as the title, the first says setup is running, the last has no status and no line about a fixed address, with the version of each script that ran, SSH command, steps, extras, sudo and log files, no key in it, and no temporary sudo rule"; ok "note: script, result and details" '[ $rc = 0 ] && h="<h4><i class=\"fa fa-cube\"></i> $(cat "$T/flag.hostname")</h4>" && grep -qxF "$h" "$T/note-first" && grep -q "warning\"></i> Setup is running</p>" "$T/note-first" && grep -q "<td>not ready yet</td>" "$T/note-first" && grep -qxF "$h" "$T/note" && ! grep -Eq "Setup (is|stopped) |fixed address" "$T/note" && meta | diff "$T/want" - >> "$T/out" && ! grep -q "Setup took" "$T/note-first" && grep -qx "System: Ubuntu 24.04, user me" "$T/rows" && grep -q "<a href=\"https://github.com/febkosq8/utils-scripts\">ubuntu-container.sh</a> $(version_of ubuntu-container.sh)</div>$" "$T/note" && ! grep -q AAAA "$T/note" && grep -qx "SSH: <code>ssh -p 2222 me@10.0.0.5</code> (from DHCP, can change)" "$T/rows" && grep -qx "Steps skipped: fail2ban" "$T/rows" && grep -qx "Extras: git, zsh, docker, node, pnpm, pm2" "$T/rows" && grep -qx "Steps done: base-system, create-user, latest-git, git, harden-ssh, firewall, shell-profile, docker, node, login-messages, quiet-messages, auto-updates, full-update" "$T/rows" && ! grep -q NOPASSWD "$T/calls" && grep -qx "Privileged: no" "$T/rows" && grep -qx "Sudo: no password needed" "$T/rows" && grep -q "pct enter 100" "$T/rows" && grep -q "^On the host: <samp>$T/c &lt;&amp;s/ubuntu-container-" "$T/rows" && grep -q "^In the container: .*<br><samp>/home/me/.local/state/" "$T/rows"'
note_args > "$T/a1"
expect "the command in the note has exactly the options of this run, odd characters included, without the ID and host name"; ok "note: command has every option, no ID, no random host name" '[ "$(paste -sd " " "$T/a1")" = "<--defaults> <--user> <me> <--ubuntu> <24.04> <--template-storage> <local> <--storage> <local-lvm> <--disk> <15> <--cores> <2> <--memory> <2048> <--swap> <1024> <--bridge> <vmbr0> <--ip> <dhcp> <--start-on-boot> <--add-file-public-ssh-keys> <$T/k s/it'"'"'s.pub> <--passwordless-sudo> <--timezone> <Europe/London> <--ssh-port> <2222> <--skip> <fail2ban> <--docker> <--docker-without-sudo> <--node> <--pnpm> <--pm2> <--zsh> <--git> <--git-name> <O'"'"'Neil \`B\` \$X 5%41> <--git-email> <a@b.c> <--no-git-use-github-ssh> <--state-dir> <$T/c <&s>" ]'

#@ ubuntu-container
# Every step and extra, with most options. Without key files, as the long test paths would count. Then a long address leaves no room for links.
reset; pve; echo "$PUBKEY" > "$T/github"; echo "$PUBKEY" > "$T/web"; b=; A="--defaults --user me --github-user octocat --add-github-user-public-ssh-keys --add-febkosq8-public-ssh-keys --git-name A --git-email a@b.c --dns 1.1.1.1 --firewall-allow-ports 80,51820/udp --firewall-interface eth0 --firewall-forward-tailscale --fail2ban-never-ban 10.0.0.0/8 --fail2ban-ban-after-failed-logins 5 --fail2ban-ban-duration 7d --ssh-max-login-tries 5 --ssh-allow-x11-forwarding --tailscale --tailscale-routes 192.0.2.0/24 --tailscale-exit-node --tailscale-accept-routes --auto-updates-reboot-at 04:30 --docker --node-version 24 --pnpm --pm2 --cloudflared --zsh"
scripts_linked() { grep -c '/blob/main/scripts/setup/[a-z0-9-]*\.sh">[a-z0-9-]*\.sh</a></td><td>@[0-9.]*</td>' "$T/note"; }
run ubuntu-container.sh $A --add-url-public-ssh-keys https://keys.example/k; size=$(wc -m < "$T/note" | tr -d ' '); [ $rc = 0 ] && [ "$size" -le 8192 ] && [ "$(scripts_linked)" = 15 ] || b="$b all on,"
run ubuntu-container.sh $A --add-url-public-ssh-keys "https://keys.example/$(printf '%0600d' 0)"; [ $rc = 0 ] && [ "$(wc -m < "$T/note")" -le 8192 ] && [ "$(scripts_linked)" = 0 ] && grep -q "<td>ubuntu-container.sh @$(version_of ubuntu-container.sh)</td>" "$T/note" || b="$b long address,"
expect "exit code 0, and with every step and extra on, the note has a link for each of the 15 scripts and fits in the 8192 characters of Proxmox. With a very long address it fits too, as its links are left out"; ok "note: fits with everything on, '$size' characters:$b" '[ -z "$b" ]'

#@ ubuntu-container
reset; pve; touch "$T/flag.fail.firewall.sh"; now=$(date +%s); run ubuntu-container.sh --defaults $P; b=; grep -q "It left no state file in the container\." "$T/out" || b="$b no log,"
since=$(sed -n "s/.* find .*\/febkosq8-utils-scripts -name firewall-\*_UTC.log -newermt @\([0-9]*\)$/\1/p" "$T/calls"); [ "${since:-0}" -ge "$now" ] || b="$b old log,"
reset; pve; touch "$T/flag.fail.firewall.sh" "$T/flag.steplog" "$T/flag.noversion.harden-ssh.sh"; run ubuntu-container.sh --defaults $P; note_rows; [ "$(sed -nE 's/^<a [^>]*>([a-z-]+\.sh)<\/a>: /\1: /p' "$T/rows" | paste -sd , -)" = "base-system.sh: @$(version_of base-system.sh),create-user.sh: @$(version_of create-user.sh),harden-ssh.sh: unknown,firewall.sh: @$(version_of firewall.sh)" ] || b="$b versions,"; grep -q "Its state file in the container is '.*/firewall-25-Dec-2026_12-00-00_UTC\.log'\." "$T/out" || b="$b log,"
expect "exit code 1, the output shows how to remove the container, fail2ban does not run, the last line has the stage and the step, and the note says it stopped at Firewall, lists the 3 steps done and has the versions of these 4 scripts, or unknown. The error names the state file the step made in this run, or says that there is none"; ok "container failed step stops, named in the note:$b" '[ $rc = 1 ] && [ -z "$b" ] && tail -1 "$T/out" | grep -q "exit code .1., in stage 5 of 7 (Network and security), step 2 of 3: Firewall\.$" && grep -qx "pct destroy 100 --force" "$T/out" && ! grep -q fail2ban.sh "$T/calls" && grep -qxF "<h4><i class=\"fa fa-cube\"></i> $(cat "$T/flag.hostname")</h4>" "$T/note" && grep -q "critical\"></i> Setup stopped at Firewall</p>" "$T/note" && grep -q "^SSH: .*(may not work yet)$" "$T/rows" && grep -qx "Steps done: base-system, create-user, harden-ssh" "$T/rows" && grep -qx "Steps skipped: &lt;none&gt;" "$T/rows"'

#@ ubuntu-container
reset; pve; touch "$T/flag.nocreate"; run ubuntu-container.sh --defaults $P; expect "exit code 1, making the container is tried, and no note is written"; ok "note: none when Proxmox made no container" '[ $rc = 1 ] && grep -q "pct create" "$T/calls" && ! grep -q "description" "$T/calls"'

#@ ubuntu-container
reset; pve; echo "$PUBKEY" > "$T/github"; printf '{\n  "login": "octocat",\n  "id": 583231,\n  "bio": "\\"name\\": \\"Fake\\", ",\n  "name": "The Octocat",\n  "email": null\n}\n' > "$T/flag.profile"
run ubuntu-container.sh --defaults --user me --github-user octocat --add-github-user-public-ssh-keys; note_rows; note_args > "$T/a1"
expect "exit code 0, Git is set up as The Octocat with the noreply address of that account, and the summary, the note and the command in the note show both"; ok "Git from GitHub: name, and noreply for a hidden email" 'M=583231+octocat@users.noreply.github.com; [ $rc = 0 ] && grep -q "git.sh --defaults --git-name The Octocat --git-email $M$" "$T/calls" && grep -q "^  Git  *The Octocat <$M>$" "$T/out" && grep -qx "Git: The Octocat &lt;$M&gt;" "$T/rows" && paste -sd " " "$T/a1" | grep -q "<--git-name> <The Octocat> <--git-email> <$M>"'

#@ ubuntu-container
reset; pve; echo "$PUBKEY" > "$T/github"; printf '{"login":"octocat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$T/flag.profile"; b=
R="--user me --github-user octocat --add-github-user-public-ssh-keys --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --passwordless-sudo --timezone Europe/London --skip shell-profile --skip harden-ssh --skip firewall --skip fail2ban --skip auto-updates --git"
typed ubuntu-container.sh $'||| \e[B |Al|\e[B|al@b.c|n' $R; grep -q "Git settings (1 of 1)" "$T/out" && tr -d '\r' < "$T/out" | grep -q "^  > \[keep\] Name  *The Octocat  *Public name" && grep -q "\[keep\] Email  *o@b.c  *Public\." "$T/out" && grep -q "^  Git  *Al <al@b.c>" "$T/out" || b="$b typed,"
run ubuntu-container.sh --defaults $R --git-name Al; grep -q "git.sh --defaults --git-name Al --git-email o@b.c$" "$T/calls" || b="$b only the name given,"
: > "$T/calls"; run ubuntu-container.sh --defaults $R --git-name Al --git-email al@b.c; grep -q "git.sh --defaults --git-name Al --git-email al@b.c$" "$T/calls" && ! grep -q api.github.com "$T/calls" || b="$b both given,"
expect "the Git table shows the GitHub values as they are now, ticking them leads to the typed ones, a given name is used with the GitHub email, and with both given GitHub is not asked"; ok "Git from GitHub: a typed or given name and email win:$b" '[ -z "$b" ]'

#@ ubuntu-container
reset; pve; echo "$PUBKEY" > "$T/github"; run ubuntu-container.sh --defaults --user me --github-user octocat --add-github-user-public-ssh-keys; one=$rc; grep -c "WARN.*'octocat' was not read.*403" "$T/out" > "$T/a1"
printf '{"login":"octocat","name":"The Octocat"}' > "$T/flag.profile"; run ubuntu-container.sh --defaults --user me --github-user octocat --add-github-user-public-ssh-keys; grep -c "WARN.*no usable name and email for 'octocat'" "$T/out" >> "$T/a1"
expect "exit code 0, one warning and no Git setup, for a refused read and for an answer without an ID"; ok "Git from GitHub: a failed read only warns" '[ $one$rc = 00 ] && [ "$(paste -sd " " "$T/a1")" = "1 1" ] && ! grep -q "git.sh" "$T/calls" && grep -q "^  Git  *not set up$" "$T/out"'

#@ create-user
# This runuser runs the command, so the key is really written. Leaks counts the files that hold a line of the key.
reset; fake runuser 'while [ "$1" != -- ]; do shift; done; shift; exec "$@"'; D="$T/root/home/me/.ssh"; cp "$D/authorized_keys" "$T/a1"; rm -f "$T"/k[23]*
for i in 2 3; do ssh-keygen -q -t ed25519 -N '' -C mine -f "$T/k$i"; done; leaks() { grep -rlFf "$1" "$T/out" "$S" "$T"/note* 2>/dev/null | wc -l | tr -d " "; }
chmod 644 "$T/k2"; run create-user.sh --user me --add-private-ssh-key "$T/k2" --verbose
expect "exit code 0, the key is in id_ed25519 with mode 0600, its public part next to it with 0644, the folder has 0700, and the login keys are unchanged"; ok "private key: copied with the right modes, not a login key" '[ $rc = 0 ] && cmp "$T/k2" "$D/id_ed25519" && cmp "$T/k2.pub" "$D/id_ed25519.pub" && [ "$(mode "$D") $(mode "$D/id_ed25519") $(mode "$D/id_ed25519.pub")" = "0700 0600 0644" ] && cmp "$T/a1" "$D/authorized_keys"'
l=$(leaks "$T/k2"); touch -t 202001010000 "$D"/id_*; ls -l "$D" > "$T/before"; run create-user.sh --user me --add-private-ssh-key "$T/k2" --verbose; ls -l "$D" > "$T/now"; one=$rc; l=$l$(leaks "$T/k2")
# The key itself in place of the file: in quotes, one line of it, without quotes, and behind a =.
run create-user.sh --user me --add-private-ssh-key "$(cat "$T/k2")"; one=$one$rc; l=$l$(leaks "$T/k2"); run create-user.sh --user me --add-private-ssh-key "$(sed -n 2p "$T/k2")"; one=$one$rc; l=$l$(leaks "$T/k2")
run create-user.sh --user me --add-private-ssh-key $(cat "$T/k2"); one=$one$rc; l=$l$(leaks "$T/k2"); run create-user.sh --user me "--add-private-ssh-key=$(sed -n 2p "$T/k2")"; one=$one$rc; l=$l$(leaks "$T/k2")
# Without quotes too: behind a =, and without the first line of the key.
run create-user.sh --user me --add-private-ssh-key=$(cat "$T/k2"); one=$one$rc; l=$l$(leaks "$T/k2"); run create-user.sh --user me --add-private-ssh-key $(sed 1d "$T/k2"); one=$one$rc; l=$l$(leaks "$T/k2")
expect "exit code 0 and unchanged files for the rerun, exit code 1 for the key itself in place of its file, and no line of the key in the output or state files of any run"; ok "private key: a rerun changes nothing, the key is shown nowhere" '[ $one = 0111111 ] && cmp "$T/before" "$T/now" && [ "$l" = 00000000 ] && grep -q "^Args: --user me --add-private-ssh-key \[not a file\]$" "$S"/run*'
: > "$T/calls"; run create-user.sh --user me --add-private-ssh-key "$T/k3" --passwordless-sudo; one=$rc; grep -c "ERROR.*not the same key" "$T/out" > "$T/a2"; run create-user.sh --user me --add-private-ssh-key "$T/k3.pub"; grep -c "ERROR.*is a public key" "$T/out" >> "$T/a2"
expect "exit code 1 and one clear error for another key under that name and for a public key, the old key stays, and nothing else is changed"; ok "private key: another key is kept, a public key is refused" '[ $one$rc = 11 ] && [ "$(paste -sd " " "$T/a2")" = "1 1" ] && cmp "$T/k2" "$D/id_ed25519" && [ ! -s "$T/calls" ] && ! grep -q NOPASSWD "$T/root/etc/sudoers.d/90-me"'

#@ create-user tailscale
# One run with a private key, an address with a ? in it and a typed password. The address is shown as it was given. No script takes a Tailscale key, but someone can try.
reset; rm -f "$T/k2" "$T/k2.pub"; ssh-keygen -q -t ed25519 -N '' -C mine -f "$T/k2"; printf '%s\n' "$PUBKEY" > "$T/web"
fake passwd 'case $1 in -S) echo "$2 L x";; *) stty -echo; printf "New password: "; read -r p; stty echo; echo; [ "$p" = pw-S3CRET ] && echo "passwd $1" >> "$TD/calls";; esac'
typed create-user.sh '||pw-S3CRET' --user me --add-private-ssh-key "$T/k2" --add-url-public-ssh-keys 'https://keys.example/k?a=1' --verbose; one=$rc; cp "$T/out" "$T/a1"; run tailscale.sh --tailscale-auth-key tskey-auth-S3CRET
expect "exit code 0 for the user and 1 for the Tailscale key, the commands and the answers show the full address, no private key or typed password is on the screen or in a state file, and the Tailscale key is not on the screen"; ok "secrets: never in a shown command or a state file" '[ $one$rc = 01 ] && grep -q "SSH keys from a web page: .https://keys.example/k?a=1., from --add-url-public-ssh-keys. Not asked" "$T/a1" && grep -qx "passwd me" "$T/calls" && grep -q "\[RUN\] \[create-user\] curl .*https://keys.example/k?a=1" "$T/a1" && grep -q "\[RUN\] \[create-user\] passwd me" "$T/a1" && grep -q "\[RUN\].*Writing the file .*/id_ed25519. as user" "$T/a1" && ! grep -rq pw-S3CRET "$T/a1" "$S" && ! grep -q S3CRET "$T/out" && ! grep -rqFf "$T/k2" "$T/a1" "$S"'

#@ ubuntu-container
reset; pve; rm -f "$T/k2" "$T/k2.pub"; ssh-keygen -q -t ed25519 -N '' -C mine -f "$T/k2"; run ubuntu-container.sh --defaults $P --add-private-ssh-key "$(cat "$T/k2")"; one=$rc; run ubuntu-container.sh --defaults $P --add-private-ssh-key "$(sed -n 2p "$T/k2")"; one=$one$rc; grep -rqFf "$T/k2" "$T/out" "$S" && one=leak
run ubuntu-container.sh --defaults $P --add-private-ssh-key=$(cat "$T/k2"); one=$one$rc; grep -rqFf "$T/k2" "$T/out" "$S" && one=leak; run ubuntu-container.sh --defaults $P --add-private-ssh-key $(sed 1d "$T/k2"); one=$one$rc; grep -rqFf "$T/k2" "$T/out" "$S" && one=leak
touch "$T/flag.fail.create-user.sh"; run ubuntu-container.sh --defaults $P --add-private-ssh-key "$T/k2" --verbose; note_args > "$T/a1"
expect "exit code 1 after create-user fails, the key goes into a folder only root can enter and that folder is removed, the note has the path, and no line of the key is in the output, state file, note or commands, also when it was given in place of its file"; ok "private key: handed over in a private folder, removed when a step fails" '[ $one$rc = 11111 ] && [ "$(awk "/mkdir -m 700 .*setup-key/ { print \"folder\" } /pct push .*\/id_ed25519 .*--perms 0600/ { print \"key\" } /create-user.sh .*--add-private-ssh-key .*setup-key\/id_ed25519/ { print \"step\" } /rm -rf .*setup-key/ { print \"removed\" }" "$T/calls" | tr "\n" " ")" = "folder key step removed " ] && grep -A1 -xF -e "<--add-private-ssh-key>" "$T/a1" | grep -qxF "<$T/k2>" && ! grep -rqFf "$T/k2" "$T/out" "$S" "$T/note" "$T/calls"'

#@ create-user
# Root has its own login key and an RSA key. The user me has two of one type, and the first has the .pub file of the second.
reset; fake runuser 'while [ "$1" != -- ]; do shift; done; shift; exec "$@"'; D="$T/root/home/me/.ssh"; R="$T/root/home/root/.ssh"; mkdir -p "$D" "$R" "$T/p"; rm -f "$T"/p/*
ssh-keygen -q -t ed25519 -N '' -C own -f "$R/own"; ssh-keygen -q -t rsa -b 2048 -N '' -C $'wo\e[31mrk' -f "$R/work"; ssh-keygen -q -t ecdsa -N '' -C ec -f "$T/p/ec"; echo text > "$T/p/bad"
for i in one two; do ssh-keygen -q -t ed25519 -N '' -C $i -f "$D/$i"; done; one=$(cut -d" " -f2 "$D/one.pub"); cp "$D/two.pub" "$D/one.pub"; echo "from=\"10.0.0.1\" $(cat "$R/own.pub")" > "$R/authorized_keys"
# The terminal is wide enough for long paths. The list with arrow keys goes 8 lines up: the header, four keys, one for the file and two of help.
PTY_COLUMNS=400 TERM=dumb typed create-user.sh "|y||" --user me; tr -d '\r' < "$T/out" > "$T/a2"
PTY_COLUMNS=400 typed create-user.sh "|y|"$' \e[B\e[B | \e[B \e[B\e[B\e[B '"|$T/p/bad|$T/p/ec|" --user me; tr -d '\r' < "$T/out" > "$T/a1"
expect "exit code 0, each key has its own public key in its row in both kinds of list, which is redrawn in full, root's login key has a note and starts unticked, two of one type and a file that is no key are asked again, and the three chosen keys are copied with mode 0600 and one warning for root's login key"; ok "private key list: shown by public key, chosen, copied" '[ $rc = 0 ] && grep -q "^ 1) \[ \] key1  $R/own (can log in as root)  ssh-ed25519 " "$T/a2" && grep -q "> \[ \] key1 " "$T/a1" && grep -q "$(printf "\033\[8A\033\[8M")        Key   File  *Public key$" "$T/a1" && grep -q "^        Key   File  *Public key$" "$T/a2" && [ "$(grep -c "WARN.*$R/own. can log in to this machine (.proxmox.) as root" "$T/a1")" = 1 ] && grep -q " key3  $D/one  *ssh-ed25519 ${one:0:20}\.\.\.${one:52}" "$T/a2" && grep "\[ \] key3 " "$T/a1" | grep -qF "...${one:52}" && grep "\[ \] key2 " "$T/a1" | grep -Eq "  ssh-rsa AAAA.{16}\.\.\..{16} wo\[31mrk$" && grep -q "ERROR.*$R/own. and .$D/one. have the same type" "$T/a1" && grep -q "ERROR.*$T/p/bad. is not a private SSH key" "$T/a1" && cmp "$R/own" "$D/id_ed25519" && cmp "$R/work" "$D/id_rsa" && cmp "$T/p/ec" "$D/id_ecdsa" && [ "$(mode "$D/id_ed25519") $(mode "$D/id_rsa") $(mode "$D/id_ecdsa")" = "0600 0600 0600" ] && ! grep -hv -e ----- "$R/own" "$R/work" "$D/one" "$D/two" "$T/p/ec" | grep -rqFf - "$T/out" "$S"'

#@ create-user ubuntu-container
reset; pve; R="$T/root/home/root/.ssh"; mkdir -p "$R" "$T/p"; rm -f "$T"/p/*; for i in own two; do ssh-keygen -q -t ed25519 -N '' -C $i -f "$T/p/$i"; done; ssh-keygen -q -t ecdsa -N '' -C ec -f "$T/p/ec"; cp "$T/p/own.pub" "$R/authorized_keys"
run create-user.sh --user me --add-private-ssh-key "$T/p/own"; one=$rc$(grep -c "WARN.*$T/p/own' can log in to this machine ('proxmox') as root" "$T/out")
run ubuntu-container.sh --defaults $P --add-private-ssh-key "$T/p/own" --add-private-ssh-key "$T/p/ec"; one=$one$rc$(grep -c "WARN.*$T/p/own' can log in to this machine ('proxmox') as root" "$T/out"); note_args | paste -sd " " - > "$T/a1"
expect "exit code 0 and one warning from both scripts, and the container gets both keys, with both paths in the note and the copies removed"; ok "private key: root's own login key is allowed with a warning, the option can repeat" '[ $one = 0101 ] && grep -q "create-user.sh .*--add-private-ssh-key [^ ]*/id_ecdsa --add-private-ssh-key [^ ]*/id_ed25519" "$T/calls" && grep -q "rm -rf .*setup-key" "$T/calls" && grep -qF -e "<--add-private-ssh-key> <$T/p/own> <--add-private-ssh-key> <$T/p/ec>" "$T/a1"'

#@ create-user ubuntu-container
reset; pve; mkdir -p "$T/p"; rm -f "$T"/p/*; for i in one two; do ssh-keygen -q -t ed25519 -N '' -C $i -f "$T/p/$i"; done; : > "$T/calls"; one=
for s in "create-user.sh --user me" "ubuntu-container.sh --defaults $P"; do run $s --add-private-ssh-key "$T/p/one" --add-private-ssh-key "$T/p/two"; one=$one$rc$(grep -c "ERROR.*$T/p/one' and '$T/p/two' have the same type" "$T/out"); done
expect "exit code 1 and one error that names both files, from both scripts, before anything is made"; ok "private key: two of one type are refused" '[ $one = 1111 ] && ! grep -Eq "pct create|usermod|useradd|adduser" "$T/calls"'

#@ ubuntu-container git
reset; pve; gpgfake; gitopts='--git-name A --git-email a@b.c'; run ubuntu-container.sh --defaults $P $gitopts --git-add-private-gpg-key "$T/gpg-public"; one=$rc; grep -q "pct create" "$T/calls" && one=made
: > "$T/calls"; run ubuntu-container.sh --defaults $P $gitopts --git-add-private-gpg-key "$T/gpg-locked"; one=$one$rc; note_args | paste -sd " " - > "$T/a1"; cp "$T/out" "$T/a2"; cp "$T/note" "$T/a3"; cp "$T/calls" "$T/b1"
: > "$T/calls"; touch "$T/flag.fail.git.sh"; run ubuntu-container.sh --defaults $P $gitopts --git-add-private-gpg-key "$T/gpg-plain"; one=$one$rc
gpgsteps() { awk '/mkdir -m 700 .*setup-gpg-key/ { print "folder" } /pct push .*setup-gpg-key\/key --perms 0600/ { print "key" } /chown -R me: .*setup-gpg-key/ { print "owner" } /git.sh .*--git-add-private-gpg-key [^ ]*setup-gpg-key\/key/ { print "step" } /rm -rf .*setup-gpg-key/ { print "removed" }' "$1" | tr '\n' ' '; }
expect "exit code 1 for a public key before anything is made, exit code 0 with a private one, which git.sh gets from a folder that is removed after it and also after git.sh fails, one line on root in the container, and only the ID and name of the key in the summary and note"; ok "container GPG key: a file is handed over and removed" '[ $one = 101 ] && [ "$(gpgsteps "$T/b1")" = "folder key owner step removed " ] && [ "$(gpgsteps "$T/calls")" = "folder key owner step removed " ] && [ "$(grep -c "WARN.*Anyone with root in the container gets the file of GPG key .AAAA000000000001.*still protects it" "$T/a2")" = 1 ] && grep -q "WARN.*AAAA000000000002.*has no password" "$T/out" && grep -q "^  GPG key  *AAAA000000000001, Fake User <fake@example.com>$" "$T/a2" && grep -q "AAAA000000000001, Fake User &lt;fake@example.com&gt;" "$T/a3" && grep -qF -e "<--git-add-private-gpg-key> <$T/gpg-locked>" "$T/a1" && ! grep -rq SECRETPART "$T/out" "$T/a2" "$T/a3" "$S" "$T/calls" "$T/b1"'

#@ ubuntu-container git
reset; pve; gpgfake; gitopts="$P --git-name A --git-email a@b.c --no-git-use-github-ssh --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --add-febkosq8-public-ssh-keys --passwordless-sudo --timezone Europe/London --skip shell-profile --skip firewall --skip fail2ban --skip harden-ssh --auto-updates-no-reboot"
fake runuser 'while [ "$1" != -- ]; do shift; done; shift; case "$*" in *" sh") cat >/dev/null;; *) exec "$@";; esac'
for i in root:gpg-plain me:gpg-locked me:gpg-public; do PATH="$TESTPATH" GNUPGHOME="$T/root/home/${i%:*}/.gnupg" gpg --batch --import "$T/${i#*:}"; done
mkdir -p "$T/p"; TMPDIR="$T/p" TERM=dumb typed ubuntu-container.sh "|||y|1|"$'\x03' $gitopts; one=$rc$(find "$T/p" -name key | wc -l | tr -d " "); tr -d '\r' < "$T/out" > "$T/a1"
touch "$T/flag.badpw"; TERM=dumb typed ubuntu-container.sh "|||y|2|3|$T/gpg-public|$T/gpg-locked|y" $gitopts;one=$one$rc; tr -d '\r' < "$T/out" > "$T/a2"; note_args > "$T/a3"
rm "$T/flag.badpw"; TERM=dumb typed ubuntu-container.sh "|||y|2|y" $gitopts;one=$one$rc
expect "exit code 130 and no copy of the key left after Ctrl-C, exit code 0 for the others, a table with the two private keys of root and me and a row for a file, a wrong password and a public key are asked again, the file's path is in the note, and a key from a keyring is handed over with a line in the note that the command leaves it out"; ok "container GPG key: chosen from the keyrings of the host" '[ $one = 130000 ] && grep -q "User  *ID  *Password  *Expires  *Name$" "$T/a1" && grep -q "1) root (default)  *AAAA000000000002  no  *01-Jan-2030 00:00:00 UTC  Plain User" "$T/a1" && grep -q "2) me  *AAAA000000000001  yes " "$T/a1" && grep -q "3) File  *<none>  *<none>  *<none>  *<none>$" "$T/a1" && ! grep -q AAAA000000000003 "$T/a1" && grep -q "^  GPG key  *AAAA000000000002, Plain User" "$T/a1" && grep -q "ERROR.*Could not get key .AAAA000000000001. from the keyring of .me.\. Was the password right?" "$T/a2" && grep -qxF "<$T/gpg-locked>" "$T/a3" && grep -q "leaves it out. Add <code>--git-add-private-gpg-key" "$T/note" && grep -q "git.sh .*--git-add-private-gpg-key" "$T/calls" && ! grep -rq SECRETPART "$T/out" "$T/a1" "$T/a2" "$T/note" "$S" "$T/calls"'

#@ ubuntu-container git
# Only root counts: the user me, who called sudo, has a key and Git settings that would give a name.
reset; pve; b=; H="$T/root/home/root"; mkdir -p "$H/.ssh"; : > "$T/root/home/me/.ssh/id_ed25519"; HOME="$T/root/home/me" git config --global github.user other-cat; printf '{"login":"octocat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$T/flag.profile"
R="--id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot"
imports() { tr -d '\r' < "$T/out" | grep -Eo "Found GitHub user .*|Import from your .*|GitHub username[^^]*|Use GitHub profile '[a-z]*'" | paste -sd "|" -; }
logged() { grep -q "DEBUG.*$1" "$(newest "${2:-$S}" ubuntu-container)" || b="$b no $1,"; }; M="$T/root/home/me/.local/state/febkosq8-utils-scripts"
Q="Import from your GitHub profile?"; E="GitHub username [octocat]: |Use GitHub profile 'octocat'"; hi="! You've successfully authenticated, but GitHub does not provide shell access."
fake timeout 'shift; exec "$@"'; fake ssh 'echo "ssh $*" >> "$TD/calls"; cat "$TD/reply" >&2; exit 1'; echo "Hi octocat$hi" > "$T/reply"; : > "$T/calls"
SUDO_USER=me typed ubuntu-container.sh $'|\x03' $R; [ "$(imports)" = "$Q (y/N): " ] && ! grep -q "^ssh " "$T/calls" || b="$b no key, nothing found,"; logged "Root has no private SSH key" "$M"; logged "Git settings of root: found <none>" "$M"
cp "$T/hostkey" "$H/.ssh/github"; HOME=$H git config --global user.email 1+octocat@users.noreply.github.com; A="Found GitHub user 'octocat' in the Git settings of root on host 'proxmox'."
echo "Hi some-name/repo$hi" > "$T/reply"; typed ubuntu-container.sh $'||\x03' $R; [ "$(imports)" = "$A|$Q (Y/n): |$E" ] || b="$b deploy key, then Git settings,"; logged "github' of root: a deploy key"
# SSH wins over the Git settings. After a no, no is the default when going back, and the name is not offered again.
HOME=$H git config --global github.user other-cat; echo "Hi octocat$hi" > "$T/reply"; A="Found GitHub user 'octocat', as GitHub knows the SSH key of root on host 'proxmox': '$H/.ssh/github'."; : > "$T/calls"
typed ubuntu-container.sh $'n|$|y||n|\x03' $R; [ "$(imports)" = "$A|$Q (Y/n): n|$A|$Q (y/N): y|$E|GitHub username: " ] && [ "$(grep -c "^ssh .*BatchMode=yes .*git@github.com$" "$T/calls")" = 1 ] || b="$b SSH,"; logged "Reads with: timeout 10 ssh "
: > "$T/calls"; run ubuntu-container.sh --defaults $P; ! grep -q "^ssh " "$T/calls" || b="$b SSH with --defaults,"
expect "the GitHub user that GitHub knows root's SSH key by, but no deploy key, or else the one in root's Git settings, makes yes and that name the defaults, with a line that says where it is from. GitHub is asked once, and not without a key or with --defaults. An answer no is the default after going back, and a refused name is not offered again. With nothing found for root, no is the default, whatever another user has"; ok "ask: container, GitHub user found on the host:$b" '[ -z "$b" ]'

#@ ubuntu-container git
# Several keys of root. The fake GitHub answers with the file reply.NAME for the key NAME, or not at all.
reset; pve; b=; D="$T/root/home/root/.ssh"; mkdir -p "$D" "$T/tmp"; rm -f "$T"/reply.* "$T/lock" "$T/lock.pub"; for i in octocat other-cat; do printf '{"login":"%s","id":1,"name":"Cat","email":"o@b.c"}' "$i" > "$T/flag.profile.$i"; done
R="--id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged"
imports() { tr -d '\r' < "$T/out" | grep -Eo "GitHub gave no .*|Found .*GitHub users?[ ,].*|Import from your .*|GitHub username[^^]*|Use GitHub profile '[a-z-]*'" | paste -sd "|" -; }
logged() { grep -qF "$1" "$(newest "$S" ubuntu-container)" || b="$b no $1,"; }; Q="Import from your GitHub profile?"; hi="! You've successfully authenticated, but GitHub does not provide shell access."
fake timeout 'shift; exec "$@"'; fake ssh 'echo "ssh $*" >> "$TD/calls"; for a; do [ "${p-}" != -i ] || cat "$TD/reply.${a##*/}" >&2; p=$a; done; exit 255'
ssh-keygen -q -t ed25519 -N secret -f "$T/lock"; cp "$T/lock" "$D/lock"; cp "$T/hostkey" "$D/refused"; echo "git@github.com: Permission denied (publickey)." > "$T/reply.refused"; echo x > "$D/known_hosts"; ln -s "$T/hostkey" "$D/link"; cp "$T/hostkey.pub" "$D/refused.pub"
typed ubuntu-container.sh $'|\x03' --start-on-boot $R; [ "$(imports)" = "GitHub gave no user name for the private SSH keys of root on host 'proxmox': '1' not asked because of its passphrase, '1' not known to GitHub.|$Q (y/N): " ] && [ "$(grep -c "^ssh " "$T/calls")" = 1 ] || b="$b none,"
logged "SSH key '$D/lock' of root: not asked because of its passphrase."; logged "SSH key '$D/refused' of root: not known to GitHub."
for i in a "work key"; do cp "$T/hostkey" "$D/$i"; echo "Hi octocat$hi" > "$T/reply.$i"; done
typed ubuntu-container.sh $'|\x03' --start-on-boot $R; [ "$(imports)" = "Found GitHub user 'octocat', as GitHub knows the SSH key of root on host 'proxmox': '$D/a', '$D/work key'.|$Q (Y/n): |GitHub username [octocat]: " ] || b="$b one account with two keys,"
# The second row, back, and then Other.
cp "$T/hostkey" "$D/b"; echo "Hi other-cat$hi" > "$T/reply.b"; : > "$T/calls"
PTY_COLUMNS=400 typed ubuntu-container.sh $'|\e[B|$|\e[B|octocat||\x03' --start-on-boot $R
[ "$(imports)" = "Found '2' GitHub users, as GitHub knows several SSH keys of root on host 'proxmox'.|$Q (Y/n): |Use GitHub profile 'other-cat'|GitHub username: octocat|Use GitHub profile 'octocat'" ] || b="$b table,"
tr -d '\r' < "$T/out" > "$T/a1"; for i in 'GitHub user  *SSH key file$' "octocat (default)  *$D/a, $D/work key$" "other-cat  *$D/b$" 'Other  *<none>$'; do grep -q "$i" "$T/a1" || b="$b no row $i,"; done
[ "$(grep -c "^ssh -F none -i $D/.* -o IdentitiesOnly=yes " "$T/calls")" = 4 ] || b="$b one call for each key,"; logged "SSH key '$D/work key' of root: GitHub user 'octocat'."
# Ctrl-C while GitHub does not answer: nothing stays behind. The first ssh sends it, once all of them run.
fake ssh 'echo $$ >> "$TD/a2"; case $* in *"/.ssh/a -o"*) while [ "$(wc -l < "$TD/a2")" -lt 4 ]; do '"$SLEEP"' 0.1; done; trap "" INT; kill -INT 0;; esac; exec '"$SLEEP"' 30'; : > "$T/a2"; rm -rf "$T"/tmp/*
TMPDIR="$T/tmp" typed ubuntu-container.sh '' $R; [ $rc = 130 ] && [ -s "$T/a2" ] && [ -z "$(ls -A "$T/tmp")" ] || b="$b Ctrl-C,"; for i in $(cat "$T/a2"); do ! kill -0 "$i" 2>/dev/null || b="$b ssh $i still runs,"; done
expect "GitHub is asked once for each private key in root's .ssh folder, whatever its name, but not for a link or a key with a passphrase. One account is the default, with all its key files. Several accounts come in a table with Other as the last row, and going back works. Without an account, one line says why. After Ctrl-C no temporary file and no ssh stays"; ok "ask: container, each SSH key of root:$b" '[ -z "$b" ]'

#@ ubuntu-container git
# Name and email for Git: from GitHub, with the email of the GPG key when they differ, or both from the key.
reset; pve; gpgfake; b=; printf '{"login":"OctoCat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$T/flag.profile"; PATH="$TESTPATH" GNUPGHOME="$T/root/home/root/.gnupg" gpg --batch --import "$T/gpg-two"
R="--id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --passwordless-sudo --timezone Europe/London --skip shell-profile --skip firewall --skip fail2ban --skip harden-ssh --skip auto-updates"
# A refused profile, then none: no default user name, no ticked Git, and no account in the list of SSH keys.
printf '{"login":"Wrong-Cat","id":1,"name":"Wrong Cat","email":null}' > "$T/flag.profile.wrong-cat"; refused() { sed '1,/Use GitHub profile/d' "$1" | grep -qi wrong; }
typed ubuntu-container.sh $'y|wrong-cat|n||me||\x03' $R; tr -d '\r' < "$T/out" > "$T/a2"
[ $rc = 130 ] && grep -q "User to create inside the container: " "$T/a2" && grep -q "\[ \] git " "$T/a2" && grep -q "\[ \] github  *All keys of a GitHub profile" "$T/a2" && ! refused "$T/a2" || b="$b refused,"
typed ubuntu-container.sh 'y|octocatt|wrong-cat|n|https://github.com/octocat|||||n|y||'$'\e[B |\e[B''||' $R; note_args | paste -sd " " - > "$T/a1"; tr -d '\r' < "$T/out" > "$T/a2"
! refused "$T/a2" && ! grep -qi wrong "$T/note" || b="$b refused, then another,"
for a in "Import from your GitHub profile? (y/N): " "No GitHub user 'octocatt'\.$" "Found GitHub profile 'Wrong-Cat'\. Name: 'Wrong Cat', email: '1+Wrong-Cat@users.noreply.github.com'\.$" "==> Use GitHub profile 'Wrong-Cat' (Wrong Cat)? (Y/n): " "Found GitHub profile 'OctoCat'\. Name: 'The Octocat', email: 'o@b.c'\.$" "==> Use GitHub profile 'OctoCat' (The Octocat)? (Y/n): " "User to create inside the container \[octocat\]: " "\[x\] git " "\[ \] github  *All keys of 'github.com/OctoCat' can log in" "GPG key to copy to the container: AAAA000000000002 of root$" "INFO.*Git uses 'plain@example.com' from the GPG key" "\[keep\] Name  *The Octocat " "\[keep\] Email  *plain@example.com " "^    Email                        From$" "^  > plain@example.com (default)  GPG key$" "^    two@example.com              GPG key$" "^    o@b.c                        GitHub profile$" "^    Other                        <none>$"; do grep -q "$a" "$T/a2" || b="$b $a,"; done
[ $rc = 0 ] && [ "$(grep -c "api.github.com/users/octocat$" "$T/calls")" = 1 ] && ! grep -q "octocat.keys" "$T/calls" && grep -q "<--github-user> <OctoCat>" "$T/a1" && grep -q "<--git-email> <two@example.com>" "$T/a1" && ! grep -q "add-github" "$T/a1" && ! grep -q "I/O error" "$T/a2" || b="$b result,"
: > "$T/calls"; run ubuntu-container.sh --defaults $P --git-add-private-gpg-key "$T/gpg-locked"; [ $rc = 0 ] && grep -q "git.sh --defaults --git-name Fake User --git-email fake@example.com " "$T/calls" || b="$b only the key,"
run ubuntu-container.sh --defaults $P --git-email a@b.c --git-add-private-gpg-key "$T/gpg-locked"; grep -q "WARN.*'a@b.c' is not in the GPG key" "$T/out" || b="$b warning,"
expect "an unknown GitHub user is asked again, and so is a profile that gets a no, of which nothing stays. The profile with a yes is read once and gives the user name, the Git name and a ticked Git, but no SSH keys, also in the command of the note. The email is the one of the GPG key, and edit lists every known email with where it is from. The key also fills in both without GitHub, and a given email that is not in the key gets a warning"; ok "container: import from GitHub and the GPG key:$b" '[ -z "$b" ]'

#@ ubuntu-container git
# The agent of this fake gpg is a file, which the export makes and gpgconf removes.
reset; pve; gpgfake; b=; pastekey=$'-----BEGIN PRIVATE KEY-----\n\nSECRETPART1\ny\nSECRETPART2'
fake runuser 'while [ "$1" != -- ]; do shift; done; shift; case "$*" in *" sh") cat >/dev/null;; *) exec "$@";; esac'
fake gpg-connect-agent '[ ! -f "$TD/flag.agent" ] || echo "OK 1"'; fake gpgconf '[ -n "${GNUPGHOME-}" ] || rm -f "$TD/flag.agent"'
gitopts="$P --git-name A --git-email a@b.c --no-git-use-github-ssh --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --add-febkosq8-public-ssh-keys --passwordless-sudo --timezone Europe/London --skip shell-profile --skip firewall --skip fail2ban --skip harden-ssh --auto-updates-no-reboot"
PATH="$TESTPATH" GNUPGHOME="$T/root/home/me/.gnupg" gpg --batch --import "$T/gpg-locked"; touch "$T/flag.askpw"; one=
for i in none before; do [ $i = none ] || touch "$T/flag.agent"; TERM=dumb typed ubuntu-container.sh "|||y|1|"$'\x03' $gitopts; one=$one$rc$([ -f "$T/flag.agent" ] && echo stays || echo gone); done
expect "exit code 130 for Ctrl-C at the password question of gpg. The agent that gpg started is stopped, and one that was there before stays"; ok "container GPG key: Ctrl-C at the password leaves no agent" '[ "$one" = 130gone130stays ] && grep -q "Enter passphrase" "$T/out"'
pasted() { [ $rc = 0 ] && [ "$(grep -c "ERROR.*That is a key, not an answer" "$T/out")" = $1 ] && ! grep -v "^SECRETPART[12]" "$T/out" | grep -q SECRETPART && ! grep -rq SECRETPART "$S" && grep -q "TTY SAME" "$T/out" || b="$b $2,"; }
TERM=dumb typed ubuntu-container.sh "||y|$pastekey||y|2|$pastekey"$'\n-----END PRIVATE KEY-----'"|$T/gpg-locked|y" $gitopts;pasted 2 container
rm -rf "$T/root/home/me/.gnupg"; TERM=dumb typed git.sh $'|2|'"$pastekey|$T/gpg-plain|A B|2|a@b.c|y"; pasted 1 git.sh
expect "exit code 0, a key pasted at the question for an SSH key file or a GPG key file is refused once and asked again, with and without its END line, and none of its lines is in an error or the state file, or answers a question"; ok "pasted key: the whole paste is dropped:$b" '[ -z "$b" ]'

#@ auto-updates base-system cloudflared create-user docker fail2ban firewall git harden-ssh latest-git login-messages node quiet-messages remote-desktop shell-profile tailscale ubuntu-container vscode
# An option of a setup script that the Proxmox script does not have needs a reason here.
b=; flags() { sed -n "/^usage='/,/'\$/p" "$1" | grep -oE -e '--[a-z0-9-]+' | sort -u; }; flags "$T/scripts/ubuntu-container.sh" > "$T/a1"
for f in "$T"/scripts/*.sh; do case ${f##*/} in
    ubuntu-container.sh) continue;;
    vscode.sh|remote-desktop.sh|add-keys.sh) continue;;  # A container has no desktop, and add-keys.sh is no setup script.
esac; for o in $(flags "$f"); do grep -qxF -e "$o" "$T/a1" || case $o in
    --add-user-public-ssh-keys|--node-skip-global-packages) ;;  # A new container has no keys of a user and no global packages.
    --git-gpg-signing-key) ;;  # A new container has no GPG key. --git-add-private-gpg-key brings one.
    --full-name) ;;  # It takes the Git name.
    --default-zsh) ;;  # --zsh does it.
    --tailscale-sign-in-later) ;;  # The to-do script does the sign-in.
    *) b="$b ${f##*/}:$o";;
esac; done; done
expect "every option of every setup script is one of ubuntu-container.sh too, or has a reason in this case"; ok "options of all setup scripts are in the container script${b:+, but not:$b}" '[ -z "$b" ] && [ "$(wc -l < "$T/a1")" -gt 60 ]'

#@ shell-profile node
reset; nodefake; N="$T/root/home/me"; printf 'mine1\n\n\nmine2\n\n' > "$N/.bashrc"; run shell-profile.sh --zsh; run node.sh --node-version 24; echo mine3 >> "$N/.bashrc"; cp "$N/.bashrc" "$T/b1"; cp "$N/.zshrc" "$T/z1"
for i in 1 2 3; do run shell-profile.sh --zsh; run node.sh --node-version 24; done
expect "exit code 0, the Bash and Zsh files are the same after 3 reruns, and the Bash file has 2 blocks"; ok "both blocks: three reruns change no byte" '[ $rc = 0 ] && cmp "$N/.bashrc" "$T/b1" && cmp "$N/.zshrc" "$T/z1" && [ "$(grep -c "Febkosq8 .* - start-->$" "$T/b1")" = 2 ]'

#@ add-keys
reset; A="$T/root/home/me/.ssh/authorized_keys"; printf 'ssh-ed25519 AAAAone one\nssh-ed25519 AAAAtwo two\n' > "$T/keys"; printf 'ssh-rsa AAAAown own\n' > "$A"; run add-keys.sh; echo 'ssh-rsa AAAAlate late' >> "$A"; sed 's/Last sync.*//' "$A" > "$T/a1"
# The time as older versions wrote it.
sed 's/Last sync: .* -->/Last sync: 2026-12-25T17:05:04Z -->/' "$A" > "$T/new"; cat "$T/new" > "$A"
for i in 1 2 3; do run add-keys.sh; done; sed 's/Last sync.*//' "$A" > "$T/a2"
expect "exit code 0, only the sync time differs after 3 reruns, it is a full UTC time also when an old form was there, all 4 keys are there, and the file has mode 0600"; ok "add-keys: three reruns change no byte, other keys kept" '[ $rc = 0 ] && cmp "$T/a1" "$T/a2" && grep -Eq "^# <-- END .* Last sync: $TIMEPAT -->$" "$A" && [ "$(grep -c "^ssh-.* AAAA" "$A")" = 4 ] && [ "$(mode "$A")" = 0600 ]'

#@ add-keys
# As for root on Proxmox: the file is a link, and the folder it leads to can refuse a chmod (flag.nochmod) or a new file (flag.nonew).
reset; b=; D="$T/root/home/me/.ssh"; A="$D/authorized_keys"; R="$T/root/priv/authorized_keys"; mkdir "$T/root/priv"; printf 'ssh-ed25519 AAAAone one\n' > "$T/keys"; rm "$A"; ln -s ../../../priv/authorized_keys "$A"
fake chmod 'case $*:$(ls "$TD") in *root/priv/*flag.nochmod*) exit 1;; esac; exec "$STORE/tools/chmod" "$@"'
fake mktemp 'case $*:$(ls "$TD") in *root/priv/*flag.nonew*) exit 1;; esac; exec "$STORE/tools/mktemp" "$@"'
linked() { [ $rc = 0 ] && [ -L "$A" ] && [ "$(grep -c "^ssh-" "$R")" = 2 ] && head -1 "$R" | grep -qx "ssh-rsa AAAAown own" && [ "$(ls -A "$D" "$T/root/priv" | grep -c authorized_keys)" = 2 ] || b="$b $1,"; }
for i in plain nochmod nonew; do echo 'ssh-rsa AAAAown own' > "$R"; touch "$T/flag.$i"; run add-keys.sh; linked "$i: first run"; run add-keys.sh; linked "$i: rerun"; done
expect "exit code 0, authorized_keys is still a link, the file it leads to has your own key and the new one, and no other file is left, on a first run and a rerun, also when the chmod is refused and when no new file can be made there"; ok "add-keys: a link stays a link:$b" '[ -z "$b" ]'
# A write that fails halfway, a file of another user, and links that lead to nothing or to a folder.
echo 'ssh-rsa AAAAown own' > "$R"; cp "$R" "$T/a1"; refused() { [ $rc = 1 ] && [ -L "$A" ] && cmp -s "$R" "$T/a1" && [ "$(ls -A "$D")" = authorized_keys ] && grep -q "ERROR.*$1" "$T/out" || b="$b $1,"; }
fake cat '! grep -q "^# <-- END" "$1" || { echo half; exit 1; }; exec "$STORE/tools/cat" "$@"'
run add-keys.sh; refused "It is as it was before"; rm "$T/bin/cat"
fake ls 'case $* in "-ldn "*root/priv/*) echo "-rw------- 1 4321 0 0 Dec 25 12:00 x";; *) exec "$STORE/tools/ls" "$@";; esac'; run add-keys.sh; refused "belongs to another user"; rm "$T/bin/ls"
for i in nothing folder; do rm "$A"; ln -s "$T/root/$i" "$A"; [ $i = nothing ] || mkdir "$T/root/$i"; chmod 755 "$D"; run add-keys.sh; refused "is a link that "; [ "$(mode "$D")" = 0755 ] && [ ! -f "$T/root/nothing" ] || b="$b $i changed,"; done
expect "exit code 1 with an error that says why, and the link, the file and the folder are as before, for a write that fails halfway, a file of another user, a link that leads nowhere and a link to a folder"; ok "add-keys: a link that cannot be used changes nothing:$b" '[ -z "$b" ]'

#@ ubuntu-container
# The check of a container ID can take long. The \1 is a pause, so Ctrl-C comes while the spinner turns.
reset; pve; E=$(printf '\033'); fake sleep 'exec '"$SLEEP"' "$@"'; fake pvesh 'case "$*" in *"--vmid 102"*) '"$SLEEP"' 3;; *--vmid*) :;; *) echo 100;; esac'
typed ubuntu-container.sh $'103|\x03' $P; one=$rc; cp "$T/out.raw" "$T/a1"; typed ubuntu-container.sh $'102|\x03' $P; L=$(newest "$S" ubuntu-container)
expect "exit code 130 twice after Ctrl-C at the second question. A slow check shows a spinner, which is gone before the next question and leaves nothing in the state file. A quick check shows none"; ok "ask: spinner during a slow check" '[ $one$rc = 130130 ] && ! grep -q "Checking\.\.\." "$T/a1" && tr -d "\n" < "$T/out.raw" | grep -q "$E\[K[|] Checking.*$E\[K/ Checking.*$E\[K[^|/-].*==> Host name" && ! grep -q "Checking\.\.\." "$L" "$T/out" && grep -q "Answer to .Container ID.: 102 (default: 100)$" "$L"'
typed ubuntu-container.sh $'102\n\1\x03' $P
expect "exit code 130, no process of the script, and the old terminal settings"; ok "ask: spinner, Ctrl-C leaves nothing" '[ $rc = 130 ] && grep -q " Checking\.\.\." "$T/out.raw" && grep -q "You stopped this with Ctrl-C" "$T/out" && { LC_ALL=C pgrep -f "$T/" > /dev/null; [ $? = 1 ]; } && grep -q "TTY SAME" "$T/out"'

#@ ubuntu-container
# A size in MB or GB. \t is Tab and \x7f is Backspace. The $ after a Tab goes back to the second question.
reset; cat > "$T/scripts/size.sh" <<'EOF'
state_flush() { :; }; state_end() { :; }; debug() { :; }; log() { echo "$*"; }; error() { echo "ERROR $*"; }; defaults=0; . "$TD/scripts/shared/questions.sh"
size_check() { in_range "$1" 16 99999 || echo "not $size_typed $size_unit"; }
sizes() { for i in 1:2048 2:1536 3:1024; do ask_size "Size${i%:*} of it in MB" "${i#*:}" size_check; [ -z "$back" ] || return 0; eval "size${i%:*}=\$answer"; done; }
printf '\nState file : none\n'; back_run sizes ''; echo "got $size1 $size2 $size3"
EOF
typed size.sh $'4\t\t\t|\t|\t$|\t0|x35\x7f|\t'; one=$rc; tr -d '\r' < "$T/out" > "$T/a1"; TERM=dumb typed size.sh '4096||'; rm "$T/scripts/size.sh"
expect "exit code 0 twice. Tab switches between MB and GB, keeps the digits and shows the default in the new unit, or in MB when it is no whole number of GB. Enter takes the default, \$ goes back after a Tab too, an error names the unit that was typed, and the result is in MB. A simple terminal asks for MB and does not name Tab"; ok "ask: a size in MB or GB" '[ $one$rc = 00 ] && grep -q "^got 4096 3072 1024$" "$T/a1" && grep -q "==> Size1 of it in GB \[2\]: 4$" "$T/a1" && grep -q "^.*\[Tab\] Switch to MB   \[Enter\] Accept   \[[$]\] Back" "$T/a1" && grep -q "Size1: .4 GB. (.4096. MB)$" "$T/a1" && grep -q "Size2 of it in GB \[1536 MB\]: $" "$T/a1" && grep -q "ERROR not 0 GB" "$T/a1" && grep -q "Size3: .1 GB. (.1024. MB)$" "$T/a1" && grep -q "TTY SAME" "$T/a1" && grep -q "^got 4096 1536 1024" "$T/out" && ! grep -q "Tab" "$T/out"'

#@ ubuntu-container
# Root and password logins go on, then $ leads back from the last question to the first one, and all of it is answered again.
# "stty size" writes the settings back a bit later here, as the stty of Ubuntu 26.04 does. The status line must not undo a question's.
R="--id 100 --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --vlan 1 --ip dhcp --privileged --start-on-boot --timezone Europe/London --skip shell-profile --skip firewall --skip fail2ban --skip auto-updates"
answers() { note_args; sed -E 's#/[^ ]*/keys$#KEYS#' "$T/calls"; awk '/^  Container ID /{s=""} /^  [A-Z]/{s=s $0 "\n"} /^==> Create the container/{p=s} END{printf "%s",p}' "$T/a1"; }
for i in direct back; do
    reset; pve; printf '{"login":"octocat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$T/flag.profile"
    fake stty '
        real_stty=$STORE/tools/stty
        [ "$1" = size ] || exec "$real_stty" "$@"
        settings_read=$("$real_stty" -g)
        "$real_stty" size
        "$STORE/tools/sleep" 0.2
        exec "$real_stty" "$settings_read"'
    if [ $i = direct ]; then a='two||y|octocat|y|||n|n|||y'; else a=$'a$b|one|\e[B|y|octocat|y|||n|y| \e[B ||$|$|$|$|$|$|$|$|$|$|$|two|\e[A|||||||n| \e[B ||y'; fi
    typed ubuntu-container.sh "$a" $P $R; one=$rc; tr -d '\r' < "$T/out" > "$T/a1"; answers > "$T/$i"
done
expect "exit code 0, and after going back the calls, the summary and the command in the note are the same as in a run with only the last answers: no root or password login, the other bridge, host name and sudo, and GitHub is read once. Each question has its earlier answer as the default, no log line comes twice while the kept answers are used, and the line about the profile comes again with its question. A \$ inside an answer is a normal character"; ok "ask: container, back from the last question to the first" '[ $one = 0 ] && grep -q "ERROR.*.a[\$]b.\." "$T/a1" && [ "$(grep -A3 "Found GitHub profile .octocat.\." "$T/a1" | grep -c "Use GitHub profile .octocat. (The Octocat)? (Y/n): ")" = 3 ] && diff "$T/direct" "$T/back" >> "$T/out" && ! grep -q -e "--ssh-allow" "$T/back" && grep -q "create-user.sh .*--user me" "$T/back" && [ "$(grep -c "api.github.com/users/octocat$" "$T/calls")" = 1 ] && grep -q "==> Host name .*\[one\]: two$" "$T/a1" && grep -q "^  > vmbr1 (default)" "$T/a1" && grep -q "GitHub username. Enter keeps it, none clears it \[octocat\]: $" "$T/a1" && grep -q "^  > \[on\]   Root login" "$T/a1" && grep -q "^\[Up/Down\] Move   \[Enter\] Accept   \[\\$\] Back$" "$T/a1" && [ "$(grep -c "Reading the name" "$T/a1")" = 1 ] && [ "$(grep -c "INFO.*Network bridge that connects the container: " "$T/a1")" = 2 ] && grep -q "TTY SAME" "$T/a1"'

#@ ubuntu-container
# With arrow keys and on a simple terminal: $ at the first question, a list, and at the last one.
reset; pve; b=
R="$P --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --vlan 1 --ip dhcp --privileged --start-on-boot --timezone Europe/London --skip harden-ssh --skip shell-profile --skip firewall --skip fail2ban --skip auto-updates"
for i in xterm dumb; do
    TERM=$i typed ubuntu-container.sh $'$\n||||||n|$\n|y|n' $R; tr -d '\r' < "$T/out" > "$T/a1"
    [ $rc = 1 ] && [ "$(grep -c "INFO.*This is the first question" "$T/a1")" = 1 ] && [ "$(grep -c "INFO.*Press . to go back" "$T/a1")" = 1 ] && [ "$(grep -A1 "^\[[$]\] Back$" "$T/a1" | grep -c "^==> .*: ")" -ge 6 ] && [ "$(grep -c "==> Create the container? (Y/n): " "$T/a1")" = 2 ] || b="$b $i,"
    grep -q "==> Let .me. use sudo without a password? (Y/n): n$" "$T/a1" && grep -q "==> Let .me. use sudo without a password? (y/N): y$" "$T/a1" && [ "$(grep "^  Sudo password" "$T/a1" | paste -sd , -)" = "  Sudo password    needed,  Sudo password    not needed" ] && [ "$(grep -c "==> Copy private SSH keys" "$T/a1")" = 1 ] || b="$b $i: answers,"
done
echo "$PUBKEY" > "$T/github"; typed ubuntu-container.sh $'||| |octocat|y|$|\x03' $R; tr -d '\r' < "$T/out" > "$T/a1"
[ $rc = 130 ] && [ "$(grep -A3 "^  ssh-ed25519  *SHA256:" "$T/a1" | grep -c "==> Add this SSH key from .github.com/octocat.? (y/N)\|==> Add this SSH key from .github.com/octocat.? (Y/n)")" = 2 ] && [ "$(grep -c "octocat.keys" "$T/calls")" = 1 ] || b="$b fingerprints,"
expect "exit code 1 after the last no. The first question says once that there is none before it and is asked again, and an Enter right after the \$ answers nothing. A question about SSH keys shows their fingerprints again after going back to it, and they are read once. From the last question, only the one before it comes again, with its earlier answer as the default, and the new answer is in the new summary"; ok "ask: container, back at the first and at the last question:$b" '[ -z "$b" ] && ! grep -q "pct create" "$T/calls"'

#@ ubuntu-container git
# The copy of a GPG key goes when its answer goes, and nothing stays after Ctrl-C.
reset; pve; gpgfake; mkdir -p "$T/p"; rm -rf "$T"/p/*; fake runuser 'while [ "$1" != -- ]; do shift; done; shift; exec "$@"'
R="$P --git-name A --git-email a@b.c --no-git-use-github-ssh --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --timezone Europe/London --skip shell-profile --skip firewall --skip fail2ban --skip harden-ssh --skip auto-updates"
PATH="$TESTPATH" GNUPGHOME="$T/root/home/root/.gnupg" gpg --batch --import "$T/gpg-plain"
TMPDIR="$T/p" typed ubuntu-container.sh $'|||y||y|$|$|$|$|\x03' $R
expect "exit code 130 after going back past the GPG key, one line that says Ctrl-C, no temporary file, no process of the script, and the old terminal settings"; ok "ask: container, Ctrl-C after going back leaves nothing" '[ $rc = 130 ] && grep -q "You stopped this with Ctrl-C.*Nothing was created\." "$T/out" && [ "$(grep -c "export-secret-keys" "$T/calls")" = 1 ] && [ -z "$(ls -A "$T/p")" ] && { LC_ALL=C pgrep -f "$T/" > /dev/null; [ $? = 1 ]; } && grep -q "TTY SAME" "$T/out" && ! grep -q "pct create" "$T/calls"'

#@ ubuntu-container
# Settings that exclude each other: the two for forwarding, and the two for the restart time. A key of the tick lists, a, does nothing.
reset; pve; touch "$T/flag.reboot"; typed ubuntu-container.sh $'|||| \e[B \e[B \e[B \e[B \e[B ||5|a\e[B \e[B |04:30|' $P --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --passwordless-sudo --timezone Europe/London --skip shell-profile --skip firewall --skip fail2ban
expect "exit code 0, every SSH setting is on, except that blocking wins over X11 forwarding, and a fixed restart time wins over minutes after the update, each with a line that says so, the risky ones are in the summary before the question, and the setup restarts the container itself"; ok "ask: container, settings that exclude each other" '[ $rc = 0 ] && grep -q "auto-updates.sh --defaults --auto-updates-reboot-at 04:30$" "$T/calls" && grep -q "The restart has a fixed time" "$T/out" && grep -q "harden-ssh.sh --defaults --ssh-port 22 --user me --ssh-allow-root-login --ssh-allow-password-login --ssh-max-login-tries 5 --ssh-block-forwarding$" "$T/calls" && grep -q "SSH forwarding is blocked, so X11 forwarding stays off\." "$T/out" && sed "/Create the container/q" "$T/out" | grep -q "^  Password login  *yes" && grep -q "'\''Restart'\'' finished in" "$T/out" && grep -q "pct reboot 100" "$T/calls"'

#@ ubuntu-container
# The host has two addresses. Its row starts on, and is switched off with a key and, on a simple terminal, with its number.
reset; pve; b=; fake ip 'case "$*" in "-br -4 addr show dev vmbr0") echo "vmbr0 UP 192.0.2.10/24 192.0.2.140/28 ";; *) exec "$STORE/bin/ip" "$@";; esac'
R="$P --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --passwordless-sudo --timezone Europe/London --skip harden-ssh --skip shell-profile --skip firewall --skip auto-updates"
for i in keys numbers; do
    : > "$T/calls"
    if [ $i = keys ]; then typed ubuntu-container.sh $'||||\e[B\e[B |' $R; else TERM=dumb typed ubuntu-container.sh '||||all|3||' $R; fi
    tr -d '\r' < "$T/out" > "$T/a1"; note_args > "$T/a2"
    grep -q "\[on\]   Never ban this host  192.0.2.10, 192.0.2.140  Proxmox can" "$T/a1" && grep -q "\[off\]  Never ban this host  Off  *Proxmox can" "$T/a1" && grep -q "\[keep\] Never ban others  *<none>" "$T/a1" || b="$b $i: table,"
    [ $rc = 0 ] && grep -q "fail2ban.sh --defaults$" "$T/calls" && grep -qx -e "<--no-fail2ban-never-ban-host>" "$T/a2" && ! grep -q "Never banned\|Fail2Ban never bans" "$T/a1" || b="$b $i: result,"
done
grep -q "ERROR.*Enter numbers from 1 to '4', separated by spaces, not 'all'" "$T/a1" || b="$b all,"
expect "exit code 0, the row of this host shows its two addresses and changes from on to off, the fail2ban step gets no address, the command in the note turns it off too, no line says that the host is never banned, and a simple terminal takes no all here"; ok "ask: container, Fail2Ban can ban this host:$b" '[ -z "$b" ]'

#@ ubuntu-container
reset; pve; touch "$T/flag.usb"; for i in local usb; do echo "$i:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst 1MB" > "$T/flag.on.$i"; done; b=; Q="Storage to download the Ubuntu template to"
R="$P --id 100 --hostname a --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --passwordless-sudo --timezone Europe/London --skip harden-ssh --skip shell-profile --skip firewall --skip fail2ban --skip auto-updates"
typed ubuntu-container.sh '||||n' $R --ubuntu 24.04; grep -q "INFO.*The template is already downloaded on .local.\." "$T/out" && ! grep -q "$Q" "$T/out" && grep -q "^  Template  *local:" "$T/out" || b="$b both,"
typed ubuntu-container.sh $'\e[B|||||n' $R --ubuntu 24.10; tr -d '\r' < "$T/out" | grep -q "^  > local (default)  dir   50 GB / 100 GB (50%)$" && grep -q "INFO.*$Q: usb" "$T/out" && grep -q "^  Template  *usb:" "$T/out" || b="$b asked,"
typed ubuntu-container.sh $'||||\x03' $R --ubuntu 24.04; c=$rc; L=$(newest "$S" ubuntu-container)
expect "exit code 130, no container, and a last line that says Ctrl-C, the stage and that nothing was created, and not Failed"; ok "ask: container, Ctrl-C at the last question" '[ $c = 130 ] && ! grep -q "pct create" "$T/calls" && grep -Eq "\[WARN\] \[core\] You stopped this with Ctrl-C after .$time_spent., in stage 2 of 7 \(Questions\)\. Nothing was created\.$" "$L" && ! grep -q Failed "$L" "$T/out"'
rm "$T/flag.usb"; typed ubuntu-container.sh '||||n' $R --ubuntu 24.10; grep -q "INFO.*$Q: local. There is no other choice\." "$T/out" && ! grep -q "$Q.\{0,1\}$" "$T/out" || b="$b one,"
for i in 62914560:nas 52428800:local-lvm; do
    fake pvesm 'case "$*" in *vztmpl) exec "$STORE/bin-pve/pvesm" "$@";; esac; printf "Name Type Status Total Used Available %%\nlocal dir active 104857600 62914560 41943040 60%%\nnas nfs active 262144000 0 '"${i%:*}"' 0%%\nlocal-lvm lvmthin active 104857600 52428800 52428800 50%%\n"'
    typed ubuntu-container.sh '|||||n' ${R/--storage local-lvm /} --ubuntu 24.10; tr -d '\r' < "$T/out" > "$T/a1"; grep -q "^  > ${i#*:} (default) " "$T/a1" && grep -q "^    local  *dir  *40 GB / 100 GB (40%)$" "$T/a1" && grep -q "^  Disk  *${i#*:}, 8 GB$" "$T/a1" || b="$b disk on ${i#*:},"
done
expect "a template that is on both storages is used from local, one that needs a download asks where it goes and takes the chosen storage, and with only one storage that is used, each without a question that has one answer. The disk goes to the storage with the most free space, which each row shows with its part of the total, and to local-lvm when two have the same"; ok "ask: container, storage for the template:$b" '[ -z "$b" ]'

#@ ubuntu-container
# The slow copy checks that the summary is on the screen before the question about it, so it
# stops for a while at the last line of the summary.
reset; pve; fake tee 'while IFS= read -r l; do case $l in "  Extras "*) '"$SLEEP"' 1;; esac; printf "%s\n" "$l"; done | "$STORE/tools/tee" "$@"'; typed ubuntu-container.sh "|||n" $P --id 100 --hostname a --ubuntu 24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --ip dhcp --privileged --start-on-boot --add-febkosq8-public-ssh-keys --passwordless-sudo --timezone Europe/London --skip shell-profile --skip firewall --skip fail2ban --skip auto-updates --ssh-port 22 --ssh-max-login-tries 3 --ssh-block-forwarding --ssh-allow-root-login --ssh-allow-password-login --docker --docker-without-sudo --node --node-version 24 --pnpm --pm2 --cloudflared --git-name a --git-email a@b.c --git-use-github-ssh
tr -d '\r' < "$T/out" | sed -n 's/.*\[ubuntu-container\] \(.*\) Not asked\.$/\1/p' > "$T/a1"; printf '%s\n' "Container ID: '100', from --id." "Disk size in GB: '8', from --disk." "Script firewall: 'no', from --skip." "Script git: 'yes', from --git-name." "Script node: 'yes', from --node." "SSH port: '22', from --ssh-port." "X11 forwarding: 'no', from --ssh-block-forwarding." "Docker without sudo: 'yes', from --docker-without-sudo." "Node.js version: '24', from --node-version." "Git email: 'a@b.c', from --git-email." > "$T/a2"
expect "exit code 1 after the answer no, with a warning that says you stopped it and no error, the whole summary is shown before the question, nothing is created, there is no other question, and each question that an option answered has one line that names the option"; ok "ask: container, only the confirm" '[ $rc = 1 ] && grep -xFf "$T/a2" "$T/a1" | cmp - "$T/a2" && [ -z "$(cut -d: -f1 "$T/a1" | sort | uniq -d)" ] && sed "/Create the container/q" "$T/out" | grep -q "^  Extras " && grep -Eq "\[WARN\] \[core\] You stopped this after .$time_spent., in stage 2 of 7 \(Questions\)\. Nothing was created\." "$T/out" && ! grep -Eq "Failed|\[ERROR\]" "$T/out" "$(newest "$S" ubuntu-container)" && ! grep -q "pct create" "$T/calls" && [ "$(grep -c "): $" "$T/out")" -le 1 ]'
